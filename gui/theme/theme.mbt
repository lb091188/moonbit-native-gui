// 主题系统：`Theme` 色板 + 预设/主色派生构造 + 变更订阅与 `theme_apply`。四条口径：
// - 控件全部自绘，色板是绘制时读取的唯一来源，深浅切换不重建原生控件样式；
// - 本包不做整体重绘兜底——重绘由窗口层与各控件自己的订阅路径负责；
// - `theme_from_system` 读桌面环境的深浅偏好与主色（Linux 走 `win` 的 gsettings
//   探针），见本文件末尾；
// - 系统偏好**轮询**（`theme_follow_system`）放在窗口层而不是本包：主题包不依赖
//   平台后端与事件循环，反过来才会成环。

///|
pub(all) struct Theme {
  primary : String
  primary_light : String
  primary_hover : String
  danger_hover : String
  success : String
  success_light : String
  warning : String
  warning_light : String
  danger : String
  danger_light : String
  info : String
  info_light : String
  text_primary : String
  text_regular : String
  text_secondary : String
  border : String
  fill_hover : String
  fill_zebra : String
  /// 页面底色（窗口/滚动区最底层）
  bg_page : String
  /// 面板底色（卡片/侧栏/输入框/弹层等内容面板）
  bg_panel : String
  /// 主色按下档：比 hover 更深、更接近主题色深端的实底档（按钮/可点项的
  /// active 填充）；JSON 可覆盖，缺省由 accent 派生公式给出
  primary_pressed : String
  /// 危险色按下档：danger 按钮的 active 填充，派生口径同 primary_pressed
  danger_pressed : String
  /// 图表系列色板（≥5 色，按序取用；随主色色相旋转，保证相邻系列可分辨）
  chart_palette : Array[String]
  /// 间距阶（档位数组；基准 space_scale_base，见 scale.mbt）
  space_scale : Array[Double]
  /// 半径阶（基准 radius_scale_base）
  radius_scale : Array[Double]
  /// 字阶（基准 type_scale_base）
  type_scale : Array[Double]
  /// 时长阶 ms（基准 duration_scale_base）
  duration_scale : Array[Double]
}

///|
/// 内置默认主题（浅底）。
pub fn default_theme() -> Theme {
  {
    primary: "#2D68C4",
    primary_light: "#E8F0FB",
    primary_hover: "#2459A8",
    primary_pressed: "#1B4E93",
    danger_hover: "#BC3440",
    success: "#2E9E5B",
    success_light: "#E9F5EE",
    warning: "#D9822B",
    warning_light: "#FBF3E8",
    danger: "#D64550",
    danger_pressed: "#9E2833",
    danger_light: "#FBEDED",
    info: "#6B7480",
    info_light: "#F0F2F4",
    text_primary: "#2A2F36",
    text_regular: "#4E5560",
    text_secondary: "#6B7480",
    border: "#D8DCE1",
    fill_hover: "#EFF1F3",
    fill_zebra: "#F5F7FA",
    bg_page: "#F5F6F7",
    bg_panel: "#FFFFFF",
    chart_palette: ["#2D68C4", "#2E9E5B", "#D9822B", "#8E5CC7", "#199FB0"],
    space_scale: space_scale_base,
    radius_scale: radius_scale_base,
    type_scale: type_scale_base,
    duration_scale: duration_scale_base,
  }
}

///|
/// 内置暗色主题变体：深底浅字，语义 light 变体取深色调。
pub fn dark_theme() -> Theme {
  {
    primary: "#5B8DEF",
    primary_light: "#1E3A5F",
    primary_hover: "#7BA4F4",
    primary_pressed: "#8FB6F8",
    danger_hover: "#E9707A",
    success: "#4CB878",
    success_light: "#1D3B2A",
    warning: "#E5A04C",
    warning_light: "#43351F",
    danger: "#E5646E",
    danger_pressed: "#F08A92",
    danger_light: "#45242A",
    info: "#9AA0A6",
    info_light: "#2A2D31",
    text_primary: "#E8EAED",
    text_regular: "#BDC1C6",
    text_secondary: "#9AA0A6",
    border: "#3C4043",
    fill_hover: "#2A2D31",
    fill_zebra: "#232629",
    bg_page: "#141518",
    bg_panel: "#1E2126",
    chart_palette: ["#5B8DEF", "#4CB878", "#E5A04C", "#A98BE8", "#4FB6C8"],
    space_scale: space_scale_base,
    radius_scale: radius_scale_base,
    type_scale: type_scale_base,
    duration_scale: duration_scale_base,
  }
}

