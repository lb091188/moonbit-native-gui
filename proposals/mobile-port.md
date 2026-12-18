# 移动端移植·Android / iOS / 鸿蒙

> **修订(2026-12-18)**:Android 渲染路线定为**系统原生渲染管线**——绘制经 `View.onDraw(Canvas)` 交给 Android Canvas，文字走系统 `Paint` / `StaticLayout`，不再自带文字栈、不再走 CPU 软光栅像素缓冲上屏；与 uni-app x 蒸汽模式同形态。web 端定位收窄为**纯浏览器交付端**(无原生环境时的交付面 + 开发热更载体),**移动端不考虑 WebView 壳**——自绘移植路线仍是移动端的**唯一路线**。移动端与 web 端共享同一套 UI Core(mbt-core),交付形态互不相干;方向细节见 `脚本执行层与web前端换轨.md`。

把现有这一套复用到移动平台的可行性与落地路径。平台差异全部收敛进既有「单一 stub.c 多分支 + prebuild 宏」的桩层，主体代码零改动。
- 范围：widget / ui / render / text / theme / router / yoga 主体。
- stub.c：C 桩文件，MoonBit 外部函数调到平台 C API 的胶水层，按平台分多分支。
- prebuild 宏：构建前脚本按平台注入的编译宏，用来选中桩分支。

## 定位

- **形态**：原生薄壳 + `libapp.so`。薄壳只干三件事——提供承载视图、转发输入事件、通报生命周期。
  - 薄壳：几百行 Kotlin / Swift / ArkTS。
  - `libapp.so`：现有一套代码编成，so 是 Linux/Android 系的动态库文件格式。
  - Kotlin / Swift：Android 与 iOS 各自的官方开发语言。
  - ArkTS：鸿蒙的应用开发语言，TypeScript 的扩展。
- **渲染路线**：自建组件与布局、保留树不变，底层绘制交给 Android 系统渲染管线——`View.onDraw(Canvas)` 上按命令缓冲重放，系统 Canvas 负责路径、文字、合成与上屏。文字测量、字形栅格、整形、字体匹配全部走系统文字栈，不再 vendor 第三方文字库。
  - View：Android 界面的基础视图组件。
  - Canvas：Android 视图的绘制接口，绘制指令交给系统渲染线程上屏。
  - Skia：Google 的 2D 绘图库，Android Canvas 的底层实现。
  - 字体匹配：按字族和字符挑系统字体的过程。
  - 字形栅格：把字形轮廓渲染成位图。
  - 整形：把字符码排成正确字形与位置，如合字与连写。
  - vendor：把第三方源码或二进制收进本仓一起分发。
- **优先级**：按复用度 iOS > 鸿蒙 > Android；按趟通程度鸿蒙证据最全，见「社区参照」，第一站选鸿蒙还是 iOS 待定。
  - 理由：iOS 直接复用 CoreText/ImageIO/Cocoa 分支大半；Android 没有公开的 NDK 文字接口，复用现有自建组件要靠 Canvas 命令桥与系统文字栈的 JNI 往返，是新增工作量。
  - CoreText：macOS/iOS 的文本渲染引擎。
  - ImageIO：macOS/iOS 的系统图像编解码框架。
  - Cocoa：macOS 的应用框架。
  - NDK：Android Native Development Kit，编原生 C/C++ 的工具链。
  - JNI：Java Native Interface，Android 上 Java/Kotlin 与 C 互调的桥。
- **状态**：方向性提案，未立项。探针清单见下，出结果前不进 roadmap「已规划」。2026-11-03 完成 MoUI / MoonOHOS / ajni 社区调研，2026-12-18 补 uni-app x 蒸汽模式调研并改定 Android 渲染路线。

## 平台缝替换清单

