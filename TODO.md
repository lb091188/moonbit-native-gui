# TODO — 当前进行中的工作

> 只记「待做什么 + 怎么验证」；规划与未来批次见 [docs/reference/roadmap.md](docs/reference/roadmap.md)「已规划」，实测坑与口径见 [experience/adaptation/index.md](experience/adaptation/index.md)。完成一项删一项，并同步路线图状态。
>
> 条目格式约定：
>
> - 一条只写一件事；复验条目写清执行者与编号步骤
>   - 执行者：用户执行 / CI。
> - 进度叙事不进本文件——已做的看 git log，坑与根因看 `experience/adaptation/`
> - 状态标记 ✅ / 🚧 / ⏳ 语义见路线图「怎么读」
> - 行内不用括号补注——术语解释、日期、平台、出处展开为缩进子要点
> - 专业名词首次出现时紧跟一条大白话解释子要点

## 恢复入口

- 无障碍线：剩 Orca / NVDA 真机清单，恢复时按 [proposals/text-selection-a11y.md](proposals/text-selection-a11y.md) §九接
  - 时间：2026-11-06 容后。
  - Orca：Linux 的屏幕阅读器，把界面内容念给视障用户听。
  - NVDA：Windows 的免费屏幕阅读器。
- Wayland / 桌面环境专属工作：已移交 [proposals/linux-mbt.md](proposals/linux-mbt.md) 规划，不在本队列
  - Wayland：Linux 的新一代窗口显示协议，正逐步取代更老的 X11。
- 窗口材质调研线：[proposals/window-material.md](proposals/window-material.md) 调研稿已成稿未入库；下一步写 S1 / S2 两支探针，真机执行归用户——过了再定是否立项
  - 窗口材质：让系统合成器把窗口背后的桌面实时糊掉的系统级背景模糊，与控件级 backdrop_blur 是两回事。
  - S1：mac 上系统模糊视图能否贴在自绘窗后面——桌面透出且被糊、本窗内容不被糊。
  - S2：Windows 11 上系统 backdrop 与无边框、分层窗、纯 CPU 光栅窗是否兼容。
  - 门槛：S1 与 S2 过了才立项；S3 Windows 10 与 S4 KDE 是加分项，S5 Wayland 只记录。

## web 交付端实施批·设计文档第八节全批在册

> 设计与判据：[proposals/web交付端DOM映射器设计.md](proposals/web交付端DOM映射器设计.md)（2026-12-14 机制核实与批表修订）。core 语义包源码不动、只开 js 目标；每批一次提交；真机视觉与交互验收归用户。

- [ ] **批 0·双目标打通**：core 在 js 目标下编译通过，`gui/web` 对接件建包
  1. prebuild 核实结论：js 目标构建不执行 prebuild（冷缓存对照实测，2026-12-14）——无 C 工具链的机器可直接出 web 产物，prebuild 零改动
  2. 依赖闭包核实结论：gui 内无包 import `native-env`（js 闭包不含它）；`moonsqlitefile` / `mdparse` / `moonbitlang/x` 纯 MoonBit 或已声明支持 js——依赖闭包不挡路，直接开包
  3. 五底层包 FFI 按文件分流：`win`(149) / `sys`(69) / `render`(53) / `text`(26) / `shell`(6) 的 `extern "c"` 声明挪 `_native.mbt`，`_js.mbt` 写同名降级（能力安全值），core 引用面收敛
  4. core 语义包与 yoga 开 `+native+js`：`base` / `i18n` / `input` / `icons` / `theme` / `style` / `widget` / `ui` / `router` / `yoga-mbt`
  5. `gui/web` 三子件建包（webshell / dommap / sysweb，仅 js 目标）+ widget / ui 的 js 驱动接线（`mount_window` js 下走 WebHost）
  6. hello 页面包与原生壳分离——页面函数所在包 js 可达，`mng new` 脚手架同口径
  - 判据：native 全门禁零回归；`moon check --target js` core 全包零错误零警告，通过面清单落设计文档
  - 支线机制：目标条件编译——moon.pkg 的 `targets` 字段按目标决定哪些文件参与编译（本批 FFI 分流的唯一机制，已探针实测）；native-stub 的 C 桩 js 下忽略不编
- [ ] **批 1·最小闭环 + mng dev web**：浏览器出界面、可点、可调样式
  1. webshell：挂载点生命周期、rAF 帧驱动、事件桥（DOM 事件翻译成控件回调）、timer、动画表接 rAF、`prefers-color-scheme` 主题跟随、`open_url` 接通、能力降级 toast
     - rAF：requestAnimationFrame，浏览器每秒约 60 拍的绘制节拍回调，web 端的「帧」就蹭它。
  2. cssmap：Theme → `:root` CSS 变量（深浅两套）、Style + yoga 属性 → CSS（状态桶 → `:hover` / `:active` / `:focus-visible`、`transition_ms` → `transition`）、组件基础样式单、图标 SVG 精灵
     - SVG 精灵：一页一个 `<svg><symbol>` 块装全部图标，控件用 `<use>` 引用，构建期从 gui/icons 资产导出。
  3. dommap：容器 / 文本 / 按钮 / 图标 / 分隔线 / 滚动 / 分栏的 DOM 翻译 + 三档 patch（文本 / 属性 / 结构，keyed 对号、when 显隐、单帧合批）
  4. Widget 语义交互槽（激活回调、值写回、占位文本等）+ ui 批 1 控件接线——事件一条路回 Store，两端组件逻辑不写两套
  5. `mng dev web` 子命令：web 入口包生成 + `moon build --target js` + 宿主 html 组装 + 内嵌 http 服务 + watch + 自动开浏览器（`--no-open` 关）
     - http 服务：mng 内嵌起，零 Python / Node 外部依赖；工具侧进程原语与 socket 客户端已有，服务端新写
  6. dev 调试 DX：`data-kind` / `data-comp` / `data-widget-id` 属性、class 规则与 `:root` 变量直出 `<style>`、编译错误浮层（source map 回映射，不白屏）、调试浮条（主题切换 / 视口预设 / 构建耗时）——只进 dev 宿主页，不进库产物
  7. 纯 `<style>` 段免编译热更：CSS 增量推送原位替换，不刷页不丢输入；与正式构建共用同一 Style→CSS 序列化器
  - 判据：`mng dev web` 起 hello——浏览器出界面、F12 可见 class 与变量、按钮可点且增量更新、托盘等原生面 toast 降级不崩、改 `.mng` 自动刷新、只改样式不刷页不丢输入；全链耗时读数回写设计文档第六节
