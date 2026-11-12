# Opens a Herdr terminal's retained scrollback in $VISUAL/$EDITOR (Herdr TUI's Ctrl+B e).
# Started by the scrollback-editor Desktop mod in a new tab; the temp file is removed on exit.
# Body of a writeShellApplication: runs under `set -euo pipefail`, no shebang.
#
# Usage: herdr-scrollback-editor [--close-pane] <terminal>
#   --close-pane  on exit, focus <terminal> again and close the Desktop pane this runs in
#                 (found by $HC_TERMINAL_ID).
#                 Desktop wraps the command as `fish -ic '…; exec fish -i'`, so without it
#                 the tab would stay open as a shell after the editor quits.

close_pane=false
if [[ "${1:-}" == "--close-pane" ]]; then
  close_pane=true
  shift
fi
source_terminal="${1:?usage: herdr-scrollback-editor [--close-pane] <terminal>}"
lines="${HERDR_SCROLLBACK_LINES:-100000}"

dir="$(mktemp -d "${XDG_RUNTIME_DIR:-/tmp}/herdr-scrollback.XXXXXX")"
file="$dir/scrollback-${source_terminal}.txt"

close_own_pane() {
  [[ "$close_pane" == true && -n "${HC_TERMINAL_ID:-}" ]] || return 0
  local pane
  pane="$(herdr-app ls 2>/dev/null |
    jq -r --arg t "$HC_TERMINAL_ID" '[.spaces[].tabs[].terminals[] | select(.terminal == $t) | .pane][0] // empty')" || return 0
  [[ -n "$pane" ]] || return 0
  # Back to the source terminal first (switches tab), so closing ours can't land elsewhere.
  herdr-app "do" pane.focus "$(jq -cn --arg t "$source_terminal" '{terminal: $t}')" >/dev/null 2>&1 || true
  # Ends this terminal (SIGHUP to us); the temp dir is already gone by then.
  herdr-app "do" pane.close "$(jq -cn --arg p "$pane" '{pane: $p}')" >/dev/null 2>&1 || true
}

cleanup() {
  rm -rf -- "$dir"
  close_own_pane
}
trap cleanup EXIT
trap 'exit 130' HUP INT TERM

fail() {
  printf 'herdr-scrollback-editor: %s\n' "$1" >&2
  read -r -p 'Press Enter to close' _ || true
  exit 1
}

if ! json="$(hc read "$source_terminal" --json --lines "$lines")"; then
  fail "hc read $source_terminal failed"
fi

if ! jq -r '.text' <<<"$json" >"$file"; then
  fail "could not parse hc read output"
fi

# `why` set: a full-screen program is active, so Core returned only the screen.
# (complete=false alone just means Core kept less history than requested: open silently.)
why="$(jq -r '.why // empty' <<<"$json")"
if [[ -n "$why" ]]; then
  printf 'Only the screen of %s is available (%s).\n' "$source_terminal" "$why" >&2
  answer=""
  read -r -p 'Open anyway? [y/N] ' answer || true
  [[ "$answer" == [yY]* ]] || exit 0
fi

# Not exec'd: the EXIT trap must run after the editor quits.
"${VISUAL:-${EDITOR:-ms}}" "$file"
