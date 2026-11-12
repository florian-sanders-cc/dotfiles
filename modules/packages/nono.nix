{
  config,
  lib,
  pkgs,
  currentUser,
  ...
}:

let
  nonoDotfiles = "${currentUser.homeDirectory}/.config/nixos-config/dotfiles/nono";
  link = path: config.lib.file.mkOutOfStoreSymlink "${nonoDotfiles}/${path}";

  # chromium-under-Landlock config for playwright-cli, one per profile (the
  # profiles point PLAYWRIGHT_MCP_CONFIG here). browserName=chromium avoids the
  # missing Google Chrome channel default; --no-sandbox because chromium's own
  # sandbox can't initialise under Landlock (nono is the sandbox);
  # --disable-crash-reporter silences denied crashpad writes.
  playwrightConfig = builtins.toJSON {
    browser = {
      browserName = "chromium";
      launchOptions.args = [
        "--no-sandbox"
        "--disable-crash-reporter"
      ];
    };
  };
in
{
  # Host-only: no-egress Dockerised Playwright server the sandboxes connect to
  # (ws://127.0.0.1:59323). Store copy on purpose (immutable: it runs
  # unsandboxed with docker access). docker itself comes from the system PATH.
  home.packages = [
    (pkgs.writeShellApplication {
      name = "pw-server";
      runtimeInputs = [
        pkgs.socat
        pkgs.coreutils
        pkgs.findutils
        pkgs.gnused
      ];
      text = builtins.readFile ../../dotfiles/nono/pw-server.bash;
    })
  ];

  home.file = {
    # Two self-contained profiles: `plan` and `write`.
    #   sb-plan  [cmd...]  ≈ nono run --profile plan  --allow-cwd -- cmd
    #   sb-write [cmd...]  ≈ nono run --profile write --allow-cwd -- cmd
    ".config/nono/profiles".source = link "profiles";

    # Fish autoload functions, wired per-file so nono doesn't own
    # ~/.config/fish/functions/.
    ".config/fish/functions/sb-plan.fish".source = link "functions/sb-plan.fish";
    ".config/fish/functions/sb-write.fish".source = link "functions/sb-write.fish";
    ".config/fish/functions/pi-plan.fish".source = link "functions/pi-plan.fish";
    ".config/fish/functions/pi-write.fish".source = link "functions/pi-write.fish";
    ".config/fish/functions/repo-audit.fish".source = link "functions/repo-audit.fish";

    ".local/state/agent-sandbox/plan/pw/config.json".text = playwrightConfig;
    ".local/state/agent-sandbox/write/pw/config.json".text = playwrightConfig;
  };

  # nono skips grants for nonexistent paths, so every granted state dir must
  # exist before the first `nono run`.
  home.activation.nonoStateDirs = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    run mkdir -p \
      "$HOME/.local/state/agent-sandbox/plan/tmp" "$HOME/.local/state/agent-sandbox/plan/cache" \
      "$HOME/.local/state/agent-sandbox/write/tmp" "$HOME/.local/state/agent-sandbox/write/cache" \
      "$HOME/.pi/agent" "$HOME/.claude"
  '';
}
