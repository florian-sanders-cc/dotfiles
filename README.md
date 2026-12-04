# nixos-config

WIP, very WIP

## Agent VM review rounds

For the first round, have the agent work on `agent/<branch>`. Run `agents fetch <branch>` on the host, then push the signed branch for review.

For feedback, run `agents resume <branch>` from the host repo with Herdr open. It starts a VM worktree from the current `origin/<branch>` and opens it in your `agents` machine in Herdr. Ask the agent to make and commit the fixes there. Run `agents fetch <branch>` on the host again and push normally. You don't need the first worktree.

Running `agents resume <branch>` again on the same published tip reopens the same handoff. If `origin/<branch>` has moved, it leaves the old handoff intact and creates a new one. `agents fetch` stops if the published tip moved or your local branch has diverged. It does not replace published commits.
