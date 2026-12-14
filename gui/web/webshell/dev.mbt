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
/// 启动 dev 热更轮询（每 400ms 拍一次）。重复调用幂等。
pub fn dev_hot_watch() -> Unit {
  if g_hot_watch_armed.val {
    return
  }
  g_hot_watch_armed.val = true
  js_set_interval(fn() -> Unit { hot_poll() }, 400)
}

///|
let g_hot_watch_armed : Ref[Bool] = Ref(false)

///|
fn hot_poll() -> Unit {
  js_fetch_text("/version.txt?r=\{@dommap.js_now_ms().to_int()}", fn(text : String) -> Unit {
    if text.length() == 0 {
      return
    }
    let b = extract_rev(text, "build ")
    let h = extract_rev(text, "hot ")
    // 基线：首轮读到的 rev 不触发动作
    if g_seen_build.val == "" && g_seen_hot.val == "" {
      g_seen_build.val = b
      g_seen_hot.val = h
      return
    }
    if b != g_seen_build.val && b != "" {
      // 结构变了：整页刷新（dev / release 同环境的重编通道）
      js_location_reload()
      return
    }
    if h != g_seen_hot.val && h != "" {
      g_seen_hot.val = h
      js_fetch_text("/hot.json?r=\{@dommap.js_now_ms().to_int()}", fn(body : String) -> Unit {
        apply_hot_json(body)
      })
    }
  })
}

///|
/// 基线：首轮读到的 rev 不触发动作。
let g_seen_build : Ref[String] = Ref("")
let g_seen_hot : Ref[String] = Ref("")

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
  let parsed : @json.Json = @json.parse(body) catch {
    _ => return
  }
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
