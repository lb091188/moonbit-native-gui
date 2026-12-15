// 基础原语：容器 / 面板 / 分隔线 / 文本 / 图像 / 图标（§2 前端化命名后）。
// 一律返回 `@widget.Node`（建树不实例化），颜色在 `on_draw` 里现取主题值。
//
// 禁用态配色暂用「fill_hover 底 + text_secondary 字」，真正的 disabled 色板
// 待补进 `Theme`。

///|
/// `view` 的有效圆角：样式槽给了正半径优先；否则按 `corner_radius` 参数
/// （0 显式直角 / 正数档位）兜底，再没有（默认 -1）随控件令牌方圆。
fn view_radius(s : @style.Style, corner_radius : Double) -> Double {
  let rad0 = @style.number_of(s.border_radius, 0.0)
  if rad0 > 0.0 {
    rad0
  } else if corner_radius == 0.0 {
    0.0
  } else if corner_radius > 0.0 {
    corner_radius
  } else {
    @theme.radius_ctrl()
  }
}

///|
/// 通用容器：方向、两个轴的间距、内边距、尺寸、底色与描边。
/// 尺寸给 0 表示按内容；要撑满剩余空间用 `grow=1.0`。
pub fn view(
  /// 装进容器的子节点，按主轴方向依次排。
  children : Array[@widget.Node],
  /// 设主轴方向（Column / Row 等）。
  direction~ : @yoga.FlexDirection = @yoga.Column,
  /// 拉开纵向相邻子节点的间隙。
  row_gap~ : Double = 0.0,
  /// 拉开横向相邻子节点的间隙。
  column_gap~ : Double = 0.0,
  /// 内缩四边同宽的内边距。
  padding~ : Double = 0.0,
  /// 定死宽度，0 = 按内容测量。
  width~ : Double = 0.0,
  /// 定死高度，0 = 按内容测量。
  height~ : Double = 0.0,
  /// 按父容器主轴余量占位，0 = 不参与分配。
  grow~ : Double = 0.0,
  /// 画底色（主题色名或 `#rrggbb`），空串不画。
  background_color~ : String = "",
  /// 描一圈边色，空串不描边。
  border_color~ : String = "",
  /// 让子节点在交叉轴上按此对齐。
  align_items~ : @yoga.AlignItems = @yoga.AlignItems::Stretch,
  /// 让子节点在主轴上按此对齐。
  justify_content~ : @yoga.JustifyContent = @yoga.JustifyContent::FlexStart,
  /// 圆角档：默认随控件令牌（开圆角 4、关圆角 0）；传 0 显式直角，class 的
  /// `border_radius` 可覆写档位。
  corner_radius~ : Double = -1.0,
  /// 挂命名样式类（`class_of([...])`）；类排在散参数之后，覆盖散参数。
  class~ : Array[@style.Style] = [],
  /// 挂载后把宿主 Widget 句柄交给调用方（逃生舱）。
  handle~ : (@widget.Widget) -> Unit = default_handle,
) -> @widget.Node {
  // 散参数（颜色与布局同规则）全部折进匿名块：`class` 在后 ⇒ class > 散参数
  // 由数组顺序直接成立，节点上不再留第二条写入路径（§1.5）
  let lay = @style.empty_style()
  lay.flex_direction = Some(direction)
  lay.align_items = Some(align_items)
  lay.justify_content = Some(justify_content)
  if row_gap > 0.0 || column_gap > 0.0 {
    lay.row_gap = Some(row_gap)
    lay.column_gap = Some(column_gap)
  }
  if padding > 0.0 {
    lay.padding_left = Some(padding)
    lay.padding_right = Some(padding)
    lay.padding_top = Some(padding)
    lay.padding_bottom = Some(padding)
  }
  if width > 0.0 {
    lay.width = Some(width)
  }
  if height > 0.0 {
    lay.height = Some(height)
  }
  if grow > 0.0 {
    lay.flex = Some(grow)
    // 弹性项默认 min 尺寸按内容，不显式清零就缩不进比内容小的空间
    lay.min_width = Some(0.0)
    lay.min_height = Some(0.0)
  }
  let blocks : Array[@style.Style] = [
    lay,
    match bg_block(background_color) {
      Some(b) => b
      None => @style.empty_style()
    },
    match border_block(border_color) {
      Some(b) => b
      None => @style.empty_style()
    },
  ]
  if corner_radius > 0.0 {
    blocks.push(@style.style(border_radius=corner_radius))
  }
  let anon = @style.merge_all(blocks)
  @widget.node_of_new(fn(w : @widget.Widget) -> @widget.Widget {
    watch_theme()
    w.kind = "ui-view"
    // 样式先落（class 覆盖散参数由数组顺序保证），再读 resolved 供绘制
    fold_style(w, @style.empty_style(), anon, class)
    // 圆角裁切旗必须在自绘前立（`paint_at` 先读旗再裁）：放进 on_draw 会晚一帧，
    // 切换圆角开关时当帧仍按旧半径裁，脏区驱动下没有下一帧就卡在旧观感
    w.on_pre_paint = Some(fn(self : @widget.Widget) -> Unit {
      let s = @style.style_for(self)
      let bg = @style.color_of(s.background_color, "")
      let bd = @style.color_of(s.border_color, "")
      let rad = view_radius(s, corner_radius)
      let has_grad = match s.background_gradient {
        Some(_) => true
        None => false
      }
      let has_side = @style.has_per_side_border(s)
      let (rtl, rtr, rbr, rbl) = @style.corner_radii_of(s, rad)
      let uniform = rtl == rtr && rtr == rbr && rbr == rbl
      self.clip_rounded = (rad > 0.0 || !uniform) &&
        (bg.length() > 0 || has_grad || bd.length() > 0 || has_side)
      self.style_clip_radius = rad
    })
    w.on_draw = Some(fn(
      self : @widget.Widget,
      p : @render.Painter,
      r : @base.Rect,
    ) -> Unit {
      // 绘制期只读样式槽并按状态选桶（§1.5 唯一路径）：散参数与 class 都在挂载时
      // 折进槽里，`handle=` 里后 apply 的样式下一帧就生效
      let s = @style.style_for(self)
      let bg = @style.color_of(s.background_color, "")
      let bd = @style.color_of(s.border_color, "")
      // 圆角兜底：样式槽没给时按 `corner_radius`；再没给（默认 -1）随控件令牌——
      // 铺底/描边的矩形（含分隔线、卡片内衬这类「所有矩形」）默认跟开关方圆。
      let rad = view_radius(s, corner_radius)
      let has_side = @style.has_per_side_border(s)
      // 四角有效半径：per-corner ?? 统一值（S3）；不等半径走 4R 路径
      let (rtl, rtr, rbr, rbl) = @style.corner_radii_of(s, rad)
      let uniform = rtl == rtr && rtr == rbr && rbr == rbl
      let no_corner = rtl <= 0.0 && rtr <= 0.0 && rbr <= 0.0 && rbl <= 0.0
      // 渐变优先：可解析（≥2 有效 stop）就铺渐变，否则回落纯色
      let filled = match s.background_gradient {
        Some(g) => @style.apply_gradient_bg(p, g, r.w, r.h)
        None => false
      }
      if !filled && bg.length() > 0 {
        p.set_fill_color(bg)
      }
      if filled || bg.length() > 0 {
        if !uniform {
          p.fill_round_rect4(0.0, 0.0, r.w, r.h, rtl, rtr, rbr, rbl)
        } else if rad > 0.0 {
          fill_round_rect(p, 0.0, 0.0, r.w, r.h, rad)
        } else {
          p.fill_rect(0.0, 0.0, r.w, r.h)
        }
      }
      if has_side && no_corner {
        // 每边边框（S3）：无圆角时逐边内缘条（不带线形——诚实口径）
        let (bt, brt, bb, blt) = @style.side_borders_of(s)
        if bt.width > 0.0 && bt.color.length() > 0 {
          p.set_fill_color(bt.color)
          p.fill_rect(0.0, 0.0, r.w, bt.width)
        }
        if brt.width > 0.0 && brt.color.length() > 0 {
          p.set_fill_color(brt.color)
          p.fill_rect(r.w - brt.width, 0.0, brt.width, r.h)
        }
        if bb.width > 0.0 && bb.color.length() > 0 {
          p.set_fill_color(bb.color)
          p.fill_rect(0.0, r.h - bb.width, r.w, bb.width)
        }
        if blt.width > 0.0 && blt.color.length() > 0 {
          p.set_fill_color(blt.color)
          p.fill_rect(0.0, 0.0, blt.width, r.h)
        }
      } else if bd.length() > 0 {
        // 统一描边（含 per-side 带圆角的回落：角部接缝 v1 不做，见 sides.mbt）
        p.set_stroke_color(bd)
        let dashed = set_border_pen(p, s)
        if !uniform {
          p.round_rect4_path(0.5, 0.5, r.w - 1.0, r.h - 1.0, rtl, rtr, rbr, rbl)
          p.stroke()
        } else if rad > 0.0 {
          p.round_rect_path(0.5, 0.5, r.w - 1.0, r.h - 1.0, rad)
          p.stroke()
        } else {
          p.stroke_rect(0.0, 0.0, r.w, r.h)
        }
        reset_border_pen(p, dashed)
      }
    })
    @widget.mount_children(w, children)
    handle(w)
    w
  })
}

