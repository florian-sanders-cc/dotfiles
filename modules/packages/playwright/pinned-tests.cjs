// Validate the exact patch/config behavior against an already installed core.
// No package installation, browser launch or network access.
const fs = require('node:fs');
const path = require('node:path');
const assert = require('node:assert/strict');
const { execFileSync, spawnSync } = require('node:child_process');
const net = require('node:net');
const { Duplex } = require('node:stream');
const input = process.argv[2];
if (!input) throw new Error('Usage: node pinned-tests.cjs /path/to/installed/playwright-core');
const temp = fs.mkdtempSync(path.join(process.cwd(), '.pw-pinned-check-'));
const originalCwd = process.cwd();
function writable(filename) {
  const stat = fs.lstatSync(filename);
  if (stat.isSymbolicLink()) return;
  fs.chmodSync(filename, stat.isDirectory() ? 0o700 : 0o600);
  if (stat.isDirectory()) for (const name of fs.readdirSync(filename)) writable(path.join(filename, name));
}
(async () => {
  try {
    const core = path.join(temp, 'core');
    fs.cpSync(input, core, { recursive: true });
    writable(core);
    const bundle = path.join(core, 'lib/coreBundle.js');
    execFileSync(process.execPath, [path.join(__dirname, 'patch.cjs'), bundle]);
    fs.copyFileSync(path.join(__dirname, 'client-network.cjs'), path.join(core, 'lib/client-network.cjs'));
    const { tools, server } = require(bundle);
    const cwd = path.join(temp, 'no-node-project');
    fs.mkdirSync(path.join(cwd, '.playwright'), { recursive: true });
    fs.writeFileSync(path.join(cwd, '.playwright/cli.config.json'), JSON.stringify({ browser: { remoteEndpoint: 'ws://project.invalid/' } }));
    const configFile = path.join(temp, 'remote.json');
    const remote = { endpoint: 'ws://127.0.0.1:59323/', exposeNetwork: '*', timeout: 10000 };
    fs.writeFileSync(configFile, JSON.stringify({ browser: { browserName: 'chromium', remoteEndpoint: remote } }));
    process.chdir(cwd);
    const env = { PLAYWRIGHT_MCP_CONFIG: configFile, PWTEST_CLI_GLOBAL_CONFIG: temp };
    const config = await tools.resolveCLIConfigForCLI(temp, 'default', {}, env);
    assert.deepEqual(config.browser.remoteEndpoint, remote);
    assert.equal(config.browser.isolated, false);
    // Explicit configuration remains usable; implicit project config did not win.
    const overrideFile = path.join(temp, 'override.json');
    fs.writeFileSync(overrideFile, JSON.stringify({ browser: { browserName: 'chromium', remoteEndpoint: { endpoint: 'ws://explicit.invalid/', exposeNetwork: '*' } } }));
    const override = await tools.resolveCLIConfigForCLI(temp, 'default', { config: overrideFile }, env);
    assert.equal(override.browser.remoteEndpoint.endpoint, 'ws://explicit.invalid/');
    fs.writeFileSync(overrideFile, JSON.stringify({ browser: { remoteEndpoint: remote, contextOptions: { ignoreHTTPSErrors: true } } }));
    await assert.rejects(tools.resolveCLIConfigForCLI(temp, 'default', { config: overrideFile }, env), /certificate verification is forbidden/);
    fs.writeFileSync(overrideFile, JSON.stringify({ browser: { remoteEndpoint: remote, launchOptions: { args: ['--ignore-certificate-errors'] } } }));
    await assert.rejects(tools.resolveCLIConfigForCLI(temp, 'default', { config: overrideFile }, env), /certificate verification is forbidden/);
    const noRemoteFile = path.join(temp, 'no-remote.json');
    fs.writeFileSync(noRemoteFile, '{"browser":{"browserName":"chromium"}}');
    const child = spawnSync(process.execPath, ['-e', `
      const {tools} = require(${JSON.stringify(bundle)});
      const {program} = require(${JSON.stringify(path.join(core, 'lib/utilsBundle.js'))});
      tools.decorateCliDaemonProgram(program);
      program.parse(['node', 'daemon', 'default', '--config', ${JSON.stringify(noRemoteFile)}]);
    `], { encoding: 'utf8', timeout: 10000, env: { ...process.env, PWTEST_DAEMON_SESSION_DIR: temp, PWTEST_SOCKETS_DIR: temp } });
    assert.equal(child.status, 1, child.stderr);
    assert.match(child.stdout + child.stderr, /host browser launch is disabled/);
    // Drive the actual pinned WebSocket transport through a simulated CONNECT
    // proxy. It must ignore NO_PROXY and reject a redirect without redialing.
    const savedEnv = { ...process.env };
    const originalConnect = net.connect;
    const requests = [];
    let connects = 0;
    class ProxySocket extends Duplex {
      _read() {}
      setTimeout() { return this; }
      setNoDelay() { return this; }
      setKeepAlive() { return this; }
      _write(data, encoding, callback) {
        const request = data.toString();
        requests.push(request);
        if (request.startsWith('CONNECT '))
          queueMicrotask(() => this.push('HTTP/1.1 200 Connection Established\r\n\r\n'));
        else if (request.startsWith('GET ')) queueMicrotask(() => {
          this.push('HTTP/1.1 302 Found\r\nLocation: ws://forbidden.invalid/\r\nContent-Length: 0\r\nConnection: close\r\n\r\n');
          this.push(null);
        });
        callback();
      }
    }
    try {
      Object.assign(process.env, { PW_CLI_REQUIRE_PROXY: '1', HTTPS_PROXY: 'http://nono:unit-test@127.0.0.1:40000', NO_PROXY: '*' });
      net.connect = options => {
        connects++;
        assert.deepEqual(options, { host: '127.0.0.1', port: 40000 });
        const socket = new ProxySocket();
        queueMicrotask(() => socket.emit('connect'));
        return socket;
      };
      await assert.rejects(server.WebSocketTransport.connect(undefined, 'ws://127.0.0.1:59323/', { followRedirects: true }), /302/);
      assert.equal(connects, 1);
      assert.match(requests[0], /^CONNECT 127\.0\.0\.1:59323 /);
      assert.ok(requests.some(request => request.startsWith('GET / ')));
    } finally {
      net.connect = originalConnect;
      for (const key of Object.keys(process.env)) if (!(key in savedEnv)) delete process.env[key];
      Object.assign(process.env, savedEnv);
    }
    console.log('PASS: pinned patches/config/overrides, TLS and host-launch guards, real control transport via proxy, redirect refusal');
  } finally {
    process.chdir(originalCwd);
    fs.rmSync(temp, { recursive: true, force: true });
  }
})().catch(error => { console.error(error); process.exitCode = 1; });
