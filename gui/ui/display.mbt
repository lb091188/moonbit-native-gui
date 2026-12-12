// 显示族组件：标签 / 徽标 / 头像 / 统计 / 提示条 / 卡片 / 描述列表 / 结果页 /
// 空状态 / 分隔线（带文字）/ 折线进度。
//
// CSS 风格的 `style=[("marginRight", 8.0)]` 通道未接，这里只留**类型化**参数；
// 语义色 `SemanticType` 的色值现取主题（primary/success/warning/danger/info 与
// 各自 light 档在 `theme` 已就位）。

///|
/// 语义类型（与 EP 的 type 同档）。
pub(all) enum SemanticType {
  Primary
  Success
  Warning
  Danger
  Info
}

///|
pub impl Eq for SemanticType with fn equal(self, other) {
  match (self, other) {
    (Primary, Primary)
    | (Success, Success)
    | (Warning, Warning)
    | (Danger, Danger)
    | (Info, Info) => true
    _ => false
  }
}

///|
pub extend SemanticType with Eq::{not_equal, equal}

///|
/// 语义主色（实底/文字用）。
pub fn type_color(t : SemanticType) -> String {
  match t {
    Primary => @theme.theme_primary()
    Success => @theme.theme_success()
    Warning => @theme.theme_warning()
    Danger => @theme.theme_danger()
    Info => @theme.theme_info()
  }
}

///|
/// 语义浅色（底色用）。
pub fn type_light_color(t : SemanticType) -> String {
  match t {
    Primary => @theme.theme_primary_light()
    Success => @theme.theme_success_light()
    Warning => @theme.theme_warning_light()
    Danger => @theme.theme_danger_light()
    Info => @theme.theme_info_light()
  }
}

///|
/// 语义档的 **token 名**（§1.4：token 名单就是 theme 的那 20 个颜色字段，不另设一套）。
/// 组件把语义色折进样式时用它——存的是 token 名而非某一刻的色值，换主题后绘制期
/// 现取（`type_color` / `type_light_color` 是「现在就色」的取色入口，两条各有用处）。
fn type_token(t : SemanticType) -> String {
  match t {
    Primary => "primary"
    Success => "success"
    Warning => "warning"
    Danger => "danger"
    Info => "info"
  }
}

///|
/// 语义档浅底的 token 名（对应 `type_light_color`）。
fn type_light_token(t : SemanticType) -> String {
  match t {
    Primary => "primary_light"
    Success => "success_light"
    Warning => "warning_light"
    Danger => "danger_light"
    Info => "info_light"
  }
}

///|
/// 一行文本的测量宽（组件按内容定宽时用，绕开容器拉伸）。
pub fn text_width(text : String, font : @text.Font) -> Double {
  match @text.measure_font(text, font) {
    Some(m) => m.width
    None => 0.0
  }
}

///|
/// `*_dyn` 的共用接线：订阅信号、把新值映射成内核要的文本喂给 `set`，退订随本代
/// 回收袋（重挂不留死订阅，同 `text_dyn` 的口径）。
fn[T] bind_value(
  sig : @base.Signal[T],
  of_value : (T) -> String,
  set : (String) -> Unit,
) -> Unit {
  let sid = sig.subscribe(fn(v : T) -> Unit { set(of_value(v)) })
  @base.sub_bag_register(fn() { sig.remove(sid) })
}

///|
/// 文本就是值的场合（`tag` / `avatar` 那类）直接走这条。
fn bind_text(sig : @base.Signal[String], set : (String) -> Unit) -> Unit {
  bind_value(sig, fn(v : String) -> String { v }, set)
}

