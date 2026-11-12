# TODO: should we split into separate files & move random-labels.nix to overlay?
{
  inputs,
  ...
}:

{
  nixpkgs.overlays = [
    (
      _final: prev:
      let
        patchTuxedoDrivers =
          kernelPackages:
          kernelPackages.extend (
            _kernelFinal: kernelPrev: {
              tuxedo-drivers = kernelPrev.tuxedo-drivers.overrideAttrs (old: {
                # NixOS runs depmod after combining all kernel module packages.
                makeFlags = (old.makeFlags or [ ]) ++ [ "DEPMOD=true" ];
                postPatch = (old.postPatch or "") + ''
                  # Let recursive make inherit flags without shell expansion.
                  substituteInPlace Makefile \
                    --replace-fail '$(MAKEFLAGS)' "" \
                    --replace-fail 'make -C' '$(MAKE) -C'
                '';
              });
            }
          );
      in
      {
        linuxPackages_7_2 = patchTuxedoDrivers prev.linuxPackages_7_2;
        linuxPackages_latest = patchTuxedoDrivers prev.linuxPackages_latest;
        linuxPackages_zen = patchTuxedoDrivers prev.linuxPackages_zen;
      }
    )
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

      playwright-cli = prev.callPackage ./playwright-cli.nix { };

      zed-preview = prev.callPackage ./zed-preview.nix { };

      pi-handoff = prev.callPackage ./pi-handoff.nix { };

      nono = prev.nono.overrideAttrs (old: {
        buildInputs = (old.buildInputs or [ ]) ++ [ prev.aws-lc ];
      });
      # Paired versions (see the herdr-pr input in flake.nix): the desktop package
      # bakes in ${herdr-core}/bin, so callPackage resolves herdr-core from `final`.
      herdr-core = final.callPackage "${inputs.herdr-pr}/pkgs/by-name/he/herdr-core/package.nix" { };
      herdr-desktop =
        let
          # Terminal row height as a multiple of the font's own height (Herdr: 1.0,
          # kitty.nix: cell_height 140%). Not a Herdr setting (herdrdev/herdr-app#66
          # was closed by tightening rows instead), so it's patched into
          # font_cell_metrics(). Upstream's baseline term `- (height - face_height) / 2`
          # only absorbs rounding: with a taller row it pushes glyphs down by half the
          # extra height (text sat at the bottom of the cursor/selection). So keep that
          # term for the font's own rounded height and add half the extra on top, which
          # centers text and leaves 1.0 identical to upstream.
          lineHeight = "1.4";
        in
        (final.callPackage "${inputs.herdr-pr}/pkgs/by-name/he/herdr-desktop/package.nix" { }).overrideAttrs
          (old: {
            postPatch = (old.postPatch or "") + ''
              substituteInPlace src/terminal.rs \
                --replace-fail 'let height = face_height.round().max(1.0);' \
                               'let face_rounded = face_height.round().max(1.0); let height = (face_height * ${lineHeight}).round().max(1.0);' \
                --replace-fail 'let baseline_bottom = (gap * unit / 2.0 - descent * unit - (height - face_height) / 2.0).round();' \
                               'let baseline_bottom = (gap * unit / 2.0 - descent * unit - (face_rounded - face_height) / 2.0 + (height - face_rounded) / 2.0).round();'
            '';
            # terminal::tests asserts Ghostty's exact row heights, and the render tests
            # draw real frames; the unpatched package passes them in nixpkgs.
            doCheck = false;
          });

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

      nono = prev.nono.overrideAttrs (old: {
        buildInputs = (old.buildInputs or [ ]) ++ [ prev.aws-lc ];
      });

    })
  ];
}
