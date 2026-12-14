// `apply`：把一条 resolved `Style` 落到控件上（design.md §1.5）。
//
// 分流口径：布局字段走 Yoga（`set_width` / `set_padding` / `set_position` …），
// 外观字段进「样式槽」。widget 不能依赖 style（会成环），槽由本包的进程级侧表
// 按控件 id 持有——绘制期 `resolved(w)` 读当前状态桶，`style_for(w)` 读基块。
// z_index 同步落 `Widget.z_index_paint`，widget 的绘制遍历按它稳定重排 kids。

///|
/// 外观字段的落点：进程级侧表 `Map[控件 id, Style]`（widget 不能反向依赖本包，
/// 槽放不进 `Widget`）。**只增不减会漏**——动态换树每换一代多留一批残账，所以
/// 首次 `apply` 时把 widget 的控件丢弃钩子装上，摘下的子树连带清掉它的条目。
let resolved_table : Map[Int32, Style] = Map([])
// 继承层：从最近一次向下推得到的「祖先可继承文字属性」，以及合并后的生效样式。
// 三张表分开是为了主题/类重算时能「先回退到继承基线、再叠自身声明」。

///|
let inherited_table : Map[Int32, Style] = Map([])

///|
let effective_table : Map[Int32, Style] = Map([])

///|
let drop_hook_installed : Ref[Bool] = Ref(false)

///|
/// 绘制期槽刷新：绘制遍历消费 transform/背景模糊槽之前跑——这一帧的动态值
/// （状态桶、过渡插值、关键帧全在 style_for 汇齐）写回 Widget 槽。样式没写的
/// 字段只回 `tr_style_mask` 里「样式落过的」位的恒等值：悬停放大移出后回落、
/// 关键帧停轴后回基块都靠这条；handle 直设槽的惯例不置位、不受刷新影响。
fn paint_slot_refresh(w : @widget.Widget) -> Unit {
  let s = style_for(w)
  let m = w.tr_style_mask
  match s.translate_x {
    Some(v) => w.tr_tx = v
    None => if (m & 1) != 0 { w.tr_tx = 0.0 }
  }
  match s.translate_y {
    Some(v) => w.tr_ty = v
    None => if (m & 2) != 0 { w.tr_ty = 0.0 }
  }
  match s.scale_x {
    Some(v) => w.tr_sx = v
    None => if (m & 4) != 0 { w.tr_sx = 1.0 }
  }
  match s.scale_y {
    Some(v) => w.tr_sy = v
    None => if (m & 8) != 0 { w.tr_sy = 1.0 }
  }
  match s.rotate {
    Some(v) => w.tr_rot = v
    None => if (m & 16) != 0 { w.tr_rot = 0.0 }
  }
  match s.backdrop_blur {
    Some(v) => w.backdrop_blur_paint = v
    None => if (m & 32) != 0 { w.backdrop_blur_paint = 0.0 }
  }
  // 绘制层序的动态档：状态桶里写了 z_index（悬停浮起）经 style_for 进槽，
  // 排序每帧吃它；移出回落基块值。常态 z=0 零开销（槽非零才查基块）。
  match s.z_index {
    Some(v) => w.z_index_paint = v.to_double()
    None =>
      if w.z_index_paint != 0.0 {
        match resolved(w).z_index {
          Some(v) => w.z_index_paint = v.to_double()
          None => w.z_index_paint = 0.0
        }
      }
  }
}

///|
let paint_hook_installed : Ref[Bool] = Ref(false)

///|
fn install_paint_hook() -> Unit {
  if !paint_hook_installed.val {
    paint_hook_installed.val = true
    @widget.set_paint_style_hook(paint_slot_refresh)
  }
}

///|
fn install_drop_hook() -> Unit {
  if !drop_hook_installed.val {
    drop_hook_installed.val = true
    @widget.set_widget_discard_hook(fn(id : Int32) -> Unit {
      let _ = resolved_table.remove(id)
      let _ = inherited_table.remove(id)
      let _ = effective_table.remove(id)
      let _ = override_remove_for_drop(id)
      forget_anim(id)
    })
    @widget.set_widget_mount_hook(fn(
      parent : @widget.Widget,
      child : @widget.Widget,
    ) -> Unit {
      let peff = match effective_table.get(parent.id) {
        Some(s) => s
        None => empty_style()
      }
      push_inherit(child, inheritables_of(peff))
    })
  }
}

