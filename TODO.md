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
  - S2：Windows 11 上系统 backdrop 与无边框、分层窗、GPU 上屏档是否兼容。
  - 门槛：S1 与 S2 过了才立项；S3 Windows 10 与 S4 KDE 是加分项，S5 Wayland 只记录。

## B2 web 交付端·设计批

> 2026-12-09 立项，完整设计批先行（用户拍板）；方向与尽调读数见 [proposals/脚本执行层与web前端换轨.md](proposals/脚本执行层与web前端换轨.md)，roadmap 落位「已规划 · web 交付端」。设计批产出一份设计文档落 proposals/（扁平一层），实施批按它开工。

- [ ] **B2 设计批:DOM 映射器设计文档**——六件全进一份文档，逐件定稿
  1. **patch 协议**：状态变更 → 页面更新的节点级操作面——结构（建 / 删 / 挪）、属性、文本三档定稿；children 与 keyed 列表的 patch 粒度（keyed：列表项带稳定 key，更新时按 key 对号入座不整列重建）。
     - 探针初读：单绑定节点级 `set_text` 即够、无需 diff；结构 patch 待设计。
  2. **控件 DOM 组件清单**：以 gui 组件清单为准逐控件一行——DOM 元素选型、ARIA 语义、行为映射、放行「浏览器形」的细节项。
  3. **语义快照对拍通道**：native 与 web 两端各出 `a11y_last_frame()` 树读数，对快照不对像素；对拍工具形态与容差口径在本件定。
  4. **系统接口 stub 策略**：能力探测 → 页面内提示「当前环境不支持」→ 不崩（2026-12-09 用户拍板）；文件、剪贴板、托盘、窗口控制等原生面统一此通道。
  5. **mng dev web 形态**：构建 js 产物 → 本地 http 服务 → 开浏览器看界面；dev 全链耗时读数（尽调点 4）随形态设计做。
  6. **挂载点生命周期**：挂载时机、挂载点元素、多实例挂载口径。
     - 探针实测坑：极简 HTML 无 body 内容元素时解析器把 script 归 head、`document.body` 为 null，挂载直接崩——正式设计必须显式化挂载时机。

## 待拍板与悬件

- [ ] **GPU 档契约线**：win10 排障会话里两组请示均未拍板——做哪几件待定
  - 三个动作：「env 库单源 + 全窗 3D 直出 + 三档降级」写进 roadmap「已规划」；真机测 B 排进真机清单，已排见开发待办；VM 检测代码迁进 native-env。
  - 落地四件：三条铁律加能力矩阵写进 roadmap 作对外承诺；`native-gui-design` skill 加效果分级；`l1_probe` 与 Linux VM 闸的内联检测迁到 native-env 单源化；L1 对 GDI 两档 A/B 上屏探针。
  - env 库单源：虚拟机与 GPU 档的判定只在 native-env 留一份，C 桩里 Windows 与 Linux 两段内联检测删掉——现状两套并存，这台 VM 第一版关键词漏判就是漂移的教训。
  - 效果分级：GPU 档的观感加成必须有 CPU 档等价简化版，任何界面不允许只有 GPU 档才好看才可用。
  - 全窗 3D 直出：整个窗口画面由 GPU 的 3D 管线直接绘制，不再 CPU 光栅合成；独立小批，不必等 L2。
    - L2：控件级 GPU 渲染档，比只管上屏的 L1 更进一步。
  - 附带可选项：`NATIVEGUI_GPU_FORCE=1` 逃生开关——让 VM 也能强制开 GPU 档测重配，随真机测 B 结果一起定。
- [ ] **native-env 是否发 mooncakes**：独立成库的成立前提是对外发布，至今未正式拍板——发布前需定
  - mooncakes：MoonBit 的官方包仓库，别人用 moon 命令从这里装依赖。
- [ ] **窗口状态记忆的 roadmap 口径**：标 ✅ 却挂着「待验：真机清单」，用例文档没有对应条目，示例也没接 `remember_geometry`——没有真机入口
  - 窗口状态记忆：关窗前记下位置、尺寸与最大化档，下次开窗恢复。
  - 待定：补一个示例入口后写真机清单验收，或改 ⏳ 并进「mng new 脚手架接会话恢复」那条一起做。
