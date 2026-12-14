// 壳层窗：一扇「没有内容」的窗——平台窗口句柄、
// 共用的 `Loop`、注册表键位、泵推进、定时器、退出与输入法通道原语。
// 控件树/脏区/画布归 widget 层（`WindowHost = { session, root, … }`），webview / 3D
// 路线只吃本层 + `win`，不必拖进整套自绘控件。
//
// 三条口径：
// ① **主窗**是注册表里的第一扇——关掉主窗即整体退出；关掉附窗只摘自己。
// ② 重绘广播走注入的 sink（widget 层装配时挂上，先例 `set_repaint_hook`）：
//    壳层不认识控件树，只知道「这批要重画」。
// ③ 当前窗（`session_active`）由输入决定；浮层与工具提示跟着它。

///|
pub(all) struct Session {
  mut window : @win.Window
  mut sched : Loop
  mut wid : Int32
  mut primary : Bool
  mut closed : Bool
  mut running : Bool
  /// 本窗「该重画」标志：壳层只置位与消费，真正画一帧归 widget 层
  mut dirty : Bool
  /// 上一次投递给焦点控件的组合串（相同内容不重复投递，避免每拍置脏）
  mut last_preedit : (String, Int32)
  /// 上一轮输入法服务的控件焦点 id（0 = 无；初值 -1 是「未同步」哨兵——
  /// `pump_ime` 靠「焦点变了才同步 IM 门」工作，0 与无焦点同值会让首拍
  /// 与丢焦后都不再同步，后端门就停在旧档上）
  mut ime_focus : Int32
  /// 悬停归属与按下捕获（控件 id，-1 = 无）
  mut hover_id : Int32
  mut capture : Int32
  /// 已下发给窗口的光标形状（只在变了时再走一次 FFI）
  mut cursor_kind : Int32
}

///|
/// 关一扇窗之后宿主该不该整体退出：主窗关了退出，或这是最后一扇也退出。
pub fn host_close_action(primary : Bool, remaining : Int32) -> Bool {
  primary || remaining <= 0
}

///|
let g_windows : Ref[Array[Session]] = Ref([])

///|
let g_active : Ref[Int32] = Ref(0)

///|
let g_next_wid : Ref[Int32] = Ref(1)

///|
let g_loop : Ref[Loop?] = Ref(None)

///|
/// 进程内唯一的 `Loop`：首个宿主建它并建立时基，之后每个窗共用同一个。
/// 时基必须由平台单调时钟起算（`Loop::start`），否则首轮 advance 前排的定时器
/// 会全部立刻到期。
pub fn host_loop() -> Loop {
  match g_loop.val {
    Some(l) => l
    None => {
      let l = Loop::new()
      l.start(@win.now_ms())
      g_loop.val = Some(l)
      l
    }
  }
}

///|
/// 取一个新窗号（与平台窗口句柄无关，只作注册表键）。
pub fn host_new_wid() -> Int32 {
  let id = g_next_wid.val
  g_next_wid.val = id + 1
  id
}

///|
/// 建一扇壳层窗：后端/平台窗建不起来给 None。`popup_of` 与 `place` 要在
/// show 之前定（弹层类型提示与 transient 关系在映射时生效）。`popup_focus`
/// 是弹层是否要键盘焦点（菜单/下拉 false，对话框 true，见 `Window::set_popup`）。
/// `show=false` 只建窗不上屏：调用方拿到窗口后可以先按内容定尺寸/摆位，
/// 再自己 `window.show()`——避免「先按默认尺寸亮出来、内容到了又跳一下」。
pub fn session_open(
  width : Int32,
  height : Int32,
  title : String,
  popup_of : @win.Window?,
  place : (Int32, Int32)?,
  popup_focus~ : Bool = false,
  show~ : Bool = true,
) -> Session? {
  if !@win.init_backend() {
    return None
  }
  match @win.Window::new(width, height, title) {
    None => None
    Some(window) => {
      let s : Session = {
        window,
        sched: host_loop(),
        wid: host_new_wid(),
        primary: false,
        closed: false,
        running: true,
        dirty: true,
        last_preedit: ("", 0),
        ime_focus: -1,
        hover_id: -1,
        capture: -1,
        cursor_kind: 0,
      }
      match popup_of {
        None => ()
        Some(o) => window.set_popup(Some(o), want_focus=popup_focus)
      }
      match place {
        None => ()
        Some(p) => window.move_to(p.0, p.1)
      }
      g_windows.val.push(s)
      s.primary = g_windows.val.length() == 1
      g_active.val = s.wid
      if show {
        window.show()
        // 菜单/下拉类弹层不抢键盘焦点：键盘（↑↓/回车/Esc）归 owner 的触发件。
        // 对话框（popup_focus）照常要焦点，输入框才能打字。
        let want_focus = match popup_of {
          None => true
          Some(_) => popup_focus
        }
        if want_focus {
          window.request_focus()
        }
      }
      // 建窗即挂系统投放目标（W23a）：后端不可用（非 Windows / OLE 起不来）时
      // 这一步静默失败，应用内拖放照常
      if @win.dragdnd_supported() {
        let _ = @win.dragdnd_enable(window.id)
      }
      Some(s)
    }
  }
}