///|
/// 带标题的面板（标题在上、内容在下，面板底 + 描边）。
pub fn panel(
  /// 显示面板标题（次要色小字）。
  title : String,
  /// 装进容器的子节点，按主轴方向依次排。
  children : Array[@widget.Node],
  /// 内缩四边同宽的内边距。
  padding~ : Double = 10.0,
  /// 拉开纵向相邻子节点的间隙。
  row_gap~ : Double = 6.0,
  /// 定死宽度，0 = 按内容测量。
  width~ : Double = 0.0,
  /// 挂命名样式类（`class_of([...])`）；类排在散参数之后，覆盖散参数。
  class~ : Array[@style.Style] = [],
) -> @widget.Node {
  let body : Array[@widget.Node] = [
    text(title, font_size=12.0, color="text_secondary", wrap=false),
  ]
  for c in children {
    body.push(c)
  }
  view(
    body,
    padding~,
    row_gap~,
    width~,
    background_color="bg_panel",
    border_color="border",
    // 基准：面板层圆角 6（调用方 class 在后覆写）
    class=[@style.style(border_radius=@theme.radius_card())] + class,
  ).with_kind("ui-panel")
}

///|
/// 分隔线本体（§2 合并后公开入口是 [divider]，`text=` 给文字即带字档）。
/// 默认横线（沿交叉轴撑满），`vertical=true` 为竖线。
fn separator_impl(
  vertical~ : Bool?,
  color~ : String?,
  class~ : Array[@style.Style] = [],
) -> @widget.Node {
  let vertical = vertical.unwrap_or(false)
  let color = color.unwrap_or("")
  @widget.node_of_new(fn(w : @widget.Widget) -> @widget.Widget {
    watch_theme()
    w.kind = "ui-divider"
    if vertical {
      w.node.set_width(@yoga.fixed(1.0))
      w.node.set_align_self(Some(@yoga.AlignItems::Stretch))
    } else {
      w.node.set_height(@yoga.fixed(1.0))
      w.node.set_width(@yoga.percent(100.0))
    }
    // 散参数折进样式槽（token 名因此在绘制期现取当前主题）；默认层走内置
    // 变体类（深色档分隔线提亮，切深浅重折生效）
    let anon = match bg_block(color) {
      Some(b) => b
      None => @style.empty_style()
    }
    fold_style_variant(
      w,
      ["divider-line", "divider-line-dark:dark"],
      anon,
      class,
    )
    w.on_draw = Some(fn(
      self : @widget.Widget,
      p : @render.Painter,
      r : @base.Rect,
    ) -> Unit {
      let s = @style.style_for(self)
      p.set_fill_color(
        @style.color_of(s.background_color, @theme.theme_border()),
      )
      p.fill_rect(0.0, 0.0, r.w, r.h)
    })
    w
  })
}