- [ ] **文档台账待收口**：三件都不是功能开发，定口径后一次做完
  - roadmap「组件文档与教程」：教程已可运行、11-04 起组件页已改按家族分页、13 个组件页配图为 0——待定拆条（教程收账、配图降 ⏳）还是整条标 ✅。
  - roadmap「检查器 GUI 工具」：描述仍是旧设计——自动刷新无频率、样式分组、缺组件视图与附窗，且与「inspector 服务化」「组件树统一口径」两条重复——待定重写指向 HL-5.x 用例，或并入服务化条；英文站无路线图，不用同步。
  - 提案收纳(2026-12-09):`inspector-service.md` 已删——检查器服务化已合入,待验面在 roadmap「检查器 GUI 工具」与 HL-5.x 用例;`window-material.md` 原样保留。
## CI 与门禁

- [x] **local_ci.sh sync 的 win10 删除清单**：✅ 闭环（2026-12-09）——实跑「删除项对齐 151 条」，「测试文档」与今日新推文件完好，win 独有陈货（airtype 整目录、.DS_Store 垃圾）清空
  - 首跑连环踩坑与终形态见 `experience/adaptation/windows.md`：win10 sshd 默认 shell 是 powershell（`-Command` 的 `$_` 被外层展开成空）、ps1 必须带 UTF-8 BOM（GBK 吞换行并行）、`Get-Content` 不认孤立 LF、BSD `tr` 非法字节中止——powershell 交互一律 `-File` 化（`scripts/win/sync_*.ps1`）
  - dll 判据事实修正：dll 从未归位（11-27 归位失败，`copy-dll.ps1` 的源副本也无），sync 对齐面被过滤不碰 dll 无损失——下次 win 腿构建时 prebuild 自动下载自愈
  - 顺带：`repo.old-graveyard` 留底确认无丢失可删

## 空闲动画与内存治理·真机复验·用户执行

- [ ] **中央动画登记表 + wgpu 每帧对象释放**：代码已合入——mac 腿已验 2026-12-08（SC-0.4 / SC-0.5 / GPU 画布直验页），剩 win 同口径复验
  - 根因：eff_chart_t 构造期起 50ms 自续涟漪链且不看可见性，离树控件的 invalidate_id 回退整窗，演示板空闲即 21fps 全窗重绘；wgpu L1 present 每帧 swapchain texture / command encoder / render pass encoder 三对象缺失 Release，mac 实测逐帧泄露
  - 改动：gui/ui 新增中央动画登记表，表空即停、离屏停表、on_draw 喂表复活；eff_chart_t / gif / carousel 三组件迁入；stub.c L1 补三处 Release 与 loader 两个符号；gui-gpu canvas.c 的 cv_pass、draw_texture、finish 三条命令 encoder 与 render pass 补 Release——2026-11-29 读码补齐，见 experience/adaptation/common.md
  - mac 本机读数：空闲 CPU 21–28% 降到约 0.1%，原生泄露 40 秒 2356 个对象归零，100 秒 RSS 仅 +48KB 走平
  - mac 真机读数 2026-12-08：静置 CPU 到 0、2 分钟内存 +0.7 MB 噪声级走平；切页动画正常走、离页 CPU 即回 0、切回续帧不跳变、停转钮生效；GPU 画布页静置 CPU 1–2%、内存波动非单调（166.9 回落 161.9）
  - 边界：sysmonitor 真机另有一条残余泄漏与本案不同源，读数勿混判——见开发待办 sysmonitor 条
  - 验证·用户执行（剩 win 腿）：
    4. win 同口径复验：静置 CPU 接近空闲档，无持续占用——无头 ssh 预读数（2026-12-09）：内存 48.5→48.6 MB 走平 ✅；CPU 单核忙等（100%）判无头会话口径失真不作数，真机桌面复验留晚上
  - 真机抓出的登记表误摘 bug 已修复并 mac 真机收口（2026-12-09），教训回写 `experience/adaptation/common.md`

## mng 工具链复验·用户执行

