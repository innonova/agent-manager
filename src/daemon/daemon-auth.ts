import fs from 'node:fs';

/**
 * What the manager says of itself when it connects to the daemon here:
 * the token in the daemon's token file, where there is one. A daemon told
 * to ask for a token (`agent-daemon/docs/design.md`, Configuration) takes
 * no connection without it: on the loopback it is otherwise open to every
 * account on the machine and to a page in a browser there. One that does
 * not ask ignores the header, so sending it is always safe. Read at each
 * connection: a token put there later is carried from the next one on.
 */
export function daemonAuth(tokenFile: string): Record<string, string> {
  try {
    const token = fs.readFileSync(tokenFile, 'utf8').trim();
    return token ? { authorization: `Bearer ${token}` } : {};
  } catch {
    return {}; // no such file: a daemon that asks for none
  }
}
