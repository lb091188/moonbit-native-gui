// 平台窗口后端（Linux = GTK3）：窗口句柄、事件取用、上屏与循环泵。
// 循环归 MoonBit——本文件只给 `pump`/`wait`/`wake` 三个动作，等多久由
// `shell` 的 Loop::wait_budget 决定；窗口上的像素来自调用方交来的
// RGBA 缓冲（`render` 的 Bitmap.data），因此离屏快照与上屏同源。

///|
pub(all) enum Event {
  NoEvent
  NeedsDraw
  Resized
  Closing
  /// 有输入事件待取（用 take_input 排空）
  Input
  /// 刚失去键盘焦点（原生浮层据此「点外收起」：点网页区时按钮事件被
  /// webview 子窗吃掉，只有焦点转移能告诉我们用户点了别处）
  LostFocus
  /// 窗口刚从屏幕隐藏驻留（`hide` 的真实转换；已隐藏再 hide 不再发）。
  /// 宿主据此清在途输入法组合串——隐藏不产生平台失焦事件，不补这条
  /// 组合串会一直挂着、唤回后原样还在（真机实测）。
  Hidden
  /// 窗口刚从隐藏驻留唤回（`show` 的真实转换；首次显示不发，只有
  /// 隐藏过的窗才有「唤回」）。
  Shown
}

///|
/// 键盘焦点此刻落在哪里。`LostFocus` 一条事件分不出两种来源，靠这个区分：
/// 让位给本窗子件（用户点了网页）与整窗被切走（用户点了别的应用）。
pub(all) enum FocusOwner {
  /// 本窗没有焦点（整窗失焦）
  NoFocus
  /// 在绘制区，即自绘控件这一侧
  Area
  /// 在本窗内的某个原生子件里（点进了 webview）
  ChildSurface
}

///|
pub(all) struct Window {
  mut id : Int64
  mut width : Int32
  mut height : Int32
}

///|
/// 后端可用性探测：无显示服务时返回 false，调用方据此降级（CI 与远程 shell 即此形态）。
///
/// 顺带 `ignore(wm_win_gui_marker())`：`win_gui.c` 的 GUI 子系统链接 pragma 长在
/// 该文件的归档成员里，而链接器只读被抽取成员的 `.drectve`——这一引用就是让
/// 成员进链接的锚点（少了它，双击 exe 会先弹控制台黑框）。返回值恒 42，与探测无关。
pub fn init_backend() -> Bool {
  ignore(wm_win_gui_marker())
  wm_init() == 1
}

///|
/// 单调时钟毫秒读数，供 Loop 的定时器与 `wait` 预算使用。
pub fn now_ms() -> Int64 {
  wm_now_ms()
}

///|
/// 本地时区的「今天」，打包成 `年*10000 + 月*100 + 日`（月/日 1 起始）；
/// 平台给不出时返回 0，由上层决定退路（本层不猜日期）。
pub fn local_date() -> Int64 {
  wm_local_date()
}

///|
/// 跑掉平台已就绪的事件，不阻塞。
pub fn pump() -> Unit {
  wm_pump()
}

///|
/// 等平台事件：`timeout_ms` 传 -1 表示可无限等（无待办时），此时只能靠
/// 事件到达或 `wake` 回来；返回 true 表示确实有东西被跑掉了。
pub fn wait(timeout_ms : Int32) -> Bool {
  wm_wait(timeout_ms) == 1
}

///|
/// 跨线程唤醒位（G5 的输入法回调与后续 async 接入都从这里叫醒等待中的循环）。
pub fn wake() -> Unit {
  wm_wakeup()
}

///|
/// 建窗并设定初始尺寸；后端不可用或窗口槽耗尽返回 None。
pub fn Window::new(width : Int32, height : Int32, title : String) -> Window? {
  let w = if width < 1 { 1 } else { width }
  let h = if height < 1 { 1 } else { height }
  let id = wm_window_new(w, h, @utf8.encode(title))
  if id == 0L {
    None
  } else {
    Some({ id, width: w, height: h, })
  }
}

///|
pub fn Window::show(self : Window) -> Unit {
  wm_show(self.id)
}

