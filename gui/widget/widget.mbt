// 自绘控件宿主：控件树 ↔ yoga-mbt 布局树的映射、绝对矩形折算、命中测试、
// 事件路由与绘制遍历。方案 §2 把这一层划给自绘宿主包（事件循环在 `shell`、
// 焦点栈在 `base`，渲染契约在 render，平台后端在 win），本层不认识任何平台句柄——输入事件由
// 上层（应用宿主）从 `win` 的原始事件翻译后投递进来。
//
// **坐标口径（本层唯一一处换算）**：yoga 给出的 `left/top` 是「相对父节点边框盒」
// 的偏移，`relayout` 之后一次遍历把它折算成窗口坐标的绝对矩形写回各控件；
// 命中测试与绘制都用绝对矩形，事件交给控件前再平移成控件本地坐标
// （本地 (0,0) = 该控件边框盒左上角）。绘制时逐层 `translate`，只有显式声明
// `overflow: Hidden` 的控件再加一道 `clip_rect`；绘制回调只写本地坐标。

///|
/// 光标形状编号（`Widget.cursor` 与 `Window::set_cursor` 共用同一套码）。
/// 全自绘栈没有原生控件，形状只能由宿主按悬停路径下发：取路径上**最深的那个
/// 非零请求**，所以包住一整组的 `cursor_group` 会自然回退生效。
pub const CURSOR_DEFAULT : Int32 = 0

///|
pub const CURSOR_HAND : Int32 = 1

///|
pub const CURSOR_TEXT : Int32 = 2

///|
pub const CURSOR_RESIZE_H : Int32 = 3

///|
pub const CURSOR_RESIZE_V : Int32 = 4

///|
/// 隐藏指针（播放器全屏自动藏指针用）：宿主分别映射 Win32 `SetCursor(NULL)` /
/// GTK `GDK_BLANK_CURSOR` / mac 空白 `NSCursor`。
pub const CURSOR_HIDDEN : Int32 = 5

///|
/// 张开的手：悬停在可拖拽的内容上（`drag_source` 用）。
pub const CURSOR_GRAB : Int32 = 6

///|
/// 握紧的拳：拖拽会话进行中（按下/开拖后；会话期间宿主统一用它）。
pub const CURSOR_GRABBING : Int32 = 7

///|
/// 禁止（🚫）：禁用态的可交互件悬停其上——「这里能点但现在不让点」。
/// 宿主分别映射 Win32 `IDC_NO` / GTK `not-allowed` / mac
/// `operationNotAllowedCursor`。
pub const CURSOR_NOT_ALLOWED : Int32 = 8

///|
pub(all) enum PointerKind {
  Down
  Up
  Move
  Leave
}

///|
/// 指针事件（窗口坐标；投递给控件时换算为本地坐标，`Leave` 保持窗口坐标）。
pub(all) struct PointerEvent {
  kind : PointerKind
  x : Double
  y : Double
  button : Int32
  mods : Int32
}

///|
/// 按键事件（`keysym` 为平台虚拟键码，修饰键位取 `base/keys.mbt` 的 MOD_*）。
pub(all) struct KeyEvent {
  press : Bool
  keysym : Int32
  mods : Int32
}

///|
/// 滚轮事件：`x/y` 为窗口坐标，`dx/dy` 为滚量。
pub(all) struct ScrollEvent {
  x : Double
  y : Double
  /// 横/纵滚量（刻度值：普通滚轮 ±1 档；触控板按平台精确档连续给）
  dx : Double
  dy : Double
  mods : Int32
}

