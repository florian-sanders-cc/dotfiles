# Remote-only agent browser tooling

**Status: implementation with offline checks; NOT yet security-accepted.** The live
Docker/browser/nono acceptance matrix below is mandatory. It has not been run in
the write sandbox, which cannot access Docker or general internet destinations.
No system rebuild, update, image build/pull, or commit was performed.

## Components and version ownership

- `cli.nix`: pinned CLI source and npm dependency hash, metadata, remote defaults.
- `patch.cjs`: exact-match patches to the pinned CLI implementation. Disable
  implicit project/global configuration, host launches/installation, and attach
  the forwarding adapter. A changed upstream implementation fails patching.
- `client.bash`: immutable CLI wrapper hook; isolated daemon/socket/registry/output
  state. No Docker access or service startup.
- `client-network.cjs`: client-side SOCKS forwarding -> direct host networking or
  HTTP(S) CONNECT through the client's proxy. No third-party npm dependencies.
- `server.nix` / `server.bash`: independent host-only `pw-server` package.
- `Dockerfile` / `server-entry.cjs`: explicit image preparation and container-only
  server, Unix bridge and optional browser CA trust.
- nono profiles: filesystem/network capabilities and isolated state only.

Version flow is CLI source -> locked `playwright-core` -> server package/image.
The source really is CLI **0.1.15**, revision
`74d9bf144a96770b6295ceedecb07a2fd7e86775`, using
**1.62.0-alpha-2026-06-29**. The earlier `0.1.20` label did not change its source;
this refactor does not select a newer release. Build assertions compare the CLI
package and lockfile versions, declared Playwright dependencies, locked versions,
and installed core version.

The server consumes `playwright-cli.playwrightVersion` and `controlPort`, never a
project's dependencies/configuration or an independent version constant. Image
startup checks its version label and SHA-256 of the packaged browser manifest;
the container also checks its actual package and manifest before starting.
These are compatibility checks, not image authentication: the Docker daemon and
principals with Docker access are trusted. Do not run images supplied by agents.

## Prepare the image explicitly (host only)

An exact upstream alpha image's availability **could not be verified**: general
internet is blocked in this sandbox. No guessed upstream tag or nearby stable
image is used. Before choosing an upstream image, verify its actual package and
browser manifest, not just a version-looking tag. Official browser images do not
necessarily contain the corresponding server npm package.

The provided fallback avoids npm installation altogether: it copies the
unmodified `playwright-core` installed from the CLI's pinned npm lock/hash. Its
own `cli.js install --with-deps chromium firefox webkit` installs the revisions
in that exact package's `browsers.json`, during image preparation only.

After installing the Nix packages manually:

```sh
pw-server --image-context /absolute/path/to/new-pw-image-context
```

This exports a self-contained build context and prints the `docker build` command
with the exact version, browser-manifest hash and local image name. Supply a
reviewed **Node 24+ Debian bookworm base image pinned by SHA-256 digest** in the
printed command's `BASE_IMAGE` placeholder. The recipe refuses an unpinned base.
Resolve that digest on the host; no digest has been fabricated here. Image
preparation needs internet/package downloads and is a user action, not startup.
The Playwright package/revisions are pinned; OS packages installed with apt are
not a fully reproducible OS snapshot. Preserve the resulting image digest for
stronger image provenance.

Runtime uses `--pull never`, never `npx`, npm, browser installation, or image
building. An absent/mismatched image is an actionable startup error. Required
external preparation dependencies: Docker Engine/CLI (version not prescribed),
a digest-pinned Node 24+ bookworm base, apt's Playwright browser dependencies and
`libnss3-tools` (versions resolved by the chosen image repositories).

## Start, use, stop

Host terminal, any directory:

```sh
pw-server                     # foreground; Ctrl-C stops container + bridge
```

Another host terminal, `pi-plan`, or `pi-write`, any directory (no Node project):

