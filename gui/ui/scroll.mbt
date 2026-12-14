// 垂直滚动容器：视口裁剪 + 内容整块平移 + 浮层滚动条（滚轮、拖动、点条跳转）。
//
// 平移用布局引擎的相对定位（`position: relative` + `top: -offset`）而不是在
// 控件层另记一套偏移：相对偏移只改落位、不改常规流占位，正是滚动要的语义，
// 于是绘制与命中都跟着布局结果走（宿主每帧从 `collect_abs` 取绝对矩形），
// 组件层不需要第二份坐标换算。
//
// 滚动条是视口的**绝对定位子控件**（贴在右缘、覆盖在内容之上），不是画在视口
// 底色上——这样它才是命中路径上最深的那个控件，按下与拖动不会被内容里的按钮抢走。

///|
/// 滚动状态（引用语义）：偏移、内容高、视口高，以及组件挂上的「应用偏移」回调。
/// 调用方可以直接改它（`set_offset`/`scroll_to_bottom`），组件每帧按它现取。
pub(all) struct ScrollState {
  mut offset : Double
  mut content_h : Double
  mut view_h : Double
  /// 视口控件 id（挂载时写入）：偏移变化后按它做**局部置脏**而不是整窗重绘。
  /// 0 = 未注册（组件自己 invalidate，维持旧行为）。
  mut viewport_id : Int32
  /// 条带修复余量：视口内最高的行/块高（组件写入；0 = 未知，条带快路径不走）。
  mut row_extent : Double
  /// 滚动条的「显形」位：指针在本视口内（含全部子项）或正按住拇指时为真，拇指
  /// 画满色；否则画淡档。由视口的悬停回调写入（见 `scroll_bar_hover`）。
  mut bar_hot : Bool
  /// 组件在挂载时写入：把当前 `offset` 落到内容节点的 `top` 并请求重绘。
  apply : Ref[() -> Unit]
  /// 横向档（`hscroll=true` 才启用）：横偏移与内容/视口宽，语义同纵向三件。
  mut offset_x : Double
  mut content_w : Double
  mut view_w : Double
  /// 横向版的「应用偏移」：把 `offset_x` 落到内容节点 `left` 并请求重绘。
  apply_x : Ref[() -> Unit]
  /// 平滑滚动目标（节拍收敛用；非平滑档只作中间量）
  mut target : Double
  /// 惯性/缓动节拍是否在跑
  mut ticking : Bool
  /// 节拍代号：停表后再起时旧节拍自灭，不靠 clear_timeout
  mut tick_gen : Int32
  /// 惯性档：硬件档滚轮按目标趋近（只动视口里的滚动内容）；组件挂载时置 true
  mut smooth : Bool
  /// 当前节拍是惯性趋近（true）还是触边回弹（false）
  mut gliding : Bool
  /// 弹簧位置与速度（px、px/ms）：`offset` 是取整后的上屏值，这里保留小数让
  /// 加减速连续；上屏位移取整才命中条带快路径
  mut anim_x : Double
  mut anim_v : Double
  /// 上一拍的真实时刻（毫秒）
  mut anim_last : Int64
  /// 当前在触边回弹（欠阻尼，收力时带一点回弹感）
  mut bouncing : Bool
  /// 越界滚轮累计（带符号，px）：橡皮筋映射成可见过冲，松手后归零
  mut over_raw : Double
  /// 触边保持截止时刻（毫秒）：最后一格越界滚轮之后多久收力
  mut over_hold_until : Int64
  /// 跟随底部：开时内容变高会自动贴底（`set_follow_bottom` 写）。
  mut follow_bottom : Bool
  /// 用户手动滚离底部期间的暂停位：回到底部即恢复；未开跟随时无意义。
  mut follow_paused : Bool
}

///|
pub fn ScrollState::new() -> ScrollState {
  {
    offset: 0.0,
    content_h: 0.0,
    view_h: 0.0,
    viewport_id: 0,
    row_extent: 0.0,
    bar_hot: false,
    apply: Ref(fn() { () }),
    offset_x: 0.0,
    content_w: 0.0,
    view_w: 0.0,
    apply_x: Ref(fn() { () }),
    target: 0.0,
    ticking: false,
    tick_gen: 0,
    smooth: false,
    gliding: false,
    anim_x: 0.0,
    anim_v: 0.0,
    anim_last: 0,
    bouncing: false,
    over_raw: 0.0,
    over_hold_until: 0,
    follow_bottom: false,
    follow_paused: false,
  }
}

///|
/// 可滚的最大横偏移（内容宽 - 视口宽，不足时为 0）。
pub fn ScrollState::max_x(self : ScrollState) -> Double {
  (self.content_w - self.view_w).max(0.0)
}

