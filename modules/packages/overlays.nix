# TODO: should we split into separate files & move random-labels.nix to overlay?
{
  inputs,
  ...
}:

{
  nixpkgs.overlays = [
    (final: prev: {
      neovim-nightly = inputs.neovim-nightly-overlay.packages.${prev.stdenv.hostPlatform.system}.default;

      tuxedo-control-center = prev.callPackage ./tuxedo-control-center.nix { };

      random-labels = prev.callPackage ./random-labels.nix { };

      stylelint-ls = prev.callPackage ./stylelint-ls.nix { };

      vscode-eslint = prev.callPackage ./vscode-eslint.nix { };

      gh-actions-ls = prev.callPackage ./gh-actions-ls.nix { };

      cem = prev.callPackage ./cem.nix { };

      wallpapers = prev.callPackage ./wallpapers.nix { };

      icons = prev.callPackage ./icons.nix { };

      niri-focus-or-run = prev.callPackage ./niri-focus-or-run.nix { };

      playwright-cli = final.callPackage ./playwright/cli.nix { };
      pw-server = final.callPackage ./playwright/server.nix { };

      zed-preview = prev.callPackage ./zed-preview.nix { };

      # Paired versions (see the herdr-pr input in flake.nix): the desktop package
      # bakes in ${herdr-core}/bin, so callPackage resolves herdr-core from `final`.
      herdr-core = final.callPackage "${inputs.herdr-pr}/pkgs/by-name/he/herdr-core/package.nix" { };
      herdr-desktop =
        (final.callPackage "${inputs.herdr-pr}/pkgs/by-name/he/herdr-desktop/package.nix" { }).overrideAttrs
          (
            finalAttrs: old: {
              # Ahead of the PR (0.1.15) for curly/dotted/dashed underlines (#984) and
              # the terminal_line_height setting (#962, set in herdr.nix).
              # Drop version/src/cargoDeps once herdr-pr packages >= 0.1.16.
              # zigDeps is reused as is: vendor/ghostty is the same commit as 0.1.15.
              version = "0.1.17";
              src = final.fetchFromGitHub {
                owner = "herdrdev";
                repo = "herdr-app";
                tag = "v${finalAttrs.version}";
                fetchSubmodules = true;
                hash = "sha256-gQSXyRU/+/KQ/RcleJw7MApKg25chSK6XkNbcOtSubo=";
              };
              cargoDeps = final.rustPlatform.fetchCargoVendor {
                inherit (finalAttrs) pname version src;
                hash = "sha256-/fXNPhHUt9WiBhVK+na+jF4yJpUrzyM+TdRRG/ELvPs=";
              };
              # 0.1.16 reads HERDR_TEST_TMPDIR in three of these files, so their
              # /var/tmp replace-fail would break; tests are off below anyway.
              postPatch =
                builtins.replaceStrings
                  [
                    "src/{mod_files.rs,mods.rs,mods/lifecycle_tests.rs,mods/render_tests.rs,update_notes.rs,window.rs}"
                  ]
                  [ "src/{mods/lifecycle_tests.rs,update_notes.rs,window.rs}" ]
                  (old.postPatch or "");
              # The PR's test setup targets 0.1.15 (see postPatch above); re-enable
              # along with dropping version/src/cargoDeps.
              doCheck = false;
            }
          );

      # Enable VA-API hardware video encoding for WebRTC + Vulkan rendering
      # See: https://wiki.archlinux.org/title/Chromium#Hardware_video_acceleration
      google-chrome = prev.google-chrome.override {
        commandLineArgs = [
          "--enable-features=AcceleratedVideoDecodeLinuxGL,AcceleratedVideoEncoder,VaapiIgnoreDriverChecks,WebRTCPipeWireCapturer,Vulkan,VulkanFromANGLE"
          "--disable-features=UseChromeOSDirectVideoDecoder"
          "--ignore-gpu-blocklist"
          "--use-angle=gl-egl"
        ];
      };

      ungoogled-chromium = prev.ungoogled-chromium.override {
        commandLineArgs = [
          "--enable-features=AcceleratedVideoDecodeLinuxGL,AcceleratedVideoEncoder,VaapiIgnoreDriverChecks,WebRTCPipeWireCapturer,Vulkan,VulkanFromANGLE"
          "--disable-features=UseChromeOSDirectVideoDecoder"
          "--ignore-gpu-blocklist"
          "--use-angle=gl-egl"
        ];
      };

      # mitos v0.2.1 lacks the aws-lc build inputs that upstream main added;
      # needed since nixpkgs (26.11pre) cargo-setup-hook exports AWS_LC_SYS_USE_SYSTEM=1
      mitos = (inputs.mitos.packages.${prev.stdenv.hostPlatform.system}.mitos).overrideAttrs (old: {
        buildInputs = (old.buildInputs or [ ]) ++ [ prev.aws-lc ];
        nativeBuildInputs = (old.nativeBuildInputs or [ ]) ++ [ prev.pkg-config ];
      });

      # Editor tools on mitos' PATH; shared by Home Manager and the agents VM.
      mitos-wrapped = final.callPackage ./mitos-wrapped.nix { };
    })
  ];
}
