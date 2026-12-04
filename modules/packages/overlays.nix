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

      # Keep the nixpkgs herdr-core; only desktop needs a newer release.
      herdr-desktop =
        let
          version = "0.1.21";
        in
        if prev.lib.versionOlder prev.herdr-desktop.version version then
          prev.herdr-desktop.overrideAttrs (
            finalAttrs: old: {
              inherit version;
              src = final.fetchFromGitHub {
                owner = "herdrdev";
                repo = "herdr-app";
                tag = "v${finalAttrs.version}";
                fetchSubmodules = true;
                hash = "sha256-u9E+FTT43D1nOgHU1htZbwM8xqe7VrI2iyqVLNSBNlc=";
              };
              cargoHash = "sha256-o+FGd+1LlDLYLSI7ijxaXsqexUElvsDk0S8OSzGzXyo=";

              # 0.1.21 reworded the Settings message patched by nixpkgs 0.1.20.
              postPatch =
                builtins.replaceStrings
                  [ "A build from source: it updates with git, not here." ]
                  [ "This build updates with git." ]
                  old.postPatch;
            }
          )
        else
          prev.herdr-desktop;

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
