// DOM FFI 薄封装（extern "js" 一对一映射浏览器 API）。
//
// 形态探针已验证（experiment/web_probe/dom_patch，真浏览器）：
// - 自定义 type 作 js 对象的 opaque 句柄；
// - MoonBit 闭包注册进 js 事件系统、真 click 路径调回、原位更新不重建；
// - Option 返回映射 js null / undefined。
// 源码坑记档：js 箭头函数体 `=> { expr }` 是语句块无返回值——必须表达式体或显式 return。

///|
/// DOM 元素句柄（opaque；不读内部字段，操作全经下方封装）。
pub type Element

///|
/// DOM 事件对象句柄（opaque；字段读取经 ev_* 封装）。
pub type DomEvent

// ---- 树：建 / 挂 / 摘 ----

///|
pub extern "js" fn el_create(tag : String) -> Element =
  #| (tag) => document.createElement(tag)

///|
/// SVG 命名空间创建（svg 元素必须走 NS——createElement("svg") 产出的是
/// HTMLUnknownElement，无渲染语义、viewBox 被小写化，实测踩档）。
pub extern "js" fn el_create_svg() -> Element =
  #| () => document.createElementNS("http://www.w3.org/2000/svg", "svg")

///|
pub extern "js" fn el_append(parent : Element, child : Element) -> Unit =
  #| (parent, child) => parent.appendChild(child)

///|
/// anchor 为 null 时用哨兵 + has_anchor=false（js insertBefore(null) = append 语义；
/// Option 参数过界未在探针验证，改布尔 + 哨兵形态）。
pub extern "js" fn el_insert_before2(
  parent : Element,
  node : Element,
  has_anchor : Bool,
  anchor : Element,
) -> Unit =
  #| (parent, node, has_anchor, anchor) => parent.insertBefore(node, has_anchor ? anchor : null)

///|
pub extern "js" fn el_remove(parent : Element, child : Element) -> Unit =
  #| (parent, child) => parent.removeChild(child)

///|
/// 首个元素子节点（无子时兜底返回自身——调用方按结构解引用）。
pub extern "js" fn el_first_child(el : Element) -> Element =
  #| (el) => el.firstElementChild || el

///|
/// 在元素内按选择器取第一个子孙（无匹配时返回自身——表单包装 label 里取
/// 原生控件用）。
pub extern "js" fn el_query_child(el : Element, sel : String) -> Element =
  #| (el, sel) => el.querySelector(sel) || el

// ---- 挂载点 ----

///|

///|
/// 挂载点存在性判定（Option 返回经探针验证不稳，改两步：先判存在再取元素）。
pub extern "js" fn dom_query_exists(selector : String) -> Bool =
  #| (selector) => !!document.querySelector(selector)

///|
/// 存在性判定通过后取元素（不存在时 js 侧兜底返回 body，MoonBit 侧不解引用）。
pub extern "js" fn dom_query_el(selector : String) -> Element =
  #| (selector) => document.querySelector(selector) || document.body

///|
/// 清空挂载点子节点（挂载点生命周期：一次挂载前先清，防双实例叠加）。
pub extern "js" fn el_clear_children(el : Element) -> Unit =
  #| (el) => { while (el.firstChild) { el.removeChild(el.firstChild); } }

// ---- 文本与属性 ----

///|
pub extern "js" fn el_set_text(el : Element, t : String) -> Unit =
  #| (el, t) => { el.textContent = t }

///|
pub extern "js" fn el_get_text(el : Element) -> String =
  #| (el) => el.textContent ?? ""

///|
pub extern "js" fn el_set_attr(el : Element, k : String, v : String) -> Unit =
  #| (el, k, v) => { el.setAttribute(k, v) }

///|
pub extern "js" fn el_remove_attr(el : Element, k : String) -> Unit =
  #| (el, k) => { el.removeAttribute(k) }

///|
/// class 整串写（patch 属性档的 class 变更用整串重写，不逐条增删——
/// diff 出完整目标串，一次写齐）。
pub extern "js" fn el_set_class(el : Element, cls : String) -> Unit =
  #| (el, cls) => { el.className = cls }

///|
pub extern "js" fn el_set_style_prop(
  el : Element,
  k : String,
  v : String,
) -> Unit =
  #| (el, k, v) => { el.style.setProperty(k, v) }

///|
/// 表单控件的 value 读写（input / textarea 的受控同步口）。
pub extern "js" fn el_get_value(el : Element) -> String =
  #| (el) => el.value ?? ''

///|
pub extern "js" fn el_set_value(el : Element, v : String) -> Unit =
  #| (el, v) => { el.value = v }

///|
/// 勾选态读写（checkbox / switch 的受控同步口）。
pub extern "js" fn el_get_checked(el : Element) -> Bool =
  #| (el) => !!el.checked