```sh
playwright-cli open http://localhost:6006
playwright-cli snapshot
playwright-cli click 'getByRole("button", { name: "Example" })'
playwright-cli screenshot
playwright-cli close
```

Default configuration is the package's `remote.json`:

```json
{"browser":{"browserName":"chromium","remoteEndpoint":{"endpoint":"ws://127.0.0.1:59323/","exposeNetwork":"*","timeout":10000}}}
```

This is the pinned CLI's **actual** remote mechanism, not
`PLAYWRIGHT_WS_ENDPOINT`. Both `PLAYWRIGHT_MCP_CONFIG=/absolute/remote.json` and
`playwright-cli open --config=/absolute/remote.json` are explicit overrides. An
alternative configuration must deliberately specify `browser.remoteEndpoint`.
Include `exposeNetwork: "*"` if the alternative server also relies on forwarding.
Implicit `.playwright/cli.config.json` and global configs are not loaded. Local
launch, CDP/local-profile fallback and `install-browser` are disabled. Dashboard
commands that need a local browser are not supported. There is no host browser
compatibility directory, browser revision symlink, `playwright-driver`, or host
browser validation workaround.

The packaged wrapper uses `$XDG_STATE_HOME/playwright-cli/host` (falling back to
`~/.local/state/playwright-cli/host`). nono supplies its own profile's
`PW_CLI_STATE_ROOT`. Within nono it also hashes `NONO_CAP_FILE` into a session
scope: separate invocations cannot accidentally reuse daemons carrying an older
proxy's credentials/capabilities. Screenshots/snapshots default to that scope's
output directory; explicit output filenames remain available.

The service runs default `run-server` mode, **not** extension/reuse-browser or a
prelaunched shared browser. Inspection of this exact implementation shows a new
browser and SOCKS proxy per connection and disconnect cleanup. This must also be
verified concurrently in the live acceptance tests. Named CLI sessions are only
reusable within the creator's state scope. Close all sessions before exiting a
nono invocation: its proxy/CA lifetime ends with that invocation.

## Networking and the sandbox boundary

```text
Docker browser (--network none)
  -> Playwright SOCKS + WebSocket forwarding (exposeNetwork: "*")
  -> client-network.cjs in the CLI's daemon
  -> host networking OR nono's existing policy proxy (including host loopback)
```

Only `127.0.0.1:59323` is published, through host TCP -> mounted Unix socket ->
container loopback. No Docker published port, host network/IPC namespace, project,
home, browser profile or Docker-socket mount exists. Docker has a read-only root,
private IPC, private tmpfs, dropped capabilities and no-new-privileges. The only
bind mount is a private runtime socket directory, optionally containing public
CA material. Rootless Docker uses container root (mapped to the host user);
rootful Docker uses the host uid/gid. User-namespace remapping configurations
with incompatible socket ownership may fail closed and need separate validation.

`exposeNetwork` by itself does **not** enforce domain rules. In the installed
nono 0.81.0 source (`crates/nono-cli/src/proxy_runtime.rs`,
`crates/nono-proxy/src/{connect,server}.rs`):

- Linux Landlock V4+ applies TCP-port grants. Seccomp fallbacks have different
  limits; run `nono setup` and verify the live backend, not just the kernel version.
- Domain allowlists use nono's proxy. Plain domain rules permit opaque CONNECT;
  HTTP method/path rules use TLS interception. Raw `net.connect` does not consult
  `HTTP_PROXY` or `NO_PROXY` and cannot enforce those rules itself.
- TCP `connect_port` grants are **port-scoped, not host-scoped**. They cannot
  satisfy this boundary: mutable environment variables or a direct WebSocket
  could otherwise bypass the adapter. The write profile therefore removes raw
  port grants and enables top-level `linux.isolate.network`. nono must create a
  proxy-only user/network namespace or refuse startup. This also avoids a remote
  service on the proxy's own port becoming a raw-TCP bypass. It requires nono
  0.81.0's namespace feature and permitted unprivileged user/network namespaces.
  There is no insecure/degraded fallback.