///|
/// 登记一扇已建好的窗（`WindowHost::open_window` 这类「先建壳再挂内容」的入口用）。
pub fn host_add(s : Session) -> Unit {
  s.primary = g_windows.val.length() == 0
  g_windows.val.push(s)
  g_active.val = s.wid
}

///|
/// 摘掉一扇窗（只改注册表，不碰平台窗口——拆对象由调用方按「先停派发」
/// 的顺序做）。
pub fn host_deregister(s : Session) -> Unit {
  let kept : Array[Session] = []
  for a in g_windows.val {
    if a.wid != s.wid {
      kept.push(a)
    }
  }
  g_windows.val = kept
  if g_active.val == s.wid {
    let n = kept.length()
    g_active.val = if n > 0 { kept[n - 1].wid } else { 0 }
  }
}

///|
/// 在窗列表的快照（遍历中可能增删，调用方一律走快照而不是活表）。
pub fn host_windows() -> Array[Session] {
  g_windows.val.copy()
}

///|
pub fn host_window_count() -> Int32 {
  g_windows.val.length()
}

///|
fn host_window_of(wid : Int32) -> Session? {
  for a in g_windows.val {
    if a.wid == wid {
      return Some(a)
    }
  }
  None
}

///|
/// 当前窗：最后被输入（或在建窗时被要过焦点）的那扇；没有窗给 None。
pub fn session_active() -> Session? {
  match host_window_of(g_active.val) {
    Some(a) => Some(a)
    None => {
      let n = g_windows.val.length()
      if n > 0 {
        Some(g_windows.val[n - 1])
      } else {
        None
      }
    }
  }
}

///|
pub fn host_mark_active(s : Session) -> Unit {
  g_active.val = s.wid
}

///|
/// 清空注册表并退回未起动态（`WindowHost::shutdown` 拆完窗之后调用，
/// 于是同进程再开一窗又会成为主窗）。
pub fn host_reset() -> Unit {
  g_windows.val = []
  g_active.val = 0
  g_loop.val = None
  reset_timer_channel()
}

///|
/// 进程级重绘广播的落点：widget 层装配时注入（逐窗置脏并唤醒泵）。
/// 壳层不认识控件树，只知道「这批要重画」。
let repaint_sink : Ref[() -> Unit] = Ref(fn() { () })

///|
pub fn set_repaint_sink(f : () -> Unit) -> Unit {
  repaint_sink.val = f
}

///|
/// 泵推进一拍的「等」段：按 `Loop` 的预算等平台事件，再跑到期任务。
/// 排空/输入法/绘制在 widget 层的 `step` 里继续。
pub fn session_pump_advance() -> Unit {
  // 无头泵模式（test_headless 置位）：不真睡，定时器到期由测试侧显式
  // 驱动 step 逐步结算——真睡会让用例跑出真实时长，还可能被 waker 卡住
  let budget = if headless_pump.val {
    Some(0)
  } else {
    host_loop().wait_budget(@win.now_ms())
  }
  // 刷新源跟着本帧是否有待跑回调走：有就挂上，没有就摘掉（空闲零唤醒）
  frame_clock_sync_source()
  let _ = @win.wait(
    match budget {
      Some(ms) => ms
      None => -1
    },
  )
  session_pump_advance_nowait()
}