///|
/// 文本节点内核：构造参数的显式值折进「属性」匿名块，默认层留空——字号/字族/
/// 字重/对齐是可继承文字属性，初始值走文本源（13 / 系统字族 / Normal / Start）；
/// 优先级 = 继承 < 初始值 < 属性 < class（见 style/apply 的 resolved 与 fold_style）。
fn text_node_of(
  sig : @base.Signal[String],
  font_size : Double?,
  color : String,
  weight : @text.FontWeight?,
  family : String,
  align : @text.TextAlign?,
  max_width : Double,
  wrap : Bool,
  ellipsis : Bool,
  max_lines : Int32,
  anon : @style.Style,
  class : Array[@style.Style],
  handle : (@widget.Widget) -> Unit,
  selectable : Bool,
) -> @widget.Node {
  let fs = match font_size {
    Some(v) => v
    None => 13.0
  }
  let wt = match weight {
    Some(v) => v
    None => @text.Normal
  }
  let al = match align {
    Some(v) => v
    None => @text.Start
  }
  let src = text_source(
    sig.get(),
    font_size=fs,
    color~,
    weight=wt,
    family~,
    align=al,
    max_width~,
    wrap~,
    ellipsis=ellipsis || !wrap,
    max_lines~,
  )
  let fg = match fg_block(color) {
    Some(b) => b
    None => @style.empty_style()
  }
  // 属性层只收散参数；调用方给的规则块 `anon` 是显式 `style` 层，压在 class 之上
  let attrs = @style.merge(@style.empty_style(), fg)
  match font_size {
    Some(v) => attrs.font_size = Some(v)
    None => ()
  }
  match weight {
    Some(v) => attrs.font_weight = Some(v)
    None => ()
  }
  match align {
    Some(v) => attrs.text_align = Some(v)
    None => ()
  }
  if family.length() > 0 {
    attrs.font_family = Some(family)
  }
  @widget.node_of_new(fn(w : @widget.Widget) -> @widget.Widget {
    watch_theme()
    // 语义面：静态/动态文本一律报 text；正文走 `label`——初始就要写上
    // （此前只靠 `relabel` 信号变化时写回，静态文本的 label 恒空、读屏整段
    // 哑火，真机 VoiceOver 抓到），后续变化由 relabel 写回
    w.kind = "ui-text"
    w.role = "text"
    w.label = sig.get()
    fold_style(w, @style.empty_style(), attrs, class, style=anon)
    // flex 口径全线 0 1 auto（文本件口径定案）：不设宽、不设 grow/shrink——
    // 折行档按 measure 的可用宽折，内容基准可收缩，min:auto 内容下限由引擎
    // 兜底；单行档把下限归 0，挤不过兄弟件时收缩、末端出省略号。
    if !wrap {
      w.node.set_min_width(@yoga.fixed(0.0))
    }
    if selectable {
      // 可选中档：几何与绘制同源切 TextLayout（缺省档一行不走这里）
      let st = sel_setup(w, src)
      w.on_draw = Some(fn(
        self : @widget.Widget,
        p : @render.Painter,
        _r : @base.Rect,
      ) -> Unit {
        draw_sel_text(self, p, src, st)
      })
    } else {
      attach_text_measure(w, src)
      w.on_draw = Some(fn(
        self : @widget.Widget,
        p : @render.Painter,
        _r : @base.Rect,
      ) -> Unit {
        let _ = draw_text_in(self, p, src)
      })
    }
    let sid = sig.subscribe(fn(v : String) -> Unit { relabel(w, src, v) })
    @base.sub_bag_register(fn() { sig.remove(sid) })
    handle(w)
    w
  })
}

