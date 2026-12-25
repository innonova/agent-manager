import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import {
  Api,
  sleep,
  startDaemon,
  startManager,
  type TestDaemon,
  type TestManager,
} from './helpers.js';

/**
 * A daemon whose config directory holds a token takes no connection
 * without it; the manager sends the one in the file it is told of, which
 * is that same file on a real machine (the installer makes it).
 */
describe('a daemon that asks for a token', () => {
  let daemon: TestDaemon;
  const managers: TestManager[] = [];
  const root = fs.mkdtempSync(path.join(os.tmpdir(), 'am-daemon-token-'));
  const tokenFile = path.join(root, 'config', 'token');

  beforeAll(async () => {
    fs.mkdirSync(path.dirname(tokenFile), { recursive: true });
    fs.writeFileSync(tokenFile, 'a-token-for-the-test\n', { mode: 0o600 });
    daemon = await startDaemon({ root });
  });
  afterAll(async () => {
    for (const m of managers) await m.stop();
    await daemon.stop();
  });

  const reached = async (m: TestManager): Promise<boolean> =>
    ((await (await fetch(`${m.url}/api/health`)).json()) as { daemon: boolean })
      .daemon;
  const within = async (m: TestManager, ms: number): Promise<boolean> => {
    const end = Date.now() + ms;
    while (Date.now() < end) {
      if (await reached(m)) return true;
      await new Promise((r) => setTimeout(r, 100));
    }
    return false;
  };

  it('is reached by a manager that has the token, and by none that has not', async () => {
    const withToken = await startManager(daemon.url, undefined, {
      daemonTokenFile: tokenFile,
    });
    managers.push(withToken);
    expect(await within(withToken, 5000)).toBe(true);

    // the default of a test manager: a file that is not there
    const without = await startManager(daemon.url);
    managers.push(without);
    expect(await within(without, 1500)).toBe(false);
  });

  it('is reached by a hub through the tunnel of its own manager, which has the token', async () => {
    const hubToken = 'hub-token-for-the-test';
    const spoke = await startManager(daemon.url, undefined, {
      daemonTokenFile: tokenFile,
      hubToken,
      hostName: 'far',
    });
    managers.push(spoke);
    const hubDaemon = await startDaemon();
    const hubData = fs.mkdtempSync(path.join(os.tmpdir(), 'am-hub-'));
    fs.writeFileSync(
      path.join(hubData, 'spokes.json'),
      JSON.stringify([{ name: 'far', url: spoke.url, token: hubToken }]),
      { mode: 0o600 },
    );
    const hub = await startManager(hubDaemon.url, hubData, {
      hostName: 'near',
      spokesFile: path.join(hubData, 'spokes.json'),
    });
    managers.push(hub);
    try {
      const api = new Api(hub.url);
      await api.login();
      // one command through hub, tunnel and the daemon that asks: nothing but the token lets it in
      let r = await api.post('/api/hosts/far/exec', { command: 'echo far' });
      for (let i = 0; i < 20 && r.status !== 201; i++) {
        await sleep(250); // the hub's link to the spoke
        r = await api.post('/api/hosts/far/exec', { command: 'echo far' });
      }
      expect(r.status).toBe(201);
      expect(r.body).toMatchObject({ host: 'far', stdout: 'far\n' });
    } finally {
      await hubDaemon.stop();
    }
  }, 30000);
});