///|
/// 由单个主色调公式派生整套色板（EP 主题工作台思路）：
///   - 主色：保持色相，饱和度保底 0.45，明度按深浅模式钳制（浅 0.34..0.52 /
///     深 0.55..0.72），保证白字/浅底上的可读性；
///   - `primary_hover` = 主色明度 ∓（浅 -0.09 / 深 +0.08）；
///   - `primary_light` = 主色向面板底混色（浅混白 12%、深混面板底 30%）；
///   - 语义色取固定色相轮（142/36/4/210），饱和度假借主色（≥0.4）、
///     明度随模式（浅 0.38 / 深 0.62），浅底变体再混白 14% / 混面板底 28%；
///   - 中性色（文字/边框/悬停/斑马纹/背景）取内置基准盘，不随主色偏移。
/// accent 非法时回落内置基准主题。
pub fn theme_from_accent(accent : String, dark~ : Bool = false) -> Theme {
  let base = if dark { dark_theme() } else { default_theme() }
  let (r, g, b) = match parse_hex(accent) {
    Some(rgb) => rgb
    None => return base
  }
  let (h, s0, l0) = rgb_to_hsl(r, g, b)
  let ps = if s0 < 0.45 { 0.45 } else { s0 }
  let pl = if dark {
    if l0 > 0.72 {
      0.72
    } else if l0 < 0.55 {
      0.55
    } else {
      l0
    }
  } else if l0 > 0.52 {
    0.52
  } else if l0 < 0.34 {
    0.34
  } else {
    l0
  }
  let primary = from_hsl(h, ps, pl)
  let primary_hover = if dark {
    from_hsl(h, ps, pl + 0.08)
  } else {
    from_hsl(h, ps, pl - 0.09)
  }
  // mix_hex 的 t 是取「前者」的比例，别写反
  let primary_light = if dark {
    mix_hex(primary, base.bg_panel, 0.30)
  } else {
    mix_hex(primary, "#FFFFFF", 0.12)
  }
  let ss = if ps * 0.8 < 0.4 { 0.4 } else { ps * 0.8 }
  let sl = if dark { 0.62 } else { 0.38 }
  let semantic = fn(hue : Double) -> String { from_hsl(hue, ss, sl) }
  let success = semantic(142.0)
  let warning = semantic(36.0)
  let danger = semantic(4.0)
  let info = semantic(210.0)
  // 按下档：比 hover 更深、更接近主题色深端——浅色往黑混、深色往白混
  let primary_pressed = if dark {
    lighten_hex(primary, 0.16)
  } else {
    darken_hex(primary, 0.14)
  }
  let danger_pressed = if dark {
    lighten_hex(danger, 0.16)
  } else {
    darken_hex(danger, 0.14)
  }
  let light_of = fn(c : String) -> String {
    if dark {
      mix_hex(c, base.bg_panel, 0.28)
    } else {
      mix_hex(c, "#FFFFFF", 0.14)
    }
  }
  // 图表色板：从主色色相出发按固定角度旋转（首个=主色本身），饱和/明度按模式
  // 钳制；这样换主色后系列色整体随动，且相邻系列保持可分辨。
  let chart_s = if dark { 0.58 } else { 0.55 }
  let chart_l = if dark { 0.62 } else { 0.46 }
  let chart_palette : Array[String] = [
    primary,
    from_hsl((h + 128.0) % 360.0, chart_s, chart_l),
    from_hsl((h + 38.0) % 360.0, chart_s, chart_l),
    from_hsl((h + 210.0) % 360.0, chart_s, chart_l),
    from_hsl((h + 285.0) % 360.0, chart_s, chart_l),
  ]
  {
    primary,
    primary_light,
    primary_hover,
    primary_pressed,
    danger_hover: if dark {
      lighten_hex(danger, 0.08)
    } else {
      darken_hex(danger, 0.09)
    },
    success,
    success_light: light_of(success),
    warning,
    warning_light: light_of(warning),
    danger,
    danger_pressed,
    danger_light: light_of(danger),
    info,
    info_light: light_of(info),
    text_primary: base.text_primary,
    text_regular: base.text_regular,
    text_secondary: base.text_secondary,
    border: base.border,
    fill_hover: base.fill_hover,
    fill_zebra: base.fill_zebra,
    bg_page: base.bg_page,
    bg_panel: base.bg_panel,
    chart_palette,
    space_scale: base.space_scale,
    radius_scale: base.radius_scale,
    type_scale: base.type_scale,
    duration_scale: base.duration_scale,
  }
}

///|
/// 主题存储：单个可变快照 + 变更订阅表（`theme_apply` 整体替换并通知，
/// 深浅切换不重建界面）。`on_theme_change` 返回的句柄即退订 id。
priv struct ThemeBox {
  mut t : Theme
  mut subs : Array[(Int32, () -> Unit)]
}

///|
let theme_box : ThemeBox = { t: default_theme(), subs: [], }

