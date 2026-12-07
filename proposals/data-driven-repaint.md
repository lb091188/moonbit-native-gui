# 数据驱动局部重绘：整窗广播收窄为按控件或子树标脏

> **状态**：已收账（2026-12-07）——批 1 合入 2026-11-22；批 2 合入 2026-12-07（chart 交互类 10 处收窄 + GIF / 仪表盘动画拍同改 + 2 处冗余标脏删除）；批 3 评估收口维持整窗，见 §3。收益基线 Windows 腿读数仍待补（探针待办挂 TODO「探针读数」节）。
> **起因**：TODO.md「数据驱动局部重绘」——Store / Signal 数据回调仍走 `host_repaint_all` 整窗广播；TODO 旧数 122 处已陈旧，当前实测 185 处。
> **决策**（本批定案方向）：
> - 主路线收窄标脏：数据回调把「所有在窗整窗置脏」改为「涉事控件矩形置脏」，复用现有脏区裁剪与控件剔除。
> - 不做组件内增量绘制：标脏收窄后，绘制端按脏区裁剪自动只画涉事矩形，图表改一个点只画图表矩形由现有管线直接达成。
> - mdview 不立项：滚动呈现已由条带快路径解决，内容变化即重建树、无常驻更新场景。
> - 前置读数：mac 腿已采齐，Windows 腿待用户补跑。

## 1. 现状核账

### 1.1 已有局部置脏的环节

| 环节 | 机制 | 证据 |
| --- | --- | --- |
| 指针悬停 / 捕获链 | `mark_state_chain` 并涉事控件矩形 | gui/widget/app.mbt |
| 按键目标链 | 消费后按链逐控件标矩形 | gui/widget/app.mbt |
| 焦点切换 | 前后两件各标矩形 | gui/widget/app.mbt |
| 滚动 | 视口局部置脏 + 整数位移条带快路径 | gui/ui/scroll.mbt、app.mbt |
| style 过渡与关键帧动画 | 每拍 `invalidate_id` 按控件标脏，收敛停表 | gui/style/transition.mbt、keyframes.mbt |
| 绘制端消费 | 单矩形裁剪 + 控件整棵剔除（纯光栅臂） | gui/render/raster.mbt `clip_bounds`、gui/widget/widget.mbt `widget_cull_skip` |

### 1.2 仍是整窗广播的环节

| 环节 | 规模 | 说明 |
| --- | --- | --- |
| Store / Signal 订阅回调 | 主体——`follow_store`、`bind_node` / `swap_node`、`when`、`watch_theme`、`text_dyn` | 订阅只为重绘，回调一律 `@widget.invalidate()` |
| chart | 21 处 | 数据改一点、悬停、图例切换全整窗 |
| gui-media | 24 处 | 播放器进度与状态 |
| 点击成交 Up | 兜底 | on_click 改的 Store 常影响悬停链外兄弟，刻意整窗一帧 |
| GIF 换帧、拖放、浮层开着 | 少量 | 现状整窗 |

- `@widget.invalidate()` 全库 185 处：gui/ui 99、gui-media 24、gui/chart 21、examples 27、其余 14。

## 2. 收益读数

`frame_cost_probe` 的 `paint_full` 与 `paint_clip` 差值就是收窄收益依据（双平台同采 2026-12-07，release，1400×900）：

| rows | mac paint_full | mac paint_clip | mac 倍数 | win paint_full | win paint_clip | win 倍数 |
| --- | --- | --- | --- | --- | --- | --- |
| 15 | 1.95 ms/帧 | 0.15 ms/帧 | 13.0 | 5.4 ms/帧 | 0.50 ms/帧 | 10.8 |
| 60 | 2.35 ms/帧 | 0.15 ms/帧 | 15.7 | 7.9 ms/帧 | 0.45 ms/帧 | 17.6 |
| 240 | 2.45 ms/帧 | 0.20 ms/帧 | 12.3 | 8.1 ms/帧 | 0.75 ms/帧 | 10.8 |

