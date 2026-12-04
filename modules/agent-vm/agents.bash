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
  fetch                  Fetch raw agent/* branches from the VM (jj or git)
  resume <branch>        Open a Herdr review worktree from origin/<branch>
  fetch <branch>         Fetch and sign the branch from the VM (or its review handoff)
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

repo_context() {
  local dir="$PWD" backing_git
  # Don't fall back to Git if a JJ workspace exists but fails to load.
  while [[ $dir != / ]]; do
    if [[ -d $dir/.jj ]]; then
      backing_git=$(jj --color=never --ignore-working-copy git root)
      git_dir=("--git-dir=$backing_git")
      break
    fi
    dir=$(dirname "$dir")
  done
}

repo_git() { git --no-replace-objects "${git_dir[@]}" "$@"; }

valid_topic() {
  [[ $1 =~ ^[a-zA-Z0-9][a-zA-Z0-9._/-]*$ && $1 != HEAD && $1 != agent/* ]] \
    && git check-ref-format "refs/heads/$1"
}

origin_tip() {
  local ref="refs/heads/$1" rows oid name
  rows=$(repo_git ls-remote --exit-code --refs origin "$ref") || return
  while IFS=$'\t' read -r oid name; do
    if [[ $name == "$ref" ]]; then
      printf '%s\n' "$oid"
      return
    fi
  done <<< "$rows"
  return 1
}

review_handoff() {
  printf 'agent/review-%s\n' "$(printf '%s\n' "$1" "$2" | repo_git hash-object --stdin)"
}

resume_error() {
  printf 'agents resume: %s\n' "$*" >&2
  exit 1
}

resume_branch() (
  local topic="${1#agent/}"
  local -a git_dir=()
  valid_topic "$topic" || resume_error "Invalid branch name: $1"
  repo_context

  local url repo prefix="git://127.0.0.1:$AGENT_VM_GIT_PORT/"
  url=$(repo_git remote get-url agent) || resume_error 'Run agents remote first.'
  repo=${url#"$prefix"}
  [[ $url == "$prefix"* && $repo =~ ^[a-zA-Z0-9][a-zA-Z0-9._-]*$ ]] \
    || resume_error "Not an agents VM repo: $url"

  local base handoff review_ref="refs/agents/review/$topic" old folder
  base=$(origin_tip "$topic") || resume_error "Could not read origin/$topic."
  handoff=$(review_handoff "$topic" "$base")
  old=$(repo_git rev-parse --verify --quiet "$review_ref" || true)
  folder=$(vm_ssh "bash -s -- '$repo' '$topic' '$base' '$handoff'" <<'VM'
set -euo pipefail
export GIT_NO_REPLACE_OBJECTS=1
repo=$1 topic=$2 base=$3 handoff=$4
cd "$HOME/projects/$repo"
origin_ref="refs/remotes/origin/$topic"
git fetch --no-tags --no-recurse-submodules --no-write-fetch-head --refmap= \
  origin "+refs/heads/$topic:$origin_ref"
if [[ $(git rev-parse --verify "$origin_ref") != "$base" ]]; then
  echo "Host and VM disagree on origin/$topic; check the remotes and retry." >&2
  exit 1
fi

folder="$HOME/.herdr/worktrees/$repo/${handoff#agent/}"
if git show-ref --verify --quiet "refs/heads/$handoff"; then
  git merge-base --is-ancestor "$base" "refs/heads/$handoff" || {
    echo "$handoff no longer starts at the published branch." >&2
    exit 1
  }
  if [[ ! -e $folder ]]; then
    git worktree add "$folder" "$handoff" >&2
  elif [[ $(git -C "$folder" symbolic-ref HEAD) != "refs/heads/$handoff" \
    || $(git -C "$folder" rev-parse --show-toplevel) != "$folder" \
    || $(git -C "$folder" rev-parse --path-format=absolute --git-common-dir) \
      != "$(git rev-parse --path-format=absolute --git-common-dir)" ]]; then
    echo "Unexpected worktree at $folder." >&2
    exit 1
  fi
else
  mkdir -p "$(dirname "$folder")"
  git worktree add -b "$handoff" "$folder" "$base" >&2
fi
printf '%s\n' "$folder"
VM
  ) || resume_error 'Could not prepare the VM worktree.'
  repo_git update-ref "$review_ref" "$base" "${old:-${base//?/0}}"
  printf 'Review worktree: %s (%s)\n' "$folder" "$handoff"
  printf 'When the review fixes are ready, run: agents fetch %s\n' "$topic"

  local machine args space
  if ! machine=$(hc machine ls --json | jq -er \
    '[.machines[] | select(.via and .target == "/run/current-system/sw/bin/agents-ssh")] | first | .name'); then
    resume_error 'Worktree is ready. Register the VM with agents herdr, then run agents resume again.'
  fi
  space=$(herdr-app ls | jq -r --arg machine "$machine" --arg folder "$folder" \
    'first(.spaces[] | select(.machine == $machine and .folder == $folder) | .id) // empty') \
    || resume_error 'Worktree is ready. Open Herdr and run agents resume again.'
  if [[ -n $space ]]; then
    herdr-app "do" space.select --id "$space"
    return
  fi
  args=$(jq -cn --arg machine "$machine" --arg folder "$folder" --arg name "$topic" \
    '{machine: $machine, folder: $folder, name: $name}')
  herdr-app "do" space.new "$args" \
    || resume_error 'Worktree is ready. Open Herdr and run agents resume again.'
)

fetch_error() {
  printf 'agents fetch: %s\n' "$*" >&2
  exit 1
}

# Keep the raw remote ref for inspection. The two private refs remember the last
# raw/signed pair so that repeat fetches reuse the same signed commit IDs.
fetch_branch() (
  local topic="${1#agent/}"
  local -a git_dir=()
  valid_topic "$topic" || fetch_error "Invalid branch name: $1"
  repo_context

  jj_local_tip() {
    jj --ignore-working-copy log --no-graph -T 'commit_id ++ "\n"' \
      -r "bookmarks(exact:\"$topic\")"
  }

  local handoff="agent/$topic" dest="refs/heads/$topic"
  local saved_raw="refs/agents/source/$topic" saved_signed="refs/agents/signed/$topic"
  local review_ref="refs/agents/review/$topic" review_base published
  review_base=$(repo_git rev-parse --verify --quiet "$review_ref" || true)
  if [[ -n $review_base ]]; then
    handoff=$(review_handoff "$topic" "$review_base")
    saved_raw="refs/agents/review-source/${handoff#agent/}"
    saved_signed="refs/agents/review-signed/${handoff#agent/}"
    published=$(origin_tip "$topic") || fetch_error "Could not read origin/$topic."
    [[ $published == "$review_base" ]] \
      || fetch_error "origin/$topic moved. Start a new round with agents resume $topic."
  fi
  local raw="refs/remotes/agent/$handoff"
  repo_git fetch --no-tags --no-recurse-submodules --no-write-fetch-head --refmap= \
    agent "+refs/heads/$handoff:$raw"

  local source recorded_source recorded_signed current jj_tip zero worktrees
  source=$(repo_git rev-parse --verify "$raw")
  zero=${source//?/0}
  recorded_source=$(repo_git rev-parse --verify --quiet "$saved_raw" || true)
  recorded_signed=$(repo_git rev-parse --verify --quiet "$saved_signed" || true)
  current=$(repo_git rev-parse --verify --quiet "$dest" || true)
  [[ -z $recorded_source && -z $recorded_signed || -n $recorded_source && -n $recorded_signed ]] \
    || fetch_error "Incomplete adoption state for $topic."
  if [[ -n $review_base ]]; then
    repo_git merge-base --is-ancestor "$review_base" "$source" \
      || fetch_error "$handoff no longer starts at the published branch."
    if [[ -z $recorded_signed && -n $current ]]; then
      repo_git merge-base --is-ancestor "$current" "$review_base" \
        || fetch_error "Local $topic has unpublished work; leaving it alone."
    fi
  fi
  if [[ -z $review_base || -n $recorded_signed ]]; then
    [[ $current == "$recorded_signed" ]] \
      || fetch_error "Local $topic already exists or has moved; leaving it alone."
  fi
  if ((${#git_dir[@]})); then
    jj_tip=$(jj_local_tip)
    [[ $jj_tip == "$current" ]] \
      || fetch_error "JJ bookmark $topic differs from its Git ref; leaving it alone."
  fi
  if [[ -n $review_base && $source == "$review_base" && -z $recorded_source ]]; then
    printf '%s has no review commits yet.\n' "$handoff"
    return
  fi
  if [[ $source == "$recorded_source" ]]; then
    printf '%s is already up to date.\n' "$topic"
    return
  fi
  if [[ -n $recorded_source ]] && ! repo_git merge-base --is-ancestor "$recorded_source" "$source"; then
    fetch_error "VM branch $handoff was rebased or reset; leaving $topic alone."
  fi
  # Plumbing can move even a checked-out Git branch without updating its files.
  worktrees=$(repo_git worktree list --porcelain)
  if [[ $'\n'"$worktrees"$'\n' == *$'\n'"branch $dest"$'\n'* ]]; then
    fetch_error "Local $topic is checked out in a Git worktree; leaving it alone."
  fi

  local -a cutoff=(--not '--exclude=agent/*' --remotes --tags)
  [[ -z $review_base ]] || cutoff=("^$review_base")
  local -A unpublished=() signed=() will_sign=()
  local oid rows all_unpublished old new i parent msg_tree email author_date new_tip line
  local -a old_queue=() new_queue=() original_parents=() signed_parents=() \
    previous=() fields=() to_sign=() parent_args=()
  if [[ -n $recorded_source ]]; then
    previous=("^$recorded_source")
    old_queue=("$recorded_source")
    new_queue=("$recorded_signed")
    all_unpublished=$(repo_git rev-list "$source" "${cutoff[@]}")
    while IFS= read -r oid; do
      [[ -z $oid ]] || unpublished[$oid]=1
    done <<< "$all_unpublished"
  fi

  # Recover the mappings from the preserved parent graph, including earlier
  # commits that can reappear as parents of a new merge on the VM branch.
  for ((i = 0; i < ${#old_queue[@]}; i++)); do
    old=${old_queue[i]}
    new=${new_queue[i]}
    [[ $old != "$new" ]] || continue
    if [[ -n ${signed[$old]:-} ]]; then
      [[ ${signed[$old]} == "$new" ]] || fetch_error "Inconsistent adoption history for $topic."
      continue
    fi
    [[ -n ${unpublished[$old]:-} ]] \
      || fetch_error "An original Agent commit is now on a non-VM remote or tag; leaving $topic alone."
    signed[$old]=$new
    rows=$(repo_git show -s --format=%P "$old")
    read -r -a original_parents <<< "$rows"
    rows=$(repo_git show -s --format=%P "$new")
    read -r -a signed_parents <<< "$rows"
    [[ ${#original_parents[@]} == "${#signed_parents[@]}" ]] \
      || fetch_error "Inconsistent adoption history for $topic."
    old_queue+=("${original_parents[@]}")
    new_queue+=("${signed_parents[@]}")
  done

  # Validate the entire incoming graph before requesting any signatures. A
  # non-Agent child of a rewritten parent cannot retain its ID or signature.
  rows=$(repo_git rev-list --topo-order --reverse --parents "$source" "${previous[@]}" "${cutoff[@]}")
  while read -r -a fields; do
    oid=${fields[0]:-}
    [[ -n $oid ]] || continue
    email=$(repo_git show -s --format=%ae "$oid")
    if [[ -n $review_base ]]; then
      ((${#fields[@]} == 2)) || fetch_error "Review commit $oid is not linear; leaving $topic alone."
      [[ $email == agent@agents.local ]] \
        || fetch_error "Review commit $oid has author $email, not agent@agents.local; leaving $topic alone."
    fi
    if [[ $email == agent@agents.local ]]; then
      ((${#fields[@]} > 1)) || fetch_error "Refusing to adopt root commit $oid; fetch the upstream history first."
      will_sign[$oid]=1
      to_sign+=("$oid")
    else
      for parent in "${fields[@]:1}"; do
        if [[ -n ${signed[$parent]:-}${will_sign[$parent]:-} ]]; then
          fetch_error "Adoption would change non-Agent commit $oid ($email); leaving $topic alone."
        fi
      done
    fi
  done <<< "$rows"

  for oid in "${to_sign[@]}"; do
    rows=$(repo_git show -s --format=%P "$oid")
    read -r -a original_parents <<< "$rows"
    parent_args=()
    for parent in "${original_parents[@]}"; do
      parent_args+=(-p "${signed[$parent]:-$parent}")
    done
    msg_tree=$(repo_git rev-parse "$oid^{tree}")
    author_date=$(repo_git show -s --format=%aI "$oid")
    # Strip the raw object headers, preserving the original commit message.
    new=$(repo_git cat-file commit "$oid" | {
      while IFS= read -r line && [[ -n $line ]]; do :; done
      GIT_AUTHOR_DATE="$author_date" repo_git commit-tree -S "$msg_tree" "${parent_args[@]}" -F -
    })
    signed[$oid]=$new
  done
  new_tip=${signed[$source]:-$source}
  if [[ -n $current ]] && ! repo_git merge-base --is-ancestor "$current" "$new_tip"; then
    fetch_error "The signed result would not fast-forward $topic; leaving it alone."
  fi
  # Keep the signed branch and the recorded handoff in sync.
  {
    printf 'verify %s %s\n' "$raw" "$source"
    printf 'verify %s %s\n' "$review_ref" "${review_base:-$zero}"
    printf 'update %s %s %s\n' "$dest" "$new_tip" "${current:-$zero}"
    printf 'update %s %s %s\n' "$saved_raw" "$source" "${recorded_source:-$zero}"
    printf 'update %s %s %s\n' "$saved_signed" "$new_tip" "${recorded_signed:-$zero}"
  } | repo_git update-ref --stdin
  if ((${#git_dir[@]})); then
    jj --ignore-working-copy --config git.abandon-unreachable-commits=false git import
  fi
  printf '%s: fetched %s and signed %s new Agent commit(s).\n' "$topic" "$handoff" "${#to_sign[@]}"
)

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
  resume)
    (( $# == 1 )) || resume_error "Usage: agents resume <branch>"
    resume_branch "$1"
    ;;
  fetch)
    if (( $# == 1 )); then
      fetch_branch "$1"
    elif (( $# > 1 )); then
      fetch_error "Usage: agents fetch [branch]"
    elif jj root >/dev/null 2>&1; then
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
