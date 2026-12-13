# 脚本执行层与 web 前端换轨:方案空间与尽调清单

2026-12-08 立档。起因:真机复验热更批(SH-1.x)时用户提出「不再做自己的 mbt 子集,考虑 js 后端或 wasm 后端,但需要补一个 web 的前端(组件渲染)」。本文档盘点方案空间、与既有定案的冲突面、拍板前要核实的技术事实;**不改变任何既有定案**,确认立项的方向按流转规则进 roadmap「已规划」→ TODO.md 再动手。

- mbt 子集:dev 热更用的受限 MoonBit 表达式文法——字面量 / Store / 算术比较 / if / `tx`·`tr` / 插值,由 `gui/mngdev/mng_eval.mbt` 的 AST 求值器解释执行。
- wasm / js 后端:把同一份源码编译成浏览器虚拟机可执行的模块(wasm)或 JavaScript,而不是原生机器码。
- web 前端(组件渲染):组件树不在桌面原生窗口里自绘,改为在**纯浏览器**里渲染的一套落点。

## 2026-12-08 用户取舍(当日讨论定档)

- 否 Canvas 2D 落点、否全 JS 换语言(C 档)、否嵌入式 wasm 引擎(B1,理由:dev 与发布环境不同,违「Dev 初始页面必须 AOT 同路径」红线)。
- 倾向:**浏览器 + DOM,定位为第三交付端**(不是 dev 专用载体)——桌面 native 与 web DOM 两端各自「端内 dev/release 同环境」,红线两端都不破;热更满血体验由 web 端天然承载(Vite/HMR 一类),桌面端 mngdev 照旧。
- 一致性档位:**网页级一致性**——同一页面在各浏览器间的差异形态:布局结构与控件行为零显著差异(设门禁),绘制细节允许「浏览器形」(如 Chrome 与 Safari 的字体渲染之差)。门禁用语义快照对拍(native 与 DOM 各出一份 `a11y_last_frame()` 树读数,对快照不对像素);逐像素对拍器只管 native 内部,两层对拍不打架。

## 2026-12-09 用户终裁(热更线定死 + web 端定位收窄)

- **上游 native hot reload 判死**:大概率不会有,「等上游」前提作废——A 档关闭。
- **自建 mbt 子集弃**:`mng_eval.mbt` 受限求值器与文法检查不再投入,后续批随桌面热更一起移除代码。
- **桌面热更降档**:不再测试(SH 批停测),后续批移除代码;**以后热更只在 web 端**。热更的定位是**界面调试**,不是功能测试——功能测试照旧走 `moon check` / `moon test` 与真机清单。
- **web 端定位收窄**:只做**纯浏览器交付端**——用途仅两个:①没有原生环境时的交付面(浏览器直达)②开发时的界面热更载体。**桌面与移动全部原生自绘,不考虑 WebView 壳**(不用 WebView 包出「web 版桌面/移动应用」);`gui-webview` 模块的定位不变——它是「应用内嵌网页」的库能力,与「用 web 渲染应用界面」无关。
- **模板语法长期共存**:`.mng` 模板(生产形态)与手写声明式 API 长期共存,如 Vue 的 `.vue` 文件与 render 函数——模板是生产能力,不是热更机器的一部分;`mng new` / `mng build` / LSP / VSIX 生产链照常推进。
- 构建隔离原则(自被删的 mngdev 架构宪法收编一句):**发布产物不带 dev 依赖**——`mng package` 只收生产运行时与生成码,热更专用模块不进发布面。

## 一句话结论

定档主推 **B2 · DOM 落点(web 交付端)**——MoonBit 不换语言,`js`/`wasm-gc` 目标进浏览器,DOM 映射器只做语义翻译,浏览器接管排版绘制;一致性取网页级档位,不逐像素;桌面热更线降档收尾;尽调全过后立项。

> **已立项(2026-12-09)**:尽调点 1/2/3 全绿,方向按流转进 roadmap「已规划 · web 交付端」;**完整设计批先行**(用户拍板)——patch 协议、控件 DOM 组件清单、语义快照对拍通道、mng dev web 形态、系统接口不支持提示 stub,设计批清单见 TODO.md;尽调点 4(dev 全链耗时)/5(语义快照对拍)随设计批做。设计文档落位 proposals/(扁平一层,名待定)。

