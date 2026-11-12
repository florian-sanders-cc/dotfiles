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

  # Shared package defaults, not sandbox-owned server/version configuration.
  playwrightConfig = "${pkgs.playwright-cli}/${pkgs.playwright-cli.remoteConfigFile}";
in
{
  assertions = [
    {
      assertion = lib.versionAtLeast pkgs.nono.version "0.81.0";
      message = "The write profile requires nono >= 0.81.0 for proxy-only network namespaces; do not fall back to raw TCP port grants.";
    }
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

    ".local/state/agent-sandbox/plan/pw/config.json".source = playwrightConfig;
    ".local/state/agent-sandbox/write/pw/config.json".source = playwrightConfig;
  };

  # nono skips grants for nonexistent paths, so every granted state dir must
  # exist before the first `nono run`.
  home.activation.nonoStateDirs = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    run mkdir -p \
      "$HOME/.local/state/agent-sandbox/plan/tmp" "$HOME/.local/state/agent-sandbox/plan/cache" \
      "$HOME/.local/state/agent-sandbox/plan/pw/s" \
      "$HOME/.local/state/agent-sandbox/write/tmp" "$HOME/.local/state/agent-sandbox/write/cache" \
      "$HOME/.local/state/agent-sandbox/write/pw/s" \
      "$HOME/.pi/agent" "$HOME/.claude"
  '';
}
