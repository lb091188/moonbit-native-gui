# Running & editor

The daily `mng dev` loop and editor support. Grammar in [Single-file components (.mng)](./sfc); commands and `mng.toml` in [mng commands & config](./mng).

## The mng dev loop

```sh
cd my_app && mng dev
```

- `mng dev` reads the `mng.toml` `[dev]` section: a full build first, then it starts the app with the inspector environment `MNG_INSPECT` injected automatically; it then watches templates and project sources — `.mng` edits, additions and deletions, plus `.mbt` files other than `.gen.mbt`, `moon.pkg`, `moon.mod` and `moon.work` — merges the changes seen within one poll, rebuilds fully and restarts the app; the poll interval is `poll-ms`.
- Pure MoonBit projects without any `.mng` work the same way: dev starts the app and watches project sources only, restarting on change — single-file components are an optional watch surface, not a prerequisite.
- **There is no hot reload**: every change is a full regeneration plus a process restart; in-place hot reload belongs to the future web delivery target only, not the desktop.
- `mng run` is a one-shot foreground run: builds, starts the app, stdio goes straight to the terminal, Ctrl-C stops it, exit code preserved; the `--inspect` flag injects the inspector environment explicitly.
- The generated-code discipline is unchanged: generated code for `.mng` changes is regenerated into the repo by `mng dev` / `mng gen` / `mng build`, and CI checks freshness.

## VS Code extension (tools/vscode-mng)

Install: `cd tools/vscode-mng && npx @vscode/vsce package`, then install the vsix (`--force` to overwrite), or see its README. Capabilities:

- **Highlighting**: TextMate (MoonBit in script, the style subset in `<style>`, template tags and interpolations) + **semantic highlighting** (LSP `semanticTokens`: type/variable/parameter/function/method/namespace tiers; any theme with semantic highlighting enabled differentiates; falls back to pure TextMate without the LSP).
- **Completion**: tags = built-in `ui-*` table + in-page/cross-package components; attributes = component parameters + `v-*` / `@events`; expressions = props/slots/functions + common module prefixes; class names = the file's `<style>`.
- **Hover**: component parameter tables; real type hover forwards through the source map to `moon ide` for the compiler's answer, falling back to static hover on any failure (no regression).
- **Go to definition**: in-page declarations, component source files, `@alias.member`.
- **Diagnostics**: on save `mng lsp` didSave regenerates in place and runs `moon check`; type errors are **mapped back to template coordinates** in Problems (no more reading errors against generated code).
- **Command palette**: `MNG: new page` — calls `mng new page`, opens the file; `MNG: dev — start app with auto-restart` — runs `mng dev` in the integrated terminal at the project root.
- Generated files nest under their template by default (view-only, nothing on disk changes).

LSP degradation: the extension handshakes the `mng-schema` bit via `mng --version`; on mismatch completion/diagnostics degrade to empty while highlighting and snippets keep working.