## 动机:自建子集的成本实况

- 现状三件:`mng_dev.mbt` 890 行(热更协议 + applier)、`mng_eval.mbt` 350 行(受限求值器)、`mng_style_data.mbt` 579 行,配套 `mngkit/expr.mbt` 文法检查;受限文法内表达式 HOT 亚秒,文法外一律 COLD 重启(原方向文档 B1 冻结线,文档已删,git 历史 2026-11-26)。
- 被 删 的 mngdev 架构宪法(《MNG 开发体验与发布构建隔离架构建议 v1.1》,git 历史 2026-11-26)§10 两条预警正中要害:
  - 「完整 MoonBit 脚本动态执行不是简单扩展几个 AST 节点;需要定义 FFI、异步、类型表示和外部资源的边界」——阶段 4 的字节码、语法扩展、Parity 回归是长尾无底洞。
  - 「Dev/Release 语义漂移——两个后端如果独立实现语义,可能出现开发环境正常、发布版本行为不同」——求值器与 AOT 生成码是**两套实现**,每扩一个语法都要三处对齐(求值器、文法检查、生成码)再加防漂移测试。
- 用户判断「不再做」:止损,不是任性。

## 方案空间:三档

### A · 等上游 native hot reload——**2026-12-09 判死关闭**

- 内容(原案):受限文法将就,COLD 重启自动回改动页兜底,等 MoonBit 上游真代码热换落地后整条链降级。
- **关闭理由**:用户判上游大概率不会有;且自建子集同日判弃,「将就的受限文法」与「等来的升格」两个前提同时不成立。

### B · MoonBit 自身编 wasm/js(不换语言)

- 内容:moon 官方 `--target` 就有 `wasm / wasm-gc / js / native / llvm`。script 段与模板生成码不再走自建求值器,改编译到 wasm/js 由现成虚拟机执行;release 照旧 native AOT。
- 关键优势:**语义对齐从「自建求值器 vs 生成码」升级为「MoonBit 编译器同一前端收口」**——架构文档最担心的 Dev/Release 语义漂移直接消失,`mng_eval.mbt` 与文法检查整个删除,HOT 覆盖面从受限文法扩到「MoonBit 语言能写什么」。
- 两个子档:
  - **B1 · 嵌入式 wasm 运行时**:native 进程内嵌 wasm 引擎(wasmtime / WasmEdge 一类,走 C 桩),热更 = 重编 script 到 wasm + 实例替换。渲染端不动,改动面最小;难点是**状态保活跨 wasm 边界**(SH-1.2 滑杆拖到 70 改结构仍 70 的口径,实例替换后状态怎么续)与宿主函数(控件操作)跨边界注册。
    - **2026-12-08 用户否决**:dev 与发布环境不同——dev 走 wasm 引擎、release 走 native AOT,违架构文档「Dev 初始页面必须 AOT 同路径」红线。
  - **B2 · web 交付端(DOM 落点,定档的主推档)**:不再定位「dev 专用载体」,改为**第三交付端**——web 端 dev 与 release 同环境(都 js/wasm + DOM),桌面端 native 自绘照旧,两端共享 UI Core;热更满血由 web 端天然承载(Vite/HMR 一类)。**桌面端热更线 2026-12-09 判降档收尾**:SH 批停测,后续批随子集一起移除代码——桌面端不再有热更机器,热更只在 web 端。形态与一致性档位见下文「web 前端的落点」一节。
- 与 mygo 对标的关系:原生差异化(性能、体积、无障碍三桥)在桌面端全保留;浏览器多出「在线 playground / 文档站内嵌可交互示例」的增益位。

### C · JS 全栈 + web 前端(换语言)——**2026-12-08 否决**

- 内容(原案):script 段换 JS/TS,组件渲染落 DOM/Canvas,桌面出 WebView 壳,浏览器可直接打开;dev 热更天然全 HOT(Vite/HMR 一类生态现成)。
- 否决理由:模板链的 LSP / moon check 回投、类型安全全重做;自绘控件库、无障碍三桥、IME 三通道这些成果在 web 端要重铺;「让原生 DX 与 web 持平」主战略实质反转;真机用例体系大半重排。

