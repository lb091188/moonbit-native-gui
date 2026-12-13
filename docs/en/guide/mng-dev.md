# Running & editor

Running apps with `mng run` and editor support. Grammar in [Single-file components (.mng)](./sfc); commands and `mng.toml` in [mng commands & config](./mng).

## The mng run loop

```sh
cd my_app && mng run
```

- `mng run` reads the `mng.toml` `[dev]` section: builds with the `build` command, grabs the executable from the Artifacts output when `run` is empty, and runs it in the foreground — stdio goes straight to the terminal, Ctrl-C stops it, exit code preserved.
- `mng run --inspect` injects `MNG_INSPECT` into the app, enabling the inspector channel; always start the app this way for inspector flows.
- After editing a `.mng` file, regenerate the code into the repo with `mng gen`, then `mng run` to see the change.

## VS Code extension (tools/vscode-mng)

Install: `cd tools/vscode-mng && npx @vscode/vsce package`, then install the vsix (`--force` to overwrite), or see its README. Capabilities:

- **Highlighting**: TextMate (MoonBit in script, the style subset in `<style>`, template tags and interpolations) + **semantic highlighting** (LSP `semanticTokens`: type/variable/parameter/function/method/namespace tiers; any theme with semantic highlighting enabled differentiates; falls back to pure TextMate without the LSP).
- **Completion**: tags = built-in `ui-*` table + in-page/cross-package components; attributes = component parameters + `v-*` / `@events`; expressions = props/slots/functions + common module prefixes; class names = the file's `<style>`.
- **Hover**: component parameter tables; real type hover forwards through the source map to `moon ide` for the compiler's answer, falling back to static hover on any failure (no regression).
- **Go to definition**: in-page declarations, component source files, `@alias.member`.
- **Diagnostics**: on save `mng lsp` didSave regenerates in place and runs `moon check`; type errors are **mapped back to template coordinates** in Problems (no more reading errors against generated code).
- **Command palette**: `MNG: new page` (calls `mng new page`, opens the file).
- Generated files nest under their template by default (view-only, nothing on disk changes).

LSP degradation: the extension handshakes the `mng-schema` bit via `mng --version`; on mismatch completion/diagnostics degrade to empty while highlighting and snippets keep working.