///|
/// 可继承的文字属性（绘制期从 resolved 读的那批；布局/装饰类不下推——继承
/// 只搬文字观感，不动盒子）。
fn inheritables_of(s : Style) -> Style {
  let out = empty_style()
  out.color = s.color
  out.font_size = s.font_size
  out.font_family = s.font_family
  out.font_weight = s.font_weight
  out.text_align = s.text_align
  out.line_height = s.line_height
  out.letter_spacing = s.letter_spacing
  out.text_decoration = s.text_decoration
  out.white_space = s.white_space
  out.hover = s.hover
  out.active = s.active
  out.focus = s.focus
  out
}

///|
/// 把继承基线写进控件（子覆盖继承），再往下推一层。挂载与样式重算共用这一口。
fn push_inherit(w : @widget.Widget, inh : Style) -> Unit {
  inherited_table.set(w.id, inh)
  let own = match resolved_table.get(w.id) {
    Some(s) => s
    None => empty_style()
  }
  let eff = merge(inh, own)
  effective_table.set(w.id, eff)
  let next = inheritables_of(eff)
  for kid in w.kids {
    push_inherit(kid, next)
  }
}

///|
/// 侧表当前条数（诊断用：残账清理的判据）。
pub fn resolved_count() -> Int32 {
  resolved_table.length()
}

///|
// RTL 布局镜像映射(纯函数,rtl=false 原样返回)。
pub fn mirror_flex(v : @yoga.FlexDirection, rtl : Bool) -> @yoga.FlexDirection {
  if !rtl {
    v
  } else {
    match v {
      @yoga.FlexDirection::Row => @yoga.FlexDirection::RowReverse
      @yoga.FlexDirection::RowReverse => @yoga.FlexDirection::Row
      x => x
    }
  }
}

///|
pub fn mirror_justify(
  v : @yoga.JustifyContent,
  rtl : Bool,
) -> @yoga.JustifyContent {
  if !rtl {
    v
  } else {
    match v {
      @yoga.JustifyContent::FlexStart => @yoga.JustifyContent::FlexEnd
      @yoga.JustifyContent::FlexEnd => @yoga.JustifyContent::FlexStart
      x => x
    }
  }
}

///|
pub fn mirror_align(v : @yoga.AlignItems, rtl : Bool) -> @yoga.AlignItems {
  if !rtl {
    v
  } else {
    match v {
      @yoga.AlignItems::FlexStart => @yoga.AlignItems::FlexEnd
      @yoga.AlignItems::FlexEnd => @yoga.AlignItems::FlexStart
      x => x
    }
  }
}