///|
/// 外部直接改偏移（拖条、跳转、贴底）时收掉在跑的惯性/回弹节拍：否则节拍
/// 会继续把偏移拉回旧目标，和用户操作打架。节拍代号加一，已排的旧回调自灭。
fn ScrollState::cancel_tick(self : ScrollState) -> Unit {
  if self.ticking {
    self.ticking = false
    self.gliding = false
    self.bouncing = false
    self.tick_gen = self.tick_gen + 1
  }
  self.anim_v = 0.0
  self.over_raw = 0.0
  self.over_hold_until = 0
}

///|
/// 设横偏移：越界夹到 `[0, max_x]`，随后落布局并请求重绘。
pub fn ScrollState::set_offset_x(self : ScrollState, v : Double) -> Unit {
  self.cancel_tick()
  let m = self.max_x()
  let nv = if v < 0.0 { 0.0 } else if v > m { m } else { v }
  if nv != self.offset_x {
    self.offset_x = nv
    (self.apply_x.val)()
    if self.viewport_id != 0 {
      @widget.scroll_repaint(self.viewport_id, 0.0, self.row_extent)
    }
  }
}

///|
/// 可滚的最大偏移（内容高 - 视口高，不足一屏时为 0）。
pub fn ScrollState::max(self : ScrollState) -> Double {
  (self.content_h - self.view_h).max(0.0)
}

///|
/// 当前偏移（已夹过的值）。
pub fn ScrollState::offset_y(self : ScrollState) -> Double {
  self.offset
}

///|
/// 设偏移：越界一律夹到 `[0, max]`，随后把新值落到布局上并请求重绘。
/// 偏移量化到整逻辑像素：条带快路径要求位移为整数，滚动条拖动这类连续输入
/// 不量化就每帧退化成整视口重绘——真机 Windows 拖动段实测 5–10ms/帧。
pub fn ScrollState::set_offset(self : ScrollState, v : Double) -> Unit {
  self.cancel_tick()
  let m = self.max()
  let c = if v < 0.0 { 0.0 } else if v > m { m } else { v }
  let r = c.round()
  let nv = if r > m { m } else { r }
  if nv != self.offset {
    let delta = nv - self.offset
    self.offset = nv
    (self.apply.val)()
    if self.viewport_id != 0 {
      // 内容位移 = -delta（向下滚 delta 正 = 内容向上走），条带快路径按它平移
      @widget.scroll_repaint(self.viewport_id, 0.0 - delta, self.row_extent)
    }
  }
  self.anim_x = self.offset
}

// ---- 滚动动效：临界阻尼弹簧 + 触边橡皮筋 ----
//
// 每 8ms 用真实经过时间推一次弹簧，位置保留小数、上屏取整。取整值没变的拍
// 不重绘，变了就按整数位移走条带快路径——加减速连续，画面成本仍只有窄条带。
// 手感参数按「像系统滚动」调：惯性档临界阻尼 ω=22/s，一格 30px 约 330ms 收住；
// 触边用欠阻尼 ζ=0.5、ω=26/s，压边有橡皮筋伸展、松手带一记轻微回弹。

///|
/// 动效节拍（毫秒）：8ms 覆盖 120Hz 屏，60Hz 屏由合成器取最新一帧。
const SCROLL_ANIM_TICK_MS : Int32 = 8

///|
/// 弹簧角频率（rad/ms）：惯性档 22/s、回弹档 26/s。越大越跟手，越小越绵。
const SCROLL_SPRING_W : Double = 0.022

///|
const SCROLL_BOUNCE_W : Double = 0.026

///|
/// 触边回弹的阻尼比：略欠阻尼，松手后允许一记轻微过冲。
const SCROLL_BOUNCE_ZETA : Double = 0.5

///|
/// 触边保持时长（毫秒）：最后一格越界滚轮之后压这么久再收力回弹。
const SCROLL_BOUNCE_HOLD_MS : Int64 = 120

///|
/// 橡皮筋可见过冲上限（px）与饱和尺度（px）：输入累计越大，增量越小。
const SCROLL_BOUNCE_CAP : Double = 14.0

///|
const SCROLL_BOUNCE_SCALE : Double = 40.0

///|
/// 越界累计 → 可见过冲：双曲饱和，头几格跟手、越压越硬，封顶约 14px。
fn rubber_over(raw : Double) -> Double {
  let r = if raw < 0.0 { 0.0 - raw } else { raw }
  if r <= 0.0 {
    return 0.0
  }
  let v = SCROLL_BOUNCE_CAP * r / (r + SCROLL_BOUNCE_SCALE)
  if raw < 0.0 {
    0.0 - v
  } else {
    v
  }
}