///|
/// 色块标签内核：文本与其测量宽放在 `Ref` 里——静态版一次性写定，`*_dyn` 版由订阅
/// 改写（宽度跟着重算、绘制读现值）。`bind~` 收到「新文本怎么落进来」的钩子，
/// 静态调用不传即可。宽度只在挂载与订阅回调里改，不在绘制回调里改布局。
fn chip(
  text : String,
  fg : String,
  bg : String,
  height : Double,
  size : Double,
  h_pad : Double,
  width : Double,
  on_click : () -> Unit,
  clickable : Bool,
  bind~ : ((String) -> Unit) -> Unit = fn(_set : (String) -> Unit) -> Unit {
    ()
  },
  class~ : Array[@style.Style] = [],
) -> @widget.Node {
  let blocks : Array[@style.Style] = [
    match bg_block(bg) {
      Some(b) => b
      None => @style.empty_style()
    },
    match fg_block(fg) {
      Some(b) => b
      None => @style.empty_style()
    },
  ]
  // 显式宽度折进匿名块（class 给宽度时按数组顺序覆盖）；没给就走测量宽
  let anon = if width > 0.0 {
    @style.merge_all(blocks + [@style.style(width~)])
  } else {
    @style.merge_all(blocks)
  }
  @widget.node_of_new(fn(w : @widget.Widget) -> @widget.Widget {
    w.kind = "ui-chip"
    watch_theme()
    fold_style(w, @style.empty_style(), anon, class)
    // 字号口径：class 给了 font_size 就以它为准（与文本件 text_eff 的取值序
    // 同源），散参 size 只是没有覆盖时的缺省——否则「class 改字号不跟着改宽」
    // 的边界永远在（P2-e 边界②）。测量与绘制共用这一份字体。
    let s0 = @style.resolved(w)
    let font = @text.Font::new(
      "",
      match s0.font_size {
        Some(v) => v
        None => size
      },
    )
    let txt : Ref[String] = Ref(text)
    let tw : Ref[Double] = Ref(text_width(text, font))
    let sync_width : () -> Unit = fn() -> Unit {
      // 样式里给了宽度（散参数或 class）就不越权改写测量宽
      let s = @style.resolved(w)
      if s.width is None && s.width_percent is None {
        w.node.set_width(@yoga.fixed(tw.val + h_pad * 2.0))
      }
    }
    sync_width()
    w.node.set_height(@yoga.fixed(height))
    w.on_pre_paint = Some(fn(self : @widget.Widget) -> Unit {
      let st_p = @style.style_for(self)
      let rad_p = @style.number_of(st_p.border_radius, @theme.radius_ctrl())
      self.clip_rounded = rad_p > 0.0
      self.style_clip_radius = rad_p
    })
    w.on_draw = Some(fn(
      self : @widget.Widget,
      p : @render.Painter,
      r : @base.Rect,
    ) -> Unit {
      let s = @style.style_for(self)
      p.set_fill_color(@style.color_of(s.background_color, ""))
      p.fill_round_rect(
        0.0,
        0.0,
        r.w,
        r.h,
        @style.number_of(s.border_radius, @theme.radius_ctrl()),
      )
      let _ = @text.draw_at(
        p,
        (r.w - tw.val) / 2.0,
        ((r.h - font.size * 1.5) / 2.0).max(0.0),
        txt.val,
        font,
        @style.color_of(s.color, "#000000"),
      )
    })
    if clickable {
      w.on_pointer = Some(fn(
        self : @widget.Widget,
        ev : @widget.PointerEvent,
      ) -> Bool {
        match ev.kind {
          @widget.PointerKind::Down => true
          @widget.PointerKind::Up => {
            let inside_x = ev.x >= 0.0 && ev.x <= self.rect.w
            let inside_y = ev.y >= 0.0 && ev.y <= self.rect.h
            if inside_x && inside_y {
              on_click()
            }
            false
          }
          _ => false
        }
      })
    }
    bind(fn(v : String) -> Unit {
      txt.val = v
      tw.val = text_width(v, font)
      sync_width()
      @widget.invalidate()
    })
    w
  })
}

///|
/// 语义色标签（浅底 + 主色字）。语义色按 token 名折进样式，换主题后现取。
pub fn tag_of_type(
  text : String,
  t : SemanticType,
  font_size~ : Double = 12.0,
  class~ : Array[@style.Style] = [],
) -> @widget.Node {
  chip(
    text,
    type_token(t),
    type_light_token(t),
    24.0,
    font_size,
    8.0,
    0.0,
    fn() { () },
    false,
    class~,
  )
}

///|
/// 语义色标签的信号版（§3 通则：`x` 收值 + `x_dyn` 收 `Signal[T]`）：文本变了就地
/// 改字并重算宽度，不重建子树。
pub fn tag_of_type_dyn(
  text : @base.Signal[String],
  t : SemanticType,
  font_size~ : Double = 12.0,
  class~ : Array[@style.Style] = [],
) -> @widget.Node {
  chip(
    text.get(),
    type_token(t),
    type_light_token(t),
    24.0,
    font_size,
    8.0,
    0.0,
    fn() { () },
    false,
    bind=fn(set : (String) -> Unit) -> Unit { bind_text(text, set) },
    class~,
  )
}

///|
/// 自定色标签（实底 + 白字）。
pub fn tag(
  text : String,
  color : String,
  font_size~ : Double = 12.0,
  class~ : Array[@style.Style] = [],
) -> @widget.Node {
  chip(
    text,
    "#ffffff",
    color,
    24.0,
    font_size,
    8.0,
    0.0,
    fn() { () },
    false,
    class~,
  )
}

///|
/// 自定色标签的信号版：用法同 [tag_of_type_dyn]。
pub fn tag_dyn(
  text : @base.Signal[String],
  color : String,
  font_size~ : Double = 12.0,
  class~ : Array[@style.Style] = [],
) -> @widget.Node {
  chip(
    text.get(),
    "#ffffff",
    color,
    24.0,
    font_size,
    8.0,
    0.0,
    fn() { () },
    false,
    bind=fn(set : (String) -> Unit) -> Unit { bind_text(text, set) },
    class~,
  )
}

///|
/// 徽标文本：超过 `max` 显示「max+」。
fn badge_text(value : Int32, max : Int32) -> String {
  if value > max {
    max.to_string() + "+"
  } else {
    value.to_string()
  }
}

///|
/// 数字徽标：超过 `max` 显示「max+」，底色默认危险色（token `danger`）。
pub fn badge_count(
  value : Int32,
  max~ : Int32 = 99,
  color~ : String = "",
  class~ : Array[@style.Style] = [],
) -> @widget.Node {
  chip(
    badge_text(value, max),
    "#ffffff",
    if color.length() > 0 {
      color
    } else {
      "danger"
    },
    18.0,
    11.0,
    5.0,
    0.0,
    fn() { () },
    false,
    class~,
  )
}

