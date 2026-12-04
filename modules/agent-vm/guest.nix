{
  config,
  lib,
  pkgs,
  vm,
  ...
}:

let
  user = "agent";
  home = "/home/${user}";
  projects = "${home}/projects";

  # Read-only mounts from the host.
  share = "/run/agent-share"; # tokens/, ssh/, pw/
  dot = "/run/agent-dotfiles"; # pi/, agents/, agent-vm/

  # Every pi extension except no-commit.ts: agents must commit here.
  piExtensions = [
    "activity-monitor"
    "copy-last-response"
    "edit-gate.ts"
    "plan-implement.ts"
    "session-rename.ts"
    "subagent"
  ];

  # Git credential helper: answers with the read-only forge tokens.
  gitCredential = pkgs.writeShellScript "agent-git-credential" ''
    [ "$1" = get ] || exit 0
    host=
    while IFS='=' read -r key value; do
      [ -z "$key" ] && break
      [ "$key" = host ] && host=$value
    done
    case "$host" in
      github.com) file=${share}/tokens/github; login=x-access-token ;;
      ${vm.gitlabHost}) file=${share}/tokens/gitlab; login=oauth2 ;;
      *) exit 0 ;;
    esac
    [ -r "$file" ] || exit 0
    printf 'username=%s\npassword=%s\n' "$login" "$(cat "$file")"
  '';

  # Refuse commits from the main checkout. Repos with their own
  # core.hooksPath (husky...) bypass this, it is only a guardrail.
  preCommit = pkgs.writeShellScript "pre-commit" ''
    if [ "$(git rev-parse --git-dir)" = "$(git rev-parse --git-common-dir)" ]; then
      echo "Commit from a worktree, not the main checkout:" >&2
      echo "  git worktree add ../<repo>.worktrees/<topic> -b agent/<topic>" >&2
      exit 1
    fi
  '';

  tokenEnv = ''
    [ -r ${share}/tokens/github ] && export GH_TOKEN="$(cat ${share}/tokens/github)"
    [ -r ${share}/tokens/gitlab ] && export GITLAB_TOKEN="$(cat ${share}/tokens/gitlab)"
    export GITLAB_HOST=${vm.gitlabHost}
  '';

  link = target: source: "L+ ${target} - - - - ${source}";
  dir = path: "d ${path} 0755 ${user} users -";