///|
/// 把样式落到控件：布局字段进 Yoga 节点，外观字段进侧表；`visibility` 落宿主
/// `set_visible`，`cursor` 落 `Widget.cursor`，`z_index` 落绘制层序键。
/// 多次 apply 逐属性叠加（与 merge 同一规则：后写的属性赢）。
pub fn apply(w : @widget.Widget, s : Style) -> Unit {
  install_drop_hook()
  install_paint_hook()
  // 来源类名随样式落控件（web DOM 映射打真 class 用；native 不消费）
  if s.class_names.length() > 0 {
    w.class_names = s.class_names
  }
  let n = w.node
  match s.width {
    Some(v) => n.set_width(@yoga.fixed(v))
    None => ()
  }
  match s.width_percent {
    Some(v) => n.set_width(@yoga.percent(v))
    None => ()
  }
  match s.height {
    Some(v) => n.set_height(@yoga.fixed(v))
    None => ()
  }
  match s.height_percent {
    Some(v) => n.set_height(@yoga.percent(v))
    None => ()
  }
  // 纵横比与尺寸族同语义：None 不动已落引擎的值
  match s.aspect_ratio {
    Some(v) => n.set_aspect_ratio(Some(v))
    None => ()
  }
  match s.min_width {
    Some(v) => n.set_min_width(@yoga.fixed(v))
    None => ()
  }
  match s.min_height {
    Some(v) => n.set_min_height(@yoga.fixed(v))
    None => ()
  }
  match s.max_width {
    Some(v) => n.set_max_width(@yoga.fixed(v))
    None => ()
  }
  match s.max_height {
    Some(v) => n.set_max_height(@yoga.fixed(v))
    None => ()
  }
  match s.padding_left {
    Some(v) => n.set_padding_left(@yoga.fixed(v))
    None => ()
  }
  match s.padding_right {
    Some(v) => n.set_padding_right(@yoga.fixed(v))
    None => ()
  }
  match s.padding_top {
    Some(v) => n.set_padding_top(@yoga.fixed(v))
    None => ()
  }
  match s.padding_bottom {
    Some(v) => n.set_padding_bottom(@yoga.fixed(v))
    None => ()
  }
  match s.margin_left {
    Some(v) => n.set_margin_left(@yoga.fixed(v))
    None => ()
  }
  match s.margin_right {
    Some(v) => n.set_margin_right(@yoga.fixed(v))
    None => ()
  }
  match s.margin_top {
    Some(v) => n.set_margin_top(@yoga.fixed(v))
    None => ()
  }
  match s.margin_bottom {
    Some(v) => n.set_margin_bottom(@yoga.fixed(v))
    None => ()
  }
  match s.display {
    Some(v) => n.set_display(v)
    None => ()
  }
  // RTL 布局镜像:主轴 row 反向、起终对齐翻转。未设方向(=LTR)时逐字同现状。
  let rtl = match s.direction {
    Some(Direction::Rtl) => true
    _ => false
  }
  match s.flex_direction {
    Some(v) => n.set_flex_direction(mirror_flex(v, rtl))
    None => ()
  }
  match s.flex_wrap {
    Some(v) => n.set_flex_wrap(v)
    None => ()
  }
  match s.justify_content {
    Some(v) => n.set_justify_content(mirror_justify(v, rtl))
    None => ()
  }
  match s.align_items {
    Some(v) => n.set_align_items(mirror_align(v, rtl))
    None => ()
  }
  match s.align_self {
    Some(v) => n.set_align_self(Some(mirror_align(v, rtl)))
    None => ()
  }
  match s.flex {
    Some(v) => n.set_flex_grow(v)
    None => ()
  }
  match s.flex_shrink {
    Some(v) => n.set_flex_shrink(v)
    None => ()
  }
  match s.flex_basis {
    Some(v) => n.set_flex_basis(@yoga.fixed(v))
    None => ()
  }
  match s.flex_basis_percent {
    Some(v) => n.set_flex_basis(@yoga.percent(v))
    None => ()
  }
  match s.row_gap {
    Some(v) => n.set_row_gap(v)
    None => ()
  }
  match s.column_gap {
    Some(v) => n.set_column_gap(v)
    None => ()
  }
  match s.position {
    Some(v) => n.set_position(v)
    None => ()
  }
  match s.top {
    Some(v) => n.set_top(@yoga.fixed(v))
    None => ()
  }
  match s.right {
    Some(v) => n.set_right(@yoga.fixed(v))
    None => ()
  }
  match s.bottom {
    Some(v) => n.set_bottom(@yoga.fixed(v))
    None => ()
  }
  match s.left {
    Some(v) => n.set_left(@yoga.fixed(v))
    None => ()
  }
  match s.z_index {
    Some(v) => {
      n.set_z_index(v)
      w.z_index_paint = v.to_double()
    }
    None => ()
  }
  match s.visibility {
    Some(Visible) => w.set_visible(true)
    Some(Hidden) => w.set_visible(false)
    None => ()
  }
  match s.opacity {
    // 整层透明度不进侧表快照以外的路径：绘制遍历经 @style.paint_alpha 读取
    Some(v) => w.alpha_paint = v
    None => ()
  }
  match s.cursor {
    Some(c) => w.cursor = c
    None => ()
  }
  match s.blend_mode {
    Some(m) => w.blend_paint = m
    None => ()
  }
  match s.overflow {
    // 溢出：默认不裁（web overflow:visible）；Hidden 显式裁到控件矩形
    Some(Visible) => w.clip_content = false
    Some(Hidden) => w.clip_content = true
    None => ()
  }
  // transform 族（绘制期变换）：落 Widget 槽，绘制遍历消费；布局与命中不变。
  // 同步置 tr_style_mask 位——绘制期槽刷新回落 None 时只回「样式落过的」位，
  // handle 直设槽的惯例不受影响
  match s.translate_x {
    Some(v) => {
      w.tr_tx = v
      w.tr_style_mask = w.tr_style_mask | 1
    }
    None => ()
  }
  match s.translate_y {
    Some(v) => {
      w.tr_ty = v
      w.tr_style_mask = w.tr_style_mask | 2
    }
    None => ()
  }
  match s.scale_x {
    Some(v) => {
      w.tr_sx = v
      w.tr_style_mask = w.tr_style_mask | 4
    }
    None => ()
  }
  match s.scale_y {
    Some(v) => {
      w.tr_sy = v
      w.tr_style_mask = w.tr_style_mask | 8
    }
    None => ()
  }
  match s.rotate {
    Some(v) => {
      w.tr_rot = v
      w.tr_style_mask = w.tr_style_mask | 16
    }
    None => ()
  }
  match s.backdrop_blur {
    Some(v) => {
      w.backdrop_blur_paint = v
      w.tr_style_mask = w.tr_style_mask | 32
      // 毛玻璃圆角随 blur 声明落定（静态口径：blur 圆角取 border_radius 统一值，
      // per-corner 不等时取声明值；blur 关时无意义）
      match s.border_radius {
        Some(rr) => w.backdrop_round_paint = rr
        None => ()
      }
    }
    None => ()
  }
  // 状态桶里的 transform 族同样置位：桶值经绘制期槽刷新进槽，移出回落靠位判断
  for b in [s.hover, s.active, s.focus] {
    match b {
      Some(st) => {
        match st.translate_x {
          Some(_) => w.tr_style_mask = w.tr_style_mask | 1
          None => ()
        }
        match st.translate_y {
          Some(_) => w.tr_style_mask = w.tr_style_mask | 2
          None => ()
        }
        match st.scale_x {
          Some(_) => w.tr_style_mask = w.tr_style_mask | 4
          None => ()
        }
        match st.scale_y {
          Some(_) => w.tr_style_mask = w.tr_style_mask | 8
          None => ()
        }
        match st.rotate {
          Some(_) => w.tr_style_mask = w.tr_style_mask | 16
          None => ()
        }
        match st.backdrop_blur {
          Some(_) => w.tr_style_mask = w.tr_style_mask | 32
          None => ()
        }
      }
      None => ()
    }
  }
  let prev = match resolved_table.get(w.id) {
    Some(p) => p
    None => empty_style()
  }
  let merged = merge(prev, s)
  resolved_table.set(w.id, merged)
  let inh = match inherited_table.get(w.id) {
    Some(x) => x
    None => empty_style()
  }
  let eff = merge(inh, merged)
  effective_table.set(w.id, eff)
  let next = inheritables_of(eff)
  for kid in w.kids {
    push_inherit(kid, next)
  }
  // 带状态桶 = 绘制随悬停/按下/焦点变 → 告诉宿主「悬停变化时我的矩形也要重画」
  let stateful = match (merged.hover, merged.active, merged.focus) {
    (Some(_), _, _) | (_, Some(_), _) | (_, _, Some(_)) => true
    _ => false
  }
  if stateful {
    w.paints_state = true
  }
}