///|
/// 数字徽标的信号版：未读数这类整数源直接进 `Signal[Int]`，截断规则与静态版同一份。
pub fn badge_count_dyn(
  value : @base.Signal[Int32],
  max~ : Int32 = 99,
  color~ : String = "",
  class~ : Array[@style.Style] = [],
) -> @widget.Node {
  chip(
    badge_text(value.get(), max),
    "#ffffff",
    if color.length() > 0 {
      color
    } else {
      "danger"
    },
    18.0,
    11.0,
    5.0,
    0.0,
    fn() { () },
    false,
    bind=fn(set : (String) -> Unit) -> Unit {
      bind_value(value, fn(v : Int32) -> String { badge_text(v, max) }, set)
    },
    class~,
  )
}

///|
/// 圆点徽标（无数字，只提示「有新东西」）。
pub fn badge_dot(
  size~ : Double = 8.0,
  color~ : String = "",
  class~ : Array[@style.Style] = [],
) -> @widget.Node {
  let d = size
  let bg = if color.length() > 0 { color } else { "danger" }
  @widget.node_of_new(fn(w : @widget.Widget) -> @widget.Widget {
    w.kind = "ui-badge-dot"
    watch_theme()
    w.node.set_width(@yoga.fixed(d))
    w.node.set_height(@yoga.fixed(d))
    let anon = match bg_block(bg) {
      Some(b) => b
      None => @style.empty_style()
    }
    fold_style(w, @style.empty_style(), anon, class)
    w.on_draw = Some(fn(
      self : @widget.Widget,
      p : @render.Painter,
      r : @base.Rect,
    ) -> Unit {
      let s = @style.style_for(self)
      p.set_fill_color(@style.color_of(s.background_color, ""))
      // 圆点=直径的一半；class 给了 border_radius 就按它（要方角写 0）
      let half = r.w.min(r.h) / 2.0
      p.fill_round_rect(
        0.0,
        0.0,
        r.w,
        r.h,
        @style.number_of(s.border_radius, half).min(half),
      )
    })
    w
  })
}

///|
/// 头像取首字符（空串给「?」）。
fn first_char(text : String) -> String {
  let head = text.to_array()
  if head.length() > 0 {
    head[0].to_string()
  } else {
    "?"
  }
}

///|
/// 头像内核：字符放 `Ref` 里，静态版一次写定、`*_dyn` 版由订阅改写（尺寸固定，
/// 不用重算布局）。
fn avatar_of(
  one : String,
  size : Double,
  background_color : String,
  bind~ : ((String) -> Unit) -> Unit = fn(_set : (String) -> Unit) -> Unit {
    ()
  },
  class~ : Array[@style.Style] = [],
) -> @widget.Node {
  let d = size
  let font = @text.Font::new("", size * 0.45)
  let blocks : Array[@style.Style] = [
    match
      bg_block(
        if background_color.length() > 0 {
          background_color
        } else {
          "info_light"
        },
      ) {
      Some(b) => b
      None => @style.empty_style()
    },
    match fg_block("text_regular") {
      Some(b) => b
      None => @style.empty_style()
    },
  ]
  let anon = @style.merge_all(blocks)
  @widget.node_of_new(fn(w : @widget.Widget) -> @widget.Widget {
    w.kind = "ui-avatar"
    watch_theme()
    let ch : Ref[String] = Ref(one)
    w.node.set_width(@yoga.fixed(d))
    w.node.set_height(@yoga.fixed(d))
    fold_style(w, @style.empty_style(), anon, class)
    w.on_draw = Some(fn(
      self : @widget.Widget,
      p : @render.Painter,
      r : @base.Rect,
    ) -> Unit {
      let s = @style.style_for(self)
      // 头像方圆随令牌：开=正圆（class 给 `border_radius` 可按档切方角圆），关=方块
      let rad = @style.number_of(s.border_radius, @theme.radius_ctrl())
      p.set_fill_color(@style.color_of(s.background_color, ""))
      if rad > 0.0 {
        p.fill_round_rect(0.0, 0.0, r.w, r.h, (r.w / 2.0).min(rad))
      } else {
        p.fill_rect(0.0, 0.0, r.w, r.h)
      }
      let tw = text_width(ch.val, font)
      let th = @text.line_height_font(font).unwrap_or(14).to_double()
      let _ = @text.draw_at(
        p,
        (r.w - tw) / 2.0,
        (r.h - th) / 2.0,
        ch.val,
        font,
        @style.color_of(s.color, ""),
      )
    })
    bind(fn(v : String) -> Unit {
      ch.val = v
      @widget.invalidate()
    })
    w
  })
}

///|
/// 头像：取文本首字符居中（无图时的占位形态）。
pub fn avatar(
  text : String,
  size~ : Double = 32.0,
  background_color~ : String = "",
  class~ : Array[@style.Style] = [],
) -> @widget.Node {
  avatar_of(first_char(text), size, background_color, class~)
}