///|
/// 弹簧一步：`x` 位置、`v` 速度、`target` 目标、`w` 角频率（rad/ms）、
/// `zeta` 阻尼比、`dt` 经过毫秒。拆成纯函数便于白盒验证手感参数。
fn spring_advance(
  x : Double,
  v : Double,
  target : Double,
  w : Double,
  zeta : Double,
  dt : Double,
) -> (Double, Double) {
  let a = w * w * (target - x) - 2.0 * zeta * w * v
  let nv = v + a * dt
  (x + nv * dt, nv)
}

///|
/// 相对滚动（`dy` 正=向下），返回「本视口是否消费了这次滚轮」。
/// 处理顺序：
/// - 没有可滚余量（内容装得下、或这个轴没开）→ 不消费、不动、不回弹，
///   让事件继续冒泡给外层；
/// - 滚到边界：硬件档进入橡皮筋回弹并**消费**，父级不跟着动；CPU 档夹在
///   边界，没动就让父级接力；
/// - 区间内：硬件档按弹簧趋近目标做惯性滑行（`smooth` 组件，只动视口内容），
///   CPU 档或未开惯性的组件即时落位。
pub fn ScrollState::scroll_by(self : ScrollState, dy : Double) -> Bool {
  if dy == 0.0 {
    return false
  }
  let m = self.max()
  if m <= 0.0 {
    return false
  }
  // 惯性/回弹在跑时以目标为基准累加：以当前偏移为基准会让连续滚轮把目标
  // 往回拖（上屏值永远落后目标一小截，第二格就倒退了）
  let base = if self.ticking { self.target } else { self.offset }
  let raw = base + dy
  let out = raw < 0.0 || raw > m
  if out {
    if !anim_ready() {
      let before = self.offset
      self.set_offset(raw)
      return self.offset != before
    }
    let now = @shell.now_ms()
    let bound = if raw < 0.0 { 0.0 } else { m }
    // 连续压边按真实输入累计（目标已被橡皮筋压缩，不能拿 raw 反推）；
    // 反向一格回到区间内就走惯性回落。
    let same_dir = self.bouncing &&
      self.over_raw != 0.0 &&
      (dy < 0.0) == (self.over_raw < 0.0)
    if same_dir {
      self.over_raw = self.over_raw + dy
    } else {
      self.over_raw = raw - bound
    }
    self.bouncing = true
    self.gliding = false
    self.over_hold_until = now + SCROLL_BOUNCE_HOLD_MS
    self.target = bound + rubber_over(self.over_raw)
    if !self.ticking {
      self.start_tick(now)
    }
    @widget.scroll_touch(self.viewport_id)
    return true
  }
  if anim_ready() && self.smooth {
    let now = @shell.now_ms()
    self.target = raw
    self.bouncing = false
    self.gliding = true
    self.over_raw = 0.0
    if !self.ticking {
      self.start_tick(now)
    }
    @widget.scroll_touch(self.viewport_id)
    return true
  }
  let before = self.offset
  self.set_offset(raw)
  self.offset != before
}

///|
/// 滚动动画是否启用：延时通道已装（真机宿主）即开。2026-11-22 契约变更——
/// 原口径 CPU 档（VM/容器/软渲染）瞬时落位、触边不回弹，桌面 Linux 软渲染
/// 因此没有惯性手感；现改为全档开（弹簧按真实时间积分，帧率随渲染档位
/// 自然伸缩）。无头测试不受影响：无宿主时延时通道缺席，仍是即时落位。
fn anim_ready() -> Bool {
  @shell.timer_channel_ready()
}

///|
/// 直接把偏移落到 v（可越界，回弹内部用）：不夹取，布局与重绘同 set_offset。
fn ScrollState::anim_offset(self : ScrollState, v : Double) -> Unit {
  if v != self.offset {
    let delta = v - self.offset
    self.offset = v
    (self.apply.val)()
    if self.viewport_id != 0 {
      @widget.scroll_repaint(self.viewport_id, 0.0 - delta, self.row_extent)
    } else {
      // 未注册视口的组件（多行框/代码编辑器）：节拍里没有滚轮事件兜底，
      // 得自己请求重绘，否则回弹/惯性只改状态不上屏
      @widget.invalidate()
    }
  }
}

///|
/// 起节拍：物理位置从当前上屏值出发、速度清零；第一拍只对时，下一拍才走。
/// 模式（`gliding` / `bouncing`）由调用方在此之前写好。
fn ScrollState::start_tick(self : ScrollState, now : Int64) -> Unit {
  self.ticking = true
  self.tick_gen = self.tick_gen + 1
  self.anim_v = 0.0
  self.anim_x = self.offset
  self.anim_last = now
  // 第一拍即刻出帧：滚轮那一刻就动，不等下一个刷新周期；后续拍由
  // `schedule_next` 决定挂帧时钟还是 8ms 定时器
  self.tick(self.tick_gen)
}

