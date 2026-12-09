// web_probe/dom_patch:尽调点 2——真浏览器「状态变更 → DOM patch」最小闭环。
// 验证四件:
//   1. 建树一次 + 挂载到真 document
//   2. 事件回调过界——MoonBit 闭包注册进 js 事件系统,真 click 路径调回来改捕获的 mut 状态
//   3. patch 闭环——状态变更只对绑定节点 set_text(增量),不重建
//   4. 增量证据——patch 前打 data-probe 属性,三次点击后属性还在 = 节点没被重建
// 读数写进页面 pre 区(browse snapshot 可读),同时 console 可见。

///|
type Element

///|
extern "js" fn doc_body() -> Element =
  #| () => document.body

///|
extern "js" fn el_create(tag : String) -> Element =
  #| (tag) => document.createElement(tag)

///|
extern "js" fn el_set_text(el : Element, t : String) -> Unit =
  #| (el, t) => { el.textContent = t }

///|
extern "js" fn el_text(el : Element) -> String =
  #| (el) => el.textContent

///|
extern "js" fn el_set_attr(el : Element, k : String, v : String) -> Unit =
  #| (el, k, v) => { el.setAttribute(k, v) }

///|
extern "js" fn el_get_attr(el : Element, k : String) -> String =
  #| (el, k) => el.getAttribute(k) ?? ""

///|
extern "js" fn el_append(parent : Element, child : Element) -> Unit =
  #| (parent, child) => parent.appendChild(child)

///|
extern "js" fn el_set_on_click(el : Element, cb : () -> Unit) -> Unit =
  #| (el, cb) => el.addEventListener('click', () => cb())

///|
extern "js" fn el_click(el : Element) -> Unit =
  #| (el) => el.click()

///|
struct State {
  mut count : Int
}

///|
fn main {
  let body = doc_body()
  let state = { count: 0 }
  let counter = el_create("span")
  let log = el_create("pre")
  let btn = el_create("button")
  // patch:状态 → DOM。增量语义——只对绑定节点改文本,不碰树结构。
  fn patch() {
    el_set_text(counter, "点击 \{state.count} 次")
  }
  // 事件回调过界:MoonBit 闭包捕获 mut 状态注册进 js 事件系统
  el_set_on_click(btn, fn() {
    state.count += 1
    patch()
  })
  el_set_text(btn, "+1")
  // 挂载:建树一次;文本节点打 marker 作增量证据
  el_set_text(counter, "点击 0 次")
  el_set_attr(counter, "data-probe", "keep-me")
  el_append(body, btn)
  el_append(body, counter)
  el_append(body, log)
  // 程序化三次真点击(走 js 事件系统,非直接改状态)
  for _ in 0..<3 {
    el_click(btn)
  }
  // 读数 1:patch 闭环 + 事件过界(文本 = 点击 3 次,两次都由它证明)
  let txt = el_text(counter)
  let ok_text = txt == "点击 3 次"
  // 读数 2:增量证据(marker 存活 = 节点未被重建)
  let ok_marker = el_get_attr(counter, "data-probe") == "keep-me"
  let verdict = if ok_text && ok_marker {
    "PATCH-OK:3 次真点击闭环、增量属性存活(节点未重建)"
  } else {
    "PATCH-FAIL text=\{txt} marker=\{ok_marker}"
  }
  el_set_text(log, verdict)
}
