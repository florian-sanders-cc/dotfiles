// Only the Playwright SOCKS forwarding hook uses this adapter. Do not monkey
// patch net.connect: the browser-control WebSocket must remain independent.
const net = require('node:net');
const tls = require('node:tls');
const http = require('node:http');
const https = require('node:https');

function denied(message) {
  return Object.assign(new Error(message), { code: 'EACCES' });
}
function connect(host, port, secure = false) {
  return new Promise((resolve, reject) => {
    const socket = secure
      ? tls.connect({ host, port, servername: net.isIP(host) ? undefined : host, rejectUnauthorized: true })
      : net.connect({ host, port });
    const onError = error => { socket.destroy(); reject(error); };
    socket.once('error', onError);
    socket.setTimeout(10000, () => onError(Object.assign(new Error('Forwarding connection timed out'), { code: 'ETIMEDOUT' })));
    socket.once(secure ? 'secureConnect' : 'connect', () => {
      socket.removeListener('error', onError);
      socket.setTimeout(0);
      resolve(socket);
    });
  });
}
async function tunnel(proxy, host, port) {
  let url;
  try { url = new URL(proxy); } catch { throw denied('Invalid browser forwarding proxy URL'); }
  if (!['http:', 'https:'].includes(url.protocol))
    throw denied('Browser forwarding requires an HTTP(S) CONNECT proxy');
  const proxyHost = url.hostname.replace(/^\[|\]$/g, '');
  const authority = `${net.isIP(host) === 6 ? `[${host}]` : host}:${port}`;
  const auth = url.username || url.password
    ? `Proxy-Authorization: Basic ${Buffer.from(`${decodeURIComponent(url.username)}:${decodeURIComponent(url.password)}`).toString('base64')}\r\n`
    : '';
  const socket = await connect(proxyHost, Number(url.port || (url.protocol === 'https:' ? 443 : 80)), url.protocol === 'https:');
  return new Promise((resolve, reject) => {
    let header = Buffer.alloc(0);
    function cleanup() {
      socket.removeListener('data', onData);
      socket.removeListener('error', fail);
      socket.removeListener('end', onEnd);
      socket.setTimeout(0);
    }
    function fail(error) { cleanup(); socket.destroy(); reject(error); }
    function onEnd() { fail(denied('Browser forwarding proxy closed before CONNECT completed')); }
    function onData(chunk) {
      header = Buffer.concat([header, chunk]);
      const end = header.indexOf('\r\n\r\n');
      if (end < 0) {
        if (header.length > 16384) fail(denied('Oversized proxy response'));
        return;
      }
      const status = /^HTTP\/1\.[01] (\d{3})(?: |\r)/.exec(header.toString('latin1', 0, end + 2));
      if (!status || status[1] !== '200') {
        fail(denied(`Browser forwarding proxy denied CONNECT (${status?.[1] || 'invalid response'})`));
        return;
      }
      cleanup();
      // The SOCKS handler installs its data listener after this promise resolves.
      socket.pause();
      if (header.length > end + 4) socket.unshift(header.subarray(end + 4));
      resolve(socket);
      setImmediate(() => socket.resume());
    }
    socket.on('data', onData);
    socket.once('error', fail);
    socket.once('end', onEnd);
    socket.setTimeout(10000, () => fail(denied('Browser forwarding proxy CONNECT timed out')));
    socket.write(`CONNECT ${authority} HTTP/1.1\r\nHost: ${authority}\r\n${auth}\r\n`);
  });
}
async function createSocket(host, port, env = process.env) {
  // Reject ambiguous authorities, CRLF injection and alternate numeric forms.
  if (typeof host !== 'string' || !/^[a-zA-Z0-9._:-]+$/.test(host) || !Number.isInteger(port) || port < 1 || port > 65535)
    throw denied('Invalid browser forwarding destination');
  host = host.toLowerCase();
  // Never let a page reach the control service, even via an IP/domain alias.
  if (port === Number(env.PW_CLI_CONTROL_PORT || 59323))
    throw denied('Browser forwarding to the browser-control port is forbidden');
  const loopback = ['localhost', '127.0.0.1', '::1'].includes(host);
  const sandboxed = !!env.NONO_CAP_FILE;
  const proxy = env.HTTPS_PROXY || env.https_proxy || env.HTTP_PROXY || env.http_proxy;
  const requireProxy = env.PW_CLI_REQUIRE_PROXY === '1' || (sandboxed && env.PW_CLI_REQUIRE_PROXY !== '0');
  if (loopback) {
    // The proxy decides which loopback services this profile trusts.
    // Their own network namespace has no direct host-loopback access.
    const localHost = host === 'localhost' ? '127.0.0.1' : host;
    if (requireProxy) {
      if (!proxy) throw denied('Local browser forwarding requires the policy proxy');
      return tunnel(proxy, localHost, port);
    }
    return connect(localHost, port);
  }
  if (requireProxy && !proxy)
    throw denied('This client requires the policy-enforcing proxy; direct fallback is disabled');
  // In proxy mode ALL other destinations (including IPs/IPv6 and alternate
  // loopback spellings) are sent to the proxy. Never resolve them locally.
  if (proxy) return tunnel(proxy, host, port);
  return connect(host, port);
}
// Playwright's transport otherwise dials its control WebSocket directly and
// ignores proxy environment variables. Keep control traffic distinct from page
// traffic, but send it through the same scoped policy proxy in restricted mode.
function controlAgent(endpoint, fallback, env = process.env) {
  const requireProxy = env.PW_CLI_REQUIRE_PROXY === '1' || (!!env.NONO_CAP_FILE && env.PW_CLI_REQUIRE_PROXY !== '0');
  if (!requireProxy) return fallback;
  const url = new URL(endpoint);
  if (!['ws:', 'wss:'].includes(url.protocol)) throw denied('Control endpoint must be ws:// or wss://');
  const secure = url.protocol === 'wss:';
  const agent = secure ? new https.Agent({ keepAlive: false }) : new http.Agent({ keepAlive: false });
  agent.createConnection = (options, callback) => {
    const proxy = env.HTTPS_PROXY || env.https_proxy || env.HTTP_PROXY || env.http_proxy;
    if (!proxy) { queueMicrotask(() => callback(denied('Browser control requires the policy proxy'))); return; }
    const host = url.hostname.replace(/^\[|\]$/g, '');
    tunnel(proxy, host, Number(url.port || (secure ? 443 : 80))).then(socket => {
      if (!secure) { callback(null, socket); return; }
      const secured = tls.connect({ socket, servername: net.isIP(host) ? undefined : host, rejectUnauthorized: true });
      const fail = error => { secured.destroy(); callback(error); };
      secured.once('error', fail);
      secured.setTimeout(10000, () => fail(denied('Browser control TLS handshake timed out')));
      secured.once('secureConnect', () => {
        secured.removeListener('error', fail);
        secured.setTimeout(0);
        callback(null, secured);
      });
    }, callback);
  };
  return agent;
}
module.exports = { createSocket, controlAgent };