///|
/// 自绘控件：一颗布局节点 + 绘制/事件回调 + 折算出的绝对矩形。
/// 字段全公开（`pub(all)`），组件层直接经 `node` 写样式，不在本层套一层转发。
pub(all) struct Widget {
  /// 实例编号（自增，从 1 起）：控件本体比较与注册表都靠它——
  /// Widget 带闭包字段，`==` 派生不出来。
  id : Int32
  node : @yoga.Node
  mut kids : Array[Widget]
  mut rect : Rect
  /// 上一次 collect_abs 全路径记下的：yoga 相对布局 (left, top, w, h) 与子树
  /// 变更版本号。-1/无效 = 首次或被隐藏清零过。两者都没变 = 整棵子树布局结果
  /// 原样（滚动位移的内容容器正是这种），整块按绝对位移平移 rect，不再逐节点
  /// 重访——子树版本判「子树内部没变」，布局值判「父级可用尺寸变化引发的
  /// 结果变化」，缺一不可。
  mut last_rel : (Double, Double, Double, Double)
  mut last_subtree_rev : Int32
  /// 视觉偏移 (dx, dy)：只挪绘制/命中用的矩形，不进 yoga 布局——滚动内容
  /// 容器的位移用这个，yoga 子树版本号不动，滚动帧的缓存全程有效（每帧
  /// 全树重排的大头正是「位移把整树缓存作废」）。矩形随 collect_abs 落地。
  mut visual_off : (Double, Double)
  mut visible : Bool
  /// 最近一次「真的被画到」的帧号（见 `paint_epoch`）：宿主每帧在绘制入口
  /// `bump_paint_epoch`，遍历经过本控件时写下当前帧号。子控件**没有指向父控件的
  /// 引用**（父子互指是引用环，本工具链断不掉），所以「我所在的整块被藏起来了吗」
  /// 只能靠这个读数回答：`is_painted()` 在本帧没被画过 = 被祖先隐藏或在视口外。
  /// 自转型组件（轮播、动图）据此停掉无效重绘。
  mut paint_epoch : Int32
  /// 绘制回调：入参是**已平移到本控件原点、已裁剪到本控件矩形**的绘制器，
  /// 以及本控件的绝对矩形（取宽高用；坐标请一律按本地写）。
  /// 绘制回调：第一个参数是控件本身（读 `hovered`/`pressed`/`rect` 等状态用），
  /// **不要再把控件句柄捕获进闭包**——控件持有回调、回调又持有控件就是引用环，
  /// 本工具链的计数式回收断不掉环，动态换树（bind_node 重挂）会稳定泄漏。
  mut on_draw : ((Widget, @render.Painter, Rect) -> Unit)?
  /// 布局回调（入参是控件自己）：`relayout` 落定矩形后调用，用来把「命中/登记
  /// 要用的几何」留在绘制之外刷新——条带快路径只重画新露的一条，没被画到的
  /// 控件也要有本帧坐标。回调里不要再捕获控件句柄（同 `on_draw` 的引用环约束）。
  mut on_layout : ((Widget) -> Unit)?
  /// W38 3D/GPU 渲染口子：控件声明 `on_render` 时，paint_walk 优先派发它并
  /// 传 RenderCtx；`on_draw` 作为 CPU 回退保留。当前 RenderCtx 恒为 Cpu 档，
  /// 等价于把 Painter 包一层；WebGPU 后端落地时 Gpu 档才填实际句柄。
  mut on_render : ((Widget, @render.RenderCtx, Rect) -> Unit)?
  /// 指针回调：首参是控件本身（要读 `rect` 判「松开是否在自己范围内」、
  /// 拖动边界等，都由参数拿，不要把控件句柄捕获进闭包——见 `on_draw` 注）
  mut on_pointer : ((Widget, PointerEvent) -> Bool)?
  /// W32 双击/三击回调：宿主在 `dispatch_on_path` 派发 Down 时喂控件自带的
  /// `ClickTracker`（400 ms/4 px 阈值），命中双击/三击档时调用对应回调。
  /// `on_pointer` 仍照收每次 Down/Up，两者共存不冲突。
  mut on_double_click : ((Widget, PointerEvent) -> Unit)?
  mut on_triple_click : ((Widget, PointerEvent) -> Unit)?
  /// 每控件独立的多击状态（宿主维护，控件读写无必要）
  mut tracker : ClickTracker
  /// W32 键多击：同一个键在 60–400ms 内再按下（且该控件持有焦点）时回调。
  /// 自动重复（typically 25–40ms）不计入；带修饰键需 mods 完全一致。
  mut on_key_double : ((Widget, KeyEvent) -> Unit)?
  mut on_key_triple : ((Widget, KeyEvent) -> Unit)?
  mut key_tracker : KeyTracker
  mut on_key : ((KeyEvent) -> Bool)?
  /// 抬起事件的**声明制**回调：路由对 key-up 一律只投给这条（焦点链最深优先），
  /// `on_key` 与按键兜底通道永不收抬起——前者（编辑内核）不区分按下/抬起，
  /// 放行等于「松手再插一个字符」（实测 Tab 抬起插成 '\t'）；后者按按下语义
  /// 写，放行等于一次按键触发两次。要「按住…松手停」形态的组件挂这条。
  mut on_key_release : ((KeyEvent) -> Bool)?
  mut on_scroll : ((ScrollEvent) -> Bool)?
  /// 交互态（悬停 / 按下）：**由宿主按命中与捕获统一维护**，控件只在
  /// `on_draw` 里读，不必自己处理 enter/leave（见 `set_hover`/`set_press`）
  mut hovered : Bool
  mut pressed : Bool
  /// 键盘焦点标志：同样由宿主维护（焦点栈里只有 focus_id，控件画高亮时
  /// 要知道「那个 id 是不是我」），组件不必自己去问焦点栈
  mut focused : Bool
  /// 焦点环可见标志（`:focus-visible` 语义）：focused 且最近一次输入来自
  /// 键盘——鼠标点击选中的控件不再画焦点环，键盘 Tab 导航仍看得见焦点。
  /// 装饰性焦点环（按钮/菜单/分段/勾选等）画这个标志；编辑态光标与输入框
  /// 描边是功能显示，仍画 focused
  mut focus_visible : Bool
  /// 悬停状态变化回调（入参是本控件与新的悬停值）：给「要按悬停起停定时器」的
  /// 组件用（悬浮提示）。宿主只在悬停归属变化时调用，且父链上的控件同样算悬停
  /// （与 CSS `:hover` 同义），所以包住别人的组件也能收到——不必依赖子控件把
  /// 移动事件冒泡上来（子控件可能自己消费掉移动）。
  mut on_hover_change : ((Widget, Bool) -> Unit)?
  /// 焦点得失回调（入参是本控件与新的聚焦值）：给「失焦即提交」的编辑类控件用
  /// （数字框、可编辑下拉）。触发口径与 `on_hover_change` 同一条——宿主每帧同步
  /// `focused` 时只在真正翻转的那一下调用。
  mut on_focus_change : ((Widget, Bool) -> Unit)?
  /// 输入法提交文本到达本控件（宿主按焦点 id 路由）；返回是否消费。
  mut on_commit : ((String) -> Bool)?
  /// 组合串更新（文本 + 串内字节光标）；宿主每拍投给焦点控件。
  mut on_preedit : ((String, Int32) -> Unit)?
  /// 输入法需要的上下文（已提交文本 + 字节光标）；给 None 表示本控件不吃
  /// 输入法，宿主于是本轮不喂 surrounding、也不取 commit。
  mut im_context : (() -> (String, Int32)?)?
  /// 插入符矩形（窗口坐标），候选窗据此定位。
  mut im_cursor : ((Widget) -> Rect?)?
  /// 焦点栈里的 id（0 = 不参与键盘焦点）
  mut focus_id : Int32
  /// 「点它不让位」：宿主点击让位（blur）语义会跳过命中链上带这个标记的区域。
  /// 给复合控件的附属小件用（步进器的 +/- 格）：点它只是操作，不抢输入格的焦点。
  mut keep_focus_on_click : Bool
  /// 「Tab 是我的输入」：宿主默认把 Tab/Shift+Tab 吃掉驱动焦点栈；焦点控件
  /// 声明这个标记后，**无修饰 Tab** 放行给焦点链（代码编辑器的缩进就是输入）。
  /// Shift+Tab 仍由宿主消费（焦点环），编辑器的反缩进日后再接。
  mut wants_tab : Bool
  /// 子树圆角裁切：绘制完自己与子件后，把本控件矩形四角、`style_clip_radius`
  /// 半径圆角外的像素补回父层原值（绘制收尾的补角 pass，逐角读回外侧紧邻像素作
  /// 底色）。子件会通铺方底时用这道，免得方角内容啃掉容器圆角。
  mut clip_rounded : Bool
  /// 配合 `clip_rounded` 的半径（绘制期现取，随圆角令牌与样式槽）。
  mut style_clip_radius : Double
  /// 光标形状请求（0 = 不请求，用默认箭头；1 手型 / 2 文本 I 形 / 3 横向调整 /
  /// 4 纵向调整）。全自绘栈没有原生控件，形状由宿主按命中路径下发：取悬停路径上
  /// **最深的那个非零请求**，所以包住一整组的 `cursor_group` 会自然回退生效。
  mut cursor : Int32
  /// 动态光标请求：给 Some 时**优先于 `cursor`**，且每次命中查询现算——`cursor`
  /// 是建树时定死的一次性值，禁用态这类会随单元变化的请求要用它。入参是控件本身，
  /// 同 `on_draw` 注：不要把控件句柄捕获进闭包（引用环）。返回 0 表示本控件不请求，
  /// 查询继续往祖先走（`cursor_group` 的组请求仍然生效）。
  mut cursor_fn : ((Widget) -> Int32)?
  /// 拖源载荷（W21c）：给 Some 即「本控件可拖出」，按下拖过阈值后调它取数据；
  /// 给 None（返回 None 同理）表示这一拖不成立。
  mut drag_payload : (() -> DragData?)?
  /// 投放回调（W21c）：拖拽松手且本控件是**最深命中者**时调用，返回是否接受。
  /// 悬停高亮不靠回调：绘制方读 `@widget.drag_hover() == self.id` 自判（见 drag.mbt）。
  mut on_drop : ((DragData, Double, Double) -> Bool)?
  /// 悬停期的「收不收」查询（W23a 系统级拖入用）：系统要在拖拽**过程中**就知道
  /// 落点接不接这份数据（决定光标），而 `on_drop` 一调就真投了，所以查询另开一条。
  /// 没装时按「是投放目标就收」处理。
  mut drag_accept : ((DragData) -> Bool)?
  /// 丢弃回调：本控件被 `clear_children` / `remove_child` 摘下时调用（含整棵
  /// 子树被丢弃时对每个装了回调的控件各调一次）。给持进程级资源（播放引擎、
  /// 定时器链、系统句柄）的组件用——组件把引擎藏在闭包里，外层换树拿不到，
  /// 没有这个口就没人能停它（换载后旧视频的音频继续解码播放就是这么来的）。
  /// 回调里做同步清理（停引擎/终止定时器），不重入树操作。
  mut on_discard : ((Widget) -> Unit)?
  /// resolved `Style` 本体不进 widget（widget 依赖 style 会与 style 依赖 widget 成环）：由 `@style` 包的
  /// 进程级侧表按控件 id 持有，绘制期 `@style.resolved(self)` 读取。
  /// 绘制层序键（resolved `z_index` 的落点，design.md §5 P1）：`@style.apply`
  /// 写入，绘制遍历按它**稳定重排** kids（同值保持数组序，尾赢），默认 0.0。
  mut z_index_paint : Double
  /// 整层透明度（resolved `Style.opacity` 的落点，design.md §5 P4）：绘制遍历
  /// 进本控件时把「祖先累乘 × 自身」塞进 Painter 的 `global_alpha`，默认 1.0。
  mut alpha_paint : Double
  /// 语义名（测试定位与将来无障碍共用的一对字段之一）：默认空串；
  /// `Node::named` 包装器写。定位面。
  mut name : String
  /// 可见文本面：动态文本绑定（bind/relabel）与静态文本构造写，
  /// `@uitest.text()` 读它。与 name 分开——显式语义名不该被文本覆盖。
  mut label : String
  /// 控件类名（如 "button"）：组件构造时写，测试断言与将来无障碍共用。
  mut role : String
  /// 组件类型名：与 .mng 模板标签统一（kebab-case，如 "ui-input" /
  /// "ui-table"），无模板标签的控件同风格补 `ui-` 前缀。组件构造时自带，
  /// inspector 树与 dump 的类型列。开放字符串，与读屏封闭枚举 `role`
  /// 独立演化——role 管读屏语义，kind 管组件身份。
  mut kind : String
  /// 模板组件标记：mngkit 在模板标签调用点经 `Node::with_comp` 注入标签原文
  /// （内置与自定义组件都注入）。非空 = 这个控件由模板里写出的标签产出；
  /// 检查器组件视图（每个标签一行）与读屏组件组节点认它。纯 MoonBit
  /// 应用全程为空，检查器树保持全显。
  mut comp : String
  /// 命中穿透：true 时本控件**及其子树**照常绘制但不参与命中测试与指针
  /// 路由——给盖在内容上方的纯展示覆盖层用（inspector 高亮框），不挡
  /// 下层控件收事件。
  mut hit_pass_through : Bool
  /// 悬停透明：true 时**自身**不接悬停归属，但子件照常接、点击也照常派发。
  /// 给铺满整窗的浮层图层用——图层要收「点外收起」的那一击，但指针在锚点
  /// 上微动不该被它抢走悬停（否则开关提示/下拉会反复闪）。与
  /// `hit_pass_through` 的差别是后者连子件与点击一起让掉。
  mut hover_transparent : Bool
  /// 绘制前样式同步钩子：在**裁切决策之前**调用，组件在这里按本帧样式
  /// 声明「要不要按圆角裁、半径多少」。此前组件把这套写进 `on_draw`，而
  /// `paint_at` 在调用 `on_draw` **之前**就要决定裁不裁——首帧永远读到旧值，
  /// 自绘内容（输入框清空底色这类）就一直压着圆角。
  mut on_pre_paint : ((Widget) -> Unit)?
  /// 混合模式（样式 `blend_mode` 落点，apply 写入）：本控件自绘与子树画在
  /// 其下内容之上时的混合算子，画完恢复 Normal。
  mut blend_paint : @render.BlendMode
  /// 内容裁切（样式 `overflow` 落点）：默认 false 不裁（web overflow:visible
  /// 口径）；true 裁到控件矩形，子件与绘制期变换的溢出都吃这道裁。
  mut clip_content : Bool
  /// 绘制期变换（样式 transform 族落点，apply 写入）：绕控件**中心**的平移/
  /// 缩放/旋转，绘制遍历包 save/restore 套进 Painter CTM，不参与布局与命中
  /// （命中矩形仍是布局矩形——缩小会产生视觉在命中区外的边，已知边界）。
  /// 旋转单位度；scale 恒等 1.0。
  mut tr_tx : Double
  mut tr_ty : Double
  mut tr_sx : Double
  mut tr_sy : Double
  mut tr_rot : Double
  /// 样式落过的变换槽位图（bit0 tx / bit1 ty / bit2 sx / bit3 sy / bit4 rot /
  /// bit5 blur）：绘制期槽刷新回落时只回这些位的恒等值——handle 直设槽的
  /// 惯例不受样式刷新影响。由 `@style` 写。
  mut tr_style_mask : Int32
  /// 背景模糊半径（样式 `backdrop_blur` 落点）：进本控件先把已画内容的自身
  /// 区域就地糊掉再画自己——毛玻璃。0 = 关。
  mut backdrop_blur_paint : Double
  /// 背景模糊的圆角（样式 `border_radius` 落点）：blur 只作用于圆角内——
  /// 弧外像素恢复已画原值（下层不被糊晕）。0 = 方矩形糊。
  mut backdrop_round_paint : Double
  /// 本控件的绘制是否随 `hovered` / `pressed` / `focused` 变化（样式带状态桶即为真，
  /// 由 `@style.apply` 写入）。宿主据此决定悬停变化的标脏范围。
  mut paints_state : Bool
  /// 语义启用态（三平台读屏都要报）：禁用判定在组件闭包里、桥拿不到，所以进字段，
  /// 由组件在构造与禁用开关变化处写。缺省可用。
  mut enabled : Bool
  /// 语义状态与值：回调首参是控件本身（不把控件捕进闭包），返回
  /// (状态串, 值串)（如 ("checked", "") / ("已选", "50%")），None = 没有语义值。
  mut a11y_state : ((Widget) -> (String, String)?)?
  /// 语义文本内容（读屏朗读的正文）：与 `label` 的区别是它可以现算
  /// （富文本段、代码块这类不在 `label` 里的文本）。None = 回落 `label`。
  mut a11y_text : ((Widget) -> String?)?
  /// 来源类名（样式 `class_names` 的落点，`@style.apply` 写入）：web 端 DOM
  /// 映射按它打真 class，native 端不消费；空串 = 未挂命名类。
  mut class_names : String
  /// 图标槽（web 端语义交互槽）：icon 组件构造时写图标序号与盒子边长，
  /// DOM 映射据此产 `<use>` 引用；native 端不消费。-1 = 非图标控件。
  mut icon_kind : Int32
  mut icon_size : Double
  /// 表单槽（web 端语义交互槽）：表单件构造时写值读写面与原生形态，
  /// DOM 映射据此产原生控件并把用户输入经同一条 Store 通道写回；
  /// native 端不消费。None = 非表单控件。
  mut form : FormSpec?
  /// 视口自绘的固定墨迹宽度（逻辑像素）：滚动视口四周那圈描边不随内容滚动，
  /// 条带快路径按它把边框行纳入重画范围，否则平移会把边框行搬进视口内部留成
  /// 横纹。滚动组件建壳时按描边宽度写入，0 = 无视口自绘墨迹。
  mut strip_ink : Double
}

