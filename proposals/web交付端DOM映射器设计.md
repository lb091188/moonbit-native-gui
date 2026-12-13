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

### 目标面条件化(实施批第 0 刀的前置核实点)

`gui` 模块现值 `preferred_target = "native"`,`render` / `shell` / `win` / `text` 大量 `extern "c"`。web 对接件按 `moon.pkg` 的目标面机制拆包:`gui/web/*` 只开 `js` 目标,`win` / `shell` 的原生 FFI 面留在 native 目标包。实施第 0 刀先验证:`base` / `widget`(除绘制段)/ `ui` / `style` / `theme` / `yoga` 这些纯 MoonBit 包在 `--target js` 下的编译通过面,以及 MoonBit 对同包不同目标文件组的机制形态——机制核实结果回写本文,再动第 1 刀。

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

图标资产:自绘端图标是字体 / 矢量双轨;web 端第一刀用 SVG 精灵(一页一个 `<svg><symbol>` 块,控件引用 `<use>`),构建期从 `gui/icons` 现有资产导出,不引入运行时图标库依赖。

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

## 六、mng dev web 形态

目标体验:`mng dev <应用> --web` 一条命令开浏览器看界面。

1. **编译链复用**:模板解析 → 生成码复用模板编译器（`mng gen` 同链）,只换构建目标 `--target js`。
2. **产物组装**:js 构建产物 + 宿主 html(显式挂载点,见第七节)+ 映射器 runtime 同目录,临时目录起本地 http 服务(端口自动挑,复用 dev 服务基建)。
3. **开浏览器**:系统默认浏览器开页面;`--no-open` 关自动开。
4. **默认形态**:`mng dev` 不带 `--web` 维持原生窗口现状——web 形态是显式开关,不偷换既有习惯。
5. **热更位**:web 端天然承载热更(浏览器刷新即整页热重启;模板级局部热更接模板编译链,后续批),桌面 mngdev 热更代码已于 2026-12-13 移除。
6. **耗时读数**:dev 全链(改模板 → 浏览器看到)耗时随实施批 1 实测,读数回写本节。

## 七、挂载点生命周期

探针实测坑(见提案尽调点 2 读数第 6 条):极简 html 无 body 内容元素时解析器把 script 归 head、`document.body` 为 null,挂载即崩。规范定死:

1. **宿主 html 模板**:显式 `<body>` + 显式挂载点 `<div id="natigui-root">` + `<script defer>` 引产物。`mng dev --web` 与手工宿主页共用同一模板,禁止手写裸 script 形态。
2. **挂载时机**:`defer` 保证 DOM 就绪;映射器只挂 `#natigui-root`,不挂裸 body——挂载点显式,不靠解析器猜。
3. **多实例**:第一刀单实例单根;同页多实例留挂载点约定(按 id 后缀)不实现。
4. **卸载**:页面关闭即销毁,无持久面;`beforeunload` 不做保存提示(应用自己的持久化走其逻辑)。

## 八、实施批切法与判据

| 批 | 内容 | 判据 |
| --- | --- | --- |
| 0 目标面条件化 | 纯 MoonBit 包 js 目标编译通过面核实;FFI 包目标拆分机制核实;结果回写第一节 | `moon check` / `moon build --target js` 通过面清单落本文 |
| 1 最小闭环 | webshell(事件桥 + rAF 帧)+ dommap(容器 / 文本 / 按钮 / 图标族)+ sysweb 通道 + `mng dev --web` | `mng dev examples/hello --web` 浏览器出界面、按钮可点、sys 提示不崩 |
| 2 表单批 | 第一刀面 + 表单与输入全族 + validate | components 表单页对拍通过(八列零差异) |
| 3 导航浮层批 | 导航 + 浮层 + 表格 + 虚拟化读数 | components 全页(除降级面)对拍通过 |
| 4 对拍工具批 | 对拍器落 uitest 族 + 门禁接入 CI 形态 | 双端 TSV 八列对拍进测试命令,差异行可读 |
| 5 降级面批 | mdview 纯文本版 / chart SVG / 终端接 xterm 形态,各自独立小批 | 各自单独判据,不阻塞主线 |

每批一次提交推送;真机视觉与交互验收归用户,机器面判据(构建 / 对拍)归助手——分工与既有规则一致。

## 附:与既有定案的对齐核对

- 「不自建引擎」→ 第一节定案 1、2。
- 「网页级一致性 + 语义快照对拍」→ 第四节八列零容差、几何放行。
- 「Dev 与 release 同环境」红线 → `mng dev --web` 与 web 交付产物同一构建链,无 dev 专用引擎。
- 「发布产物不带 dev 依赖」→ 映射器是交付件不是 dev 件,进库不进 dev 模块。
- 热更只在 web 端 → 第六节第 5 条。
- `gui-webview` 定位不变 → 本设计与 WebView 模块无交集。
