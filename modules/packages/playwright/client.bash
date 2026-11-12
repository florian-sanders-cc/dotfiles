# Sourced by the immutable Nix wrapper, including when the CLI spawns a daemon.
# Separate host/profile state AND separate nono invocations: a daemon retains
# its creator's capabilities and proxy credentials for its entire lifetime.
umask 077
pw_root=${PW_CLI_STATE_ROOT:-${XDG_STATE_HOME:-$HOME/.local/state}/playwright-cli/host}
pw_scope=host
if [[ -n ${NONO_CAP_FILE:-} ]]; then
  pw_scope=$(printf '%s' "$NONO_CAP_FILE" | sha256sum)
  pw_scope=${pw_scope:0:16}
fi
export PWTEST_DAEMON_SESSION_DIR="$pw_root/$pw_scope/daemon"
export PWTEST_CLI_GLOBAL_CONFIG="$pw_root/$pw_scope/config"
export PWTEST_SERVER_REGISTRY="$pw_root/$pw_scope/registry"
export PWTEST_SOCKETS_DIR="$pw_root/s/$pw_scope"
export PLAYWRIGHT_MCP_OUTPUT_DIR=${PLAYWRIGHT_MCP_OUTPUT_DIR:-$pw_root/$pw_scope/output}
mkdir -p "$PWTEST_DAEMON_SESSION_DIR" "$PWTEST_CLI_GLOBAL_CONFIG" \
  "$PWTEST_SERVER_REGISTRY" "$PWTEST_SOCKETS_DIR" "$PLAYWRIGHT_MCP_OUTPUT_DIR"
unset pw_root pw_scope
