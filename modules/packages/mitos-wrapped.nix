# Shared by Home Manager and the agents VM. Keep these tools on the
# editor's PATH, not the global PATH.
{
  lib,
  symlinkJoin,
  makeWrapper,
  writeShellApplication,
  coreutils,
  yazi,
  mitos,
  nil,
  nixd,
  nixfmt,
  prettier,
  stylelint-ls,
  typescript,
  vscode-eslint,
  vscode-langservers-extracted,
  vtsls,
  oxlint,
  oxfmt,
}:

let
  # wc-language-server isn't in nixpkgs; HTML also uses the
  # vscode-html-language-server from vscode-langservers-extracted.
  editorTools = [
    nil
    nixd
    nixfmt
    prettier
    stylelint-ls
    typescript # Provides `tsc --lsp` for the tsgo server (since 7.0).
    vscode-eslint
    vscode-langservers-extracted
    vtsls
    oxlint
    oxfmt
  ];

  yaziPicker = writeShellApplication {
    name = "mitos-yazi";
    runtimeInputs = [
      coreutils
      yazi
    ];
    text = builtins.readFile ../../dotfiles/mitos/yazi-picker.bash;
  };
in
symlinkJoin {
  name = "mitos-wrapped";
  paths = [ mitos ];
  buildInputs = [ makeWrapper ];
  # FIXME: Remove once Herdr fixes graphics-query reply ordering, which
  # leaks Gi=31;OK into editor input. Disables Kitty/Sixel image previews.
  # https://github.com/herdrdev/herdr-app/issues/533
  postBuild = ''
    wrapProgram $out/bin/ms \
      --prefix PATH : ${lib.makeBinPath (editorTools ++ [ yaziPicker ])} \
      --set WEZTERM_EXECUTABLE 1
  '';
}