- [ ] **dev 页无壳复验**：执行者：用户执行——`cd examples/hello && mng dev` 起应用，与 `moon run .` 的生产形态对照
  1. 按 ⌘⌥I——mac——或 F12——Windows/Linux 开检查器附窗：组件树里 `ui-scroll-content` 下直接是模板根 `ui-col`，没有 `mng-page` 行
  2. 两形态对照 hello 声明式页：卡片宽度、内边距、与下方「基本窗口示例」的间距一致
  3. 改 `hello.mng` 标题文字保存：热更后布局不跳，下方区块位置不动
  4. 给模板根加 `flex: 1` 一类样式改动保存：dev 表现与生产构建一致
     - flex: 1：让控件占满父容器剩余空间的样式写法。
  - 用例：HL-1.4、HL-1.5、HL-5.9

- [ ] **mngui 向导壳**：`moon install ./tools/native-gui-tools/mng && moon install ./tools/native-gui-tools/mngui` 后裸 `mng`：
  - mng：本仓的开发者工具命令行，管新建工程、dev 热更、体检与打包发布。
  - mngui：mng 的图形向导外壳，五步引导建工程、起应用。
  - install 按可执行包逐个装，装模块路径会报 not a main package
  1. 应开向导窗
  2. 五步走通：体检四项 ✓ → 建 demo 工程 → 起 dev 应用窗弹出 → 关向导 dev 仍在 → 完成页命令可选中复制
  3. 图标步给一个 1024 PNG：应落 `assets/icon.png` 且 `mng.toml` `icon` 键接上；给错路径应红字提示且工程不回滚
  4. 无显示机裸 `mng` 应回 usage
     - 场景：SSH 远程这类没有图形界面的环境。
  5. 观感三件：任意页步骤条整体撑满窗宽；点数字方块换内容但高亮不动、顶部出预览提示条；「返回当前步」回进度页
     - 步骤条判据：连线随窗拉伸不缩成点。
- [ ] **mng run / check / test**：
  - 范围：任一工程。
  1. `mng run`：build 后前台起应用，Ctrl-C 退出码透传
  2. `mng check -p <包>`：参数透传
  3. `mng test`：故意改挂一个测试，退出码非零
- [ ] **mng icons**：`mng icons <任一 1024 PNG> -o /tmp/ic`——mac 出 `.ico` + `.icns` + `.iconset` 十档；linux / win 只出 ico 并提示 icns 跳过
  - .ico / .icns / .iconset：Windows 图标、macOS 图标、macOS 图标集三种图标文件形态。
  - 取证：mac 的 `.ico` 用 `file` 命令验，应识别为 MS Windows icon resource。
- [ ] **mng ffmpeg-dll**：`mng ffmpeg-dll --dry-run` 打印计划不落盘；去 `--dry-run` 后 audio / video exe 旁应齐 5 支 dll；`--run` 起示例
  - 平台：Windows。
- [ ] **工程面板**：已有工程裸 `mng` 应开「mng 工程面板」窗：
  - 前提：体检 ready 有效；ready 是 doctor 体检全绿后写入的就绪标记。
  - 界定：非五步向导。
  1. 标题下工程路径可选中复制
  2. 四按钮：打包 / 发布 / 启动热更 / 刷新日志
  3. 点打包后提示 pid，跑完刷新日志出 tail
     - 样式：等宽字体末 60 行。
  4. 无 `mng.toml` / `moon.mod` 目录裸 `mng` 仍进新建向导
  5. dev 形态不跳向导
     - 界定：dev 形态指 `_build` 起的。
- [ ] **mng new 脚手架冒烟**：
  1. 仓库内 `mng new demo1`
     - 裸名即建工程。
     - demo1 需加进 `moon.work` members，否则按注册表解析。
  2. `cd demo1 && moon run .` 起窗
  3. `mng new page pages/about`；VS Code 命令面板「MNG: 新建页面」
     - 行为：父目录现建。
  - 热更步（原第 3 步）2026-12-09 随桌面热更降档删除——热更只在 web 端。
- [ ] **Windows LSP 跳转**：Windows 真机 VS Code 里验跳转落点与行号口径
  - LSP：语言服务器协议，编辑器与编译器之间传补全、跳转、诊断的标准通道。
  - 范围：含 hover 的 `moon ide` 桥。