| 能力 | PC 现状 | iOS | 鸿蒙 | Android |
|---|---|---|---|---|
| 上屏/绘制 | GTK / Win32 / Cocoa 窗口 + Painter | `CALayer.contents` 收 RGBA | `XComponent` + `NativeWindow` | `View.onDraw(Canvas)` 重放绘制命令缓冲 |
| 字体匹配 | fontconfig / CoreText / DirectWrite | CoreText 复用 | 系统 `OH_Drawing` 字体栈 | 系统 `Paint` / `Typeface`，CJK 回退系统管 |
| 字形栅格 + 整形 | 同上 | CoreText 复用 | OH_Drawing，Skia 封装 | 系统 `Paint` / `StaticLayout`，经 JNI 调用 |
| 软键盘 IME | XIM / IMM / NSInput | UIKit 文本协议 | ArkTS 输入框架 | `InputConnection` 代理或 GameTextInput |
| 帧调度 | `gtk_main_iteration` / `GetMessage` / `postEvent:` | `CADisplayLink` | `XComponent` 回调 | `View.invalidate` + Choreographer 回调驱动现有 `pump()`，`wake()` 走原生唤醒 |

- GTK：Linux 桌面 GUI 工具包，本库 Linux 腿窗口层。
- Win32：Windows 的原生窗口 API。
- fontconfig：Linux 的字体匹配配置系统。
- CALayer：iOS 的图层对象，屏幕内容的承载体。
- XComponent：鸿蒙 ArkUI 的原生绘制组件入口。
- ArkUI：鸿蒙的声明式 UI 框架。
- NativeWindow：鸿蒙的原生窗口缓冲对象。
- Paint：Android 的画笔对象，携带颜色、字体、描边等绘制参数。
- Typeface：Android 的字体对象。
- StaticLayout：Android 的多行文本排版类。
- InputConnection：Android 输入法与应用编辑框之间的通信接口。
- CJK：中日韩文字。
- OH_Drawing：鸿蒙系统 2D 绘制库，底层是 Skia。
- IME：输入法编辑器，输入中日韩等文字的系统组件。
- XIM / IMM / NSInput：Linux/Windows/macOS 桌面各自的输入法接口。
- GameTextInput：Google 给游戏提供的软键盘输入库。
- CADisplayLink：iOS 与屏幕刷新同步的定时器。
- Choreographer：Android 的帧调度器，按屏幕刷新节奏回调。
- invalidate：让 Android 视图标记一块区域待重绘，由系统在下一次绘制回调里刷新。

- 绘制命令缓冲：`Painter` 调用在 Android 后端记录成结构化命令，Kotlin 在 `View.onDraw` 一次取走、按序映射为 Canvas 原语 `Path` / `Paint` / `Shader` / `clipRect` / `drawText`。Canvas 只在 `onDraw` 线程有效，C 侧不持 Canvas，不逐条回调 JNI。
  - Path：Android 的矢量路径对象。
  - Shader：Android 的渐变与纹理着色器。
- 文字：测量、栅格、整形全部调系统 `Paint` / `StaticLayout` 经 JNI 往返；布局热路径上的文字度量加缓存，不每帧重复过桥。
- 交付形态：moon 出 C → 平台工具链 Xcode / NDK clang / DevEco 编成 `.so` / `.a` / framework。`prebuild.py` 按平台加分支下发工具链参数。
  - moon：MoonBit 官方构建工具。
  - Xcode：Apple 的官方 IDE 与工具链。
  - clang：NDK 用的 C 编译器。
  - DevEco：鸿蒙的官方 IDE。
  - framework：macOS/iOS 的库打包目录格式。

## 需要新增的模型·扩展，不是移植

1. **生命周期**：桌面「进程常驻、窗口随开随关」→ 移动「系统裁决、onPause/onStop 可杀」。新增挂起/恢复回调，窗口树状态留在 MoonBit 内存，杀进程前的持久化归应用层。
   - onPause/onStop：Android/鸿蒙 的生命周期回调，系统可在此后回收进程。
