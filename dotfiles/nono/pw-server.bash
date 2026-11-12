# pw-server: HOST-side Playwright server in the official Docker image, for
# tests run by sandboxed agents (same idea as console's with-playwright-docker).
#
#   host tab:  cd <project>; pw-server          # foreground, Ctrl-C stops it
#   sandbox:   pnpm test                        # PLAYWRIGHT_WS_ENDPOINT is preset
#
# The nono profiles set PLAYWRIGHT_WS_ENDPOINT=ws://127.0.0.1:59323/ and the
# write profile may dial exactly that port. Keep it in sync with
# profiles/{plan,write}.jsonc.
#
# NO EGRESS: the container runs with --network none (loopback only), so the
# browser cannot be used to reach the internet from sb-write. Clients pass
# `exposeNetwork: '<loopback>'`, which tunnels the browser's localhost traffic
# back through the websocket to the CLIENT's loopback (vitest/dev server).
# The websocket itself leaves the container through a Unix socket in a
# bind-mounted dir; socat re-exposes it on the host's 127.0.0.1:59323.
#
#   sandbox ──tcp:59323──▶ socat (host) ──unix──▶ proxy ──▶ run-server:3000
#                                                  └── container, network none
#
# Packaged via writeShellApplication (nono.nix): the store copy is immutable,
# so an agent with write access to this repo can't change what the host runs.

port=59323

log() { printf '[pw-server] %s\n' "$*" >&2; }

if ! docker info >/dev/null 2>&1; then
  log "docker is not available (run this from a host tab, not a sandbox)"
  exit 1
fi

# Root package first, then a workspace package (e.g. packages/*/node_modules).
link=node_modules/playwright
if [[ ! -e $link ]]; then
  link=$(find . -maxdepth 4 -path '*/node_modules/playwright' -not -path '*/.pnpm/*' 2>/dev/null | head -n 1 || true)
fi
if [[ -z $link || ! -e $link/cli.js ]]; then
  log "no installed playwright package found under $PWD (install deps on the host first)"
  exit 1
fi
package=$(realpath "$link")
version=$(sed -nE 's/^[[:space:]]*"version":[[:space:]]*"([^"]+)".*/\1/p' "$package/package.json" | head -n 1 || true)
# pnpm: <store>/playwright@V/node_modules/playwright with deps as relative
# symlinks into the store → mount the whole store at the same path.
# npm/yarn: deps are siblings in node_modules.
mount=$(realpath "$package/..")
[[ $package == */.pnpm/* ]] && mount=$(realpath "$package/../../..")

sockdir=$(mktemp -d "${XDG_RUNTIME_DIR:-/tmp}/pw-server.XXXXXXXX")
container=""
cleanup() {
  [[ -n $container ]] && docker rm --force "$container" >/dev/null 2>&1
  rm -rf -- "$sockdir"
}
trap cleanup EXIT
trap 'exit 130' INT TERM

# Inside the container: run-server on its loopback, plus a tiny node proxy
# from the Unix socket to it. Rootless docker: container root = host user, so
# the socket is owned by us (no --user, which would map to a subuid).
proxy='
const net = require("net"), fs = require("fs");
const path = "/sock/pw.sock";
net.createServer((c) => {
  const u = net.connect(3000, "127.0.0.1");
  c.pipe(u).pipe(c);
  c.on("error", () => u.destroy());
  u.on("error", () => c.destroy());
}).listen(path, () => fs.chmodSync(path, 0o600));
'
# shellcheck disable=SC2016 # $PKG/$PROXY expand inside the container's sh
container=$(docker run --detach --init --ipc=host --network none \
  --env HOME=/tmp --env PKG="$package" --env PROXY="$proxy" \
  --volume "$mount:$mount:ro" --volume "$sockdir:/sock" \
  "mcr.microsoft.com/playwright:v$version-noble" \
  sh -c 'node "$PKG/cli.js" run-server --host 127.0.0.1 --port 3000 & exec node -e "$PROXY"')

for _ in $(seq 60); do
  [[ -S $sockdir/pw.sock ]] && break
  if [[ $(docker inspect --format '{{.State.Running}}' "$container" 2>/dev/null) != true ]]; then
    log "container exited:"; docker logs "$container" >&2 2>&1; exit 1
  fi
  sleep 0.5
done
[[ -S $sockdir/pw.sock ]] || { log "socket never appeared"; docker logs "$container" >&2 2>&1; exit 1; }

log "Playwright $version → ws://127.0.0.1:$port/ (no egress; Ctrl-C to stop)"
socat "TCP-LISTEN:$port,bind=127.0.0.1,reuseaddr,fork" "UNIX-CONNECT:$sockdir/pw.sock"