- The write profile intentionally trusts **all TCP ports** on host-loopback
  addresses `localhost`, `127.0.0.1` and `[::1]` through its proxy. Bracketed
  IPv6 avoids nono 0.81.0 interpreting the final `:1` as a port suffix. No
  custom nono patch or raw TCP port grant is needed.

**Trust boundary:** every service on these addresses is trusted, including future
listeners. Dev servers, databases and admin APIs may expose files, credentials or
command execution. A local HTTP/SOCKS proxy or relay can bypass the external
allowlist. The policy does not claim to prevent that indirect access. LAN hosts,
other IPs and arbitrary names resolving locally are not automatically allowed.
This grants proxy-mediated TCP access, not UDP or host Unix-socket access.

Unmodified nono 0.81.0 is sufficient. The port-preservation patch and
patch-required builtin inheritance have been removed. No patched nono install is
needed. `sb-write` and `pi-write` no longer need `--ports`. Existing
`--ports P[,P...]` arguments remain validated, but are deprecated no-ops. They do
not open listen ports for sandbox processes.

The targeted adapter changes Playwright forwarding and its control WebSocket's
HTTP agent, not Node networking process-wide. It:

1. Rejects browser traffic to the control port, including aliases.
2. Sends host-loopback traffic on every port through the proxy too. The proxy
   grants these hosts all ports, not every host the same ports. The control
   WebSocket separately uses CONNECT through the proxy to `127.0.0.1:59323`,
   ignoring nono's generated loopback `NO_PROXY` defaults.
   Control redirects are disabled; an explicit alternative endpoint must also
   pass the proxy's destination policy.
3. Tunnels **all other** destinations (including raw IPs, IPv6, alternative
   loopback spellings and names resolving locally) via the client's proxy, without
   client-side DNS or a `NO_PROXY` wildcard escape.
4. Uses authenticated CONNECT when proxy URL credentials are supplied, and
   validates TLS when the proxy itself is HTTPS. Never logs proxy credentials.
5. Fails on proxy denial/error; never retries a direct destination. A restricted
   client without its proxy fails even for host-loopback destinations.

The write profile keeps its existing internet/domain/endpoint allowlist, permits
all ports on the explicit host-loopback addresses through that proxy, and
requires the proxy for all browser traffic. The plan profile remains unrestricted.
A different restricted nono profile should use the same proxy-only namespace,
set `PW_CLI_REQUIRE_PROXY=1` and choose its trusted hosts in proxy policy. Do not
copy raw `connect_port` grants.
Inside nono the adapter defaults to requiring a proxy unless explicitly opted
out (plan). These variables are integration settings, not an integrity boundary:
unsetting/replacing them must leave the OS namespace blocking direct egress.
The daemon itself, like arbitrary agent code, remains confined by nono.

Other HTTP tools must also use the proxy to reach host services. nono 0.81.0
generates loopback `NO_PROXY` defaults; the Playwright adapter ignores them. For
example, use `curl --noproxy "" http://127.0.0.1:6007` rather than direct TCP.
Raw TCP tools need an HTTP CONNECT tunnel; they cannot dial host services directly.

### HTTPS interception: actual browser trust

Node's `NODE_EXTRA_CA_CERTS` does **not** configure the Docker browser. Do not
set `ignoreHTTPSErrors`, `NODE_TLS_REJECT_UNAUTHORIZED=0`, or certificate-error
browser flags. The packaged CLI rejects certificate-disabling context/config
options and certificate-error launch arguments.

For a session whose policy requires intercepted HTTPS, obtain the **public PEM
bundle path** from that nono session's `NODE_EXTRA_CA_CERTS`/`SSL_CERT_FILE` (do not
print proxy variables/tokens). From a host terminal, stop the old service and run:

