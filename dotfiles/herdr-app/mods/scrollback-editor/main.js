// Opens the focused terminal's scrollback in $EDITOR in a new tab
// (Herdr TUI's Ctrl+B e). Bound in dotfiles/herdr-app/keys.json: "terminal": { "ctrl-alt-e": "mod.open:scrollback-editor" }.
import { View, div } from "gpui-kit";
import { focused, props, closeOverlay, run, notify } from "herdr";

// Replaced by Nix (pkgs.replaceVars) with the helper's absolute path.
const HELPER = "@helper@";

export default class ScrollbackEditor extends View {
  init(_props, _cx) {
    const f = focused();
    const source = f?.terminal ?? null;
    // props() is null when rendered outside an overlay (e.g. `herdr-app check`).
    const overlay = props()?.overlay;
    if (overlay) closeOverlay(overlay);

    if (!source) {
      notify({ title: "Scrollback editor", body: "No focused terminal.", level: "warning" });
      return;
    }
    if (source.includes("/")) {
      notify({ title: "Scrollback editor", body: `Remote terminal ${source} isn't supported yet.`, level: "warning" });
      return;
    }
    // --close-pane: the helper closes its tab when the editor quits, back to the source tab.
    const args = { argv: [HELPER, "--close-pane", source], place: "tab", name: "scrollback" };
    if (f.cwd) args.folder = f.cwd;
    run("terminal.open", args);
  }

  render(_cx) {
    return div().id("scrollback-editor");
  }
}