///|
/// 头像的信号版：昵称/用户名换了就换首字符，尺寸不变。
pub fn avatar_dyn(
  text : @base.Signal[String],
  size~ : Double = 32.0,
  background_color~ : String = "",
  class~ : Array[@style.Style] = [],
) -> @widget.Node {
  avatar_of(
    first_char(text.get()),
    size,
    background_color,
    bind=fn(set : (String) -> Unit) -> Unit {
      bind_value(text, fn(v : String) -> String { first_char(v) }, set)
    },
    class~,
  )
}

///|
/// 统计数字内核：数值行的文本与宽度放 `Ref`（`*_dyn` 版由订阅改写并跟着重算宽度）。
/// 绘制期只读样式槽：数值行的色就是 `color`（散参数 `precision_color` 折进来，
/// 默认 token `text_primary`），小标题走内置次要文字色。
fn statistic_of(
  title : String,
  line : String,
  precision_color : String,
  bind~ : ((String) -> Unit) -> Unit = fn(_set : (String) -> Unit) -> Unit {
    ()
  },
  class~ : Array[@style.Style] = [],
) -> @widget.Node {
  let vfont = @text.Font::new("", 22.0)
  let tfont = @text.Font::new("", 12.0)
  let anon = match
    fg_block(
      if precision_color.length() > 0 {
        precision_color
      } else {
        "text_primary"
      },
    ) {
    Some(b) => b
    None => @style.empty_style()
  }
  @widget.node_of_new(fn(w : @widget.Widget) -> @widget.Widget {
    w.kind = "ui-statistic"
    watch_theme()
    let txt : Ref[String] = Ref(line)
    // 宽度在挂载与订阅回调里按测量算定（绘制回调里改布局会把 paint 变成布局的写入方）
    let vw : Ref[Double] = Ref(text_width(line, vfont))
    let title_w = text_width(title, tfont) + 4.0
    let sync_width : () -> Unit = fn() -> Unit {
      w.node.set_width(@yoga.fixed((vw.val + 4.0).max(title_w)))
    }
    sync_width()
    w.node.set_height(@yoga.fixed(56.0))
    fold_style(w, @style.empty_style(), anon, class)
    w.on_draw = Some(fn(
      self : @widget.Widget,
      p : @render.Painter,
      _r : @base.Rect,
    ) -> Unit {
      let s = @style.style_for(self)
      let _ = @text.draw_at(
        p,
        0.0,
        2.0,
        title,
        tfont,
        @theme.theme_text_secondary(),
      )
      let _ = @text.draw_at(
        p,
        0.0,
        22.0,
        txt.val,
        vfont,
        @style.color_of(s.color, ""),
      )
    })
    bind(fn(v : String) -> Unit {
      txt.val = v
      vw.val = text_width(v, vfont)
      sync_width()
      @widget.invalidate()
    })
    w
  })
}

///|
/// 统计数字：小标题在上，数值在下（数值可带前后缀）。
pub fn statistic(
  title : String,
  value : String,
  precision_color~ : String = "",
  prefix~ : String = "",
  class~ : Array[@style.Style] = [],
) -> @widget.Node {
  statistic_of(title, prefix + value, precision_color, class~)
}

///|
/// 统计数字的信号版：数值走 `Signal[String]`（KPI 这类每轮刷新要换数的场合），
/// 标题与前缀建树时定死。
pub fn statistic_dyn(
  title : String,
  value : @base.Signal[String],
  precision_color~ : String = "",
  prefix~ : String = "",
  class~ : Array[@style.Style] = [],
) -> @widget.Node {
  statistic_of(
    title,
    prefix + value.get(),
    precision_color,
    bind=fn(set : (String) -> Unit) -> Unit {
      bind_value(value, fn(v : String) -> String { prefix + v }, set)
    },
    class~,
  )
}

///|
/// §2 合并：带字分隔线并入 `ui/basic.mbt` 的 `divider`（`text=` 即本档）。