## 「web 前端(组件渲染)」的落点:DOM 映射(2026-12-08 定档,Canvas 档否决)

### 架构定位:第二落点,不是第三种光栅器

按 `渲染架构演进建议.md` 的框架,渲染拆「生成像素 + 呈现」两个问题,软光栅与 GPU 是两个 Renderer;**DOM 不生成像素,是把两个问题一起外包给浏览器**(排版、光栅、文字、合成、上屏全浏览器管)。正确挂法:

```
UI Core(MoonBit:控件语义 / 状态 / 事件 / Store / 18 标签)
   ├── native 落点:统一绘制语义 → Painter(软光栅)/ RenderCtx(GPU)→ Present
   └── web 落点:语义映射器 → DOM 树(浏览器接管排版绘制)
```

DOM 映射器不实现 `Painter`/`RenderCtx` 接口,只做**控件语义 → DOM 元素 + 样式的翻译**。借该文档的宪法句式:**不要把 DOM 变成另一套 GUI**——复用 UI Core,不自建平行体系。

### 利好(不是从零造)

- 布局:交给浏览器 flexbox——roadmap 已定案「与 web flexbox 同口径」、yoga 本身即 web 布局引擎提取的产物,DOM 落点是让布局语义回家。
- overflow:「对齐 web 的 overflow: visible 口径」已定案。
- 样式:`<style>` 段本就类 CSS,`style-css-expansion.md` 提案在档。
- 无障碍:DOM 端走 ARIA,浏览器读屏链路现成。

### 一致性档位:网页级一致性

同一页面在各浏览器间的差异形态,即本落点与 native 的一致性目标:

- **刚性·布局结构**:同一 UI Core 状态两端布局骨架一致——线对齐、区块不错位、字号档位同序列;门禁 = 语义快照对拍(两端各出一份 `a11y_last_frame()` 树读数,对快照不对像素),显著差异为零。
- **刚性·控件行为**:点击、滚动、键盘、焦点序、状态转换语义一致;同入语义快照与行为用例。
- **弹性·绘制细节**:抗锯齿、字距、阴影插值、动画曲线允许「浏览器形」——如同 Chrome 与 Safari 渲染同一页面的字体细节差;不设像素门禁。

已知要逐个定档的缝:滚动行为——DOM 端默认浏览器滚动,native 是自写弹簧惯性,两端节奏天然不同;接受浏览器形或 DOM 端接管自滚(overflow: hidden + 自实现,虚拟列表复杂面已有),落点设计时逐个定。

### 成本(拍板前的心里有数)

- 18 个内置控件的 DOM 组件 + 一套「状态变更 → DOM patch」协议,是工作量主体;不是第二个光栅引擎。
- 文字排版浏览器代管:与 native 的 CoreText / DirectWrite 是「浏览器间差异」级,归入弹性层,不追像素。
- CJK 整形、字体回退由浏览器负责,是减项不是加项。

## 与既有定案的冲突与联动清单

1. 热更线(原方向文档 B1 冻结线,文档已删):**2026-12-09 终裁替换**——上游判死、自建子集弃、桌面热更降档收尾(停测 + 后续批移代码),热更只在 web 端;web 端是 B2 落点的一部分,桌面端无热更机器。
2. 主战略「让原生 DX 与 web 持平」:B2 兼容且增益(在线 playground);桌面原生差异化全保留。
3. 模板语法与声明式 API **长期共存**(2026-12-09 终裁):如 Vue 的 `.vue` 与 render 函数——模板是生产能力,`mng new` / `mng build` / LSP / VSIX 生产链照常推进,不随热更降档而废弃。
4. `mobile-port.md`(2026-12-09 同步):**移动端不考虑 WebView 壳**,自绘移植路线是唯一路线(原探针清单 FreeType/HarfBuzz/IME 全部有效);web 端(纯浏览器)与移动端(自绘)共享同一套 UI Core 但交付形态互不相干。
5. `渲染架构演进建议.md` 是渲染方向唯一准绳(2026-12-09 定案:mbt-core 定义组件、各环境对接层渲染);GPU 显示列表是 native 环境内部的事,web 环境走 DOM 映射;对拍基建两用(native GPU vs CPU、native vs web)。