///|
/// 排下一拍：帧时钟可用时挂到下一帧，否则按 8ms 定时器。
fn ScrollState::schedule_next(self : ScrollState, gen : Int32) -> Unit {
  if @shell.frame_clock_ready() {
    @shell.frame_clock_request(fn(target_ms) { self.tick_at(gen, target_ms) })
  } else {
    let g = gen
    let _ = @shell.set_timeout(SCROLL_ANIM_TICK_MS, fn() { self.tick(g) })
  }
}

///|
/// 压边保持窗口过后收力：目标回边界，继续用同一弹簧自然弹回。
fn ScrollState::release_bounce(self : ScrollState, gen : Int32) -> Unit {
  if !self.bouncing || gen != self.tick_gen || self.ticking {
    return
  }
  if self.over_raw == 0.0 {
    return
  }
  let now = @shell.now_ms()
  if now < self.over_hold_until {
    let left = self.over_hold_until - now
    let _ = @shell.set_timeout(left.to_int(), fn() { self.release_bounce(gen) })
    return
  }
  let bound = if self.over_raw < 0.0 { 0.0 } else { self.max() }
  self.over_raw = 0.0
  self.target = bound
  self.start_tick(now)
}

///|
/// 一拍（定时器回退档）：取当前墙钟推进。
fn ScrollState::tick(self : ScrollState, gen : Int32) -> Unit {
  self.tick_at(gen, @shell.now_ms())
}

///|
/// 一拍：临界阻尼弹簧趋近目标，或触边欠阻尼回弹。用真实经过时间推进，
/// 定时器抖动只影响采样、不影响动画时长；上屏取整，取整值没变的拍不重绘。
/// 帧时钟档的 `now` 是本帧目标上屏时刻——位置按它取，少一帧延迟。
fn ScrollState::tick_at(self : ScrollState, gen : Int32, now : Int64) -> Unit {
  if !self.ticking || gen != self.tick_gen {
    return
  }
  if !anim_ready() {
    // 通道没了（关窗/降档）：直接落到目标，不留半截动画
    self.ticking = false
    self.gliding = false
    self.bouncing = false
    self.anim_v = 0.0
    self.anim_x = self.target
    let fin = self.target.round()
    if fin != self.offset {
      self.anim_offset(fin)
    }
    return
  }
  // 压边松手：保持窗口过后收力，目标回边界，弹簧自己弹回去
  if self.bouncing && self.over_raw != 0.0 && now >= self.over_hold_until {
    let bound = if self.over_raw < 0.0 { 0.0 } else { self.max() }
    self.over_raw = 0.0
    self.target = bound
  }
  let mut dt = (now - self.anim_last).to_double()
  self.anim_last = now
  if dt < 0.5 {
    dt = 0.5
  }
  if dt > 32.0 {
    dt = 32.0
  }
  let w = if self.bouncing { SCROLL_BOUNCE_W } else { SCROLL_SPRING_W }
  let zeta = if self.bouncing { SCROLL_BOUNCE_ZETA } else { 1.0 }
  let (nx, nv) = spring_advance(
    self.anim_x,
    self.anim_v,
    self.target,
    w,
    zeta,
    dt,
  )
  self.anim_x = nx
  self.anim_v = nv
  // 上屏取整：整数位移才命中条带快路径。离目标还差半像素以上时至少走 1px：
  // 第一拍就有局部脏区（否则滚轮分支会兜底整窗重绘），慢速段也不会卡住。
  let mut shown = self.anim_x.round()
  let remain = self.target - self.offset
  if shown == self.offset && remain > 0.5 {
    shown = self.offset + 1.0
  } else if shown == self.offset && remain < -0.5 {
    shown = self.offset - 1.0
  }
  if shown != self.offset {
    self.anim_offset(shown)
  }
  let d = self.target - self.anim_x
  if d > -0.3 && d < 0.3 && self.anim_v > -0.015 && self.anim_v < 0.015 {
    self.anim_x = self.target
    self.anim_v = 0.0
    let fin = self.target.round()
    if fin != self.offset {
      self.anim_offset(fin)
    }
    self.ticking = false
    self.gliding = false
    self.note_user_scroll()
    // 还压着边：保持窗口结束再收力
    if self.bouncing && self.over_raw != 0.0 {
      let left = self.over_hold_until - now
      let g = gen
      if left > 0 {
        let _ = @shell.set_timeout(left.to_int(), fn() {
          self.release_bounce(g)
        })
      } else {
        self.release_bounce(g)
      }
    }
    return
  }
  self.schedule_next(gen)
}

