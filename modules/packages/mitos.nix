{
  pkgs,
  ...
}:

{
  home.packages = [ pkgs.mitos-wrapped ];
  home.sessionVariables = {
    EDITOR = "ms";
    VISUAL = "ms";
  };

  xdg.configFile."mitos/config.toml".source = ../../dotfiles/mitos/config.toml;
  xdg.configFile."mitos/languages.toml".source = ../../dotfiles/mitos/languages.toml;
}
