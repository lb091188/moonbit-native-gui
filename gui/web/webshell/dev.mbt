// dev 热更钩子（webshell）：`mng dev web` 的入口包在装配后调 [dev_hot_watch]
// 启动轮询。正式构建的入口包不调它——钩子代码随库在，但不进 dev 通道时零行为。
//
// 通道形态（mng 侧对应产物在 .mng/web/）：
//   /version.txt  两行 `build <rev>` / `hot <rev>`——build rev 变化 = 模板结构或
//                 源码变了（重编过），整页刷新（设计文档「浏览器刷新即整页热重启」）；
//                 hot rev 变化 = 只有 <style> 段变了，拉 /hot.json 走覆盖层，
//                 不重编不刷页、输入框内容与滚动位不丢。
//   /hot.json     `{ "page": "padding:32px;", ... }` 类名 → CSS 声明串，页面侧
//                 逐类调 @style.set_class_style_override 后请求重绘，下一帧
//                 DOM 映射把覆盖串叠加进内联样式原位 patch。

///|
/// 启动 dev 热更轮询（每 400ms 拍一次）+ 调试浮条。重复调用幂等。
pub fn dev_hot_watch() -> Unit {
  if g_hot_watch_armed.val {
    return
  }
  g_hot_watch_armed.val = true
  build_dev_toolbar()
  js_set_interval(fn() -> Unit { hot_poll() }, 400)
}

///|
let g_hot_watch_armed : Ref[Bool] = Ref(false)

///|
fn hot_poll() -> Unit {
  js_fetch_text("/version.txt?r=\{@dommap.js_now_ms().to_int()}", fn(
    text : String,
  ) -> Unit {
    if text.length() == 0 {
      return
    }
    let b = extract_rev(text, "build ")
    let h = extract_rev(text, "hot ")
    let e = extract_rev(text, "err ")
    // 基线：首轮记 rev 并立即套用当前覆盖与错误态（页面加载晚于 dev 事件的场景）
    if g_seen_build.val == "" && g_seen_hot.val == "" {
      g_seen_build.val = b
      g_seen_hot.val = h
      g_seen_err.val = e
      if h != "" && h != "0" {
        js_fetch_text("/hot.json?r=\{@dommap.js_now_ms().to_int()}", fn(
          body : String,
        ) -> Unit {
          apply_hot_json(body)
        })
      }
      if e != "" && e != "0" {
        js_fetch_text("/error.json?r=\{@dommap.js_now_ms().to_int()}", fn(
          body : String,
        ) -> Unit {
          show_error_overlay(body)
        })
      }
      update_rev_label()
      return
    }
    if b != g_seen_build.val && b != "" {
      // 结构变了：整页刷新（dev / release 同环境的重编通道）
      js_location_reload()
      return
    }
    if h != g_seen_hot.val && h != "" {
      g_seen_hot.val = h
      js_fetch_text("/hot.json?r=\{@dommap.js_now_ms().to_int()}", fn(
        body : String,
      ) -> Unit {
        apply_hot_json(body)
      })
    }
    if e != g_seen_err.val && e != "" {
      g_seen_err.val = e
      js_fetch_text("/error.json?r=\{@dommap.js_now_ms().to_int()}", fn(
        body : String,
      ) -> Unit {
        show_error_overlay(body)
      })
    }
    update_rev_label()
  })
}

///|
/// 基线：首轮读到的 rev 不触发动作。
let g_seen_build : Ref[String] = Ref("")

///|
let g_seen_hot : Ref[String] = Ref("")

///|
let g_seen_err : Ref[String] = Ref("")

///|
/// `build 12` 行的 rev 提取（缺行给空串）。
fn extract_rev(text : String, prefix : String) -> String {
  for line in text.split("\n") {
    let t = line.trim().to_owned()
    if t.has_prefix(prefix) {
      return t[prefix.length():].trim().to_owned()
    }
  }
  ""
}

