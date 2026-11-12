const fs = require('node:fs');
const net = require('node:net');
const path = require('node:path');
const crypto = require('node:crypto');
const { spawn, execFileSync } = require('node:child_process');
const core = '/opt/playwright-core';
const home = process.env.HOME;
if (require(path.join(core, 'package.json')).version !== process.env.EXPECTED_PLAYWRIGHT_VERSION)
  throw new Error('Packaged server version mismatch');
if (crypto.createHash('sha256').update(fs.readFileSync(path.join(core, 'browsers.json'))).digest('hex') !== process.env.EXPECTED_BROWSERS_SHA256)
  throw new Error('Packaged browser manifest mismatch');
fs.mkdirSync(home, { recursive: true, mode: 0o700 });

// Import only public CA certificates, never keys/profiles. This trust DB lives
// in private container tmpfs and disappears on shutdown. Chromium uses NSS on
// Linux. Do NOT replace this with ignoreHTTPSErrors or certificate-error flags.
if (fs.existsSync('/sock/ca.pem')) {
  const certs = fs.readFileSync('/sock/ca.pem', 'utf8').match(/-----BEGIN CERTIFICATE-----[\s\S]+?-----END CERTIFICATE-----/g);
  if (!certs?.length) throw new Error('The proxy CA bundle contains no certificates');
  const db = path.join(home, '.pki/nssdb');
  fs.mkdirSync(db, { recursive: true, mode: 0o700 });
  execFileSync('certutil', ['-N', '--empty-password', '-d', `sql:${db}`]);
  let imported = 0;
  for (const pem of certs) {
    const cert = new crypto.X509Certificate(pem);
    if (!cert.ca) continue;
    const filename = path.join(home, 'ca.pem');
    fs.writeFileSync(filename, pem, { mode: 0o600 });
    execFileSync('certutil', ['-A', '-d', `sql:${db}`, '-n', cert.fingerprint256, '-t', 'C,,', '-i', filename]);
    fs.unlinkSync(filename);
    imported++;
  }
  if (!imported) throw new Error('The proxy trust bundle contains no CA certificates');
}
const server = spawn(process.execPath, [path.join(core, 'cli.js'), 'run-server', '--host', '127.0.0.1', '--port', '3000'], {
  stdio: ['pipe', 'pipe', 'inherit'],
});
let bridge;
let output = '';
server.stdout.on('data', data => {
  process.stdout.write(data);
  if (!bridge) output = (output + data.toString()).slice(-8192);
  if (!bridge && output.includes('Listening on ')) {
    bridge = net.createServer(client => {
      const upstream = net.connect(3000, '127.0.0.1');
      client.on('error', () => upstream.destroy());
      upstream.on('error', () => client.destroy());
      client.on('close', () => upstream.destroy());
      upstream.on('close', () => client.destroy());
      client.pipe(upstream).pipe(client);
    });
    bridge.on('error', error => { console.error(error); server.kill(); process.exitCode = 1; });
    bridge.listen('/sock/pw.sock', () => fs.chmodSync('/sock/pw.sock', 0o600));
  }
});
server.on('error', error => { console.error(error); process.exit(1); });
server.on('exit', code => { bridge?.close(); process.exit(code || 1); });
for (const signal of ['SIGINT', 'SIGTERM']) process.on(signal, () => {
  bridge?.close();
  server.kill(signal);
});
