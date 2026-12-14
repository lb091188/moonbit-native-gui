// web 原生能力接通面：能力登记表 + open_url 直通 + prefers-color-scheme。
// 「不支持即提示不崩」的降级本体在 sys 包的 js 目标降级 ffi（安全值）；
// 本包只放 web 环境原生可用（或可探测）的能力，A 组里 open_url 是唯一反例直通。

///|
/// 能力登记表：name → web 端可用性。单源，sys 各接口的能力名对这里查。
let g_caps : Map[String, Bool] = Map([
  ("open_url", true),
  ("prefers_color_scheme", true),
  ("clipboard", false), // 异步剪贴板留后续批（第一刀按不支持降级、输入框内部槽兜底）
  ("viewport", true),
])

///|
/// 能力探测：登记表未登记的名字一律不可用（探测降级口径）。
pub fn capability(name : String) -> Bool {
  g_caps.get_or_default(name, false)
}

///|
/// 外部打开：浏览器原生 window.open（A 组唯一反例，直通）。
pub fn open_url(url : String) -> Unit {
  js_window_open(url)
}

///|
/// 系统深浅偏好（prefers-color-scheme 媒体查询现查）。
pub fn prefers_dark() -> Bool {
  js_prefers_dark()
}

///|
/// 视口尺寸（模拟桌面窗口的语义来源；调试浮条改预设即改它）。
pub fn viewport_size() -> (Double, Double) {
  js_viewport_size()
}