///|
let widget_next_id : Ref[Int32] = Ref(0)

///|
pub fn Widget::new() -> Widget {
  widget_next_id.val = widget_next_id.val + 1
  {
    id: widget_next_id.val,
    node: @yoga.Node::new(),
    kids: [],
    rect: { x: 0.0, y: 0.0, w: 0.0, h: 0.0, },
    last_rel: (-1.0, -1.0, -1.0, -1.0),
    last_subtree_rev: -1,
    visual_off: (0.0, 0.0),
    visible: true,
    paint_epoch: 0,
    on_draw: None,
    on_layout: None,
    on_render: None,
    on_pointer: None,
    on_double_click: None,
    on_triple_click: None,
    tracker: ClickTracker::new(),
    on_key_double: None,
    on_key_triple: None,
    key_tracker: KeyTracker::new(),
    on_key: None,
    on_key_release: None,
    on_scroll: None,
    hovered: false,
    pressed: false,
    focused: false,
    focus_visible: false,
    on_hover_change: None,
    on_focus_change: None,
    on_commit: None,
    on_preedit: None,
    im_context: None,
    im_cursor: None,
    focus_id: 0,
    keep_focus_on_click: false,
    wants_tab: false,
    clip_rounded: false,
    style_clip_radius: 0.0,
    cursor: 0,
    cursor_fn: None,
    drag_payload: None,
    on_drop: None,
    drag_accept: None,
    on_discard: None,
    z_index_paint: 0.0,
    alpha_paint: 1.0,
    name: "",
    label: "",
    role: "",
    kind: "",
    comp: "",
    hit_pass_through: false,
    hover_transparent: false,
    on_pre_paint: None,
    blend_paint: Normal,
    clip_content: false,
    tr_tx: 0.0,
    tr_ty: 0.0,
    tr_sx: 1.0,
    tr_sy: 1.0,
    tr_rot: 0.0,
    tr_style_mask: 0,
    backdrop_blur_paint: 0.0,
    backdrop_round_paint: 0.0,
    paints_state: false,
    enabled: true,
    a11y_state: None,
    a11y_text: None,
    class_names: "",
    icon_kind: -1,
    icon_size: 0.0,
    form: None,
    strip_ink: 0.0,
  }
}

///|
/// 绘制轮次（进程级）：宿主每帧在绘制入口 `bump_paint_epoch` 一次，遍历经过的控件
/// 把当时的轮次记进 `Widget.paint_epoch`。无头测试自己派帧时也要手动 bump 才算一帧。
let paint_epoch_ref : Ref[Int32] = Ref(0)

///|
pub fn bump_paint_epoch() -> Int32 {
  paint_epoch_ref.val = paint_epoch_ref.val + 1
  paint_epoch_ref.val
}

///|
/// 当前绘制轮次。
pub fn paint_epoch() -> Int32 {
  paint_epoch_ref.val
}

///|
/// 本控件在**当前这一帧**被画过吗（被祖先隐藏、被视口剔除、或还没画到 → false）。
pub fn Widget::is_painted(self : Widget) -> Bool {
  self.paint_epoch == paint_epoch_ref.val
}

///|
/// 摘表前几何复核：自给定根控件往下找本控件，路径上每一块都可见、且都与
/// 根矩形相交才算通过。给中央动画登记表（`ui/anim_clock.mbt`）的摘表判定用：
/// 局部重绘轮的当前裁剪是脏区不是全窗，视口内但不在脏区的控件这一帧没被
/// 画到，只看 `is_painted` 会把在播的动画误摘成死锁；复核仍通过的留在表里。
/// 复核不过的照摘——真离屏、被祖先藏、离树都不通过，表空即停的空闲零唤醒
/// 收益不受影响。
/// 视口取根控件矩形：宿主每帧把根布局成窗口内容尺寸，复核时读到的就是
/// 最近一帧的全窗范围。
pub fn Widget::still_on_screen(self : Widget, root : Widget?) -> Bool {
  match root {
    None => false
    Some(r) => screen_walk(r, self.id, r.rect)
  }
}

///|
/// `still_on_screen` 的遍历体：与绘制遍历的视口剔除同一口径——
/// 不可见或整块落在视口外的控件不再往下走，带变换的控件取变换外接矩形
/// 判交，旋转/缩放的内容越出布局矩形时不误判离屏。
fn screen_walk(w : Widget, target : Int32, vp : Rect) -> Bool {
  if !w.visible {
    return false
  }
  let r = w.transform_expanded_rect(w.rect)
  if r.x + r.w <= vp.x ||
    r.x >= vp.x + vp.w ||
    r.y + r.h <= vp.y ||
    r.y >= vp.y + vp.h {
    return false
  }
  if w.id == target {
    return true
  }
  for k in w.kids {
    if screen_walk(k, target, vp) {
      return true
    }
  }
  false
}

///|
/// 子控件挂载钩子（进程级，默认空操作）：`append_child` / `insert_child` 挂上
/// 子控件后回调 (parent, child)。用途同丢弃钩子——按控件 id 持有的侧表（样式
/// 继承基线）在挂载时往下推一层。widget 不认识装钩子的是谁。
let widget_mount_hook : Ref[(Widget, Widget) -> Unit] = Ref(fn(
  _p : Widget,
  _c : Widget,
) -> Unit {
  ()
})

///|
pub fn set_widget_mount_hook(f : (Widget, Widget) -> Unit) -> Unit {
  widget_mount_hook.val = f
}

///|
fn fire_mount_hook(parent : Widget, child : Widget) -> Unit {
  (widget_mount_hook.val)(parent, child)
}

///|
/// 追加子控件（同步进布局树）。
pub fn Widget::append_child(self : Widget, child : Widget) -> Unit {
  self.kids.push(child)
  self.node.append_child(child.node)
  fire_mount_hook(self, child)
}

///|
/// 控件丢弃钩子（进程级，默认空操作）：`clear_children` / `remove_child` 把被丢下的
/// 整棵子树的控件 id 逐只报出去。用途只有一个——**按控件 id 持有的进程级附属表**
/// （样式的 resolved 侧表）跟着清账；动态换树（`bind_node` 重挂、`for_list` 删行、
/// 虚拟列表重挂窗口、浮层收起）每换一代就多留一份残账，不清就是进程级泄漏。
/// 附属表的持有方自己装钩子（style 依赖 widget，方向合规），widget 不认识装钩子的是谁。
/// **挪位不要走这两条**：`move_child` 才是挪，摘下来就是丢弃。
let widget_discard_hook : Ref[(Int32) -> Unit] = Ref(fn(_id : Int32) -> Unit {
  ()
})

///|
pub fn set_widget_discard_hook(f : (Int32) -> Unit) -> Unit {
  widget_discard_hook.val = f
}

///|
/// 递归报出一棵子树的控件 id（含根本身）；装了 `on_discard` 的控件逐只触发
/// （在进程级 hook 之后——hook 是侧表清账，组件回调是真正的资源停摆）。
fn report_discard(w : Widget) -> Unit {
  let h = widget_discard_hook.val
  h(w.id)
  match w.on_discard {
    Some(f) => f(w)
    None => ()
  }
  let kids = w.kids
  for i = 0; i < kids.length(); i = i + 1 {
    report_discard(kids[i])
  }
}

///|
/// 移除全部子控件并重建布局树的子节点表（本层不做增量 remove，
/// 控件重建走「清空 + 按新顺序追加」，与声明式层的整树重挂载一致）。
/// 被清掉的每一棵子树都过一遍丢弃钩子。
pub fn Widget::clear_children(self : Widget) -> Unit {
  let kids = self.kids
  for i = 0; i < kids.length(); i = i + 1 {
    report_discard(kids[i])
  }
  self.kids.clear()
  self.node.clear_children()
}

///|
/// 在 `index` 处插入子控件（布局树同位插入，越界按首/尾钳制）。
/// 声明式层的就地重挂必须走这个而不是「清空再追加」——兄弟项的排布
/// 顺序与坐标才不会被换掉的那一项影响。
pub fn Widget::insert_child(
  self : Widget,
  index : Int32,
  child : Widget,
) -> Unit {
  let n = self.kids.length()
  let at = if index < 0 { 0 } else if index > n { n } else { index }
  self.kids.insert(at, child)
  fire_mount_hook(self, child)
  self.node.insert_child(at, child.node)
}

///|
/// 摘除一个子控件（按控件身份找位置）。不是本控件的直接子项返回 false。
pub fn Widget::remove_child(self : Widget, child : Widget) -> Bool {
  let mut i = 0
  let mut found = -1
  for k in self.kids {
    if k.id == child.id {
      found = i
    }
    i = i + 1
  }
  if found < 0 {
    return false
  }
  let _ = self.kids.remove(found)
  let _ = self.node.remove_child_at(found)
  report_discard(child)
  true
}