///|
/// 提示条：语义色浅底 + 主色标题与描述。浅底折进 `background_color`、主色（标题与
/// 左缘 3px 强调条）折进 `color`，都存 token 名，所以换主题后现取；`class` 可覆盖。
/// `closable` 时点右上角 ✕ **收起整条横幅**（这是 ✕ 的本体行为，默认回调就是
/// 「只收起」）；`on_close` 是收起之外的可选通知，不负责收起本身。
pub fn alert(
  title : String,
  description~ : String = "",
  t~ : SemanticType = Info,
  closable~ : Bool = false,
  on_close~ : () -> Unit = fn() { () },
  class~ : Array[@style.Style] = [],
) -> @widget.Node {
  let tf = @text.Font::new("", 13.0, weight=@text.SemiBold)
  let df = @text.Font::new("", 12.0)
  let blocks : Array[@style.Style] = [
    match bg_block(type_light_token(t)) {
      Some(b) => b
      None => @style.empty_style()
    },
    match fg_block(type_token(t)) {
      Some(b) => b
      None => @style.empty_style()
    },
  ]
  let anon = @style.merge_all(blocks)
  @widget.node_of_new(fn(w : @widget.Widget) -> @widget.Widget {
    w.kind = "ui-alert"
    watch_theme()
    w.node.set_height(
      @yoga.fixed(if description.length() > 0 { 56.0 } else { 36.0 }),
    )
    w.node.set_width(@yoga.percent(100.0))
    fold_style(w, @style.empty_style(), anon, class)
    w.on_draw = Some(fn(
      self : @widget.Widget,
      p : @render.Painter,
      r : @base.Rect,
    ) -> Unit {
      let s = @style.style_for(self)
      let light = @style.color_of(s.background_color, "")
      let main = @style.color_of(s.color, "")
      p.set_fill_color(light)
      let rad = @style.number_of(s.border_radius, @theme.radius_ctrl())
      if rad > 0.0 {
        p.fill_round_rect(0.0, 0.0, r.w, r.h, rad)
      } else {
        p.fill_rect(0.0, 0.0, r.w, r.h)
      }
      p.set_fill_color(main)
      p.fill_rect(0.0, 0.0, 3.0, r.h)
      if closable {
        // 关闭标记与热区同源：右缘 24×24 热区，✕ 在热区中心（垂直居中于整条横幅）
        @icons.draw_icon(
          p,
          @icons.IconKind::Close2,
          r.w - 12.0,
          r.h / 2.0,
          6.0,
          main,
        )
      }
      let _ = @text.draw_at(p, 12.0, 6.0, title, tf, main)
      if description.length() > 0 {
        let _ = @text.draw_at(
          p,
          12.0,
          28.0,
          description,
          df,
          @theme.theme_text_regular(),
        )
      }
    })
    if closable {
      w.on_pointer = Some(fn(
        self : @widget.Widget,
        ev : @widget.PointerEvent,
      ) -> Bool {
        match ev.kind {
          @widget.PointerKind::Down => true
          @widget.PointerKind::Up => {
            // 关闭热区在右缘 24×24（垂直居中）。✕ 的本体行为是收起（回调留默认
            // 就是「只收起」，真机反馈「点了不关」正是缺了这一步）；收起会让
            // 下方内容整列回流，走全窗置脏
            let cy = (self.rect.h - 24.0) / 2.0
            if ev.x >= self.rect.w - 24.0 && ev.y >= cy && ev.y <= cy + 24.0 {
              self.set_visible(false)
              @widget.invalidate()
              on_close()
            }
            false
          }
          _ => false
        }
      })
    }
    w
  })
}

///|
/// 卡片：可选标题栏 + 内容区，面板底 + 描边（`class` 交给外层容器）。
pub fn card(
  children : Array[@widget.Node],
  title~ : String = "",
  padding~ : Double = 12.0,
  row_gap~ : Double = 6.0,
  class~ : Array[@style.Style] = [],
) -> @widget.Node {
  let body : Array[@widget.Node] = []
  if title.length() > 0 {
    body.push(
      text(
        title,
        font_size=14.0,
        weight=@text.SemiBold,
        color="text_primary",
        wrap=false,
      ),
    )
    body.push(divider())
  }
  for c in children {
    body.push(c)
  }
  view(
    body,
    padding~,
    row_gap~,
    background_color="bg_panel",
    border_color="border",
    // 基准：卡片层圆角 6（调用方 class 在后，覆写这条默认皮肤）
    class=[@style.style(border_radius=@theme.radius_card())] + class,
  )
}

///|
/// 描述列表：`items` 是 (标签, 值) 对，逐行排布。`label_width` 是标签列的
/// 最小宽度（值列起点随之对齐）。
pub fn descriptions(
  items : Array[(String, String)],
  title~ : String = "",
  label_width~ : Double = 96.0,
  class~ : Array[@style.Style] = [],
) -> @widget.Node {
  let rows : Array[@widget.Node] = []
  if title.length() > 0 {
    rows.push(text(title, font_size=14.0, weight=@text.SemiBold, wrap=false))
  }
  for kv in items {
    rows.push(
      view(
        [
          text(kv.0, font_size=12.0, color="text_secondary", wrap=false, handle=fn(
            w : @widget.Widget,
          ) -> Unit {
            w.node.set_min_width(@yoga.fixed(label_width))
          }),
          text(kv.1, font_size=12.0, wrap=false),
        ],
        direction=@yoga.Row,
        column_gap=8.0,
      ),
    )
  }
  view(rows, row_gap=4.0, class~)
}

///|
/// 空状态：图标 + 描述，居中。
pub fn empty(
  description~ : String = "暂无数据",
  class~ : Array[@style.Style] = [],
) -> @widget.Node {
  view(
    [
      icon(@icons.IconKind::Box, size=42.0, color="border"),
      text(
        description,
        font_size=12.0,
        color="text_secondary",
        align=@text.Center,
        wrap=false,
      ),
    ],
    padding=16.0,
    row_gap=8.0,
    align_items=@yoga.AlignItems::Center,
    class~,
  )
}