2. **触摸事件**：`InputEvent` 现为鼠标键盘五类码，新增触摸按下/移动/抬起/多点，手势滑动/捏合在其上另建。
3. **移动端 IME**：桌面 `im.mbt` 的经验可参考，协议不可平移，按平台各接一套；Android 侧挂 `InputConnection` 代理或 GameTextInput，不自己画输入法。
4. **桌面专属能力**：dbus / SNI / 托盘 / 自启动 / 浏览器历史 / 全局快捷键，移动端无对应，走现成「探测 → 返回不支持 → 调用方降级」惯例，第一批全部降级。
   - dbus：Linux 的进程间消息总线。
   - SNI：Linux 托盘图标协议，跑在 dbus 上。

## 体积与性能评估

**体积**：文字栅格、整形、字体全部走系统，零 vendor、零自带字体文件，避开 CJK 字体 10~20 MB 的大头；应用侧新增只有 `libapp.so` 本体与 Kotlin 薄壳。`hello` 桌面 exe 7.5 MB 基座，NDK strip 后 APK 落在个位数 MB 区间，较先前按自带文字栈估的 6~10 MB 进一步下探，具体数待真机打包实测。
- APK：Android 安装包格式。
- strip：去掉二进制里的调试符号以缩小体积。
- ABI：应用二进制接口，规定指令集与调用约定；只出 arm64-v8a。
- arm64-v8a：Android 64 位 ARM 架构的 ABI 名。

**性能**：绘制交给系统渲染线程与合成器，应用侧成本在「布局 + 生成绘制命令 + 跨 JNI 文字度量」：
- 保留树与脏区模型保留：脏区经 `View.invalidate(Rect)` 触发局部重绘，静止零成本；
- 每帧把绘制命令写入可复用缓冲，Kotlin 在 `onDraw` 一次取走重放，不逐条过 JNI；
- 文字测量在 yoga 布局热路径上：系统 `Paint.measureText` 经 JNI 往返，必做度量缓存；`prof.mbt` 分段账本原样带过去，真机每帧布局 / 命令生成 / JNI 往返 / 重放毫秒直接可读；
- 待实测：跨 JNI 文字度量与命令重放的真实开销、首帧冷启动、长列表滚动帧率。

## 体积与性能的社区对照

- **uni-app x · DCloud 蒸汽模式**：2026-12-18 调研。基于 Android 原生渲染管线的跨平台框架——不另开 Surface、不建独立渲染线程；组件与 flex 排版自建，C++ 与 uts 一套代码；绘制走系统 View 的 Canvas / draw API，文字走系统。对本仓是**形态最接近的参照**：自建组件和布局、绘制与文字交给系统原生管线，正是本提案 Android 腿的路线。其 4050 个 view+text 创建速度、长列表帧率的公开基准可作真机对照量级。
  - Surface：Android 独立绘制缓冲的承载对象，自渲染常另开一个。
  - uts：uni-app x 的跨平台原生开发语言。
  - 蒸汽模式：uni-app x 去掉虚拟 DOM 的新渲染与组件体系。
- **MoUI · wzzc-dev/MoUI**：多平台 MoonBit 声明式 GUI，Skia 主线、自渲染。鸿蒙 committed 且真机验证，覆盖 egl-direct 上屏、指针/键盘/IME、剪贴板、ArkUI 无障碍、surface detach/recreate；Android/iOS experimental，编译过、无真机证据。对本仓是**路书不是零件**——路线不同，Skia 自渲染 vs 本仓自建组件 + 系统原生渲染管线，但其编译管线形态、版本锚点、真机验证纪律与鸿蒙实测坑直接可抄。
  - committed / experimental：该项目的支持档级，committed 为承诺支持，experimental 为试验性。
  - readiness declaration：MoUI 的就绪声明纪律，无真机证据不升档，证据存 `checks/platforms/<平台>.json`，与本仓「真机归用户」规则同构。
  - egl-direct：不经框架直接用 EGL 上屏的路子。
  - EGL：OpenGL ES 与原生窗口系统之间的接口层。