- [ ] **mng LSP 令牌与跳转批**：`moon install ./tools/native-gui-tools/mng` 重建后 VS Code Reload Window，逐项验
  1. class 跳转：模板里 class 条目跳到 `<style>` 定义行
  2. `var(--` 令牌补全：候选带中英文档说明、选中整段替换，不再吐坏 JSON 致提示全失
  3. 令牌 hover 与语义高亮
  4. `<ui-scroll-view>` 补全无红、包级组件函数出现在候选
- [ ] **Windows dev 唤醒**：Windows 下 `mng dev` 唤醒链路真机验证
  - 补充：真机执行。
  - 前置已修：build 派生弃 shell 改 spawn_wait 原生重定向（Windows 实测 cmd 单参引号会吃参数）、source map 落点与 lsp 反查认反斜杠——`mng dev` 在 Windows `run` 留空也应直起，不再报「sh 起不来」与「写不出 source map」。
  - 状态：已合入待真机。
- [ ] **握手与折层**：
  - HOT：热更新，小改动不重启应用、原位生效。
  - COLD：改动超出热更范围时走重启生效。
  1. `examples/hello` 起 `mng dev`，改 `hello.mng` script 加新 Store 保存 → 该改本应 COLD；若工具侧先推了 HOT 补丁，日志应出 `[HOT→COLD] 握手不符：注册表键集落后…` 随后 `[COLD] … 应用已重启`、应用回首页
     - 回归判据：不再出现「补丁失败」后界面停在旧树。
  2. 正常 HOT 日志 `[HOT] 补丁已应用`，应用日志同步
     - 范围：只改字面量。
  3. components「事件与布局」页给 `hover_group` 挂 `class=[style(padding=14.0)]` 条目，内缩应按 class 走
     - 优先级：散参数 < class。
- [ ] **检查器真机清单**：按 `测试文档/测试用例.md` 1.5 节 HL-5.1～5.4、5.6～5.9 与 A11Y-9 走，HL-5.5 已撤销
  - 检查器：开发期看界面控件树、读数与样式的工具；独立窗口连应用内的检查服务，与 mngui 向导壳同一可执行，mng 二进制不链 GUI 库。
  - HL-5.1～5.2：`mng dev` 起 hello 后 `mng inspect tree` / `shot` / `style <id>` 三命令取数；不经 `mng dev` 起的应用 inspect 连不上——未注入零监听。
    - TSV：制表符分隔的行文本，一行一条记录。
  - HL-5.3～5.4：`mng mcp` 的 initialize / tools/list / tools/call 三行 stdio 全链，含 `--run` 自拉起应用。
    - MCP：让 AI 助手调外部工具的标准协议；stdio 即走标准输入输出。
  - HL-5.6～5.7：`mng inspect --gui` 图形检查器——左树约 1 秒自动刷新、选中在 hello 上出高亮框并跟随、样式五字段表单直改、拖动与点击不卡。
  - HL-5.8：默认树每个模板标签一行、自定义组件也是一行；「内部实现」开关与 `tree --full` 行数对照。
  - HL-5.9：应用窗按 ⌘⌥I 或 F12 开关附窗，树里是应用窗自己的控件；叉掉再按能重开；样式表单「应用」「还原」生效。
  - A11Y-9：读屏听 hello 模板页，组件根朗读为组节点、名字报模板标签——三平台读屏器各跑一遍。
  - 附：Windows 管道臂由 CI Windows 腿回证。

## 示例与控件复验·用户执行

- [ ] **showcase 组合案例页真机冒烟**：`examples/showcase/pages/combo.mng` 布局组件包裹控件与表单组件的组合案例
  1. `cd examples/showcase && moon run .` 起窗——组合卡片标题行、推荐胶囊、两组四格、分隔线、页脚说明按 8 刻度呈现，无塌陷无裁切
  2. 点 Primary 按钮输入框出「你好，native-gui！」、点 Default 清空、输入框可输入可清除
  3. 复选「启用功能」与开关 ON / OFF 同步联动（共用一个 Store）