///|
/// 结果页：语义图标 + 标题 + 副标题（图标色存 token 名，换主题现取）。
pub fn result(
  title : String,
  subtitle~ : String = "",
  t~ : SemanticType = Success,
  class~ : Array[@style.Style] = [],
) -> @widget.Node {
  let kind = match t {
    Success => @icons.IconKind::Finished
    Danger => @icons.IconKind::CircleClose
    Warning => @icons.IconKind::Warning
    Info => @icons.IconKind::Info
    Primary => @icons.IconKind::Check
  }
  view(
    [
      icon(kind, size=40.0, color=type_token(t)),
      text(
        title,
        font_size=16.0,
        weight=@text.SemiBold,
        align=@text.Center,
        wrap=false,
      ),
      text(
        subtitle,
        font_size=12.0,
        color="text_secondary",
        align=@text.Center,
        wrap=false,
      ),
    ],
    padding=16.0,
    row_gap=6.0,
    align_items=@yoga.AlignItems::Center,
    class~,
  )
}

///|
/// 折线进度（带百分比文字）：`state` 取 0..max。
pub fn progress_line(
  state : @base.Store[Double],
  max~ : Double = 1.0,
  width~ : Double = 200.0,
  label_side~ : Bool = true,
  class~ : Array[@style.Style] = [],
) -> @widget.Node {
  let hi = if max > 0.0 { max } else { 1.0 }
  let bar = progress(state, max=hi, width=(width - 44.0).max(20.0), height=8.0)
  if label_side {
    let pct = @widget.node_of_new(fn(w : @widget.Widget) -> @widget.Widget {
      follow_store_at(w, state)
      watch_theme()
      // 百分比列要按字高占位，否则 11px 的字被 8px 的条高裁掉
      w.node.set_width(@yoga.fixed(40.0))
      w.node.set_height(@yoga.fixed(16.0))
      let font = @text.Font::new("", 11.0)
      w.on_draw = Some(fn(
        _self : @widget.Widget,
        p : @render.Painter,
        _r : @base.Rect,
      ) -> Unit {
        let ratio = (state.get() / hi).clamp(min=0.0, max=1.0)
        let txt = (ratio * 100.0).round().to_int().to_string() + "%"
        let _ = @text.draw_at(
          p,
          0.0,
          0.0,
          txt,
          font,
          @theme.theme_text_regular(),
        )
      })
      w
    })
    view(
      [bar, pct],
      direction=@yoga.Row,
      column_gap=4.0,
      align_items=@yoga.AlignItems::Center,
      class~,
    )
  } else {
    view([bar], align_items=@yoga.AlignItems::Center, class~)
  }
}

///|
/// 时间线一行：左列 20px 画色点与贯通竖线，右列标题 + 描述。
fn timeline_row(
  title : String,
  desc : String,
  t : SemanticType,
  first : Bool,
  last : Bool,
  height : Double,
  pad : Double,
) -> @widget.Node {
  // 行间距画进**本行**里（marker 与行盒一起长到 height+pad）：
  // 用 `row_gap` 分行会让连接线在每一处间隙断开
  let box_h = height + pad
  let blocks : Array[@style.Style] = [
    match bg_block(type_token(t)) {
      Some(b) => b
      None => @style.empty_style()
    },
    match border_block("border") {
      Some(b) => b
      None => @style.empty_style()
    },
  ]
  let anon = @style.merge_all(blocks)
  let mark = @widget.node_of_new(fn(w : @widget.Widget) -> @widget.Widget {
    w.node.set_width(@yoga.fixed(20.0))
    w.node.set_height(@yoga.fixed(box_h))
    fold_style(w, @style.empty_style(), anon, [])
    w.on_draw = Some(fn(
      self : @widget.Widget,
      p : @render.Painter,
      _r : @base.Rect,
    ) -> Unit {
      let s = @style.style_for(self)
      let cy = height / 2.0
      // 首行从点心起、末行到点心止，其余行整条贯通（含本行的行间距）
      let top = if first { cy } else { 0.0 }
      let bottom = if last { cy } else { box_h }
      if bottom > top {
        p.set_fill_color(@style.color_of(s.border_color, @theme.theme_border()))
        p.fill_rect(9.0, top, 2.0, bottom - top)
      }
      p.set_fill_color(@style.color_of(s.background_color, ""))
      let rad = @theme.radius_ctrl()
      if rad > 0.0 {
        p.fill_round_rect(5.0, cy - 5.0, 10.0, 10.0, 5.0)
      } else {
        p.fill_rect(5.0, cy - 5.0, 10.0, 10.0)
      }
    })
    w
  })
  view(
    [
      mark,
      view(
        [
          text(
            title,
            font_size=13.0,
            weight=@text.SemiBold,
            color="text_primary",
            wrap=false,
          ),
          text(desc, font_size=12.0, color="text_secondary", wrap=false),
        ],
        grow=1.0,
        handle=fn(w : @widget.Widget) -> Unit {
          w.set_padding(top=2.0, left=8.0)
        },
      ),
    ],
    direction=@yoga.Row,
    align_items=@yoga.AlignItems::FlexStart,
    height=box_h,
  )
}