///|
/// 直接子控件的位置（按控件身份找）；不是本控件的子项给 -1。
pub fn Widget::index_of(self : Widget, child : Widget) -> Int32 {
  let mut i = 0
  for k in self.kids {
    if k.id == child.id {
      return i
    }
    i = i + 1
  }
  -1
}

///|
/// 把第 `from` 个子控件挪到第 `to` 位（两端都越界即钳制）。
/// 声明式层的原位重挂用它：新一代先挂到尾部，再挪回旧一代原先的位置。
pub fn Widget::move_child(self : Widget, from : Int32, to : Int32) -> Unit {
  let n = self.kids.length()
  if n == 0 {
    return ()
  }
  let f = if from < 0 { 0 } else if from >= n { n - 1 } else { from }
  let t = if to < 0 { 0 } else if to >= n { n - 1 } else { to }
  if f == t {
    return ()
  }
  let moved = self.kids.remove(f)
  self.kids.insert(t, moved)
  let _ = self.node.remove_child_at(f)
  self.node.insert_child(t, moved.node)
}

///|
/// 子控件快照。
pub fn Widget::children(self : Widget) -> Array[Widget] {
  self.kids.copy()
}

///|
/// 显隐：与布局节点的 `Display` 同步——隐藏即不测量、不占位、不绘制、不命中
/// （`display:none` 的清零重显语义由布局引擎的语料用例守着）。
pub fn Widget::set_visible(self : Widget, v : Bool) -> Unit {
  self.visible = v
  self.node.set_display(if v { @yoga.Flex } else { @yoga.None })
}

///|
/// 设定固定宽高（border-box 语义，含自身 padding/border，与布局层口径一致）。
pub fn Widget::set_size(self : Widget, w : Double, h : Double) -> Unit {
  self.node.set_width(@yoga.fixed(w))
  self.node.set_height(@yoga.fixed(h))
}

///|
/// 排布整棵树并把绝对矩形折算回各控件；`avail_w/avail_h` 为可用空间，
/// 根控件落在窗口原点。
pub fn Widget::relayout(
  self : Widget,
  avail_w : Double,
  avail_h : Double,
) -> Unit {
  self.relayout_at(0.0, 0.0, avail_w, avail_h)
}

///|
/// 视觉偏移变更标记：偏移不在 yoga 子树版本号里，祖先的平移快路径看不见
/// 它——置进程级标记让当帧 collect_abs 退化全路径一次（随后帧恢复平移）。
/// 收口在 relayout_at：collect 全程保持真、末尾清掉。
let g_vis_dirty : Ref[Bool] = Ref(false)

///|
/// 设视觉偏移（只挪矩形不进布局）：滚动内容容器的位移专用。下一帧
/// `relayout` 落地——collect_abs 把偏移加进 rect；置脏由滚动链的
/// `scroll_repaint` 负责。偏移不进 yoga，子树缓存全程有效，滚动帧不再为
/// 位移付全树重排；collect_abs 当帧走一次全路径重落地。
pub fn Widget::set_visual_offset(
  self : Widget,
  dx : Double,
  dy : Double,
) -> Unit {
  if dx != self.visual_off.0 || dy != self.visual_off.1 {
    self.visual_off = (dx, dy)
    g_vis_dirty.val = true
  }
}

///|
/// 同上，但把根控件摆到窗口坐标 (ox, oy)——宿主嵌在窗口某块区域里时用这条。
pub fn Widget::relayout_at(
  self : Widget,
  ox : Double,
  oy : Double,
  avail_w : Double,
  avail_h : Double,
) -> Unit {
  @base.prof_note_relayout()
  @yoga.calculate_layout(self.node, Some(avail_w), Some(avail_h))
  // 视觉偏移当帧强制全路径重落地（g_vis_dirty 全程保持真），collect 完清掉——
  // 下一帧子树无变更即恢复平移快路径
  self.collect_abs(ox, oy)
  g_vis_dirty.val = false
}

///|
fn Widget::collect_abs(self : Widget, ox : Double, oy : Double) -> Unit {
  if !self.visible {
    // 隐藏的整棵子树一起清零：布局引擎遇到 display:none 就不再往下递归，
    // 后代留着上一轮的旧数值——不清就会拿陈旧矩形去命中/绘制
    zero_rect_subtree(self, ox, oy)
    return ()
  }
  let l = self.node.layout()
  let q = self.visual_off
  let ax = ox + l.left + q.0
  let ay = oy + l.top + q.1
  let sr = self.node.subtree_rev()
  if !g_vis_dirty.val &&
    sr == self.last_subtree_rev &&
    l.left + q.0 == self.last_rel.0 &&
    l.top + q.1 == self.last_rel.1 &&
    l.width == self.last_rel.2 &&
    l.height == self.last_rel.3 {
    // 本节点布局结果与整棵子树内部都没变（滚动帧的内容位移正是这种）：
    // 子树绝对坐标只是平移 (dax, day)，按增量挪 rect，不再逐节点重访。
    // on_layout 照常回放——条带快路径下被平移但没重画的控件也要有本帧坐标
    let dax = ax - self.rect.x
    let day = ay - self.rect.y
    shift_subtree(self, dax, day)
    return ()
  }
  self.last_subtree_rev = sr
  self.last_rel = (l.left + q.0, l.top + q.1, l.width, l.height)
  self.rect = { x: ax, y: ay, w: l.width, h: l.height, }
  match self.on_layout {
    Some(f) => f(self)
    None => ()
  }
  for k in self.kids {
    k.collect_abs(ax, ay)
  }
}

///|
/// 增量平移：子树内相对布局全部未变，每个节点 rect 加同一位移；on_layout
/// 每节点照常调用（回调语义与全路径一致）。
fn shift_subtree(w : Widget, dx : Double, dy : Double) -> Unit {
  w.rect = { x: w.rect.x + dx, y: w.rect.y + dy, w: w.rect.w, h: w.rect.h, }
  match w.on_layout {
    Some(f) => f(w)
    None => ()
  }
  for k in w.kids {
    shift_subtree(k, dx, dy)
  }
}

///|
fn zero_rect_subtree(w : Widget, x : Double, y : Double) -> Unit {
  w.rect = { x, y, w: 0.0, h: 0.0, }
  // 相对布局缓存一并作废：清零过的子树重显时若仍走平移快路径，位移会拿
  // 「真实位置 − 0」当 delta，而各后代需要的 delta 各不相同——强制全路径
  w.last_rel = (-1.0, -1.0, -1.0, -1.0)
  w.last_subtree_rev = -1
  for k in w.kids {
    zero_rect_subtree(k, x, y)
  }
}

///|
/// 命中测试：返回最深、同层里最靠后（后画在上）的可见控件；无命中给 None。
pub fn Widget::hit_test(self : Widget, px : Double, py : Double) -> Widget? {
  if !self.visible || !self.rect.contains(px, py) {
    return None
  }
  if self.hit_pass_through {
    return None
  }
  let mut i = self.kids.length()
  while i > 0 {
    i = i - 1
    match self.kids[i].hit_test(px, py) {
      Some(w) => return Some(w)
      None => ()
    }
  }
  Some(self)
}

///|
/// 悬停归属命中：与 `hit_test` 同一趟遍历，但**自身声明 `hover_transparent`
/// 的控件不认领**（子件照认）——铺满整窗的浮层图层靠这条把悬停让回下面的
/// 页面控件，同时点击仍走 `hit_test` 照常收到「点外收起」的那一击。
/// 两个入口分开的理由：同一份几何在「谁作为点击目标」与「谁作为悬停目标」
/// 上语义不同，合成一个函数就只能二选一。
pub fn Widget::hover_hit_test(
  self : Widget,
  px : Double,
  py : Double,
) -> Widget? {
  if !self.visible || !self.rect.contains(px, py) {
    return None
  }
  if self.hit_pass_through {
    return None
  }
  let mut i = self.kids.length()
  while i > 0 {
    i = i - 1
    match self.kids[i].hover_hit_test(px, py) {
      Some(w) => return Some(w)
      None => ()
    }
  }
  if self.hover_transparent {
    return None
  }
  Some(self)
}

// ---- 事件路由 ----
// 传播规则：从命中控件起沿祖先链向上，第一个返回 true 的处理器消费掉事件
// （返回 false 继续上传）。
// 滚动要冒泡到滚动容器、按下要冒泡到卡片/按钮的包裹层都靠它。
// 本地化：交给处理器前把窗口坐标平移为该控件的本地坐标。

///|
/// 命中路径：自根控件到命中控件（含两端）；未命中给空表。
pub fn Widget::hit_path(
  self : Widget,
  px : Double,
  py : Double,
) -> Array[Widget] {
  path_to(self, px, py)
}

///|
fn path_to(w : Widget, px : Double, py : Double) -> Array[Widget] {
  if !w.visible || !w.rect.contains(px, py) {
    return []
  }
  // 命中穿透层：整棵子树不参与指针路由（覆盖层不挡下层收事件）
  if w.hit_pass_through {
    return []
  }
  let mut i = w.kids.length()
  while i > 0 {
    i = i - 1
    let sub = path_to(w.kids[i], px, py)
    if sub.length() > 0 {
      let out : Array[Widget] = [w]
      for k in sub {
        out.push(k)
      }
      return out
    }
  }
  [w]
}

///|
/// 自根到指定控件 id 的路径（含两端）；控件隐藏或不在树里给空表。
fn path_to_widget(w : Widget, id : Int32, acc : Array[Widget]) -> Array[Widget] {
  if !w.visible {
    return []
  }
  let here : Array[Widget] = acc.copy()
  here.push(w)
  if w.id == id {
    return here
  }
  for k in w.kids {
    let sub = path_to_widget(k, id, here)
    if sub.length() > 0 {
      return sub
    }
  }
  []
}