///|
/// 隐藏驻留（W23）：窗口从屏幕上消失、WM 撤管，进程/托盘/单实例照活；不销毁
/// 窗口，状态不丢。与最小化（XIconifyWindow 语义）不同——这里任务栏也不见。
/// 幂等：已隐藏再调不重做。`show` 唤回 hide 前的位置并重新聚焦。
pub fn Window::hide(self : Window) -> Unit {
  wm_hide(self.id)
}

///|
/// 当前是否处于隐藏驻留态。
pub fn Window::is_hidden(self : Window) -> Bool {
  wm_is_hidden(self.id) == 1
}

///|
/// 设置整窗透明度（0=全透，255=不透明，连同文字与控件一起变淡）。
/// 平台口径：Win32（`WS_EX_LAYERED`）与 macOS（`alphaValue`）真实现；
/// Linux 走 `gdk_window_set_opacity`，X11 需合成器，**无合成器静默无效**
/// ——先探 `shell_caps().opacity`。
pub fn Window::set_opacity(self : Window, alpha : Int32) -> Unit {
  let a = if alpha < 0 { 0 } else if alpha > 255 { 255 } else { alpha }
  wm_set_opacity(self.id, a)
}

///|
/// 设置窗口层级。`layer`：0=普通 1=桌面(沉底，图标下面壁纸上面) 2=置顶 3=dock(面板)。
/// 三平台全真（Win32 桌面档 / X11 `_NET_WM_STATE` 族 / Cocoa level + collectionBehavior）。
pub fn Window::set_layer(self : Window, layer : WindowLayer) -> Unit {
  wm_set_layer(self.id, window_layer_to_int(layer))
}

///|
/// 背景透视：开启后控件没铺到的像素留成透明，桌面从那里透出来；铺了底色的
/// 控件照旧不透明（这一点与 `set_opacity` 的整窗 alpha 不同），两者可以叠加。
/// 要看得见效果，窗里得真有「没铺到的像素」——整页铺满底色的窗看不出来。
///
/// 诚实降级（对齐系统能力族口径）：平台没有这条能力（`shell_caps().transparent_bg`
/// 为 false，如无窗口后端）返回 `Err(Unsupported)`；前置不满足返回
/// `Err(Failed(原因))`——Windows 带边框的窗不支持透视，先 `set_borderless(true)`。
pub fn Window::set_transparent_bg(
  self : Window,
  on : Bool,
) -> Result[Unit, WindowShellError] {
  if self.id <= 0L {
    return Err(Failed("窗口已关闭"))
  }
  match wm_set_transparent_bg(self.id, if on { 1 } else { 0 }) {
    0 => Ok(())
    1 => Err(Unsupported)
    _ =>
      Err(Failed("Windows 透明底前置无边框：先 set_borderless(true)"))
  }
}

///|
/// 点击穿透：开启后本窗对鼠标整窗让路——点本窗等于点它下面的东西，键盘
/// 不受影响（键盘仍按焦点走）。与 `set_transparent_bg` 组合即「看得见又点
/// 得穿」的悬浮件底座；两者正交，可独立开关。
///
/// 诚实降级（对齐系统能力族口径）：平台没有这条能力（`shell_caps().click_through`
/// 为 false，如 Wayland 会话、无窗口后端）返回 `Err(Unsupported)`；窗口
/// 已关闭返回 `Err(Failed(原因))`。
pub fn Window::set_click_through(
  self : Window,
  on : Bool,
) -> Result[Unit, WindowShellError] {
  if self.id <= 0L {
    return Err(Failed("窗口已关闭"))
  }
  match wm_set_click_through(self.id, if on { 1 } else { 0 }) {
    0 => Ok(())
    1 => Err(Unsupported)
    _ => Err(Failed("点击穿透置失败（窗口态异常）"))
  }
}