///|
/// 时间线（EP Timeline）：`items` 是 (标题, 描述, 语义色)，逐行等高排布；
/// 连接线首行从点心起、末行到点心止，中间（含行间距）不断线。
pub fn timeline(
  items : Array[(String, String, SemanticType)],
  item_height~ : Double = 56.0,
  gap~ : Double = 12.0,
  class~ : Array[@style.Style] = [],
) -> @widget.Node {
  let rows : Array[@widget.Node] = []
  let n = items.length()
  for i = 0; i < n; i = i + 1 {
    let input = items[i]
    let is_last = i == n - 1
    rows.push(
      timeline_row(
        input.0,
        input.1,
        input.2,
        i == 0,
        is_last,
        item_height,
        if is_last {
          0.0
        } else {
          gap
        },
      ),
    )
  }
  view(rows, class~)
}

///|
/// 轮播句柄：自动轮播开关、待触发的延时句柄、当前页、悬停暂停标志与切换入口。
/// `carousel` 挂载后会把 `switch` 接到真实切页函数，句柄因此可以在挂载前后
/// 同一份用（调用方拿着它随时切页/停转，不必再找控件）。
pub(all) struct CarouselHandle {
  running : Ref[Bool]
  timer : Ref[Int32]
  cur : Ref[Int32]
  paused : Ref[Bool]
  switch : Ref[(Int32) -> Unit]
}

///|
/// 建轮播句柄（默认自动轮播中、停在第 0 页）。
pub fn CarouselHandle::make() -> CarouselHandle {
  {
    running: Ref(true),
    timer: Ref(0),
    cur: Ref(0),
    paused: Ref(false),
    switch: Ref(fn(_i) { () }),
  }
}

///|
/// 是否还在自动轮播（手动切页与指示点不受这个开关影响）。
pub fn CarouselHandle::is_running(self : CarouselHandle) -> Bool {
  self.running.val
}

///|
/// 当前页下标。
pub fn CarouselHandle::index(self : CarouselHandle) -> Int32 {
  self.cur.val
}

///|
/// 切到第 `i` 页（越界回绕；挂载前的调用是空操作）。
pub fn carousel_goto(handle : CarouselHandle, i : Int32) -> Unit {
  (handle.switch.val)(i)
}

///|
/// 手动暂停/恢复自动轮播。页面内容自己吃掉了全部指针事件（连移动与离开都不冒泡
/// 上来）时用这个自己控制，组件默认的悬停暂停见 `carousel`。
pub fn carousel_pause(handle : CarouselHandle, v : Bool) -> Unit {
  handle.paused.val = v
}

///|
/// 停止自动轮播（不可恢复；手动切页仍可用）。登记项随下一拍或控件丢弃清扫
/// 自动摘除，不必也不能手工清拍。
pub fn carousel_stop(handle : CarouselHandle) -> Unit {
  handle.running.val = false
}