///|
/// 命中链上最近的可聚焦控件 id（从命中控件沿祖先链向上，第一个声明了
/// `focus_id` 的算），整条链都没有则 None。宿主在按钮按下时用它把键盘
/// 焦点交给控件——与 Web 同源（点表单控件即聚焦它），控件不必自己改焦点栈。
pub fn Widget::focusable_at(self : Widget, x : Double, y : Double) -> Int32? {
  let path = self.hit_path(x, y)
  let mut i = path.length()
  while i > 0 {
    i = i - 1
    let id = path[i].focus_id
    if id != 0 {
      return Some(id)
    }
  }
  None
}

///|
/// 命中链上（含祖先）是否有「点它不让位」的控件——宿主让位（blur）前查这道。
pub fn Widget::keep_focus_at(self : Widget, x : Double, y : Double) -> Bool {
  self.hit_path(x, y).exists(w => w.keep_focus_on_click)
}

///|
/// 按树序收集在树且未被隐藏的可聚焦控件号（深度优先、子项按挂载次序，
/// 同号去重，`focus_id` 为 0 或负数的不算）。宿主用它把焦点栈对齐控件树，
/// 所以「声明 `focus_id`」就是「可聚焦、可 Tab 到」，调用方不必自己注册；
/// 被藏起来的整块（隐藏页、收起的浮层）自然不在 Tab 次序里。
pub fn Widget::focus_ids(self : Widget) -> Array[Int32] {
  let acc : Array[Int32] = []
  collect_focus_ids(self, acc)
  acc
}

///|
fn collect_focus_ids(w : Widget, acc : Array[Int32]) -> Unit {
  if !w.visible {
    return ()
  }
  let id = w.focus_id
  if id > 0 {
    let mut dup = false
    for v in acc {
      if v == id {
        dup = true
      }
    }
    if !dup {
      acc.push(id)
    }
  }
  for k in w.kids {
    collect_focus_ids(k, acc)
  }
}

///|
/// 沿给定路径投递指针事件：从最深往上，第一个返回 true 的处理器消费掉；
/// 交给处理器前把窗口坐标平移为该控件的本地坐标。
fn dispatch_on_path(path : Array[Widget], ev : PointerEvent) -> Bool {
  // 右键（button 3）**祖先优先**：上下文菜单是容器级能力，包在内层控件外面的
  // 包装层要能先拿到它——否则包住按钮时，按钮先把按下吃掉（本仓按钮的 Down 不分
  // 按键一律消费），上下文菜单永远弹不出来。其余按键维持「最深优先」。
  let ancestor_first = ev.button == 3
  let mut i = if ancestor_first { 0 } else { path.length() }
  let mut handled = false
  while !handled {
    if ancestor_first {
      if i >= path.length() {
        break
      }
    } else {
      if i <= 0 {
        break
      }
      i = i - 1
    }
    let w = path[i]
    let at_local = {
      kind: ev.kind,
      x: ev.x - w.rect.x,
      y: ev.y - w.rect.y,
      button: ev.button,
      mods: ev.mods,
    }
    // W32 多击检测：**只在最深命中档**喂 tracker 与触发回调——避免每层祖先
    // 都收到重复的 double_click。最深档对普通键是 path 末项，对右键（祖先
    // 优先）是 path 首项。与 on_pointer 并存，两者语义不冲突。
    let is_deepest = if ancestor_first {
      i == 0
    } else {
      i == path.length() - 1
    }
    let is_down = match ev.kind {
      PointerKind::Down => true
      _ => false
    }
    if is_down && is_deepest {
      let _ = w.tracker.feed_down(at_local.x, at_local.y)
      if w.tracker.is_double() {
        match w.on_double_click {
          Some(f) => f(w, at_local)
          None => ()
        }
      } else if w.tracker.is_triple() {
        match w.on_triple_click {
          Some(f) => f(w, at_local)
          None => ()
        }
      }
    }
    match w.on_pointer {
      Some(f) => handled = f(w, at_local)
      None => ()
    }
    // 祖先优先是**先取后进**：这里自增，正好在路径末项之后退出循环
    // （早先写成取下标前自增——路径只有一项时 path[1] 直接越界，实测右键点击
    // 必崩：PanicError at dispatch_on_path）
    if ancestor_first {
      i = i + 1
    }
  }
  handled
}

///|
/// 指针事件路由（按坐标命中）。
pub fn Widget::dispatch_pointer(self : Widget, ev : PointerEvent) -> Bool {
  dispatch_on_path(self.hit_path(ev.x, ev.y), ev)
}

///|
/// 沿「指定控件到根」的路径投递指针事件（传播规则同坐标命中）。
/// 用于按下后的捕获期：拖动与松手要交给**被按下**的那个控件，而不是当前
/// 坐标底下的控件——否则指针一离开控件就收不到 Up，按下态卡死、拖选也做不了
/// （与 Web 的 setPointerCapture 同义）。
pub fn Widget::dispatch_pointer_to(
  self : Widget,
  widget_id : Int32,
  ev : PointerEvent,
) -> Bool {
  dispatch_on_path(path_to_widget(self, widget_id, []), ev)
}

///|
/// 本控件**自己**的光标请求（0 = 不请求）：`cursor_fn` 存在时以它现算的结果为准，
/// 否则取静态 `cursor`。
pub fn Widget::cursor_request(self : Widget) -> Int32 {
  match self.cursor_fn {
    Some(f) => f(self)
    None => self.cursor
  }
}

///|
/// 命中路径上「最深的一个非零光标请求」；无人请求时返回 0（默认箭头）。
/// 控件带 `cursor_fn` 时以它现算的结果为准（禁用态等动态请求）。
pub fn Widget::cursor_at(self : Widget, x : Double, y : Double) -> Int32 {
  let path = self.hit_path(x, y)
  let mut i = path.length()
  while i > 0 {
    i = i - 1
    let k = path[i].cursor_request()
    if k != 0 {
      return k
    }
  }
  0
}

///|
/// 按控件身份找控件（不在树里给 None）。
pub fn Widget::by_id(self : Widget, id : Int32) -> Widget? {
  match path_to_widget(self, id, []) {
    [] => None
    path => Some(path[path.length() - 1])
  }
}

///|
/// 请宿主把焦点交给本控件（走 `focus_id`，宿主会先与控件树对齐焦点栈）。
/// 没挂到树上、没有宿主或 id 不在册都给 false——静默不做，不打断当前焦点。
pub fn Widget::request_host_focus(self : Widget) -> Bool {
  if self.focus_id <= 0 {
    false
  } else {
    match host_active() {
      Some(a) => a.focus_by_id(self.focus_id)
      None => false
    }
  }
}

///|
/// 键盘交互模态（`:focus-visible` 语义）：最近一次输入来自键盘时为 true。
/// 宿主在键盘事件入口置 true、指针按下入口置 false——焦点环只在键盘模态
/// 下可见，鼠标点击选中的控件不再残留焦点框。
let g_keyboard_modality : Ref[Bool] = Ref(false)

///|
/// 记「最近一次输入来自键盘」（宿主键盘事件入口调用）——焦点环转为可见。
pub fn input_modality_keyboard() -> Unit {
  g_keyboard_modality.val = true
}

///|
/// 记「最近一次输入来自指针」（宿主指针按下入口调用）——焦点环隐藏，
/// `focus_visible` 标志随下一帧 `set_focused_by_focus` 同步收掉。
pub fn input_modality_pointer() -> Unit {
  g_keyboard_modality.val = false
}

///|
/// 按**焦点栈 id** 重排 `focused` 标志（一次遍历，宿主每帧画之前同步一次）。
/// 焦点栈只记 id，控件绘制要的是「我是不是那个被聚焦的」，这层换算归宿主。
/// 标志真正翻转时按控件触发 `on_focus_change`。
pub fn Widget::set_focused_by_focus(self : Widget, focus_id : Int32) -> Unit {
  let on = focus_id > 0 && self.focus_id == focus_id
  if self.focused != on {
    self.focused = on
    match self.on_focus_change {
      Some(f) => f(self, on)
      None => ()
    }
  }
  for k in self.kids {
    k.set_focused_by_focus(focus_id)
  }
}

///|
/// 把悬停态交给 id 对应的控件**及其祖先链**（与 CSS `:hover` 同义：指针在子项上
/// 时父项也算悬停），`id` 为 0 或负数表示全部清掉。只有一趟遍历，且只在悬停者
/// 变化时由宿主调用；状态翻转时按控件触发 `on_hover_change`。
pub fn Widget::set_hover(self : Widget, id : Int32) -> Unit {
  let path = if id > 0 {
    path_to_widget(self, id, [])
  } else {
    let empty : Array[Widget] = []
    empty
  }
  self.apply_hover_path(path)
}

///|
fn Widget::apply_hover_path(self : Widget, path : Array[Widget]) -> Unit {
  let mut on = false
  for w in path {
    if w.id == self.id {
      on = true
    }
  }
  if self.hovered != on {
    self.hovered = on
    match self.on_hover_change {
      Some(f) => f(self, on)
      None => ()
    }
  }
  for k in self.kids {
    k.apply_hover_path(path)
  }
}

///|
/// 把按下态交给 id 对应的控件（`id` 为 0 或负数表示全部清掉）。
pub fn Widget::set_press(self : Widget, id : Int32) -> Unit {
  self.pressed = self.id == id
  for k in self.kids {
    k.set_press(id)
  }
}

///|
/// 指针事件在控件树上的分发决策：悬停归属、按下捕获、事件投递。
/// 独立成纯函数是为了无头可测——`WindowHost` 只保存 `hover_id`/`capture` 两个状态
/// 并把返回值写回，另在 `Down` 时做焦点接管（那要碰窗口与焦点栈）。
/// 规则：
/// - `Down`：命中者标 pressed 并成为捕获者；此后 `Move`/`Up` 都投给它
///   （指针离开也不丢抬起，按下态不会卡死，拖选与拖动插入点才有依据）；
/// - 捕获期悬停不动，`Up` 之后按抬起位置重新判定悬停者；
/// - 悬停者换了就给上一个补一次 `Leave`（窗口坐标）。