///|
pub extern "js" fn el_set_checked(el : Element, v : Bool) -> Unit =
  #| (el, v) => { el.checked = v }

///|
/// 内联 style 整串写（`el.style.cssText`，属性档样式变更一次写齐）。
pub extern "js" fn el_set_style_text(el : Element, css : String) -> Unit =
  #| (el, css) => { el.style.cssText = css }

///|
/// 注入 innerHTML（SVG 精灵块、调试浮条这类静态结构用；不用于动态树）。
pub extern "js" fn el_set_inner_html(el : Element, html : String) -> Unit =
  #| (el, html) => { el.innerHTML = html }

// ---- 几何（事件坐标换算用；布局本身归浏览器，不参与 diff） ----

///|
/// 相对视口的矩形 (x, y, w, h)。指针事件的窗口坐标 = client 坐标 - root rect 偏移。
pub extern "js" fn el_rect(el : Element) -> (Double, Double, Double, Double) =
  #| (el) => {
  #|   const r = el.getBoundingClientRect();
  #|   return [r.x, r.y, r.width, r.height];
  #| }

// ---- 事件 ----

///|
/// 注册事件监听：MoonBit 闭包进 js 事件系统。返回是否成功（元素已脱离时不挂）。
pub extern "js" fn el_on(
  el : Element,
  evtype : String,
  cb : (DomEvent) -> Unit,
) -> Unit =
  #| (el, evtype, cb) => { el.addEventListener(evtype, (ev) => cb(ev)); }

///|
pub extern "js" fn ev_client_x(ev : DomEvent) -> Double =
  #| (ev) => ev.clientX ?? 0

///|
pub extern "js" fn ev_client_y(ev : DomEvent) -> Double =
  #| (ev) => ev.clientY ?? 0

///|
pub extern "js" fn ev_button(ev : DomEvent) -> Int32 =
  #| (ev) => ev.button ?? 0

///|
/// 修饰键位图：bit0 ctrl / bit1 alt / bit2 shift / bit3 meta——与 base 的 MOD_* 对位
/// 由调用方翻译。
pub extern "js" fn ev_mods(ev : DomEvent) -> Int32 =
  #| (ev) => ((ev.ctrlKey ? 1 : 0) | (ev.altKey ? 2 : 0) | (ev.shiftKey ? 4 : 0) | (ev.metaKey ? 8 : 0))

///|
/// 键盘事件的 key 名（"a" / "Enter" / "ArrowLeft" / 空格为 " "）——keysym 翻译
/// 在 webshell 做，本层只搬运字符串。
pub extern "js" fn ev_key(ev : DomEvent) -> String =
  #| (ev) => ev.key ?? ""

///|
/// 滚轮量：像素档（deltaMode 0）原样，行 / 页档换算成像素近似——浏览器形放行。
pub extern "js" fn ev_wheel_delta(ev : DomEvent) -> (Double, Double) =
  #| (ev) => {
  #|   const scale = ev.deltaMode === 1 ? 16 : ev.deltaMode === 2 ? 100 : 1;
  #|   return [ev.deltaX * scale, ev.deltaY * scale];
  #| }

// ---- 帧与时基 ----

///|
pub extern "js" fn js_request_animation_frame(cb : () -> Unit) -> Unit =
  #| (cb) => requestAnimationFrame(() => cb())

///|
pub extern "js" fn js_set_timeout(ms : Int32, cb : () -> Unit) -> Unit =
  #| (ms, cb) => setTimeout(() => cb(), ms)

///|
/// 高精度时基（performance.now，毫秒）：动画插值与帧耗时读数共用。
pub extern "js" fn js_now_ms() -> Double =
  #| () => performance.now()

// ---- 环境 ----

///|
pub extern "js" fn js_window_open(url : String) -> Unit =
  #| (url) => { window.open(url, "_blank", "noopener"); }

///|
/// 系统深浅偏好：true = 深色。媒体查询现查，不订阅变更（主题跟随轮询用同口径）。
pub extern "js" fn js_prefers_dark() -> Bool =
  #| () => window.matchMedia("(prefers-color-scheme: dark)").matches

///|
/// 视口尺寸 (w, h)：桌面视口预设与单根布局的窗口尺寸语义来源。
pub extern "js" fn js_viewport_size() -> (Double, Double) =
  #| () => [window.innerWidth, window.innerHeight]

///|
/// 样式单注入：`<style>` 文本挂到 document.head 末尾（dev 热更替换走同一入口，
/// 按 id 先摘旧再插新）。
pub extern "js" fn js_inject_style(id : String, css : String) -> Unit =
  #| (id, css) => {
  #|   let old = document.getElementById(id);
  #|   if (old) { old.remove(); }
  #|   const tag = document.createElement("style");
  #|   tag.id = id;
  #|   tag.textContent = css;
  #|   document.head.appendChild(tag);
  #| }

