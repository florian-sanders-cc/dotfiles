// Offline unit tests. These validate adapter mechanics, NOT the nono/Docker
// security boundary. Run the mandatory live acceptance matrix in README.md.
const { test } = require('node:test');
const assert = require('node:assert/strict');
const net = require('node:net');
const { Duplex } = require('node:stream');
const fs = require('node:fs');
const path = require('node:path');
const { spawnSync } = require('node:child_process');
const { createSocket, controlAgent } = require('./client-network.cjs');

function network(t, response = 'HTTP/1.1 200 Connection Established\r\n\r\n') {
  const calls = [];
  class Socket extends Duplex {
    constructor() { super(); this.sent = ''; this.localAddress = '127.0.0.1'; this.localPort = 1234; }
    _read() {}
    _write(data, encoding, callback) {
      this.sent += data.toString();
      if (response instanceof Error) this.destroy(response);
      else queueMicrotask(() => this.push(response));
      callback();
    }
    setTimeout() { return this; }
  }
  t.mock.method(net, 'connect', options => {
    const socket = new Socket();
    calls.push({ options, socket });
    queueMicrotask(() => socket.emit('connect'));
    return socket;
  });
  return calls;
}
const restricted = {
  NONO_CAP_FILE: '/sandbox/caps-one.json',
  PW_CLI_REQUIRE_PROXY: '1',
  HTTPS_PROXY: 'http://nono:test-token@127.0.0.1:40000',
};