## 拍板前尽调点(全部不改代码)

1. **MoonBit wasm-gc / js 后端成熟度**(地基)——**✅ 已验(2026-12-09,探针 `experiment/web_probe/`)**:三目标构建全通,core_check 10/10(字符串含 emoji 的 UTF-16 双码元口径、Map 字面量、StringBuilder、Option/Result、parse 族 raise 语义、10 万数组 GC、struct mut 字段);js FFI 4/4;wasm-gc host import 通道通。详见下文「尽调点 1 读数」。
2. **DOM 映射最小原型**——**✅ 已验(2026-12-09,探针 `experiment/web_probe/dom_patch/`,真浏览器)**:真 document 建树一次挂载 → MoonBit 闭包注册进 js 事件系统 → 程序化三次真 click → 状态变更只对绑定节点 `set_text` → 文本「点击 3 次」正确;patch 前打的 `data-probe` 属性三次点击后存活——**patch 是原位更新、节点未重建,增量闭环成立**。详见下文「尽调点 2 读数」。
3. **gui-webview 定位核对**(2026-12-09 收口):web 端定位收窄为纯浏览器、桌面与移动不考虑 WebView 壳——`gui-webview` 模块(WebKitGTK / WebView2 / WKWebView)是「应用内嵌网页」的库能力,与「用 web 渲染应用界面」无关,**B2 不依赖它**,本条尽调不再需要。
4. **dev 全链耗时**:改 .mng → 编 js/wasm → 浏览器生效的端到端时间,要对齐「亚秒」体感,超了就要拆分编译面(script 段独立编)。
5. **语义快照对拍可行性**:DOM 端能否产出与 `a11y_last_frame()` 同构的树读数(id/父/角色/几何),两端对拍门禁的取数通道。

## 尽调点 1 读数(2026-12-09,探针 `experiment/web_probe/`)

1. **三目标构建全通**:纯 core 探针 `core_check` 在 native / js / wasm-gc 各 **10/10**——`moon run --target js` 与 `--target wasm-gc` 都是 moon 内置宿主直接跑;模块 prebuild 在 js / wasm-gc 目标下不炸。
2. **js FFI 形态**(core 同款,`bench/monotonic_clock_js.mbt`):`extern "js" fn 名(参) -> 返回 = #| js箭头函数源码`;自定义 `type X` 直接作 js 对象的 opaque 句柄;js_entry **4/4**——String 双向往返(中文 + emoji)、对象引用回传后继续调方法、Double 精度往返。**这是 B2 DOM 映射器的命脉通道,验证成立。**
3. **FFI 源码坑(已踩记档)**:js 源码写 `=> { expr }` 是 JS 语句块、无 return 即 undefined——必须表达式体或显式 `return`;ff 场景错误表现为读回 undefined。
4. **wasm-gc FFI 形态**(core 同款,`async/tls_util`):`#unsafe_skip_stub_check` + `extern "wasm" fn = "模块名" "导入名"`;宿主侧 importObject 要**同时提供自定义模块与 spectest**(moon 运行时逐字符打印走 spectest.print_char);moon 内置宿主不认自定义 import——走 `moon build` 产物 + 宿主胶水(探针 `host.mjs` 即模板)。Int 通道 PASS。
5. **wasm-gc String 过界读数(定案级)**:`extern "wasm"` 签名可带 String(编译通过),但宿主 JS 拿到的是**宿主侧不可读的不透明 GC 对象**(typeof=object、JSON.stringify=undefined)——字符串过界要 wasm 侧导出 string→bytes 辅助做编解码桥;**js 目标字符串免费互转。B2 的 web 交付端定 `js` 目标优先**。
   - 性能口径(2026-12-09 用户问定):js 目标丢的是**计算性能上限**(纯计算场景 wasm 才是主场),不是能力;GUI 界面层的瓶颈在浏览器排版与 DOM 操作次数,MoonBit 侧只剩轻逻辑,两目标差距感知不到。js 与 wasm-gc 是同一份 UI Core 的两种 `--target` 构建参数——web 端将来要扛重计算时切 wasm-gc 补字符串桥即可,上层零改动,不构成架构锁定。