```sh
pw-server --ca-cert /absolute/path/to/current-session/intercept-ca.pem
```

The service copies only that public bundle into its runtime directory. Container
startup imports its CA certificates using `certutil` into Chromium's private NSS
trust DB under tmpfs. A malformed/no-CA bundle aborts startup. This covers the
default Chromium browser; interception trust for other browser engines is not
claimed. Ordinary nonintercepted HTTPS uses standard browser trust. Missing/stale
CA trust must yield a certificate error, never relaxed verification.

The CA is tied to nono's invocation. Restart the service with the current bundle
when that CA changes. A single service can trust a supplied public bundle with
multiple session CAs, but connections must still have independent browsers and
forwarding handlers. Importing a CA does not grant access to a policy proxy or
make a restricted session use another client's networking. Automatic CA exchange
or automatic service startup is intentionally not implemented.

## Validation and acceptance gate

### Offline checks (performed)

- Nix parse, `nixfmt --check`, standalone CLI/server package metadata evaluation.
- Source package/lock metadata: CLI 0.1.15 and Playwright alpha match.
- Both profiles validate with unmodified nono 0.81.0. Offline `nono why` queries
  allow all sampled loopback ports and deny external/LAN hosts on the same ports.
  These queries do not establish namespace or live proxy enforcement.
- `bash -n`, ShellCheck 0.11.0, generated launcher/wrapper shell syntax.
- Exact patches tested on a writable copy of the installed pinned core, using
  its actual config resolver: project config ignored, explicit override works,
  absent remote endpoint rejects host launch, and certificate-disabling options
  are rejected. The actual pinned control WebSocket transport was exercised over
  simulated CONNECT streams: `NO_PROXY=*` cannot bypass the proxy, and a 302
  response causes no second CONNECT even if its caller requested redirects.
- Sixteen adapter/state/profile/wrapper unit tests: host forwarding, all-port
  proxy-mediated loopback, deprecated `--ports` handling without raw TCP grants,
  domain/IP/IPv6 proxy routing, no `NO_PROXY` bypass, proxy denial/transport failure,
  malformed/missing proxy, control-port denial, buffered CONNECT data and separate
  proxy credentials, and distinct wrapper state for host/plan/write/invocations.
  These mock TCP and **do not prove OS or browser enforcement**.

Repeat using installed Node (24+ recommended):

```sh
node modules/packages/playwright/tests.cjs
node modules/packages/playwright/policy-tests.cjs
node modules/packages/playwright/pinned-tests.cjs /path/to/installed/playwright-core
bash -n modules/packages/playwright/{server,client}.bash
shellcheck -s bash modules/packages/playwright/{server,client}.bash
nixfmt --check modules/packages/playwright/*.nix
```

### Live acceptance (NOT RUN; required, not an optional follow-up)

Prerequisites: user-installed new Nix packages, prepared exact image, host Docker
access, a local test app on 6006, a second server on 6007, public HTTPS test
origins, an IPv6-only local listener, and nono invocations with controlled
domain/endpoint policies and public CA bundles. Do not run the launcher from
inside nono or grant Docker access.
Record commands, assertions, container inspection and browser/proxy logs.