///|
/// 滚到底（内容变化后调用可以把已越界的偏移拉回来）。
pub fn ScrollState::scroll_to_bottom(self : ScrollState) -> Unit {
  self.set_offset(self.max())
}

///|
/// 是否已滚到底部（容差 1px，避免浮点抖动）。
pub fn ScrollState::at_bottom(self : ScrollState) -> Bool {
  self.offset >= self.max() - 1.0
}

///|
/// 设「跟随底部」：开启后内容变高时自动贴底（视口每帧在布局完成后检查），
/// 首帧即生效；用户手动滚离底部暂停跟随，手动回到底部恢复。关闭时不动当前偏移。
/// 宿主内容更新只需 push，不必每次追加后调 `scroll_to_bottom`。
pub fn ScrollState::set_follow_bottom(self : ScrollState, on : Bool) -> Unit {
  self.follow_bottom = on
  self.follow_paused = false
  if on {
    self.set_offset(self.max())
  }
}

///|
/// 当前是否正在跟随底部（开了跟随且未被用户手动滚离）。
pub fn ScrollState::is_following_bottom(self : ScrollState) -> Bool {
  self.follow_bottom && !self.follow_paused
}

///|
/// 用户手动滚动后同步暂停位：停在底部继续跟随，离开底部暂停。
/// 只在开了跟随时改位，未开启的滚动容器行为不变。
/// 惯性在跑时按**目标**判：上滚的第一拍上屏还停在底部，按上屏值判会让
/// `scroll_view` 的贴底检查把目标拉回底部，用户滚不上去。
fn ScrollState::note_user_scroll(self : ScrollState) -> Unit {
  if self.follow_bottom {
    let pos = if self.ticking { self.target } else { self.offset }
    self.follow_paused = pos < self.max() - 1.0
  }
}

///|
/// 滚动条宽度（拇指宽；浮层档不画轨道）。
const SCROLL_BAR_W : Double = 8.0

///|
/// 拇指淡档不透明度：平时留一点痕迹便于定位，又不压住内容右缘。
const SCROLL_BAR_IDLE_ALPHA : Double = 0.15

///|
/// 浮层滚动条的显形接线：视口悬停（含全部子项，宿主按祖先链派发悬停态）时把
/// `state.bar_hot` 抬起，拇指画满色，离开落回淡档。`scroll_view` / `virt_list` /
/// 多行框建视口时各接一次。
pub fn scroll_bar_hover(viewport : @widget.Widget, state : ScrollState) -> Unit {
  viewport.on_hover_change = Some(fn(_w : @widget.Widget, on : Bool) -> Unit {
    if state.bar_hot != on {
      state.bar_hot = on
      @widget.invalidate()
    }
  })
}

///|
/// 滚动条控件（浮层档：绝对贴在视口右缘、与视口同高，只画拇指）：拇指长度按
/// 视口/内容比例、下限 16px 便于抓，点条跳转、按住拖动（拇指中心跟随指针）、松手即止。
/// `scroll_view` 与 `virt_list` 共用。
fn scroll_bar(state : ScrollState) -> @widget.Widget {
  let bar = @widget.Widget::new()
  // 条带快路径按 kind 识别「视口内容之外只有滚动条」的结构
  bar.kind = "ui-scroll-bar"
  // 拇指色走内置变体类（深色档提亮为 text_secondary，切深浅重挂生效）
  @style.apply_variant_named(bar, ["scroll-thumb", "scroll-thumb-dark:dark"])
  bar.node.set_position(@yoga.Absolute)
  bar.node.set_top(@yoga.fixed(0.0))
  bar.node.set_bottom(@yoga.fixed(0.0))
  bar.node.set_right(@yoga.fixed(0.0))
  bar.node.set_width(@yoga.fixed(SCROLL_BAR_W))
  let dragging = Ref(false)
  bar.on_draw = Some(fn(
    _self : @widget.Widget,
    p : @render.Painter,
    r : @base.Rect,
  ) -> Unit {
    let vh = state.view_h
    let ch = state.content_h
    // 只在真能滚的时候画（拇指长度按视口/内容比例）
    if ch > vh && vh > 0.0 {
      // 轨道不画（那条整高的灰带会压住内容右缘），拇指按显形位分两档：
      // 悬停/拖动满色，平时淡到 `SCROLL_BAR_IDLE_ALPHA`
      let hot = state.bar_hot || dragging.val
      p.set_global_alpha(if hot { 1.0 } else { SCROLL_BAR_IDLE_ALPHA })
      let thumb = (r.h * vh / ch).max(16.0)
      let travel = (r.h - thumb).max(0.0)
      // 回弹期 offset 会短暂越界：拇指仍贴在端头，不画出轨道
      let ratio = (state.offset / (ch - vh)).clamp(min=0.0, max=1.0)
      let st = @style.style_for(_self)
      p.set_fill_color(
        @style.color_of(st.background_color, @theme.theme_border()),
      )
      // 拇指胶囊形（几何取圆，不随圆角开关变方）
      p.fill_round_rect(
        1.0,
        ratio * travel,
        r.w - 2.0,
        thumb,
        (r.w - 2.0) / 2.0,
      )
      p.set_global_alpha(1.0)
    }
  })
  bar.on_pointer = Some(fn(
    self : @widget.Widget,
    ev : @widget.PointerEvent,
  ) -> Bool {
    let vh = self.rect.h
    let m = state.max()
    let thumb = (vh * vh / state.content_h).max(16.0)
    let travel = (vh - thumb).max(0.0)
    // 把指针 y 换算成偏移：拇指中心跟随指针（写成闭包值，块中段不放裸 fn 声明）
    let y_to_offset : (Double) -> Double = fn(y : Double) -> Double {
      if travel <= 0.0 {
        0.0
      } else {
        ((y - thumb / 2.0) / travel).clamp(min=0.0, max=1.0) * m
      }
    }

    match ev.kind {
      @widget.PointerKind::Down => {
        dragging.val = true
        state.set_offset(y_to_offset(ev.y))
        state.note_user_scroll()
        true
      }
      @widget.PointerKind::Move => {
        if dragging.val {
          state.set_offset(y_to_offset(ev.y))
          state.note_user_scroll()
        }
        true
      }
      @widget.PointerKind::Up => {
        dragging.val = false
        true
      }
      @widget.PointerKind::Leave => false
    }
  })
  bar
}

