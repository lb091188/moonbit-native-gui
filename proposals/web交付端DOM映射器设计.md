# web 交付端 DOM 映射器设计

2026-12-09 立档,B2 立项后的完整设计批产出。方向、取舍与尽调读数见[脚本执行层与web前端换轨.md](脚本执行层与web前端换轨.md);本文只做实施设计,不重复论证。实施批按本文第八节切法开工。

- DOM 映射器:把控件树翻译成浏览器页面元素的一层,只翻译语义与结构,不自己画像素。
- 语义快照:帧尾把控件树读成一串「谁、什么角色、什么状态、什么文字」的表格读数,读屏与对拍共用。

## 一、架构总览

环境对接模型(渲染定案原话):mbt-core 维护组件的 core,web 与 mac / win / linux 同为对接环境。web 端对接件落 `gui/web/` 新包,与 `gui/shell` / `gui/win` 同层,分三个子件:

| 子件 | 职责 | 对应自绘端 |
| --- | --- | --- |
| `webshell` | 事件桥、帧驱动、页面生命周期 | `gui/shell` + `gui/win` |
| `dommap` | 控件树 → DOM 树翻译、Style → CSS、帧尾语义 diff → patch | `gui/render`(职责对应,机制不同) |
| `sysweb` | sys 接口的 web 形态:能力探测 → 提示 → 安全值 | `gui/sys/sys_stub.c` |

子件落位补充(sysweb 实现形态,2026-12-14 定):sys 的 web 形态**不是独立重写一层接口**——能力降级由 `gui/sys` 自身的 js 目标降级 ffi 承担(不可用接口返回安全值),「页面内 toast 提示」经 webshell 安装的提示钩子出声(钩子槽定义在 sys 包内、web 侧安装,core 不反向依赖 web);`gui/web/sysweb` 只放 web 原生能力的接通面(`open_url` 走 `window.open`、系统深浅走 `prefers-color-scheme` 媒体查询)与能力登记表。dommap 内部按 dom-ffi(`extern "js"` 薄封装)/ css(Style→CSS 序列化)/ map(树翻译与 patch)三段组织文件。

### 五个关键定案

1. **布局归属浏览器**。自绘端是 yoga-mbt 每帧算坐标写 `w.rect`、光栅按坐标画;web 端不跑 yoga、不算坐标,布局全部交给浏览器 CSS 排版。
   - 依据:「不自建引擎」红线——若 web 端仍跑 yoga 喂 DOM 坐标,等于把自绘引擎塞进浏览器。
   - 对齐性:yoga 本身就是 flexbox 实现,`Style` 的 flex 字段(方向 / 对齐 / gap / 尺寸)与 CSS flex 同源,翻译面天然对得上。
   - 代价与放行:yoga 与浏览器排版在边缘细节(文本换行宽度、基线对齐)有差异,按「网页级一致性」档位属「浏览器形」放行,不设门禁。
2. **映射器不是 Painter 第三后端**。`Painter` 的双后端(Cairo / 纯光栅)是像素层;DOM 不画像素,映射器挂在 widget 层做树翻译。`on_draw` / `on_render` 自绘控件在 web 端整体降级,见第三节「降级面」。
3. **patch 源是帧尾语义 diff,不是信号直连**。web 端保留「帧」概念:`requestAnimationFrame` 每拍做一次语义 walk,diff 出变更批,一次性 apply。
   - 不选信号直连的理由:直连要在每个 Store 绑定闭包里挂钩,侵入组件层全部闭包;帧尾 diff 只需在树 walk 一处观测,与自绘端 `paint_frame` 的架构位对齐。
   - 不选全量重建的理由:探针实测 patch 原位更新、节点未重建,DOM 状态(焦点、滚动位、输入光标)跨帧保留是体验底线。
