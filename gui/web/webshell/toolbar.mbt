// dev 调试浮条（webshell）：`mng dev web` 宿主页右下角的折叠小条——
// 主题浅 / 深一键切（验 token 变量）、桌面视口预设（模拟窗口尺寸）、
// rev 读数。只进 dev 宿主页（入口包调 dev_hot_watch 时装配），不进库产物。
//
// 主题切换口径：`theme_apply` 换主题 + 重注 `:root` 变量单 + 请求重绘——
// DOM 映射下一帧把新主题的变量值写进内联样式（token 落色与 native 同机制：
// 声明存名字，落色现取）。
//
// 视口预设口径：给映射器根容器（#natigui-frame）写 width / min-height /
// overflow——模拟桌面窗口的内容盒；浏览器形放行（外层页面留白即桌面）。

///|
/// 装配调试浮条（幂等）。
fn build_dev_toolbar() -> Unit {
  let body = @dommap.dom_query_el("body")
  if @dommap.dom_query_exists("#natigui-dev-bar") {
    return
  }
  let bar = @dommap.el_create("div")
  @dommap.el_set_attr(bar, "id", "natigui-dev-bar")
  @dommap.el_set_style_text(
    bar,
    "position:fixed;right:10px;bottom:10px;z-index:9998;background:rgba(28,30,34,0.88);color:#e8eaed;border-radius:8px;padding:8px 10px;display:flex;gap:6px;align-items:center;font:12px/1 ui-monospace,monospace;box-shadow:0 2px 8px rgba(0,0,0,0.3);",
  )
  // rev 读数
  let rev = @dommap.el_create("span")
  @dommap.el_set_attr(rev, "data-role", "rev")
  @dommap.el_set_style_text(rev, "opacity:0.8;margin-right:4px;")
  @dommap.el_set_text(rev, "rev —")
  @dommap.el_append(bar, rev)
  g_rev_label.val = Some(rev)
  // 主题按钮
  bar_button(bar, "浅", fn() -> Unit { switch_theme(false) })
  bar_button(bar, "深", fn() -> Unit { switch_theme(true) })
  // 视口按钮
  bar_button(bar, "800", fn() -> Unit { set_viewport(800.0, 600.0) })
  bar_button(bar, "1280", fn() -> Unit { set_viewport(1280.0, 720.0) })
  bar_button(bar, "满", fn() -> Unit { set_viewport(0.0, 0.0) })
  @dommap.el_append(body, bar)
  // 轮询顺带刷新读数（hot_poll 每拍调 update_rev_label）
  g_frame_el_for_bar.val = Some(@dommap.dom_query_el("#natigui-frame"))
}

///|
/// 单个浮条按钮（样式内联，dev 面不进基础样式单）。
fn bar_button(
  bar : @dommap.Element,
  label : String,
  on_click : () -> Unit,
) -> Unit {
  let b = @dommap.el_create("button")
  @dommap.el_set_text(b, label)
  @dommap.el_set_style_text(
    b,
    "background:#3a3d44;color:#e8eaed;border:none;border-radius:5px;padding:4px 8px;font:inherit;cursor:pointer;",
  )
  @dommap.el_on(b, "click", fn(_ev : @dommap.DomEvent) -> Unit { on_click() })
  @dommap.el_append(bar, b)
}

///|
let g_rev_label : Ref[@dommap.Element?] = Ref(None)
let g_frame_el_for_bar : Ref[@dommap.Element?] = Ref(None)

///|
/// rev 读数刷新（hot_poll 每拍调；rev 状态在 g_seen_*）。
fn update_rev_label() -> Unit {
  match g_rev_label.val {
    Some(el) => {
      let err_mark = if g_seen_err.val != "0" && g_seen_err.val != "" { " ⚠" } else { "" }
      @dommap.el_set_text(el, "b\{g_seen_build.val} h\{g_seen_hot.val}e\{g_seen_err.val}\{err_mark}")
    }
    None => ()
  }
}

///|
/// 主题切换：换主题 + 重注 `:root` 变量 + 重绘（token 落色现取，与 native 同机制）。
fn switch_theme(dark : Bool) -> Unit {
  @theme.theme_apply(if dark { @theme.dark_theme() } else { @theme.default_theme() })
  @dommap.js_inject_style("natigui-theme-vars", @dommap.theme_css_vars(@theme.theme_current()))
  @widget.invalidate()
}

///|
/// 视口预设：0 = 恢复满屏；否则给根容器写模拟窗口盒（内容超出内部滚）。
fn set_viewport(w : Double, h : Double) -> Unit {
  match g_frame_el_for_bar.val {
    Some(frame) =>
      if w == 0.0 {
        @dommap.el_set_style_text(
          frame,
          "display:flex;flex-direction:column;min-height:100vh;",
        )
      } else {
        @dommap.el_set_style_text(
          frame,
          "display:flex;flex-direction:column;width:\{w.to_string()}px;min-height:\{h.to_string()}px;max-height:\{h.to_string()}px;overflow:auto;margin:0 auto;border:1px solid var(--border);",
        )
      }
    None => ()
  }
}
