{
  config,
  lib,
  pkgs,
  inputs,
  currentUser,
  ...
}:

let
  cfg = config.agentVm;
  specs = import ../../config-specifications.nix;
  dotfiles = "${currentUser.homeDirectory}/.config/nixos-config/dotfiles";

  # Host-side state. `share/` is mounted read-only in the VM.
  stateDir = "${currentUser.homeDirectory}/.local/state/agent-vm";

  # SSH into the VM with no extra args: herdr's --via only works with a
  # bare command, so this has a stable path (/run/current-system/sw/bin).
  agentsSsh = pkgs.writeShellApplication {
    name = "agents-ssh";
    runtimeInputs = [ pkgs.openssh ];
    text = ''
      # The remote command is built by the caller on purpose.
      # shellcheck disable=SC2029
      exec ssh \
        -i ${lib.escapeShellArg "${stateDir}/id_ed25519"} \
        -p ${toString cfg.sshPort} \
        -o IdentitiesOnly=yes \
        -o ForwardAgent=no \
        -o StrictHostKeyChecking=accept-new \
        -o UserKnownHostsFile=${lib.escapeShellArg "${stateDir}/known_hosts"} \
        agent@127.0.0.1 "$@"
    '';
  };

  agentsCli = pkgs.writeShellApplication {
    name = "agents";
    runtimeInputs = with pkgs; [
      agentsSsh
      openssh
      git
      jq
      coreutils
      systemd
    ];
    text = ''
      readonly AGENT_VM_STATE=${lib.escapeShellArg stateDir}
      readonly AGENT_VM_GIT_PORT=${toString cfg.gitPort}
      ${builtins.readFile ./agents.bash}
    '';
  };
in
{
  imports = [ inputs.microvm.nixosModules.host ];

  options.agentVm = {
    enable = lib.mkOption {
      type = lib.types.bool;
      default = currentUser.name == specs.users.pro.name;
      description = "Run the `agents` micro-VM for autonomous coding agents.";
    };
    vcpu = lib.mkOption {
      type = lib.types.ints.positive;
      default = 8;
    };
    memMiB = lib.mkOption {
      type = lib.types.ints.positive;
      default = 24 * 1024;
    };
    forwardedPorts = lib.mkOption {
      type = lib.types.listOf lib.types.port;
      default = [ ];
      example = [
        3000
        5432
      ];
      description = ''
        Host loopback ports the VM can reach on its own localhost (over vsock).
        Use this for servers you start on the host with `with-secrets`.
      '';
    };
    gitlabHost = lib.mkOption {
      type = lib.types.str;
      default = "gitlab.corp.clever-cloud.com";
      description = "GitLab host the read-only token is used for.";
    };
    sshPort = lib.mkOption {
      type = lib.types.port;
      default = 2222;
    };
    gitPort = lib.mkOption {
      type = lib.types.port;
      default = 9418;
    };
    cid = lib.mkOption {
      type = lib.types.ints.between 3 4294967294;
      default = 3;
      description = "vsock context id of the VM.";
    };
  };

  config = lib.mkMerge [
    { microvm.host.enable = cfg.enable; }

    (lib.mkIf cfg.enable {
      microvm.vms.agents = {
        inherit pkgs;
        autostart = true;
        specialArgs.vm = {
          inherit (cfg)
            vcpu
            memMiB
            forwardedPorts
            gitlabHost
            sshPort
            gitPort
            cid
            ;
          uid = 1000;
          timeZone = config.time.timeZone;
          shareSource = "${stateDir}/share";
          dotfiles = {
            pi = "${dotfiles}/pi";
            agents = "${dotfiles}/agents";
            agentVm = "${dotfiles}/agent-vm";
          };
        };
        config = ./guest.nix;
      };

      # Low weight = the VM uses the whole machine when it is idle,
      # but yields to your apps (calls, screen sharing) under load.
      systemd.services = {
        "microvm@agents" = {
          overrideStrategy = "asDropin";
          serviceConfig = {
            CPUWeight = 20;
            IOWeight = 20;
          };
        };
        "microvm-virtiofsd@agents" = {
          overrideStrategy = "asDropin";
          serviceConfig.IOWeight = 20;
        };
      }
      # Host side of each port forward: vsock:<port> -> 127.0.0.1:<port>.
      // lib.listToAttrs (
        map (
          port:
          lib.nameValuePair "agent-vm-port-${toString port}" {
            description = "Forward host port ${toString port} into the agents VM";
            wantedBy = [ "multi-user.target" ];
            serviceConfig = {
              ExecStart = "${lib.getExe pkgs.socat} VSOCK-LISTEN:${toString port},reuseaddr,fork TCP:127.0.0.1:${toString port}";
              DynamicUser = true;
              Restart = "always";
              RestartSec = 2;
            };
          }
        ) cfg.forwardedPorts
      );

      boot.kernelModules = [ "vhost_vsock" ];

      # virtiofsd fails on missing dirs: create every shared dir before boot.
      systemd.tmpfiles.rules = map (d: "d ${d} 0700 ${currentUser.name} users -") [
        stateDir
        "${stateDir}/share"
        "${stateDir}/share/tokens"
        "${stateDir}/share/ssh"
        "${stateDir}/share/pw"
      ];

      environment.systemPackages = [
        agentsCli
        agentsSsh
      ];
    })
  ];
}