- **MoonOHOS · shop1111/MoonOHOS**：MoonBit → 鸿蒙 Native 模块工具链，HAR 形态，ArkTS 管界面、MoonBit 管业务。可借：`moonohos.native.json` 受控 C 代码携带机制，即本仓 stub.c 分支进鸿蒙的现成通道；`moonohos_ohos` 平台包，含 hilog / rawfile / task，是 sys 层鸿蒙对应的起点；init/build/har/verify/doctor 打包件，鸿蒙批次不自己造 hvigor 集成。成熟度注记：x86_64 模拟器已验、ARM64 真机未验、0.x 快速迭代，引入需 pin 版本。
  - hilog / rawfile / task：鸿蒙的日志、原始资源文件、后台任务系统能力。
  - hvigor：鸿蒙的官方构建工具。
  - pin 版本：把依赖固定在指定版本，不随上游自动升级。
- **ajni · Nanaloveyuki/ajni**：MoonBit 原生 JNI 库，含类型化双向调用、句柄生命周期、Android host adapter、可选 webview 包。Android 腿的跨边界面比原先更厚——绘制命令缓冲出、文字度量与事件进，第一批仍可手写 C 桥跑通探针；命令与度量协议成形时再评估引入并 pin 版本，同为单人 0.x。
  - webview：应用内嵌的浏览器组件。
  - Intent：Android 组件间跳转与传参的消息对象。

## 探针清单·第一步·落 `experiment/`

1. **Android bionic 运行时**：`moon 出的 C + moonbit.h` 经 NDK clang 编 hello world 跑真机/模拟器——GC 内存策略、线程局部、信号处理。这是三平台仅剩的真未知数：鸿蒙已被 MoUI 真机 runtimeL3 通过与 MoonOHOS x86_64 模拟器双重旁证，iOS 有 MoUI 的 Xcode/模拟器流程，均不再需要本仓自探。
   - bionic：Android 的 C 运行时库，C 标准库在 Android 上的实现。
   - GC：垃圾回收，自动管理内存生命周期。
2. **照社区形态搭 moon-出-C 外挂管线**：moon native 出 C → 平台 CMake/工具链收工件 → 平台 IDE/CLI 打包，MoUI 三平台与 MoonOHOS 的 OHOS/HAR 已趟通，可行性已证，本仓照走一遍并记版本锚点：NDK 28.2 / minSdk 23；OHOS API 26+ / moonc ≥ 0.10.16；Xcode 15.4+ / iOS 15+。
   - CMake：跨平台 C 构建系统生成器。
   - OHOS：鸿蒙操作系统 OpenHarmony 的缩写。
   - HAR：鸿蒙的模块归档包格式。
   - minSdk：Android 支持的最低系统 API 版本。
   - moonc：MoonBit 编译器。
3. **Canvas 命令重放 + 触摸全链路，Android 腿**：最小 View 壳 `onDraw` 从 C 侧拉一帧命令缓冲重放 + 文字度量经 JNI 往返 + JNI 触摸事件回灌 + Android 15 的 16 KB 页对齐；先把命令缓冲形态与度量缓存口径钉死，再铺开控件。鸿蒙侧不用探，照抄 MoUI 已验路径：XComponent surface 唯一来源、滚轮走 UIInputEvent、剪贴板读走 ArkTS PasteButton。
   - PasteButton：鸿蒙的系统剪贴板授权按钮组件。

## 里程碑

探针 3 → Android Canvas 绘制后端与系统文字栈适配：`render` 加 Canvas 命令录制后端，`text` / `win` 加 `WM_STUB_ANDROID` 分支 → `examples/hello` 跑上真机 → 触摸/IME/生命周期模型批 → 按同一清单铺下一平台。鸿蒙批次的构建打包借 MoonOHOS 的 HAR 工具链，不自己造 hvigor 集成。每步按流程走 roadmap / TODO 流转。

## 不做什么

- 不自带文字栈与字体文件：测量、栅格、整形、字体匹配全走系统；不再 vendor FreeType / HarfBuzz。
- 不另起渲染管线：绘制交给 Android 系统 Canvas，与原生 View 同层合成。
- 不在移动端保留任何桌面 shell 能力。
- 桌面侧现有构建、测试、门禁一行不改——移动端全部工作发生在新桩分支与壳工程里。
