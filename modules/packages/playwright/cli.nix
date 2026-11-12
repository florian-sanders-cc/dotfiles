{
  lib,
  buildNpmPackage,
  fetchFromGitHub,
  makeWrapper,
  jq,
  nodejs,
  coreutils,
}:

let
  version = "0.1.15";
  sourceRevision = "74d9bf144a96770b6295ceedecb07a2fd7e86775";
  playwrightVersion = "1.62.0-alpha-2026-06-29";
  controlPort = 59323;
  remoteConfig = {
    browser = {
      browserName = "chromium";
      remoteEndpoint = {
        endpoint = "ws://127.0.0.1:${toString controlPort}/";
        exposeNetwork = "*";
        timeout = 10000;
      };
    };
  };
in
buildNpmPackage {
  pname = "playwright-cli";
  inherit version;

  src = fetchFromGitHub {
    owner = "microsoft";
    repo = "playwright-cli";
    rev = sourceRevision;
    hash = "sha256-M0NZ7h1kSIsxktMWe5n75LDc+MHZvSq6b+iRx6opakU=";
  };
  npmDepsHash = "sha256-ZrO8yIqMYMQUlsQraejVgKRZ7klC5/8UsV3/H1EqYtA=";
  nativeBuildInputs = [
    makeWrapper
    jq
  ];
  dontNpmBuild = true;
  env.PLAYWRIGHT_SKIP_BROWSER_DOWNLOAD = "1";

  passthru = {
    inherit
      playwrightVersion
      sourceRevision
      controlPort
      remoteConfig
      ;
    remoteConfigFile = "share/playwright-cli/remote.json";
  };

  # Not postPatch: the npm-deps fetcher runs that hook without jq/node.
  preInstall = ''
    test "$(jq -r .version package.json)" = '${version}'
    test "$(jq -r '.packages[""].version' package-lock.json)" = '${version}'
    test "$(jq -r '.packages["node_modules/playwright-core"].version' package-lock.json)" = '${playwrightVersion}'
    test "$(jq -r '.dependencies["playwright-core"]' package.json)" = '${playwrightVersion}'
    test "$(jq -r '.dependencies.playwright' package.json)" = '${playwrightVersion}'
    test "$(jq -r '.packages["node_modules/playwright"].version' package-lock.json)" = '${playwrightVersion}'
    test "$(jq -r .version node_modules/playwright-core/package.json)" = '${playwrightVersion}'
  '';

  postInstall = ''
    core="$out/lib/node_modules/@playwright/cli/node_modules/playwright-core"
    test -f "$core/lib/coreBundle.js"
    mkdir -p "$out/share/playwright-cli"
    # Unmodified, locked server package: image preparation copies this tree.
    cp -r "$core" "$out/share/playwright-cli/server-core"
    cp package-lock.json "$out/share/playwright-cli/package-lock.json"
    cp ${./client-network.cjs} "$core/lib/client-network.cjs"
    ${nodejs}/bin/node ${./patch.cjs} "$core/lib/coreBundle.js"
    cp ${./client.bash} "$out/share/playwright-cli/client.bash"
    printf '%s\n' '${builtins.toJSON remoteConfig}' > "$out/share/playwright-cli/remote.json"
    wrapProgram "$out/bin/playwright-cli" \
      --set PLAYWRIGHT_SKIP_BROWSER_DOWNLOAD 1 \
      --set-default PLAYWRIGHT_MCP_CONFIG "$out/share/playwright-cli/remote.json" \
      --set PW_CLI_CONTROL_PORT '${toString controlPort}' \
      --prefix PATH : '${lib.makeBinPath [ coreutils ]}' \
      --run 'source '"$out/share/playwright-cli/client.bash"
  '';

  meta = with lib; {
    description = "Project-independent browser CLI using a Docker-only remote browser";
    homepage = "https://github.com/microsoft/playwright-cli";
    license = licenses.asl20;
    mainProgram = "playwright-cli";
    platforms = platforms.linux;
  };
}