- [ ] **示例矩阵真机冒烟**：`examples/components`、`examples/system`、`examples/canvas`、`examples/hello` 四示例各起一次，侧栏页逐页点开——起得来、不空白、不崩
  - 背景：showcase 收拢改名为 components，新增 system 与 canvas，hello 改 mng 单文件入门样例；roadmap 该条挂「待验：真机冒烟」。
- [ ] **布局缺省对齐 web**：窗根竖排顶层撑满窗宽、行容器子项缺省撑满行高，按 TP-1.2 与 SC-6.5 走
  - Stretch：flexbox 交叉轴拉齐——子项沿垂直于排列方向的轴撑满容器。
  1. `moon run examples/theme-playground` 起窗拖宽再缩回——四张卡左右随窗拉伸铺满内容区，不留右侧空白带
     - 用例：TP-1.2。
  2. `moon run examples/components` 进「代码文档」页 Markdown 段看三处——列表序号 / 圆点贴首行顶、表格单行格与多行格上缘对齐、引用竖条与整块内容等高
     - 用例：SC-6.5。
  3. `moon run examples/hello` 起窗拖宽——整页卡片随窗宽铺满，高度仍按内容
  4. 抽查原先行内居中的段落没有走样——工具行、面包屑、sysmonitor 顶栏的图标文字不被拉变形
     - 需居中的容器显式传 `align_items=Center`。
- [ ] **新窗首帧**：`cd examples/hello` 依次开三档子窗，**不动鼠标**每扇窗内容立即可见
  - 回归判据：不再白屏等鼠标。
- [ ] **托盘图标与右键菜单**：hello 按 HL-3.1～3.3、system 按 SC-11.6 走——mac 腿已验 2026-12-08，剩 Windows / Linux 两腿
  - 托盘：系统桌面上通知区域的小图标，点它弹菜单。
  - 图标：纯月兔剪影——只有兔子头脸、不带窗口；浅色 / 深色模式下纯黑 / 纯白剪影，Windows / Linux 跟随系统明暗换黑白。
  - 右键菜单 hello：右键托盘弹「关于窗 / 分隔线 / 退出」；「关于窗」开一次关于窗再点收一次；「退出」整应用退出、托盘图标不残留。
  - 右键菜单 system：右键菜单默认已挂且选中项回调跑到——「冒个提示 / 退出」。
- [ ] **hello 开关窗**：同一档按钮「打开 → 关闭」单例；子窗标题栏关闭后 ≤200ms 按钮回「打开」；提示语为单页组件与开发工具说明、无热更字样
  - 判据：重复点不叠加。
- [ ] **sysmonitor 改版**：按 `测试文档/测试用例.md` 第 9 节 SM-1.1～1.7、SM-2.1～2.6、SM-3.1～3.7 走
  - 左栏六项菜单：处理器 / 内存 / 网络 / 磁盘 / 显卡 / 进程；右栏窄于 400 时横向滚动；CPU 各核小图换行。
  - 左栏精简：CPU 与显卡型号移到右栏详情页；内存只留利用率 / 物理内存 / SWAP；磁盘只留「读」「写」两行速率，不再逐行列挂载点。
  - 右栏：网络只列实体网卡；磁盘无 loop / 光驱 / 网络盘；显卡页无温度段。
  - 进程页：搜索 / 结束 / 中文状态 / 列宽拖动 / 表格填满；按钮后新增「内存 RSS」读数——未选中显示「—」，选中显示该行数值，多选只取第一行，搜索排序后读数仍对应当前选中行。
  - 重点回看：左栏是否清爽、磁盘读写速率与磁盘详情页一致、其它交互没退化。
- [ ] **窗口功能迁 hello**：hello 整页纵滚——mng 入门页 → 基本窗口示例 → 三段窗口功能；透明测试窗卡片外**透出桌面不呈黑底**；components 侧栏不再有「窗口」页；用例 HL-4.1~4.3
  - 三段窗口功能：窗口 API / 多窗口 / 透明度，瘦身定案。
  - 透明度段无「背景穿透」按钮，主窗不提供。
  - 透出判据：mac 透明档已拦 GPU 档。
  - 侧栏变化：少一项、其余页照常。
