> 状态：已搁置（2026-12-12）。窗口呈现档（L1）已剥离，回归纯 CPU 光栅；本文保留作未来 GPU 直驱的参考，不再作为当前计划。

# 系统 GPU 直驱·去 wgpu 化

> - 状态：调研稿，待拍板。
> - 前置准绳：`渲染架构演进建议.md` §1.2「多个 Renderer + 独立 Present Backend」——本稿是该准绳在「Present Backend 选型」上的落地提案，不改三模式架构。

## 一、动机

wgpu（vendor wgpu-native 动态加载）在这条链上有三个实测痛点：

| 痛点 | 实证 |
|---|---|
| 发布依赖重 | `wgpu_native.dll` 30MB+ 的 Rust 产物，源缺失即 GPU 档降 CPU；A3「预编译包自包含」卡在它上 |
| VM / 软渲染行为不可控 | VM 里 lavapipe/QXL 的「present 报成功但屏不更新」「wgpu 校验 panic 直接 abort 进程」（见 experience/adaptation/linux.md 与 windows.md 冻结排查节） |
| 黑盒难取证 | Rust 栈内部 panic 绕 VEH，`NATIVEGUI_CRASH_LOG` 拿不到现场 |

系统级 GPU API（Windows D3D11 / macOS Metal / Linux Vulkan）全部随系统分发、零发布依赖、行为在自己手里。

## 二、范围分层

L1 上屏档对 GPU 的需求极薄：CPU 位图 → swapchain 纹理 → Present，**不需要自定义 shader**：

| 阶段 | 内容 | 工作量 | 收益 |
|---|---|---|---|
| 一 | Windows L1 present 换 D3D11 直驱（`IDXGISwapChain1` FLIP 模型 + `UpdateSubresource`/`CopyResource`） | 小 | `wgpu_native.dll` 从 Windows 发布产物消失，A3 改口径；VM「报成功不上屏」自消解（可加 `GetFrameStatus` 自检自救） |
| 二 | mac L1 换 Metal 直驱（`CAMetalLayer` 已在挂，`MTLTexture` 替换 blit） | 小 | 同上，mac 发布去掉 wgpu 依赖 |
| 三 | Linux L1 换 Vulkan 直驱 | 中 | loader/ICD 依赖仍在但属系统组件；lavapipe 场景行为可控 |
| 四（决策点） | GpuCanvas（GPU 画布 2D/3D）的去向 | 中~大 | 见「四、决策点」 |

## 三、决策点（待拍板）

1. **GpuCanvas 三选一**：
   - a. D3D11/Metal/Vulkan 自写管线（顶点/像素 shader + 深度缓冲，三平台各一套，工作量大）
   - b. 保留 wgpu 仅服务画布（dll 仍随发布走，`bin\lib\` 保留——去 wgpu 化只完成 present 半边）
   - c. 画布暂降 CPU（3D 演示收进 experiment，产品面等 gui-3d 独立模块再定——roadmap 已有「3D / 场景图归未来 gui-3d」口径）
2. **Linux 臂去留**：Vulkan 直驱的 loader/交换链复杂度显著高于 D3D11/Metal；Linux 可以最后做、或暂保留 wgpu（Linux 发布形态是 deb/AppImage，dll 依赖痛点弱）。
3. **`gui-gpu` 模块去留**：MoonBit API（`@gpu.Canvas`）保留换底座（调用方零改动），还是随 wgpu 一并退役（调用方改 `@render` 的 Gpu trait）。

## 四、兼容与迁移面

- CI 矩阵：`MNG_WGPU_LIB=off` 的显式关闭断言改为「wgpu 加载器移除后删除该开关」；GPU 验证仍只在 mac 腿跑真 Metal。
- 测试用例：SC-16.x（GPU 扩展探测 / 呈现档读数）改判据——探测读数从「wgpu 适配器型号」改「系统 API 设备描述」。
- experience 记录：`experience/adaptation/common.md` 的 wgpu 族（五处硬伤、queue 写不落地、弹层 L1 禁用等）标记「仅 wgpu 时代适用」，直驱版另记。
- `NATIVEGUI_GPU_LOG` / `NATIVEGUI_L1=0` / `NATIVEGUI_GPU_FORCE` 诊断口语义保留。

## 五、判据

- `bin\lib\` 不再含 `wgpu_native.dll`，`collect_bin` 警告行删除。
- 真 Windows 硬件显卡机器：`NATIVEGUI_GPU_LOG=1` 起 components 见 D3D11 设备描述与「窗口呈现挂上 GPU 档」，PROF `tier=gpu`、帧间隔 p50≈16.7ms。
- VM（QXL/WARP）：呈现档回退原因仍如实报「适配器非硬件显卡」，不崩。
- 现有视觉回归用例（SC-16.8/16.9 像素对拍、HL 用例）全绿。
