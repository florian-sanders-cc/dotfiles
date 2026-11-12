// Offline queries against installed nono. These do not prove OS enforcement.
const { test } = require('node:test');
const assert = require('node:assert/strict');
const path = require('node:path');
const { spawnSync } = require('node:child_process');
const profiles = path.resolve(__dirname, '../../../dotfiles/nono/profiles');
function nono(args) {
  const result = spawnSync('nono', args, { encoding: 'utf8', timeout: 10000 });
  assert.equal(result.status, 0, result.stderr || result.error?.message);
  return result.stdout;
}
function query(host, port) {
  return JSON.parse(nono(['why', '--profile', path.join(profiles, 'write.jsonc'), '--host', host, '--port', String(port), '--json']));
}
test('plan and write profiles validate without custom builtin inheritance', () => {
  for (const profile of ['plan', 'write'])
    assert.match(nono(['profile', 'validate', path.join(profiles, profile + '.jsonc')]), /Result: valid/);
});
test('all ports on explicit loopback hosts are proxy-allowed', () => {
  for (const host of ['localhost', '127.0.0.1', '[::1]']) {
    for (const port of [1, 6006, 6007, 59323, 65535]) {
      const result = query(host, port);
      assert.equal(result.status, 'allowed', JSON.stringify({ host, port, result }));
      assert.equal(result.reason, 'proxy_allowed');
    }
  }
});
test('loopback grants do not allow external hosts on the same ports', () => {
  for (const host of ['example.org', '203.0.113.1', '[2001:db8::1]', '192.168.1.1']) {
    for (const port of [6006, 6007, 59323]) {
      const result = query(host, port);
      assert.equal(result.status, 'denied', JSON.stringify({ host, port, result }));
      assert.equal(result.reason, 'proxy_filtered');
    }
  }
  assert.equal(query('api.anthropic.com', 443).reason, 'proxy_allowed');
});
