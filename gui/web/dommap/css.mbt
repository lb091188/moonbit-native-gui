// Style → CSS 文本、Theme → :root CSS 变量。**唯一的 Style→CSS 序列化器**：
// `mng dev web` 的样式热更推送与正式构建产出的 CSS 都出自本文件（dev / release
// 不漂移红线）。属性名即 CSS 属性名（与 style 包的命名同源），token 色输出
// `var(--name)`（:root 变量由 theme_css_vars 生成，深浅切换只换变量值）。
//
// 「浏览器形」放行项：渐变坐标近似换算、per-side 边框带圆角时的回落口径与
// native 绘制端同规则（四角全 0 才逐边输出）。

///|
/// 颜色 → CSS 值：token 走 `var(--name)`，hex / 命名色原样。
fn css_color(c : @style.Color) -> String {
  match c {
    @style.Var(name) => "var(--" + name + ")"
    @style.Hex(v) => v
    @style.Named(v) => v
  }
}

///|
/// 字符串色值（已解析的 hex / token 名）→ CSS 值：token 名落 `var(--…)`。
fn css_color_str(s : String) -> String {
  if s.has_prefix("#") {
    s
  } else {
    "var(--" + s + ")"
  }
}

///|
/// 逻辑像素 → `Npx`（0 输出 `0`，省一字节也免负零）。
fn px(v : Double) -> String {
  if v == 0.0 {
    return "0"
  }
  // 整数值不带小数点；CSS 接受无单位 0，非整数保留至多 3 位小数
  let r = v.round()
  if v == r {
    return r.to_int().to_string() + "px"
  }
  let scaled = (v * 1000.0).round().to_int()
  let whole = scaled / 1000
  let frac = scaled % 1000
  let frac_s = if frac == 0 {
    ""
  } else if frac % 100 == 0 {
    "." + (frac / 100).to_string()
  } else if frac % 10 == 0 {
    "." + (frac / 10).to_string()
  } else {
    "." + frac.to_string()
  }
  whole.to_string() + frac_s + "px"
}

///|
/// 无单位数值。
fn un(v : Double) -> String {
  let r = v.round()
  if v == r {
    return r.to_int().to_string()
  }
  v.to_string()
}

///|
/// flex / 对齐枚举 → CSS 关键词。
fn css_flex_direction(v : @yoga.FlexDirection) -> String {
  match v {
    @yoga.Row => "row"
    @yoga.RowReverse => "row-reverse"
    @yoga.Column => "column"
    @yoga.ColumnReverse => "column-reverse"
  }
}

///|
fn css_justify(v : @yoga.JustifyContent) -> String {
  match v {
    @yoga.FlexStart => "flex-start"
    @yoga.FlexEnd => "flex-end"
    @yoga.Center => "center"
    @yoga.SpaceBetween => "space-between"
    @yoga.SpaceAround => "space-around"
    @yoga.SpaceEvenly => "space-evenly"
  }
}

///|
fn css_align(v : @yoga.AlignItems) -> String {
  match v {
    @yoga.Stretch => "stretch"
    @yoga.FlexStart => "flex-start"
    @yoga.FlexEnd => "flex-end"
    @yoga.Center => "center"
    @yoga.Baseline => "baseline"
  }
}

///|
fn css_wrap(v : @yoga.FlexWrap) -> String {
  match v {
    @yoga.NoWrap => "nowrap"
    @yoga.Wrap => "wrap"
    @yoga.WrapReverse => "wrap-reverse"
  }
}

///|
fn css_font_weight(v : @text.FontWeight) -> String {
  match v {
    @text.Thin => "100"
    @text.ExtraLight => "200"
    @text.Light => "300"
    @text.Normal => "400"
    @text.Medium => "500"
    @text.SemiBold => "600"
    @text.Bold => "700"
    @text.ExtraBold => "800"
    @text.Black => "900"
  }
}