4. **动画走同一张表**。中央动画登记表(`gui/ui/anim_clock.mbt`)在 web 端蹭 `requestAnimationFrame` 帧,与自绘端蹭显示器刷新回调同位;表空即停的口径不变。gif / 轮播 / 图表涟漪迁入表的组件,web 端零改造复用。
5. **窗口模型降级单根**。第一刀一个页面根容器对应一个 `WindowHost`;`mount_window` 多窗、`open_popup` 跨窗弹层在 web 端降级为同页浮层,不另开浏览器窗。多窗等价面(每窗独立路由 / 焦点栈)后续批按需补。

### 目标面条件化(第 0 刀机制核实——2026-12-14 已验,结果回写)

**机制核实**(本机 moon 0.1.20261207 探针实测,非纸面推断):

1. `extern "c"` 在 `--target js` 下是**硬错误**(E4156 `extern "C" is unsupported in js backend`)——js 目标下每一处 FFI 声明都必须有 MoonBit 替代实现。
2. 依赖 `supported_targets = "native"` 的包时,js 目标构建计划直接失败(`Selected backend 'js' is incompatible with the dependency graph`)——core 依赖闭包里的每个包都要开放 js。
3. **同包文件级目标分流成立**:`options(targets: { "a_native.mbt": ["native"], "a_js.mbt": ["js"] })` 把 `extern "c"` 声明挪进 `_native.mbt`,`_js.mbt` 写同名同签名的 MoonBit 降级函数,双目标各自编译通过、运行读数各归各(探针 native 42 / js 1)。这是本设计唯一的 FFI 处理机制,不改包结构、不建平行走廊。
4. `native-stub` 的 C 桩在 js 目标下**被忽略不编**——包内带 C 桩不妨碍开放 js。
5. js 产物是**自包含单文件**(默认 esm 格式 `main.js` + sourcemap,一行 `<script>` 引入即用;格式可配 iife / cjs)。
6. `--moonbit-unstable-prebuild` 在 js 目标下**不执行**(2026-12-14 冷缓存对照实测:native 构建执行、js 构建不执行,缓存也不跨目标复用)——「没有原生环境时的交付面」不受 C 工具链牵连,prebuild **无需改动**,此前的「须短路」判断作废。

**事实修正(对本节原稿的关键纠偏)**:`base` / `widget` / `ui` / `style` / `theme` 并非零 FFI 的纯 MoonBit 包——`widget` 依赖 `shell` / `win` / `render` / `text` / `sys`(`WindowHost` 持 `@shell.Session`、`Widget` 持 `@render.Painter` 闭包签名与 `@render.Bitmap` 槽、`@yoga.Node`),`style` 依赖 `yoga` / `text`(`FontWeight`)/ `render`(`BlendMode`)/ `shell` / `theme`,`theme` 依赖 `render` / `sys` / `text`。逐文件实测的真实分布:**core 语义包(`base` / `i18n` / `input` / `icons` / `theme` / `style` / `widget` / `ui` / `router`)自身零 `extern "c"`**,全部 FFI 集中在 `win`(149) / `sys`(69) / `render`(53) / `text`(26) / `shell`(6) 及 `dbus` / `inspector` / `wayland`;`yoga-mbt` 是纯 MoonBit Flexbox 实现(零 FFI)。所以「core 不变」成立——core 语义包源码不动,只需开放 `+native+js`;工作面集中在五个底层包的 FFI 声明按目标分流 + js 降级实现,与「win / shell 的原生 FFI 面留在 native 目标包」合并成一句:**FFI 声明文件 `targets: ["not", "js"]` 排除出 js 编译,js 侧同名降级文件补位**。`native-env`(gui 的 moon.mod 依赖)与 `moonsqlitefile` / `mdparse` / `moonbitlang/x` 的 js 支持面随第 0 刀逐个核实(`mdparse` 已声明 `js+wasm+wasm-gc+native`,`moonsqlitefile` 纯 MoonBit)。

## 二、patch 协议

patch 的输入是帧尾语义 walk 的 diff,输出是三档 DOM 操作批:

