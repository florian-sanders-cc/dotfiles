{
  lib,
  playwright-cli,
  writeShellApplication,
  runCommand,
  coreutils,
  gnugrep,
  socat,
  docker-client,
  util-linux,
}:

let
  cli = playwright-cli;
  version = cli.playwrightVersion;
  image = "localhost/pw-server:cli-${cli.version}-${builtins.substring 0 12 cli.sourceRevision}";
  imageContext = runCommand "pw-server-image-context" { } ''
    mkdir -p "$out"
    cp ${./Dockerfile} "$out/Dockerfile"
    cp ${./server-entry.cjs} "$out/server-entry.cjs"
    cp -r ${cli}/share/playwright-cli/server-core "$out/playwright-core"
  '';
in
writeShellApplication {
  name = "pw-server";
  runtimeInputs = [
    coreutils
    gnugrep
    socat
    docker-client
    util-linux
  ];
  text = ''
    readonly PW_SERVER_VERSION=${lib.escapeShellArg version}
    readonly PW_SERVER_IMAGE=${lib.escapeShellArg image}
    readonly PW_SERVER_PORT=${toString cli.controlPort}
    readonly PW_SERVER_CONTEXT=${lib.escapeShellArg (toString imageContext)}
    ${builtins.readFile ./server.bash}
  '';
  passthru = {
    inherit image imageContext;
    playwrightVersion = version;
  };
  meta = {
    description = "Host-only, no-egress Docker browser service for playwright-cli";
    platforms = lib.platforms.linux;
    mainProgram = "pw-server";
  };
}