///|
/// 横向滚动条（浮层档：绝对贴在视口底缘、与视口同宽，只画拇指）：几何与交互
/// 全部按纵向条的横轴镜像。
fn scroll_bar_h(state : ScrollState) -> @widget.Widget {
  let bar = @widget.Widget::new()
  // 横向条不参与条带快路径（视口底缘也在平移范围内），单独一个 kind 便于判定
  bar.kind = "ui-scroll-bar-h"
  // 拇指色走内置变体类（深色档提亮为 text_secondary，切深浅重挂生效）
  @style.apply_variant_named(bar, ["scroll-thumb", "scroll-thumb-dark:dark"])
  bar.node.set_position(@yoga.Absolute)
  bar.node.set_left(@yoga.fixed(0.0))
  bar.node.set_right(@yoga.fixed(0.0))
  bar.node.set_bottom(@yoga.fixed(0.0))
  bar.node.set_height(@yoga.fixed(SCROLL_BAR_W))
  let dragging = Ref(false)
  bar.on_draw = Some(fn(
    _self : @widget.Widget,
    p : @render.Painter,
    r : @base.Rect,
  ) -> Unit {
    let vw = state.view_w
    let cw = state.content_w
    if cw > vw && vw > 0.0 {
      let hot = state.bar_hot || dragging.val
      p.set_global_alpha(if hot { 1.0 } else { SCROLL_BAR_IDLE_ALPHA })
      let thumb = (r.w * vw / cw).max(16.0)
      let travel = (r.w - thumb).max(0.0)
      let ratio = (state.offset_x / (cw - vw)).clamp(min=0.0, max=1.0)
      let st = @style.style_for(_self)
      p.set_fill_color(
        @style.color_of(st.background_color, @theme.theme_border()),
      )
      p.fill_round_rect(
        ratio * travel,
        1.0,
        thumb,
        r.h - 2.0,
        (r.h - 2.0) / 2.0,
      )
      p.set_global_alpha(1.0)
    }
  })
  bar.on_pointer = Some(fn(
    self : @widget.Widget,
    ev : @widget.PointerEvent,
  ) -> Bool {
    let vw = self.rect.w
    let m = state.max_x()
    let thumb = (vw * vw / state.content_w).max(16.0)
    let travel = (vw - thumb).max(0.0)
    let x_to_offset : (Double) -> Double = fn(x : Double) -> Double {
      if travel <= 0.0 {
        0.0
      } else {
        ((x - thumb / 2.0) / travel).clamp(min=0.0, max=1.0) * m
      }
    }
    match ev.kind {
      @widget.PointerKind::Down => {
        dragging.val = true
        state.set_offset_x(x_to_offset(ev.x))
        true
      }
      @widget.PointerKind::Move => {
        if dragging.val {
          state.set_offset_x(x_to_offset(ev.x))
        }
        true
      }
      @widget.PointerKind::Up => {
        dragging.val = false
        true
      }
      @widget.PointerKind::Leave => false
    }
  })
  bar
}