///|
/// 随信号更新的文本：文本变化 → 改状态 → 重设测量回调（标脏节点）→
/// 请求重绘，布局只重算这一条链。订阅退订随本代回收袋，重挂不留死订阅。
/// 就地改文本、不重建子树，是展示类 `*_dyn` 信号版的原型。
/// `wrap` 缺省 true（块级段落语义缺省），单行标签显式 `wrap=false`。
/// 排版角色走 `class` 挂 @style 字阶预设（`text_heading`/`text_title`/…）。
pub fn text_dyn(
  sig : @base.Signal[String],
  font_size? : Double,
  color~ : String = "",
  weight? : @text.FontWeight,
  family~ : String = "",
  align? : @text.TextAlign,
  max_width~ : Double = 0.0,
  wrap~ : Bool = true,
  ellipsis~ : Bool = false,
  max_lines~ : Int32 = 0,
  /// 让这段文本可选中复制（只读：单击定位、双击选词、拖选、Shift+点击、
  /// Ctrl/Cmd+C 与右键复制；不可聚焦、不进 Tab 链）。
  selectable~ : Bool = false,
  anon~ : @style.Style = @style.empty_style(),
  class~ : Array[@style.Style] = [],
  handle~ : (@widget.Widget) -> Unit = default_handle,
) -> @widget.Node {
  text_node_of(
    sig, font_size, color, weight, family, align, max_width, wrap, ellipsis, max_lines,
    anon, class, handle, selectable,
  )
}