///|
/// 控件上的基块（未应用过样式给空样式）。绘制期一般用 [style_for]——它按状态
/// 选桶（`hovered` / `pressed` / `focused`，三桶可同时命中并按桶内逐属性层叠）。
pub fn resolved(w : @widget.Widget) -> Style {
  match effective_table.get(w.id) {
    Some(s) => square_corners_applied(s)
    None => square_corners_applied(empty_style())
  }
}

///|
/// 按**控件 id** 读基块（不选桶）。测量回调只需要 id：回调存在布局节点上，
/// 抓住控件句柄就成了「控件 → 节点 → 回调 → 控件」的引用环（计数式回收断不掉）。
/// 布局属性只存在于基块里（状态桶签名里没有它们，§1.3），所以测量期读基块是完整的。
pub fn resolved_by_id(id : Int32) -> Style {
  let st = match effective_table.get(id) {
    Some(st) => st
    None => empty_style()
  }
  override_merge(id, st)
}

///|
/// **测量期**读的样式：基块，但**字号与行高**按「这一帧该画的值」覆盖。
/// 这两条是绘制与测量共用的属性——悬停放大时若测量还按基块量，盒子留在小字号的
/// 尺寸、字画得比盒子大（看着像被裁/像跳变）。过渡账里的 `shown` 落定后即目标
/// 值（含状态桶），所以动画结束盒子也和绘制一致。其余布局属性只在基块里
/// （§1.3 口径不变），照旧取基块。没配过渡的控件没有账，直接返回基块。
pub fn resolved_for_measure(id : Int32) -> Style {
  let st = resolved_by_id(id)
  let fs = anim_shown_font_size(id)
  let lh = anim_shown_line_height(id)
  match (fs, lh) {
    (None, None) => st
    _ => {
      // merge 造新值、不改表里的基块（那是同一份对象）
      let c = merge(st, empty_style())
      match fs {
        Some(v) => c.font_size = Some(v)
        None => ()
      }
      match lh {
        Some(v) => c.line_height = Some(v)
        None => ()
      }
      c
    }
  }
}