///|
/// 窗口层级档位。`Normal` 普通、`AlwaysOnTop` 置顶、`Dock` 面板；桌面拆两档：
/// `Desktop`=桌面图标之下（壁纸场景，鼠标事件归桌面），`DesktopWidget`=图标之上、
/// 普通窗口之下（桌面小部件场景，本窗自己收事件）。
///
/// **面板档（`Dock`/`Desktop`/`DesktopWidget`）承诺的三件事**：不进任务栏与窗口列表、
/// 不进窗口循环、跨工作区常驻；`Dock` 另带压顶。**边框与标题栏不在承诺内**——
/// 外观按调用方给的 `styleMask` 与用户自己的系统窗口设置走，本档不改类型、不动装饰。
/// 三平台兑现手段：
/// - Linux(X11)：`_NET_WM_STATE_ABOVE` + `SKIP_TASKBAR` + `SKIP_PAGER` + `STICKY`
///   显式声明（不换窗口类型）；`Desktop` 档另走 `TYPE_DESKTOP`（压到图标之下非做不可）。
///   Wayland 下这几条只是客户端提示，兑现归 compositor。
/// - Windows：`WS_EX_TOOLWINDOW` 管任务栏与 Alt+Tab 身份，`SetWindowPos` 的
///   TOPMOST/BOTTOM 管叠放；这一档会连带把标题栏换成系统给工具窗口的矮框（Win32
///   的样式规则，改不掉），要自己定外观就先 `set_borderless`。`Desktop`（图标下）
///   另走一条：把本窗挂进 Explorer 的壁纸 WorkerW（图标由另一扇 SHELLDLL_DefView
///   画，壁纸窗在它之下），这是 Win32 上唯一压得住桌面图标的落点——代价是随
///   `WS_CHILD` 摘掉装饰、拿不到键盘焦点（本档承诺「事件归桌面」），位置按主屏
///   那扇宿主换算；探不到宿主（非 Explorer 桌面）退回 z-order 底。`DesktopWidget`
///   要「图标上且可交互」，不嵌入。没有预留工作区的公共通道（AppBar 那套没接）。
/// - macOS：`CanJoinAllSpaces | Stationary | IgnoresCycle` 管跨 Space 与 ⌘` 循环，
///   `Dock` 档再叠 `FullScreenAuxiliary` 并取 Dock 层（盖在全屏 App 的 Space 之上）。
/// 目标层最终由窗口管理器/Shell/AppKit 兑现。
pub(all) enum WindowLayer {
  Normal
  Desktop
  DesktopWidget
  AlwaysOnTop
  Dock
}

///|
fn window_layer_to_int(l : WindowLayer) -> Int32 {
  match l {
    Normal => 0
    Desktop => 1
    AlwaysOnTop => 2
    Dock => 3
    DesktopWidget => 4
  }
}

///|
/// 焦点归属（见 `FocusOwner`）：上层据此决定「让位给本窗子件要不要清自绘控件
/// 的焦点栈」。GTK 分支真判；Win32 分支目前固定报 `Area`（= 行为与本改动之前
/// 一致，失焦只交还输入法不清栈），真正的判定随 W 线接；macOS 分支待平台批。
pub fn Window::focus_owner(self : Window) -> FocusOwner {
  match wm_focus_owner(self.id) {
    1 => Area
    2 => ChildSurface
    _ => NoFocus
  }
}

///|
/// 取一个待处理事件（消费式，一次一个）；尺寸变化时同步更新 `width`/`height`。
pub fn Window::poll_event(self : Window) -> Event {
  match wm_event(self.id) {
    5 => Event::LostFocus
    3 => Event::Closing
    6 => Event::Hidden
    7 => Event::Shown
    2 => {
      let ow = Ref(0)
      let oh = Ref(0)
      wm_size(self.id, ow, oh)
      self.width = ow.val
      self.height = oh.val
      Event::Resized
    }
    1 => Event::NeedsDraw
    4 => Event::Input
    _ => Event::NoEvent
  }
}

///|
/// 当前宽高（尺寸事件之外的兜底读取）。虚窗哨兵（`virtual_`，id<0）回
/// 构造字段；真窗 close 后（id 置 -1）回最后已知值。
pub fn Window::size(self : Window) -> (Int32, Int32) {
  if self.id <= 0L {
    return (self.width, self.height)
  }
  let ow = Ref(self.width)
  let oh = Ref(self.height)
  wm_size(self.id, ow, oh)
  (ow.val, oh.val)
}

