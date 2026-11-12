# sb-write [--ports P[,P...]] [--] [cmd...]: run cmd (default: a bare fish)
# under the nono `write` profile — read-write project, LLM-provider network
# only. Policy lives in profiles/write.jsonc. Runs repo-audit afterwards.
function sb-write --description "nono write profile: read-write project, LLM-provider network; --ports P[,P...]"
    # --stop-nonopt: in `sb-write --ports 3000 -- cmd --ports x`, the second
    # --ports belongs to cmd.
    argparse --stop-nonopt 'ports=+' -- $argv
    or return 22
    set -l open_ports
    set -l tokens
    # Guarded: `string split` with no operands would read stdin.
    set -q _flag_ports; and set tokens (string split ',' -- $_flag_ports)
    for token in $tokens
        if not string match -qr '^[0-9]{1,5}$' -- "$token"; or test "$token" -lt 1 -o "$token" -gt 65535
            echo "sb-write: invalid port '$token' (expected 1-65535)" >&2
            return 22
        end
        set -a open_ports --open-port "$token"
    end
    if test (count $open_ports) -gt 0
        # --open-port bypasses the filtering proxy: audit each service (ss -tlnp)
        # for relays/proxies/tunnels or destructive/message-sending endpoints.
        echo "sb-write: WARNING: opened TCP ports bypass provider filtering; audit each service." >&2
    end

    test "$argv[1]" = --; and set -e argv[1]
    test (count $argv) -eq 0; and set argv (status fish-path) --no-config
    set -l project (pwd -P)
    nono run --profile write --allow-cwd $open_ports -- $argv
    set -l sandbox_status $status
    echo ""
    echo "── repo-audit (post sb-write) ──────────────────────────────"
    repo-audit "$project"
    return $sandbox_status
end