- [ ] **批 2·表单批**：表单与输入全族 DOM 组件 + validate
  1. `input` / `textarea` / `checkbox` / `radio_group` / `switch` / `slider` / `stepper` / `select` / `rate` / `color_picker` / `form` / `form_item` / `validate` / 日期时间五件
  2. 双向绑定接原生控件事件（`input` / `change` 事件 → Store 写回）
  - 判据：components 表单页对拍通过（八列零差异）
- [ ] **批 3·导航浮层表格批**：导航 + 浮层 + 表格 + 降级面占位
  1. 导航与浮层：`tabs` / `segmented` / `steps` / `breadcrumb` / `pagination` / `menu` / `tree` / `popover` / `dropdown` / `tooltip` / `dialog` / `message_box` / `toast_layer`
  2. 展示与表格：`alert` / `tag` / `badge` / `avatar` / `statistic` / `timeline` / `carousel` / `descriptions` / `collapse` / `transfer` / `table` / `virt_list`（首版不做行虚拟化，读数后定）
  3. 降级面占位：chart 19 种 / `terminal` / `code_view` / GPU 画布 / `mdview` 纯文本段——占位框 + 提示条，不崩
  4. `mng build web`：静态产物构建（`index.html` + `app.js` + 样式单 + SVG 精灵，可独立部署）
  - 判据：components 全页（除降级面）对拍通过；静态目录可独立部署
- [ ] **批 4·对拍工具批**：双端语义快照对拍门禁
  1. dommap 帧尾导出 8 列 TSV（挂 `window.__natigui_a11y_tsv`）
     - TSV：制表符分隔的表格文本；8 列 = id / parent / enabled / role / name / state / value / text，与 native 端 `a11y_last_frame()` 同格式
  2. 对拍器落 uitest 族（native vs web，八列零容差，换行归一）+ 门禁接入
  3. `mng_scenario.sh` 加 dev web 场景；`docs/guide/mng-dev.md` 中英同步
  - 判据：双端 TSV 八列对拍进测试命令，差异行可读
- [ ] **批 5·增强批（不阻塞主线）**：`mdview` HTML 化 / chart SVG 化 / 终端接 xterm 形态 / 异步剪贴板接通——各自独立小批，各自单独判据

## 空闲动画与内存治理·真机复验·用户执行

- [ ] **native-env 是否发 mooncakes**：已在发版链里定案——gui 的 `moon.mod` 已声明 `NoahLiu/native-env@0.1.0` 依赖，native-gui 发布前必须先发 native-env
  - mooncakes：MoonBit 的官方包仓库，别人用 moon 命令从这里装依赖。
  - 发布顺序：native-env 0.1.0 → 其余依赖库 → native-gui
- [ ] **窗口状态记忆的 roadmap 口径**：标 ✅ 却挂着「待验：真机清单」，用例文档没有对应条目，示例也没接 `remember_geometry`——没有真机入口
  - 窗口状态记忆：关窗前记下位置、尺寸与最大化档，下次开窗恢复。
  - 待定：补一个示例入口后写真机清单验收，或改 ⏳ 并进「mng new 脚手架接会话恢复」那条一起做。
- [ ] **文档台账待收口**：三件都不是功能开发，定口径后一次做完
  - roadmap「组件文档与教程」：教程已可运行、11-04 起组件页已改按家族分页、13 个组件页配图为 0——待定拆条（教程收账、配图降 ⏳）还是整条标 ✅。
  - roadmap「检查器 GUI 工具」：描述仍是旧设计——自动刷新无频率、样式分组、缺组件视图与附窗，且与「inspector 服务化」「组件树统一口径」两条重复——待定重写指向 HL-5.x 用例，或并入服务化条；英文站无路线图，不用同步。
  - 提案收纳(2026-12-09):`inspector-service.md` 已删——检查器服务化已合入,待验面在 roadmap「检查器 GUI 工具」与 HL-5.x 用例;`window-material.md` 原样保留。

## 空闲动画与内存治理·真机复验·用户执行