- [ ] **模板 v-for**：components「数据展示」页「模板列表」段按 SC-4.11 走——加 / 删首 / 清空、行序一致、无残影；`mng dev` 下改 `vfor_demo` 行模板应 `[HOT→COLD]` 带原因重启
- [ ] **项目级 build 与 dev watch**：
  1. `cd examples/components && moon run ../../tools/native-gui-tools/mng -- build`：应列全部模板 OK 且 `moon check` 过
     - 生成码会被覆盖成生产形态；CI 对账认 dev / 生产两种形态任一，直接提交也过，要回 dev 形态跑一轮 `mng dev`。
  2. `mng dev` 跑着时新建 `.mng` → 日志 `[NEW]` 并自动重启；删除 → `[GONE]` 清生成码；改 `main.mbt` → `[SRC]` 并重启
  3. 双形态提交：把生产形态生成码推一次，CI 生成物对账腿应过
     - 执行者：CI。
     - 双形态：同一份生成码文件，`mng dev` 写热更形态、`mng build` 写生产形态。
- [ ] **hello mng 冒烟**：`moon run examples/hello` 起窗，按 HL-1.x 输入名字 / 步进计数 / 重置；同目录 `mng dev` 改 `hello.mng` 保存看声明页热更
  - 用例：HL-1.4。
- [ ] **热更真机复验**：
  - 环境：`cd examples/hello`，`mng.toml` 已提交。
  - 平台：下列步骤走 mac；`<style>` 段布局属性样式化另需 Linux 真机走一遍。
  1. `moon run ../../tools/native-gui-tools/mng -- dev` 起应用
  2. 改 `hello.mng` 标题 / 提示字面量保存 → HOT
     - 读数：mng 日志 `[HOT] 补丁已推送`、应用日志 `HELLO-DEV: 模板补丁已应用`；`<style>` 类规则的字号 / 颜色值随保存热更
  3. 改插值与按钮回调里的受限表达式 → 受限文法内 HOT；新函数 / 新符号 → `[HOT→COLD]` 带原因
  4. 改 script 状态声明 → COLD，重启后自动回首页
  5. stepper 调到 7 再只改字面量走 HOT，值仍 7；COLD 后回 0
     - 判据：状态保活。
  6. v-for 面：`cd examples/components` 起 `mng dev`，改 `pages/vfor_demo.mng` 行模板应 `[HOT→COLD]` 带原因重启
     - 用例：SC-6.6。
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
  - 主题 JSON 改色：dev 档 `mng.toml` `theme` 键存盘即重载。
- [ ] **窗口族探测口径**：无合成器的 Linux 会话上 `shell_caps()` 的 `opacity` / `transparent_bg` 位应为 false，`set_transparent_bg` 应回 `Unsupported` 而非静默无效；`native_handle()` 三平台返回值非 0 且能喂平台 API
  - 合成器：Linux 图形会话里把各窗口画面合成上屏的系统服务。
- [ ] **浮层原生档 Linux 复验**：browser 示例按 BR-1.4——↑↓ / 回车 / Esc 键盘、开着再点按钮直接收起不闪、点外收起且不触发被点控件、弹出无闪现
  - 浮层：气泡、下拉、菜单这类浮在页面内容上方的弹出组件。
- [ ] **通知 urgent 二档**：同一应用分别发 `urgent=true` 与 `urgent=false`——前者出横幅、后者只进通知中心不出条；系统设置关「时间敏感」授权后再发 `urgent=true` 回落静默；状态行 `backend=` 应报 `un-user-notification`
  - 平台：mac。
  - 缺省：`urgent=true` 为缺省档。
  - 其余平台读数：Linux 报 `dbus`、Windows 报 `win-balloon`。
- [ ] **终端控件真机验收**：控件已合入但没挂进任何示例，没有真机入口——先在 components 挂一页，挂完按下列面验
  - 终端控件：库里的 `terminal`，等宽网格显示命令行文字，喂文本即可用。
  - 验收面：16 / 256 / truecolor 三档着色；转义控制串清洗后不花屏；回看缓冲、滚动条与拖选；键入经 `on_input` 出口回显。
    - truecolor：一千六百多万色的完整彩色。
    - 回看缓冲：滚上去还能看到的历史输出行。