///|
/// hot.json → 逐类登记覆盖 → 请求重绘。
fn apply_hot_json(body : String) -> Unit {
  let parsed : @json.Json = @json.parse(body) catch { _ => return }
  match parsed {
    @json.Object(map) =>
      for k, v in map {
        match v {
          @json.String(css) => @style.set_class_style_override(k, css)
          _ => ()
        }
      }
    _ => return
  }
  @widget.invalidate()
}

// ---- 编译错误浮层（dev DX）----
//
// 页内浮层替代白屏：编译 / 构建失败时顶部红条显示回映射后的「文件:行:列 +
// 信息」，不遮挂载点内容、不阻断已渲染页面；修好保存（err rev 归 0）自动摘除。
// 仅 dev 宿主页使用（正式构建不调 dev_hot_watch，浮层代码不进行为面）。

///|
/// 错误浮层句柄（单例：显示更新内容、摘除回 DOM）。
let g_err_el : Ref[@dommap.Element?] = Ref(None)

///|
/// error.json → 浮层显示（message 空串 = 摘除）。
fn show_error_overlay(body : String) -> Unit {
  let parsed : @json.Json = @json.parse(body) catch { _ => @json.Json::null() }
  let msg = match parsed {
    @json.Object(map) =>
      match map.get("message") {
        Some(@json.String(m)) => m
        _ => ""
      }
    _ => ""
  }
  if msg == "" {
    hide_error_overlay()
    return
  }
  let el = match g_err_el.val {
    Some(e) => e
    None => {
      let e = @dommap.el_create("div")
      el_set_err_id(e)
      el_set_err_style(e)
      let parent = @dommap.dom_query_el("body")
      @dommap.el_append(parent, e)
      g_err_el.val = Some(e)
      e
    }
  }
  @dommap.el_set_inner_html(
    el,
    "<b>编译错误（修好保存自动恢复）</b><pre style=\{err_pre_style()}>\{js_escape_html(msg)}</pre>",
  )
}

///|
/// 摘除浮层。
fn hide_error_overlay() -> Unit {
  match g_err_el.val {
    Some(e) => {
      let parent = @dommap.dom_query_el("body")
      @dommap.el_remove(parent, e)
      g_err_el.val = None
    }
    None => ()
  }
}

///|
/// 浮层样式（内联——浮层是 dev 面，不进组件基础样式单）。
fn el_set_err_style(el : @dommap.Element) -> Unit {
  @dommap.el_set_style_text(
    el,
    "position:fixed;top:0;left:0;right:0;z-index:9999;background:#b3261e;color:#fff;padding:10px 14px;font:12px/1.5 ui-monospace,monospace;max-height:45vh;overflow:auto;box-shadow:0 2px 8px rgba(0,0,0,0.35);",
  )
}

///|
fn el_set_err_id(el : @dommap.Element) -> Unit {
  @dommap.el_set_attr(el, "id", "natigui-err-overlay")
}

///|
/// 错误正文 <pre> 的内联样式串（拼进 innerHTML）。
fn err_pre_style() -> String {
  "margin:6px 0 0;white-space:pre-wrap;word-break:break-all;"
}

///|
/// innerHTML 用的最小 HTML 转义（& < >）。
extern "js" fn js_escape_html(s : String) -> String =
  #| (s) => s.replaceAll('&', '&amp;').replaceAll('<', '&lt;').replaceAll('>', '&gt;')

// ---- js 桥（dev 钩子专用；js_now_ms 复用 dommap 的 pub 封装） ----

///|
extern "js" fn js_set_interval(cb : () -> Unit, ms : Int32) -> Unit =
  #| (cb, ms) => setInterval(() => cb(), ms)

///|
extern "js" fn js_fetch_text(url : String, cb : (String) -> Unit) -> Unit =
  #| (url, cb) => {
  #|   fetch(url).then((r) => (r.ok ? r.text() : '')).then((t) => cb(t ?? ''));
  #| }

///|
extern "js" fn js_location_reload() -> Unit =
  #| () => { location.reload(); }
