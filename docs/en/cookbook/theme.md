# Theme recipes

Import list and ground rules: see [How-to overview](index.md#prerequisites).

## Changing the accent / following the system

Controls read theme tokens, so a theme change takes effect immediately. Set an accent with `theme_apply`; follow system dark/light and accent with `follow_system_theme`.

```moonbit
@ui.row(
  [
    @ui.button("Purple", on_click=fn() {
      @theme.theme_apply(@theme.theme_from_accent("#7c4dff"))
    }),
    @ui.button("Green", on_click=fn() {
      @theme.theme_apply(@theme.theme_from_accent("#2e7d32"))
    }),
  ],
  column_gap=8.0,
)
```

```moonbit
@ui.mount_window(
  [/* … */],
  title="Theme",
  handle=fn(a : @widget.WindowHost) {
    let _ = a.follow_system_theme(interval_ms=2000)  // returns an unsubscribe function
  },
)
```

Note: hard-coded hex colors do not track the theme; prefer the semantic routes (`SemanticType`, class presets like `text_secondary`) and hard-code only truly fixed colors.

## Theme packs: loading a full theme from JSON

The repo-root `themes/` directory holds ready-made theme packs (festive palettes and so on), one JSON per pack: `name` is the display name — metadata that `from_json` ignores; the remaining fields form the palette schema — color keys, the `chart_palette` array, and the four scales, with missing fields falling back to the base theme.

```moonbit
let src = match @sys.sys_read_text_file(path) {
  Some(s) => s
  None => return
}
match @theme.from_json(src) {
  Ok(t) => @theme.theme_apply(t)
  Err(e) => println("theme load failed: " + e)
}
```

- Adding a theme is file-drop only: enumerate the directory with `@sys.fsx_list_dir` and feed each pack to `from_json` — no app-side change; the theme-pack card of theme-playground works exactly this way.
- Fields outside the schema are rejected, so a mistyped key cannot fail silently; `name` is the one exception, passed through.

## Giving widgets interactive styles

Add a `@style.style(...)` block through the `class` channel; the `hover` / `active` / `focus` slots each take a nested `Style` that merges in while the state is active; `transition_ms` smooths colors, border width, radius, font size, and line height.

```moonbit
@ui.card(
  [@ui.text("Hover me")],
  class=[
    @style.style(
      border_radius=8.0,
      transition_ms=150.0,
      hover=@style.style(
        border_color="#7c4dff",
        background_color="#f5f0ff",
        border_radius=12.0,
      ),
    ),
  ],
)
```

Notes:

- `class` arrays are last-wins: to override a widget's built-in style, put your block later in the array.
- Global corner and font changes use the theme layer's switches (`@theme.corners_round_set` etc.).
- Custom blocks don't consume style slots; they read the host-maintained `hovered` / `focused` flags directly: see [Custom draw & input](../components/custom-draw.md).
