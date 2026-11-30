# Host CLI for the agents micro-VM.
# AGENT_VM_STATE and AGENT_VM_GIT_PORT come from Nix.
# SSH options live in agents-ssh (also used by herdr).

key="$AGENT_VM_STATE/id_ed25519"

usage() {
  cat <<EOF
Usage: agents <command> [args]

  shell                  Open a shell in the VM (default)
  herdr                  Add the VM as the "agents" machine in herdr
  ssh [cmd...]           Run a command in the VM over SSH
  clone <url> [name]     Clone a repo into ~/projects in the VM (HTTPS)
  remote [name]          Add the "agent" remote to the current host repo
  fetch                  Fetch agent/* branches from the VM (jj or git)
  token github|gitlab    Store a read-only forge token for the VM
  pw-dir                 Print the dir for Playwright storageState handoffs
  status                 Show the VM service status
EOF
}

ensure_key() {
  if [ ! -f "$key" ]; then
    ssh-keygen -q -t ed25519 -N "" -C "agent-vm" -f "$key"
  fi
  local authorized="$AGENT_VM_STATE/share/ssh/authorized_keys"
  if ! cmp -s "$key.pub" "$authorized"; then
    install -m 600 "$key.pub" "$authorized"
  fi
}

vm_ssh() {
  ensure_key
  agents-ssh "$@"
}

repo_name() {
  basename "$(git rev-parse --show-toplevel)"
}

cmd="${1:-shell}"
shift || true

case "$cmd" in
  shell)
    vm_ssh
    ;;
  herdr)
    ensure_key
    # herdr needs a bare command: use the stable system path, not the store.
    hc machine add --via /run/current-system/sw/bin/agents-ssh --name agents
    echo "Done. Start an agent, then attach to it (ctrl+\\ detaches):"
    echo "  hc run --bg --no-parent --on agents --cwd /home/agent/projects/<repo> --name <topic> claude-yolo"
    echo "  hc attach agents/<topic>"
    ;;
  ssh)
    vm_ssh "$@"
    ;;
  clone)
    url="${1:?Usage: agents clone <url> [name]}"
    name="${2:-$(basename "$url" .git)}"
    vm_ssh "git clone $(printf %q "$url") \$HOME/projects/$(printf %q "$name")"
    echo "Cloned into the VM. In your host checkout, run: agents remote $name"
    ;;
  remote)
    name="${1:-$(repo_name)}"
    url="git://127.0.0.1:$AGENT_VM_GIT_PORT/$name"
    if git remote get-url agent >/dev/null 2>&1; then
      git remote set-url agent "$url"
    else
      git remote add agent "$url"
    fi
    echo "agent -> $url"
    ;;
  fetch)
    if jj root >/dev/null 2>&1; then
      jj git fetch --remote agent --branch 'glob:agent/*'
    else
      git fetch agent '+refs/heads/agent/*:refs/remotes/agent/agent/*'
    fi
    ;;
  token)
    forge="${1:?Usage: agents token github|gitlab}"
    case "$forge" in
      github | gitlab) ;;
      *) echo "Unknown forge: $forge" >&2; exit 1 ;;
    esac
    read -rsp "Read-only $forge token: " token
    echo
    umask 077
    printf '%s' "$token" >"$AGENT_VM_STATE/share/tokens/$forge"
    echo "Saved. New shells in the VM pick it up."
    ;;
  pw-dir)
    echo "$AGENT_VM_STATE/share/pw  (VM: /run/agent-share/pw)"
    ;;
  status)
    systemctl status microvm@agents --no-pager
    ;;
  -h | --help | help)
    usage
    ;;
  *)
    usage >&2
    exit 1
    ;;
esac
