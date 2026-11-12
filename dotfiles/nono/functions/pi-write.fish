# pi-write: pi in sb-write (nono `write` profile) + a sandbox-aware system
# prompt. --ports P[,P...] may appear anywhere (e.g. pi-write --model M
# --ports 3000) and is forwarded to sb-write; everything else goes to pi.
function pi-write --description "pi writing in sb-write (LLM-provider network only); --ports P[,P...]"
    argparse --ignore-unknown 'ports=+' -- $argv
    or return 22
    set -l ports
    for p in $_flag_ports
        set -a ports --ports "$p"
    end
    set -l prompt 'You are running in the nono "write" sandbox. LLM-provider traffic is allowed, but general internet access, including package downloads, is blocked.
Use installed tools and locally available dependencies. Do not attempt downloads or bypass sandbox restrictions.
When dependencies are missing, list their names, required versions (or state when unknown), and why they are needed. Ask the user to install them outside the sandbox.
State which work or tests remain blocked by missing dependencies.'
    sb-write $ports -- pi --append-system-prompt "$prompt" $argv
end
