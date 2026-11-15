{
  config,
  lib,
  pkgs,
  currentUser,
  ...
}:

{
  programs.git = {
    enable = true;
    signing.format = "openpgp";
    settings = {
      diff.algorithm = "histogram";
      diff.tool = "codediff";
      difftool = {
        prompt = false;
        codediff = {
          cmd = ''nvim "$LOCAL" "$REMOTE" +"CodeDiff file $LOCAL $REMOTE"'';
        };
      };
      merge.tool = "codediff";
      mergetool = {
        codediff = {
          cmd = ''nvim "$MERGED" -c "CodeDiff merge \"$MERGED\""'';
        };
      };
      transfer.fsckobjects = true;
      fetch.fsckobjects = true;
      receive.fsckObjects = true;
      pager = {
        difftool = true;
      };
      init.defaultBranch = "main";
      core = {
        editor = "nvim";
        excludesFile = "~/.gitignore";
        # Disable git hooks globally by pointing hooksPath at an immutable empty
        # store dir. Rationale: under the pi-write agent sandbox, $PWD (incl.
        # .git/hooks and .git/config) is a read-write mount, so an injected agent
        # can plant an executable .git/hooks/pre-commit that runs on the host —
        # unsandboxed — the next time *you* run git. nono/Landlock can't deny a
        # sub-path inside an allowed parent (deny-overlap is unenforceable; a
        # narrower --read is unioned away), so this is closed host-side instead.
        # We don't use hooks, so an empty hooksPath loses nothing.
        # CAVEAT: repo-local .git/config overrides this global setting and is also
        # writable by the agent — so `repo-audit` (fish) flags a local core.hooksPath
        # / core.fsmonitor. This handles the common case; repo-audit covers the rest.
        hooksPath = "${pkgs.emptyDirectory}";
      };
      user = {
        name = "Florian Sanders";
        email = currentUser.email;
      }
      // lib.optionalAttrs (builtins.hasAttr "signingKey" currentUser) {
        signingKey = currentUser.signingKey;
      };
      commit.gpgSign = lib.mkIf (builtins.hasAttr "signingKey" currentUser) true;
      commit.verbose = true;
      gpg.program = "${config.programs.gpg.package}/bin/gpg2";
      merge.conflictstyle = "zdiff3";
      pull.rebase = true;
      push.autoSetupRemote = true;
      tag.gpgSign = lib.mkIf (builtins.hasAttr "signingKey" currentUser) true;
    };
  };
  home.file.".gitignore".source = ../../dotfiles/gitignore;

  programs.jujutsu = {
    enable = true;
    settings = {
      user = {
        name = "Florian Sanders";
        email = currentUser.email;
      };
      signing = {
        behavior = "own";
        backend = "gpg";
      }
      // lib.optionalAttrs (builtins.hasAttr "signingKey" currentUser) {
        key = currentUser.signingKey;
      };
      ui = {
        diff-formatter = ":git";
        diff-editor = ":builtin";
        # VSCodium handles conflict resolution (jj resolve).
        merge-editor = "vscodium";
      };
    };
  };
}
