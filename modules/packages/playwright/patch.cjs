// Deliberately exact replacements: a dependency upgrade must review these hooks.
const fs = require('node:fs');
const path = process.argv[2];
let source = fs.readFileSync(path, 'utf8');
function replaceOnce(before, after) {
  if (source.split(before).length !== 2)
    throw new Error(`Playwright patch no longer matches uniquely: ${before}`);
  source = source.replace(before, after);
}
replaceOnce('const socket = await createSocket(host, port);',
  'const socket = await require("./client-network.cjs").createSocket(host, port);');
replaceOnce(`  try {
    const defaultConfigFile2 = import_path59.default.resolve(".playwright", "cli.config.json");
    if (!config && import_fs64.default.existsSync(defaultConfigFile2))
      options.config = defaultConfigFile2;
  } catch {
  }
`, '');
replaceOnce('const globalConfigInFile = await loadConfig(globalConfigExists ? globalConfigPath : void 0);',
  'const globalConfigInFile = {}; // Packaged defaults or explicit --config only.');
replaceOnce('async function createBrowserWithInfo(config, clientInfo, cliOptions) {',
  `async function createBrowserWithInfo(config, clientInfo, cliOptions) {
  if (!config.browser.remoteEndpoint)
    throw new Error("This package requires browser.remoteEndpoint; host browser launch is disabled. Start pw-server on the host or supply an explicit remote config.");`);
replaceOnce('const browser = await connectToBrowser(playwrightObject, remoteOptions);',
  `let browser;
  try {
    browser = await connectToBrowser(playwrightObject, remoteOptions);
  } catch (error) {
    throw new Error("Remote browser service unavailable or incompatible. Start pw-server on the host; no host-browser fallback is allowed. " + error.message);
  }`);
replaceOnce(`          headers: options.headers,
          followRedirects: options.followRedirects,
          agent: /^(https|wss):\\/\\//.test(url3) ? httpsHappyEyeballsAgent : httpHappyEyeballsAgent,`,
  `          headers: options.headers,
          followRedirects: false,
          agent: require("./client-network.cjs").controlAgent(url3, /^(https|wss):\\/\\//.test(url3) ? httpsHappyEyeballsAgent : httpHappyEyeballsAgent),`);
replaceOnce('      static async _connect(progress2, url3, options, hadRedirects) {',
  '      static async _connect(progress2, url3, options, hadRedirects) {\n        options = { ...options, followRedirects: false };');
replaceOnce('async function validateBrowserConfig(browser) {',
  `async function validateBrowserConfig(browser) {
  if (browser.contextOptions?.ignoreHTTPSErrors || browser.launchOptions?.args?.some(arg => /ignore-certificate|allow-insecure|disable-web-security/.test(arg)))
    throw new Error("Disabling browser certificate verification is forbidden; configure the pw-server CA trust bundle.");`);
replaceOnce('async function prepareBrowserContextParams(options) {',
  `async function prepareBrowserContextParams(options) {
  if (options.ignoreHTTPSErrors)
    throw new Error("Disabling browser certificate verification is forbidden; configure the pw-server CA trust bundle.");`);
// Other commands (e.g. dashboard/show) must not launch a host browser either.
replaceOnce('      async launch(options = {}) {\n        assert(!options.userDataDir,',
  '      async launch(options = {}) {\n        throw new Error("Host browser launch is disabled; use pw-server.");\n        assert(!options.userDataDir,');
replaceOnce('      async launchPersistentContext(userDataDir, options = {}) {\n        assert(!options.port,',
  '      async launchPersistentContext(userDataDir, options = {}) {\n        throw new Error("Host browser launch is disabled; use pw-server.");\n        assert(!options.port,');
replaceOnce(`      async launchServer(options = {}) {
        if (!this._serverLauncher)
          throw new Error("Launching server is not supported");
        options = { ...this._playwright._defaultLaunchOptions, ...options };`,
  `      async launchServer(options = {}) {
        throw new Error("Host browser launch is disabled; use pw-server.");
        if (!this._serverLauncher)
          throw new Error("Launching server is not supported");
        options = { ...this._playwright._defaultLaunchOptions, ...options };`);
replaceOnce('async function installBrowser2() {',
  'async function installBrowser2() {\n  throw new Error("Host browser installation is disabled; prepare the pw-server image explicitly.");');
fs.writeFileSync(path, source);