///|
/// 窗级设备缩放因子：1 逻辑单位折合的物理像素数。窗口账本是逻辑单位，
/// 帧位图按 逻辑尺寸 × 因子 分配物理像素；虚窗哨兵与已关窗恒 1.0
/// （无头测试整帧零缩放，快照逐位不变）。
pub fn Window::scale(self : Window) -> Double {
  if self.id <= 0L {
    1.0
  } else {
    wm_scale(self.id)
  }
}

///|
/// 虚窗哨兵（无头测试用，headless-tester P2）：id = -1 的进程内假窗——
/// `size()` 读回构造字段，其余窗口级动作经桩的 `id <= 0` 早退全部空转
/// （**C 桩一行不改**，真句柄语义零变化）。
/// **虚窗 ≠ 真窗**：平台窗口映射 / FFI / 输入法 / Retina 观感不在此覆盖，
/// 真机人工验的分工不变。
pub fn Window::virtual_(width : Int32, height : Int32) -> Window {
  { id: -1L, width, height, }
}

///|
/// 把 RGBA 缓冲贴到窗口。缓冲必须是 `width*height*4` 字节、逐行无填充，
/// 即 `render` 的 Bitmap.data；字节序换算是后端的事。
/// `dx/dy/dw/dh` 是本帧脏区（窗口逻辑坐标；负值 = 整窗）——平台把贴帧裁到
/// 脏区，滚动帧只贴视口条带；拿不准就传负值走整窗。
pub fn Window::present(
  self : Window,
  rgba : FixedArray[Byte],
  width : Int32,
  height : Int32,
  dx : Int32,
  dy : Int32,
  dw : Int32,
  dh : Int32,
) -> Unit {
  wm_present(self.id, rgba, width, height, dx, dy, dw, dh)
}

///|
/// 一条输入事件。`code`：0 键按下 1 键释放 2 按钮按下 3 按钮释放 4 指针移动
/// 5 滚轮；键事件用 `keysym`/`mods`，指针与滚轮用 `x`/`y`（按钮号在
/// `button`，滚轮方向在 `axis`）。
pub(all) struct InputEvent {
  code : Int32
  keysym : Int32
  mods : Int32
  x : Int32
  y : Int32
  button : Int32
  axis : Int32
  /// 精确滚量（刻度值；0 = 平台只给方向，消费方回退 axis/button 的 ±1）
  dx_f : Double
  dy_f : Double
}

///|
/// 待取的输入事件条数。
pub fn Window::pending_input(self : Window) -> Int32 {
  wm_pending_events(self.id)
}

///|
/// 取一条输入事件；没有则 None。字段取自刚取出的那一条（后端逐字段读）。
pub fn Window::take_input(self : Window) -> InputEvent? {
  let code = wm_take_event(self.id)
  if code < 0 {
    None
  } else {
    Some({
      code,
      keysym: wm_ev_keysym(self.id),
      mods: wm_ev_mods(self.id),
      x: wm_ev_x(self.id),
      y: wm_ev_y(self.id),
      button: wm_ev_button(self.id),
      axis: wm_ev_axis(self.id),
      dx_f: wm_ev_button_f(self.id),
      dy_f: wm_ev_axis_f(self.id),
    })
  }
}

///|
/// 把焦点要给自己（Tab/点击后调用；无焦点时按键不会回来）。
pub fn Window::request_focus(self : Window) -> Unit {
  wm_request_focus(self.id)
}

///|
/// 改窗口尺寸（原生浮层先开框、量完内容再收到贴合的大小）。
pub fn Window::set_size_pixels(
  self : Window,
  width : Int32,
  height : Int32,
) -> Unit {
  if width < 1 || height < 1 {
    return
  }
  wm_window_set_size(self.id, width, height)
}

///|
/// 本窗已挂的原生子件数：>0 就说明这扇窗里有「自绘像素盖不住」的东西，
/// 浮层必须改走真窗口（方案 §4.5）。
pub fn Window::has_child_surfaces(self : Window) -> Bool {
  wm_window_surface_count(self.id) > 0
}

///|
/// 全屏开关（播放器「铺满整屏」是窗口级动作）。切换由窗口管理器完成，
/// 尺寸变化会照常走 allocate 事件，宿主不需要自己算新矩形。
pub fn Window::set_fullscreen(self : Window, on : Bool) -> Unit {
  wm_window_set_fullscreen(self.id, if on { 1 } else { 0 })
}