///|
/// 浮层图层的命中穿透（见 `route_pointer`）。命中不在图层上、图层不可见、
/// 或最上层是「点外收起」语义（默认）时原样返回；穿透时临时把图层摘出命中
/// （visible=false）重命中一次再恢复，布局不动、rect 保留。
fn overlay_pass_through_hit(
  root : Widget,
  hit0 : Int32,
  x : Double,
  y : Double,
) -> Int32 {
  if hit0 < 0 {
    return hit0
  }
  match overlay_host() {
    None => hit0
    Some(h) => {
      if hit0 != h.layer.id || !h.layer.visible || h.items.length() == 0 {
        return hit0
      }
      if h.items[h.items.length() - 1].dismiss {
        return hit0
      }
      h.layer.set_visible(false)
      let re = root.hit_test(x, y)
      h.layer.set_visible(true)
      match re {
        Some(w) => w.id
        None => -1
      }
    }
  }
}

///|
pub fn route_pointer(
  root : Widget,
  ev : PointerEvent,
  hover_id : Int32,
  capture : Int32,
) -> (Int32, Int32, Bool, Bool) {
  let hit0 = match root.hit_test(ev.x, ev.y) {
    Some(w) => w.id
    None => -1
  }
  // 浮层穿透：命中落在图层自身（不在任何子浮层内）且最上层声明「点外放行」
  // （轻提示这类无点外收起语义的）时，这一击的命中穿到图层底下的页面控件——
  // 图层满窗、命中又从后往前，不穿透的话页面控件永远排在命中链外
  let hit = overlay_pass_through_hit(root, hit0, ev.x, ev.y)
  // 悬停归属单独一趟：跳过 `hover_transparent` 的满窗浮层，指针在锚点上
  // 微动不会被图层抢走悬停（点击仍用上面的 hit，点外收起照旧）
  let hover_hit = match root.hover_hit_test(ev.x, ev.y) {
    Some(w) => w.id
    None => -1
  }
  let mut hover = hover_id
  let mut cap = capture
  let mut changed = false
  match ev.kind {
    Down => {
      input_modality_pointer()
      root.set_press(hit)
      cap = hit
      changed = true
    }
    Up => changed = true
    Move =>
      if cap < 0 && hover_hit != hover {
        if hover >= 0 {
          let _ = root.dispatch_pointer_to(hover, {
            kind: Leave,
            x: ev.x,
            y: ev.y,
            button: ev.button,
            mods: ev.mods,
          })
        }
        root.set_hover(hover_hit)
        hover = hover_hit
        changed = true
      }
    Leave => ()
  }
  let consumed = if cap >= 0 {
    root.dispatch_pointer_to(cap, ev)
  } else {
    root.dispatch_pointer(ev)
  }
  match ev.kind {
    Up => {
      root.set_press(-1)
      cap = -1
      if hover_hit != hover {
        root.set_hover(hover_hit)
        hover = hover_hit
      }
      changed = true
    }
    _ => ()
  }
  (hover, cap, consumed, changed)
}

///|
/// 滚轮事件路由（传播规则同指针）。
pub fn Widget::dispatch_scroll(self : Widget, ev : ScrollEvent) -> Bool {
  let path = self.hit_path(ev.x, ev.y)
  let mut i = path.length()
  let mut handled = false
  while i > 0 && !handled {
    i = i - 1
    let w = path[i]
    let at_local = {
      x: ev.x - w.rect.x,
      y: ev.y - w.rect.y,
      dx: ev.dx,
      dy: ev.dy,
      mods: ev.mods,
    }
    match w.on_scroll {
      Some(f) => handled = f(at_local)
      None => ()
    }
  }
  handled
}

///|
/// 按键事件路由：先按焦点 id 在树里定位控件，再沿其祖先链向上直到被消费。
/// 找不到该 id（控件不存在或已隐藏）时不做任何事，返回 false。
pub fn Widget::dispatch_key(
  self : Widget,
  focus_id : Int32,
  ev : KeyEvent,
) -> Bool {
  let path = path_to_id(self, focus_id, [])
  // W32 键多击：只喂焦点控件自己的 tracker，命中双击/三击档时先回调再走
  // 正常按键链（回调不消费按键——普通语义照跑，除非控件在 on_key 里自己截断）。
  if ev.press && path.length() > 0 {
    let target = path[path.length() - 1]
    let _ = target.key_tracker.feed(ev.keysym, ev.mods)
    if target.key_tracker.is_double() {
      match target.on_key_double {
        Some(f) => f(target, ev)
        None => ()
      }
    } else if target.key_tracker.is_triple() {
      match target.on_key_triple {
        Some(f) => f(target, ev)
        None => ()
      }
    }
  }
  let mut i = path.length()
  let mut handled = false
  while i > 0 && !handled {
    i = i - 1
    match path[i].on_key {
      Some(f) => handled = f(ev)
      None => ()
    }
  }
  handled
}

///|
/// 焦点控件与其带 `on_key` 的祖先链：键处理只可能落在这条链上，
/// 是按键置脏的标记范围。
pub fn Widget::key_targets(self : Widget, focus_id : Int32) -> Array[Widget] {
  let path = path_to_id(self, focus_id, [])
  let out : Array[Widget] = []
  for w in path {
    match w.on_key {
      Some(_) => out.push(w)
      None => ()
    }
  }
  out
}

///|
/// 抬起事件路由（与 `dispatch_key` 同构但**只走声明了 `on_key_release` 的
/// 控件**，焦点链最深优先、吃到即停）。没声明的控件对 key-up 零感知——
/// 编辑内核照旧只见按下，「松手再插字符」的旧坑从结构上不会回来。
pub fn Widget::dispatch_key_release(
  self : Widget,
  focus_id : Int32,
  ev : KeyEvent,
) -> Bool {
  let path = path_to_id(self, focus_id, [])
  let mut i = path.length()
  let mut handled = false
  while i > 0 && !handled {
    i = i - 1
    match path[i].on_key_release {
      Some(f) => handled = f(ev)
      None => ()
    }
  }
  handled
}

///|
/// 焦点控件与其带 `on_key_release` 的祖先链（抬起事件的置脏标记范围）。
pub fn Widget::key_release_targets(
  self : Widget,
  focus_id : Int32,
) -> Array[Widget] {
  let path = path_to_id(self, focus_id, [])
  let out : Array[Widget] = []
  for w in path {
    match w.on_key_release {
      Some(_) => out.push(w)
      None => ()
    }
  }
  out
}

///|
fn path_to_id(w : Widget, id : Int32, acc : Array[Widget]) -> Array[Widget] {
  if !w.visible {
    return []
  }
  let here : Array[Widget] = acc.copy()
  here.push(w)
  if w.focus_id == id && id > 0 {
    return here
  }
  for k in w.kids {
    let sub = path_to_id(k, id, here)
    if sub.length() > 0 {
      return sub
    }
  }
  []
}

///|
/// 在树里按焦点 id 找控件（焦点栈只存整数 id，路由之外还要它做高亮等判断）。
pub fn Widget::find_by_focus_id(self : Widget, id : Int32) -> Widget? {
  match path_to_id(self, id, []) {
    path =>
      if path.length() == 0 {
        None
      } else {
        Some(path[path.length() - 1])
      }
  }
}

///|
/// 纵向排列子控件（列容器）。
pub fn Widget::set_column(self : Widget) -> Unit {
  self.node.set_flex_direction(@yoga.Column)
}

///|
/// 外边距（上/右/下/左），逻辑像素；没给的边按 0 处理。
/// 四边同值用 [Widget::set_margin_all]（对应 CSS `margin: 14px` 的一值简写）。
/// labelled 形态与 [Widget::set_padding] 同构（design.md §1.5 第九条）：
/// 位置参数四路全 `Double`，错序编译期查不出。
pub fn Widget::set_margin(
  self : Widget,
  top~ : Double = 0.0,
  right~ : Double = 0.0,
  bottom~ : Double = 0.0,
  left~ : Double = 0.0,
) -> Unit {
  self.node.set_margin_top(@yoga.fixed(top))
  self.node.set_margin_right(@yoga.fixed(right))
  self.node.set_margin_bottom(@yoga.fixed(bottom))
  self.node.set_margin_left(@yoga.fixed(left))
}

///|
/// 外边距四边同值，逻辑像素。
pub fn Widget::set_margin_all(self : Widget, v : Double) -> Unit {
  self.node.set_margin_top(@yoga.fixed(v))
  self.node.set_margin_right(@yoga.fixed(v))
  self.node.set_margin_bottom(@yoga.fixed(v))
  self.node.set_margin_left(@yoga.fixed(v))
}

///|
/// 内边距（上/右/下/左），逻辑像素；没给的边按 0 处理。
/// 四边同值用 [Widget::set_padding_all]（对应 CSS `padding: 14px` 的一值简写）。
pub fn Widget::set_padding(
  self : Widget,
  top~ : Double = 0.0,
  right~ : Double = 0.0,
  bottom~ : Double = 0.0,
  left~ : Double = 0.0,
) -> Unit {
  self.node.set_padding_top(@yoga.fixed(top))
  self.node.set_padding_right(@yoga.fixed(right))
  self.node.set_padding_bottom(@yoga.fixed(bottom))
  self.node.set_padding_left(@yoga.fixed(left))
}

///|
/// 内边距四边同值，逻辑像素。
pub fn Widget::set_padding_all(self : Widget, v : Double) -> Unit {
  self.node.set_padding_top(@yoga.fixed(v))
  self.node.set_padding_right(@yoga.fixed(v))
  self.node.set_padding_bottom(@yoga.fixed(v))
  self.node.set_padding_left(@yoga.fixed(v))
}

///|
/// 绘制遍历：逐层平移到控件原点；显式 `overflow: Hidden` 的控件裁到自身
/// 矩形，其余不裁（web overflow:visible 口径）。先画自己再画子控件
/// （后画的覆盖在前，与命中优先级同一口径）。整窗共用一个绘制器会话。
pub fn Widget::paint(self : Widget, p : @render.Painter) -> Unit {
  self.paint_at(p, 0.0, 0.0)
  finish_frame_paint(p)
}

