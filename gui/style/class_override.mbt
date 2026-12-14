// 类级样式覆盖层（web 交付端批 1 的样式热更地基）。
//
// 形态：`class 名 → CSS 声明串` 的进程级覆盖表。mng dev web 检测到模板只有
// `<style>` 段变化时，不重编 js，直接把新样式经 dev 通道推给页面，页面侧
// 逐类调 [set_class_style_override] 并请求重绘——下一帧 DOM 映射的语义
// 收集会把覆盖串叠加进内联样式，原位 patch 生效；输入框内容与滚动位不丢。
//
// 口径：覆盖串按 [Widget.class_names] 里的类名逐个叠加（多类并集，出现
// 顺序即拼接顺序）；未登记类名无覆盖。native 端无人调用，行为零影响；
// 覆盖只改「呈现」，不写回注册表本体（define_class 的登记值不变）。

///|
/// 类名 → CSS 覆盖串（dev 热更通道写入，DOM 映射读出）。
let g_class_css_overrides : Map[String, String] = Map([])

///|
/// 登记一个类名的 CSS 覆盖串（空串 = 撤销该类的覆盖）。
pub fn set_class_style_override(name : String, css : String) -> Unit {
  if css.length() == 0 {
    let _ = g_class_css_overrides.remove(name)
  } else {
    g_class_css_overrides.set(name, css)
  }
}

///|
/// 读一个类名的覆盖串（无覆盖给 None）。
pub fn class_style_override(name : String) -> String? {
  g_class_css_overrides.get(name)
}

///|
/// 撤销全部覆盖（dev 页面整页刷新后重建用）。
pub fn clear_class_style_overrides() -> Unit {
  g_class_css_overrides.clear()
}