///|
/// 垂直滚动容器：`height` 是视口高（0 = 由父容器给），内容按自然高度排布并可
/// 超出视口；超出部分被裁剪，滚动条画在右缘。
/// `hscroll=true` 开横向档，内容宽有两档：
/// - 缺省（`min_content_width=0`）= 自然宽档：`max(子项自然宽, 视口宽)`，给
///   代码长行/表格这类不可折内容用；
/// - 给了 `min_content_width` = 下限档：`max(min_content_width, 视口宽)`，
///   **不取子项自然宽**——子项更宽时由它自己的滚动负责，这个 min-width 才是
///   唯一说了算的数。
/// `vscroll=false` 关纵向档：内容高钉住视口（percent 100），不纵滚也不出纵向
/// 滚动条——子项自己带滚动（如段正文各自滚动）时，用它横滚而不打断纵向确定高。

///|
/// class 样式的「内容流」分流：gap / 排布方向 / 对齐这些作用于子项排布的属性
/// 自动落内容壳，视口壳剥掉——视口的直接子项是内容壳与滚动条，gap 留在视口
/// 只会把滚动条推开。其余字段（尺寸 / 描边 / 内边距等）照旧落视口壳。CSS 心智
/// 是容器样式作用于子项，内部壳不该让这个语义失效。
fn split_flow_class(
  class : Array[@style.Style],
) -> (@style.Style, @style.Style) {
  let vp = @style.merge_all(class)
  let ct = @style.empty_style()
  ct.row_gap = vp.row_gap
  vp.row_gap = None
  ct.column_gap = vp.column_gap
  vp.column_gap = None
  ct.flex_direction = vp.flex_direction
  vp.flex_direction = None
  ct.align_items = vp.align_items
  vp.align_items = None
  ct.justify_content = vp.justify_content
  vp.justify_content = None
  ct.flex_wrap = vp.flex_wrap
  vp.flex_wrap = None
  (vp, ct)
}

