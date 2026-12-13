# Inspector

The built-in read-only inspection channel: view the widget tree, read effective styles, capture the last frame. The embedded panel serves humans; the socket service serves AI tools and scripts — both read the same data.

## Component type name (kind)

Every widget carries a component type name at construction, unified with .mng template tags (kebab-case, e.g. `ui-input`, `ui-table`; widgets without a template tag get the same-style `ui-` prefix). The inspector's tree table, detail rows and the `tree` command all show it. `kind` and the screen-reader `role` have separate jobs:

- `role`: closed enumeration for screen readers (`button`, `text_input`, ...).
- `kind`: open-string component type name for humans and AI — "what widget is this"; the name is exactly the tag written in the template.

Wrapper layers and dynamic trees can override it with `with_kind("Name")`; mngkit injects `with_comp("tag")` at every template tag call site — it sets the type name and leaves a component mark, which the inspector component view and the screen-reader component group nodes rely on. Bare containers that take a tree row report a type name too: the scroll-view content container is `ui-scroll-content` and the virtual-list content container is `ui-virt-list-content`.

## Component view

The tree is organized as "one component is one component" by default:

- One row per tag written in the template (built-ins and custom components alike — a custom component is one row too; its internal implementation widgets take no rows).
- Pure MoonBit apps carry no component marks, so their trees stay full.
- To see inside a component: toggle "internal" in the graphical inspector, or use `tree --full`.

Screen readers follow the same rule: layout shells with no semantic surface (no role, no name, no component mark, no text, no state, not clickable, not focusable) stay out of the semantic tree and their children re-attach to the nearest semantic ancestor; component roots become group nodes (role `group`, named after the component tag) while their interactive controls and text stay reachable.

## Embedded panel

Import `gui/inspector` on demand and drop `inspector_panel()` into any page:

- Widget tree table: indented by parent chain, row label "Kind·role「name」 #id"; a bare container row with both kind and role empty shows `(无)`; click a row for detail readings (id/parent/kind/role/name/state/value/text/enabled/rect).
- Style classes tab: lists registered classes; edit five fields (background/text/border color/border width/corner radius), applied next frame; "restore" reverts.
- Manual or auto refresh (500ms default); tree data walks the last presented frame's widget tree in the component view.

## Service (MNG_INSPECT injection)

The app process can host a read-only inspection service that `mng` queries over a socket:

- **Injection-only switch**: `MNG_INSPECT=1` is injected as an environment variable by whichever tool starts the app — `mng dev` injects it automatically, `mng run --inspect` and `mng mcp --run` inject it explicitly; without injection nothing starts and nothing listens. The app calls one line, `@inspector.inspect_auto_install()`, in `main` to wire it up (the `mng new` template already has it).
- **Socket location**: `moonbit-inspect-<app>.<uid>.sock` under `$XDG_RUNTIME_DIR` → `$TMPDIR` → `/tmp`, disjoint from the single-instance channel; occupied socket degrades silently to not listening.
- **App name**: from `MNG_INSPECT_APP` (injected by the tooling), default `app`.

Five commands — one-line request, TSV-lines response (256KB cap; over-long responses are cut to the last complete line with a trailing `truncated`):