| 档 | 触发 | DOM 操作 | 例 |
| --- | --- | --- | --- |
| 文本 | `text` 列变更 | `textContent` 原位写 | `text_dyn` 信号、表格单元格值 |
| 属性 | `state` / `value` / class 变更 | 属性写 + class 增删 | 勾选态 `aria-checked`、按钮变体 class、进度 `value` |
| 结构 | 子节点增删挪 | 元素建 / 删 / 按 key 挪位 | `for_list` 增删行、`when` 分支切换 |

定稿口径:

1. **keyed 对号**。`for_list` 带 key 的列表,结构档按 key 对号入座,不做整列重建;无 key 的 children 按位置对齐。与模板 `v-for` 的 key 语义一致,两端一把尺。
2. **when 显隐走 display 切换**。`when` / `when_store` 分支切换映射为 class 切换(显 / 隐两档),DOM 节点保留——切回时输入框内容、滚动位不丢。
3. **hover / focus 不进 patch**。悬停与焦点态由 CSS `:hover` / `:focus` / `:focus-visible` 原生接管,鼠标态细节属「浏览器形」放行;键盘焦点环样式进第四节的全局样式单。
4. **几何列不参与 diff**。语义 walk 不读 `x / y / w / h`,布局变化不产 patch——浏览器排版自己消化,映射器零感知。
5. **单帧合批**。一拍 diff 出的操作攒齐后经 `DocumentFragment` 一次性 apply,避免半帧抖动。
6. **探针已验面**:单绑定节点级 `set_text` 闭环、原位更新、节点未重建(见提案尽调点 2 读数)。children 结构 patch 粒度本节定死,不再留待设计。

## 三、控件 DOM 组件清单

以 `gui/ui` 实际构造器为准(约 40 个,roadmap「组件」章同源),按家族归组定映射。四列含义:DOM 元素选型 / ARIA 语义 / 行为映射 / 放行的「浏览器形」。

- ARIA:浏览器无障碍接口的角色标注体系,读屏软件靠它认控件;与自绘端 `Widget.role` 同源。
- 「浏览器形」:同一控件在浏览器里允许长得不一样的细节,不设门禁。

### 第一刀面(hello 级,批 1)

| 家族 | DOM | ARIA / 语义 | 行为映射 | 放行项 |
| --- | --- | --- | --- | --- |
| 容器 `view / col / row / panel / card` | `div` | `group` 或无名 | flex 方向 / gap / padding 由 Style 翻译 CSS | 无 |
| 文本 `text / text_dyn / divider / link` | `span` / `hr` / `a` | `text` / `link` | `text_dyn` 走文本档 | 字体渲染细节 |
| 按钮 `button 五变体 / icon_button` | `button` | `button` + `name` | 变体进 class;`on_click` 接 `click` 事件 | 原生按钮观感 |
| 图标 `icon / iconfont` | 内联 SVG 或图标字体 | `img` + `name` | 图标资产出 SVG 精灵,见下 | 单色滤镜差异 |
| 布局 `split / scroll_view` | `div` 分栏 / `overflow` 容器 | 无 | 滚动交浏览器原生 | 滚动条形态、惯性档 |

图标资产:自绘端图标是字体 / 矢量双轨;web 端第一刀用 SVG 精灵(一页一个 `<svg><symbol>` 块,控件引用 `<use>`),不引入运行时图标库依赖。落地修订(2026-12-15):精灵改为**页面运行时注入**(icons 数据本就在页面 MoonBit 运行时,Mapper 挂载时 innerHTML 注入 803 symbol,千分坐标 viewBox 原样消费,省一条构建链);icon 控件经 Widget 语义槽(图标序号 + 盒子边长)产 `<use>`;svg 元素必须 `createElementNS`(HTML 命名空间的 "svg" 是 UnknownElement,实测踩档)。

### 表单与输入(批 2)