///|
/// 主题订阅 id 计数器。
let theme_sub_next_id : Ref[Int32] = Ref(0)

///|
/// 显式应用标记：`theme_apply` 被调过即置位。窗口层的默认主题接线据此跳过
/// ——应用已自己定主题（含已接跟随器）时，系统默认探测不得覆盖显式选择。
let theme_explicit_flag : Ref[Bool] = Ref(false)

///|
/// 本进程是否显式应用过主题（`theme_apply` 调用过即真）。
pub fn theme_explicitly_applied() -> Bool {
  theme_explicit_flag.val
}

///|
/// 读取当前主题快照。
pub fn theme_current() -> Theme {
  theme_box.t
}

///|
/// 订阅主题变更（`theme_apply` 时回调）。返回退订句柄。
pub fn on_theme_change(f : () -> Unit) -> Int32 {
  theme_sub_next_id.val += 1
  let h = theme_sub_next_id.val
  theme_box.subs.push((h, f))
  h
}

///|
/// 退订主题变更（幂等，未知句柄空操作）。
pub fn off_theme_change(handle : Int32) -> Unit {
  theme_box.subs = theme_box.subs.filter(fn(e) { e.0 != handle })
}

///|
/// 应用整套主题：替换快照并通知订阅者。控件全部自绘，这里既不下发原生 CSS、
/// 也不做整体重绘兜底（重绘由订阅方各自触发）。
pub fn theme_apply(t : Theme) -> Unit {
  theme_explicit_flag.val = true
  theme_box.t = t
  let snapshot = theme_box.subs.copy()
  for input in snapshot {
    (input.1)()
  }
}

///|
pub fn theme_primary() -> String {
  theme_box.t.primary
}

///|
pub fn theme_primary_light() -> String {
  theme_box.t.primary_light
}

///|
pub fn theme_primary_hover() -> String {
  theme_box.t.primary_hover
}

///|
pub fn theme_primary_pressed() -> String {
  theme_box.t.primary_pressed
}

///|
pub fn theme_danger_hover() -> String {
  theme_box.t.danger_hover
}

///|
pub fn theme_danger_pressed() -> String {
  theme_box.t.danger_pressed
}

///|
pub fn theme_success() -> String {
  theme_box.t.success
}

///|
pub fn theme_success_light() -> String {
  theme_box.t.success_light
}

///|
pub fn theme_warning() -> String {
  theme_box.t.warning
}

///|
pub fn theme_warning_light() -> String {
  theme_box.t.warning_light
}

///|
pub fn theme_danger() -> String {
  theme_box.t.danger
}

///|
pub fn theme_danger_light() -> String {
  theme_box.t.danger_light
}

///|
pub fn theme_info() -> String {
  theme_box.t.info
}

///|
pub fn theme_info_light() -> String {
  theme_box.t.info_light
}

///|
pub fn theme_text_primary() -> String {
  theme_box.t.text_primary
}

///|
pub fn theme_text_regular() -> String {
  theme_box.t.text_regular
}

///|
pub fn theme_text_secondary() -> String {
  theme_box.t.text_secondary
}

///|
pub fn theme_border() -> String {
  theme_box.t.border
}

///|
pub fn theme_fill_hover() -> String {
  theme_box.t.fill_hover
}

///|
pub fn theme_fill_zebra() -> String {
  theme_box.t.fill_zebra
}

///|
/// 页面底色（窗口/滚动区最底层）。
pub fn theme_bg_page() -> String {
  theme_box.t.bg_page
}

///|
/// 面板底色。
pub fn theme_bg_panel() -> String {
  theme_box.t.bg_panel
}

///|
/// 焦点/激活反馈色：中性灰（取 text_secondary），不用主题色——主题蓝只用于
/// 主要按钮/选中态等强调语义，active 反馈不喧宾夺主。焦点环与字段聚焦边框共用。
pub fn theme_focus_accent() -> String {
  theme_text_secondary()
}

///|
/// 图表系列色：按序从 `chart_palette` 取，越界循环。色板随主色旋转，
/// 换主题后系列色整体随动且相邻可分辨。
pub fn theme_chart_color(i : Int32) -> String {
  let p = theme_box.t.chart_palette
  if p.length() == 0 {
    return theme_primary()
  }
  let idx = if i < 0 { 0 } else { i % p.length() }
  p[idx]
}

///|
/// 表单控件统一高度（按钮/输入框/下拉/数字器/日期选择字段等）：32px（EP 规格），
/// 混排成行时基线对齐。自定义控件与覆盖场景一律引用本常量，不写死字面量。
pub let control_height : Double = 32.0

///|
// ---- 字阶令牌（文本件排版预设的唯一来源，@style.text_* 从这里取值）----

///|
/// 正文档字号（13）。
pub let font_size_body : Double = 13.0