## 发布与更新复验·用户执行

> 产物钉死四件：macOS DMG、Windows setup、Linux deb + AppImage；tar.gz 与 PKGBUILD 不做。Linux 自动更新走 AppImage 单文件替换，deb 档报新版本引导下载。
>
> - DMG：macOS 的磁盘映像安装包，打开拖进应用目录即装。
> - NSIS：Windows 的安装包制作工具，setup 安装器由它生成。
> - deb：Debian 系 Linux 的软件包格式。
> - AppImage：Linux 的单文件免安装应用格式。

- [ ] **A1 mac 打包**：`cd examples/components && moon run ../../tools/native-gui-tools/mng -- package`——`.mng/dist/` 应出 `Native GUI Showcase.app` + `showcase-0.1.0-darwin-aarch64.dmg/.zip` 三件；挂 DMG 拖装运行；看 Dock 图标与资源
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
- [ ] **A2 mng publish**：`cd examples/components && moon run ../../tools/native-gui-tools/mng -- package && moon run ../../tools/native-gui-tools/mng -- publish --no-upload --repo <owner>/<repo>`——`.mng/dist/update.json` 应含 darwin-aarch64 的 zip 条目；真上传档核 draft Release 产物清单后删
  - 前置：装 gh 并 `gh auth login`。
  - zip 条目：url 指 releases/download、sha256 与 `shasum -a 256` 一致。
- [ ] **release-app CI 首跑**：推 tag `app-v0.1.0` 触发——打包腿出 DMG / zip、汇总腿出 `update.json` 并发 draft Release；win / linux job 骨架已注释预置，对应腿合入后取消注释启用
  - 执行者：用户执行。
  - update.json：只含 darwin-aarch64 的 zip 条目。
