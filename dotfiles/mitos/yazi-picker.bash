#!/usr/bin/env bash
set -euo pipefail
umask 077

# Each invocation owns its chooser file, including concurrent editor sessions.
tmp=$(mktemp -d "${XDG_RUNTIME_DIR:-${TMPDIR:-/tmp}}/mitos-yazi.XXXXXXXX")
trap 'rm -rf -- "$tmp"' EXIT
trap 'exit 130' INT
trap 'exit 143' HUP TERM

# Mitos captures stdout for :open. Send the interactive UI to the real TTY.
yazi --chooser-file="$tmp/selected" "$PWD" > /dev/tty

if [[ ! -s "$tmp/selected" ]]; then
    # Abort expansion rather than passing an empty path to :open.
    exit 130
fi
mapfile -t selected < "$tmp/selected"
if (( ${#selected[@]} != 1 )); then
    printf 'Mitos: choose one file at a time in Yazi.\n' >&2
    exit 2
fi
path=${selected[0]}
if [[ -z "$path" ]]; then
    exit 130
fi
if [[ "$path" != /* ]]; then
    path="$PWD/$path"
fi
# Expansion is one Mitos argument. Do not shell-quote or interpolate the path.
printf '%s' "$path"