test('ordinary host uses host networking', async t => {
  const calls = network(t);
  (await createSocket('example.org', 443, {})).destroy();
  assert.deepEqual(calls[0].options, { host: 'example.org', port: 443 });
});
test('restricted loopback uses the proxy on every port without per-port grants', async t => {
  const calls = network(t);
  for (const host of ['localhost', '127.0.0.1', '::1']) {
    for (const port of [1, 6006, 6007, 65535]) {
      // Obsolete per-port settings and NO_PROXY cannot change the route.
      const socket = await createSocket(host, port, { ...restricted, PW_CLI_LOCAL_PORTS: '6006', NO_PROXY: '*' });
      const authority = host === '::1' ? '[::1]' : '127.0.0.1';
      assert.deepEqual(calls.at(-1).options, { host: '127.0.0.1', port: 40000 });
      assert.ok(socket.sent.startsWith('CONNECT ' + authority + ':' + port + ' '));
      socket.destroy();
    }
  }
  assert.equal(calls.length, 12);
});
test('domain, IP, IPv6, remote allowed-port and NO_PROXY never bypass proxy', async t => {
  const calls = network(t);
  for (const [host, port] of [['example.org', 443], ['203.0.113.1', 6006], ['2001:db8::1', 443], ['127.1', 6006]]) {
    const socket = await createSocket(host, port, { ...restricted, NO_PROXY: '*' });
    assert.deepEqual(calls.at(-1).options, { host: '127.0.0.1', port: 40000 });
    assert.match(socket.sent, /^CONNECT /);
    assert.ok(socket.sent.includes(`Proxy-Authorization: Basic ${Buffer.from('nono:test-token').toString('base64')}`));
    socket.destroy();
  }
  assert.equal(calls.length, 4);
});
test('proxy denial fails closed; no second/direct connection', async t => {
  const calls = network(t, 'HTTP/1.1 403 Forbidden\r\n\r\n');
  await assert.rejects(createSocket('forbidden.example', 443, restricted), { code: 'EACCES' });
  assert.equal(calls.length, 1);
});
test('proxy transport error fails closed', async t => {
  const calls = network(t, Object.assign(new Error('proxy unavailable'), { code: 'ECONNRESET' }));
  await assert.rejects(createSocket('example.org', 443, restricted), { code: 'ECONNRESET' });
  assert.equal(calls.length, 1);
});
test('missing/unsupported proxy and malformed authority fail closed', async t => {
  const calls = network(t);
  await assert.rejects(createSocket('example.org', 443, { NONO_CAP_FILE: '/caps' }), { code: 'EACCES' });
  await assert.rejects(createSocket('localhost', 6006, { NONO_CAP_FILE: '/caps' }), { code: 'EACCES' });
  await assert.rejects(createSocket('example.org', 443, { HTTPS_PROXY: 'socks5://127.0.0.1:9000' }), { code: 'EACCES' });
  await assert.rejects(createSocket('bad\r\nInjected: yes', 443, restricted), { code: 'EACCES' });
  assert.equal(calls.length, 0);
});
test('browser-control port is never a browser destination, even through aliases', async t => {
  const calls = network(t);
  for (const host of ['127.0.0.1', '::1', 'example.org'])
    await assert.rejects(createSocket(host, 59323, restricted), { code: 'EACCES' });
  assert.equal(calls.length, 0);
});
test('CONNECT response cannot lose coalesced application bytes', async t => {
  network(t, 'HTTP/1.1 200 OK\r\n\r\nhello');
  const socket = await createSocket('example.org', 443, restricted);
  const data = await new Promise(resolve => { socket.once('data', resolve); socket.resume(); });
  assert.equal(data.toString(), 'hello');
  socket.destroy();
});
test('control WebSocket gets a separate policy-proxied HTTP agent, despite NO_PROXY', async t => {
  const calls = network(t);
  const agent = controlAgent('ws://127.0.0.1:59323/', {}, { ...restricted, NO_PROXY: '*' });
  const socket = await new Promise((resolve, reject) => agent.createConnection({}, (error, socket) => error ? reject(error) : resolve(socket)));
  assert.deepEqual(calls[0].options, { host: '127.0.0.1', port: 40000 });
  assert.match(socket.sent, /^CONNECT 127\.0\.0\.1:59323 /);
  socket.destroy();
  agent.destroy();
});
test('control WebSocket missing its policy proxy fails closed', async t => {
  const calls = network(t);
  const agent = controlAgent('ws://127.0.0.1:59323/', {}, { NONO_CAP_FILE: '/caps' });
  await assert.rejects(new Promise((resolve, reject) => agent.createConnection({}, (error, socket) => error ? reject(error) : resolve(socket))), { code: 'EACCES' });
  assert.equal(calls.length, 0);
  agent.destroy();
});
test('host control connection keeps its normal agent', () => {
  const fallback = {};
  assert.equal(controlAgent('ws://127.0.0.1:59323/', fallback, {}), fallback);
});
test('immutable wrapper scopes host, plan, write and separate invocations', () => {
  const root = fs.mkdtempSync(path.join(process.cwd(), '.pw-state-check-'));
  try {
    function state(profile, cap) {
      const env = { ...process.env, PW_CLI_STATE_ROOT: path.join(root, profile) };
      delete env.PLAYWRIGHT_MCP_OUTPUT_DIR;
      if (cap) env.NONO_CAP_FILE = cap;
      else delete env.NONO_CAP_FILE;
      const result = spawnSync('bash', ['-c', 'source "$1"; printf "%s\\n" "$PWTEST_DAEMON_SESSION_DIR" "$PWTEST_SOCKETS_DIR" "$PWTEST_SERVER_REGISTRY" "$PLAYWRIGHT_MCP_OUTPUT_DIR"', '--', path.join(__dirname, 'client.bash')], { env, encoding: 'utf8' });
      assert.equal(result.status, 0, result.stderr);
      const paths = result.stdout.trim().split('\n');
      for (const filename of paths) assert.ok(fs.statSync(filename).isDirectory());
      return paths;
    }
    const host = state('host');
    const plan = state('plan', '/cap/session-one');
    const write = state('write', '/cap/session-one');
    const nextWrite = state('write', '/cap/session-two');
    assert.equal(new Set([...host, ...plan, ...write, ...nextWrite]).size, 16);
    assert.deepEqual(write, state('write', '/cap/session-one'));
  } finally { fs.rmSync(root, { recursive: true, force: true }); }
});
test('different clients supply different proxy credentials on each connection', async t => {
  const calls = network(t);
  for (const token of ['first', 'second'])
    (await createSocket('example.org', 443, { ...restricted, HTTPS_PROXY: `http://nono:${token}@127.0.0.1:40000` })).destroy();
  assert.notEqual(calls[0].socket.sent, calls[1].socket.sent);
});