///|
/// 次要小字字号（12）。
pub let font_size_secondary : Double = 12.0

///|
/// 区块/面板标题字号（14，配 SemiBold）。
pub let font_size_section : Double = 14.0

///|
/// 大标题字号（18，配 SemiBold）。
pub let font_size_title : Double = 18.0

///|
// ---- 圆角令牌（与颜色同思路：绘制期现取，切换只翻一个开关）----
// 分层基准：控件 4 / 卡片·面板 6 / 对话框·浮层 8，上限 8。自带圆形态的
// 组件（radio、switch、slider、头像、圆点）不吃这套开关，永远按几何取圆。

///|
/// 圆角总开关（进程级，默认开）。关掉后所有经令牌与样式槽的圆角按 0 解析。
let corners_round_flag : Ref[Bool] = Ref(true)

///|
pub fn corners_round() -> Bool {
  corners_round_flag.val
}

///|
/// 设置圆角开关。只改值不触发重绘——调用方负责 `host_repaint_all()`。
pub fn corners_round_set(on : Bool) -> Unit {
  corners_round_flag.val = on
}

///|
/// 控件层圆角（按钮、输入框、下拉、标签、图标按钮）。
pub fn radius_ctrl() -> Double {
  if corners_round_flag.val {
    4.0
  } else {
    0.0
  }
}

///|
/// 卡片/面板层圆角。
pub fn radius_card() -> Double {
  if corners_round_flag.val {
    6.0
  } else {
    0.0
  }
}

///|
/// 对话框/浮层容器层圆角。
pub fn radius_overlay() -> Double {
  if corners_round_flag.val {
    8.0
  } else {
    0.0
  }
}

///|
/// 缺省字族的进程级缓存（None = 还没探过）。
let g_default_family : Ref[String?] = Ref(None)

///|
/// 缺省字族（平台矩阵定案：默认字体按平台显式编码进主题）：
/// 探到「Microsoft YaHei」就用它（Windows 系统必备的雅黑，中文观感与字重
/// 都稳），探不到交回引擎缺省（Linux 交 fontconfig 的 sans-serif、macOS 交
/// CoreText）。探测结果进程级缓存——字体集合在进程内不变。
pub fn default_font_family() -> String {
  match g_default_family.val {
    Some(f) => f
    None => {
      let f = if @text.family_available("Microsoft YaHei") {
        "Microsoft YaHei"
      } else {
        ""
      }
      g_default_family.val = Some(f)
      f
    }
  }
}

///|
/// 输入类控件的行高基准：13px Sans 的「Ag」包围盒高 + 有边框时 2px 边框。
pub fn entry_ctrl_height(bordered : Bool) -> Double {
  let probe = @text.AttributedText::new("Ag", wrap=false)
  probe.set_font(@text.Font::new("Sans", 13.0))
  probe.get_bounds_for(10000.0, 1000.0).height +
  (if bordered { 2.0 } else { 0.0 })
}

///|
/// 主题指纹（判断「要不要重刷」用）：主色与页面底色两档就够区分深浅与强调色。
/// 公开给窗口层的跟随逻辑用（窗口层不读色板细节，只比对指纹）。
pub fn theme_fingerprint_of(t : Theme) -> String {
  t.primary + "/" + t.bg_page
}

///|
/// 当前主题是否深色档：按页面底亮度判（与代码配色的深浅判定同口径）。
/// `dark:`/`light:` 类变体（`@style.resolve_with_variant`）的运行时判据。
pub fn theme_is_dark() -> Bool {
  match parse_hex(theme_box.t.bg_page) {
    Some((r, g, b)) =>
      (0.299 * r.to_double() + 0.587 * g.to_double() + 0.114 * b.to_double()) /
      255.0 <
      0.5
    None => false
  }
}

///|
/// 跟随系统的整套主题：深浅取 `sys_color_scheme`（"dark" 才算暗色，
/// "light"/读不出都按亮色），主色取 `sys_accent`（系统没有主色概念时给空串，
/// 回落预设的 primary）。
pub fn theme_from_system(
  sys_color_scheme : () -> String,
  sys_accent : () -> String,
) -> Theme {
  let dark = sys_color_scheme() == "dark"
  let accent = sys_accent()
  if accent.length() > 0 {
    theme_from_accent(accent, dark~)
  } else if dark {
    dark_theme()
  } else {
    default_theme()
  }
}

///|
/// 按系统偏好算一份主题并立即应用，返回算出的那份（便于调用方打日志）。
pub fn theme_apply_system(
  sys_color_scheme : () -> String,
  sys_accent : () -> String,
) -> Theme {
  let t = theme_from_system(sys_color_scheme, sys_accent)
  theme_apply(t)
  t
}