- [ ] **A3 Windows 预编译包自包含复验**：执行者：用户执行——Windows 机 `moonx tools\native-gui-tools\scripts\collect_bin.mbtx` 后 `bin\` 应含 16 个 exe + `lib\`（ffmpeg 5 支 dll + wgpu_native.dll）+ `assets\audio`（1.mp3 / 1.lrc）+ `assets\video`（1.mp4 / 1.srt）
  1. 整包复制 `bin\` 到仓库外任意目录，双击 `audio.exe` / `video.exe`——窗口出现且默认演示文件能播
  2. 任一含 GPU 画布的示例应有画面——`lib\wgpu_native.dll` 命中，不落 CPU 降级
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

- [ ] **ffmpeg-mbt 裸流解码 + 无编码器构建（A 批，✅ 已发布 0.3.0，2026-12-09）**：moonscrcpy 急用，ffmpeg-mbt 零依赖、就地 `moon publish` 不等 master 合并
  - 任务一 RawVideoDecoder：C 桩 vf_raw_* + MoonBit 面 + wbtest（h264/h265/av1 三素材按 AU 拆包喂）+ 素材入 src/testdata——mac 实测 12/12 全绿（h264 12 帧 / h265 别名 10 帧 / av1 libdav1d 软解 9 帧）
  - 任务二构建裁剪：三平台统一 `--disable-encoders --disable-muxers --disable-avdevice --disable-avfilter`（postproc 已随 ffmpeg 8.1 上游移除，选项写上反而构建失败）；av1 走 libdav1d（原生 av1 解码器是 hwaccel 包装无硬件直接失败）；av1 软解在 vendor 归档实证（mac C 探针 + Linux 容器探针 + 搬家后 $ORIGIN 零配置互认）
  - mac 归档 7.9MB 无编码器版已产 vendor-v1 Release 并回填 sha；Linux 归档 x86_64 9.9MB 同批；**Windows 归档 8.0MB 自编版已产 vendor-v1 Release 并回填 sha（2026-12-09 workflow 首跑成功，9 轮编排修复：dav1d C11 atomics 三坑 + msys2 link 冲突 + nasm PATH + meson 库名 + CRT 形态，见 workflow 文件内注释）**；vendor/include 已替换为自编 9.0.2 头（5 目录无编码器口径）
  - 挂账（不阻塞）：vendor/*.lib 仍为旧 BtbN 内容（与新 dll ABI 兼容）——workflow 已补「导入库复制进 prefix/lib」修复（ffmpeg msvc 构建不自动装 .lib），下次触发 workflow（如 ffmpeg 升级）时 artifact 会带上，届时替换并删 avdevice.lib/avfilter.lib
  - **发布与回执（2026-12-09）**：`moon publish` 200 OK；干净工程 `moon add NoahLiu/ffmpeg-mbt@0.3.0` 实装 `.mooncakes` 核实 version=0.3.0，双用例真解通过——Demuxer 容器路 96x64 出 24576 字节、RawVideoDecoder 裸流路 max_width=160 缩放出 160x120 共 76800 字节，`ffmpeg_version()=4129126`（63.1.102 = ffmpeg 9.0.2）；用户窗口冒烟 audio/video 通过
  - gui-media 依赖钉已升 @0.3.0（moon.work 按名+版本匹配，漏改本地解析直接失败）；gui-media 本体版本号不动、不发版
- [ ] **gui 及其他依赖库 patch 发版 + master 合并（B 批，等真机测试收口）**：用户本地很多测试未测完，这批推迟
  - 发布链先上游后下游：yoga-mbt 0.1.3、mdparse 0.1.2、native-gui 0.3.5、gui-gpu 0.1.1、gui-media 0.2.1（随钉 ffmpeg-mbt@0.3.0）、gui-webview 0.2.1、native-gui-tools 0.1.1；native-env 零改动不发
  - 全仓钉版批照 f5426909（0.3.4 发版提交）形态：examples/experiment 钉版 + 脚手架兜底版本 + roadmap/TODO 仓外腿说明同批
  - dev → master 走 PR 预跑（ci.yml 只在 push master/mac 与 pull_request 触发，dev 的 358 提交从未过远端 CI）——PR 上 CI 与 size-gate 全绿再 merge，merge 后 `gh run watch` 收口
  - ci.yml Windows 缓存 key 随新归档升级（归档先 `gh release upload` 再改 key，顺序颠倒 Windows 腿 404）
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

- [ ] **win sysmon 桩三小修**：`sysmon.c` 两处 DLL 加载器引用漏释放、PDH 查询对象每采样漏一个、nvidia-smi 缓存条件永真致读数不刷新
  - DLL 加载器引用：Windows 每加载一次系统库记一笔引用，用完要还，不还会攒句柄。
  - PDH：Windows 的性能计数器接口，查一次拿一个对象要还。
  - 验证·用户执行：win 真机跑 sysmonitor 30 分钟，任务管理器看句柄数不增、显卡读数随时间会刷新

- [ ] **GPU 上屏档加固与 Windows 帧节奏·五批落地**：Windows 真机 GPU 档没挂上（任务管理器应用名下无 GPU 引擎）、动画全在 CPU、帧间隔被 15.6ms 系统定时器量化成 44fps 整——五批修复，原「Windows 真机 GPU 档行为」条目并入此处
  1. 批 1 探测改按显卡判：适配器型号含硬件显卡名放行，CPU hypervisor 位——物理机开 Hyper-V 或内核隔离也会置位、`modules/native-env/env/vm.mbt` 已记「裸机误报头号来源」——降为兜底
  2. 批 2 呈现档可观测：每窗实时档位读数、GPU 画布页改读、PROF 加 tier 行
  3. 批 3 帧节奏：`wm_now_ms` 改 QPC、等待接高精度定时器、刷新回调走 DwmFlush、刷新率读真实值
  4. 批 4 脏区增量上传：WriteTexture 直写纹理，滚动帧只传视口条带
  5. 批 5 尺寸变化走标准重配：撤「尺寸变了永久回退 CPU」，原 checkout 15ac9682 复测口径由本条全屏 / 缩放真机清单取代
  - 判据与回填：`NATIVEGUI_GPU_LOG=1` 起 components 见「L1 探测通过」「窗口呈现挂上 GPU 档」、GPU 画布页呈现档 on、任务管理器应用名下出现 3D 引擎；PROF 间隔 p50≈16.7ms、p95 不足 18ms；缩放 / 最大化 / 全屏各五次不崩且 tier=gpu 保持——通过后 roadmap 移「已实现」并标平台状态