///|
/// 文本（§2 合并入口：原 `label` + `label_t` 一台）。尺寸来自 Pango 测量
/// （measure 与 baseline 都接进布局引擎，所以文本能参与基线对齐）。
/// 排版口径（文本件口径定案）：`wrap` 缺省 true（块级段落语义缺省），
/// 单行标签显式 `wrap=false`（收缩时末端出 …）；flex 全线 0 1 auto。
/// 排版角色走 `class` 挂 @style 字阶预设（`text_heading` / `text_title` /
/// `text_secondary` / `text_accent`；正文 13 是缺省档，不必挂）。
pub fn text(
  /// 显示这段文本。
  content : String,
  /// 设字号（逻辑像素）。
  font_size? : Double,
  /// 设文字色（主题色名或 `#rrggbb`），空串随主题。
  color~ : String = "",
  /// 设字重。
  weight? : @text.FontWeight,
  /// 指定字族，空串走系统默认字族。
  family~ : String = "",
  /// 让文本按此水平对齐。
  align? : @text.TextAlign,
  /// 限制换行宽度，0 = 不限。
  max_width~ : Double = 0.0,
  /// 控制是否自动换行；块级段落默认 true，单行标签显式 false。
  wrap~ : Bool = true,
  /// 不换行时把末端溢出画成省略号。
  ellipsis~ : Bool = false,
  /// 限制最多显示行数，0 = 不限。
  max_lines~ : Int32 = 0,
  /// 让这段文本可选中复制（只读：单击定位、双击选词、拖选、Shift+点击、
  /// Ctrl/Cmd+C 与右键复制；不可聚焦、不进 Tab 链）。
  selectable~ : Bool = false,
  /// 挂命名样式类（`class_of([...])`）；类排在散参数之后，覆盖散参数。
  class~ : Array[@style.Style] = [],
  /// 挂载后把宿主 Widget 句柄交给调用方（逃生舱）。
  handle~ : (@widget.Widget) -> Unit = default_handle,
) -> @widget.Node {
  text_node_of(
    @base.Signal::new(content),
    font_size,
    color,
    weight,
    family,
    align,
    max_width,
    wrap,
    ellipsis,
    max_lines,
    @style.empty_style(),
    class,
    handle,
    selectable,
  )
}

///|
/// 分隔线（§2 合并：原 `separator` + 带字 `divider` 一台）：`text` 空=直线档
/// （横线/竖线由 `vertical` 定，沿交叉轴撑满），给文字=居中断线档（12 号字、
/// 两侧断线）。散参数 `color` 只作用于直线档；文字档的线与字各自读样式槽的
/// `background_color` / `color`（回落主题描边色与次要文字色），所以两条都能被
/// `class` 覆盖。
pub fn divider(
  text~ : String = "",
  vertical~ : Bool = false,
  color~ : String = "",
  class~ : Array[@style.Style] = [],
) -> @widget.Node {
  if text.length() == 0 {
    separator_impl(vertical=Some(vertical), color=Some(color), class~)
  } else {
    let font = @text.Font::new("", 12.0)
    @widget.node_of_new(fn(w : @widget.Widget) -> @widget.Widget {
      watch_theme()
      w.kind = "ui-divider"
      w.node.set_height(@yoga.fixed(20.0))
      w.node.set_width(@yoga.percent(100.0))
      fold_style(w, @style.empty_style(), @style.empty_style(), class)
      w.on_draw = Some(fn(
        self : @widget.Widget,
        p : @render.Painter,
        r : @base.Rect,
      ) -> Unit {
        let s = @style.style_for(self)
        let line = @style.color_of(s.background_color, @theme.theme_border())
        let label = @style.color_of(s.color, @theme.theme_text_secondary())
        let tw = text_width(text, font)
        let cy = r.h / 2.0
        let gap = 8.0
        p.set_fill_color(line)
        p.fill_rect(0.0, cy, ((r.w - tw) / 2.0 - gap).max(0.0), 1.0)
        let right_x = (r.w + tw) / 2.0 + gap
        p.fill_rect(right_x, cy, (r.w - right_x).max(0.0), 1.0)
        let th = @text.line_height_font(font).unwrap_or(16).to_double()
        let _ = @text.draw_at(
          p,
          (r.w - tw) / 2.0,
          cy - th / 2.0,
          text,
          font,
          label,
        )
      })
      w
    })
  }
}