///|
/// 全屏翻转（mac 的 `Ctrl+Cmd+F` 默认加速键走它）：当前态由平台自己判，上层
/// 不记布尔——系统那条路（绿色按钮）改的态这里也跟得上。
pub fn Window::toggle_fullscreen(self : Window) -> Unit {
  wm_window_toggle_fullscreen(self.id)
}

///|
/// 最大化 / 还原（程序化）。给无边框自绘标题栏自己放这个键用；有系统标题栏的
/// 窗口三键本来就有，这里补的是「自绘档也能切换」。
///
/// 后端：Win32 `ShowWindow(SW_MAXIMIZE/SW_RESTORE)`、GTK `gtk_window_maximize`
/// /`unmaximize`、macOS `zoom:`。幂等：已是目标态再调不重做。
pub fn Window::set_maximized(self : Window, on : Bool) -> Unit {
  wm_window_set_maximized(self.id, if on { 1 } else { 0 })
}

///|
/// 当前是否最大化：**现问平台**，不读缓存布尔——用户点了系统按钮（或 WM 自己
/// 最大化）之后这里也要读得对。后端不可用返回 false。
pub fn Window::is_maximized(self : Window) -> Bool {
  wm_window_is_maximized(self.id) != 0
}

///|
/// 设绘图区光标形状：0 默认箭头 / 1 手型 / 2 文本 I 形 / 3 横向调整 / 4 纵向调整。
/// 全自绘栈没有原生控件，形状只能由宿主按命中路径下发（见 `Widget::cursor_at`）。
pub fn Window::set_cursor(self : Window, kind : Int32) -> Unit {
  wm_set_cursor(self.id, kind)
}

///|
/// 相对指针捕获（投屏 UHID 鼠标）：开启后隐藏指针并把每次移动换算成相对
/// 窗口中心的位移（经 `@widget.pointer_delta()` 读取），系统指针被拉回中心
/// 不出窗、不抢焦点；关闭时还原光标形状。幂等。
pub fn Window::set_pointer_capture(self : Window, on : Bool) -> Unit {
  wm_set_pointer_capture(self.id, if on { 1 } else { 0 })
}

///|
/// 当前平台侧是否仍处于指针捕获态（窗口失焦时平台会自动退出捕获，宿主据此
/// 同步自己的「已捕获」状态）。
pub fn Window::is_pointer_captured(self : Window) -> Bool {
  wm_pointer_capture(self.id) != 0
}

///|
/// 销毁窗口。必须在 Loop 已 `quit` 之后调用（先停派发、再拆对象）。
pub fn Window::close(self : Window) -> Unit {
  wm_close(self.id)
  self.id = -1L
}

///|
/// 平台原生窗口句柄（裸指针数值）：Windows = `HWND`、macOS = `NSWindow*`、
/// Linux/GTK = `GtkWindow` 的 `GtkWidget*`（口径钉在桩注释，要 XID 等别的
/// 形态另开函数）；无窗口后端、槽无效或窗口已拆返回 0。
///
/// **裸句柄、平台语义、仅逃生用**——只用于接平台私有 API（原生对话框挂父、
/// 系统集成等），跨平台代码不得依赖；用前自行判 0。
pub fn Window::native_handle(self : Window) -> Int64 {
  wm_native_handle(self.id)
}

// ---------------------- 窗口增强（W20e）------------------------------------
// 自绘栈下窗口外壳要能被应用改：运行中改标题、设窗口图标（走 W20f 的图标
// 句柄）、最小尺寸、自绘标题栏拖拽区、无边框开关。
//
// **诚实降级口径**：这族方法同签名、跨平台实现不一——每条方法的契约注释
// 逐平台钉死；调用方用 `Window::shell_caps()` 先探再调，读回值在未实现平台
// 是 0/false/空串（各方法注释写明），不要拿读回值当「没设过」的证据。

