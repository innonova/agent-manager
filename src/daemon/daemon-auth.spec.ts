import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { daemonAuth } from './daemon-auth.js';

describe('daemonAuth', () => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'am-daemon-auth-'));
  const file = path.join(dir, 'token');

  it('sends nothing where there is no token file, or an empty one', () => {
    expect(daemonAuth(file)).toEqual({});
    fs.writeFileSync(file, '\n');
    expect(daemonAuth(file)).toEqual({});
  });

  it('sends the token of the file, without the line end, and reads it anew each time', () => {
    fs.writeFileSync(file, 'first\n');
    expect(daemonAuth(file)).toEqual({ authorization: 'Bearer first' });
    fs.writeFileSync(file, 'second\r\n');
    expect(daemonAuth(file)).toEqual({ authorization: 'Bearer second' });
  });
});
