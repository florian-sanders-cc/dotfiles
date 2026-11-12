# pi-plan: pi in sb-plan (nono `plan` profile) + a sandbox-aware system prompt.
function pi-plan --description "pi planning in sb-plan (read-only project, full internet)"
    set -l prompt 'You are running in the nono "plan" sandbox. The project is read-only except for its .pi/ directory. General internet access is allowed.
Plan and inspect without modifying project files. Use .pi/ for plan state or temporary output.
Do not attempt to bypass sandbox restrictions. When implementation is needed, tell the user to run pi-write.'
    sb-plan pi --plan --append-system-prompt "$prompt" $argv
end