///|
fn css_text_align(v : @text.TextAlign) -> String {
  match v {
    @text.Start => "start"
    @text.Center => "center"
    @text.End => "end"
  }
}

///|
fn css_deco(v : @style.TextDecoration) -> String {
  match v {
    @style.Underline => "underline"
    @style.LineThrough => "line-through"
    @style.Overline => "overline"
    @style.DecoNone => "none"
  }
}

///|
/// 混合模式 → mix-blend-mode 关键词（25 式全映射，除 Normal 外 kebab-case）。
fn css_blend(v : @render.BlendMode) -> String {
  match v {
    @render.Normal => "normal"
    @render.Multiply => "multiply"
    @render.Screen => "screen"
    @render.Overlay => "overlay"
    @render.Darken => "darken"
    @render.Lighten => "lighten"
    @render.ColorDodge => "color-dodge"
    @render.ColorBurn => "color-burn"
    @render.SoftLight => "soft-light"
    @render.HardLight => "hard-light"
    @render.Difference => "difference"
    @render.Exclusion => "exclusion"
    @render.Hue => "hue"
    @render.Saturation => "saturation"
    @render.Color => "color"
    @render.Luminosity => "luminosity"
    @render.Clear => "clear"
    @render.Copy => "copy"
    @render.SourceIn => "source-in"
    @render.SourceOut => "source-out"
    @render.SourceAtop => "source-atop"
    @render.DestinationOver => "destination-over"
    @render.DestinationIn => "destination-in"
    @render.DestinationAtop => "destination-atop"
    @render.Xor => "xor"
  }
}

///|
/// 光标常量 → CSS cursor（与 widget 的 CURSOR_* 同一套码）。
fn css_cursor(v : Int32) -> String {
  match v {
    1 => "pointer"
    2 => "text"
    3 => "ew-resize"
    4 => "ns-resize"
    5 => "none"
    6 => "grab"
    7 => "grabbing"
    8 => "not-allowed"
    _ => "default"
  }
}

///|
/// 渐变 → CSS background-image：native 的归一化几何近似换算（浏览器形放行）。
/// Linear(x0,y0,x1,y1) → 角度 + stops；Radial(cx,cy,r) → circle at x% y%。
fn css_gradient(g : @style.GradientSpec) -> String {
  let stops = StringBuilder()
  let n = g.stops.length()
  for i, s in g.stops {
    if i > 0 {
      stops.write_string(", ")
    }
    stops.write_string(css_color(s.1))
    stops.write_string(" ")
    stops.write_string(un(s.0 * 100.0))
    stops.write_string("%")
  }
  ignore(n)
  let head = match g.kind {
    @style.Linear(x0, y0, x1, y1) => {
      // 归一化坐标 → CSS 角度（0deg 指向上，顺时针）：atan2(dx, -dy)
      let dx = x1 - x0
      let dy = y1 - y0
      let deg = if dx == 0.0 && dy == 0.0 {
        180.0
      } else {
        let a = @math.atan2(dx, -dy) * 180.0 / 3.14159265358979
        if a < 0.0 {
          a + 360.0
        } else {
          a
        }
      }
      "linear-gradient(" + un(deg) + "deg, "
    }
    @style.Radial(cx, cy, _r) =>
      "radial-gradient(circle at " +
      un(cx * 100.0) +
      "% " +
      un(cy * 100.0) +
      "%, "
  }
  head + stops.to_string() + ")"
}