- 裁剪框外的控件整棵跳过遍历，visit 从 1940 降到 180——收益来自「不跑 on_draw」，不是绘制本身变快；visit / skip 双平台逐位一致（260 / 1160 / 4760），剔除行为跨平台一致。
- mac `paint_full` 较 2026-11-21 首采基线（3.55 / 5.2 / 5.5）近乎减半——滚动治理批（条带快路径 + 文本绘制缓存）的叠加收益，非本提案独立读数。
- Linux cairo 腿量不到剔除收益，skip 恒 0 属预期；Windows 腿已补（2026-12-07，ssh 无头跑）。

## 3. 收窄路线分期

- 批 1 订阅回调带控件 id：`bind_node` / `when` / `text_dyn` / `relabel` / `watch_theme` / `follow_store` 的回调从 `@widget.invalidate()` 改按控件标脏。
  - 机制：复用 `invalidate_id`（跨窗按控件 id 标矩形，未命中回退整窗）——gui/widget/host.mbt 已有。
  - 难点：订阅发生在组件构造期，回调闭包要拿到控件实例 id；构造后 id 才定，需要「订阅先挂、id 后补」的槽位或回调时现查。
  - 收窄后同批处理回收：控件销毁时退订，防悬空 id 反复回退整窗。
  - 实施记录（2026-11-22 合入）：`follow_store_at` 组件根绑定 50 处落地；`text_dyn`/`relabel` 例外维持整窗——文本宽度变化会挪兄弟，需「位置变化控件自动标脏」配套，本批不碰（同批 3 维持理由）。
- 批 2 chart：悬停、图例、数据变更改按图表控件标脏；数据变更随批 1 的 follow_store 通道自动收窄，本批只补悬停与图例。
  - 实施记录（2026-12-07 合入）：折线/柱状（components:bar_hit）、环形（donut_hit）、矩树（treemap hit）、图例（interactive legend）、提示框（tooltip Move/Leave）悬停 10 处与缩放滚轮、GIF 换帧、仪表盘平滑动画拍改 `invalidate_id`；图例 on_toggle 与折线/柱状/环形/图例四处的「invalidate 兜画布」维持整窗——主画布非 visible 订阅者、绘制期现取，可见性变化画布全重画必要；graph/gauge 的 `subscribe_id` 回调删冗余标脏（follow_store_at 同源已标）。
  - 安全判据：`ci_tooltip_pos` 已把提示框钳制在画布内不出界（tooltip.mbt 头注），悬停收窄无溢出残影风险。
- 批 3 兜底收窄：点击成交 Up、GIF 换帧、拖放——点击兜底依赖「控件 → 订阅面」反向索引，是全案最难一块，放最后单独评估，收益不够可以维持整窗兜底现状。
  - 评估结论（2026-12-07）：GIF 换帧已随批 2 收窄；点击成交 Up（app.mbt Up 链 `schedule_paint`）、拖放兜底**维持整窗**——点击低频且 on_click 改的 Store 常被绘制期现取、反向索引建不全，整窗兜底一帧代价可接受（app.mbt:1195 既有注释即设计记录）；拖放拖影跟随指针全窗移动，收窄收益小。

## 4. 判据与验证

- `frame_cost_probe` Windows 腿补跑，贴 `paint_full` / `paint_clip` 的 visit / skip 与差值——与 mac 腿合并成收益基线。
- 库测试全绿；`gui/widget` 现有脏区 wbtest 不回退。
- 真机：改一个 Store 数值，检查器确认脏区只落图表矩形；mac 本机可验，Windows 待用户。

## 5. 风险与开放点

- 一个 Signal 多控件订阅：标脏按订阅者逐个并矩形，跨窗各自落账，语义不变。
- 布局侧：脏区只省绘制不省布局，relayout 每帧全量跑——布局增量重排是另一批事，本提案不碰。
- present 恒整帧上屏，无平台局部上屏通道——收窄收益止步于绘制段，上屏段不动。