///|
/// 帧绘制收尾：把本帧登记的变换溢出带重画到顶层（跨容器变换提升的消费点）。
/// `paint` 尾部自动调；绕过 `paint` 直用 `paint_at` 的场合（无头测试、离屏
/// 导出）画完要自己调一次，否则登记残留到下一次帧收尾被误重画。
pub fn finish_frame_paint(p : @render.Painter) -> Unit {
  replay_lift_bands(p)
}

///|
/// 跨容器变换提升：带绘制期变换的控件在 paint_at 时登记（每帧一次），整帧
/// 画完后把它的**溢出带**（变换外接矩形超出布局矩形的四条带）重画到顶层。
/// 同父层序提升（paint_order 的 has_transform 次级键）盖不到跨容器场景——
/// 溢出伸进后画兄弟的区域（下一个 section 的整块背景）会被盖住，这里以帧尾
/// 顶层重画达成「变换参与根级层叠」的观感。重画只提升**层序**：裁切仍取登记
/// 时的祖先显式裁剪，条带与之求交；普通区域内不重复落笔。
let lift_list : Array[(Widget, @base.Rect?, Int32)] = []

///|
fn replay_lift_bands(p : @render.Painter) -> Unit {
  if lift_list.length() == 0 {
    return
  }
  let cur = paint_epoch_ref.val
  let items : Array[(Widget, @base.Rect?)] = []
  for item in lift_list {
    let (w, c, e) = item
    if e == cur {
      items.push((w, c))
    }
  }
  lift_list.clear()
  for item in items {
    let (w, anc) = item
    let ext = w.transform_expanded_rect(w.rect)
    // 四条带（窗口坐标）：上、下、左、右；空带跳过
    let band = fn(
      x : Double,
      y : Double,
      bw : Double,
      bh : Double,
    ) -> @base.Rect {
      { x, y, w: bw, h: bh, }
    }

    let bands = [
      band(ext.x, ext.y, ext.w, w.rect.y - ext.y),
      band(
        ext.x,
        w.rect.y + w.rect.h,
        ext.w,
        ext.y + ext.h - (w.rect.y + w.rect.h),
      ),
      band(ext.x, w.rect.y, w.rect.x - ext.x, w.rect.h),
      band(
        w.rect.x + w.rect.w,
        w.rect.y,
        ext.x + ext.w - (w.rect.x + w.rect.w),
        w.rect.h,
      ),
    ]
    for b in bands {
      // 提升的只是**层序**，祖先显式 overflow:Hidden 的裁切照旧生效（web 同款：
      // transform 建层叠上下文不破祖先裁切）。登记时收到的是祖先链有效裁剪。
      let clipped = clip_isect(b, anc)
      match clipped {
        Some(bb) =>
          if bb.w > 0.5 && bb.h > 0.5 {
            p.save()
            p.clip_rect(bb.x, bb.y, bb.w, bb.h)
            // 收帧时 CTM 已回根，条带也是窗口坐标：重画必须按**绝对原点**画。
            // 传父原点当 ox/oy 会把控件平移到「相对父」的位置，深层嵌套的溢出带
            // 整体错位、条带裁切里什么也落不下（真机旋转角被祖先裁平的根因）。
            w.paint_at(p, 0.0, 0.0, clip=anc, replay=true)
            p.restore()
          }
        None => ()
      }
    }
  }
}

///|
/// 带「已平移原点」的绘制：`ox/oy` 是**父控件**的绝对原点，本控件只平移
/// 自己那一段差值。直接按绝对矩形逐层 translate 会把祖先的偏移重复累加
/// （嵌套一层就偏一层，第二行的文字会掉到窗口外）。`clip` 是父链累乘的
/// 有效裁剪（窗口坐标，None = 不裁）——CPU 档它住在 Painter 裁剪栈里，
/// GPU 档要当数据随 draw 传（`RenderCtx::Gpu` 的 clip 位）。

///|
/// 本控件挂了绘制期变换吗（任一 transform 字段离开恒等值）。
pub fn Widget::has_transform(self : Widget) -> Bool {
  !(self.tr_tx == 0.0) ||
  !(self.tr_ty == 0.0) ||
  !(self.tr_sx == 1.0) ||
  !(self.tr_sy == 1.0) ||
  !(self.tr_rot == 0.0)
}

///|
/// 绘制前样式刷新钩子：绘制遍历消费 transform/背景模糊槽**之前**跑一次，样式
/// 层把这一帧的动态值（状态桶/过渡插值/关键帧）写回槽。widget 不依赖 style，
/// 走全局函数指针反转依赖（仿 render 的 `set_raster_gate`）；样式包在 apply
/// 首次调用时懒装，测试与无样式场景不装则槽维持 apply 落的静态值。
let paint_style_hook : Ref[((Widget) -> Unit)?] = Ref(None)

///|
pub fn set_paint_style_hook(f : (Widget) -> Unit) -> Unit {
  paint_style_hook.val = Some(f)
}

///|
/// 矩形经本控件变换后的**外接矩形**：变换 = 绕中心缩放 → 绕中心旋转 → 平移
/// （与 paint_at 里 Painter 调用序同构）。脏区并入与视口剔除都用它——旋转/
/// 缩放后的内容会越出布局矩形，按原矩形标脏会留残影、按原矩形剔除会整块丢画。
/// 无变换原样返回。
pub fn Widget::transform_expanded_rect(
  self : Widget,
  r : @base.Rect,
) -> @base.Rect {
  if !self.has_transform() {
    return r
  }
  let cx = r.x + r.w / 2.0
  let cy = r.y + r.h / 2.0
  let rad = self.tr_rot * 3.14159265358979323846 / 180.0
  let c = @math.cos(rad)
  let s = @math.sin(rad)
  let mut x0 = 0.0
  let mut y0 = 0.0
  let mut x1 = 0.0
  let mut y1 = 0.0
  let mut first = true
  for
    (dx, dy) in [
      (-r.w / 2.0, -r.h / 2.0),
      (r.w / 2.0, -r.h / 2.0),
      (-r.w / 2.0, r.h / 2.0),
      (r.w / 2.0, r.h / 2.0),
    ] {
    // 先缩放后旋转（绕中心），再整体平移
    let rx = dx * self.tr_sx
    let ry = dy * self.tr_sy
    let px = rx * c - ry * s + cx + self.tr_tx
    let py = rx * s + ry * c + cy + self.tr_ty
    if first {
      x0 = px
      y0 = py
      x1 = px
      y1 = py
      first = false
    } else {
      if px < x0 {
        x0 = px
      }
      if py < y0 {
        y0 = py
      }
      if px > x1 {
        x1 = px
      }
      if py > y1 {
        y1 = py
      }
    }
  }
  { x: x0, y: y0, w: x1 - x0, h: y1 - y0, }
}