///|
/// 图像：按文件解码（PNG/JPEG/GIF 首帧）；尺寸给 0 用图片原始尺寸。
pub fn image(
  path : String,
  width~ : Double = 0.0,
  height~ : Double = 0.0,
  handle~ : (@widget.Widget) -> Unit = default_handle,
) -> @widget.Node {
  let img = @render.Image::new_from_file(path)
  let w0 = if width > 0.0 { width } else { img.get_width() }
  let h0 = if height > 0.0 { height } else { img.get_height() }
  @widget.node_of_new(fn(w : @widget.Widget) -> @widget.Widget {
    w.kind = "ui-image"
    w.node.set_width(@yoga.fixed(w0))
    w.node.set_height(@yoga.fixed(h0))
    w.on_draw = Some(fn(
      _self : @widget.Widget,
      p : @render.Painter,
      r : @base.Rect,
    ) -> Unit {
      if !img.is_empty() {
        p.flush()
        p.draw_image(img, 0.0, 0.0, r.w, r.h)
      }
    })
    handle(w)
    w
  })
}

///|
/// 图标：`size` 为盒子边长（方形），字形按盒子短边居中、留 88% 光学边距；
/// 颜色空 = 主题正文色。
pub fn icon(
  kind : @icons.IconKind,
  size~ : Double = 16.0,
  color~ : String = "",
  class~ : Array[@style.Style] = [],
  handle~ : (@widget.Widget) -> Unit = default_handle,
) -> @widget.Node {
  let anon = match fg_block(color) {
    Some(b) => b
    None => @style.empty_style()
  }
  @widget.node_of_new(fn(w : @widget.Widget) -> @widget.Widget {
    watch_theme()
    w.kind = "ui-icon"
    w.role = "image"
    w.a11y_state = Some(fn(_self : @widget.Widget) -> (String, String)? { None })
    // web 语义槽：图标序号与盒子边长（DOM 映射产 <use> 引用；native 走 on_draw）
    w.icon_kind = @icons.kind_index(kind)
    w.icon_size = size
    w.node.set_width(@yoga.fixed(size))
    w.node.set_height(@yoga.fixed(size))
    fold_style(w, @style.empty_style(), anon, class)
    w.on_draw = Some(fn(
      self : @widget.Widget,
      p : @render.Painter,
      r : @base.Rect,
    ) -> Unit {
      let s = @style.style_for(self)
      let c = @style.color_of(s.color, @theme.theme_text_regular())
      // 盒子短边的一半 = 内容半径：字形随盒子走，class 改过宽高也不会溢出
      @icons.draw_icon(p, kind, r.w / 2.0, r.h / 2.0, r.w.min(r.h) / 2.0, c)
    })
    handle(w)
    w
  })
}

///|
/// iconfont 图标：按名从运行时图标表（`@icons.iconfont_load` 装入的 `[icons]`）
/// 取定点路径自绘，与内置 `icon` 同盒子口径（字形随盒子短边半幅）。
/// 未装入或无名时画空（调用方可先 `@icons.iconfont_get` 判存在）。
pub fn iconfont(
  name : String,
  size~ : Double = 16.0,
  color~ : String = "",
  class~ : Array[@style.Style] = [],
  handle~ : (@widget.Widget) -> Unit = default_handle,
) -> @widget.Node {
  let anon = match fg_block(color) {
    Some(b) => b
    None => @style.empty_style()
  }
  @widget.node_of_new(fn(w : @widget.Widget) -> @widget.Widget {
    watch_theme()
    w.kind = "ui-iconfont"
    w.node.set_width(@yoga.fixed(size))
    w.node.set_height(@yoga.fixed(size))
    fold_style(w, @style.empty_style(), anon, class)
    w.on_draw = Some(fn(
      self : @widget.Widget,
      p : @render.Painter,
      r : @base.Rect,
    ) -> Unit {
      let s = @style.style_for(self)
      let c = @style.color_of(s.color, @theme.theme_text_regular())
      @icons.draw_iconfont(p, name, r.w / 2.0, r.h / 2.0, r.w.min(r.h) / 2.0, c)
    })
    handle(w)
    w
  })
}