///|
/// resolved Style → 内联 CSS 声明串（`k: v; k: v;`）。None 字段不输出。
/// 状态桶不在这里——伪类规则见 style_css_block。
pub fn style_to_css(s : @style.Style) -> String {
  let out = StringBuilder()
  // —— 文本与颜色
  match s.color {
    Some(c) => {
      out.write_string("color:")
      out.write_string(css_color(c))
      out.write_string(";")
    }
    None => ()
  }
  match s.background_color {
    Some(c) => {
      out.write_string("background-color:")
      out.write_string(css_color(c))
      out.write_string(";")
    }
    None => ()
  }
  match s.background_gradient {
    Some(g) => {
      out.write_string("background-image:")
      out.write_string(css_gradient(g))
      out.write_string(";")
    }
    None => ()
  }
  match s.font_size {
    Some(v) => {
      out.write_string("font-size:")
      out.write_string(px(v))
      out.write_string(";")
    }
    None => ()
  }
  match s.font_family {
    Some(v) => {
      out.write_string("font-family:")
      out.write_string(v)
      out.write_string(";")
    }
    None => ()
  }
  match s.font_weight {
    Some(v) => {
      out.write_string("font-weight:")
      out.write_string(css_font_weight(v))
      out.write_string(";")
    }
    None => ()
  }
  match s.text_align {
    Some(v) => {
      out.write_string("text-align:")
      out.write_string(css_text_align(v))
      out.write_string(";")
    }
    None => ()
  }
  match s.line_height {
    Some(v) => {
      out.write_string("line-height:")
      out.write_string(px(v))
      out.write_string(";")
    }
    None => ()
  }
  match s.letter_spacing {
    Some(v) => {
      out.write_string("letter-spacing:")
      out.write_string(px(v))
      out.write_string(";")
    }
    None => ()
  }
  match s.text_decoration {
    Some(@style.DecoNone) => ()
    Some(v) => {
      out.write_string("text-decoration-line:")
      out.write_string(css_deco(v))
      out.write_string(";")
    }
    None => ()
  }
  match s.white_space {
    Some(@style.Normal) => out.write_string("white-space:normal;")
    Some(@style.NoWrap) => out.write_string("white-space:nowrap;")
    None => ()
  }
  // —— 尺寸
  match s.width {
    Some(v) => {
      out.write_string("width:")
      out.write_string(px(v))
      out.write_string(";")
    }
    None => ()
  }
  match s.width_percent {
    Some(v) => {
      out.write_string("width:")
      out.write_string(un(v))
      out.write_string("%;")
    }
    None => ()
  }
  match s.height {
    Some(v) => {
      out.write_string("height:")
      out.write_string(px(v))
      out.write_string(";")
    }
    None => ()
  }
  match s.height_percent {
    Some(v) => {
      out.write_string("height:")
      out.write_string(un(v))
      out.write_string("%;")
    }
    None => ()
  }
  match s.min_width {
    Some(v) => {
      out.write_string("min-width:")
      out.write_string(px(v))
      out.write_string(";")
    }
    None => ()
  }
  match s.min_height {
    Some(v) => {
      out.write_string("min-height:")
      out.write_string(px(v))
      out.write_string(";")
    }
    None => ()
  }
  match s.max_width {
    Some(v) => {
      out.write_string("max-width:")
      out.write_string(px(v))
      out.write_string(";")
    }
    None => ()
  }
  match s.max_height {
    Some(v) => {
      out.write_string("max-height:")
      out.write_string(px(v))
      out.write_string(";")
    }
    None => ()
  }
  match s.aspect_ratio {
    Some(v) => {
      out.write_string("aspect-ratio:")
      out.write_string(un(v))
      out.write_string(";")
    }
    None => ()
  }
  // —— 内外边距（逐边直出，与字段一一对应）
  for
    (name, v) in [
      ("padding-top", s.padding_top),
      ("padding-right", s.padding_right),
      ("padding-bottom", s.padding_bottom),
      ("padding-left", s.padding_left),
      ("margin-top", s.margin_top),
      ("margin-right", s.margin_right),
      ("margin-bottom", s.margin_bottom),
      ("margin-left", s.margin_left),
    ] {
    match v {
      Some(x) => {
        out.write_string(name)
        out.write_string(":")
        out.write_string(px(x))
        out.write_string(";")
      }
      None => ()
    }
  }
  // —— 边框：per-side（四角全 0 才逐边，与 native 回落口径同源）否则统一
  let (rtl, rtr, rbr, rbl) = @style.corner_radii_of(s, 0.0)
  let has_corner = rtl > 0.0 || rtr > 0.0 || rbr > 0.0 || rbl > 0.0
  let (bt, brt, bb, blt) = @style.side_borders_of(s)
  if !has_corner &&
    (bt.width > 0.0 || brt.width > 0.0 || bb.width > 0.0 || blt.width > 0.0) {
    for
      (edge, side) in [
        ("top", bt),
        ("right", brt),
        ("bottom", bb),
        ("left", blt),
      ] {
      if side.width > 0.0 {
        out.write_string("border-")
        out.write_string(edge)
        out.write_string("-width:")
        out.write_string(px(side.width))
        out.write_string(";")
        out.write_string("border-")
        out.write_string(edge)
        out.write_string("-color:")
        out.write_string(css_color_str(side.color))
        out.write_string(";")
        out.write_string("border-")
        out.write_string(edge)
        out.write_string("-style:solid;")
      }
    }
  } else {
    match s.border_width {
      Some(v) =>
        if v > 0.0 {
          out.write_string("border-width:")
          out.write_string(px(v))
          out.write_string(";")
          let bc = match s.border_color {
            Some(c) => css_color(c)
            None => "var(--border)"
          }
          out.write_string("border-color:")
          out.write_string(bc)
          out.write_string(";")
          out.write_string("border-style:")
          out.write_string(
            match s.border_style {
              Some(@style.Dashed) => "dashed"
              Some(@style.Dotted) => "dotted"
              _ => "solid"
            },
          )
          out.write_string(";")
        }
      None => ()
    }
  }
  // —— 圆角（统一或四角）
  match s.border_radius {
    Some(v) =>
      if v > 0.0 {
        out.write_string("border-radius:")
        out.write_string(px(v))
        out.write_string(";")
      }
    None => ()
  }
  if rtl != rtr || rtr != rbr || rbr != rbl {
    out.write_string("border-radius:")
    out.write_string(px(rtl))
    out.write_string(" ")
    out.write_string(px(rtr))
    out.write_string(" ")
    out.write_string(px(rbr))
    out.write_string(" ")
    out.write_string(px(rbl))
    out.write_string(";")
  }
  // —— flex 布局
  match s.display {
    Some(@yoga.Flex) => out.write_string("display:flex;")
    Some(@yoga.None) => out.write_string("display:none;")
    None => ()
  }
  match s.flex_direction {
    Some(v) => {
      out.write_string("flex-direction:")
      out.write_string(css_flex_direction(v))
      out.write_string(";")
    }
    None => ()
  }
  match s.flex_wrap {
    Some(v) => {
      out.write_string("flex-wrap:")
      out.write_string(css_wrap(v))
      out.write_string(";")
    }
    None => ()
  }
  match s.justify_content {
    Some(v) => {
      out.write_string("justify-content:")
      out.write_string(css_justify(v))
      out.write_string(";")
    }
    None => ()
  }
  match s.align_items {
    Some(v) => {
      out.write_string("align-items:")
      out.write_string(css_align(v))
      out.write_string(";")
    }
    None => ()
  }
  match s.align_self {
    Some(v) => {
      out.write_string("align-self:")
      out.write_string(css_align(v))
      out.write_string(";")
    }
    None => ()
  }
  match s.flex {
    Some(v) => {
      out.write_string("flex-grow:")
      out.write_string(un(v))
      out.write_string(";")
    }
    None => ()
  }
  match s.flex_shrink {
    Some(v) => {
      out.write_string("flex-shrink:")
      out.write_string(un(v))
      out.write_string(";")
    }
    None => ()
  }
  match s.flex_basis {
    Some(v) => {
      out.write_string("flex-basis:")
      out.write_string(px(v))
      out.write_string(";")
    }
    None => ()
  }
  match s.flex_basis_percent {
    Some(v) => {
      out.write_string("flex-basis:")
      out.write_string(un(v))
      out.write_string("%;")
    }
    None => ()
  }
  match s.row_gap {
    Some(v) => {
      out.write_string("row-gap:")
      out.write_string(px(v))
      out.write_string(";")
    }
    None => ()
  }
  match s.column_gap {
    Some(v) => {
      out.write_string("column-gap:")
      out.write_string(px(v))
      out.write_string(";")
    }
    None => ()
  }
  // —— 定位
  match s.position {
    Some(@yoga.Relative) => out.write_string("position:relative;")
    Some(@yoga.Absolute) => out.write_string("position:absolute;")
    None => ()
  }
  for
    (name, v) in [
      ("top", s.top),
      ("right", s.right),
      ("bottom", s.bottom),
      ("left", s.left),
    ] {
    match v {
      Some(x) => {
        out.write_string(name)
        out.write_string(":")
        out.write_string(px(x))
        out.write_string(";")
      }
      None => ()
    }
  }
  match s.z_index {
    Some(v) => {
      out.write_string("z-index:")
      out.write_string(v.to_string())
      out.write_string(";")
    }
    None => ()
  }
  // —— 变换（origin 恒中心，与 native 同口径；显式写出防外层覆盖）
  let has_tr = s.translate_x is Some(_) ||
    s.translate_y is Some(_) ||
    s.scale_x is Some(_) ||
    s.scale_y is Some(_) ||
    s.rotate is Some(_)
  if has_tr {
    out.write_string("transform-origin:center;transform:")
    if s.translate_x is Some(_) || s.translate_y is Some(_) {
      out.write_string("translate(")
      out.write_string(
        px(
          match s.translate_x {
            Some(x) => x
            None => 0.0
          },
        ),
      )
      out.write_string(",")
      out.write_string(
        px(
          match s.translate_y {
            Some(y) => y
            None => 0.0
          },
        ),
      )
      out.write_string(")")
    }
    if s.scale_x is Some(_) || s.scale_y is Some(_) {
      out.write_string("scale(")
      out.write_string(
        un(
          match s.scale_x {
            Some(x) => x
            None => 1.0
          },
        ),
      )
      out.write_string(",")
      out.write_string(
        un(
          match s.scale_y {
            Some(y) => y
            None => 1.0
          },
        ),
      )
      out.write_string(")")
    }
    match s.rotate {
      Some(deg) => {
        out.write_string("rotate(")
        out.write_string(un(deg))
        out.write_string("deg)")
      }
      None => ()
    }
    out.write_string(";")
  }
  // —— 效果
  match s.backdrop_blur {
    Some(v) =>
      if v > 0.0 {
        out.write_string("backdrop-filter:blur(")
        out.write_string(px(v))
        out.write_string(");")
      }
    None => ()
  }
  match s.opacity {
    Some(v) => {
      out.write_string("opacity:")
      out.write_string(un(v))
      out.write_string(";")
    }
    None => ()
  }
  match s.blend_mode {
    Some(v) => {
      out.write_string("mix-blend-mode:")
      out.write_string(css_blend(v))
      out.write_string(";")
    }
    None => ()
  }
  match s.overflow {
    Some(@style.Visible) => out.write_string("overflow:visible;")
    Some(@style.Hidden) => out.write_string("overflow:hidden;")
    None => ()
  }
  match s.visibility {
    Some(@style.Visible) => out.write_string("visibility:visible;")
    Some(@style.Hidden) => out.write_string("visibility:hidden;")
    None => ()
  }
  match s.cursor {
    Some(v) => {
      out.write_string("cursor:")
      out.write_string(css_cursor(v))
      out.write_string(";")
    }
    None => ()
  }
  match s.transition_ms {
    Some(v) =>
      if v > 0.0 {
        out.write_string("transition:all ")
        out.write_string(un(v))
        out.write_string("ms;")
      }
    None => ()
  }
  out.to_string()
}