| 家族 | DOM | ARIA / 语义 | 行为映射 | 放行项 |
| --- | --- | --- | --- | --- |
| `input` 单行 / 密码 | `input`(`type=text/password`) | `textbox` + `aria-readonly` | Store 双向接 `input` 事件 | 输入法组合过程形态 |
| `textarea` | `textarea` | `textbox` multiline | 同上 | 同上 |
| `checkbox` | `input type=checkbox` + label | `checkbox` + `aria-checked` | Store 接 `change` | 勾选符形态 |
| `radio_group` | `input type=radio` 组 | `radiogroup` / `radio` | 同名组互斥交给原生 | 圆点形态 |
| `switch` | checkbox + class 样式轨 | `switch` / `checkbox` 降级 | 同 checkbox | 轨道动画节奏 |
| `slider` | `input type=range` | `slider` + `aria-valuenow` | step 量化翻译 | 拇指形态 |
| `stepper` | 三格容器(两 button + input) | `spinbutton` | 复用步进逻辑,事件接原生控件 | 无 |
| `select` | 第一刀 `select` 原生,后续批弹层版 | `combobox` | 候选 / 清空接原生 `option` | 弹层观感大放行 |
| `rate / color_picker` | button 组 / `input type=color` | `slider` / 取色降级提示 | rate 悬停预亮走 CSS | 色板观感 |
| `form / form_item / validate` | `div` + label | `form` / 错误文案 `aria-describedby` | 校验逻辑纯 MoonBit 复用 | 错误提示形态 |
| 日期时间五件 | `input type=date / datetime-local` 等 | `datepicker` | 第一刀原生输入,`calendar` 月历控件走自绘树翻译 | 观感大放行,只保语义 |

### 导航与浮层(批 3)

| 家族 | DOM | ARIA / 语义 | 行为映射 | 放行项 |
| --- | --- | --- | --- | --- |
| `tabs` | `div[role=tablist]` + tab / panel | `tab / tabpanel` | 选中 / 显隐走属性档 | 下划线动画 |
| `segmented / steps / breadcrumb / pagination` | 容器 + button 链 | 各自 role | Store 驱动属性档 | 无 |
| `menu / menu_sections / context_menu_for` | `div[role=menu]` + item | `menu / menuitem` | 选中态属性档 | 菜单浮层观感 |
| `tree` | 嵌套 `ul[role=tree]` | `tree / treeitem` | 展开态属性档 | 缩进符形态 |
| `popover / dropdown / tooltip` | 绝对定位 `div` | `dialog / listbox / tooltip` | 开合走结构档 | 定位动画 |
| `dialog / message_box` | `dialog` 元素 + `::backdrop` | `dialog` + 模态语义 | 原生焦点圈禁 | 遮罩观感 |
| `toast_layer` | 顶部容器 + item | `status` | 堆叠 / 自动消散逻辑复用 | 消散动画 |
| `alert / result / empty / tag / badge / avatar / statistic / timeline / carousel / descriptions / collapse / transfer` | 容器 + 文本组合 | 对应 role | 全部走三档通用面 | 各自观感 |

### 表格与虚拟化(批 3 后半)

- `table`:`table / thead / tbody` 原生,斑马纹走 class,列宽拖动与排序逻辑复用 MoonBit 侧,排序结果走结构档 keyed。
- `virt_list / table_v / sticky_list`:第一刀不做行虚拟化——浏览器自己扛 DOM 滚动,万行级页面是否需要虚拟化、用 `content-visibility` 还是逻辑虚拟,批 3 实测读数后定,不在本设计预答。

### 降级面(第一刀统一口径)

`on_draw` / `on_render` 自绘控件(`code_view` / `terminal` / `chart` 19 种 / GPU 画布 / `mdview` 富文本段)在 web 端**整族降级**:占位框 + 提示条,走第五节同一通道。
- 依据:这些控件的内容是像素绘制语义,DOM 翻译无源;图表转 SVG、终端接 xterm 形态、mdview 转 HTML 都是各自后续批,不进第一刀承诺面。
- `mdview`:降级第一版渲染纯文本段落结构(标题 / 段落 / 列表 role 保语义),富文本样式与代码块高亮后续批。
- `code_editor`:第一刀等同 `textarea` 降级,编辑器特性后续批。

## 四、语义快照对拍通道