///|
/// §2 合并：按钮唯一入口在 `ui/form.mbt` 的 `button`（原 `button`，
/// `variant = solid / soft / border / text / danger`）；本文件的旧 `button` 已删。

///|
/// 图标按钮：只有图标的按钮（悬停浅底、按下更深、禁用不吃事件）。
/// `box_size` 是按钮方盒边长，`icon_size` 是字形盒边长（字形居中在盒内）。
/// 需要文字提示时由调用方在外面包 `tooltip`（本组件不重复管提示）。
pub fn icon_button(
  kind : @icons.IconKind,
  on_click~ : () -> Unit = fn() -> Unit { () },
  icon_size~ : Double = 16.0,
  box_size~ : Double = 28.0,
  color~ : String = "",
  disabled~ : Bool = false,
  enabled~ : Enabled? = None,
  class~ : Array[@style.Style] = [],
  handle~ : (@widget.Widget) -> Unit = default_handle,
) -> @widget.Node {
  // 内置皮肤（圆角 + 悬停浅底 + 按下更深）写成样式块：基块没有底色，
  // 底色只从状态桶来，绘制期按 `self` 的态选桶即等价于旧的 hovered/pressed 分支
  let skin = @style.style(border_radius=@theme.radius_ctrl())
    .hover(background_color="fill_hover")
    .active(background_color="primary_light")
    .focus(background_color="primary_light")
  let blocks : Array[@style.Style] = [
    skin,
    match fg_block(color) {
      Some(b) => b
      None => @style.empty_style()
    },
  ]
  let anon = @style.merge_all(blocks)
  @widget.node_of_new(fn(w : @widget.Widget) -> @widget.Widget {
    watch_theme()
    w.kind = "ui-icon-button"
    let off = enabled_cell(enabled, disabled)
    // 键盘口径与 form.button 同一条：自动领号进 Tab 链，空格/回车激活——
    // 没有这一口时点它不切焦点（focusable_at 沿链找不到可聚焦者），空格/
    // 回车还在驱动远处那个挂着焦点高亮的按钮。
    w.focus_id = auto_focus_id(0)
    w.node.set_width(@yoga.fixed(box_size))
    w.node.set_height(@yoga.fixed(box_size))
    w.node.set_flex_shrink(0.0)
    w.cursor_fn = Some(enabled_cursor(off, @widget.CURSOR_HAND))
    fold_style(w, @style.empty_style(), anon, class)
    w.on_key = Some(fn(ev : @widget.KeyEvent) -> Bool {
      if !ev.press || off.off {
        return false
      }
      if ev.keysym == @base.KS_SPACE || ev.keysym == @base.KS_RETURN {
        on_click()
        true
      } else {
        false
      }
    })
    w.on_draw = Some(fn(
      self : @widget.Widget,
      p : @render.Painter,
      r : @base.Rect,
    ) -> Unit {
      let s = @style.style_for(self)
      let bg = @style.color_of(s.background_color, "")
      if !off.off && bg.length() > 0 {
        p.set_fill_color(bg)
        fill_round_rect(
          p,
          0.0,
          0.0,
          r.w,
          r.h,
          @style.number_of(s.border_radius, @theme.radius_ctrl()),
        )
      }
      let fallback = if off.off {
        @theme.theme_text_secondary()
      } else {
        @theme.theme_text_regular()
      }
      let c = @style.color_of(s.color, fallback)
      @icons.draw_icon(p, kind, r.w / 2.0, r.h / 2.0, icon_size / 2.0, c)
    })
    w.on_pointer = Some(fn(
      self : @widget.Widget,
      ev : @widget.PointerEvent,
    ) -> Bool {
      match ev.kind {
        @widget.PointerKind::Down => !off.off
        @widget.PointerKind::Up => {
          let inside = ev.x >= 0.0 &&
            ev.x <= self.rect.w &&
            ev.y >= 0.0 &&
            ev.y <= self.rect.h
          if !off.off && inside {
            on_click()
          }
          false
        }
        @widget.PointerKind::Move => !off.off
        @widget.PointerKind::Leave => false
      }
    })
    handle(w)
    w
  })
}