- [ ] **中央动画登记表**：代码已合入——mac 腿已验 2026-12-08（SC-0.4 / SC-0.5 / GPU 画布直验页），剩 win 同口径复验
  - 根因：eff_chart_t 构造期起 50ms 自续涟漪链且不看可见性，离树控件的 invalidate_id 回退整窗，演示板空闲即 21fps 全窗重绘
  - 改动：gui/ui 新增中央动画登记表，表空即停、离屏停表、on_draw 喂表复活；eff_chart_t / gif / carousel 三组件迁入；gui-gpu canvas.c 的 cv_pass、draw_texture、finish 三条命令 encoder 与 render pass 补 Release——2026-11-29 读码补齐，见 experience/adaptation/common.md
  - mac 本机读数：空闲 CPU 21–28% 降到约 0.1%，原生泄露 40 秒 2356 个对象归零，100 秒 RSS 仅 +48KB 走平
  - mac 真机读数 2026-12-08：静置 CPU 到 0、2 分钟内存 +0.7 MB 噪声级走平；切页动画正常走、离页 CPU 即回 0、切回续帧不跳变、停转钮生效；GPU 画布页静置 CPU 1–2%、内存波动非单调（166.9 回落 161.9）
  - 边界：sysmonitor 真机另有一条残余泄漏与本案不同源，读数勿混判——见开发待办 sysmonitor 条
  - 验证·用户执行（剩 win 腿）：
    4. win 同口径复验：静置 CPU 接近空闲档，无持续占用——无头 ssh 预读数（2026-12-09）：内存 48.5→48.6 MB 走平 ✅；CPU 单核忙等（100%）判无头会话口径失真不作数，真机桌面复验留晚上
  - 真机抓出的登记表误摘 bug 已修复并 mac 真机收口（2026-12-09），教训回写 `experience/adaptation/common.md`

## mng 工具链复验·用户执行

> 自动化分层（2026-12-09）：进程级链路已进 `local_ci.sh` mac 腿门禁，跑门禁即验，不再占真机清单——
> - `scripts/mng_scenario.sh`：mng new 脚手架 / mng dev 起应用与改动自动重启 / mng build 生产形态——以代码改后实际为准
> - `scripts/inspect_scenario.sh`：HL-5.1（tree 列头与组件视图 ui- 行）、HL-5.2（style 五字段 / shot PNG）、HL-5.3～5.4（mcp stdio 三行全链）、HL-5.8（tree --full 对照）
> - 编辑器逻辑面在 CI 三腿：类型门禁、TextMate 离线分词、真 mng lsp 协议会话、linux 腿真 VS Code
> 下表条目只写真机残余。

- [ ] **模板页复验·真机残余**：剩 F12 / ⌘⌥I 附窗开关、组件树里 `ui-scroll-content` 下直接是模板根无 `mng-page` 行——起应用走 `mng dev`——执行者：用户执行（HL-1.5、HL-5.9）

- [ ] **mngui 向导壳**：`moon install ./tools/native-gui-tools/mng && moon install ./tools/native-gui-tools/mngui` 后裸 `mng`：
  - mng：本仓的开发者工具命令行，管新建工程、dev 起应用与自动重启、体检与打包发布。
  - mngui：mng 的图形向导外壳，四步引导建工程、起应用。
  - install 按可执行包逐个装，装模块路径会报 not a main package
  1. 应开向导窗
  2. 四步走通：体检四项 ✓ → 建 demo 工程 → 启动 dev（`mng dev` 后台起）应用窗弹出 → 完成页命令可选中复制
  3. 图标步给一个 1024 PNG：应落 `assets/icon.png` 且 `mng.toml` `icon` 键接上；给错路径应红字提示且工程不回滚
  4. 无显示机裸 `mng` 应回 usage
     - 场景：SSH 远程这类没有图形界面的环境。
  5. 观感三件：任意页步骤条整体撑满窗宽；点数字方块换内容但高亮不动、顶部出预览提示条；「返回当前步」回进度页
     - 步骤条判据：连线随窗拉伸不缩成点。
- [ ] **mng run / check / test**：包装逻辑有单测（mng 包 project wbtest）；剩真进程面——`mng run` build 后前台起应用、Ctrl-C 退出码透传、`mng check -p <包>` 参数透传、`mng test` 挂一个测试退出码非零——执行者：用户执行
- [ ] **mng icons**：`mng icons <任一 1024 PNG> -o /tmp/ic`——mac 出 `.ico` + `.icns` + `.iconset` 十档；linux / win 只出 ico 并提示 icns 跳过；取证 `file` 应识别 MS Windows icon resource
  - .ico / .icns / .iconset：Windows 图标、macOS 图标、macOS 图标集三种图标文件形态。
  - 自动化候选：产物档数与 `file` 判据可进 mac 腿脚本，未落地。