///|
/// 窗口外壳能力探测（进程级，与具体窗口无关；对齐系统能力族 `*_supported()`
/// 口径）。位与 C 侧 `wm_shell_caps` 一致；占位后端（无窗口平台）恒全 false。
pub(all) struct WindowShellCaps {
  /// 运行中改标题（三平台全真；GTK 的 `title()` **读回**未实现、恒空串）
  title : Bool
  /// 窗口图标（仅 Win32 真；mac 上 `set_icon` 落 NSApp 应用图标、不算窗口族；GTK 空）
  icon : Bool
  /// 最小客户区尺寸（Win32/mac 真；GTK 空实现、读回恒 (0, 0)）
  min_size : Bool
  /// 自绘标题栏拖拽区（Win32/mac 真；GTK 空实现、读回恒全 0）
  drag_rect : Bool
  /// 无边框开关（三平台全真；GTK 的 `is_borderless()` **读回**未实现、恒 false）
  borderless : Bool
  /// 整窗透明度（Win32/mac 真；GTK 需合成器——X11 无 `_NET_WM_CM_S0` 主时静默无效）
  opacity : Bool
  /// 背景透视（Win32/mac 真；GTK 需合成器；Win32 另有前置无边框，见 set_transparent_bg）
  transparent_bg : Bool
  /// 窗口层级档（三平台全真）
  layer : Bool
  /// 点击穿透（Win32/mac 真；GTK 仅 X11 且 XShape 扩展在位——Wayland 无此路）
  click_through : Bool
}

///|
/// 读本平台窗口外壳能力。各方法契约注释里的「哪平台真」以这里为准；
/// 探测是实时口径（GTK 的合成器位随环境变化）。
pub fn Window::shell_caps(self : Window) -> WindowShellCaps {
  ignore(self)
  let c = wm_shell_caps()
  {
    title: (c & 1L) != 0L,
    icon: (c & 2L) != 0L,
    min_size: (c & 4L) != 0L,
    drag_rect: (c & 8L) != 0L,
    borderless: (c & 16L) != 0L,
    opacity: (c & 32L) != 0L,
    transparent_bg: (c & 64L) != 0L,
    layer: (c & 128L) != 0L,
    click_through: (c & 256L) != 0L,
  }
}

///|
/// 窗口外壳操作的失败档（对齐系统能力族 `Unsupported`/`Failed` 分档）。
pub(all) enum WindowShellError {
  /// 平台没有这条能力（`shell_caps` 对应位为 false）
  Unsupported
  /// 平台有能力但前置/状态不满足（文案带原因）
  Failed(String)
}

///|
/// 窗口图标的落点：大图标（任务栏/Alt+Tab）/ 小图标（标题栏）/ 两者。
pub(all) enum IconTarget {
  IconBig
  IconSmall
  IconBoth
}

///|
/// 运行中改窗口标题。三平台全真：Win32 `SetWindowTextW` /
/// GTK `gtk_window_set_title` / macOS `setTitle:`。
/// 注意读回不对称：`title()` 在 GTK 恒空串（读回未实现）。
pub fn Window::set_title(self : Window, title : String) -> Unit {
  wm_set_title(self.id, @utf8.encode(title))
}

///|
/// 设窗口图标。`icon` 传 `None` 表示清空窗口图标；图标句柄归调用方所有，
/// 窗口显示期间须保持其存活（先 free 会让窗口持一个悬垂 HICON）。
/// 平台口径：仅 Win32 真（大/小 HICON）；GTK 空实现（无效果、不报错）；
/// macOS 落 `NSApp` 应用图标（应用级、换 Dock 图标），不是窗口族能力——
/// 用 `shell_caps().icon` 分辨。
pub fn Window::set_icon(
  self : Window,
  icon : Icon?,
  target~ : IconTarget = IconBoth,
) -> Unit {
  let which = match target {
    IconBig => 0
    IconSmall => 1
    IconBoth => 2
  }
  let slot = match icon {
    Some(ic) => ic.handle
    None => 0
  }
  wm_set_icon(self.id, slot, which)
}

///|
/// 设最小客户区尺寸（像素；某轴传 0 即该轴不限制）。改的是**客户区**下限，
/// 后端按当前样式外扩成整窗下限（Win32 `WM_GETMINMAXINFO` 拦）。
/// 平台口径：Win32/mac 真；GTK 空实现（`min_size()` 读回恒 (0, 0)）。
pub fn Window::set_min_size(
  self : Window,
  width : Int32,
  height : Int32,
) -> Unit {
  wm_set_min_size(self.id, width, height)
}

