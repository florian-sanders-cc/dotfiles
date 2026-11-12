# sb-write [--ports P[,P...]] [--] [cmd...]: run cmd (default: a bare fish)
# under the nono `write` profile — read-write project, LLM-provider network
# plus all host-loopback TCP services through the proxy. Policy lives in
# profiles/write.jsonc. Runs repo-audit afterwards.
function sb-write --description "nono write profile: read-write project, providers + trusted host loopback"
    # --stop-nonopt: in `sb-write --ports 3000 -- cmd --ports x`, the second
    # --ports belongs to cmd.
    argparse --stop-nonopt 'ports=+' -- $argv
    or return 22
    set -l tokens
    # Guarded: `string split` with no operands would read stdin.
    set -q _flag_ports; and set tokens (string split ',' -- $_flag_ports)
    for token in $tokens
        if not string match -qr '^[0-9]{1,5}$' -- "$token"; or test "$token" -lt 1 -o "$token" -gt 65535
            echo "sb-write: invalid port '$token' (expected 1-65535)" >&2
            return 22
        end
    end
    if set -q _flag_ports
        # Compatibility only: never translate this to raw --open-port grants.
        echo "sb-write: --ports is deprecated; all host-loopback TCP ports are already allowed through the policy proxy." >&2
    end

    test "$argv[1]" = --; and set -e argv[1]
    test (count $argv) -eq 0; and set argv (status fish-path) --no-config
    set -l project (pwd -P)
    nono run --profile write --allow-cwd -- $argv
    set -l sandbox_status $status
    echo ""
    echo "── repo-audit (post sb-write) ──────────────────────────────"
    repo-audit "$project"
    return $sandbox_status
end