自绘端已有 `a11y_last_frame()`:帧尾 DFS 前序,13 列 TSV(`id, parent, enabled, role, name, state, value, text, x, y, w, h, kind`),存进程级 `g_a11y_last`。web 端对拍通道与此同源:

1. **web 端出快照**。dommap 帧尾语义 walk 顺路产出同格式 TSV——walk 本来就逐节点读 `id / parent / role / name / state / value / text`,对拍数据零额外成本;`x / y / w / h` 四列填 0(几何不参与),`kind` 填组件名。出口:`window.__natigui_a11y_tsv` 挂 window,测试钩子读。
2. **门禁列**。对拍只对 8 列:`id / parent / enabled / role / name / state / value / text`——树结构(父子)与控件语义(角色 / 状态 / 值 / 文字)是刚性面;几何 4 列与 `kind` 列不比对,布局差异按「浏览器形」放行,`kind` 是自绘端内部调试列。
3. **对拍器形态**。落 `gui/uitest` 同族(仓库既有无头 UI 断言包):两端各跑同一页面构造脚本 → 各出 TSV → 列裁剪后逐行对拍,首个差异行报「哪列哪值哪端」。native 端由无头桩出,web 端由 js 目标构建产物在本地无头跑(浏览器驱动形态实施批定:playwright 一类或手工 eval)。
4. **容差口径**:八列零容差——语义面必须两端一字不差;唯一例外是 `text` 列的换行归一(两端换行符差异折成同一形态再比)。

## 五、系统接口 stub 策略

用户定档:不支持的功能提示不支持就好,不崩。统一通道:

1. **能力探测**:`@web.capability(name) -> Bool` 单源登记,sys 每个接口挂自己的能力名。
2. **调用降级三步**:不可用接口 → 页面内 toast「当前环境不支持:xxx」→ 返回安全值(Option::None / 空串 / false 按各自签名)→ 不抛不崩。
3. **覆盖面**:探员读数的 A 组全走此通道——文件系统、系统剪贴板、文件对话框、进程、环境变量、监视器、壁纸 / 夜光 / 音量 / 电源 / 打印机、自启、应用清单、浏览器 / 编辑器历史读取、窗口枚举、按键注入、系统信息、更新链、权限、托盘 / 通知 / 全局热键 / 原生菜单栏(shell 侧同口径)。
   - B 组(纯解析换算函数)直接复用 MoonBit 实现,零降级。
   - 剪贴板特例:浏览器有异步剪贴板 API(权限内可用),第一刀仍按「不支持」降级、输入框内部槽兜底(自绘端探测降级机制已有,同口径),异步剪贴板接通留后续批。
   - `open_url`:浏览器环境原生可用(`window.open`),是 A 组唯一反例,直接接通。
4. **实现形态**:js 目标下 sys 的 `extern "c"` 面换成 MoonBit 降级实现(能力登记 + 安全值 + 提示钩子),与 `sys_stub.c` 平行,不改 native 面。

## 六、mng dev web 形态(2026-12-14 定型)

目标体验:`mng dev web` 一条命令在浏览器里看界面、调样式;`mng build web` 出可部署静态产物——dev 与交付共用「web 入口包生成 + `moon build --target js` + 宿主 html 组装」一条构建链。