///|
/// Style（含状态桶）→ CSS 规则块：`.sel { 基块 }` + 状态桶伪类（hover / active /
/// focus-visible）。用于组件基础样式单与用户 class 规则的直出。
pub fn style_css_block(selector : String, s : @style.Style) -> String {
  let out = StringBuilder()
  let base = style_to_css(s)
  if base.length() > 0 {
    out.write_string(selector)
    out.write_string("{")
    out.write_string(base)
    out.write_string("}")
  }
  match s.hover {
    Some(h) => {
      let c = style_to_css(h)
      if c.length() > 0 {
        out.write_string(selector)
        out.write_string(":hover{")
        out.write_string(c)
        out.write_string("}")
      }
    }
    None => ()
  }
  match s.active {
    Some(a) => {
      let c = style_to_css(a)
      if c.length() > 0 {
        out.write_string(selector)
        out.write_string(":active{")
        out.write_string(c)
        out.write_string("}")
      }
    }
    None => ()
  }
  match s.focus {
    Some(f) => {
      let c = style_to_css(f)
      if c.length() > 0 {
        out.write_string(selector)
        out.write_string(":focus-visible{")
        out.write_string(c)
        out.write_string("}")
      }
    }
    None => ()
  }
  out.to_string()
}

///|
/// Theme → `:root` CSS 变量：20 个颜色 token（`--primary` 这类，与 style 包的
/// color_tokens 同名单）。深浅两套各自产出，切换 = 重注一份；令牌阶（间距 /
/// 半径 / 字阶 / 时长）同批落成变量供基础样式单消费。
pub fn theme_css_vars(t : @theme.Theme) -> String {
  let out = StringBuilder()
  out.write_string(":root{")
  for
    (name, v) in [
      ("primary", t.primary),
      ("primary_light", t.primary_light),
      ("primary_hover", t.primary_hover),
      ("danger", t.danger),
      ("danger_light", t.danger_light),
      ("danger_hover", t.danger_hover),
      ("success", t.success),
      ("success_light", t.success_light),
      ("warning", t.warning),
      ("warning_light", t.warning_light),
      ("info", t.info),
      ("info_light", t.info_light),
      ("text_primary", t.text_primary),
      ("text_regular", t.text_regular),
      ("text_secondary", t.text_secondary),
      ("border", t.border),
      ("fill_hover", t.fill_hover),
      ("fill_zebra", t.fill_zebra),
      ("bg_page", t.bg_page),
      ("bg_panel", t.bg_panel),
    ] {
    out.write_string("--")
    out.write_string(name)
    out.write_string(":")
    out.write_string(v)
    out.write_string(";")
  }
  // 控件高度与令牌阶（scale.mbt 的阶数组，横杠命名）
  out.write_string("--control_height:")
  out.write_string(un(@theme.control_height))
  out.write_string("px;")
  for i, v in t.space_scale {
    out.write_string("--space-")
    out.write_string(i.to_string())
    out.write_string(":")
    out.write_string(px(v))
    out.write_string(";")
  }
  for i, v in t.radius_scale {
    out.write_string("--radius-")
    out.write_string(i.to_string())
    out.write_string(":")
    out.write_string(px(v))
    out.write_string(";")
  }
  for i, v in t.type_scale {
    out.write_string("--type-")
    out.write_string(i.to_string())
    out.write_string(":")
    out.write_string(px(v))
    out.write_string(";")
  }
  for i, v in t.duration_scale {
    out.write_string("--duration-")
    out.write_string(i.to_string())
    out.write_string(":")
    out.write_string(un(v))
    out.write_string("ms;")
  }
  out.write_string("}")
  out.to_string()
}
