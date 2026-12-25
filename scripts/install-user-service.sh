#!/usr/bin/env bash
# Builds the manager, copies a production install to ~/.local/lib/agent-manager
# (with the UI build from ../agent-manager-ui/dist if present), makes sure the
# daemon has the `fake` profile, and installs + (re)starts the systemd user
# service. Restarting the manager does not affect running agents.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
INSTALL_DIR="${AGENT_MANAGER_INSTALL_DIR:-$HOME/.local/lib/agent-manager}"
UI_DIST="${AGENT_MANAGER_UI_DIST:-$ROOT/../agent-manager-ui/dist}"
DAEMON_CONFIG_DIR="${AGENT_DAEMON_CONFIG_DIR:-${XDG_CONFIG_HOME:-$HOME/.config}/agent-daemon}"
UNIT_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user"
NODE="$(command -v node)"

echo "building in $ROOT"
(cd "$ROOT" && npm run build >/dev/null)

echo "installing to $INSTALL_DIR"
mkdir -p "$INSTALL_DIR"

# The operator's files: the harness note every agent gets at session
# start, the house view of the models rendered into it, and the method
# every project on this machine works by. The config copy is what runs;
# seed_config_file (scripts/seed-config-file.sh, which its own test
# drives) decides between seeding, updating an untouched copy and keeping
# an edited one. The install directory still holds the previously shipped
# text at this point: it is replaced below.
. "$ROOT/scripts/seed-config-file.sh"

CONFIG_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/agent-manager"
HARNESS="${AGENT_MANAGER_HARNESS_FILE:-$CONFIG_DIR/harness.md}"
MODELS="${AGENT_MANAGER_MODELS_FILE:-$CONFIG_DIR/models.md}"
METHOD="${AGENT_MANAGER_METHOD_FILE:-$CONFIG_DIR/method.md}"
FRAMING="${AGENT_MANAGER_FRAMING_FILE:-$CONFIG_DIR/framing.md}"
seed_config_file "harness note" "$ROOT/harness.md" "$HARNESS" "$INSTALL_DIR"
seed_config_file "models file" "$ROOT/models.md" "$MODELS" "$INSTALL_DIR"
seed_config_file "method" "$ROOT/method.md" "$METHOD" "$INSTALL_DIR"
seed_config_file "framing" "$ROOT/framing.md" "$FRAMING" "$INSTALL_DIR"

rm -rf "$INSTALL_DIR/dist" "$INSTALL_DIR/fixtures"
cp -r "$ROOT/dist" "$ROOT/fixtures" "$ROOT/package.json" "$ROOT/package-lock.json" \
  "$ROOT/harness.md" "$ROOT/models.md" "$ROOT/method.md" "$ROOT/framing.md" "$INSTALL_DIR/"
(cd "$INSTALL_DIR" && npm ci --omit=dev --ignore-scripts >/dev/null 2>&1 && npm rebuild better-sqlite3 argon2 >/dev/null 2>&1)
if [ -e "$UI_DIST/index.html" ]; then
  rm -rf "$INSTALL_DIR/ui"
  cp -r "$UI_DIST" "$INSTALL_DIR/ui"
  echo "installed UI from $UI_DIST"
else
  echo "no UI build at $UI_DIST; API only (build agent-manager-ui and re-run)"
fi

# The daemon's token: a file in the daemon's config directory, made once. The manager
# installed here sends it with every connection to the daemon, and a daemon that knows of
# tokens asks for it from its next start on (agent-daemon/docs/design.md, Configuration):
# on the loopback it is otherwise open to every account here and to a page in a browser.
# Made by this installer and by nothing else, so a daemon never asks before its manager
# knows. A daemon from before tokens ignores it. Nothing is restarted for it.
mkdir -p "$DAEMON_CONFIG_DIR"
if [ ! -s "$DAEMON_CONFIG_DIR/token" ]; then
  (umask 077; head -c 32 /dev/urandom | base64 | tr -d '/+=\n' > "$DAEMON_CONFIG_DIR/token")
  echo "made the daemon's token at $DAEMON_CONFIG_DIR/token (asked for by the daemon from its next start, where it knows of tokens)"