///|
pub fn scroll_view(
  children : Array[@widget.Node],
  state : ScrollState,
  width~ : Double = 0.0,
  height~ : Double = 0.0,
  hscroll~ : Bool = false,
  min_content_width~ : Double = 0.0,
  vscroll~ : Bool = true,
  class~ : Array[@style.Style] = [],
  content_class~ : Array[@style.Style] = [],
  handle~ : (@widget.Widget) -> Unit = default_handle,
) -> @widget.Node {
  @widget.node_of_new(fn(viewport : @widget.Widget) -> @widget.Widget {
    watch_theme()
    viewport.kind = "ui-scroll-view"
    viewport.node.set_flex_direction(@yoga.Column)
    // 视口必须能缩到父给的尺寸：Yoga 的 flex 子项默认 min-size 为 auto，不写这两条
    // 视口会被内容顶到自然高（内容多高它就多高），`max()` 恒为 0——真机表现就是
    // 「内容超出窗口却滚不动」。
    viewport.node.set_min_height(@yoga.fixed(0.0))
    viewport.node.set_min_width(@yoga.fixed(0.0))
    // 散参数折进匿名块（class 在后即覆盖，§1.5 唯一去向）。内置描边必须
    // **折进同一趟合并**——曾经 fold 之后又无条件 apply 一次内置描边，后写
    // 赢，把 class 给的 border_color 冲掉（class 覆盖语义被组件内后置 apply
    // 破坏，virtlist_wbtest「class 覆盖视口描边」抓红即此因）。
    let lay = @style.empty_style()
    if width > 0.0 {
      lay.width = Some(width)
    }
    if height > 0.0 {
      lay.height = Some(height)
    }
    let (vp_class, flow) = split_flow_class(class)
    fold_style(
      viewport,
      @style.empty_style(),
      @style.merge_all([
        // 视口显式 overflow:hidden：控件层默认不裁（web overflow:visible 口径），
        // 滚动容器是少数真需要收边的容器——超出视口的内容不落。
        @style.style(
          border_color="border",
          border_width=1.0,
          overflow=@style.Hidden,
        ),
        lay,
      ]),
      [vp_class],
    )
    // 条带快路径的固定墨迹：视口那圈描边不随内容滚动，平移时要把边框行
    // 纳入重画范围，否则旧帧边框行被搬进视口内部留成横纹（见 paint_frame）
    let vst = @style.style_for(viewport)
    let ink_w = @style.number_of(vst.border_width, 1.0)
    viewport.strip_ink = if ink_w > 0.0 { ink_w.ceil() + 1.0 } else { 0.0 }
    let content = @widget.Widget::new()
    // 检查器树行可读：内容容器报自己的类型名（role 留空，纯布局壳不进语义树）
    content.kind = "ui-scroll-content"
    content.node.set_flex_direction(@yoga.Column)
    content.node.set_position(@yoga.Relative)
    // 不收缩：内容必须按自然高度撑开，超出视口的部分才谈得上滚动
    content.node.set_flex_shrink(0.0)
    // 内容层样式：class 分流出的流属性当 anon 层，content_class（白名单外的
    // 内容层样式出口）显式压在其上
    fold_style(content, @style.empty_style(), flow, content_class)
    if !vscroll {
      // 纵向档关：内容高钉住视口——子项的 grow 才有确定剩余空间可分，
      // 比视口高的部分被裁（滚动交给子项自己的视口）
      content.node.set_height(@yoga.percent(100.0))
    }
    if hscroll {
      // 横向档：`align_self FlexStart` 退掉交叉轴 stretch，让内容可比视口宽
      content.node.set_align_self(Some(@yoga.AlignItems::FlexStart))
      if min_content_width > 0.0 {
        // 下限档：内容宽 = max(min_content_width, 视口宽)，不看子项自然宽
        content.node.set_width(@yoga.percent(100.0))
        content.node.set_min_width(@yoga.fixed(min_content_width))
      } else {
        // 自然宽档：内容宽 = max(自然宽, 视口宽)——缺视口下限时内部 percent
        // 子项（表格等分列）没有确定参照（真机 markdown 表格 resize 不重排）
        content.node.set_min_width(@yoga.percent(100.0))
      }
    } else {
      content.node.set_width(@yoga.percent(100.0))
    }
    // 位移走视觉偏移（不进 yoga）：滚轮/惯性每拍改偏移若落布局，会把整树
    // yoga 缓存作废、每帧全树重排（PROF 实测 layout 占滚动帧成本大头）。
    // 视觉偏移只挪矩形，yoga 子树版本号不动，缓存全程有效。
    content.set_visual_offset(0.0 - state.offset_x, 0.0 - state.offset)
    @widget.mount_children(content, children)
    viewport.append_child(content)
    // 偏移落矩形；重绘由 ScrollState::set_offset 按视口局部置脏（这里不再整窗广播）
    state.apply.val = fn() -> Unit {
      content.set_visual_offset(0.0 - state.offset_x, 0.0 - state.offset)
    }
    state.apply_x.val = fn() -> Unit {
      content.set_visual_offset(0.0 - state.offset_x, 0.0 - state.offset)
    }
    state.viewport_id = viewport.id
    // 硬件档滚轮走目标趋近（只动本视口内容）；CPU 档由 anim_ready 退回即时落位
    state.smooth = true

    if vscroll {
      viewport.append_child(scroll_bar(state))
    }
    if hscroll {
      viewport.append_child(scroll_bar_h(state))
    }
    scroll_bar_hover(viewport, state)
    viewport.on_draw = Some(fn(
      self : @widget.Widget,
      p : @render.Painter,
      r : @base.Rect,
    ) -> Unit {
      // 布局已定：把几何抄给状态（滚动条比例与夹取都用它），再画一层描边
      state.view_h = r.h
      state.content_h = content.rect.h
      state.view_w = r.w
      state.content_w = content.rect.w
      // 跟随底部只能在几何抄完之后判：内容变高的这一帧就把偏移拉到新的 max，
      // 下一帧绘制即贴底（首帧同理，不用等宿主再调一次 scroll_to_bottom）。
      if state.is_following_bottom() {
        let m = state.max()
        if state.offset != m {
          state.set_offset(m)
        }
      }
      if state.content_h > state.view_h {
        let st = @style.style_for(self)
        p.set_stroke_color(
          @style.color_of(st.border_color, @theme.theme_border()),
        )
        let dashed = set_border_pen(p, st)
        p.stroke_rect(0.0, 0.0, r.w, r.h)
        reset_border_pen(p, dashed)
      }
    })
    viewport.on_scroll = Some(fn(ev : @widget.ScrollEvent) -> Bool {
      // 横向分量(触控板横滑/滚轮 dx)先走;有横滚余量时消费掉,不混进纵向
      if hscroll && ev.dx != 0.0 && state.max_x() > 0.0 {
        let bx = state.offset_x
        state.set_offset_x(bx - ev.dx * 30.0)
        if state.offset_x != bx {
          return true
        }
      }
      // 纵向档关掉的视口（页外壳横滚等）不听纵向轮：没有可滚内容就不该
      // 改变自己、也不该回弹，事件原样留给外层
      if !vscroll {
        return false
      }
      // 一格滚 3 行（与常见桌面滚动量同量级），dy 正=向上滚。
      // 消费位由 scroll_by 判定：区间内移动/回弹吸收，无余量或到边未动则放行。
      let handled = state.scroll_by(0.0 - ev.dy * 30.0)
      state.note_user_scroll()
      handled
    })
    handle(viewport)
    viewport
  })
}
