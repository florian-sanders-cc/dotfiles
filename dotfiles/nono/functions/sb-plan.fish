# sb-plan [cmd...]: run cmd (default: a bare fish) under the nono `plan`
# profile — read-only project + writable .pi/, full internet. Policy lives in
# profiles/plan.jsonc; this adds the fail-closed checks a profile can't express.
function sb-plan --description "nono plan profile: read-only project + writable .pi/, full internet"
    set -l project (pwd -P)
    # Landlock grants are additive: a read-only workdir inside a writable root
    # would silently be writable. Refuse instead.
    for writable in /tmp "$HOME/.pi/agent" "$HOME/.claude" "$HOME/.local/state/agent-sandbox"
        set -l canonical (path resolve -- "$writable")
        if string match -qr -- '^'(string escape --style=regex -- "$canonical")'(/|$)' "$project"
            echo "sb-plan: project is inside a writable root: $canonical" >&2
            return 22
        end
    end
    # .pi is the one writable project path; never grant a symlink's target.
    if test -L "$project/.pi"
        echo "sb-plan: refusing symlinked $project/.pi" >&2
        return 22
    end
    mkdir -p -- "$project/.pi"; or return

    test "$argv[1]" = --; and set -e argv[1]
    # --no-config: host config.fish/conf.d (direnv, mise, multiplexer
    # autostart) is not meant to run inside the sandbox.
    test (count $argv) -eq 0; and set argv (status fish-path) --no-config
    nono run --profile plan --allow-cwd -- $argv
end