fi

# The fake profile lets the UI be used without spending tokens.
mkdir -p "$DAEMON_CONFIG_DIR/profiles"
FAKE="$DAEMON_CONFIG_DIR/profiles/fake.json"
printf '{\n  "description": "fake agent for development and tests (agent-manager)",\n  "command": "%s",\n  "args": ["%s/fixtures/fake-agent.mjs"]\n}\n' "$NODE" "$INSTALL_DIR" > "$FAKE"
systemctl --user reload agent-daemon 2>/dev/null && echo "daemon profiles reloaded" || echo "note: agent-daemon not running; profile written to $FAKE"

mkdir -p "$UNIT_DIR"
sed -e "s#@NODE@#$NODE#g" -e "s#@INSTALL_DIR@#$INSTALL_DIR#g" -e "s#@PATH@#$PATH#g" \
  "$ROOT/systemd/agent-manager.service" > "$UNIT_DIR/agent-manager.service"
if [ -n "${AGENT_MANAGER_ADMIN_PASSWORD:-}" ]; then
  mkdir -p "$UNIT_DIR/agent-manager.service.d"
  # systemd Environment= quoting: backslash and double quote are escaped, % is doubled (specifier syntax).
  ESCAPED="$(printf '%s' "$AGENT_MANAGER_ADMIN_PASSWORD" | sed -e 's/\\/\\\\/g' -e 's/"/\\"/g' -e 's/%/%%/g')"
  printf '[Service]\nEnvironment="AGENT_MANAGER_ADMIN_PASSWORD=%s"\n' "$ESCAPED" > "$UNIT_DIR/agent-manager.service.d/admin.conf"
  chmod 600 "$UNIT_DIR/agent-manager.service.d/admin.conf"
fi
if [ -n "${AGENT_MANAGER_HUB_TOKEN:-}" ]; then
  # Lets a hub (another manager) act here with this token; kept out of the unit file like the admin password.
  mkdir -p "$UNIT_DIR/agent-manager.service.d"
  ESCAPED="$(printf '%s' "$AGENT_MANAGER_HUB_TOKEN" | sed -e 's/\\/\\\\/g' -e 's/"/\\"/g' -e 's/%/%%/g')"
  printf '[Service]\nEnvironment="AGENT_MANAGER_HUB_TOKEN=%s"\n' "$ESCAPED" > "$UNIT_DIR/agent-manager.service.d/hub.conf"
  chmod 600 "$UNIT_DIR/agent-manager.service.d/hub.conf"
fi
if [ -n "${AGENT_MANAGER_HOST_NAME:-}" ]; then
  mkdir -p "$UNIT_DIR/agent-manager.service.d"
  printf '[Service]\nEnvironment="AGENT_MANAGER_HOST_NAME=%s"\n' "$AGENT_MANAGER_HOST_NAME" > "$UNIT_DIR/agent-manager.service.d/host.conf"
fi
if [ -n "${AGENT_MANAGER_AGENT_URL:-}" ]; then
  # The address an agent on another machine reaches this manager at; kept like the host name.
  mkdir -p "$UNIT_DIR/agent-manager.service.d"
  printf '[Service]\nEnvironment="AGENT_MANAGER_AGENT_URL=%s"\n' "$AGENT_MANAGER_AGENT_URL" > "$UNIT_DIR/agent-manager.service.d/agent-url.conf"
fi
echo "installed unit $UNIT_DIR/agent-manager.service"

systemctl --user daemon-reload
systemctl --user enable agent-manager.service >/dev/null 2>&1 || true
systemctl --user restart agent-manager.service
sleep 1
systemctl --user --no-pager --lines=3 status agent-manager.service || true
echo
echo "add a user with:   npm run user:add -- <name>"
echo "logs with:         journalctl --user -u agent-manager -f"