in
{
  system.stateVersion = lib.trivial.release;
  networking.hostName = "agents";
  time.timeZone = vm.timeZone;

  microvm = {
    hypervisor = "qemu";
    vcpu = vm.vcpu;
    mem = vm.memMiB;
    balloon = true; # free page reporting: unused RAM goes back to the host
    vsock.cid = vm.cid;

    # User-mode networking: internet out, nothing in except the forwards below.
    interfaces = [
      {
        type = "user";
        id = "usernet";
        mac = "02:00:00:00:00:01";
      }
    ];
    forwardPorts = [
      {
        from = "host";
        host.address = "127.0.0.1";
        host.port = vm.sshPort;
        guest.port = 22;
      }
      {
        from = "host";
        host.address = "127.0.0.1";
        host.port = vm.gitPort;
        guest.port = 9418;
      }
    ];

    shares = [
      {
        proto = "virtiofs";
        tag = "ro-store";
        source = "/nix/store";
        mountPoint = "/nix/.ro-store";
      }
      {
        proto = "virtiofs";
        tag = "agent-share";
        source = vm.shareSource;
        mountPoint = share;
        readOnly = true;
      }
    ]
    ++ lib.mapAttrsToList (name: source: {
      proto = "virtiofs";
      tag = "dot-${name}";
      inherit source;
      mountPoint = "${dot}/${name}";
      readOnly = true;
    }) vm.dotfiles;

    # Sparse images in /var/lib/microvms/agents (about 100 GB in total).
    writableStoreOverlay = "/nix/.rw-store";
    volumes = [
      {
        image = "home.img";
        mountPoint = "/home";
        size = 40 * 1024;
      }
      {
        image = "docker.img";
        mountPoint = "/var/lib/docker";
        size = 50 * 1024;
      }
      {
        image = "nix-store-overlay.img";
        mountPoint = config.microvm.writableStoreOverlay;
        size = 10 * 1024;
      }
    ];
  };

  users.users.${user} = {
    isNormalUser = true;
    uid = vm.uid; # must match the host user, so shared files are readable
    group = "users";
    extraGroups = [ "docker" ];
    shell = pkgs.fish;
    # Keep the herdr core (and agents' terminals) alive after you disconnect.
    linger = true;
  };

  services.openssh = {
    enable = true;
    authorizedKeysFiles = [ "${share}/ssh/authorized_keys" ];
    # Root fs is ephemeral: keep the host key on the /home volume.
    hostKeys = [
      {
        path = "/home/.ssh-host/ssh_host_ed25519_key";
        type = "ed25519";
      }
    ];
    settings = {
      PasswordAuthentication = false;
      KbdInteractiveAuthentication = false;
      PermitRootLogin = "no";
      AllowUsers = [ user ];
    };
  };

  # Read-only git server: the host fetches agent branches from here.
  services.gitDaemon = {
    enable = true;
    basePath = projects;
    exportAll = true;
    user = user;
    group = "users";
  };

  networking.firewall.allowedTCPPorts = [
    22
    9418
  ];

  virtualisation.docker.enable = true;

  programs.fish = {
    enable = true;
    shellInit = tokenEnv;
    interactiveShellInit = ''
      fish_add_path --path --prepend --move "${home}/.local/share/mise/shims"
    '';
  };
  environment.shellInit = tokenEnv;
  environment.shellAliases.claude-yolo = "claude --dangerously-skip-permissions";

  environment.sessionVariables = {
    EDITOR = "ms";
    VISUAL = "ms";
  };

  # Downloaded binaries (mise runtimes, playwright browsers).
  programs.nix-ld.enable = true;

  programs.git = {
    enable = true;
    config = {
      init.defaultBranch = "main";
      user.name = "Agent";
      user.email = "agent@agents.local";
      credential.helper = "${gitCredential}";
      core.hooksPath = "/etc/agent-git-hooks";
      # No SSH keys here: rewrite SSH remotes to HTTPS.
      url."https://github.com/".insteadOf = [
        "git@github.com:"
        "ssh://git@github.com/"
      ];
      url."https://${vm.gitlabHost}/".insteadOf = [
        "git@${vm.gitlabHost}:"
        "ssh://git@${vm.gitlabHost}/"
      ];
    };
  };
  environment.etc."agent-git-hooks/pre-commit".source = preCommit;

  nix.settings.experimental-features = [
    "nix-command"
    "flakes"
  ];
  # `nix shell nixpkgs#foo` uses the same nixpkgs as the host.
  nix.registry.nixpkgs.to = {
    type = "path";
    path = "${pkgs.path}";
  };

  environment.systemPackages = with pkgs; [
    pi-coding-agent
    claude-code
    gh
    glab
    git
    tuicr
    mitos-wrapped
    neovim
    jq
    ripgrep
    fd
    curl
    socat
    nodejs
    bun
    mise
    docker-compose
    playwright-cli
    pw-server
    herdr-core # `hc` server for the host herdr (agents herdr)
  ];

  # Guest side of each port forward: 127.0.0.1:<port> -> host vsock:<port>.
  systemd.services = lib.listToAttrs (
    map (
      port:
      lib.nameValuePair "host-port-${toString port}" {
        description = "Reach host port ${toString port} on localhost";
        wantedBy = [ "multi-user.target" ];
        serviceConfig = {
          ExecStart = "${lib.getExe pkgs.socat} TCP-LISTEN:${toString port},bind=127.0.0.1,reuseaddr,fork VSOCK-CONNECT:2:${toString port}";
          DynamicUser = true;
          Restart = "always";
          RestartSec = 2;
        };
      }
    ) vm.forwardedPorts
  );

  # Agent home: config links into the read-only dotfiles shares or Nix store.
  systemd.tmpfiles.rules = [
    "d /home/.ssh-host 0700 root root -"
    # /home is mounted after users are created: own the home dir explicitly.
    "d ${home} 0700 ${user} users -"
    (dir projects)
    (dir "${home}/.pi")
    (dir "${home}/.pi/agent")
    (dir "${home}/.pi/agent/extensions")
    (dir "${home}/.claude")
    (dir "${home}/.agents")
    (dir "${home}/.config")
    (dir "${home}/.config/mitos")
    (link "${home}/.config/mitos/config.toml" "${../../dotfiles/mitos/config.toml}")
    (link "${home}/.config/mitos/languages.toml" "${../../dotfiles/mitos/languages.toml}")
    (link "${home}/.pi/agent/agents" "${dot}/pi/agents")
    (link "${home}/.pi/agent/prompts" "${dot}/pi/prompts")
    (link "${home}/.pi/agent/skills" "${dot}/pi/skills")
    (link "${home}/.pi/agent/keybindings.json" "${dot}/pi/keybindings.json")
    (link "${home}/.pi/agent/APPEND_SYSTEM.md" "${dot}/pi/APPEND_SYSTEM.md")
    (link "${home}/.pi/agent/AGENTS.md" "${dot}/agent-vm/AGENTS.md")
    # Pi needs a writable copy; initialize it when missing.
    "C+ ${home}/.pi/agent/settings.json - - - - ${dot}/pi/settings.json"
    "z ${home}/.pi/agent/settings.json 0644 ${user} users -"
    (link "${home}/.agents/skills" "${dot}/agents/skills")
    (link "${home}/.claude/skills" "${dot}/agents/skills")
    (link "${home}/.claude/CLAUDE.md" "${dot}/agent-vm/AGENTS.md")
  ]
  ++ map (
    name: link "${home}/.pi/agent/extensions/${name}" "${dot}/pi/extensions/${name}"
  ) piExtensions;
}
