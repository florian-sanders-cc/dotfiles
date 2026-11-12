# Immutable host launcher. Version, image, port and context come from server.nix.
log() { printf '[pw-server] %s\n' "$*" >&2; }
die() { log "$*"; exit 1; }

if [[ ${1:-} == --help ]]; then
  printf '%s\n' 'pw-server [--ca-cert PUBLIC-CA-BUNDLE]' \
    'pw-server --image-context NEW-DIRECTORY' \
    'Foreground host-only service; Ctrl-C stops the container and bridge.'
  exit 0
fi
if [[ -n ${NONO_CAP_FILE:-} ]]; then
  die 'run pw-server from a host terminal, never from an agent sandbox'
fi
if [[ ${1:-} == --image-context ]]; then
  [[ $# == 2 ]] || die 'usage: pw-server --image-context NEW-DIRECTORY'
  [[ ! -e $2 ]] || die 'image context destination already exists'
  mkdir -m 700 -- "$2"
  cp -r "$PW_SERVER_CONTEXT/." "$2/"
  chmod -R u+w -- "$2"
  hash=$(sha256sum "$2/playwright-core/browsers.json")
  hash=${hash%% *}
  log "Context exported. Select a Node 24+ bookworm base BY DIGEST, then run:"
  printf 'docker build --build-arg BASE_IMAGE=\x27node@sha256:<reviewed-digest>\x27 --build-arg PLAYWRIGHT_VERSION=%q --build-arg BROWSERS_SHA256=%q --tag %q %q\n' \
    "$PW_SERVER_VERSION" "$hash" "$PW_SERVER_IMAGE" "$2"
  exit 0
fi
ca=''
if [[ ${1:-} == --ca-cert ]]; then
  [[ $# == 2 && -r $2 && -f $2 ]] || die '--ca-cert requires a readable public PEM bundle'
  ca=$(realpath -- "$2")
  shift 2
fi
[[ $# == 0 ]] || die 'unknown arguments; see pw-server --help'
docker info >/dev/null 2>&1 || die 'Docker is unavailable; run from a host terminal with Docker access'

# Runtime never pulls, builds, invokes npx, or installs packages.
docker image inspect "$PW_SERVER_IMAGE" >/dev/null 2>&1 || die "Image $PW_SERVER_IMAGE is not prepared. See pw-server --image-context and README.md."
actual=$(docker image inspect --format '{{ index .Config.Labels "org.local.pw-server.playwright-version" }}' "$PW_SERVER_IMAGE")
[[ $actual == "$PW_SERVER_VERSION" ]] || die "Image version mismatch: need $PW_SERVER_VERSION, found $actual"
hash=$(sha256sum "$PW_SERVER_CONTEXT/playwright-core/browsers.json")
hash=${hash%% *}
actual=$(docker image inspect --format '{{ index .Config.Labels "org.local.pw-server.browsers-sha256" }}' "$PW_SERVER_IMAGE")
[[ $actual == "$hash" ]] || die 'Image browser manifest mismatch; prepare the image from this package'

umask 077
sockdir=$(mktemp -d "${XDG_RUNTIME_DIR:-/tmp}/pw-server.XXXXXXXX")
container="pw-server-${sockdir##*.}"
bridge=''
logger=''
# shellcheck disable=SC2329 # Invoked by the EXIT trap.
cleanup() {
  rc=$?
  trap - EXIT
  [[ -z $bridge ]] || kill -- "-$bridge" 2>/dev/null || kill "$bridge" 2>/dev/null || true
  [[ -z $logger ]] || kill "$logger" 2>/dev/null || true
  docker rm --force "$container" >/dev/null 2>&1 || true
  [[ -z $bridge ]] || wait "$bridge" 2>/dev/null || true
  [[ -z $logger ]] || wait "$logger" 2>/dev/null || true
  rm -rf -- "$sockdir"
  exit "$rc"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
[[ -z $ca ]] || cp -- "$ca" "$sockdir/ca.pem"

# Reserve loopback before starting Docker. No SO_REUSEPORT, no wildcard bind.
setsid socat "TCP-LISTEN:$PW_SERVER_PORT,bind=127.0.0.1,reuseaddr,fork" "UNIX-CONNECT:$sockdir/pw.sock" &
bridge=$!
sleep 0.2
kill -0 "$bridge" 2>/dev/null || die "Cannot bind 127.0.0.1:$PW_SERVER_PORT (port conflict; see socat error above)"

# Rootless container root maps to the host user; rootful Docker uses our uid.
user="$(id -u):$(id -g)"
if docker info --format '{{json .SecurityOptions}}' | grep -q rootless; then
  user=0:0
fi
docker run --detach --pull never --name "$container" --init \
  --network none --ipc private --shm-size 1g \
  --cap-drop ALL --security-opt no-new-privileges --read-only --user "$user" \
  --tmpfs /tmp:rw,nosuid,nodev,size=2g,mode=1777 \
  --env HOME=/tmp/pw-home \
  --env EXPECTED_PLAYWRIGHT_VERSION="$PW_SERVER_VERSION" \
  --env EXPECTED_BROWSERS_SHA256="$hash" \
  --mount "type=bind,src=$sockdir,dst=/sock" \
  "$PW_SERVER_IMAGE" >/dev/null || die 'Docker startup failed'

ready=false
for ((attempt = 0; attempt < 120; attempt++)); do
  kill -0 "$bridge" 2>/dev/null || die 'Control bridge exited during startup'
  if [[ $(docker inspect --format '{{.State.Running}}' "$container") != true ]]; then
    docker logs "$container" >&2 2>&1 || true
    die 'Container exited before becoming ready'
  fi
  if [[ -S $sockdir/pw.sock ]] && \
    printf 'GET /json HTTP/1.0\r\n\r\n' | timeout 2 socat - "UNIX-CONNECT:$sockdir/pw.sock" 2>/dev/null | grep -q 'wsEndpointPath'; then
    ready=true
    break
  fi
  sleep 0.5
done
if [[ $ready != true ]]; then
  docker logs "$container" >&2 2>&1 || true
  die 'Service readiness timed out'
fi
log "Playwright $PW_SERVER_VERSION ready at ws://127.0.0.1:$PW_SERVER_PORT/"
log 'Docker network: none; independent browser per connection. Ctrl-C stops everything.'
docker logs --follow "$container" >&2 2>&1 &
logger=$!
while kill -0 "$bridge" 2>/dev/null; do
  if [[ $(docker inspect --format '{{.State.Running}}' "$container") != true ]]; then
    die 'Container stopped unexpectedly (see logs above)'
  fi
  sleep 1
done
die 'Control bridge exited unexpectedly'
