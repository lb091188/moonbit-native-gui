// web_probe/js_entry:js 目标 FFI 通道验证——B2 DOM 映射器的最小通道。
// 四路验证:String 传参 / String 回传 / **js 对象 opaque 引用回传** / 引用上的后续方法调用。
// node 直接跑(moon run --target js);fake DOM 不依赖真 document——
// 元素是纯 JS 对象,验证的正是「MoonBit ↔ JS 对象互操作」这条 B2 的命脉通道。

// 元素句柄:js 对象的 opaque 引用(core 同款形态,见 bench/monotonic_clock_js.mbt 的 type Timestamp)
type Element

///|
extern "js" fn el_create(tag : String) -> Element =
  #| (tag) => { const el = { tag, textContent: "", kids: [] }; return el }

///|
extern "js" fn el_set_text(el : Element, text : String) -> Unit =
  #| (el, text) => { el.textContent = text }

///|
extern "js" fn el_text(el : Element) -> String =
  #| (el) => el.textContent

///|
extern "js" fn el_append(parent : Element, child : Element) -> Unit =
  #| (parent, child) => { parent.kids.push(child) }

///|
extern "js" fn el_child_count(parent : Element) -> Int32 =
  #| (parent) => parent.kids.length

///|
extern "js" fn js_double_it(x : Double) -> Double =
  #| (x) => x * 2.0

///|
fn main {
  let mut p = 0
  let mut f = 0
  // 1. 建元素 + String 传参
  let root = el_create("ui-col")
  let text = el_create("ui-text")
  println("PASS ffi.create")
  p += 1
  // 2. String 写入 + 读回(中文 emoji 全程往返)
  el_set_text(text, "你好,月兔 🐰")
  let back = el_text(text)
  if back == "你好,月兔 🐰" {
    println("PASS ffi.string_roundtrip")
    p += 1
  } else {
    println("FAIL ffi.string_roundtrip: got=\{back}")
    f += 1
  }
  // 3. 对象引用互传 + 方法调用
  el_append(root, text)
  let n = el_child_count(root)
  if n == 1 {
    println("PASS ffi.obj_ref")
    p += 1
  } else {
    println("FAIL ffi.obj_ref: kids=\{n}")
    f += 1
  }
  // 4. Double 往返精度
  let d = js_double_it(1.25)
  if d == 2.5 {
    println("PASS ffi.double")
    p += 1
  } else {
    println("FAIL ffi.double: got=\{d}")
    f += 1
  }
  println("JS-FFI done pass=\{p} fail=\{f}")
}