| Test | Required result |
| --- | --- |
| Host, empty directory, no Node project/config | Open an internet page and local 6006 app; snapshot, click changing DOM, screenshot nonempty file, close |
| Working directory contains conflicting Playwright config | Package defaults still used; only explicit `--config` changes endpoint |
| Service stopped | Clear unavailable-service error; no browser process or download on host |
| Wrong/missing image; broken server; occupied control port | Actionable error, container/bridge cleanup; existing listener untouched |
| SIGINT / SIGTERM / container failure | Container, bridge process group and runtime directory removed; logs visible |
| Docker inspection | `NetworkMode=none`, private IPC, only runtime bind, no Docker socket/home/project; host browser PIDs absent (distinguish container PIDs visible in host `ps`) |
| Local-only restricted client | 6006 and 6007 succeed via proxy using localhost/127.0.0.1 and IPv6-only `[::1]` listeners; control endpoint as a page fails |
| Trusted local relay | Controlled relay can reach an otherwise denied origin; record this as an accepted trust-boundary consequence, not isolation |
| Restricted client | Disallowed external domain and direct IPv4/IPv6 IP fail, even at 6006/59323 or through aliases |
| Domain allowlist | Allowed domain succeeds; other domains fail; inspect proxy audit evidence |
| Redirect and subresources | Allowed page redirecting/fetching disallowed origin cannot load it; same for iframes, WebSockets and service workers |
| HTTP endpoint rule | Allowed HTTPS method/path succeeds; other method/path fails; redirect cannot escape |
| Interception CA absent/stale/correct | First two fail certificate validation; correct CA succeeds; no verification-disable flags |
| Concurrent host/plan/write and named sessions | Different browser PIDs/contexts and daemon sockets; cookies/pages do not cross; restricted connection cannot use unrestricted client's egress |
| Close unrestricted connection while restricted stays open | Restricted client's access remains restricted, not inherited or upgraded |
| Client disconnected; container-only TCP probes | Container cannot reach local host or internet on its own, IPv4 or IPv6 |
| Child unsets all proxy/nono variables or selects a different endpoint | Direct external/host-loopback TCP remains impossible in write's namespace; proxy permits local endpoints on any port but denies unlisted external hosts |
| Child sets a fake proxy on an external IP at the real proxy's port | Namespace has no route there; no bypass |
| Namespace setup unavailable | nono startup refuses, never silently falls back to raw port grants |

Use a genuinely local-only test policy too, not just the real write profile (which
intentionally permits LLM-provider domains). Except for the explicit relay test,
use local services without relays when testing external denials. Verify nono's
backend with its own diagnostics and direct TCP probes; do not infer isolation
from adapter unit tests.
If any case fails, this integration is **not accepted**. In particular NSS trust
and connection isolation must be demonstrated on the actual built browser image.

## Upgrades and troubleshooting

Upgrade only in `cli.nix`: source revision/hash, actual CLI version, npm hash and
the version asserted against the new lockfile. Review exact patch hooks and the
forwarding/server lifecycle implementation. Re-evaluate metadata, rerun offline
checks, export/prepare a new exact image and repeat the entire live matrix. Never
change only the version label or substitute a nearby browser revision.

- **Unavailable service:** start `pw-server` on the host, inspect foreground logs,
  verify loopback 59323 permission; no local fallback is attempted.
- **Missing/mismatched image:** export a new context from the same installed CLI;
  prepare explicitly. Do not let Docker pull a similarly named stable image.
- **Port conflict:** stop the previous service/listener; do not use host networking
  or bind to all interfaces. The launcher reserves loopback before Docker starts.
- **SOCKS/proxy error:** check the current nono proxy is alive, the destination is
  permitted, and the client has the intended session-scoped daemon. Use nono's
  audit logs; avoid dumping proxy URLs because they contain credentials.
- **Certificate error:** restart with the current public interception bundle.
  Node trust and browser NSS trust are separate. Never weaken verification.
- **Socket permission/length error:** check private runtime ownership and keep
  `PW_CLI_STATE_ROOT` short. Do not grant host runtime sockets/home broadly.
- **Old daemons:** close them in their original environment before changing policy;
  do not copy registry/socket state across host, plan, write or nono invocations.

Reference URLs (not fetched in this sandbox):
[Playwright remote connection](https://playwright.dev/docs/api/class-browsertype#browser-type-connect),
[Docker guidance](https://playwright.dev/docs/docker),
[MCR tag listing](https://mcr.microsoft.com/v2/playwright/tags/list),
[nono source](https://github.com/nolabs-ai/nono).