///|
/// 设自绘标题栏的拖拽区（客户区像素矩形；宽或高 <= 0 即清空）。命中区内的
/// 按下交给系统当作「拖动窗口」，应用在该区收不到点击事件——这是自绘标题栏
/// 的代价，区域要画得与「可拖」的视觉一致。
/// 平台口径：Win32/mac 真（mac 侧配合无边框拖拽 `performWindowDrag`）；
/// GTK 空实现（`drag_rect()` 读回恒全 0）。
pub fn Window::set_drag_rect(
  self : Window,
  x : Int32,
  y : Int32,
  width : Int32,
  height : Int32,
) -> Unit {
  wm_set_drag_rect(self.id, x, y, width, height)
}

///|
/// 无边框开关（自绘标题栏形态）：去掉系统标题栏与边框、保留最小化，
/// **客户区尺寸保持不变**（后端按新样式重算外框）。
/// 三平台全真：Win32 改样式位重算外框 / GTK `gtk_window_set_decorated` /
/// macOS 改 `styleMask`。
/// 注意读回不对称：`is_borderless()` 在 GTK 恒 false（读回未实现）。
pub fn Window::set_borderless(self : Window, on : Bool) -> Unit {
  wm_set_borderless(self.id, if on { 1 } else { 0 })
}

///|
/// 读回最小尺寸（GTK 空实现，恒 (0, 0)；以 `shell_caps().min_size` 分辨）。
pub fn Window::min_size(self : Window) -> (Int32, Int32) {
  let w = Ref(0)
  let h = Ref(0)
  wm_get_min_size(self.id, w, h)
  (w.val, h.val)
}

///|
/// 读回拖拽区（GTK 空实现，恒全 0；以 `shell_caps().drag_rect` 分辨）。
pub fn Window::drag_rect(self : Window) -> (Int32, Int32, Int32, Int32) {
  let x = Ref(0)
  let y = Ref(0)
  let w = Ref(0)
  let h = Ref(0)
  wm_get_drag_rect(self.id, x, y, w, h)
  (x.val, y.val, w.val, h.val)
}

///|
/// 读回无边框开关（GTK 读回未实现恒 false，设了也 false；以
/// `shell_caps().borderless` 分辨「平台没实现」与「读不到」）。
pub fn Window::is_borderless(self : Window) -> Bool {
  wm_is_borderless(self.id) != 0
}

///|
/// 读回系统侧当前窗口标题（空串 = 读不到；GTK 读回未实现恒空串，
/// Win/mac 真）。
pub fn Window::title(self : Window) -> String {
  let buf = Bytes::make(256, b'\x00')
  let n = wm_window_title(self.id, buf, 256)
  if n <= 0 {
    ""
  } else {
    @utf8.decode_lossy(buf[0:n])
  }
}

///|
/// 把 C 侧写进缓冲的短字符串读回来（空/读不到都给空串）。
fn sys_read(f : (Bytes, Int32) -> Int32) -> String {
  let buf = Bytes::make(64, b'\x00')
  let n = f(buf, 64)
  if n <= 0 {
    ""
  } else {
    @utf8.decode_lossy(buf[0:n])
  }
}

///|
/// 系统深浅偏好："dark" / "light" / ""（读不出，例如非 GNOME 桌面或键不存在）。
pub fn sys_color_scheme() -> String {
  sys_read(wm_sys_color_scheme)
}

///|
/// 系统主色（`#rrggbb`）；系统没有「主色」概念时给空串。
pub fn sys_accent() -> String {
  sys_read(wm_sys_accent)
}

///|
/// 全局热键后端可用性：Windows 恒真；Linux 仅 X11 会话（Wayland 下
/// XWayland 的抓键拿不到真全局性，恒假）；其余平台恒假。
pub fn hotkey_supported() -> Bool {
  wm_hotkey_supported() != 0
}