///|
/// 轮播（EP Carousel）：面板序列 + 左右箭头 + 底部指示点。
/// `interval_ms > 0` 且页数大于 1 时自动轮播（每 `interval_ms` 毫秒前进一页，
/// 指针停在轮播上暂停、离开恢复）；面板全部预建，切页只翻显隐。
pub fn carousel(
  pages : Array[@widget.Node],
  width~ : Double = 360.0,
  height~ : Double = 180.0,
  interval_ms~ : Int32 = 3000,
  rotation~ : CarouselHandle = CarouselHandle::make(),
  class~ : Array[@style.Style] = [],
  handle~ : (@widget.Widget) -> Unit = default_handle,
) -> @widget.Node {
  let n = pages.length()
  let cur = rotation.cur
  @widget.node_of_new(fn(w : @widget.Widget) -> @widget.Widget {
    w.kind = "ui-carousel"
    watch_theme()
    w.node.set_flex_direction(@yoga.Column)
    w.node.set_width(@yoga.fixed(width))
    w.node.set_height(@yoga.fixed(height + 24.0))
    if n > 0 {
      let panels : Array[@widget.Widget] = []
      // 切页：越界回绕；面板只显示当前页（预建 + 显隐，不销毁子树）
      fn do_switch(i : Int32) -> Unit {
        let idx = if i < 0 { n - 1 } else if i >= n { 0 } else { i }
        if idx != cur.val {
          panels[cur.val].set_visible(false)
          panels[idx].set_visible(true)
          cur.val = idx
          @widget.invalidate()
        }
      }

      rotation.switch.val = fn(i : Int32) -> Unit { do_switch(i) }
      let stage = @widget.Widget::new()
      stage.node.set_flex_direction(@yoga.Column)
      stage.node.set_flex_grow(1.0)
      stage.node.set_min_width(@yoga.fixed(0.0))
      stage.node.set_min_height(@yoga.fixed(0.0))
      for i = 0; i < n; i = i + 1 {
        let pc = @widget.Widget::new()
        pc.node.set_flex_direction(@yoga.Column)
        // 面板撑满舞台：固定宽会让两侧箭头的热区被盖住
        pc.node.set_flex_grow(1.0)
        pc.node.set_min_height(@yoga.fixed(0.0))
        pc.node.set_align_self(Some(@yoga.AlignItems::Stretch))
        pc.set_visible(i == 0)
        let _ = (pages[i].mount)(pc)
        stage.append_child(pc)
        panels.push(pc)
      }

      fn arrow(right : Bool) -> @widget.Widget {
        let a = @widget.Widget::new()
        a.node.set_width(@yoga.fixed(24.0))
        a.node.set_height(@yoga.fixed(height))
        a.on_draw = Some(fn(
          self : @widget.Widget,
          p : @render.Painter,
          r : @base.Rect,
        ) -> Unit {
          if self.hovered {
            p.set_fill_color(@theme.theme_fill_hover())
            p.fill_round_rect(0.0, 0.0, r.w, r.h, @theme.radius_ctrl())
          }
          let cx = r.w / 2.0
          let cy = r.h / 2.0
          p.set_fill_color(@theme.theme_text_regular())
          p.begin_path()
          if right {
            p.move_to(cx - 4.0, cy - 5.0)
            p.line_to(cx + 4.0, cy)
            p.line_to(cx - 4.0, cy + 5.0)
          } else {
            p.move_to(cx + 4.0, cy - 5.0)
            p.line_to(cx - 4.0, cy)
            p.line_to(cx + 4.0, cy + 5.0)
          }
          p.close_path()
          p.fill()
        })
        a.cursor = @widget.CURSOR_HAND
        a.on_pointer = Some(fn(
          _self : @widget.Widget,
          ev : @widget.PointerEvent,
        ) -> Bool {
          match ev.kind {
            @widget.PointerKind::Down => {
              do_switch(if right { cur.val + 1 } else { cur.val - 1 })
              true
            }
            _ => false
          }
        })
        a
      }

      let stage_row = @widget.Widget::new()
      stage_row.node.set_flex_direction(@yoga.Row)
      stage_row.node.set_height(@yoga.fixed(height))
      stage_row.append_child(arrow(false))
      stage_row.append_child(stage)
      stage_row.append_child(arrow(true))
      w.append_child(stage_row)

      let dots_row = @widget.Widget::new()
      dots_row.node.set_flex_direction(@yoga.Row)
      dots_row.node.set_height(@yoga.fixed(24.0))
      dots_row.node.set_justify_content(@yoga.JustifyContent::Center)
      for i = 0; i < n; i = i + 1 {
        let dot = @widget.Widget::new()
        dot.node.set_width(@yoga.fixed(8.0))
        dot.node.set_height(@yoga.fixed(8.0))
        dot.set_margin(top=8.0, bottom=4.0, left=4.0, right=4.0)
        let di = i
        dot.on_draw = Some(fn(
          _self : @widget.Widget,
          p : @render.Painter,
          r : @base.Rect,
        ) -> Unit {
          p.set_fill_color(
            if cur.val == di {
              @theme.theme_primary()
            } else {
              @theme.theme_border()
            },
          )
          // 指示点方圆随令牌：开=正圆，关=方块
          let rad = @theme.radius_ctrl()
          if rad > 0.0 {
            p.fill_round_rect(0.0, 0.0, r.w, r.h, r.w / 2.0)
          } else {
            p.fill_rect(0.0, 0.0, r.w, r.h)
          }
        })
        dot.cursor = @widget.CURSOR_HAND
        dot.on_pointer = Some(fn(
          _self : @widget.Widget,
          ev : @widget.PointerEvent,
        ) -> Bool {
          match ev.kind {
            @widget.PointerKind::Down => {
              do_switch(di)
              true
            }
            _ => false
          }
        })
        dots_row.append_child(dot)
      }
      w.append_child(dots_row)

      // 悬停暂停：指针进到本控件（父链才会收到移动）即停，离开（宿主补发的
      // Leave 沿同一条路径上来）即恢复
      w.on_pointer = Some(fn(
        _self : @widget.Widget,
        ev : @widget.PointerEvent,
      ) -> Bool {
        match ev.kind {
          @widget.PointerKind::Move => {
            rotation.paused.val = true
            false
          }
          @widget.PointerKind::Leave => {
            rotation.paused.val = false
            false
          }
          _ => false
        }
      })
      if interval_ms > 0 && n > 1 {
        // 拍归中央动画登记表：on_draw 喂表即登记/复活，离屏停表、表空即停
        // （口径见 anim_clock.mbt）；本组件不自起定时器链
        let tick : Ref[() -> Unit] = Ref(fn() { () })
        // 被换树摘下就断链并摘登记项
        w.on_discard = Some(fn(_w) {
          rotation.running.val = false
          anim_clock_drop(w.id)
        })
        tick.val = fn() -> Unit {
          if !rotation.running.val {
            anim_clock_drop(w.id)
            return
          }
          if !rotation.paused.val {
            do_switch(cur.val + 1)
          }
        }
        // 根控件本无自绘：挂一只只喂表不画东西的 on_draw
        w.on_draw = Some(fn(
          _self : @widget.Widget,
          _p : @render.Painter,
          _r : @base.Rect,
        ) -> Unit {
          if rotation.running.val {
            anim_clock_feed(w, tick.val, interval_ms=interval_ms)
          }
        })
      }
    }
    fold_style(w, @style.empty_style(), @style.empty_style(), class)
    handle(w)
    w
  })
}