1. **命令形态**:子命令 `mng dev web [<路径过滤>] [--port <端口>] [--no-open] [--poll-ms <ms>]`,同时兼容 `mng dev <...> --web` 开关写法;静态导出 `mng build web`。web 形态是显式入口,裸 `mng dev` 维持原生窗口现状,不偷换既有习惯。
2. **编译链复用**:模板解析 → 生成码复用模板编译器(`mng gen` 同链),只换构建目标 `--target js`;文件监听复用 dev 的 watch 面(`.mng` / `.mbt` / `moon.pkg` / `moon.mod`)。
3. **产物组装**:js 构建产物 + 宿主 html(显式挂载点,见第七节)+ 组件基础样式单落 `<项目根>/.mng/web/`(不进源码树);mng 内嵌轻量 http 服务(零 Python / Node 外部依赖,端口自动挑),系统默认浏览器开页面,`--no-open` 关自动开。
4. **web 入口包**:dev 与交付均由 mng 生成临时入口包(挂指定页面或全页面清单,零侵入应用工程);页面函数所在包须在 js 目标可达——「页面包与原生壳分离」进 `mng new` 脚手架约定,存量示例随批 0 改造。
5. **热更位(批 1 就带,2026-12-14 用户拍板)**:模板结构改动走「重编 js → 浏览器整页刷新」;**纯 `<style>` 段改动免编译**——dev 侧直出增量 CSS 推给页面原位替换 `<style>` 标签,不重编不刷页、输入框内容与滚动位不丢。红线约束:热更推送的 CSS 与正式构建产出必须出自**同一个 Style→CSS 序列化器**,只换投递通道,dev / release 不漂移。
6. **dev 调试 DX(仅 dev 宿主页注入,不进库产物——「发布产物不带 dev 依赖」红线)**:
   - 节点带 `data-kind`(`ui-button` 这类组件类型)/ `data-comp`(模板原标签)/ `data-widget-id`,`define_class` 的 class 规则与 `:root` CSS 变量直出 `<style>`——浏览器 DevTools 里看到的类、变量、盒模型与 `.mng` 一一对应,调完值直接抄回源码。
   - 编译错误不白屏:经 source map 回映射(`mng map-errors` 同源逻辑)在页面浮层报「文件:行:列 + 信息」,修好保存自动恢复。
   - 可折叠调试浮条:浅 / 深主题一键切(验 `var(--*)` 令牌)、桌面视口预设(800×600 / 1280×720 模拟桌面窗口)、最近构建耗时读数。
7. **耗时读数(2026-12-14 实测回写)**:纯 `<style>` 段改动 → 浏览器生效 = watch 一拍(300ms)+ 页面轮询(400ms)+ 覆盖层叠加,**秒级内,免编译**;模板结构 / 源码改动 → 重编 `moon build --target js` → 自动刷新,**十秒级**(含 gui 全 workspace js 构建,增量后收敛)。热更通道的直拼规则(mngkit 属性对 → CSS)与生成码链(Style 结构体 → style_to_css)的一致性由批 4 对拍钉住。

## 七、挂载点生命周期

探针实测坑(见提案尽调点 2 读数第 6 条):极简 html 无 body 内容元素时解析器把 script 归 head、`document.body` 为 null,挂载即崩。规范定死:

1. **宿主 html 模板**:显式 `<body>` + 显式挂载点 `<div id="natigui-root">` + `<script defer>` 引产物。`mng dev --web` 与手工宿主页共用同一模板,禁止手写裸 script 形态。
2. **挂载时机**:`defer` 保证 DOM 就绪;映射器只挂 `#natigui-root`,不挂裸 body——挂载点显式,不靠解析器猜。
3. **多实例**:第一刀单实例单根;同页多实例留挂载点约定(按 id 后缀)不实现。
4. **卸载**:页面关闭即销毁,无持久面;`beforeunload` 不做保存提示(应用自己的持久化走其逻辑)。

## 八、实施批切法与判据(2026-12-14 按机制核实结果修订,批 0～5 全批已进 TODO.md)