| Command | Response |
|---|---|
| `tree [--full]` | Full-tree dump, one widget per line; component view by default (one row per template tag, internal implementation widgets take no rows and their children re-attach to the nearest kept ancestor), `--full` lists everything; header row first, columns kind/role/name/id/parent/x/y/w/h/state/value/text/enabled |
| `style <id>` | Effective style for the id (including per-widget overrides): the first five rows are the style-editor fields (background/color/border_color/border_width/border_radius), followed by **every set field** (names are the raw `@style.Style` field names, matching template CSS properties, e.g. `font_size`, `flex_direction`) |
| `style set <id> field=value …` | Write the listed fields into that widget's **per-widget override** (only the listed fields are stored; an invalid value rejects the whole command): field names as the five editor fields, colors as `#rrggbb` or a token name, numbers literal. Takes effect next frame; `style reset <id>` clears all overrides |
| `select <id>` | Same readings as `style <id>` plus highlighting that widget in the target app (for the GUI inspector's row click: both in one round trip) |
| `highlight <id>` | Highlights that widget in the target app (light-blue translucent fill + outline, Chrome-DevTools-like); `highlight 0` clears. The overlay is hit-transparent and stays out of the semantic tree |
| `shot [--full] [path]` | Save a PNG. Default captures the last presented frame (viewport view); `--full` repaints the page scroll container's content at full content height (scrolling-screenshot semantics, including off-viewport content; virtual lists only include mounted rows; content beyond 20000px is clipped and noted). Without a path goes to the temp dir as `mng-shot-<title>-<timestamp>.png`; reply carries the actual path |

## mng inspect

One-shot query and print:

```sh
mng inspect tree              # full tree as TSV
mng inspect style 42          # style readings for id=42
mng inspect shot              # capture a frame to the temp dir, reply prints the path
mng inspect --app libyue.hello tree   # explicit app id
```

If the app is not running or not injected, you get "cannot connect to the inspection channel".

## Inspector attached window & F12 (in-app)

Apps wired with `inspect_auto_install()` (the `mng new` template already has it) also get an inspector-shortcut hook: with focus on the app window, press the inspector shortcut to open the attached window, press again to close (clearing the target highlight; closing via the title bar also lets the next press reopen). The shortcut is platform-specific — **⌘⌥I (Cmd+Option+I) on macOS** (the browser-inspector convention; F12 also works for external keyboards), **F12 on Windows/Linux**. The attached window calls the in-app inspection service directly (same process, no socket); layout and interactions match the graphical inspector window: draggable split panes, component view + "internal" toggle, description-list details, and the editable five-field style form writing the selected widget. Apps without `MNG_INSPECT` ignore the shortcut.

The attached window inspects the window that received the shortcut — active window first, falling back to the first window when none is active; in multi-window apps, closing the triggering window closes the attached window with it. The attached window itself never enters the inspector's data plane (tree, style, highlight and screenshots are all anchored to the triggering window), so the inspector never ends up inspecting itself.

The key hook is a process-level channel after the window-level key fallthrough (`@widget.add_app_key_hook`) — service components can install app-level shortcuts without holding a window handle.

## mng inspect --gui (graphical inspector)

A standalone Chrome-DevTools-like inspector window shipped by mngui (the mng binary itself never links GUI libs — it only forwards arguments) — useful for inspecting **another process**; for your own app, the F12 attached window is enough:

```sh
mng inspect --gui              # derive the app id from the project, then open
mng inspect --gui --app libyue.hello
mngui --inspect --app libyue.hello   # running mngui directly also works
```

- Split panes: tree on the left, details on the right, draggable divider in between (table two-thirds by default, details one-third; the tree table stretches with the pane).
- Left pane: indented widget tree (Kind·role「name」 #id) in the component view, with an "internal" header toggle for the full view; click to select; auto-refresh (~1s) always on (fetched asynchronously; the UI thread never blocks; the table is not rebuilt when the tree is unchanged).
- Right pane: details as a description list (id/parent/kind/role/name/state/value/text/rect/enabled), at most the upper half of the pane (actual height when shorter); everything below goes to the style area, scrolling when long.
- The style area is a form: the five editor fields (background/text/border color/border width/corner radius) are directly editable, prefilled with the current values on selection; "apply" writes the diff into that widget's per-widget override (only the selected widget changes, next frame), "revert" clears the override; below the form, a read-only listing of every set field.
- Select-to-highlight: a highlight overlay is drawn live on the target app window and follows layout changes; closing the window clears it.
- If the app is not running or not injected, the status bar shows "not connected" and reconnects automatically.

## mng mcp (AI clients)

A stdio-transport MCP server wrapping the three capabilities as tools:

```sh
mng mcp --run "moon run examples/hello"   # spawn the app with MNG_INSPECT=1
mng mcp                                    # connect to an already-running app
```

Point your AI client at `mng mcp` as an MCP server; three tools:

| Tool | Params | Purpose |
|---|---|---|
| `inspector_tree` | none | Read the widget tree (component view, same as default `tree`) |
| `inspector_style` | `id` integer | Read the five style fields |
| `inspector_shot` | `path` optional, `full` optional | Save a screenshot, reply carries the path (no binary in the conversation); `full=true` repaints the whole page content |

Typical flow: `inspector_tree` to find widget ids, then `inspector_style` for styles and `inspector_shot` to see the screen.

## Headless test access

`@uitest`'s `Tester` has two direct methods that skip the socket, with the same assertions contract as the service:

- `dump_tree()`: runs a frame-end sync then flattens TSV, same header as the `tree` command.
- `shot(path)`: writes the viewport frame bitmap as PNG (content available after `frame()`).
- `shot_full(path)`: writes the full-page repaint as PNG (same semantics as the service's `shot --full`).

```moonbit
t.frame()
let out = t.dump_tree()
assert_true(out.contains("Button\tbutton\t"))
```
