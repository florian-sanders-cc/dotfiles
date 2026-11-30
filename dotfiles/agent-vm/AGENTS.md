# Agent VM

You run inside a sandbox VM. You work alone. The user reviews your work later.

## Git workflow

- Projects live in `~/projects/<repo>`. Never edit the main checkout.
- Before any change, create a worktree:
  `git worktree add ../<repo>.worktrees/<topic> -b agent/<topic>`
- Always use the `agent/` branch prefix. The user only fetches `agent/*` branches.
- Commit often, with clear messages. A hook blocks commits in the main checkout.
- You cannot push. The user fetches your branches from this VM.
- To get a branch the user pushed: `git fetch origin <branch>`.

## Access

- `gh` and `glab` use read-only tokens. You can read issues, PRs and code. You cannot write.
- You have no SSH keys and no secrets. Do not look for them.
- Servers that need secrets run on the host. Some host ports are on your `localhost`.
  If a server is not reachable, ask the user to start it. Do not try to start it with fake secrets.
- Docker works here. Use it for tests (vitest, testcontainers...).
- You have no sudo. For a missing tool, use `nix shell nixpkgs#<tool>` or `mise`.

## Browser

- Use `playwright-cli` for browser tasks.
- Saved logins (Playwright storageState files) are in `/run/agent-share/pw/`.
  Load one with `playwright-cli state-load /run/agent-share/pw/<name>.json`.