| 批 | 内容 | 判据 |
| --- | --- | --- |
| 0 双目标打通 | prebuild js 下不执行(实测确认,无需改动);`native-env` 等依赖闭包 js 支持面核实;五底层包(win / sys / render / text / shell)FFI 按文件分流 + js 降级;core 语义包与 yoga 开 `+native+js`;`gui/web` 三子件建包 + widget / ui 的 js 驱动接线;hello 页面包与原生壳分离 | native 全门禁零回归;`moon check --target js` core 全包零错误零警告,通过面清单落本文 |
| 1 最小闭环 + mng dev web | webshell(挂载点 + rAF 帧 + 事件桥 + 能力降级提示)+ cssmap(Theme→CSS 变量 / Style→CSS / 组件基础样式单 / SVG 精灵)+ dommap(容器 / 文本 / 按钮 / 图标 / 分隔线 / 滚动 / 分栏,三档 patch)+ Widget 语义交互槽 + `mng dev web` 全量(HTTP 服务 + 报错浮层 + 调试浮条)+ **纯 `<style>` 段免编译热更** | `mng dev web` 起 hello:浏览器出界面、F12 可见 class 与 `:root` 变量、按钮可点且增量更新、托盘等原生面 toast 降级不崩、改 `.mng` 自动刷新、只改样式不刷页不丢输入;全链耗时读数回写第六节 |
| 2 表单批 | 表单与输入全族 + validate(双向绑定接原生控件事件) | components 表单页对拍通过(八列零差异) |
| 3 导航浮层表格批 | 导航 + 浮层 + 表格 + 虚拟化读数 + 降级面占位(chart / terminal / code_view / GPU 画布 / mdview 纯文本);`mng build web` 静态产物 | components 全页(除降级面)对拍通过;静态目录可独立部署 |
| 4 对拍工具批 | 对拍器落 uitest 族 + 门禁接入 CI 形态 + `mng_scenario.sh` dev web 场景 + 文档中英同步 | 双端 TSV 八列对拍进测试命令,差异行可读 |
| 5 增强批 | mdview HTML 化 / chart SVG 化 / 终端接 xterm 形态 / 异步剪贴板接通,各自独立小批 | 各自单独判据,不阻塞主线 |

**批 0 通过面清单（2026-12-14 落地,判据回写）**:

- js 目标编译通过面(`--deny-warn` 零错误零警告):`base` / `i18n` / `input` / `icons` / `theme` / `render` / `text` / `shell` / `sys` / `win` / `widget` / `style` / `ui` 13 包 + `yoga-mbt`;native 全包 check 与 **1514 测试**零回归。
- FFI 分流统计:`render` 53 / `text` 26 / `sys` 69 / `win` 148,共 **296 处** `extern "c"` 声明(连 `#borrow` 属性)挪 `ffi_native.mbt`,同名安全值降级 `ffi_js.mbt`;`native-stub` 在 js 下被忽略,零改动。
- shell:dbus 族 19 文件(托盘 / 通知 / 全局热键 / 监视 / AT-SPI / 单实例 / 夜光 / 揭示)`["not","js"]` 排除,`shell_js.mbt` 补 5 个降级函数(`remove_all_trays` / `atspi_tick` / `quit_requested` / `instance_armed` / `dispatch_instance_wake`);`utf8` / `env` / `theme` / `i18n` 按 `#cfg(target = "native")` 条件导入。
- hello:「页面包与原生壳分离」样本落地——`pages/` 子包(生成码 + 窗口功能页,js 可达)+ 根包原生壳(托盘 / 单实例 / inspector,保持 native);`mng new` 脚手架同口径随批 1 落。
- 调整:`gui/web` 三子件建包挪至批 1 开工(空占位包无意义,随首个对接件落地)。

每批一次提交推送;真机视觉与交互验收归用户,机器面判据(构建 / 对拍)归助手——分工与既有规则一致。

## 附:与既有定案的对齐核对

- 「不自建引擎」→ 第一节定案 1、2。
- 「网页级一致性 + 语义快照对拍」→ 第四节八列零容差、几何放行。
- 「Dev 与 release 同环境」红线 → `mng dev --web` 与 web 交付产物同一构建链,无 dev 专用引擎。
- 「发布产物不带 dev 依赖」→ 映射器是交付件不是 dev 件,进库不进 dev 模块。
- 热更只在 web 端 → 第六节第 5 条。
- `gui-webview` 定位不变 → 本设计与 WebView 模块无交集。
- 「core 不变」→ 第一节目标面条件化的事实修正:core 语义包源码不动,web 是 core 之下的对接环境,组件逻辑不写两套(事件经语义槽同路回 Store)。
- dev 调试 DX 只进 dev 宿主页 → 与「发布产物不带 dev 依赖」同源。