///|
/// 泵推进一拍的「任务」段：只跑到期任务，不等平台事件——等待由调用方
/// 自理（外部事件循环模式：core/async 的 poll 先自己等，再调这里推进）。
pub fn session_pump_advance_nowait() -> Unit {
  // 刷新信号到了：先跑本帧回调（滚动弹簧按目标上屏时刻取位置），再结算到期
  // 任务——回调置的脏在本拍后面的绘制段生效
  if @win.vsync_take() {
    frame_clock_fire(@win.vsync_target_us() / 1000L)
  }
  // 无头档吃虚拟时钟（real + 偏移；uitest 的 advance 推偏移），真实运行档
  // 恒走墙上时钟——同一条泵，两种时基
  let now = if headless_pump.val { session_vtime_now() } else { @win.now_ms() }
  let _ = host_loop().advance(now)
  // 外部事件循环模式不经过上面的等待段：这里同样把刷新源对齐到本拍
  frame_clock_sync_source()
}

///|
/// 无头泵模式标志（headless-tester P2）：`WindowHost::test_headless` 置位后
/// 泵推进 `wait(0)`，不真睡。
let headless_pump : Ref[Bool] = Ref(false)

///|
pub fn session_set_headless(on : Bool) -> Unit {
  headless_pump.val = on
}

///|
pub fn session_is_headless() -> Bool {
  headless_pump.val
}

// ---- 虚拟时钟（确定性测试 A7）----
//
// 只在无头泵档生效：偏移量加在单调时钟读数上，「整体推进」——定时器
// （Loop::advance 的 now）、过渡动画（`@shell.now_ms` 喂 @style.step）与
// 宿主周期表同一时基，推多少ms就是多少ms，与机器速度无关。真实运行档
// 偏移恒 0、零影响。

///|
let vtime_offset : Ref[Int64] = Ref(0L)

///|
/// 钉住的虚拟时刻（-1 = 未钉）。`advance` 每拍置位：一拍之内的读数恒等于
/// 推进目标，不掺墙钟在绘制/派发期间走过的毫秒。
let vtime_pinned : Ref[Int64] = Ref(-1L)

///|
/// 虚拟时钟整体前移 ms（仅无头档被消费；重复调用累加）。
pub fn session_vtime_advance(ms : Int32) -> Unit {
  vtime_offset.val = vtime_offset.val + ms.to_int64()
}

///|
/// 把虚拟时钟校准到给定读数（只对无头档生效；真实档零影响）。
pub fn session_vtime_set(now_ms : Int64) -> Unit {
  if headless_pump.val {
    vtime_offset.val = now_ms - @win.now_ms()
  }
}

///|
/// 钉住虚拟时基：钉期内 `session_vtime_now` 恒返回该值，解钉后从该值继续
/// 按墙钟走。`advance` 用它保证「推 100ms 就是 100ms」。
pub fn session_vtime_pin(now_ms : Int64) -> Unit {
  session_vtime_set(now_ms)
  vtime_pinned.val = now_ms
}

///|
/// 解钉：先把偏移校准到钉住值（钉期内墙钟走过的时间不重复计入）。
pub fn session_vtime_unpin() -> Unit {
  let p = vtime_pinned.val
  if p >= 0L {
    session_vtime_set(p)
  }
  vtime_pinned.val = -1L
}

///|
/// 回零（用例之间互不携带偏移；uitest 的 advance/settle 不隐式清，测试
/// 想要干净时基就自己调）。除偏移归零外，把循环时基拉回真实墙钟——否则
/// 上一会话推出去的虚拟时刻还挂在 `last_now` 上，新会话按它排的定时器
/// 落在「未来」，推不到也不响（跨会话残留）。
pub fn session_vtime_reset() -> Unit {
  vtime_pinned.val = -1L
  vtime_offset.val = 0L
  let _ = host_loop().advance(@win.now_ms())
}