6. **体积( debug 档)**:js 8.5 KB / wasm-gc 10.4 KB——量级健康;release 档与含 UI Core 的真实面另测。
7. **core API 口径备忘**:`Map` 字面量 `{ "a": 1 }`(无 `Map::from`);`derive(Show)` 已废,用 `#derive(Debug)`;`StringBuilder()` 非 `::new`;parse 族全 `raise`(`@str.parse_int` 在 `moonbitlang/core/string`),函数带 `raise`、调用方 `try` 包裹。

## 尽调点 2 读数(2026-12-09,探针 `experiment/web_probe/dom_patch/`,真浏览器)

1. **闭环成立**:真 `document` 建树一次挂载 → MoonBit 闭包注册进 js 事件系统(`addEventListener`)→ 程序化三次真 `click()` → 闭包捕获的 mut 状态跨边界递增 → patch 只对绑定节点 `set_text` → 文本「点击 3 次」正确。事件回调过界与 patch 闭环由同一读数证明。
2. **增量证据**:patch 前给文本节点打 `data-probe="keep-me"` 属性,三次点击后属性存活——**patch 是原位更新、节点未重建**。
3. **patch 协议初读**:最小面(单绑定)节点级 `set_text` 即够,无需 diff;children / v-for 的结构 patch 粒度留到 DOM 映射器设计时定。
4. **工程形态**:`moon build --target js` 产物 9.2 KB 自包含单文件,html 一行 `<script>` 引入即用;`file://` 被浏览器安全策略拒,本地 http 服务即可(探针 index.html 头部注释有完整跑法)。
5. **验证形态备注**:真浏览器验证用 browse 工具驱动本机 Chrome 完成(navigate + eval 读 DOM 断言),属技术可行性尽调;应用级视觉与交互验收仍归用户真机,不变。
6. **挂载时机铁律(2026-12-19 复测抓出)**:宿主 html 必须显式 `<body>` 且脚本放 body 内——极简 HTML 无 body 内容元素时,HTML 解析器把 `<script>` 全归 `<head>`,执行时 `document.body` 为 null,挂载直接 TypeError;且产物页被浏览器缓存后改版不会生效,验证必须带时间戳参数硬刷新。正式 B2 映射器设计时挂载点生命周期(挂载时机、挂载点元素、多实例挂载)要作为设计项显式定。

## 成本模型终版(2026-12-09 终裁后)

| 档 | 状态 | 说明 |
| --- | --- | --- |
| A 等上游 | **判死关闭** | 上游大概率不会有;子集同日判弃,前提不成立 |
| B1 嵌入 wasm | 否决 | dev/release 环境不同,违 Dev-初始-AOT 红线 |
| **B2 · DOM 落点(web 交付端)** | **定档主推** | 主体工作量 = 18 控件 DOM 组件 + 状态→DOM patch 协议 + 语义快照对拍门禁;不是第二个引擎 |
| C JS 全栈 | 否决 | 换语言、战略反转、用例体系重排 |

**「不重」的三条边界**(防 Flutter 化):不自建引擎(排版/光栅/文字/合成外包浏览器);只做语义映射(DOM 映射器是翻译器不是绘制器);不逐像素一致(网页级一致性档位,见「web 前端的落点」一节)。

## 流转口径

- 尽调点 1~5 可作为独立小批启动(探针形态,归 `experiment/` 或最小验证模块);全过后 B2 进 roadmap「已规划」→ TODO 动手。
- 桌面热更遗留收尾已定(2026-12-09):SH 批停测(测试用例已标注)、桌面 mngdev 热更代码已于 2026-12-13 移除、对外手册同批改毕;`mng dev` 以 watch 重启形态保留(无热更);「发布产物不带 dev 依赖」原则继续有效,由 `mng package` 门禁承载。