///|
pub fn Widget::paint_at(
  self : Widget,
  p : @render.Painter,
  ox : Double,
  oy : Double,
  clip~ : @base.Rect? = None,
  replay~ : Bool = false,
) -> Unit {
  if !self.visible {
    return ()
  }
  // 溢出带顶层重画的登记：带变换且有实际溢出（外接超出布局）的控件入本帧
  // 列表，paint 尾统一重画四条带；重画自身（replay=true）不再登记。
  if !replay && self.has_transform() {
    let ext = self.transform_expanded_rect(self.rect)
    if ext.w > self.rect.w + 0.5 || ext.h > self.rect.h + 0.5 {
      lift_list.push((self, clip, paint_epoch_ref.val))
    }
  }
  // 绘制前样式刷新：这一帧的动态 transform/背景模糊先落槽再消费（状态桶/
  // 过渡插值/关键帧全在样式层汇齐）。被视口剔除的控件也刷——动画账的推进
  // 不依赖画没画。kids 先统一刷一遍：下面的父裁切范围扫描与尾部层序排序
  // 读的都是**本帧**的子件槽值（悬停放大/z 浮起在切换帧就生效）。
  match paint_style_hook.val {
    Some(f) => f(self)
    None => ()
  }
  for k in self.kids {
    match paint_style_hook.val {
      Some(f) => f(k)
      None => ()
    }
  }
  // 视口剔除（纯光栅器后端）：整块落在当前裁剪外的控件直接跳过遍历——累积
  // 验证页一屏叠十几页，整树重画实测 550ms/帧（真机「窗口未响应」的主因之一），
  // 剔除后只画屏内那部分。判交必须用**相对当前原点的本地矩形**（rect 减去父
  // 原点 ox/oy）：CTM 的原点就在父内容原点，直接拿绝对矩形去过 CTM 会把父
  // 原点计两次（实测：oy≠0 的子树全被误剔，下半屏整片空白）。裁剪与 CTM 在
  // 会话里是设备空间的真值（滚动的平移也在 CTM 里），所以这层判交天然把滚动
  // 视口算对。cairo 后端不查（那边没有可查的设备裁剪且本来快）；旋转矩阵下
  // 用两角包围盒近似（本栈的控件绘制只用平移，够用）。
  // 视口剔除：带变换的控件先取**变换外接矩形**——旋转/缩放的内容越出布局
  // 矩形，按原矩形剔会整块丢画；无变换走原路（不分配，热路径）
  let culled = if self.has_transform() {
    let lb = self.transform_expanded_rect({
      x: self.rect.x - ox,
      y: self.rect.y - oy,
      w: self.rect.w,
      h: self.rect.h,
    })
    widget_cull_skip(p, lb.x, lb.y, lb.w, lb.h)
  } else {
    widget_cull_skip(
      p,
      self.rect.x - ox,
      self.rect.y - oy,
      self.rect.w,
      self.rect.h,
    )
  }
  match culled {
    true => {
      @base.prof_note_paint_skip()
      return ()
    }
    false => @base.prof_note_paint_visit()
  }
  // 记账「本帧真画进裁剪区」：系统后端（cairo / CoreGraphics / Direct2D）不做
  // 视口剔除（`raster()` 为 None），只按遍历记账会把「访问过」当「画到」——
  // 中央动画登记表的摘表守卫（epoch 落后 + 几何复核通过 = 脏区没罩到、不算
  // 误摘）失去判据，Linux / mac / win 三个系统后端统一暴露。按自绘矩形与
  // painter 裁剪框判交；带绘制期变换的控件其变换不进 painter 状态账本，按
  // 画到记（保守）。
  if self.has_transform() ||
    p.rect_in_clip(self.rect.x - ox, self.rect.y - oy, self.rect.w, self.rect.h) {
    self.paint_epoch = paint_epoch_ref.val
  }
  p.save()
  p.translate(self.rect.x - ox, self.rect.y - oy)
  // 绘制期变换（transform 样式族）：绕中心 平移→旋转→缩放 套进 CTM，本控件
  // 自绘与子树整体随变换，restore 在本控件收尾统一回退。布局与命中不变——
  // 命中矩形仍是布局矩形（缩小的控件会有视觉在命中区外的边，已知边界）。
  // GPU 档 on_render 不吃变换（rect 随合成直传，无矩阵位）。
  if self.has_transform() {
    let hw = self.rect.w / 2.0
    let hh = self.rect.h / 2.0
    p.translate(hw + self.tr_tx, hh + self.tr_ty)
    if !(self.tr_rot == 0.0) {
      p.rotate(self.tr_rot * 3.14159265358979323846 / 180.0)
    }
    p.scale(self.tr_sx, self.tr_sy)
    p.translate(-hw, -hh)
  }
  // 背景模糊（毛玻璃）：先把已画内容的自身区域糊掉再画自己；控件级小半径，
  // 圆角随声明落槽（弧外像素恢复已画原值，下层不被糊晕）
  if self.backdrop_blur_paint >= 1.0 {
    p.backdrop_blur(
      0.0,
      0.0,
      self.rect.w,
      self.rect.h,
      self.backdrop_blur_paint,
      round=self.backdrop_round_paint,
    )
  }
  // 溢出裁切（overflow）：默认不裁（web overflow:visible）——越界装饰与变换
  // 溢出天然可见，不再需要「变换控件豁免」这类补丁。只有显式 Hidden 的容器
  // 裁到自身矩形；变换子件照裁（web 里 transform 建层叠上下文但不破祖先裁切）。
  if self.clip_content {
    p.clip_rect(0.0, 0.0, self.rect.w, self.rect.h)
  }
  // 圆角裁切（clip_rounded）两段式：旗**进绘制前已在场**（挂载期声明，如圆角
  // 图片容器）就在自绘前裁——自绘与子件全吃裁切；旗是 on_draw 里才立的
  // （组件读样式半径的现行惯例）则在自绘后补裁——护住子件。两路同归
  // restore 回退。
  match self.on_pre_paint {
    Some(f) => f(self)
    None => ()
  }
  let clip_pre = self.clip_rounded && self.style_clip_radius > 0.0
  if clip_pre {
    let r = self.style_clip_radius.min(self.rect.w / 2.0).min(self.rect.h / 2.0)
    p.clip_round_rect(0.0, 0.0, self.rect.w, self.rect.h, r)
  }
  // 整层透明度:祖先累乘 × 自身(on_draw 与其子树都在这段 alpha 内绘制)
  let inherited = p.global_alpha()
  let own = self.alpha_paint
  if own < 1.0 || inherited < 1.0 {
    p.set_global_alpha(inherited * own)
  }
  // 混合模式（blend_mode）：本控件与其下内容的混合（restore 快照自动恢复）
  if !(self.blend_paint is Normal) {
    p.set_blend_mode(self.blend_paint)
  }
  // 本控件的有效裁剪：显式声明 clip_content 时收到自身矩形（与绘制期裁切
  // 同口径），否则继承父链（GPU 档 draw 的 clip 位；CPU 档等价信息在 Painter
  // 裁剪栈里）
  let eff_clip = if self.clip_content {
    clip_isect(self.rect, clip)
  } else {
    clip
  }
  // GPU 档派发（L2 协议）：宿主设了 sink 且控件挂了 on_render 时走 Gpu
  // （rect/clip/opacity 随合成传，调用序即合成序）；否则 Cpu 档原样。
  // 只有 on_draw 的控件不受影响——子树与兄弟照旧画进 CPU 位图（混排）。
  match self.on_render {
    Some(f) =>
      match gpu_sink() {
        Some(sink) =>
          f(
            self,
            @render.Gpu({ sink, clip: eff_clip, opacity: p.global_alpha(), }),
            self.rect,
          )
        None => f(self, @render.Cpu(p), self.rect)
      }
    None =>
      match self.on_draw {
        Some(g) => g(self, p, self.rect)
        None => ()
      }
  }
  // 圆角裁切（clip_rounded）后段：旗是 on_draw 期间才立的（组件读样式半径
  // 的现行惯例）就在自绘后补裁——护住子件的方底通铺。光栅臂带旋转 CTM 时
  // 退化矩形裁剪（cairo 臂真路径裁剪）；弧外露的是下层已画内容，贴窗根且
  // 根没铺底时是表面初值，应用铺全窗底色即无此面。
  if !clip_pre && self.clip_rounded && self.style_clip_radius > 0.0 {
    let r = self.style_clip_radius.min(self.rect.w / 2.0).min(self.rect.h / 2.0)
    p.clip_round_rect(0.0, 0.0, self.rect.w, self.rect.h, r)
  }
  // 层序:按 resolved z_index **稳定**重排(同值保持 kids 数组序=尾画者赢,
  // design.md §1.2「层序按 kids 数组序」的过渡口径被 z_index 取代);未应用过
  // 样式的树全部 0.0,排序恒等,现有示例逐帧不变。子件槽已在 paint_at 开头
  // 统一预刷,排序读到的是本帧值。
  for k in widget_paint_order(self.kids) {
    k.paint_at(p, self.rect.x, self.rect.y, clip=eff_clip)
  }
  p.set_global_alpha(inherited)
  p.restore()
}

///|
/// 绘制层序：按 `z_index_paint` 升序**稳定**排序（同值保持原数组序，于是后加的
/// 子件仍画在前，与「kids 数组序即层序」的旧口径兼容）。同 z 时**带绘制期变换
/// 的排后画**——变换的溢出边要盖在兄弟之上（web transform 建 stacking context
/// 的同款语义：变换即提升到普通流内容之上，显式 z_index 仍最高优先）。插入
/// 排序——一屏兄弟数量级小，且必须稳定（`Array::sort` 不保证）。
fn widget_paint_order(kids : Array[Widget]) -> Array[Widget] {
  // 层序键：z 升序；同 z 时带变换的视作略大（排后）。动态 transform（悬停
  // 放大/上浮）每帧重排自动生效，回落恒等即回普通层序。
  let key_tf = fn(k : Widget) -> Int32 { if k.has_transform() { 1 } else { 0 } }
  let key_gt = fn(a : Widget, b : Widget) -> Bool {
    a.z_index_paint > b.z_index_paint ||
    (a.z_index_paint == b.z_index_paint && key_tf(a) > key_tf(b))
  }
  let out : Array[Widget] = []
  for k in kids {
    let mut i = out.length()
    while i > 0 && key_gt(out[i - 1], k) {
      i = i - 1
    }
    out.push(k)
    if i < out.length() - 1 {
      let mut j = out.length() - 1
      while j > i {
        out[j] = out[j - 1]
        j = j - 1
      }
      out[i] = k
    }
  }
  out
}

///|
/// 控件矩形（内容坐标）与当前设备裁剪不相交则为 true（可跳过）。
fn widget_cull_skip(
  p : @render.Painter,
  x : Double,
  y : Double,
  w : Double,
  h : Double,
) -> Bool {
  match p.raster() {
    // 系统库后端(cairo/CoreGraphics):暂不剔除——CG 档的设备裁剪框判交
    // 仍有误剔(cr_rect_visible/backend_rect_visible 已备,查 table/日历类
    // 局部重绘帧的系统性偏差),纯光栅档不受影响。
    None => false
    Some(r) => {
      let (cx0, cy0, cx1, cy1) = r.clip_bounds()
      let (ax, ay) = r.map_point(x, y)
      let (bx, by) = r.map_point(x + w, y + h)
      let x0 = ax.min(bx)
      let x1 = ax.max(bx)
      let y0 = ay.min(by)
      let y1 = ay.max(by)
      x1 <= cx0.to_double() ||
      x0 >= cx1.to_double() ||
      y1 <= cy0.to_double() ||
      y0 >= cy1.to_double()
    }
  }
}

// ---- 输入法面（宿主按焦点 id 投递；只有焦点控件参与，不冒泡）----

///|
/// 提交文本路由给焦点控件（沿祖先链冒泡，同指针事件的规则）。
pub fn Widget::dispatch_commit(
  self : Widget,
  focus_id : Int32,
  text : String,
) -> Bool {
  let path = path_to_id(self, focus_id, [])
  let mut i = path.length()
  let mut handled = false
  while i > 0 && !handled {
    i = i - 1
    match path[i].on_commit {
      Some(f) => handled = f(text)
      None => ()
    }
  }
  handled
}

///|
/// 组合串投递给焦点控件（不冒泡：组合串属于正在编辑的那一个字段）。
pub fn Widget::dispatch_preedit(
  self : Widget,
  focus_id : Int32,
  text : String,
  caret : Int32,
) -> Unit {
  match self.find_by_focus_id(focus_id) {
    Some(w) =>
      match w.on_preedit {
        Some(f) => f(text, caret)
        None => ()
      }
    None => ()
  }
}

///|
/// 焦点控件的输入法上下文（None = 本轮不需要喂输入法）。
pub fn Widget::im_context_of(
  self : Widget,
  focus_id : Int32,
) -> (String, Int32)? {
  match self.find_by_focus_id(focus_id) {
    Some(w) =>
      match w.im_context {
        Some(f) => f()
        None => None
      }
    None => None
  }
}

///|
/// 焦点控件的插入符矩形（候选窗定位用）。
pub fn Widget::im_cursor_of(self : Widget, focus_id : Int32) -> Rect? {
  match self.find_by_focus_id(focus_id) {
    Some(w) =>
      match w.im_cursor {
        Some(f) => f(w)
        None => None
      }
    None => None
  }
}