///|
/// 注册一个全局快捷键（进程级，与窗口无关）。入参整体传 `Hotkey`：
/// 修饰位用内核 MOD_*（1 shift / 2 ctrl / 4 alt / 8 meta），Windows 桩取
/// `vk`、X11 桩取 `keysym`（两套码的约定见 hotkey.mbt 头注）。返回注册
/// id（>=1）——`None` 表示注册失败：组合键被系统或别的程序占用（X11 下
/// XGrabKey 排他；Win32 的 RegisterHotKey 同样会失败）、裸键被拒、表满、
/// 或后端不支持（占位分支恒 None）。
pub fn register_global_shortcut(hk : Hotkey) -> Int32? {
  let id = wm_hotkey_register(hk.mods, hk.vk, hk.keysym)
  if id <= 0 {
    None
  } else {
    Some(id)
  }
}

///|
/// 注销全局快捷键（幂等）。
pub fn unregister_global_shortcut(id : Int32) -> Unit {
  wm_hotkey_unregister(id)
}

///|
/// 取一个已触发的快捷键 id；没有则 None。宿主每帧/每拍调用（Win32 的
/// WM_HOTKEY 进线程队列，靠泵里抽；Linux 后端同形）。
pub fn poll_global_shortcut() -> Int32? {
  let id = wm_hotkey_poll()
  if id <= 0 {
    None
  } else {
    Some(id)
  }
}

///|
/// 弹一个原生模态消息框，阻塞到用户点按钮，返回语义化结果。
/// `kind` 定图标、`buttons` 定按钮集（两者由 `message_box_utype` 合成 Win32
/// `uType`）；`default_index` 是默认聚焦的按钮序号（0 起，越界当 0）。后端不可
/// 用（macOS 占位 / 无显示服务）或内存不足时返回 `Failed`——调用方据
/// `message_box_result_is_affirmative` 判「继续/取消」即可。
pub fn show_message_box(
  title : String,
  text : String,
  kind : MessageBoxKind,
  buttons : MessageBoxButtons,
  default_index~ : Int32 = 0,
) -> MessageBoxResult {
  let utype = message_box_utype(kind, buttons, default_index~)
  message_box_result_of(
    wm_message_box(@utf8.encode(title), @utf8.encode(text), utype),
  )
}

///|
/// 建一个空的原生菜单条，返回其句柄（0 = 后端不支持/表满）。句柄归平台后端
/// 所有，`Menu::apply` 时把它交给窗口；窗口销毁时后端一并释放。
/// 供 `shell/menu.mbt` 的翻译层使用——调用方一般用模型层，不直接碰这个。
pub fn menu_bar_new() -> Int32 {
  wm_menu_bar_new()
}

///|
/// 在父菜单（句柄）下加一个子菜单，返回子菜单句柄（0 = 失败）。
pub fn menu_new_sub(parent : Int32, title : String) -> Int32 {
  wm_menu_new_sub(parent, @utf8.encode(title))
}

///|
/// 在父菜单（句柄）下加一项，返回命令 id（>=1000；分隔线返回 0，失败也 0）。
/// `kind`：0 command / 1 check / 2 radio / 3 separator；`role`：-1 普通、
/// 0..6 见 `shell/menu.mbt` 的 `menu_role_id`（Win32 无 role，暂忽略）；
/// `acc` 为加速键描述串（"" 表示无）；`checked` 给复选/单选初值。
pub fn menu_add_item(
  parent : Int32,
  label : String,
  kind : Int32,
  role : Int32,
  acc : String,
  checked : Bool,
) -> Int32 {
  wm_menu_add_item(
    parent,
    @utf8.encode(label),
    kind,
    role,
    @utf8.encode(acc),
    if checked {
      1
    } else {
      0
    },
  )
}

///|
/// 把菜单条（句柄，0 = 拆掉当前菜单）挂到窗口。
pub fn menu_apply(id : Int64, bar : Int32) -> Unit {
  wm_menu_apply(id, bar)
}

///|
/// 取一个已触发的菜单命令 id；没有则 None。宿主每帧/每拍调用（Win32 的
/// WM_COMMAND 进窗口消息队列，靠泵里抽）。
pub fn poll_menu_command() -> Int32? {
  let cmd = wm_menu_poll()
  if cmd <= 0 {
    None
  } else {
    Some(cmd)
  }
}
