{
  config,
  lib,
  pkgs,
  ...
}:

let
  # Merged into settings.json on activation. Not linked: the app writes that file
  # itself (zoom keys, theme picker), so a read-only store link would break it.
  settings = {
    font_size = 16;
    # Row height multiplier (Herdr >= 0.1.16, default 1.0, clamped to 0.8..2);
    # 1.4 matches kitty.nix's cell_height 140%.
    terminal_line_height = 1.4;
    # Terminal text weight (Herdr >= 0.1.16, default 500); bold stays at 700.
    # 300 = Light, as in ghostty's config.
    font_weight = 300;
  };
  settingsPatch = pkgs.writeText "herdr-app-settings.json" (builtins.toJSON settings);

  # Herdr TUI's `Ctrl+B e` for Desktop: dumps a terminal's scrollback (`hc read`)
  # to a temp file and opens it in $VISUAL/$EDITOR (ms, from mitos.nix).
  scrollbackEditor = pkgs.writeShellApplication {
    name = "herdr-scrollback-editor";
    runtimeInputs = with pkgs; [
      coreutils
      jq
      herdr-core
      herdr-desktop # `herdr-app do pane.close` to close its own tab
    ];
    text = builtins.readFile ../../dotfiles/herdr-app/scripts/scrollback-editor.bash;
  };
  modDir = ../../dotfiles/herdr-app/mods/scrollback-editor;
in
{
  # herdr-desktop finds herdr-core by store path; herdr-core is installed too so
  # `hc` is on PATH for scripts.
  home.packages = [
    pkgs.herdr-desktop
    pkgs.herdr-core
    scrollbackEditor
  ];

  # Individual files only: the app writes its own files (jsconfig.json, .d.ts)
  # into the app home and mod folders.
  #
  # keys.json is a full copy of the defaults plus our bindings: Herdr never merges
  # into an edited keys file, so new default shortcuts must be added here by hand.
  # The reset escape hatch (ctrl-alt-shift-escape) moves it aside; rebuild to restore.
  # Sets only our keys; everything else in settings.json stays the app's/yours.
  home.activation.herdrAppSettings = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    herdr_settings="${config.xdg.configHome}/herdr-app/settings.json"
    run mkdir -p "$(dirname "$herdr_settings")"
    if [[ ! -e "$herdr_settings" ]]; then
      run cp ${settingsPatch} "$herdr_settings"
      run chmod u+w "$herdr_settings"
    elif herdr_merged="$(${lib.getExe pkgs.jq} -s '.[0] * .[1]' "$herdr_settings" ${settingsPatch})"; then
      if [[ -z "''${DRY_RUN:-}" ]]; then
        printf '%s\n' "$herdr_merged" >"$herdr_settings"
      fi
    else
      warnEcho "herdr-app: $herdr_settings isn't valid JSON; font_size not applied"
    fi
  '';

  # herdr-core hardcodes TERM=xterm-256color, which lacks Smulx, so TUIs (mitos,
  # neovim) fall back to straight underlines. The renderer is libghostty, so
  # advertise Ghostty's terminfo (undercurl, colored underlines) in Herdr panes.
  # HC_TERMINAL_SOCKET is only set inside Herdr terminals.
  programs.fish.interactiveShellInit = ''
    if set -q HC_TERMINAL_SOCKET
        set -gx TERM xterm-ghostty
    end
  '';

  xdg.configFile."herdr-app/keys.json".source = ../../dotfiles/herdr-app/keys.json;
  xdg.configFile."herdr-app/mods/scrollback-editor/mod.json".source = "${modDir}/mod.json";
  xdg.configFile."herdr-app/mods/scrollback-editor/main.js".source =
    pkgs.replaceVars "${modDir}/main.js"
      {
        helper = lib.getExe scrollbackEditor;
      };
}