- [x] **mng ffmpeg-dll**：`mng ffmpeg-dll --dry-run` 打印计划不落盘；去 `--dry-run` 后 audio / video exe 旁应齐 5 支 dll；`--run` 起示例
  - 平台：Windows。
  - 已验 2026-12-12：dry-run 打 7 条 PLAN（5 必需 + 2 可选）不落盘；执行后 `_build\...\native-gui-examples-audio\` 齐 7 支 dll（「补 5 支」）。
  - 口径澄清：目标是 moon 构建产物（`_build`），不是 `bin\` 发布包——发布包 dll 由 `collect_bin` 平铺。`--run` 未验。
- [ ] **工程面板**：已有工程裸 `mng` 应开「mng 工程面板」窗：
  - 前提：体检 ready 有效；ready 是 doctor 体检全绿后写入的就绪标记。
  - 界定：非五步向导。
  1. 标题下工程路径可选中复制
  2. 按钮组：打包 / 发布 / 启动 dev / 刷新日志
  3. 点打包后提示 pid，跑完刷新日志出 tail
     - 样式：等宽字体末 60 行。
  4. 无 `mng.toml` / `moon.mod` 目录裸 `mng` 仍进新建向导
- [ ] **mng new 脚手架·真机残余**：文件齐全 / 生成码入库 / moon.work 注册 / `moon run .` 起窗已被 mng_scenario 门禁覆盖；剩 `mng new page pages/about` 父目录现建、VS Code 命令面板「MNG: 新建页面」——执行者：用户执行- [ ] **Windows LSP 跳转**：Windows 真机 VS Code 里验跳转落点与行号口径
  - LSP：语言服务器协议，编辑器与编译器之间传补全、跳转、诊断的标准通道。
  - 范围：含 hover 的 `moon ide` 桥。
- [ ] **mng LSP 令牌与跳转批·真机残余**：协议面已被 CI 真 mng lsp 会话腿覆盖；剩 VS Code 装载后（`moon install ./tools/native-gui-tools/mng` 重建 + Reload Window）——
  1. class 跳转：模板里 class 条目跳到 `<style>` 定义行
  2. `var(--` 令牌补全：候选带中英文档说明、选中整段替换，不再吐坏 JSON 致提示全失
  3. 令牌 hover 与语义高亮
  4. `<ui-scroll-view>` 补全无红、包级组件函数出现在候选
- [ ] **Windows 起应用链路**：Windows 下 `mng run` 起应用真机验证
  - 补充：真机执行。
  - 前置已修：build 派生弃 shell 改 spawn_wait 原生重定向（Windows 实测 cmd 单参引号会吃参数）——`mng run` 在 Windows `run` 留空也应直起，不再报「sh 起不来」。
  - 状态：已合入待真机。
- [ ] **样式优先级折层·真机残余**：components「事件与布局」页给 `hover_group` 挂 `class=[style(padding=14.0)]` 条目，内缩应按 class 走——优先级散参数 < class——执行者：用户执行
- [ ] **检查器真机清单·真机残余**：HL-5.1～5.4 与 HL-5.8 已进 inspect_scenario 门禁（不经 `mng dev` 起的应用 inspect 连不上——未注入零监听，也已由脚本负向覆盖），HL-5.5 已撤销；剩图形检查器与读屏——执行者：用户执行
  - 检查器：开发期看界面控件树、读数与样式的工具；独立窗口连应用内的检查服务。
  1. HL-5.6～5.7：`mng inspect --gui` 图形检查器——左树约 1 秒自动刷新、选中在 hello 上出高亮框并跟随、样式五字段表单直改、拖动与点击不卡
  2. HL-5.9：应用窗按 ⌘⌥I 或 F12 开关附窗，树里是应用窗自己的控件；叉掉再按能重开；样式表单「应用」「还原」生效
  3. A11Y-9：读屏听 hello 模板页，组件根朗读为组节点、名字报模板标签——三平台读屏器各跑一遍
  - 附：Windows 管道臂由 CI Windows 腿回证。

## 示例与控件复验·用户执行

- [ ] **showcase 组合案例页真机冒烟**：`examples/showcase/pages/combo.mng` 布局组件包裹控件与表单组件的组合案例
  1. `cd examples/showcase && moon run .` 起窗——组合卡片标题行、推荐胶囊、两组四格、分隔线、页脚说明按 8 刻度呈现，无塌陷无裁切
  2. 点 Primary 按钮输入框出「你好，native-gui！」、点 Default 清空、输入框可输入可清除
  3. 复选「启用功能」与开关 ON / OFF 同步联动（共用一个 Store）
- [ ] **示例矩阵真机冒烟**：`examples/components`、`examples/system`、`examples/canvas`、`examples/hello` 四示例各起一次，侧栏页逐页点开——起得来、不空白、不崩
  - 背景：showcase 收拢改名为 components，新增 system 与 canvas，hello 改 mng 单文件入门样例；roadmap 该条挂「待验：真机冒烟」。
- [ ] **布局缺省对齐 web·真机残余**：几何面已进 `gui/ui/layout_default_wbtest.mbt` 无头回归（窗根竖排撑满窗宽 / 高度按内容 / grow 占满 / 定尺寸优先于 Stretch / 行容器子项撑满行高 / 居中显式传 / 列容器撑满列宽）；剩观感三处与抽查——执行者：用户执行
  1. `moon run examples/components` 进「代码文档」页 Markdown 段看三处——列表序号 / 圆点贴首行顶、表格单行格与多行格上缘对齐、引用竖条与整块内容等高（SC-6.5）
  2. 抽查原先行内居中的段落没有走样——工具行、面包屑、sysmonitor 顶栏的图标文字不被拉变形
     - 需居中的容器显式传 `align_items=Center`。
- [ ] **新窗首帧**：`cd examples/hello` 依次开三档子窗，**不动鼠标**每扇窗内容立即可见
  - 回归判据：不再白屏等鼠标。
  - 已验 2026-12-12：Windows 腿通过（三档子窗内容即时可见）；mac 腿待验。
- [ ] **托盘图标与右键菜单**：hello 按 HL-3.1～3.3、system 按 SC-11.6 走——mac 腿已验 2026-12-08、**Windows 腿已验 2026-12-12**，剩 Linux 腿
  - 2026-12-12 Windows 修掉「关窗后右键菜单失效」：`wm_close` 原无条件 `DestroyMenu` 全表把托盘菜单一起销毁，改关窗时先摘出托盘引用的菜单（所有权转托盘）、`wm_tray_remove` 负责销毁（commit `d1e58738`）。
  - 托盘：系统桌面上通知区域的小图标，点它弹菜单。
  - 图标：纯月兔剪影——只有兔子头脸、不带窗口；浅色 / 深色模式下纯黑 / 纯白剪影，Windows / Linux 跟随系统明暗换黑白。
  - 右键菜单 hello：右键托盘弹「关于窗 / 分隔线 / 退出」；「关于窗」开一次关于窗再点收一次；「退出」整应用退出、托盘图标不残留。
  - 右键菜单 system：右键菜单默认已挂且选中项回调跑到——「冒个提示 / 退出」。
- [ ] **hello 开关窗**：同一档按钮「打开 → 关闭」单例；子窗标题栏关闭后 ≤200ms 按钮回「打开」；提示语为单页组件与开发工具说明
  - 判据：重复点不叠加。
  - 已验 2026-12-12：Windows 腿通过；mac 腿待验。
- [ ] **sysmonitor 改版**：按 `测试文档/测试用例.md` 第 9 节 SM-1.1～1.7、SM-2.1～2.6、SM-3.1～3.7 走
  - 左栏六项菜单：处理器 / 内存 / 网络 / 磁盘 / 显卡 / 进程；右栏窄于 400 时横向滚动；CPU 各核小图换行。
  - 左栏精简：CPU 与显卡型号移到右栏详情页；内存只留利用率 / 物理内存 / SWAP；磁盘只留「读」「写」两行速率，不再逐行列挂载点。
  - 右栏：网络只列实体网卡；磁盘无 loop / 光驱 / 网络盘；显卡页无温度段。
  - 进程页：搜索 / 结束 / 中文状态 / 列宽拖动 / 表格填满；按钮后新增「内存 RSS」读数——未选中显示「—」，选中显示该行数值，多选只取第一行，搜索排序后读数仍对应当前选中行。
  - 重点回看：左栏是否清爽、磁盘读写速率与磁盘详情页一致、其它交互没退化。
- [ ] **窗口功能迁 hello**：hello 整页纵滚——mng 入门页 → 基本窗口示例 → 三段窗口功能；透明测试窗卡片外**透出桌面不呈黑底**；components 侧栏不再有「窗口」页；用例 HL-4.1~4.3
  - 已验 2026-12-12：Windows 腿透明窗通过（tier=cpu 档）；mac / Linux 待验。
  - 三段窗口功能：窗口 API / 多窗口 / 透明度，瘦身定案。
  - 透明度段无「背景穿透」按钮，主窗不提供。
  - 透出判据：mac 透明档已拦 GPU 档。
  - 侧栏变化：少一项、其余页照常。
- [ ] **模板 v-for·真机残余**：SC-4.11 数据面已进 `examples/components/vfor_wbtest.mbt` 无头回归（加三条按序 / 删首前移 / 清空归零续号）；剩拖动滚动无残影观感——执行者：用户执行
- [ ] **hello mng 冒烟**：`moon run examples/hello` 起窗，按 HL-1.x 输入名字 / 步进计数 / 重置——执行者：用户执行
- [ ] **编辑器真机复验**：`cd tools/vscode-mng && npx @vscode/vsce package` 打 0.2.15 vsix 安装 → Reload Window，按 `tools/vscode-mng/README.md` 清单走——语义着色、TextMate 着色、snippets、补全、Problems 诊断、hover、跳转、命令面板「MNG: 新建页面」
  - vsix：VS Code 插件安装包格式。
  - 覆盖安装加 `--force`。
  - 平台：清单走完 mac，另在 Linux 装一次 VSIX 走一遍。
  - 插件图标：扩展栏里图标为新构图——实心蓝窗加粉兔，无白底。
  - 语义着色分档：类型 / 变量 / 参数 / 函数 / 方法 / 命名空间。
  - 主题未开语义高亮需设 `editor.semanticHighlighting.enabled: true`。
- [ ] **样式补全观感**：components「过渡与效果」页与 canvas「画布与富文本」页：
  1. 渐变背景——线性 / 径向，stop 用主题 token 时随主色变；半透明 stop 在 Windows / mac 的插值口径与 Linux 一致
  2. 每角圆角与每边边框——不等半径四角、四边独立宽色；带圆角时 per-side 回落统一描边是否诚实
  3. `mix_blend_mode` 混排——改档看有没有漏到同帧兄弟
  4. 删除线与上划线——折行段落落在最后一行
  5. 令牌间距——整板留白与改前一致
- [ ] **主题批次观感**：`examples/theme-playground` 按 TP-1.1..5.1 走完——深色系统起窗即深色；主题 JSON 落盘改色；深浅变体看 tooltip 反色与滚动条 / 分隔线深档提亮；code_view 在浅色 / 深色主题下底色跟 `theme_current()`，显式 `code_theme` 钉死
  - 深色生效方式：默认一次性探测生效。
- [ ] **窗口族探测口径**：无合成器的 Linux 会话上 `shell_caps()` 的 `opacity` / `transparent_bg` 位应为 false，`set_transparent_bg` 应回 `Unsupported` 而非静默无效；`native_handle()` 三平台返回值非 0 且能喂平台 API
  - 合成器：Linux 图形会话里把各窗口画面合成上屏的系统服务。
- [ ] **浮层原生档 Linux 复验**：browser 示例按 BR-1.4——↑↓ / 回车 / Esc 键盘、开着再点按钮直接收起不闪、点外收起且不触发被点控件、弹出无闪现
  - 浮层：气泡、下拉、菜单这类浮在页面内容上方的弹出组件。
- [ ] **通知 urgent 二档**：同一应用分别发 `urgent=true` 与 `urgent=false`——前者出横幅、后者只进通知中心不出条；系统设置关「时间敏感」授权后再发 `urgent=true` 回落静默；状态行 `backend=` 应报 `un-user-notification`
  - 平台：mac。
  - 缺省：`urgent=true` 为缺省档。
  - 其余平台读数：Linux 报 `dbus`、Windows 报 `win-balloon`。
  - 已验 2026-12-12：Windows 腿「后端可用 + 三按钮都出横幅」通过（Windows 不区分 urgent，属设计行为）；urgent 二档差异仍需 mac `.app` 形态验。
- [ ] **终端控件真机验收·真机残余**：模型 / ANSI / 绘制 / 输入四面已有 `gui/ui` 四个 wbtest 无头守护；真机入口已开——components 侧栏新「终端」页（`examples/components/pages/terminal_demo.mbt`：16 / 256 / truecolor 三档喂色样本、OSC·DCS 清洗样本、键入回显、清空），`moon run examples/components` 进页按下列面验——执行者：用户执行
  - 终端控件：库里的 `terminal`，等宽网格显示命令行文字，喂文本即可用。
  - 验收面：三档着色观感（点三个喂色按钮）；清洗样本后不花屏、标题串与 DCS 串不出现；回看缓冲、滚动条与拖选；终端内键入出「回显> 」行。

## 发布与更新复验·用户执行

> 产物钉死四件：macOS DMG、Windows setup、Linux deb + AppImage；tar.gz 与 PKGBUILD 不做。Linux 自动更新走 AppImage 单文件替换，deb 档报新版本引导下载。
>
> - DMG：macOS 的磁盘映像安装包，打开拖进应用目录即装。
> - NSIS：Windows 的安装包制作工具，setup 安装器由它生成。
> - deb：Debian 系 Linux 的软件包格式。
> - AppImage：Linux 的单文件免安装应用格式。

- [ ] **A1 mac 打包·真机残余**：三件产物与版本已进 `scripts/release_check.sh` 自动核对（`local_ci.sh release`）；剩挂 DMG 拖装运行、Gatekeeper 放行、Dock 图标观感——执行者：用户执行
  - 已知现象：adhoc 首启 Gatekeeper 右键放行。
  - adhoc 签名：没有开发者证书的临时签名。
  - Gatekeeper：macOS 的应用安全门，拦未核验的应用，右键打开可放行。
  - Dock 图标：由 assets/icon.png 派生。
  - 图标源：`examples/components/assets/icon.png` 已换透明底新构图，旧 `.mng/dist` 是陈货——须重跑后再看 `.app` 图标。
- [ ] **A2 更新器·Linux 腿收口**：
  1. `mng package` 出新版载体
     - 自检：构建前自检三行一致——`git log -1`、`grep ^version mng.toml`、`grep app_version appmeta/appmeta.gen.mbt`。
  2. 应用内检查下载替换重启：版本变新、自动弹新窗、`.mng-old` 清理、不再报更新
- [ ] **A2 更新器·CI 真实清单腿**：mac 装 0.1.0 → CI 发 0.2.0 draft → 应用内走检查下载替换重启全链
  - 依赖：release-app 首跑。
- [ ] **A2 mng publish 真上传档**：`--no-upload` 的 update.json 对账已自动化（下条）；真上传档核 draft Release 产物清单后删——执行者：用户执行
  - 前置：装 gh 并 `gh auth login`。
- [ ] **三件发版产物自动化**：✅ 已落地（2026-12-10）——`scripts/release_check.sh`：mng icons 产物档数与格式签名（ico `file` 判据 / icns / iconset 十档）、mng package 三件（.app + .dmg + .zip 且版本对得上 mng.toml）、mng publish --no-upload 的 update.json 对账（darwin 载体条目 / url 指 releases/download / sha256 实算一致 / 版本一致）
  - 入口：`bash scripts/local_ci.sh release`（全跑）与 `release-fast`（复用已有 dist，跳过重打包）
  - 实测：12 断言全绿（mac）
- [ ] **release-app CI 首跑**：推 tag `app-v0.1.0` 触发——打包腿出 DMG / zip、汇总腿出 `update.json` 并发 draft Release；win / linux job 骨架已注释预置，对应腿合入后取消注释启用
  - 执行者：用户执行。
  - update.json：只含 darwin-aarch64 的 zip 条目。
- [x] **A3 Windows 预编译包自包含复验**：✅ 已验 2026-12-12。`bin\` 16 个 exe + `lib\` 7 支 ffmpeg dll + assets，整包复制仓库外双击 media 能播
  - 复验中修掉两处：`lib\` 分层对静态导入无效 → `collect_bin` 同时平铺 dll 到 exe 同目录（`d9a23ac8`）；`sync` 把 mac 的 Mach-O exe 覆盖到 win 副本 → 排除 `bin/`（`a6ef380a`）
  - 残余：`cost_bench.exe` 拷回后仍非 PE，非关键基准工具未修；GPU 画布无画面属预期（wgpu dll 未入库）
  - 后续：`proposals/系统GPU直驱.md` 落地后恢复「GPU 画布有画面」判据

  3. 从别的目录命令行启动 `audio.exe`——演示文件仍能播，exe 目录档资产解析生效
  4. 删 `lib\` 再开 media 示例——出「媒体后端不可用」降级提示而非秒退

## 探针读数·用户执行

- [ ] **媒体硬解探针 Win / mac**：`cc -O2 hwdecode_probe.c $(pkg-config --cflags --libs libavcodec libavutil)`，判据：设备建得起来且 transfer 非空；另剩归档实物核验——`otool -L` 验 mac 归档带 VideoToolbox、LICENSE.txt 口径修正
  - 硬解：由显卡等专用硬件解码视频，比软件解码省 CPU。
  - VideoToolbox：macOS 的硬件编解码框架。

## 品牌与插画

- [ ] **情景插画**：README 头图 / 文档站首页「兔子坐在电脑前」叙事版
  - 批次：第二批。

## 开发待办

- [ ] **系统原生渲染后端（mac CoreGraphics / win Direct2D）· 在途**：`cr_*` 一族三后端同构——会话槽 16、目标位图归 MoonBit、用户空间为内存行坐标；后端细档 0 纯光栅 / 1 cairo / 2 CoreGraphics / 3 Direct2D，无系统库环境退纯光栅兜底
  - 已验证 2026-12-09：mac 本机 gui 全名单 1553 全绿；Linux 容器 ui 包 355 全绿；六桩语法门禁过；`inspect_scenario` 12 断言全绿——无头 shot 已走 CoreGraphics 出图
  - 跟改·绘制记账：系统后端不做视口剔除（`raster()` 为 None），`paint_epoch` 会从「真画到」退化成「访问过」，中央动画登记表的摘表守卫失去判据——修前 mac / linux 同一条动画用例红。改法 `Painter::rect_in_clip` 按 painter 裁剪框判交记账，不动剔除策略、零视觉与性能影响
  - 待收紧的差异项：D2D `cr_clip` 退路径 bbox 轴对齐、`cr_arc` 折线展开（弦高 <0.3%r）、混合模式只有 SetPrimitiveBlend 四档（copy / plusLighter 可对，其余退 SourceOver，画布级 blend 用例按后端分档）、圆角精确 mask 未做、WIC 读回路径
  - 自持缓冲语义与三处修复：会话开始 Clear + DrawBitmap 播种（直接写 WIC 不被 surface 认）、D2D 裁剪栈跨会话保留要按记账清空、`backdrop_blur` / 滚动条带中途改位图后 `reseed`；`is_painted` 改 `Painter::rect_in_clip` 判交记账
  - 已知 v1 像素差（测试按 `backend_kind() >= 3` 分档，真机观感复验后再收紧）：毛玻璃就地糊的口径、滚动条带快路径首帧与平移记账
  - 待验：Windows release 链接档（已过 mng --release 链接）；三端真机观感与性能读数对照（纯光栅 → 系统后端）
  - 定位：纯光栅退为无系统库环境的兜底占位，系统后端成为 mac / win 缺省

- [ ] **0.4.0 发版（B 批）**：版本号、钉版与 **PR #7 合并 master 已完成**（2026-12-10，远端 CI 与 size-gate 全绿）；剩 mooncakes 发布
  - 发布链先上游后下游：yoga-mbt 0.1.3 → mdparse 0.1.2 → native-gui 0.4.0 → gui-gpu 0.1.1 / gui-media 0.2.1 / gui-webview 0.2.1 → native-gui-tools 0.1.1
  - 已在册：native-env 0.1.0（dry-run 409，早前已发）、ffmpeg-mbt 0.3.0（已发）
  - 已 dry-run 验证版本未占：yoga-mbt 0.1.3 / mdparse 0.1.2 均 202 Accepted；扩展模块要等 native-gui 0.4.0 上了才能过校验
  - 已同批：examples/experiment 钉版、脚手架兜底版本、roadmap 当前版本、依赖钉（yoga / mdparse）
  - 发版动作：逐包 `moon publish`（native-env 必须最先）
  - dev → master 走 PR 预跑（ci.yml 只在 push master/mac 与 pull_request 触发）：PR 上 CI 与 size-gate 全绿再 merge，merge 后 `gh run watch` 收口
  - size-gate 注意：系统原生后端（CG / D2D）会抬高 mac / win 体积，若超 max(5%, 128KB) 需同批更新基线
  - 主分支验收口径：master 上 CI 与 size-gate 最新运行均 success

- [ ] **环境判定库 native-env 真机矩阵**：执行者：用户执行——`cd examples/envprobe && moon run main` 按平台各一遍，逐条对 `测试文档/测试用例.md` 的 EP-1.1～1.7
  - 已验 2026-11-21 第一轮：mac 本机 EP-1.1（裸机 / Metal Hardware）；company Linux 容器 EP-1.4（docker 命中、宿主裸机、无渲染节点 Software）——本条真机抓出容器信号漏进 VM 判定一 bug 已修
  - 已验 2026-11-21 第二轮：company win10 KVM EP-1.3——品牌从 enlightenments 漂移的 hyperv 修正为 bochs，`bios_vendor` 信号补进；库测 27/27；EP-1.6 两遍输出一致 PASS；company 宿主 EP-1.5 半边（裸机 / nvidia Hardware / TTY / 修复后零信号，与 systemd-detect-virt 双 none 一致）；home 宿主 EP-1.5 半边（裸机 / i915 Hardware / 零信号）；home ubuntu-24.04、ubuntu-26.04、kubuntu-24.04 三台 KVM VM（qemu 双硬信号 + mac_oui，GPU Software）——第二轮真机抓出 pidns 常量抄成 IPC inode 与 virbr0 qemu OUI 混信号两 bug 已修，Windows SMBIOS 四通路全断加 HardwareConfig 兜底一缺陷已补
  - 待验：deepin 25.2 一台 KVM VM——没装 openssh，须登录后在桌面终端跑 envprobe；Ubuntu 24.04 编译产物在 20.9 的老 glibc 上起不来，需就地构建
    - 已采 2026-12-08 deepin 20.9 KVM（就地构建）：`vm` 三信号命中 qemu（hypervisor 位 + DMI + MAC OUI 52:54:00）、`gpu: Software` 无 /dev/dri/renderD128 渲染节点、`container: 非容器`、X11 / Deepin——EP-1.5「无渲染节点 → Software」半边实证，且 envprobe 全链在报障机 glibc 2.28 上工作（pthread / posix_spawn 修复后的直接受益实证）
    - 采法：登录任一台后在桌面终端粘贴 `for p in /home/noahliu/vm-share /mnt; do [ -x "$p/envprobe" ] && "$p/envprobe" | tee "$p/envprobe.out" && break; done`，输出写回 vm-share，宿主侧直接读。
    - 预期：25.2 能直接跑；Ubuntu 24.04 产物在老 glibc 起不来就改就地构建，报 GLIBC 版本不够本身是分发地板的有效读数。
    - 11-22 网络已改：home 宿主与 7 台 VM 全切到网桥 br0 直连路由器——宿主 192.168.0.38、deepin-25.2 与 20.9 运行中、mac 可直连；其余五台开机后自动拿新地址。
  - 待验：EP-1.3 的 GPU 半边——ssh 会话里 EnumDisplayDevicesW 与 DXGI 都拿不到适配器，须 RDP 或控制台会话跑一次看 QXL 命中 Virtual
    - 步骤：RDP 进 company win10 后跑 `C:\natigui\envprobe.ps1`，脚本已留在 VM。
  - 待验：EP-1.5 的另一半——无渲染节点的 Linux 裸机应报 Software；现有两台宿主都有渲染节点，只验了 Hardware 半边
  - 待验：Windows 真机 EP-1.2；home 的 win10 VM 一直没测
  - 环境待办·用户执行：home 宿主本地终端删掉被带起来的 Wi-Fi 热点配置——`sudo nmcli connection delete 186840f1-478a-4e62-97eb-7ce29e1be10e`；home win10 开机拿到 192.168.0.x 后同步 ssh 别名。

- [ ] **A6 CPU/GPU 像素对拍**：比对器本体单独立项（与「无头像素快照基线」合并）；随控件级 GPU 批的用例扩面已随 SC-16.8/16.9 落
- [ ] **无头化收尾真机复验**：执行者：用户执行
  - Linux：CI 的 Linux bare 腿首跑（dev 合入 master 或开 PR 触发），看「占位降级 19 包全绿 + 降级提示 + 守卫跳过」三判定。
  - 无字体 Linux 真机：`FONTCONFIG_FILE` 指向空配置跑任一示例——应见文字真字形（内嵌字体注册生效），非方框或空白。
  - Windows：`moon build --target native` 链接复验（本批未动 Windows 分支，例行确认）。

- [ ] **sysmonitor Linux 残余内存泄漏**：两源修复后真机仍 +0.35 MB/分钟，容器不复现、真机进程多才复现
  - 已修两源：mac CoreText 字体对象按规格缓存、Linux Pango 排版上下文复用——修复本身有效，残余另源
    - CoreText / Pango：macOS 与 GTK 各自的系统文字排版引擎。
  - 已锁定链条：series_push → 订阅者 invalidate → 重绘路径，非图表绘制本身，最可疑重绘中的原生文本绘制
    - 读法：曲线推点后通知订阅者标脏、触发重绘，漏在重绘这一步。
  - 下一步：跑完中断的对照——`host_repaint_all` 去掉 `@win.wake()`，区分唤醒平台泵与真正重绘谁在漏
  - 验证·用户执行：修复版真机跑 30 分钟每分钟记 RssAnon，判据预热几分钟后走平
    - RssAnon：常驻内存里的匿名部分，持续线性增长即泄漏信号。
  - mac 残余约 +1.2 MB/分钟量级小，随本案一并收口

- [ ] **win sysmon 桩三小修**：修复已合入（2026-12-09）——dxgi.dll 局部加载改进程级句柄缓存（GPU 枚举与显存读数两处反复 LoadLibrary 句柄泄漏）、ntdll 改 GetModuleHandleA 取已加载句柄不增引用、GPU Engine PDH 查询计数器挂不上时补 close_query、nvidia-smi 缓存条件永真（||）改 TTL 判定（&&）温度读数恢复 500ms 刷新且换新前释放旧缓存
  - DLL 加载器引用：Windows 每加载一次系统库记一笔引用，用完要还，不还会攒句柄。
  - PDH：Windows 的性能计数器接口，查一次拿一个对象要还。
  - 验证·用户执行：win 真机跑 sysmonitor 30 分钟，任务管理器看句柄数不增、显卡读数随时间会刷新
  - 平台：Windows 分支语法由 CI windows 腿回证，句柄读数归真机

- [ ] **GPU 上屏档加固与 Windows 帧节奏·五批落地**：Windows 真机 GPU 档没挂上（任务管理器应用名下无 GPU 引擎）、动画全在 CPU、帧间隔被 15.6ms 系统定时器量化成 44fps 整——五批修复，原「Windows 真机 GPU 档行为」条目并入此处
  1. 批 1 探测改按显卡判：适配器型号含硬件显卡名放行，CPU hypervisor 位——物理机开 Hyper-V 或内核隔离也会置位、`modules/native-env/env/vm.mbt` 已记「裸机误报头号来源」——降为兜底
  2. 批 2 呈现档可观测：每窗实时档位读数、GPU 画布页改读、PROF 加 tier 行
  3. 批 3 帧节奏：`wm_now_ms` 改 QPC、等待接高精度定时器、刷新回调走 DwmFlush、刷新率读真实值
  4. 批 4 脏区增量上传：WriteTexture 直写纹理，滚动帧只传视口条带
  5. 批 5 尺寸变化走标准重配：撤「尺寸变了永久回退 CPU」，原 checkout 15ac9682 复测口径由本条全屏 / 缩放真机清单取代
  - 判据与回填：`NATIVEGUI_GPU_LOG=1` 起 components 见「L1 探测通过」「窗口呈现挂上 GPU 档」、GPU 画布页呈现档 on、任务管理器应用名下出现 3D 引擎；PROF 间隔 p50≈16.7ms、p95 不足 18ms；缩放 / 最大化 / 全屏各五次不崩且 tier=gpu 保持——通过后 roadmap 移「已实现」并标平台状态