///|
/// 按控件当前交互态选桶后的绘制样式：基块 → 依序并入命中的状态桶。
/// 并存时的优先级是 hover < focus < active（后并入的赢，与 CSS 的 :active 盖过
/// :hover 同向）——按下态必然也在悬停态里，反过来写就永远看不见按下反馈。
/// 布局期不读它（状态桶签名里没有布局属性，§1.5 第五条）。
/// 写了 `transition_ms` 的块，出口再过一道按帧插值（§5 P5）：交出去的是
/// 「这一帧该画的值」，不是目标值。
pub fn style_for(w : @widget.Widget) -> Style {
  let base = resolved(w)
  let mut out = base
  if w.hovered {
    match base.hover {
      Some(h) => out = merge(out, h)
      None => ()
    }
  }
  if w.focused {
    match base.focus {
      Some(f) => out = merge(out, f)
      None => ()
    }
  }
  if w.pressed {
    match base.active {
      Some(a) => out = merge(out, a)
      None => ()
    }
  }
  let animated = match out.transition_ms {
    Some(v) => v > 0.0
    None => false
  }
  let out2 = if animated {
    step(w.id, out, @shell.now_ms())
  } else {
    // 没配过渡的控件不留账
    forget_anim(w.id)
    out
  }
  // 关键帧时间轴在场就盖到状态桶样式上——轴里没写的字段回落基块
  let out3 = match kf_step(w.id, @shell.now_ms()) {
    Some(kf) => merge(out2, kf)
    None => out2
  }
  square_corners_applied(override_merge(w.id, out3))
}

///|
/// 绘制期取一条颜色属性：样式给了就用（token 现取当前主题），没给用组件内置基调。
/// 组件侧读样式只有 [style_for] + 这一条回落，外观散参数不在绘制期直接吃。
pub fn color_of(c : Color?, fallback : String) -> String {
  match c {
    Some(v) => resolve_color(v)
    None => fallback
  }
}

///|
/// 绘制期取一条长度属性（字号 / 圆角 / 边框宽 / 内边距），没给用内置基调。
pub fn number_of(v : Double?, fallback : Double) -> Double {
  match v {
    Some(x) => x
    None => fallback
  }
}

///|
/// 绘制期取一条字符串属性（字体名、图标色串那类），没给用内置基调。
pub fn string_of(v : String?, fallback : String) -> String {
  match v {
    Some(x) => x
    None => fallback
  }
}