///|
/// 当前时基读数：无头档 = 墙钟 + 偏移（钉住时直接取钉住值）；真实档 = 墙钟。
pub fn session_vtime_now() -> Int64 {
  if headless_pump.val {
    let p = vtime_pinned.val
    if p >= 0L {
      p
    } else {
      @win.now_ms() + vtime_offset.val
    }
  } else {
    @win.now_ms()
  }
}

///|
/// 泵的可等性判断（widget 层 `step` 的开头用）。
pub fn session_pump_running() -> Bool {
  host_loop().is_running()
}

///|
/// 单调时钟（毫秒）。
pub fn session_now_ms() -> Int64 {
  @win.now_ms()
}

///|
/// 退出：只停派发，不拆对象。`Loop` 是各窗共用的，任一窗调它即整体退出。
pub fn Session::quit(self : Session) -> Unit {
  self.sched.quit()
  self.running = false
  @win.wake()
}

///|
pub fn Session::is_running(self : Session) -> Bool {
  self.running && self.sched.is_running()
}

///|
/// 相对延时定时器（转派共用的 `Loop`）。
pub fn Session::timer(
  self : Session,
  delay_ms : Int32,
  work : () -> Unit,
) -> Int32 {
  // 无头档先对齐时基：`Loop::timer` 的基准是 last_now（上一拍时刻），跨用例/
  // 首拍前会落后于虚拟「现在」——CI 慢机上 150ms 定时器因此被第一段 100ms
  // 推进误判为到期（`2 != 1`）。真实档保持原样（墙钟基准不重排）。
  if headless_pump.val {
    self.sched.rebase(session_vtime_now())
  }
  self.sched.timer(delay_ms, work)
}

///|
/// 停掉一个周期/延时表。幂等。
pub fn Session::cancel_timer(self : Session, id : Int32) -> Bool {
  if self.closed {
    return false
  }
  self.sched.cancel(id)
}

///|
/// 推迟一拍执行：回调里不做重活。
pub fn Session::task(self : Session, work : () -> Unit) -> Unit {
  self.sched.post_task(work)
}

///|
/// 本窗窗号与是否主窗。
pub fn Session::wid(self : Session) -> Int32 {
  self.wid
}

///|
pub fn Session::is_primary(self : Session) -> Bool {
  self.primary
}

///|
/// 本窗的窗口层门面（标题/尺寸/无边框这类窗口级动作由上层直调 `@win`）。
pub fn Session::window(self : Session) -> @win.Window {
  self.window
}

///|
/// 本窗全屏开关（播放器「铺满整屏」这类窗口级动作）。
pub fn Session::set_fullscreen(self : Session, on : Bool) -> Unit {
  if self.closed {
    return
  }
  self.window.set_fullscreen(on)
}

///|
/// 标脏并唤醒等待中的平台泵（整窗语义的壳层侧：置位 + 唤醒，绘制由
/// widget 层的 step 消费）。
pub fn Session::mark_dirty(self : Session) -> Unit {
  self.dirty = true
  @win.wake()
}

///|
/// 关一扇窗：停派发 → 摘表 → 拆平台窗口（「先停派发、再拆对象」），
/// 再按 `host_close_action` 决定整体退出还是继续跑剩下的窗。幂等。
pub fn Session::close_window(self : Session) -> Unit {
  if self.closed {
    return
  }
  self.closed = true
  self.running = false
  let remaining = host_window_count() - 1
  host_deregister(self)
  self.window.close()
  if host_close_action(self.primary, remaining) {
    self.sched.quit()
    @win.wake()
  }
}

///|
/// 测试通道的假会话：句柄取越界值（桩里所有 wm_* 对越界句柄早退），
/// 于是「挂内容 + 注册表 + 浮层」逻辑可以完全不碰平台。生产路径不走这里。
pub fn fake_session(
  id : Int32,
  wid : Int32,
  primary : Bool,
  w : Int32,
  h : Int32,
) -> Session {
  let win : @win.Window = { id: id.to_int64(), width: w, height: h, }
  {
    window: win,
    sched: host_loop(),
    wid,
    primary,
    closed: false,
    running: true,
    dirty: false,
    last_preedit: ("", 0),
    ime_focus: -1,
    hover_id: -1,
    capture: -1,
    cursor_kind: 0,
  }
}
