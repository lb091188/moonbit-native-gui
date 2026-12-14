// sysweb 的 js FFI（extern "js" 薄封装，仅 js 目标）：web 原生能力三件。
// 与 dommap/dom_ffi 的封装各自独立——跨包的 opaque 句柄不共享，能力面各管各的。

///|
extern "js" fn js_window_open(url : String) -> Unit =
  #| (url) => { window.open(url, "_blank", "noopener"); }

///|
extern "js" fn js_prefers_dark() -> Bool =
  #| () => window.matchMedia("(prefers-color-scheme: dark)").matches

///|
extern "js" fn js_viewport_size() -> (Double, Double) =
  #| () => [window.innerWidth, window.innerHeight]