test('loopback proxy denial never falls back to a direct connection', async t => {
  const calls = network(t, 'HTTP/1.1 403 Forbidden\r\n\r\n');
  for (const host of ['localhost', '127.0.0.1', '::1'])
    await assert.rejects(createSocket(host, 6007, restricted), { code: 'EACCES' });
  assert.equal(calls.length, 3);
  for (const call of calls) assert.deepEqual(call.options, { host: '127.0.0.1', port: 40000 });
});
test('write profile trusts only explicit loopback hosts and retains namespace isolation', () => {
  const filename = path.resolve(__dirname, '../../../dotfiles/nono/profiles/write.jsonc');
  const profile = JSON.parse(fs.readFileSync(filename, 'utf8').replace(/^\s*\/\/.*$/gm, ''));
  assert.equal(profile.extends, 'default');
  assert.equal(profile.linux.isolate.network, true);
  assert.equal(profile.environment.set_vars.PW_CLI_REQUIRE_PROXY, '1');
  assert.equal(profile.environment.set_vars.PW_CLI_LOCAL_PORTS, undefined);
  for (const host of ['localhost', '127.0.0.1', '[::1]'])
    assert.ok(profile.network.allow_domain.includes(host));
  assert.equal(profile.network.allow_domain.includes('*'), false);
  assert.equal(profile.network.connect_port, undefined);
  assert.equal(profile.network.bind_port, undefined);
  assert.equal(profile.network.no_proxy, undefined);
  assert.ok(profile.network.allow_domain.includes('api.anthropic.com'));
  assert.deepEqual(profile.network.allow_domain.find(rule => rule.domain === 'api.github.com'), {
    domain: 'api.github.com', endpoints: [{ method: 'GET', path: '/copilot_internal/**' }],
  });
});
test('sb-write keeps --ports as a validated no-op without raw TCP grants', () => {
  const filename = path.resolve(__dirname, '../../../dotfiles/nono/functions/sb-write.fish');
  const script = [
    'source "$argv[1]"',
    'set -e argv[1]',
    'function nono; printf "<%s>\\n" $argv; return 37; end',
    'function repo-audit; return 0; end',
    'sb-write $argv',
  ].join('\n');
  for (const args of [[], ['--ports', '3000,6007'], ['--ports', '1', '--ports', '65535']]) {
    const result = spawnSync('fish', ['--no-config', '-c', script, '--', filename, ...args, '--', 'example', '--ports', 'child-arg'], { encoding: 'utf8' });
    assert.equal(result.status, 37, result.stderr);
    assert.ok(result.stdout.startsWith('<run>\n<--profile>\n<write>\n<--allow-cwd>\n<-->\n<example>\n<--ports>\n<child-arg>\n'), result.stdout);
    assert.equal(result.stderr.includes('deprecated'), args.length > 0);
    assert.equal(result.stdout.includes('--open-port'), false);
    assert.equal(result.stdout.includes('--allow-domain'), false);
    assert.equal(result.stdout.includes('PW_CLI_LOCAL_PORTS'), false);
  }
  for (const port of ['0', '65536', 'abc', '3000,nope']) {
    const result = spawnSync('fish', ['--no-config', '-c', script, '--', filename, '--ports', port, '--', 'example'], { encoding: 'utf8' });
    assert.equal(result.status, 22, result.stderr);
    assert.match(result.stderr, /invalid port/);
    assert.equal(result.stdout, '');
  }
});
