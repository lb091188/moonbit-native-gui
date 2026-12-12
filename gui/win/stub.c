// MoonBit 原生 GUI 栈的平台后端桩：一个文件、三条平台分支，对外是 ffi.mbt
// 那套 wm_* 统一 API（MoonBit 侧 window.mbt 平台无关，上层只认这一层）。
//
//   _WIN32        → Win32 真实现。由 moon 的 native-stub 自编（windows.h 走
//                    MSVC 自带 SDK 路径，实测可达，探针记录见 adaptation），
//                    系统库链接参数由 prebuild 的 Windows 分支下发。
//   WM_STUB_GTK   → GTK3 真实现（Linux）。仅 scripts/prebuild 钩子 带
//                    -DWM_STUB_GTK + pkg-config 头文件路径编译进
//                    build/libyue_win_stub.a；moon 的 native-stub 拿不到
//                    GTK 头路径（link_configs 只有链接期字段，G0 实测），
//                    所以不带宏的那次编译必须落不进这个分支。
//   其余（macOS） → 占位空实现，保证链接不断符号。
//   WM_STUB_LINUX_PLACEHOLDER → Linux 缺 GTK 开发包时的降级占位（prebuild
//                    带此宏编 libyue_win_stub_ph.a，见 scripts/prebuild.mbtx），
//                    与其余平台共用同一份占位实现；Linux 无宏的 native-stub
//                    编译仍然落不进任何分支（空 TU 口径不动）。
//
// 分支顺序有讲究：Linux 上 native-stub 也会编译本文件（不带宏），必须让
// 它编出空翻译单元——否则 wm_* 会与 prebuild 的 .a 双定义。空 TU 在本链
// 已验证可行（原 portable 文件在 Linux 上就是空编）。
//
// 形态约束（都来自本仓实测，docs/zh/adaptation.md）：
// - 循环归 MoonBit：这里只提供「等一等」与「跑已就绪的事件」两个动作，不自带
//   主循环；等待多久由 MoonBit 侧 shell 的 Loop::wait_budget 给（负数即无限等，靠
//   wakeup 位回来）。
// - 不做 C→MoonBit 回调：事件以「每窗口标志位 + 消费式取事件」暴露，避开蹦床
//   形参错位那一类坑（docs/zh/adaptation.md「MoonBit ↔ C ABI」）。
// - 像素缓冲归 MoonBit：present 收到的就是 yue/render 的 Bitmap（ARGB32 预乘，
//   小端字节序 B,G,R,A），本层只负责贴屏，与离屏快照同源。

// MoonBit 运行时：造一个 Bytes 对象（桩里往外返回文本时用）。这里必须显式
// 声明——本文件由 prebuild 直接编，拿不到 moon 的 moonbit.h 包含路径；不声明
// 就是隐式声明，cc 会按「返回 int」假定，x86-64 下指针被截成 32 位，调用方拿
// 到的是垃圾地址（实测 SIGSEGV）。签名与 ~/.moon/include/moonbit.h 逐位对齐。
extern void *moonbit_make_bytes(int size, int value);

/* 快照通道用到的标准头在各分支里先后才包含，这里统一提前带一份（重复包含无害） */
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

/* —— 语义快照通道（无障碍阶段 1/3 共用）——
 * MoonBit 每帧推一段 TSV（一行一个控件：id\tparent\trole\tname\tstate\tvalue\t
 * text\tx\ty\tw\th\tkind，kind 是第 13 列组件类型名，inspector 用；读屏不用），
 * 这里只做存储；平台臂（macOS NSAccessibility / Windows
 * UIA / Linux AT-SPI）从这份表读。整体替换、按值拷贝——删掉的控件下一帧就没了。
 */
#define WM_A11Y_MAX 4096
typedef struct WmA11yRow {
    int32_t id;
    int32_t parent;
    int32_t enabled;
    char role[32];
    char name[256];
    char state[32];
    char value[64];
    char text[512];
    double x, y, w, h;
    char kind[64];
} WmA11yRow;

void wm_a11y_publish(const uint8_t *blob, int32_t len, int32_t count);
int32_t wm_a11y_count(void);
const WmA11yRow *wm_a11y_row(int32_t i);
/* 读屏动作队列与焦点通道定义在文件末「实现 TU」段，平台臂在文件前部就要用
 * （mac 的 press 动作、accessibilityFocusedUIElement），这里前置声明。 */
void wm_uia_action_push(int32_t idx, int act);
int32_t wm_a11y_focus(void);
/* 动作码：在控件中心合成一次点击（Windows UIA 的 Invoke/Toggle/Expand 与
 * macOS AX 的 press 同压这一档，MoonBit 侧 a11y_action_poll 解码派发）。 */
#define WM_UIA_ACT_CLICK 1

/* GPU present 档（L1）每窗状态与入口：三臂共有，实现在文件末「实现 TU」段
 * （平台臂在文件前部就要用，这里前置声明，与读屏动作队列同户型）。 */
typedef struct WmL1 {
  void *surface;
  void *tex;
  void *tex_view;
  void *bind;
  int sw, sh; // surface 已配尺寸（窗口客户区）
  int tw, th; // 上传纹理已配尺寸（位图）
  int on;     // GPU 档挂上：各臂贴像素路径据此停手
  int dead;   // 该窗永久回退（对象建不出 / present 失败）
  int stale;  // 离开过最小化：下次呈现前强制走 surface 重建重配
  int fail_streak; // 连续取不到有效 drawable 的次数（mac 上首帧窗口未布局会踩）
  char note[96]; // 本窗回退原因（呈现档读数用；挂上 GPU 时为空）
  int src_stype;              // 0 = 未暂存；否则 WGPUSType_SurfaceSource* 值
  unsigned char src_desc[64]; // 建 surface 的平台源描述符整块（重建时照抄）
} WmL1;
int wm_l1_available(void);
WmL1 *wm_l1_slot(int64_t id); // 各臂给窗口的 L1 槽（无窗/无表回 NULL）
void *wm_window_present_status(int64_t id); // 每窗呈现档读数（Bytes 回文）
void *wm_l1_surface_xlib(WmL1 *st, void *display, uint64_t window);
void *wm_l1_surface_hwnd(WmL1 *st, void *hinstance, void *hwnd);
void *wm_l1_surface_metal(WmL1 *st, void *layer);
int wm_l1_window_bind(WmL1 *st, void *surface, int sw, int sh, int bw, int bh);
int wm_l1_window_present(WmL1 *st, const unsigned char *rgba, int bw, int bh,
                         int sw, int sh, int dx, int dy, int dw, int dh);
int wm_l1_window_repaint(WmL1 *st, const unsigned char *rgba, int bw, int bh,
                         int sw, int sh);
void wm_l1_window_drop(WmL1 *st);
void *wm_l1_gpu_status(void);

/* 崩溃取证（Windows 诊断档，实现在 crash_log.c）：
 * NATIVEGUI_CRASH_LOG=1 时记录面包屑并在异常时落 mng_crash.log；
 * 默认关，未开启时 wm_crash_mark 只花一次 load+branch。其余平台是空实现，
 * 调用点不必加平台宏。 */
void wm_crash_install(void);
void wm_crash_mark(const char *label, long a, long b);
void wm_crash_note(const char *s);

#if defined(_WIN32)

// ---------------- Win32 后端 ----------------

// 本 TU 全用 W 系 API：强制 UNICODE 让 IDC_* 等宏取宽字符变体（默认 ANSI
// 变体是 LPSTR，与 LoadCursorW 的 LPCWSTR 形参类型不合，MSVC C4133）
#ifndef UNICODE
#define UNICODE
#endif
#ifndef _UNICODE
#define _UNICODE
#endif
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <intrin.h> // __cpuid（虚拟化检测，_WIN32 段专属）
// WIN32_LEAN_AND_MEAN 会把 shellapi.h 一并裁掉，而托盘（W20c）要的
// Shell_NotifyIconW / NOTIFYICONDATAW / NIM_* / NIF_* 全在它里面，必须显式引。
#include <shellapi.h>
#include <imm.h> // IME 纯通道（W6）：ImmGetContext/ImmSet*Window/ImmNotifyIME
#include <objbase.h> // WIC / 拖放要的 COM 基础（interface 宏）
// WM_GETOBJECT 入口判据：coreapi.h 里的宏，数值 -25。本 TU 不引 UIA 头——
// 接口头只由 uia_provider.c 引一次（多 TU 引会撞链接期重复定义，
// 见 experience/adaptation.md「Windows 全链首编」）。
#ifndef UiaRootObjectId
#define UiaRootObjectId (-25)
#endif
#include <stdint.h>
#include <string.h>
// 本分支用 snprintf 格式化注册表读出的主色（缺了它 MSVC 报 C4013 隐式声明，
// 默认返回 int 并与 varargs 混用，是「能编过但口径不可信」的形态）；
// IME 段的宽串转 UTF-8 走 malloc/free，故 stdlib 也要
#include <stdio.h>
#include <stdlib.h>
#include <stdarg.h> // 拖放诊断落盘 wm_dnd_log 的可变参数（W23a/b 排查用）
#include <io.h> // LOG_FILE 改道段：_dup2 / _get_osfhandle / _fileno / _isatty
#include <wchar.h> // 菜单标签拼接用 wcsncpy/wcslen/wcsncat（W20a）
// 图标加载（W20f）：PNG 无原生 Win32 入口，只能走 WIC 从内存解码；COM 初始化
// 与 CoCreateInstance 在 objbase.h。GUID 常量由 wincodec.h 声明、链接期取
// windowscodecs.lib / uuid.lib（C 模式用不了 __uuidof，与 W14 文件对话框同条坑）。
#include <objbase.h>
#include <ole2.h> // 跨进程拖放：IDropTarget/IDataObject 与 RegisterDragDrop 在 ole2.h
#include <wincodec.h>
// 任务栏进度（§6.3）：ITaskbarList3 与 TBPF_* 在 shobjidl.h；GUID 常量
// （CLSID_TaskbarList / IID_ITaskbarList3）经 uuid.lib 链接期取符号
#include <shobjidl.h>
// 拖出（W23b）：CF_HDROP 的内存布局 DROPFILES 与 SHDoDragDrop 走 shlobj.h——
// 只引 shobjidl.h 时这两个在本工具链里取不到（实测 DROPFILES 报未声明），
// shellapi.h 也不含（同探针头注释）。
#include <shlobj.h>

#define WM_MAX_WINDOWS 32

typedef struct {
  uint32_t keysym;
  uint32_t code; // 0 键按下 1 键释放 2 按钮按下 3 按钮释放 4 指针移动 5 滚轮
  int32_t x;
  int32_t y;
  int32_t dx;
  int32_t dy;
  // 精确滚量（±1 是方向刻度；这里带幅度：Windows delta/120、GTK smooth 增量、
  // mac scrollingDelta）。0 = 平台只给了方向刻度，消费方回退 int 槽。
  double dx_f;
  double dy_f;
  uint32_t mods;
} WmEv;

typedef struct {
  HWND hwnd;
  int need_draw;     // 需要重绘（WM_PAINT 或尺寸变化后置 1）
  int resized;       // 尺寸变了，本次取事件时回报新宽高
  int closing;       // WM_CLOSE / WM_DESTROY（MoonBit 驱动销毁）
  int width;         // 客户区物理像素（per-monitor v2，整栈物理像素口径）
  int height;
  int pending_w;
  int pending_h;
  // 帧拷贝：present 时把像素复制进来。**不能只存 MoonBit 的指针**——那是
  // paint_frame 里的局部 Bitmap，函数一返回就成了 GC 的猎物，WM_PAINT 晚些
  // 时候去贴读到的就是悬垂内存（实测：窗口内容整片纯黑，而绘制过程一切正常）。
  // 本缓冲归桩所有，按尺寸增长复用。
  unsigned char *frame;
  int frame_cap;
  // 双缓冲贴帧：present 写进 DIB section 位面，WM_PAINT 从 memory DC 一次
  // BitBlt。StretchDIBits 直画窗口 DC（经 DWM 重定向面）在滚动这类大块更新
  // 时会闪——合成抓到半成品；且 1:1 的 StretchDIBits 也远慢于位面 BitBlt。
  HDC mem_dc;
  HBITMAP dib;
  HBITMAP dib_old;
  unsigned char *dib_bits;
  int dib_w;
  int dib_h;
  WmL1 l1; // GPU present 档（L1）每窗状态（核心在文件末实现 TU 段）
  int cursor_kind;   // 0 默认/1 手/2 文本/3 横向/4 纵向
  char commit[256];  // 已提交文本（UTF-8；WM_IME_COMPOSITION 的 GCS_RESULTSTR）
  int commit_len;
  char preedit[256]; // 组合串（UTF-8；GCS_COMPSTR，仅供自绘，不进文本状态）
  int preedit_len;
  int preedit_caret;
  int preedit_active;
  // 输入框光标的客户区矩形（wm_im_set_cursor 落点，IME 组合/候选窗按它摆）
  int im_cx;
  int im_cy;
  int im_cw;
  int im_ch;
  int im_cursor_set;
  // 窗口增强（W20e）：最小客户区尺寸（0 = 该轴不限制，WM_GETMINMAXINFO 拦）；
  // 自绘标题栏拖拽区（客户区像素矩形，w/h<=0 = 无，WM_NCHITTEST 内返回
  // HTCAPTION 交系统拖窗）；无边框开关（自绘标题栏形态）。
  int min_w;
  int min_h;
  int drag_x;
  int drag_y;
  int drag_w;
  int drag_h;
  int borderless;
  // 全屏现场（wm_window_set_fullscreen）：进屏前的样式与位置，退屏还原
  int fullscreen;
  LONG_PTR fs_style;
  WINDOWPLACEMENT fs_wp;
  // 隐藏驻留（W23 hide）：hide 前记下客户区左上角，show 时复位
  int hidden;
  int hidden_x;
  int hidden_y;
  // 显隐事件（W23b）：hide/show 真实转换各置一位，wm_event 弹出一次。
  // 隐藏不产生平台失焦事件，宿主靠 Hidden 清在途输入法组合串。
  int hidden_ev;
  int shown_ev;
  int focus_lost; // 刚失去键盘焦点（WM_KILLFOCUS；浮层「点外收起」与输入法交接用）
  // 拿到过键盘焦点（WM_SETFOCUS）：浮层「失焦即收起」的武装判据——映射期的
  // 焦点来回只发 focus-out，没拿到过焦点的失焦不算「用户点了别处」。
  int focus_gained;
  int popup;    // 这扇窗是弹层窗（wm_window_set_popup 标过；wm_show 据此补 z 序）
  int want_focus; // 弹层要不要键盘焦点：0 = 不激活（菜单/下拉，键盘归 owner）
  int pending_show; // 弹层延迟显示：等首帧内容 present 后再 ShowWindow（防空框黑影）
  HWND owner;   // 弹层的 owner（GWLP_HWNDPARENT 同步设的句柄，看它的 TOPMOST 带）
  // 透明（W33）：trans_want 是上层意图，trans_mode 是当前实际档位。
  //   0 = 普通档：GDI 贴图 + SetLayeredWindowAttributes(LWA_ALPHA) 做整窗 alpha
  //   1 = 逐像素档：GDI 贴图不参与合成，改由 UpdateLayeredWindow(ULW_ALPHA) 提交
  // 两档都要占 WS_EX_LAYERED，而 LWA_ALPHA 与逐像素 alpha 互斥（同一时刻只能
  // 一种），故必须由 mode 决定谁在管这个位，不能各自开各自的。
  // 逐像素档要求客户区 == 整窗（提交的位图就是整窗内容），故限无边框形态。
  int trans_want;
  int trans_mode;
  int opacity; // 0–255；逐像素档当 SourceConstantAlpha 用
  HDC layer_dc;     // 逐像素档的提交面：32bpp DIB + 兼容 DC
  HBITMAP layer_bmp;
  void *layer_bits;
  HGDIOBJ layer_old;
  int layer_w;
  int layer_h;
  // 「图标下」现场（W34）：挂进壁纸 WorkerW 前的样式与父窗，切走原样还回去
  int desk_embedded;
  LONG_PTR desk_style;
  HWND desk_parent;
  // 挂进去的那扇壁纸窗本身：撤档/隐藏/销毁时要请它重画我们压过的那块，
  // 否则 WorkerW 不自绘暴露区，壁纸上留着本窗最后一帧（真机「残影」）
  HWND desk_host;
  WmEv evs[64];
  WmEv last;
  int ev_head;
  int ev_count;
} WmWindow;

#define WM_MAX_SURFACES 64
typedef struct {
  HWND hwnd; // 面板子窗；非 NULL 即槽在用。窗随父销毁（Win32 父子关系），槽位由 wm_close 清
  int64_t window_id;
  int kind;
  int x, y, w, h;
} WmSurface;
static WmSurface wm_surfaces[WM_MAX_SURFACES]; // 槽 0 未用，句柄 = 槽号（1 起）

static WmWindow wm_windows[WM_MAX_WINDOWS]; // 槽 0 未用，句柄 = 槽号（1 起）
static int wm_next_id = 1;
static HWND wm_waker = NULL; // 仅消息窗口：wm_wakeup 的投递目标（跨线程叫醒）

/* 前置声明：UTF-8 → UTF-16 的公共转换（定义在文件后半），窗口增强（W20e）
 * 的改标题等入口在它之前定义。 */
static WCHAR *wm_utf8_to_wide(const char *s);
/* 前置声明：图标表取句柄（W20f 的图标表定义在窗口增强之后）。 */
static HICON wm_icon_get(int slot);
/* 前置声明：拆窗时撤销外部拖入挂接（W23a 的拖入段定义在窗口之后，RevokeDragDrop
 * 必须在 DestroyWindow 之前）。 */
void wm_dragdnd_disable(int64_t id);
/* 前置声明：宿主整层重建（W34 的「图标下」段定义在窗口之后，hide/close 要在
 * 撤下子窗之后叫它）。 */
static void wm_desk_purge(HWND host);
static void wm_desk_repaint_host(WmWindow *w);

/* 菜单句柄表（W20a）：下标即对外句柄（1 起）。每个槽存一个 HMENU——菜单条或
 * 子菜单都占一个槽；子菜单的 HMENU 由 CreatePopupMenu 建、AppendMenuW(MF_POPUP)
 * 挂进父。槽 0 未用。命令 id 表与「可点击项前序序号」对齐，供回调对表。 */
#define WM_MAX_MENUS 32
static HMENU wm_menus[WM_MAX_MENUS];
static int wm_menus_next = 1;

/* ---- 全局快捷键（W20b）---------------------------------------------------
 * RegisterHotKey 注册的热键以 WM_HOTKEY 投给**线程消息队列**（hwnd 传 NULL
 * 时），所以不需要窗口槽：本文件另起一张进程级表，槽号即对外 id。命中时
 * WndProc 收不到（消息进的是注册线程队列），改由 wm_hotkey_poll 在 MoonBit
 * 的泵里主动抽——与 DBus 线「宿主周期 pump」同一形态，避免 C→MoonBit 回调。
 * 注册 id 与窗口无关。
 * 表声明必须在 wm_pump 之前（pump 里要截 WM_HOTKEY 置位）。 */
#define WM_MAX_HOTKEYS 32
static int wm_hotkeys[WM_MAX_HOTKEYS]; // 1 = 已注册；下标即对外 id
static int wm_hotkey_fired[WM_MAX_HOTKEYS]; // 1 = 本轮已触发待取
static int wm_hotkey_fired_count = 0;

/* ---- 原生菜单（W20a）-----------------------------------------------------
 * 菜单是**每窗口一份**（HMENU 挂 SetMenu），菜单项点击经 WM_COMMAND 回来。
 * 与热键同一形态：C 侧不回调 MoonBit，命中时把「命令 id」压进进程级队列，
 * MoonBit 侧 `wm_menu_poll` 在泵里抽；回调（MenuItem::on_click）由模型层按
 * native_id 持表（见 shell/menu.mbt 与其翻译层）。
 * 句柄用「进程级表下标」表示（与窗口槽同制）：建菜单树是逐节点 FFI，节点句柄
 * 就是表下标，MoonBit 侧拿着它继续往下加子项。命令 id 从 1000 起递增分配，
 * 与「可点击项」一一对应。表要在 wm_pump/wm_wndproc 之前声明（两处都要用）。 */
#define WM_MENU_CMD_BASE 1000
// id 池大小。实测 Win32 单菜单项数上限约 1168（见 menu_backend_probe.c），池
// 取 2048 保证 > 单菜单上限 ⇒ 只填一个菜单绝不会回绕、也就不会自相撞 id。
#define WM_MENU_CMD_MAX 2048
static int wm_menu_cmd_next = WM_MENU_CMD_BASE; // 下一个待分配命令 id（成功才推进）
// 已触发待取的命令 id 队列（环形；满了丢最旧）
static int wm_menu_fired[64];
static int wm_menu_fired_head = 0;
static int wm_menu_fired_count = 0;

static void wm_menu_push(int cmd) {
  if (wm_menu_fired_count >= 64) {
    wm_menu_fired_head = (wm_menu_fired_head + 1) % 64;
    wm_menu_fired_count--;
  }
  wm_menu_fired[(wm_menu_fired_head + wm_menu_fired_count) % 64] = cmd;
  wm_menu_fired_count++;
}

void wm_pump(void); // wm_show 里要先跑一轮就绪消息，实现在下方

// 修饰位与 base/keys.mbt 的 MOD_* 一致：1=shift 2=ctrl 4=alt 8=meta
// （meta 取 Win 键，不碰 NumLock——GTK 桩同一条教训）。
static uint32_t wm_mods(void) {
  uint32_t m = 0;
  if (GetKeyState(VK_SHIFT) & 0x8000) {
    m |= 1u;
  }
  if (GetKeyState(VK_CONTROL) & 0x8000) {
    m |= 2u;
  }
  if (GetKeyState(VK_MENU) & 0x8000) {
    m |= 4u;
  }
  if ((GetKeyState(VK_LWIN) | GetKeyState(VK_RWIN)) & 0x8000) {
    m |= 8u;
  }
  return m;
}

// VK → X11 keysym（GDK keyval 口径，与 base/keys.mbt 的 KS_* 同源）。
// 只列特殊键与字母数字基准面；可打印字符优先走 wm_char_keysym 的布局换算。
static uint32_t wm_vk_keysym(WPARAM vk) {
  switch (vk) {
    case VK_BACK: return 0xff08;   // BackSpace
    case VK_TAB: return 0xff09;    // Tab
    case VK_RETURN: return 0xff0d; // Return
    case VK_ESCAPE: return 0xff1b; // Escape
    case VK_HOME: return 0xff50;
    case VK_LEFT: return 0xff51;
    case VK_UP: return 0xff52;
    case VK_RIGHT: return 0xff53;
    case VK_DOWN: return 0xff54;
    case VK_PRIOR: return 0xff55;  // Page_Up
    case VK_NEXT: return 0xff56;   // Page_Down
    case VK_END: return 0xff57;
    case VK_INSERT: return 0xff63;
    case VK_DELETE: return 0xffff;
    case VK_SHIFT: return 0xffe1;
    case VK_CONTROL: return 0xffe5;
    case VK_MENU: return 0xffe9;   // Alt_L
    case VK_LWIN: return 0xffeb;   // Super_L
    case VK_RWIN: return 0xffec;   // Super_R
    case VK_NUMPAD0: return 0xffb0;
    case VK_NUMPAD1: return 0xffb1;
    case VK_NUMPAD2: return 0xffb2;
    case VK_NUMPAD3: return 0xffb3;
    case VK_NUMPAD4: return 0xffb4;
    case VK_NUMPAD5: return 0xffb5;
    case VK_NUMPAD6: return 0xffb6;
    case VK_NUMPAD7: return 0xffb7;
    case VK_NUMPAD8: return 0xffb8;
    case VK_NUMPAD9: return 0xffb9;
    case VK_MULTIPLY: return 0xffaa;
    case VK_ADD: return 0xffab;
    case VK_SEPARATOR: return 0xffac;
    case VK_SUBTRACT: return 0xffad;
    case VK_DECIMAL: return 0xffae;
    case VK_DIVIDE: return 0xffaf;
    default: break;
  }
  if (vk >= 'A' && vk <= 'Z') {
    return (uint32_t)('a' + (vk - 'A'));
  }
  if (vk >= '0' && vk <= '9') {
    return (uint32_t)('0' + (vk - '0'));
  }
  if (vk == VK_SPACE) {
    return 0x20;
  }
  return 0;
}

// 按键的字符面：GDK keyval 同口径——ASCII/Latin-1 原值，其余 0x01000000|unicode
// （keysym_is_printable / keysym_to_text 只认前两段，与 GDK 行为一致，更宽的
// 语言字符走 IME 线）。死键（返回负）与多字符输出按无可打印字符处理，退回
// VK 表；Ctrl 组合键把控制位从状态副本里摘掉再换算，取基准字符（GDK 的
// Ctrl+A keyval 是 'a'，修饰走 mods，控制字符会让内核的 Ctrl+A 判定失效）。
static uint32_t wm_char_keysym(WPARAM vk, LPARAM lp) {
  BYTE ks[256];
  if (GetKeyboardState(ks) == FALSE) {
    return 0;
  }
  ks[VK_CONTROL] = 0;
  wchar_t buf[8];
  int n = ToUnicode((UINT)vk, (UINT)((lp >> 16) & 0xff), ks, buf, 8, 0);
  if (n != 1) {
    return 0;
  }
  uint32_t u = (uint32_t)buf[0];
  if (u >= 0x20) {
    return u; // 可打印（含中文）：Unicode 码点即内核口径
  }
  // 控制字符按 X11 口径给关键 keysym——内核的 KS_* 就是这一套（Tab=0xFF09、
  // Return=0xFF0D、Backspace=0xFF08、Escape=0xFF1B、Delete=0xFFFF）。早先按
  // GDK 约定给 0x01000000|u，宿主认不出 Tab/回车（实测：Tab 被当可打印字符
  // 插进输入框、回车提交失灵）
  switch (u) {
    case 0x08:
      return 0xff08;
    case 0x09:
      return 0xff09;
    case 0x0d:
      return 0xff0d;
    case 0x1b:
      return 0xff1b;
    case 0x7f:
      return 0xffff;
    default:
      break;
  }
  return 0;
}

// 滚轮跨 HWND 探针槽：web 能力桩（WebView2）在 create 时注册
// 「屏幕坐标是否落在网页上，是则返回该处理的引擎窗口」。函数指针而非
// 直接 extern 调 wb_*——不用 web 包的 app 链接不到那些符号。
static int64_t (*wm_wheel_probe)(int64_t sx, int64_t sy) = NULL;
void wm_set_wheel_probe(int64_t (*fn)(int64_t sx, int64_t sy)) {
  wm_wheel_probe = fn;
}

static void wm_push(WmWindow *w, const WmEv *ev) {
  // 指针移动先合并：队列里最后一条也是**未消费**的移动时直接替换（位置是状态、
  // 不是流水，只留最新一条语义不丢）。一帧（真机 300–500ms 量级）里能攒下上百条
  // 移动事件，64 槽的队列会被它们塞满，随后的抬起/滚轮就整批丢掉——真机表现正是
  // 「按钮点了没反应、表头点了不排序、滚轮不滚」。合并后队列里任何时刻最多一条
  // 移动，抬起与滚轮不会再被挤掉。只在「最后一条也是移动」时替换：中间夹着
  // 按下/抬起就不动它，FIFO 语义不破。
  if (ev->code == 4u && w->ev_count > 0) {
    int last = (w->ev_head + w->ev_count - 1) % 64;
    if (w->evs[last].code == 4u) {
      w->evs[last] = *ev;
      return;
    }
  }
  if (w->ev_count >= 64) {
    return; // 满了丢弃而不是覆盖：宁可丢一个事件，不能把 FIFO 打乱
  }
  int slot = (w->ev_head + w->ev_count) % 64;
  w->evs[slot] = *ev;
  w->ev_count++;
}

// ---------------------------------------------------------------------------
// IME 纯通道（W6）：组合串与提交串都走自绘（preedit 下划线由 MoonBit 侧画），
// 系统那份组合 UI 在 WM_IME_SETCONTEXT 里滤掉。缓冲口径与 GTK 分支逐条对齐：
// commit/preedit 都是 UTF-8 字节流、preedit_caret 也是字节偏移、容量 255。
// 平台差异（记档）：legacy IMM32 没有 surrounding-text 接口（那是 TSF 的），
// wm_im_set_surrounding 只能空操作——Windows 的 IME 从自身组合状态取上下文。
// ---------------------------------------------------------------------------

// 宽串 → UTF-8 存进定长缓冲（超 255 字节截断，与 GTK 侧上限同口径）
static void wm_store_wide(char *dst, int *dst_len, const wchar_t *src, int wlen) {
  int need = WideCharToMultiByte(CP_UTF8, 0, src, wlen, NULL, 0, NULL, NULL);
  if (need <= 0) {
    dst[0] = '\0';
    *dst_len = 0;
    return;
  }
  char *tmp = (char *)malloc((size_t)need + 1);
  if (tmp == NULL) {
    dst[0] = '\0';
    *dst_len = 0;
    return;
  }
  WideCharToMultiByte(CP_UTF8, 0, src, wlen, tmp, need, NULL, NULL);
  int n = need > 255 ? 255 : need;
  memcpy(dst, tmp, (size_t)n);
  dst[n] = '\0';
  *dst_len = n;
  free(tmp);
}

// 宽串前缀的 UTF-8 字节数（组合串的光标是字符偏移，MoonBit 侧口径是字节）
static int wm_wide_prefix_bytes(const wchar_t *src, int wchars) {
  if (wchars <= 0) {
    return 0;
  }
  int n = WideCharToMultiByte(CP_UTF8, 0, src, wchars, NULL, 0, NULL, NULL);
  return n > 0 ? n : 0;
}

// 把最近下发的输入框光标矩形喂给 IME：组合窗贴光标底边、候选窗同点
static void wm_im_apply_cursor(WmWindow *w) {
  HIMC himc = ImmGetContext(w->hwnd);
  if (himc == NULL) {
    return;
  }
  POINT pt;
  pt.x = w->im_cx;
  pt.y = w->im_cy + w->im_ch;
  COMPOSITIONFORM cf;
  cf.dwStyle = CFS_POINT;
  cf.ptCurrentPos = pt;
  ImmSetCompositionWindow(himc, &cf);
  CANDIDATEFORM cand;
  cand.dwIndex = 0;
  cand.dwStyle = CFS_CANDIDATEPOS;
  cand.ptCurrentPos = pt;
  ImmSetCandidateWindow(himc, &cand);
  ImmReleaseContext(w->hwnd, himc);
}

// WM_IME_COMPOSITION：GCS_RESULTSTR → commit（已提交，进文本状态）；
// GCS_COMPSTR → preedit（仅供自绘，绝不进文本状态），光标由字符偏移换字节偏移
static void wm_im_read_composition(WmWindow *w, LPARAM lp) {
  HIMC himc = ImmGetContext(w->hwnd);
  if (himc == NULL) {
    return;
  }
  if ((lp & GCS_RESULTSTR) != 0) {
    int n = ImmGetCompositionStringW(himc, GCS_RESULTSTR, NULL, 0);
    if (n > 0) {
      wchar_t *buf = (wchar_t *)malloc((size_t)n + sizeof(wchar_t));
      if (buf != NULL) {
        int got = ImmGetCompositionStringW(himc, GCS_RESULTSTR, buf, n);
        if (got > 0) {
          wm_store_wide(w->commit, &w->commit_len, buf,
                        got / (int)sizeof(wchar_t));
        }
        free(buf);
      }
    }
  }
  if ((lp & GCS_COMPSTR) != 0) {
    int n = ImmGetCompositionStringW(himc, GCS_COMPSTR, NULL, 0);
    if (n > 0) {
      wchar_t *buf = (wchar_t *)malloc((size_t)n + sizeof(wchar_t));
      if (buf != NULL) {
        int got = ImmGetCompositionStringW(himc, GCS_COMPSTR, buf, n);
        int wlen = got > 0 ? got / (int)sizeof(wchar_t) : 0;
        wm_store_wide(w->preedit, &w->preedit_len, buf, wlen);
        int caret_chars = ImmGetCompositionStringW(himc, GCS_CURSORPOS, NULL, 0);
        int caret_bytes = 0;
        if (caret_chars > 0) {
          caret_bytes = caret_chars > wlen ? w->preedit_len
                                           : wm_wide_prefix_bytes(buf, caret_chars);
        }
        w->preedit_caret = caret_bytes > w->preedit_len ? w->preedit_len
                                                        : caret_bytes;
        w->preedit_active = w->preedit_len > 0 ? 1 : 0;
        free(buf);
      }
    } else {
      w->preedit_len = 0;
      w->preedit[0] = '\0';
      w->preedit_caret = 0;
      w->preedit_active = 0;
    }
  }
  ImmReleaseContext(w->hwnd, himc);
}

static WmWindow *wm_of(HWND hwnd) {
  LONG_PTR slot = GetWindowLongPtrW(hwnd, GWLP_USERDATA);
  if (slot <= 0 || slot >= WM_MAX_WINDOWS) {
    return NULL;
  }
  return &wm_windows[slot];
}

// 窗级设备缩放折算：客户区物理像素 ↔ 逻辑单位（MoonBit 账本口径）。
// per-monitor v2 下窗口可随屏换档，比例必须每次现查、不缓存。
// GetDpiForWindow 由 wm_init 动态取（Win10 1607+）；老系统缺导出按 96
// 折算 = 恒 100% 档，与历史物理直通行为逐位一致。
typedef UINT(WINAPI *WmGetDpiForWindowFn)(HWND);
static WmGetDpiForWindowFn wm_get_dpi_for_window_fn = NULL;

static double wm_dpi_ratio(HWND hwnd) {
  if (wm_get_dpi_for_window_fn != NULL && hwnd != NULL) {
    UINT dpi = wm_get_dpi_for_window_fn(hwnd);
    if (dpi > 0) {
      return (double)dpi / 96.0;
    }
  }
  return 1.0;
}

// 物理 → 逻辑（账本记账 / 事件入栈）
static int wm_logical_of(HWND hwnd, int v) {
  return (int)((double)v / wm_dpi_ratio(hwnd) + 0.5);
}

// 逻辑 → 物理（建窗 / 矩形出口）
static int wm_physical_of(HWND hwnd, int v) {
  return (int)((double)v * wm_dpi_ratio(hwnd) + 0.5);
}

// uia_provider.c 消费：UIA 快照矩形折算要同一窗级因子（跨 TU 共享，链接器解析）
double wm_win_dpi_ratio(HWND hwnd) {
  return wm_dpi_ratio(hwnd);
}

// 窗级设备缩放因子（MoonBit 出口）：1 逻辑单位折合的物理像素数。账本统一
// 逻辑单位后，MoonBit 侧的帧位图按 逻辑 × 此因子 开物理像素。
double wm_scale(int64_t id) {
  if (id <= 0 || id >= WM_MAX_WINDOWS) {
    return 1.0;
  }
  WmWindow *w = &wm_windows[id];
  return w->hwnd != NULL ? wm_dpi_ratio(w->hwnd) : 1.0;
}

static HCURSOR wm_load_cursor(int kind) {
  if (kind == 5) {
    return NULL; /* 5 = 隐藏指针：SetCursor(NULL) 即藏 */
  }
  LPCWSTR name = IDC_ARROW;
  if (kind == 1) {
    name = IDC_HAND;
  } else if (kind == 2) {
    name = IDC_IBEAM;
  } else if (kind == 3) {
    name = IDC_SIZEWE;
  } else if (kind == 4) {
    name = IDC_SIZENS;
  } else if (kind == 6 || kind == 7) {
    /* 6 = 张手 / 7 = 握拳：Win32 没有握拳系统光标，两张手都落 IDC_HAND */
    name = IDC_HAND;
  } else if (kind == 8) {
    /* 8 = 禁止（禁用态可交互件） */
    name = IDC_NO;
  }
  return LoadCursorW(NULL, name);
}

// pending 缓冲直贴：Bitmap 布局 = cairo ARGB32（小端字节 B,G,R,A），GDI 的
// 32bpp BI_RGB 顶底 DIB 字节口径完全一致，无需换序；负高 = 自上而下。
// 优先走 DIB section 双缓冲（一次 BitBlt）；DIB 没建起时退 StretchDIBits。
static void wm_dib_release(WmWindow *w) {
  if (w->mem_dc != NULL) {
    if (w->dib != NULL) {
      SelectObject(w->mem_dc, w->dib_old);
    }
    DeleteDC(w->mem_dc);
    w->mem_dc = NULL;
  }
  if (w->dib != NULL) {
    DeleteObject(w->dib);
    w->dib = NULL;
  }
  w->dib_old = NULL;
  w->dib_bits = NULL;
  w->dib_w = 0;
  w->dib_h = 0;
}

// 按帧尺寸建/重建 DIB section；返回 0 = 分配失败（调用方退 frame 旧路径）
static int wm_dib_ensure(WmWindow *w, int bw, int bh) {
  if (w->mem_dc != NULL && w->dib != NULL && w->dib_w == bw && w->dib_h == bh) {
    return 1;
  }
  wm_dib_release(w);
  HDC screen = GetDC(NULL);
  if (screen == NULL) {
    return 0;
  }
  w->mem_dc = CreateCompatibleDC(screen);
  ReleaseDC(NULL, screen);
  if (w->mem_dc == NULL) {
    return 0;
  }
  BITMAPINFO bi;
  memset(&bi, 0, sizeof(bi));
  bi.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
  bi.bmiHeader.biWidth = bw;
  bi.bmiHeader.biHeight = -bh; // 负高 = 自上而下，与帧缓冲行序一致
  bi.bmiHeader.biPlanes = 1;
  bi.bmiHeader.biBitCount = 32;
  bi.bmiHeader.biCompression = BI_RGB;
  void *bits = NULL;
  w->dib = CreateDIBSection(NULL, &bi, DIB_RGB_COLORS, &bits, NULL, 0);
  if (w->dib == NULL || bits == NULL) {
    wm_dib_release(w);
    return 0;
  }
  w->dib_old = (HBITMAP)SelectObject(w->mem_dc, w->dib);
  w->dib_bits = (unsigned char *)bits;
  w->dib_w = bw;
  w->dib_h = bh;
  return 1;
}

static void wm_blit(HDC dc, WmWindow *w) {
  if (w->pending_w < 1 || w->pending_h < 1) {
    return;
  }
  if (w->mem_dc != NULL && w->dib != NULL) {
    BitBlt(dc, 0, 0, w->pending_w, w->pending_h, w->mem_dc, 0, 0, SRCCOPY);
    return;
  }
  if (w->frame == NULL) {
    return;
  }
  wm_crash_mark("blit", w->pending_w, w->pending_h);
  BITMAPINFO bi;
  memset(&bi, 0, sizeof(bi));
  bi.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
  bi.bmiHeader.biWidth = w->pending_w;
  bi.bmiHeader.biHeight = -w->pending_h;
  bi.bmiHeader.biPlanes = 1;
  bi.bmiHeader.biBitCount = 32;
  bi.bmiHeader.biCompression = BI_RGB;
  StretchDIBits(dc, 0, 0, w->pending_w, w->pending_h, 0, 0, w->pending_w,
                w->pending_h, w->frame, &bi, DIB_RGB_COLORS, SRCCOPY);
}

static LRESULT CALLBACK wm_wndproc(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp) {
  switch (msg) {
    case WM_CREATE: {
      // CreateWindowW 期间就会来 WM_SIZE：槽号经 CREATESTRUCT 先行落位
      CREATESTRUCTW *cs = (CREATESTRUCTW *)lp;
      SetWindowLongPtrW(hwnd, GWLP_USERDATA, (LONG_PTR)(intptr_t)cs->lpCreateParams);
      // 建窗外框按 96 档撑的（建窗前 hwnd 未定、拿不到窗级因子），这里按
      // 真窗级因子把客户区重折一次：逻辑尺寸不变、物理外框校准到所在屏档位
      WmWindow *w0 = wm_of(hwnd);
      if (w0 != NULL && w0->width > 0) {
        int pw = wm_physical_of(hwnd, w0->width);
        int ph = wm_physical_of(hwnd, w0->height);
        DWORD st = (DWORD)GetWindowLongPtrW(hwnd, GWL_STYLE);
        DWORD ex = (DWORD)GetWindowLongPtrW(hwnd, GWL_EXSTYLE);
        RECT rr = {0, 0, pw, ph};
        AdjustWindowRectEx(&rr, st, FALSE, ex);
        SetWindowPos(hwnd, NULL, 0, 0, rr.right - rr.left, rr.bottom - rr.top,
                     SWP_NOMOVE | SWP_NOZORDER | SWP_NOACTIVATE);
      }
      return 0;
    }
    case WM_GETOBJECT: {
      // UIA 发现入口（阶段 3 首批）：读屏问「这个窗口的无障碍根对象是谁」。
      // 目前先建立入口、回 NULL provider（= 有 UIA 入口但暂无内容），
      // provider 与快照映射在下一批接 wm_a11y_row。
      if ((LONG)(intptr_t)lp == UiaRootObjectId) {
        extern LRESULT wm_uia_get_object(HWND hwnd, WPARAM wp, LPARAM lp);
        return wm_uia_get_object(hwnd, wp, lp);
      }
      return DefWindowProcW(hwnd, msg, wp, lp);
    }
    case WM_SETFOCUS: {
      // 拿到键盘焦点：给浮层「失焦即收起」武装（见 WmWindow.focus_gained）
      WmWindow *w = wm_of(hwnd);
      if (w != NULL) {
        w->focus_gained = 1;
      }
      return 0;
    }
    case WM_KILLFOCUS: {
      // 整窗让出键盘焦点（切到别的应用 / 切到别的窗）：与 GTK/mac 分支同一
      // 标志位，宿主 LostFocus 据此交还输入法会话、原生浮层据此「点外收起」
      WmWindow *w = wm_of(hwnd);
      if (w != NULL) {
        w->focus_lost = 1;
      }
      return 0;
    }
    case WM_SIZE: {
      WmWindow *w = wm_of(hwnd);
      if (w != NULL && wp == SIZE_MINIMIZED) {
        // 最小化：客户区变 0×0，但 width/height 刻意不跟着归零（GUI 逻辑尺寸
        // 应当保持），于是呈现路径会拿着旧尺寸去 acquire 一个真实为 0 的
        // surface——wgpu 那里直接 panic（本机实测：任务栏点一下必崩，
        // 0xE06D7363 出自 wgpu_native.dll 的 SurfaceGetCurrentTexture）。
        // 标记一下：还原后先重配 swapchain 再呈现。
        w->l1.stale = 1;
        return 0;
      }
      if (w != NULL && wp != SIZE_MINIMIZED) {
        int cw = (int)(int16_t)LOWORD(lp);
        int ch = (int)(int16_t)HIWORD(lp);
        if (cw > 0 && ch > 0) {
          // 客户区物理像素 → 逻辑账本（按窗级因子折算）
          int lw = wm_logical_of(hwnd, cw);
          int lh = wm_logical_of(hwnd, ch);
          if (lw != w->width || lh != w->height) {
            w->width = lw;
            w->height = lh;
            w->resized = 1;
            w->need_draw = 1;
            wm_crash_mark("wm_size", cw, ch);
            char nbuf[64];
            snprintf(nbuf, sizeof nbuf, "size -> %dx%d", cw, ch);
            wm_crash_note(nbuf);
          } else if (w->l1.stale) {
            // 从最小化还原、且尺寸没变：WM_SIZE 不会置脏，但遮挡期间屏幕内容
            // 已不保证有效；GPU 档下 WM_PAINT 又不画东西，必须主动要一帧
            w->need_draw = 1;
          }
        }
      }
      return 0;
    }
    case WM_PAINT: {
      // 有帧就贴帧、**不置 need_draw**。这条曾经置脏（「expose 即标脏，交 MoonBit
      // 重画」），但 present 自己每帧都 InvalidateRect，于是构成自维持环：
      // present → WM_PAINT → 置脏 → MoonBit 全帧重画 → present → …
      // 应用永不空闲，输入事件只能排在一帧之后（真机：1400×3520 的一帧 300–500ms，
      // 滚动/点击/悬浮全像卡住，且事件队列被鼠标移动塞满后开始丢抬起与滚轮）。
      // 重绘请求一律由 MoonBit 侧的 schedule_paint（`@widget.invalidate`）发起；
      // 这里只在「还没有任何帧可贴」（首帧之前）时才要一次。
      WmWindow *w = wm_of(hwnd);
      PAINTSTRUCT ps;
      HDC dc = BeginPaint(hwnd, &ps);
      if (w != NULL) {
        wm_crash_mark("wm_paint", w->l1.on, w->pending_w);
        if (w->l1.on) {
          // GPU 档：像素经 swapchain 直接上屏，GDI 这一趟什么都不画
          //（BeginPaint/EndPaint 只为把脏区销掉）
        } else if (w->trans_mode == 1) {
          // 逐像素档：合成面已由 UpdateLayeredWindow 整块替换，GDI 这一趟什么
          // 都不该画（画了就不透）；BeginPaint/EndPaint 只为把脏区销掉
        } else if ((w->dib != NULL || w->frame != NULL) && w->pending_w > 0 &&
                   w->pending_h > 0) {
          wm_blit(dc, w);
        } else {
          w->need_draw = 1;
          HBRUSH b = CreateSolidBrush(RGB(0, 0, 0));
          FillRect(dc, &ps.rcPaint, b);
          DeleteObject(b);
        }
      }
      EndPaint(hwnd, &ps);
      return 0;
    }
    case WM_ERASEBKGND:
      return 1; // 全窗自绘，不擦底防闪
    case WM_GETMINMAXINFO: {
      // 最小尺寸（W20e）：ptMinTrackSize 要的是**整窗**尺寸，按当前样式的
      // 非客户区把客户区最小尺寸外扩；某轴为 0 即该轴不限制（显式归 0，
      // 否则 AdjustWindowRect 会把零宽也算出 2×边框宽）。账本存的是逻辑
      // 单位，外扩前先折成客户区物理像素。
      WmWindow *w = wm_of(hwnd);
      if (w != NULL && (w->min_w > 0 || w->min_h > 0)) {
        MINMAXINFO *mmi = (MINMAXINFO *)lp;
        DWORD st = (DWORD)GetWindowLongPtrW(hwnd, GWL_STYLE);
        DWORD ex = (DWORD)GetWindowLongPtrW(hwnd, GWL_EXSTYLE);
        RECT r = {0, 0, wm_physical_of(hwnd, w->min_w > 0 ? w->min_w : 0),
                  wm_physical_of(hwnd, w->min_h > 0 ? w->min_h : 0)};
        AdjustWindowRectEx(&r, st, FALSE, ex);
        mmi->ptMinTrackSize.x = w->min_w > 0 ? (r.right - r.left) : 0;
        mmi->ptMinTrackSize.y = w->min_h > 0 ? (r.bottom - r.top) : 0;
      }
      return 0;
    }
    case WM_NCHITTEST: {
      // 自绘标题栏拖拽区（W20e）：命中即回 HTCAPTION，把拖窗交给系统；
      // 不在区内走默认（客户区/边框各自的原生语义）。
      WmWindow *w = wm_of(hwnd);
      if (w != NULL && w->drag_w > 0 && w->drag_h > 0) {
        POINT p;
        p.x = (LONG)(int16_t)LOWORD(lp);
        p.y = (LONG)(int16_t)HIWORD(lp);
        ScreenToClient(hwnd, &p);
        if (p.x >= w->drag_x && p.x < w->drag_x + w->drag_w &&
            p.y >= w->drag_y && p.y < w->drag_y + w->drag_h) {
          return HTCAPTION;
        }
      }
      break;
    }
    case WM_COMMAND: {
      // 菜单/加速键命令：LOWORD(wp) 是命令 id，HIWORD(wp) 为 0（菜单选择）
      // 或 1（加速键）。不论来源都压进队列，MoonBit 侧按 id 找回调。
      int cmd = (int)LOWORD(wp);
      if (cmd >= WM_MENU_CMD_BASE && cmd < WM_MENU_CMD_BASE + WM_MENU_CMD_MAX) {
        wm_menu_push(cmd);
      }
      return 0;
    }
    case WM_CLOSE: {
      WmWindow *w = wm_of(hwnd);
      if (w != NULL) {
        w->closing = 1;
      }
      return 0; // 不在此处销毁：先停派发、再拆对象由 MoonBit 侧驱动
    }
    case WM_DESTROY: {
      WmWindow *w = wm_of(hwnd);
      if (w != NULL) {
        w->hwnd = NULL;
        w->pending_w = 0;
        w->pending_h = 0;
        w->need_draw = 0;
        w->closing = 1; // 窗口没了也等于该退出了
      }
      return 0;
    }
    case WM_KEYDOWN:
    case WM_SYSKEYDOWN:
    case WM_KEYUP:
    case WM_SYSKEYUP: {
      // Alt+F4 放回系统：走默认派发生成 WM_CLOSE，与「窗口管理器请求关闭」
      // 同语义；其余系统键全部自己吃（F10 菜单栏、Alt+空格系统菜单本栈没有）
      if (msg == WM_SYSKEYDOWN && wp == VK_F4 && (GetKeyState(VK_MENU) & 0x8000)) {
        break;
      }
      WmWindow *w = wm_of(hwnd);
      if (w != NULL) {
        uint32_t ks = wm_char_keysym(wp, lp);
        if (ks == 0) {
          ks = wm_vk_keysym(wp);
        }
        if (ks != 0) {
          WmEv e;
          memset(&e, 0, sizeof(e));
          e.code = (msg == WM_KEYDOWN || msg == WM_SYSKEYDOWN) ? 0u : 1u;
          e.keysym = ks;
          e.mods = wm_mods();
          wm_push(w, &e);
        }
      }
      return 0;
    }
    case WM_LBUTTONDOWN:
    case WM_MBUTTONDOWN:
    case WM_RBUTTONDOWN:
    case WM_LBUTTONUP:
    case WM_MBUTTONUP:
    case WM_RBUTTONUP:
    case WM_MOUSEMOVE: {
      WmWindow *w = wm_of(hwnd);
      if (w != NULL) {
        WmEv e;
        memset(&e, 0, sizeof(e));
        if (msg == WM_MOUSEMOVE) {
          e.code = 4u;
        } else if (msg == WM_LBUTTONDOWN || msg == WM_MBUTTONDOWN ||
                   msg == WM_RBUTTONDOWN) {
          e.code = 2u;
          SetCapture(hwnd); // 按住拖出窗沿仍收移动（GDK 按下期隐式抓取的等价物）
        } else {
          e.code = 3u;
          if ((wp & (MK_LBUTTON | MK_MBUTTON | MK_RBUTTON)) == 0) {
            ReleaseCapture();
          }
        }
        e.x = wm_logical_of(hwnd, (int16_t)LOWORD(lp));
        e.y = wm_logical_of(hwnd, (int16_t)HIWORD(lp));
        // 按钮号与 GDK 一致：1 左 2 中 3 右
        e.dx = (msg == WM_LBUTTONDOWN || msg == WM_LBUTTONUP) ? 1
             : (msg == WM_MBUTTONDOWN || msg == WM_MBUTTONUP) ? 2 : 3;
        e.mods = wm_mods();
        wm_push(w, &e);
      }
      return 0;
    }
    case WM_MOUSEWHEEL:
    case WM_MOUSEHWHEEL: {
      // 悬停在网页上时轮子归网页（GTK「悬停即滚」观感）：probe 说该点是
      // 引擎窗口就原样转过去。lp 是屏幕坐标，两边的分支各自做客户区换算。
      if (wm_wheel_probe != NULL) {
        int64_t target =
            wm_wheel_probe((int16_t)LOWORD(lp), (int16_t)HIWORD(lp));
        if (target != 0) {
          return SendMessageW((HWND)(intptr_t)target, msg, wp, lp);
        }
      }
      WmWindow *w = wm_of(hwnd);
      if (w != NULL) {
        WmEv e;
        memset(&e, 0, sizeof(e));
        e.code = 5u;
        POINT pt;
        pt.x = (int16_t)LOWORD(lp);
        pt.y = (int16_t)HIWORD(lp);
        ScreenToClient(hwnd, &pt); // 滚轮的 lParam 是屏幕坐标，其余是客户区
        e.x = wm_logical_of(hwnd, pt.x);
        e.y = wm_logical_of(hwnd, pt.y);
        short delta = (short)HIWORD(wp);
        // GTK 桩口径：上/左 = 1，下/右 = -1
        if (msg == WM_MOUSEWHEEL) {
          e.dy = delta > 0 ? 1 : -1;
          e.dy_f = (double)delta / 120.0;
        } else {
          e.dx = delta > 0 ? -1 : 1;
          e.dx_f = (double)delta / -120.0;
        }
        e.mods = wm_mods();
        wm_push(w, &e);
      }
      return 0;
    }
    case WM_SETCURSOR: {
      if (LOWORD(lp) == HTCLIENT) {
        WmWindow *w = wm_of(hwnd);
        if (w != NULL) {
          SetCursor(wm_load_cursor(w->cursor_kind));
          return 1;
        }
      }
      break; // 非客户区走默认
    }
    case WM_DPICHANGED: {
      // per-monitor v2：按系统建议矩形重摆，WM_SIZE 负责记账。客户区物理
      // 尺寸没变而缩放档变了时 WM_SIZE 不来（逻辑账本会停在旧档读数上），
      // 这里无条件按新因子重报一次账本并请帧——MoonBit 侧每帧现读因子，
      // 位图与绘制变换自动跟上。
      WmWindow *w = wm_of(hwnd);
      RECT *r = (RECT *)lp;
      if (w != NULL && r != NULL) {
        SetWindowPos(hwnd, NULL, r->left, r->top, r->right - r->left,
                     r->bottom - r->top, SWP_NOZORDER | SWP_NOACTIVATE);
        RECT cr;
        if (GetClientRect(hwnd, &cr) && cr.right > 0 && cr.bottom > 0) {
          w->width = wm_logical_of(hwnd, cr.right);
          w->height = wm_logical_of(hwnd, cr.bottom);
        }
        w->resized = 1;
        w->need_draw = 1;
      }
      return 0;
    }
    case WM_IME_SETCONTEXT:
      // 组合串与候选窗由本栈自绘（纯通道），别让系统再画一份：不滤掉
      // ISC_SHOWUICOMPOSITIONWINDOW 就会在窗口上叠出输入法自带的组合窗
      lp &= ~ISC_SHOWUICOMPOSITIONWINDOW;
      return DefWindowProcW(hwnd, msg, wp, lp);
    case WM_IME_STARTCOMPOSITION: {
      // 组合开始：把最近下发的光标矩形再喂一次（有些 IME 只在这时读位置）
      WmWindow *w = wm_of(hwnd);
      if (w != NULL && w->im_cursor_set) {
        wm_im_apply_cursor(w);
      }
      return 0;
    }
    case WM_IME_COMPOSITION: {
      WmWindow *w = wm_of(hwnd);
      if (w != NULL) {
        wm_im_read_composition(w, (LPARAM)lp);
      }
      return 0;
    }
    case WM_IME_ENDCOMPOSITION: {
      WmWindow *w = wm_of(hwnd);
      if (w != NULL) {
        w->preedit_active = 0;
        w->preedit_len = 0;
        w->preedit[0] = '\0';
        w->preedit_caret = 0;
      }
      return 0;
    }
    case WM_APP + 1:
      return 0; // wm_wakeup 的投递落点（仅 waker 窗口收）
    default:
      break;
  }
  return DefWindowProcW(hwnd, msg, wp, lp);
}

int wm_init(void) {
  // 崩溃取证档（NATIVEGUI_CRASH_LOG=1）：装在窗口类注册之前，后面任何
  // 一步炸掉都能落一份现场
  wm_crash_install();
  // 本构建是 GUI 子系统进程（链接 pragma 见 win_gui.c），天生没有控制台、
  // 标准句柄为 NULL——moonbit_println 首调 GetStdHandle 缓存句柄，NULL 即
  // 终身静默丢弃：println / NATIVEGUI_PROF / 诊断口在真机上全部落黑洞（从
  // PowerShell 跑也一样）。两条出路：
  // ① NATIVEGUI_LOG_FILE=<路径>：标准句柄与 C stdout 一并重定向进该文件——
  //    任何启动方式（双击、moon run、脚本拉起）都有日志；
  // ② 从终端启动：AttachConsole 接回父控制台，标准句柄指到 CONOUT$——
  //    println 走 WriteConsoleW（终端内中文不乱码），C stdout 同步重定向。
  {
    const char *logf = getenv("NATIVEGUI_LOG_FILE");
    {
      // 重定向链逐步汇报（走取证档原生通道，不依赖 stdio）：ssh/服务会话里
      // stdin/stdout 语义与交互桌面不同，这一段任何一环静默失效都会让全部
      // 读数黑洞化且无从分辨——逐环落面包屑
      char dbg[160];
      snprintf(dbg, sizeof dbg, "logredir: in logf=%s stdout0=%p",
               logf != NULL && logf[0] != 0 ? logf : "(none)",
               (void *)GetStdHandle(STD_OUTPUT_HANDLE));
      wm_crash_note(dbg);
    }
    // 只有「本来就没有标准输出」的进程才该接管：测试宿主 / CI / 管道重定向
    // 场景下 stdout 是调用方给的管道，AttachConsole + freopen 会把它关掉，
    // 父进程读到 EOF 就把用例判成无声退出（Windows CI 上 mount_window 与
    // shell_caps 两处实证）。显式给了 NATIVEGUI_LOG_FILE 才无条件改道。
    HANDLE cur_out = GetStdHandle(STD_OUTPUT_HANDLE);
    int no_stdout = (cur_out == NULL || cur_out == INVALID_HANDLE_VALUE);
    const char *to = NULL; // 重定向目标："CONOUT$" 或日志文件路径
    if (logf != NULL && logf[0] != 0) {
      to = logf;
    } else if (no_stdout && AttachConsole(ATTACH_PARENT_PROCESS)) {
      to = "CONOUT$";
    }
    if (to != NULL) {
      // UCRT 铁律（本机 mini2..mini6 独立探针四组变体实测）：对「本进程内
      // 已持有句柄的同一文件」再开写流必撞 sharing violation——「自建
      // CreateFile 句柄 + freopen」与「stdout "w" + stderr "a" 两流同文件」
      // 都过不去（ERROR_SHARING_VIOLATION=32 / EACCES，共享位补到
      // FILE_SHARE_DELETE 也救不了），freopen_s 失败把流置 NULL，之后第一条
      // println 触发 CRT invalid parameter fail-fast（0xC0000409 秒崩；真机
      // GUI 进程 stderr 黑洞连 panic 信息都看不见）。此前「自建句柄 + 双
      // freopen + NUL 兜底」的实现实际全程落 NUL，日志恒空——本次改掉：
      // freopen 当唯一一把开真日志，stderr 单独落 NUL（流恒有效），C 侧
      // 诊断写点改走 stdout 流。
      FILE *out = NULL;
      freopen_s(&out, to, "w", stdout);
      // freopen_s 失败会把流置 NULL，之后任何 println 都触发 CRT invalid
      // parameter fail-fast 秒崩（进程还来不及留一句话）。落到 NUL 设备
      // （写入即丢弃、恒成功）保住「流恒有效」这条底线——黑洞好过失命。
      if (out == NULL) {
        freopen_s(&out, "NUL", "w", stdout);
      }
      if (out != NULL) {
        // GUI 子系统进程（标准句柄 NULL，如 Start-Process / 双击拉起）的 CRT
        // 从不初始化 std fd：freopen 后 stdout 的 fd 是新分配的 3，stderr 的
        // fd 是 -2（无效槽）——_dup2(3,-2) 必败（fd 表与 std FILE 的关联
        // UCRT 无公开接口可重绑）。stderr 不再对同一文件开第二把（CRT 两流
        // 同文件必撞 sharing violation，见上），落到 NUL 保流恒有效；C 侧
        // 诊断（l1_log / EndDraw 报告）改为写 stdout 流，随同一日志落盘。
        FILE *err = NULL;
        freopen_s(&err, "NUL", "w", stderr);
        // println 的 WriteConsoleW / write_stdio 路径认标准句柄，两个槽都
        // 指 stdout 的 OS 句柄（CONOUT$ 档即控制台句柄，WriteConsoleW
        // 终端内中文不乱码的路径保留）
        HANDLE target = (HANDLE)_get_osfhandle(_fileno(stdout));
        SetStdHandle(STD_OUTPUT_HANDLE, target);
        SetStdHandle(STD_ERROR_HANDLE, target);
        {
          char dbg2[160];
          snprintf(dbg2, sizeof dbg2,
                   "logredir: out fd=%d err_ok=%d osf=%p",
                   _fileno(stdout), (int)(err != NULL), (void *)target);
          wm_crash_note(dbg2);
        }
      }
      // PROF 两秒一行：默认全缓冲会攒到进程退出才一次倒出，真机上就像
      // 「跑完什么都没有」——置无缓冲
      setvbuf(stdout, NULL, _IONBF, 0);
      {
        char dbg[160];
        snprintf(dbg, sizeof dbg,
                 "logredir: done to=%s out_ok=%d stdout1=%p",
                 to, (int)(out != NULL),
                 (void *)GetStdHandle(STD_OUTPUT_HANDLE));
        wm_crash_note(dbg);
      }
    } else {
      wm_crash_note("logredir: 未改道（无 LOG_FILE 且终端接回未命中）");
    }
  }
  // 幂等：多窗宿主每开一扇都调一次后端初始化，而 Win32 的窗口类**同名
  // 重复注册会失败**（ERROR_CLASS_ALREADY_EXISTS）——第一次成功之后就整段复用。
  // 不这么做的话第二扇窗永远开不出（本机实测 App::open_window 返回 None，
  // GTK 分支的 gtk_init_check 本来就幂等所以只在 Windows 露出来）。
  if (wm_waker != NULL) {
    return 1;
  }
  HINSTANCE inst = GetModuleHandleW(NULL);
  WNDCLASSEXW wc;
  memset(&wc, 0, sizeof(wc));
  wc.cbSize = sizeof(wc);
  wc.style = CS_HREDRAW | CS_VREDRAW;
  wc.lpfnWndProc = wm_wndproc;
  wc.hInstance = inst;
  wc.hCursor = LoadCursorW(NULL, IDC_ARROW);
  wc.lpszClassName = L"yue_wm_window";
  if (RegisterClassExW(&wc) == 0 &&
      GetLastError() != ERROR_CLASS_ALREADY_EXISTS) {
    return 0;
  }
  WNDCLASSEXW wk = wc;
  wk.lpfnWndProc = DefWindowProcW;
  wk.lpszClassName = L"yue_wm_waker";
  if (RegisterClassExW(&wk) == 0 &&
      GetLastError() != ERROR_CLASS_ALREADY_EXISTS) {
    return 0;
  }
  // 原生子件面板类（平台批）：DefWindowProc 即可——它只是 WebView2 等原生
  // 引擎的承载矩形，自绘不走它。背景刷 NULL 免建窗到首帧之间的闪白。
  WNDCLASSEXW wsf;
  memset(&wsf, 0, sizeof(wsf));
  wsf.cbSize = sizeof(wsf);
  wsf.lpfnWndProc = DefWindowProcW;
  wsf.hInstance = inst;
  wsf.lpszClassName = L"yue_wm_surface";
  if (RegisterClassExW(&wsf) == 0 &&
      GetLastError() != ERROR_CLASS_ALREADY_EXISTS) {
    return 0;
  }
  wm_waker = CreateWindowExW(0, L"yue_wm_waker", L"", 0, 0, 0, 0, 0,
                             HWND_MESSAGE, NULL, inst, NULL);
  if (wm_waker == NULL) {
    return 0;
  }
  // 整栈自绘：per-monitor v2 声明 + 窗级 DPI 读数；都经 GetProcAddress 取，
  // 老系统缺导出不至于加载失败（声明降级系统 DPI 一档、读数按 96 折算恒
  // 100% 档，行为与历史一致）
  HMODULE user32 = GetModuleHandleW(L"user32.dll");
  if (user32 != NULL) {
    typedef BOOL(WINAPI * WmSetDpiCtx)(HANDLE);
    WmSetDpiCtx set_ctx =
        (WmSetDpiCtx)GetProcAddress(user32, "SetProcessDpiAwarenessContext");
    if (set_ctx != NULL) {
      set_ctx((HANDLE)(intptr_t)-4); // DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2
    }
    wm_get_dpi_for_window_fn =
        (WmGetDpiForWindowFn)GetProcAddress(user32, "GetDpiForWindow");
  }
  return 1;
}

int64_t wm_window_new(int width, int height, const char *title) {
  // 槽位复用（与 GTK 桩同一条修法）：多窗口宿主下附窗反复开合不能把 32 个槽
  // 吃光，否则 open_window 静默返回 None。判据取 hwnd——建窗成功必设、wm_close
  // 里 memset 清零，于是拆过的槽与没用过的槽同样可取。
  int id = 0;
  for (int i = 1; i < WM_MAX_WINDOWS; i++) {
    if (wm_windows[i].hwnd == NULL) {
      id = i;
      break;
    }
  }
  if (id == 0) {
    return 0;
  }
  if (id >= wm_next_id) {
    wm_next_id = id + 1;
  }
  WmWindow *w = &wm_windows[id];
  memset(w, 0, sizeof(*w));
  w->opacity = 255; // memset 后是 0：逐像素档会拿它当 SourceConstantAlpha，不置满窗全透
  w->width = width > 1 ? width : 1;
  w->height = height > 1 ? height : 1;
  wchar_t wtitle[256];
  int tn = MultiByteToWideChar(CP_UTF8, 0, title ? title : "MoonBit", -1,
                               wtitle, 256);
  if (tn <= 0) {
    wtitle[0] = L'\0';
  }
  DWORD style = WS_OVERLAPPEDWINDOW;
  RECT r = {0, 0, w->width, w->height};
  // 客户区口径：外框撑到客户区恰为 width×height（GTK 的 default size 同语义）。
  // 入参即逻辑单位，账本直存；建窗外框先按 96 档折算（hwnd 未定拿不到窗级
  // 因子），WM_CREATE 里按真因子校准外框——逻辑尺寸不变。
  AdjustWindowRect(&r, style, FALSE);
  HWND hwnd = CreateWindowExW(0, L"yue_wm_window", wtitle, style, CW_USEDEFAULT,
                              CW_USEDEFAULT, r.right - r.left, r.bottom - r.top,
                              NULL, NULL, GetModuleHandleW(NULL),
                              (LPVOID)(intptr_t)id);
  if (hwnd == NULL) {
    memset(w, 0, sizeof(*w));
    return 0;
  }
  w->hwnd = hwnd;
  return (int64_t)id;
}

void wm_show(int64_t id) {
  if (id <= 0 || id >= WM_MAX_WINDOWS) {
    return;
  }
  WmWindow *w = &wm_windows[id];
  if (w->hwnd != NULL) {
    wm_crash_mark("wm_show", (long)id, w->hidden);
    if (w->hidden) {
      // 唤回原位（W23）：SW_HIDE 本身保留矩形，仍按 hide 前读数摆一次，
      // 与 GTK 分支「重 map 后复位」同口径
      SetWindowPos(w->hwnd, NULL, w->hidden_x, w->hidden_y, 0, 0,
                   SWP_NOSIZE | SWP_NOZORDER);
      w->hidden = 0;
      w->shown_ev = 1; // 首次显示不发，只有隐藏过的窗才有「唤回」
    }
    if (w->popup) {
      // 弹层延迟显示：show 时内容还没 mount，立刻 ShowWindow 会先画出空框
      // （真机症状：菜单出现瞬间一道黑影/空白）。等首帧内容 present 后由
      // wm_popup_materialize 显示。
      w->pending_show = 1;
    } else {
      ShowWindow(w->hwnd, SW_SHOW);
      SetFocus(w->hwnd);
    }
    // 与 GTK 桩同口径：把 map 后已就绪的消息跑掉，再标首帧
    wm_pump();
    w->need_draw = 1;
  }
}

/* 弹层首帧内容就绪后真正上屏：z 序保险随显示一起做（owned 关系若没把弹层
 * 抬到 owner 客户区的子件（webview）之上，显式置顶一次；owner 在 TOPMOST
 * 带时弹层同带）。 */
static void wm_popup_materialize(WmWindow *w) {
  if (!w->pending_show || w->hwnd == NULL) {
    return;
  }
  wm_crash_mark("popup_show", w->want_focus, 0);
  w->pending_show = 0;
  if (w->want_focus) {
    ShowWindow(w->hwnd, SW_SHOW);
    SetFocus(w->hwnd);
  } else {
    ShowWindow(w->hwnd, SW_SHOWNA);
  }
  int owner_top =
      w->owner != NULL &&
      (GetWindowLongW(w->owner, GWL_EXSTYLE) & WS_EX_TOPMOST) != 0;
  SetWindowPos(w->hwnd, owner_top ? HWND_TOPMOST : HWND_TOP, 0, 0, 0, 0,
               SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE);
  w->need_draw = 1; // 显示后再补一帧：上屏时序不依赖任何平台回调
}

/* 请求该窗下一帧重画：原生弹层 mount 内容后调（show 时内容还没挂上，
 * 首帧画的是空框；不进这条通道，弹层重开要等鼠标事件才出内容）。 */
void wm_window_request_redraw(int64_t id) {
  if (id <= 0 || id >= WM_MAX_WINDOWS) {
    return;
  }
  WmWindow *w = &wm_windows[id];
  if (w->hwnd == NULL) {
    return;
  }
  w->need_draw = 1;
  InvalidateRect(w->hwnd, NULL, FALSE);
}

int wm_take_repaint_request(int64_t id) {
  (void)id;
  return 0;
}

int wm_l1_health(int64_t id) {
  (void)id;
  return 0;
}

/* 隐藏驻留（W23）：SW_HIDE + 记客户区左上角的屏幕坐标供 show 复位。
 * 幂等：已隐藏再调直接返回。 */
void wm_hide(int64_t id) {
  if (id <= 0 || id >= WM_MAX_WINDOWS) {
    return;
  }
  WmWindow *w = &wm_windows[id];
  if (w->hwnd == NULL || w->hidden) {
    return;
  }
  wm_crash_mark("wm_hide", (long)id, 0);
  // 记的是**整窗**原点：show 的复位走 SetWindowPos，那条 API 收的正是整窗
  // 原点。此前记客户区原点（ClientToScreen）再当整窗原点写回，带边框的窗每
  // 走一轮 hide/show 就往下左偏一个标题栏与边框的厚度。
  RECT wr;
  if (GetWindowRect(w->hwnd, &wr)) {
    w->hidden_x = wr.left;
    w->hidden_y = wr.top;
  }
  w->hidden = 1;
  w->hidden_ev = 1;
  // 「图标下」档挂着时隐藏：WorkerW 不自绘暴露区，残影是「窗消失」这一步产生的，
  // 所以先隐藏本窗再让宿主整层重建（顺序反了会在隐藏前就清，白闪一次）
  ShowWindow(w->hwnd, SW_HIDE);
  wm_desk_repaint_host(w);
}

int wm_is_hidden(int64_t id) {
  if (id <= 0 || id >= WM_MAX_WINDOWS) {
    return 0;
  }
  return wm_windows[id].hidden;
}

/* ---- 透明两档的公共件（W33）--------------------------------------------
 * 为什么不能只靠 LWA_ALPHA：它把整窗当一张不透明图统一乘 alpha，帧里
 * a=0 的像素照样被画成不透明——「背景穿透」要的逐像素 alpha 它给不了。
 * 逐像素只能走 UpdateLayeredWindow(ULW_ALPHA)：自己持一块 32bpp 预乘
 * BGRA 的 DIB，把帧原样拷进去整窗提交。这与 Bitmap 的字节口径完全一致
 * （见文件头「像素缓冲归 MoonBit」），所以不需要任何换序或预乘换算。
 * 代价是：提交的位图就是**整窗内容**，故只在客户区 == 整窗（无边框）时成立。 */
static void wm_layer_release(WmWindow *w) {
  if (w->layer_dc != NULL) {
    if (w->layer_old != NULL) SelectObject(w->layer_dc, w->layer_old);
    DeleteDC(w->layer_dc);
    w->layer_dc = NULL;
  }
  if (w->layer_bmp != NULL) {
    DeleteObject(w->layer_bmp);
    w->layer_bmp = NULL;
  }
  w->layer_old = NULL;
  w->layer_bits = NULL;
  w->layer_w = 0;
  w->layer_h = 0;
}

static int wm_layer_ensure(WmWindow *w, int bw, int bh) {
  if (w->layer_dc != NULL && w->layer_w == bw && w->layer_h == bh) {
    return 1;
  }
  wm_layer_release(w);
  BITMAPINFO bi;
  memset(&bi, 0, sizeof(bi));
  bi.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
  bi.bmiHeader.biWidth = bw;
  bi.bmiHeader.biHeight = -bh; // 负高 = 自上而下，与 Bitmap 的行序一致
  bi.bmiHeader.biPlanes = 1;
  bi.bmiHeader.biBitCount = 32;
  bi.bmiHeader.biCompression = BI_RGB;
  HDC screen = GetDC(NULL);
  if (screen == NULL) {
    return 0;
  }
  void *bits = NULL;
  HBITMAP bmp = CreateDIBSection(screen, &bi, DIB_RGB_COLORS, &bits, NULL, 0);
  ReleaseDC(NULL, screen);
  if (bmp == NULL || bits == NULL) {
    if (bmp != NULL) DeleteObject(bmp);
    return 0;
  }
  HDC dc = CreateCompatibleDC(NULL);
  if (dc == NULL) {
    DeleteObject(bmp);
    return 0;
  }
  w->layer_old = SelectObject(dc, bmp);
  w->layer_dc = dc;
  w->layer_bmp = bmp;
  w->layer_bits = bits;
  w->layer_w = bw;
  w->layer_h = bh;
  return 1;
}

/* 逐像素档的一次提交。pptDst 给 NULL（位置不动），但 **psize 必须给**：本机
 * 实测（Windows 10 19044 / DPI 96，四组合对照）「pDst=NULL,psize=NULL」与
 * 「pDst=非空,psize=NULL」两种都返回 TRUE 且 err=0 而**像素一帧都不上屏**，
 * 带 psize 的两种都立刻上屏——症状正是真机「透明测试窗整片空白」。
 * 原因直白：退回 GDI 合成面的那一步要用 psize 才知道提交面往哪块客户区贴，
 * 不给就整块不算数（文档写的是「尺寸不变可传 NULL」，与实测不符，按实测走）。
 * 非空 psize 会让 ULW 顺带把窗口设成这个尺寸；本档只在无边框形态生效，那形态
 * 下窗口尺寸本就该等于客户区，故不产生可见变化（带边框的窗不会走到这里）。 */
static void wm_layered_submit(WmWindow *w) {
  if (w->hwnd == NULL || w->frame == NULL || w->pending_w < 1 ||
      w->pending_h < 1) {
    return;
  }
  if (!wm_layer_ensure(w, w->pending_w, w->pending_h)) {
    return;
  }
  size_t need = (size_t)w->pending_w * (size_t)w->pending_h * 4;
  memcpy(w->layer_bits, w->frame, need);
  HDC screen = GetDC(NULL);
  if (screen == NULL) {
    return;
  }
  POINT src = {0, 0};
  SIZE ps = {w->pending_w, w->pending_h};
  BLENDFUNCTION bf;
  bf.BlendOp = AC_SRC_OVER;
  bf.BlendFlags = 0;
  bf.SourceConstantAlpha = (BYTE)w->opacity;
  bf.AlphaFormat = AC_SRC_ALPHA;
  UpdateLayeredWindow(w->hwnd, screen, NULL, &ps, w->layer_dc, &src, 0, &bf,
                      ULW_ALPHA);
  ReleaseDC(NULL, screen);
}

/* 普通档的整窗 alpha。逐像素档在管 layered 位时不许走这里——LWA_ALPHA 会把
 * 逐像素结果整个覆盖成「统一不透明度」，透视当场消失。 */
static void wm_apply_alpha(WmWindow *w) {
  LONG ex = GetWindowLongW(w->hwnd, GWL_EXSTYLE);
  if (w->opacity >= 255) {
    if (ex & WS_EX_LAYERED) {
      SetLayeredWindowAttributes(w->hwnd, 0, 255, LWA_ALPHA);
      SetWindowLongW(w->hwnd, GWL_EXSTYLE, ex & ~WS_EX_LAYERED);
    }
    return;
  }
  if (!(ex & WS_EX_LAYERED)) {
    SetWindowLongW(w->hwnd, GWL_EXSTYLE, ex | WS_EX_LAYERED);
  }
  SetLayeredWindowAttributes(w->hwnd, 0, (BYTE)w->opacity, LWA_ALPHA);
}

/* 按「意图 + 形态」决定实际档位：透视只在无边框时兑现（见上），边框回来就退回
 * 普通档，但 opacity 照旧生效——两个门面从此互不踩踏。 */
static void wm_apply_trans(WmWindow *w) {
  if (w->hwnd == NULL) {
    return;
  }
  int want = (w->trans_want && w->borderless) ? 1 : 0;
  if (want && w->trans_mode == 0) {
    LONG ex = GetWindowLongW(w->hwnd, GWL_EXSTYLE);
    if (!(ex & WS_EX_LAYERED)) {
      SetWindowLongW(w->hwnd, GWL_EXSTYLE, ex | WS_EX_LAYERED);
    }
    w->trans_mode = 1;
    wm_layered_submit(w); // 已有帧就立刻重提交，不必等下一次 present
  } else if (!want && w->trans_mode == 1) {
    w->trans_mode = 0;
    wm_layer_release(w);
    wm_apply_alpha(w);
    InvalidateRect(w->hwnd, NULL, FALSE);
  }
}

/* W33 窗口透明度（0–255，255=不透明）。普通档走 WS_EX_LAYERED +
 * SetLayeredWindowAttributes；逐像素档把它当 SourceConstantAlpha 乘进提交。 */
void wm_set_opacity(int64_t id, int alpha) {
  if (id <= 0 || id >= WM_MAX_WINDOWS) return;
  WmWindow *w = &wm_windows[id];
  if (w->hwnd == NULL) return;
  w->opacity = alpha < 0 ? 0 : (alpha > 255 ? 255 : alpha);
  if (w->trans_mode == 1) {
    wm_layered_submit(w);
    return;
  }
  wm_apply_alpha(w);
}

/* W34 窗口层级：0=normal 1=desktop(图标下) 2=always-on-top 3=dock
 * 4=desktop-widget(图标上)。
 * 本档承诺的是「面板身份」：不进任务栏、不进 Alt+Tab 窗口循环 —— Win32 靠
 * WS_EX_TOOLWINDOW（1/3/4 三档面板类都给，切回普通/置顶清掉）。**边框与标题栏
 * 不在承诺内**：改 exstyle 会连带把标题栏换成工具窗口的矮框，那是系统的样式规则，
 * 用户要什么外观由他自己的窗口设置与调用方的 styleMask 决定，这里不越俎代庖。
 * 「图标下」(1) 靠挂进 Explorer 的壁纸窗兑现（见 wm_wallpaper_host）：那扇窗在
 * 桌面图标之下、壁纸之上，正是这一档的位置；探不到宿主（非 Explorer 桌面）时
 * 退回 z-order 底，视觉上仍在图标之上。4 档要「图标上且本窗可交互」，不嵌入。 */

// 枚举顶层窗：找到带 SHELLDLL_DefView（画图标那扇）的窗，壁纸窗就是它**后一个**
// WorkerW 兄弟——挂进壁纸窗即处在图标之下。
static BOOL CALLBACK wm_each_desktop(HWND top, LPARAM lparam) {
  if (FindWindowExW(top, NULL, L"SHELLDLL_DefView", NULL) == NULL) {
    return TRUE;
  }
  HWND worker = FindWindowExW(NULL, top, L"WorkerW", NULL);
  if (worker == NULL) {
    return TRUE;
  }
  *(HWND *)lparam = worker;
  return FALSE;
}

// 取 Explorer 的壁纸窗。Win10 2004 起默认没有这扇 WorkerW，得先发 0x052C 请
// Progman 把它派生出来（Explorer 的内部消息，无参、返回值无意义，超时 500ms
// 免得桌面卡住时把我们也拖住）。探不到返回 NULL，调用方退回 z-order 底。
static HWND wm_wallpaper_host(void) {
  HWND prog = FindWindowW(L"Progman", L"Program Manager");
  if (prog == NULL) {
    return NULL;
  }
  DWORD_PTR ignored = 0;
  SendMessageTimeoutW(prog, 0x052C, 0, 0, SMTO_NORMAL, 500, &ignored);
  HWND found = NULL;
  EnumWindows(wm_each_desktop, (LPARAM)&found);
  return found;
}

// 「图标下」档的像素是 GDI 画进壁纸宿主（WorkerW）的重定向面里的。撤掉子窗后
// 那块像素留在宿主面上，而 WorkerW 不自绘暴露区——真机逐条实测（每条单独试、
// 抓宿主客户区数像素，残留 57600/57600 一个不少）：RedrawWindow（含
// RDW_ERASE|RDW_UPDATENOW|RDW_ALLCHILDREN|RDW_FRAME）、WM_PAINT、
// WM_SETREDRAW、WM_ERASEBKGND、WM_NCPAINT、Progman 的 WM_COMMAND 0x7402、
// 宿主 SWP_FRAMECHANGED、全系统 WM_SETTINGCHANGE 广播、DwmFlush——全是 no-op。
//
// 能清干净且**不动用户外观**的只有这一条：把宿主整层藏起来再显示——壁纸层在
// 藏起来那一刻就重建了，残影归零；恢复后宿主客户区逐像素与干净态完全一致、
// 宿主句柄不变、注册表不动。
//
// 另一条能清的 `SPI_SETDESKWALLPAPER(0, NULL, SPIF_SENDCHANGE)` 实测会把**纯色
// 桌面重画成注册表里留存的壁纸图**（1920×1080 全屏逐像素比对：每个像素都变），
// 那是改用户的桌面外观，不能用。
//
// 代价：整个壁纸层（连桌面图标、以及别的「图标下」窗一起）闪一下。所有调用点
// 都排在「本窗已经不可见之后」，所以藏宿主时不会再把本窗一起藏一次。
// 实测隐藏时长取 0 也够（hide 立刻 show 与隔 30/60ms 结果相同，残影都归零），
// 说明重建发生在隐藏那一刻，不必留出可见的空白期，于是这里不 Sleep。
static void wm_desk_purge(HWND host) {
  if (host == NULL || !IsWindow(host)) {
    return;
  }
  ShowWindow(host, SW_HIDE);
  ShowWindow(host, SW_SHOW);
}

// 撤掉本窗占过的那块：宿主整层重建一次（见 wm_desk_purge）。
//
// 调用点分两类：① 本窗离开宿主面（hide/close/撤档）之后；② 本窗还挂着但**挪了
// 位置或改了尺寸**（wm_window_move / wm_window_set_size）。后者能无脑每步都清，
// 是因为「图标下」档本身没有交互：子窗挂在 WorkerW 里、桌面图标层
// （SHELLDLL_DefView）在它上面，鼠标与键盘事件被图标层截走，本窗连
// WM_LBUTTONDOWN 都收不到，档内的位置/尺寸变化只可能来自程序自己驱动，
// 不存在「跟随鼠标拖动、每帧一清会卡顿」这回事。代价是每次挪动整张壁纸层
// （含桌面图标、以及别的「图标下」窗）闪一下，所以**别在档内做逐帧动画**。
static void wm_desk_repaint_host(WmWindow *w) {
  if (!w->desk_embedded || w->desk_host == NULL) {
    return;
  }
  wm_desk_purge(w->desk_host);
}

// 退出「图标下」：撤 WS_CHILD、还回原父窗、按屏幕位置复位并重报框架（不重报
// 标题栏要等下一次窗口变动才回来）。残影清理排在摘钩之后——先让窗真正离开
// 宿主面，再整层重建宿主，一次就够。
static void wm_leave_desktop(WmWindow *w) {
  if (!w->desk_embedded) {
    return;
  }
  HWND host = w->desk_host;
  RECT sr;
  GetWindowRect(w->hwnd, &sr);
  SetWindowLongPtrW(w->hwnd, GWL_STYLE, w->desk_style);
  SetParent(w->hwnd, w->desk_parent);
  SetWindowPos(w->hwnd, HWND_TOP, sr.left, sr.top, 0, 0,
               SWP_NOSIZE | SWP_NOACTIVATE | SWP_FRAMECHANGED);
  w->desk_embedded = 0;
  w->desk_parent = NULL;
  w->desk_host = NULL;
  wm_desk_purge(host);
}

void wm_set_layer(int64_t id, int layer) {
  if (id <= 0 || id >= WM_MAX_WINDOWS) return;
  WmWindow *w = &wm_windows[id];
  if (w->hwnd == NULL) return;
  if (layer != 1) {
    wm_leave_desktop(w);
  }
  int panel = (layer == 1 || layer == 3 || layer == 4);
  DWORD ex = (DWORD)GetWindowLongPtrW(w->hwnd, GWL_EXSTYLE);
  DWORD want = panel ? (ex | WS_EX_TOOLWINDOW) : (ex & ~WS_EX_TOOLWINDOW);
  if (want != ex) {
    SetWindowLongW(w->hwnd, GWL_EXSTYLE, want);
    // 改扩展样式要请 WM 重报框架，否则任务栏与 Alt+Tab 的缓存等到下次窗口变动
    // 才刷新（切档当场看着「没反应」就是这个）
    SetWindowPos(w->hwnd, NULL, 0, 0, 0, 0,
                 SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER | SWP_FRAMECHANGED |
                     SWP_NOACTIVATE);
  }
  switch (layer) {
    case 1: {
      // 图标下：挂进壁纸窗才真在图标之下。宿主客户区原点=主屏 (0,0)，位置换算
      // 一致；多屏时挂的是主屏那扇 WorkerW。挂进去会失去键盘焦点、标题栏随
      // WS_CHILD 摘掉——本档承诺的就是「事件归桌面」的壁纸场景。
      if (!w->desk_embedded) {
        HWND host = wm_wallpaper_host();
        if (host != NULL) {
          RECT sr;
          GetWindowRect(w->hwnd, &sr);
          POINT tl = {sr.left, sr.top};
          ScreenToClient(host, &tl);
          w->desk_parent = GetParent(w->hwnd);
          w->desk_style = GetWindowLongPtrW(w->hwnd, GWL_STYLE);
          SetWindowLongPtrW(w->hwnd, GWL_STYLE, w->desk_style | WS_CHILD);
          SetParent(w->hwnd, host);
          SetWindowPos(w->hwnd, HWND_BOTTOM, tl.x, tl.y, 0, 0,
                       SWP_NOSIZE | SWP_NOACTIVATE | SWP_FRAMECHANGED);
          w->desk_host = host;
          w->desk_embedded = 1;
          break;
        }
      }
      SetWindowPos(w->hwnd, HWND_BOTTOM, 0,0,0,0, SWP_NOMOVE|SWP_NOSIZE|SWP_NOACTIVATE);
      break;
    }
    case 4: SetWindowPos(w->hwnd, HWND_BOTTOM, 0,0,0,0, SWP_NOMOVE|SWP_NOSIZE|SWP_NOACTIVATE); break;
    case 2: SetWindowPos(w->hwnd, HWND_TOPMOST, 0,0,0,0, SWP_NOMOVE|SWP_NOSIZE|SWP_NOACTIVATE); break;
    case 3: SetWindowPos(w->hwnd, HWND_TOPMOST, 0,0,0,0, SWP_NOMOVE|SWP_NOSIZE|SWP_NOACTIVATE); break;
    default: SetWindowPos(w->hwnd, HWND_NOTOPMOST, 0,0,0,0, SWP_NOMOVE|SWP_NOSIZE|SWP_NOACTIVATE); break;
  }
}

/* W33 背景透视（Win32）：记意图，实际由 wm_apply_trans 折算成档位。
 * 不能用 LWA_COLORKEY 顶替——色键只认一个颜色，帧里 a=0 的像素并不等于
 * 某个固定 RGB，把键设成黑又会把真正的黑色像素一起打穿。 */
/* 返回档：0=已应用 1=平台无此能力 2=前置不满足（MoonBit 转 Failed 带原因）。 */
int wm_set_transparent_bg(int64_t id, int on) {
  if (id <= 0 || id >= WM_MAX_WINDOWS) return 1;
  WmWindow *w = &wm_windows[id];
  if (w->hwnd == NULL) return 1;
  // 前置：无边框（W33 口径——带边框的窗不透视）
  if (on && !w->borderless) return 2;
  w->trans_want = on ? 1 : 0;
  wm_apply_trans(w);
  return 0;
}

/* 点击穿透（W-CT）：鼠标整窗让路，键盘不受影响。Win32 的 WS_EX_TRANSPARENT
 * 只对分层窗的鼠标生效，非分层窗开穿透时补 WS_EX_LAYERED（不动 alpha——
 * 与透明档的 ULW 共存；关穿透只摘 TRANSPARENT，LAYERED 留给透明档管）。 */
int wm_set_click_through(int64_t id, int on) {
  if (id <= 0 || id >= WM_MAX_WINDOWS) return 1;
  WmWindow *w = &wm_windows[id];
  if (w->hwnd == NULL) return 1;
  LONG ex = GetWindowLongW(w->hwnd, GWL_EXSTYLE);
  if (on) {
    SetWindowLongW(w->hwnd, GWL_EXSTYLE,
                   ex | WS_EX_TRANSPARENT | WS_EX_LAYERED);
  } else {
    SetWindowLongW(w->hwnd, GWL_EXSTYLE, ex & ~WS_EX_TRANSPARENT);
  }
  return 0;
}

void wm_size(int64_t id, int32_t *out_w, int32_t *out_h) {
  if (id <= 0 || id >= WM_MAX_WINDOWS) {
    return;
  }
  WmWindow *w = &wm_windows[id];
  if (out_w != NULL) {
    *out_w = w->width;
  }
  if (out_h != NULL) {
    *out_h = w->height;
  }
}

// 消费式取事件：1 = 需要重绘，2 = 尺寸变化（宽高已更新），3 = 请求关闭，
// 4 = 有输入事件待取（wm_take_event），0 = 没有待处理事件。
int wm_event(int64_t id) {
  if (id <= 0 || id >= WM_MAX_WINDOWS) {
    return 0;
  }
  WmWindow *w = &wm_windows[id];
  wm_crash_mark("event", (long)id, 0);
  if (w->ev_count > 0) {
    return 4;
  }
  if (w->closing) {
    w->closing = 0;
    return 3;
  }
  if (w->resized) {
    w->resized = 0;
    return 2;
  }
  if (w->focus_lost) {
    w->focus_lost = 0;
    return 5; // 失去键盘焦点（浮层收起 / 输入法交接用；与 GTK/mac 支同码）
  }
  if (w->hidden_ev) {
    w->hidden_ev = 0;
    return 6; // 刚隐藏驻留（宿主据此清在途输入法组合串）
  }
  if (w->shown_ev) {
    w->shown_ev = 0;
    return 7; // 从隐藏驻留唤回
  }
  if (w->need_draw) {
    w->need_draw = 0;
    return 1;
  }
  return 0;
}

// 焦点在谁身上（口径见 GTK 分支）。Windows 侧保守报 1 = 「焦点仍在绘制区」，
// 也就是维持本改动之前的行为（失焦只交还输入法、不清控件焦点栈）；
// 真正的判定（GetFocus 与绘制区 hwnd 比较、webview 子 HWND 算 2）随 W 线接。
int wm_focus_owner(int64_t id) {
  (void)id;
  return 1;
}

// ---- GPU present 档（L1）Win32 适配：surface 源 = 窗 HWND；贴像素路径
// （WM_PAINT 的 wm_blit）在 l1.on 时停手。逐像素透明档（trans_mode==1）
// 不走 GPU——合成面由 UpdateLayeredWindow 管。核心在文件末实现 TU 段。 ----
// 前置声明：实现在文件末 TU 段，MSVC 对先调用后定义按隐式 int 声明处理，
// 与 void 定义冲突报 C2371（GCC/Clang 宽容所以 mac/linux 不炸）
static void l1_note_set(WmL1 *st, const char *reason);

WmL1 *wm_l1_slot(int64_t id) {
  if (id <= 0 || id >= WM_MAX_WINDOWS || wm_windows[id].hwnd == NULL) {
    return NULL;
  }
  return &wm_windows[id].l1;
}

static int wm_l1_try(WmWindow *w, const unsigned char *rgba, int bw, int bh,
                     int dx, int dy, int dw, int dh) {
  if (w->trans_mode == 1) {
    l1_note_set(&w->l1, "逐像素透明档不走 GPU");
    return 0;
  }
  if (!wm_l1_available() || w->l1.dead) {
    return 0;
  }
  wm_crash_mark("l1.try", bw, bh);
  // 最小化 / 客户区 0×0：绝不能再碰 swapchain。wgpu 的 surface 背后是真实的
  // DXGI swapchain，客户区归零时 acquire 会在 wgpu 内部直接 panic
  // （0xE06D7363，本机实测：任务栏点一下必崩）。这里当作「本帧已处理」返回，
  // 既不 acquire 也不回退 CPU 路径；还原时由 stale 标记触发重配。
  if (IsIconic(w->hwnd)) {
    static int noted;
    if (!noted) {
      noted = 1;
      wm_crash_note("l1: 最小化，跳过 present（还原后再重配 swapchain）");
    }
    w->l1.stale = 1;
    return 1;
  }
  RECT cr;
  if (GetClientRect(w->hwnd, &cr) && (cr.right <= 0 || cr.bottom <= 0)) {
    w->l1.stale = 1;
    return 1;
  }
  if (!w->l1.on) {
    if (w->width < 1 || w->height < 1) {
      return 0; // 0×0（最小化）：不标记死，下帧再试
    }
    wm_crash_mark("l1.bind", w->width, w->height);
    void *surf = wm_l1_surface_hwnd(&w->l1, (void *)GetModuleHandle(NULL),
                                    (void *)w->hwnd);
    if (surf == NULL) {
      l1_note_set(&w->l1, "surface 建不出");
      w->l1.dead = 1;
      return 0;
    }
    // L1 的 sw/sh 是 surface（客户区）物理尺寸：账本是逻辑单位，按窗级
    // 因子折算（位图 bw/bh 恒物理，两口径分离）
    int sw = wm_physical_of(w->hwnd, w->width);
    int sh = wm_physical_of(w->hwnd, w->height);
    int r = wm_l1_window_bind(&w->l1, surf, sw, sh, bw, bh);
    if (r != 1) {
      l1_note_set(&w->l1, "帧对象建不出");
      wm_l1_window_drop(&w->l1);
      w->l1.dead = 1;
      return 0;
    }
    w->l1.on = 1;
  }
  wm_crash_mark("l1.present", w->width, w->height);
  return wm_l1_window_present(
      &w->l1, rgba, bw, bh, wm_physical_of(w->hwnd, w->width),
      wm_physical_of(w->hwnd, w->height), wm_physical_of(w->hwnd, dx),
      wm_physical_of(w->hwnd, dy),
      wm_physical_of(w->hwnd, dx + dw) - wm_physical_of(w->hwnd, dx),
      wm_physical_of(w->hwnd, dy + dh) - wm_physical_of(w->hwnd, dy));
}

// 与 GTK 分支同一条修复：present 的像素必须拷进桩自己的缓冲——贴像素在
// 下一次 WM_PAINT 里，那之间 MoonBit 侧那块局部 Bitmap 可能已被 GC 回收。
void wm_present(int64_t id, const unsigned char *rgba, int width, int height,
                int dx, int dy, int dw, int dh) {
  if (id <= 0 || id >= WM_MAX_WINDOWS) {
    return;
  }
  WmWindow *w = &wm_windows[id];
  if (w->hwnd == NULL || rgba == NULL || width < 1 || height < 1) {
    return;
  }
  wm_crash_mark("present", width, height);
  // GPU 档（L1）：Bitmap 上传纹理 → 全屏 quad → swapchain present；返回 0
  // （没挂上/本帧失败）时逐字回退下面的帧拷贝 + InvalidateRect 路径
  if (wm_l1_try(w, rgba, width, height, dx, dy, dw, dh)) {
    wm_popup_materialize(w);
    return;
  }
  wm_crash_mark("present.cpu", width, height);
  // 复制进桩持有的帧面（帧缓冲归桩所有的理由见 WmWindow.frame 的注释）：
  // 逐像素档写 frame（UpdateLayeredWindow 的数据源）；普通档写 DIB section
  // 位面（WM_PAINT 的 BitBlt 源），建不起才退 frame + StretchDIBits 旧路径。
  // 每帧只写一份面，不再全帧双拷
  size_t need = (size_t)width * (size_t)height * 4;
  w->pending_w = width;
  w->pending_h = height;
  unsigned char *sink = NULL;
  if (w->trans_mode == 1 || !wm_dib_ensure(w, width, height)) {
    if (w->frame == NULL || (size_t)w->frame_cap < need) {
      wm_crash_mark("present.realloc", width, height);
      unsigned char *nb = (unsigned char *)realloc(w->frame, need);
      if (nb == NULL) {
        return; // 分配失败就当这次没贴，下一帧再来
      }
      w->frame = nb;
      w->frame_cap = (int)need;
    }
    sink = w->frame;
  } else {
    sink = w->dib_bits;
  }
  memcpy(sink, rgba, need);
  if (w->trans_mode == 1) {
    // 逐像素档不走 WM_PAINT：那一刻窗口的合成面由 UpdateLayeredWindow 整块替换，
    // 再请 GDI 重画反而会在提交之后把不透明像素糊上去
    wm_layered_submit(w);
    wm_popup_materialize(w);
    return;
  }
  // 脏区跟随（滚动帧只滚视口条带）：InvalidateRect 收到子矩形，WM_PAINT 的
  // 贴帧就只合成本帧变化的区域，GDI 端整窗 blit 变条带 blit
  if (dx >= 0 && dw > 0 && dh > 0) {
    RECT r;
    r.left = wm_physical_of(w->hwnd, dx);
    r.top = wm_physical_of(w->hwnd, dy);
    r.right = wm_physical_of(w->hwnd, dx + dw);
    r.bottom = wm_physical_of(w->hwnd, dy + dh);
    InvalidateRect(w->hwnd, &r, FALSE);
  } else {
    InvalidateRect(w->hwnd, NULL, FALSE);
  }
  // 同步贴走这一帧：WM_PAINT 是最低优先级消息，滚动帧连发时 update region
  // 会积到下一轮泵才消费——屏上内容落后一两帧再一次性跳新帧，视觉就是
  // 一闪一闪的跳变；present 完立即 UpdateWindow 把这一帧钉上屏
  UpdateWindow(w->hwnd);
  wm_popup_materialize(w);
}

/* 前向声明：托盘表定义在下方，wm_close 要先摘出托盘菜单所有权 */
static void wm_detach_tray_menus(void);

void wm_close(int64_t id) {
  if (id <= 0 || id >= WM_MAX_WINDOWS) {
    return;
  }
  WmWindow *w = &wm_windows[id];
  // 归属本窗的原生子件槽一起清：子 HWND 随 DestroyWindow 的 Win32 父子关系
  // 自动销毁，槽位必须空出来，否则能力层拿着悬垂 HWND 继续用就是未定义
  for (int i = 1; i < WM_MAX_SURFACES; i++) {
    if (wm_surfaces[i].hwnd != NULL && wm_surfaces[i].window_id == id) {
      memset(&wm_surfaces[i], 0, sizeof(WmSurface));
    }
  }
  if (w->hwnd != NULL) {
    HWND hwnd = w->hwnd;
    w->hwnd = NULL; // WM_DESTROY 里还会再清一次；先摘钩防重入
    wm_dragdnd_disable(id); // 拖放挂接要在 HWND 还活着时撤（OLE 按 hwnd 记账）
    DestroyWindow(hwnd);
    // 「图标下」档挂着时销毁：窗没了残影才出来，所以清在这里而不是销毁之前
    wm_desk_repaint_host(w);
  }
  // 拆掉本窗建的菜单（W20a）：HMENU 归桩所有，随窗口销毁一起放。托盘
  // 右键菜单复用同一张 wm_menus 表，但**生命周期归托盘**——关一扇窗不能
  // 把它的菜单也 Destroy 掉（托盘槽还拿着那个句柄，之后右键 TrackPopupMenuEx
  // 拿悬垂 HMENU，菜单弹不出来）。先把被托盘引用的菜单摘出所有权，再销毁
  // 剩余的窗口菜单。辅助函数定义在托盘表之后（wm_trays 在此处尚未定义）。
  wm_detach_tray_menus();
  for (int i = 1; i < WM_MAX_MENUS; i++) {
    if (wm_menus[i] != NULL) {
      DestroyMenu(wm_menus[i]);
      wm_menus[i] = NULL;
    }
  }
  // 帧拷贝与逐像素提交面归桩所有，拆窗前先放掉（memset 之后就拿不到指针了）
  wm_l1_window_drop(&w->l1);
  wm_layer_release(w);
  wm_dib_release(w);
  free(w->frame);
  w->frame = NULL;
  w->frame_cap = 0;
  memset(w, 0, sizeof(*w));
}

// 跑掉队列里已就绪的消息；不阻塞。WM_CHAR 不用（字符面在 WM_KEYDOWN 里
// 经 ToUnicode 直取 keysym），故不做 TranslateMessage。
void wm_pump(void) {
  MSG msg;
  while (PeekMessageW(&msg, NULL, 0, 0, PM_REMOVE)) {
    // 全局快捷键（W20b）：RegisterHotKey(NULL,...) 的 WM_HOTKEY 投的是线程
    // 队列，msg.hwnd 为 NULL，DispatchMessageW 会把它丢掉——必须在派发前
    // 截住置位，等 MoonBit 侧 wm_hotkey_poll 来取。
    if (msg.message == WM_HOTKEY) {
      int hid = (int)msg.wParam;
      if (hid > 0 && hid < WM_MAX_HOTKEYS && wm_hotkeys[hid]) {
        if (!wm_hotkey_fired[hid]) {
          wm_hotkey_fired[hid] = 1;
          wm_hotkey_fired_count++;
        }
      }
      continue;
    }
    // TranslateMessage 不能省：INPUT 法（IMM32）的组合处理就挂在这条路上——
    // 缺了它只会收到裸键，WM_IME_STARTCOMPOSITION/WM_IME_COMPOSITION 一条都
    // 收不到（实测：只来 WM_IME_SETCONTEXT，拼音永远组合不起来）
    TranslateMessage(&msg);
    DispatchMessageW(&msg);
  }
}

// 可等待定时器（高精度等待档）：进程级一个，懒创建。高分辨率旗标要
// Win10 1809+；建不出降普通档、再建不出回 NULL（调用方退原超时路径）。
static HANDLE wm_wait_timer_of(HANDLE *slot, int *tried) {
  if (!*tried) {
    *tried = 1;
    HMODULE k32 = GetModuleHandleW(L"kernel32.dll");
    typedef HANDLE(WINAPI * WmCreateTimerFn)(void *, void *, DWORD, DWORD);
    WmCreateTimerFn create =
        k32 != NULL
            ? (WmCreateTimerFn)GetProcAddress(k32, "CreateWaitableTimerExW")
            : NULL;
    if (create != NULL) {
      // 旗标 0x3 = MANUAL_RESET | HIGH_RESOLUTION；权限 TIMER_MODIFY_STATE
      *slot = create(NULL, NULL, 0x3, 0x2);
      if (*slot == NULL) {
        *slot = create(NULL, NULL, 0x1, 0x2); // 老系统降普通档
      }
    }
  }
  return *slot;
}

// timeout_ms < 0 表示无限等（MoonBit 侧无待办时用），必须有人 wm_wakeup 或
// 消息到达才能回来；否则就是死锁，这是漏唤醒的代价。
int wm_wait(int timeout_ms) {
  // 高精度等待：定时器与消息一起等，动画拍不再被 15.6ms 系统定时器格量化
  // （默认格下 8ms 的弹簧拍实际 15.6ms 一拍，过渡 16ms 一拍实际 31ms）。
  // CREATE_WAITABLE_TIMER_HIGH_RESOLUTION 是 Win10 1809+；建不出降普通档，
  // 再建不出退回原超时路径。定时器把超时兜住，消息等待便可以无限等。
  static HANDLE g_wait_timer;
  static int g_wait_timer_tried;
  HANDLE timer = timeout_ms > 0 ? wm_wait_timer_of(&g_wait_timer,
                                                    &g_wait_timer_tried)
                                : NULL;
  DWORD r;
  int got_input;
  if (timer != NULL) {
    LARGE_INTEGER due;
    due.QuadPart = -(LONGLONG)timeout_ms * 10000; // 相对时刻，100ns 单位
    SetWaitableTimer(timer, &due, 0, NULL, NULL, FALSE);
    r = MsgWaitForMultipleObjectsEx(1, &timer, INFINITE, QS_ALLINPUT,
                                    MWMO_INPUTAVAILABLE);
    // WAIT_OBJECT_0 = 定时器到点（不算输入），WAIT_OBJECT_0+1 = 消息
    got_input = r == WAIT_OBJECT_0 + 1;
  } else {
    DWORD t = timeout_ms < 0 ? INFINITE : (DWORD)timeout_ms;
    r = MsgWaitForMultipleObjectsEx(0, NULL, t, QS_ALLINPUT,
                                    MWMO_INPUTAVAILABLE);
    got_input = r == WAIT_OBJECT_0;
  }
  // 等完必须把排队消息派发掉（与 GTK 分支 poll 完调 wm_pump 同口径）：
  // 不派发就没人调 WndProc——输入、WM_CLOSE、WM_PAINT 全部收不到，真机表现
  // 是「窗口未响应、点了没反应」（实测：优雅关窗拖到自杀计时器才退出）
  wm_pump();
  return got_input;
}

// 取一个输入事件，返回其 code（0 键按下 1 键释放 2 按钮按下 3 按钮释放
// 4 指针移动 5 滚轮），无事件返回 -1。字段随后用 wm_ev_* 读这一条——
// 「取一条 + 逐字段读」而不是七个出参（MoonBit 不能给 C 传可写数组）。
int wm_take_event(int64_t id) {
  if (id <= 0 || id >= WM_MAX_WINDOWS) {
    return -1;
  }
  WmWindow *w = &wm_windows[id];
  if (w->ev_count == 0) {
    return -1;
  }
  w->last = w->evs[w->ev_head];
  w->ev_head = (w->ev_head + 1) % 64;
  w->ev_count--;
  return (int)w->last.code;
}

int32_t wm_ev_keysym(int64_t id) {
  return id > 0 && id < WM_MAX_WINDOWS ? (int32_t)wm_windows[id].last.keysym : 0;
}
int32_t wm_ev_mods(int64_t id) {
  return id > 0 && id < WM_MAX_WINDOWS ? (int32_t)wm_windows[id].last.mods : 0;
}
int32_t wm_ev_x(int64_t id) {
  return id > 0 && id < WM_MAX_WINDOWS ? wm_windows[id].last.x : 0;
}
int32_t wm_ev_y(int64_t id) {
  return id > 0 && id < WM_MAX_WINDOWS ? wm_windows[id].last.y : 0;
}
int32_t wm_ev_button(int64_t id) {
  return id > 0 && id < WM_MAX_WINDOWS ? wm_windows[id].last.dx : 0;
}
int32_t wm_ev_axis(int64_t id) {
  return id > 0 && id < WM_MAX_WINDOWS ? wm_windows[id].last.dy : 0;
}
double wm_ev_button_f(int64_t id) {
  return id > 0 && id < WM_MAX_WINDOWS ? wm_windows[id].last.dx_f : 0.0;
}
double wm_ev_axis_f(int64_t id) {
  return id > 0 && id < WM_MAX_WINDOWS ? wm_windows[id].last.dy_f : 0.0;
}

int wm_pending_events(int64_t id) {
  if (id <= 0 || id >= WM_MAX_WINDOWS) {
    return 0;
  }
  return wm_windows[id].ev_count;
}

void wm_request_focus(int64_t id) {
  if (id <= 0 || id >= WM_MAX_WINDOWS) {
    return;
  }
  WmWindow *w = &wm_windows[id];
  if (w->hwnd != NULL) {
    SetFocus(w->hwnd);
  }
}

// 设绘图区光标形状：0 默认箭头 / 1 手型 / 2 文本 I 形 / 3 横向调整 / 4 纵向调整 /
// 5 隐藏指针。
// 存下形状并立即生效一次，后续移动由 WM_SETCURSOR 按形状接管。
void wm_set_cursor(int64_t id, int kind) {
  if (id <= 0 || id >= WM_MAX_WINDOWS) {
    return;
  }
  WmWindow *w = &wm_windows[id];
  if (w->cursor_kind == kind) {
    return;
  }
  w->cursor_kind = kind;
  if (w->hwnd != NULL) {
    SetCursor(wm_load_cursor(kind));
  }
}

/* ---- 窗口增强（W20e）-----------------------------------------------------
 * 自绘栈下窗口外壳要能被 MoonBit 改：运行中改标题、设窗口图标（走 W20f 的
 * HICON）、最小尺寸、自绘标题栏拖拽区、无边框开关。均为常规 Win32 消息，逐条
 * 可探针验（SendMessageW(WM_GETMINMAXINFO/WM_NCHITTEST) 直接反读）。 */

/* 运行中改标题（SetWindowTextW）。 */
void wm_set_title(int64_t id, const char *title) {
  if (id <= 0 || id >= WM_MAX_WINDOWS) {
    return;
  }
  WmWindow *w = &wm_windows[id];
  if (w->hwnd == NULL || title == NULL) {
    return;
  }
  WCHAR *wt = wm_utf8_to_wide(title);
  if (wt != NULL) {
    SetWindowTextW(w->hwnd, wt);
    free(wt);
  }
}

/* 设窗口图标。`which`：0 = 大图标（Alt+Tab）、1 = 小图标（标题栏），
 * 2 = 两者。`icon_slot` 是 W20f 的图标句柄（0 = 清空图标）。句柄表归调用方，
 * 窗口只是「用」这个 HICON——调用方须保证图标在窗口显示期间不被 free。 */
void wm_set_icon(int64_t id, int icon_slot, int which) {
  if (id <= 0 || id >= WM_MAX_WINDOWS) {
    return;
  }
  WmWindow *w = &wm_windows[id];
  if (w->hwnd == NULL) {
    return;
  }
  HICON ic = wm_icon_get(icon_slot);
  if (which == 0 || which == 2) {
    SendMessageW(w->hwnd, WM_SETICON, ICON_BIG, (LPARAM)ic);
  }
  if (which == 1 || which == 2) {
    SendMessageW(w->hwnd, WM_SETICON, ICON_SMALL, (LPARAM)ic);
  }
}

/* 设最小客户区尺寸（像素；0 = 该轴不限制）。WM_GETMINMAXINFO 按此拦。 */
void wm_set_min_size(int64_t id, int wmin, int hmin) {
  if (id <= 0 || id >= WM_MAX_WINDOWS) {
    return;
  }
  wm_windows[id].min_w = wmin > 0 ? wmin : 0;
  wm_windows[id].min_h = hmin > 0 ? hmin : 0;
}

/* 设自绘标题栏拖拽区（入参逻辑单位，折成客户区物理像素存槽——
 * WM_NCHITTEST 的 ScreenToClient 点是物理，两边同口径直比；w/h<=0 清空） */
void wm_set_drag_rect(int64_t id, int x, int y, int w, int h) {
  if (id <= 0 || id >= WM_MAX_WINDOWS) {
    return;
  }
  WmWindow *win = &wm_windows[id];
  if (win->hwnd == NULL) {
    return;
  }
  win->drag_x = wm_physical_of(win->hwnd, x);
  win->drag_y = wm_physical_of(win->hwnd, y);
  win->drag_w = w > 0 ? wm_physical_of(win->hwnd, w) : 0;
  win->drag_h = h > 0 ? wm_physical_of(win->hwnd, h) : 0;
}

/* 无边框开关：ON 去掉标题栏/边框并换 WS_POPUP（自绘标题栏形态），OFF 还原
 * WS_OVERLAPPEDWINDOW。**保持客户区尺寸不变**——改样式后按当前客户区重算外框，
 * 再 SWP_FRAMECHANGED 让非客户区重算（否则窗口尺寸会跳）。 */
void wm_set_borderless(int64_t id, int on) {
  if (id <= 0 || id >= WM_MAX_WINDOWS) {
    return;
  }
  WmWindow *w = &wm_windows[id];
  if (w->hwnd == NULL || (w->borderless ? 1 : 0) == (on ? 1 : 0)) {
    return;
  }
  LONG_PTR style = GetWindowLongPtrW(w->hwnd, GWL_STYLE);
  if (on) {
    style &= ~(WS_CAPTION | WS_THICKFRAME | WS_MINIMIZEBOX | WS_MAXIMIZEBOX |
               WS_SYSMENU | WS_BORDER | WS_DLGFRAME);
    style |= WS_POPUP | WS_MINIMIZEBOX; // 仍允许最小化
  } else {
    style &= ~WS_POPUP;
    style |= WS_OVERLAPPEDWINDOW;
  }
  RECT cr;
  GetClientRect(w->hwnd, &cr);
  RECT r = {0, 0, cr.right - cr.left, cr.bottom - cr.top};
  LONG_PTR ex = GetWindowLongPtrW(w->hwnd, GWL_EXSTYLE);
  AdjustWindowRectEx(&r, (DWORD)style, FALSE, (DWORD)ex);
  SetWindowLongPtrW(w->hwnd, GWL_STYLE, style);
  SetWindowPos(w->hwnd, NULL, 0, 0, r.right - r.left, r.bottom - r.top,
               SWP_NOMOVE | SWP_NOZORDER | SWP_FRAMECHANGED);
  w->borderless = on ? 1 : 0;
  // 透视只在客户区 == 整窗时兑现：边框回来就退普通档，去掉边框就按原意图升回去
  wm_apply_trans(w);
}

/* 反读：当前最小尺寸（探针/测试用）。 */
void wm_get_min_size(int64_t id, int32_t *out_w, int32_t *out_h) {
  if (id <= 0 || id >= WM_MAX_WINDOWS) {
    return;
  }
  if (out_w != NULL) {
    *out_w = wm_windows[id].min_w;
  }
  if (out_h != NULL) {
    *out_h = wm_windows[id].min_h;
  }
}

/* 反读：当前拖拽区（探针/测试用；槽存物理，折回逻辑单位给出） */
void wm_get_drag_rect(int64_t id, int32_t *x, int32_t *y, int32_t *w,
                      int32_t *h) {
  if (id <= 0 || id >= WM_MAX_WINDOWS) {
    return;
  }
  WmWindow *win = &wm_windows[id];
  if (x != NULL) {
    *x = win->hwnd != NULL ? wm_logical_of(win->hwnd, win->drag_x) : win->drag_x;
  }
  if (y != NULL) {
    *y = win->hwnd != NULL ? wm_logical_of(win->hwnd, win->drag_y) : win->drag_y;
  }
  if (w != NULL) {
    *w = win->hwnd != NULL ? wm_logical_of(win->hwnd, win->drag_w) : win->drag_w;
  }
  if (h != NULL) {
    *h = win->hwnd != NULL ? wm_logical_of(win->hwnd, win->drag_h) : win->drag_h;
  }
}

/* 反读：无边框开关（探针/测试用）。 */
int wm_is_borderless(int64_t id) {
  return id > 0 && id < WM_MAX_WINDOWS ? wm_windows[id].borderless : 0;
}

/* 反读：当前窗口标题写进调用方缓冲（UTF-8，返回字节数；读不到给 0）。 */
int wm_window_title(int64_t id, char *out, int cap) {
  if (id <= 0 || id >= WM_MAX_WINDOWS || out == NULL || cap <= 1) {
    return 0;
  }
  WmWindow *w = &wm_windows[id];
  if (w->hwnd == NULL) {
    return 0;
  }
  WCHAR wbuf[512];
  int n = GetWindowTextW(w->hwnd, wbuf, 512);
  if (n <= 0) {
    out[0] = '\0';
    return 0;
  }
  int got = WideCharToMultiByte(CP_UTF8, 0, wbuf, n, out, cap - 1, NULL, NULL);
  if (got < 0) {
    got = 0;
  }
  out[got] = '\0';
  return got;
}

/* ---- 系统托盘（W20c）-----------------------------------------------------
 * 托盘 = Shell 通知图标，形态是「一个 HWND + 一个 uID」。本侧自建隐藏消息窗
 * wm_tray_hwnd 承接回调：Shell_NotifyIconW 把鼠标消息投给该窗的
 * uCallbackMessage（WM_TRAY_CB），wParam=uID（= 本表槽号）、lParam=鼠标消息。
 * 与菜单/热键同制：C 不回调 MoonBit，命中压进程级队列，MoonBit 泵里
 * wm_tray_poll 抽。右键菜单复用 W20a 的 HMENU 句柄表（wm_menu_popup_new 建
 * 弹出菜单根），弹出走 wm_tray_popup：TrackPopupMenuEx 带 TPM_RETURNCMD，
 * 选中项直接拿到命令 id 压进 wm_menu_push——于是 shell 的菜单回调表照常
 * 生效，托盘菜单与窗口菜单共用同一套回调派发。
 * 图标句柄归 W20f 的表（wm_icon_get），本表只引用，不释放。 */

#define WM_MAX_TRAYS 8
#define WM_TRAY_CB (WM_APP + 2) // 托盘回调消息（waker 占 WM_APP+1）
// 托盘事件队列容量（环形；满了丢最旧）。事件编码 slot*4+kind。
// kind：0 = 左键单击、1 = 右键单击。
#define WM_TRAY_EV_MAX 32

typedef struct {
  int used;
  int kind;        // 0 = 托盘图标（收点击）；1 = 通知气泡（只弹、不收点击）
  HICON icon;      // 当前图标（引用 W20f 句柄表的 HICON，本侧不释放）
  HMENU menu;      // 右键菜单（wm_menus 表里的 HMENU，NULL = 无）
  WCHAR tip[128];  // tooltip（反读用）
  WCHAR ntitle[64];// 通知气泡标题（反读用；仅 kind 1）
} WmTray;

static WmTray wm_trays[WM_MAX_TRAYS]; // 槽 0 未用，句柄 = 槽号（1 起）

/* 关窗时把「被托盘引用的菜单」从 wm_menus 摘出所有权：托盘菜单生命周期归
 * 托盘，不随窗口 DestroyMenu，否则托盘槽拿悬垂 HMENU、右键菜单弹不出来。 */
static void wm_detach_tray_menus(void) {
  for (int i = 1; i < WM_MAX_MENUS; i++) {
    HMENU m = wm_menus[i];
    if (m == NULL) {
      continue;
    }
    for (int t = 1; t < WM_MAX_TRAYS; t++) {
      if (wm_trays[t].used && wm_trays[t].menu == m) {
        wm_menus[i] = NULL; // 所有权转给托盘槽，wm_tray_remove 负责销毁
        break;
      }
    }
  }
}

static HWND wm_tray_hwnd = NULL;
static int wm_tray_events[WM_TRAY_EV_MAX];
static int wm_tray_ev_head = 0;
static int wm_tray_ev_count = 0;

static void wm_tray_push(int slot, int kind) {
  if (wm_tray_ev_count >= WM_TRAY_EV_MAX) {
    wm_tray_ev_head = (wm_tray_ev_head + 1) % WM_TRAY_EV_MAX;
    wm_tray_ev_count--;
  }
  wm_tray_events[(wm_tray_ev_head + wm_tray_ev_count) % WM_TRAY_EV_MAX] =
      slot * 4 + kind;
  wm_tray_ev_count++;
}

static LRESULT CALLBACK wm_tray_wndproc(HWND hwnd, UINT msg, WPARAM wp,
                                        LPARAM lp) {
  if (msg == WM_TRAY_CB) {
    int slot = (int)wp;
    int m = (int)lp;
    // 通知槽（kind 1）不收点击：它的存在只为弹气泡，点击语义未定义
    if (slot > 0 && slot < WM_MAX_TRAYS && wm_trays[slot].used &&
        wm_trays[slot].kind == 0) {
      if (m == WM_LBUTTONUP || m == WM_LBUTTONDBLCLK) {
        wm_tray_push(slot, 0);
      } else if (m == WM_RBUTTONUP) {
        wm_tray_push(slot, 1);
      }
    }
    return 0;
  }
  if (msg == WM_COMMAND) {
    // 菜单命令（含 TrackPopupMenuEx 未用 TPM_RETURNCMD 时的回退路径）：
    // 转发进菜单队列，与窗口菜单同一条派发链。
    int cmd = (int)LOWORD(wp);
    if (cmd >= WM_MENU_CMD_BASE && cmd < WM_MENU_CMD_BASE + WM_MENU_CMD_MAX) {
      wm_menu_push(cmd);
    }
    return 0;
  }
  return DefWindowProcW(hwnd, msg, wp, lp);
}

/* 惰性建托盘消息窗 + 注册其窗口类（幂等；wm_init 之后调用）。 */
static int wm_tray_ensure(void) {
  if (wm_tray_hwnd != NULL) {
    return 1;
  }
  HINSTANCE inst = GetModuleHandleW(NULL);
  WNDCLASSEXW wc;
  memset(&wc, 0, sizeof(wc));
  wc.cbSize = sizeof(wc);
  wc.lpfnWndProc = wm_tray_wndproc;
  wc.hInstance = inst;
  wc.lpszClassName = L"yue_wm_tray";
  if (RegisterClassExW(&wc) == 0 &&
      GetLastError() != ERROR_CLASS_ALREADY_EXISTS) {
    return 0;
  }
  wm_tray_hwnd = CreateWindowExW(0, L"yue_wm_tray", L"", 0, 0, 0, 0, 0,
                                 HWND_MESSAGE, NULL, inst, NULL);
  return wm_tray_hwnd != NULL;
}

/* 托盘后端是否可用（Win32 上 Shell_NotifyIcon 恒在，实质是「消息窗建得出否」）。 */
int wm_tray_supported(void) { return wm_tray_ensure(); }

/* 内部：分配一个托盘槽并 NIM_ADD。kind 0 = 托盘图标（收点击）、1 = 通知气泡
 * （只弹气泡、不收点击，见 W21a）。返回槽号（>=1）或 0（表满/NIM_ADD 失败），
 * 失败不占槽。 */
static int wm_tray_alloc(int kind, int icon_slot, const char *tip) {
  if (!wm_tray_ensure()) {
    return 0;
  }
  int slot = -1;
  for (int i = 1; i < WM_MAX_TRAYS; i++) {
    if (!wm_trays[i].used) {
      slot = i;
      break;
    }
  }
  if (slot < 0) {
    return 0;
  }
  NOTIFYICONDATAW nid;
  memset(&nid, 0, sizeof(nid));
  nid.cbSize = sizeof(nid);
  nid.hWnd = wm_tray_hwnd;
  nid.uID = (UINT)slot;
  nid.uFlags = NIF_MESSAGE | NIF_ICON | NIF_TIP;
  nid.uCallbackMessage = WM_TRAY_CB;
  nid.hIcon = wm_icon_get(icon_slot);
  WCHAR *wtip = wm_utf8_to_wide(tip);
  if (wtip != NULL) {
    wcsncpy_s(nid.szTip, 128, wtip, _TRUNCATE);
    free(wtip);
  }
  if (!Shell_NotifyIconW(NIM_ADD, &nid)) {
    return 0;
  }
  wm_trays[slot].used = 1;
  wm_trays[slot].kind = kind;
  wm_trays[slot].icon = nid.hIcon;
  wm_trays[slot].menu = NULL;
  memcpy(wm_trays[slot].tip, nid.szTip, sizeof(nid.szTip));
  return slot;
}

/* 建托盘图标：icon_slot 是 W20f 的图标句柄（0 = 无图标），tip 为 UTF-8。 */
int wm_tray_new(int icon_slot, const char *tip) {
  return wm_tray_alloc(0, icon_slot, tip);
}

/* 改 tooltip（NIM_MODIFY）。 */
void wm_tray_set_tooltip(int slot, const char *tip) {
  if (slot <= 0 || slot >= WM_MAX_TRAYS || !wm_trays[slot].used ||
      wm_tray_hwnd == NULL) {
    return;
  }
  NOTIFYICONDATAW nid;
  memset(&nid, 0, sizeof(nid));
  nid.cbSize = sizeof(nid);
  nid.hWnd = wm_tray_hwnd;
  nid.uID = (UINT)slot;
  nid.uFlags = NIF_TIP;
  WCHAR *wtip = wm_utf8_to_wide(tip);
  if (wtip != NULL) {
    wcsncpy_s(nid.szTip, 128, wtip, _TRUNCATE);
    free(wtip);
  }
  if (Shell_NotifyIconW(NIM_MODIFY, &nid)) {
    memcpy(wm_trays[slot].tip, nid.szTip, sizeof(nid.szTip));
  }
}

/* 换图标（NIM_MODIFY；icon_slot 是 W20f 句柄，0 = 清空图标）。 */
void wm_tray_set_icon(int slot, int icon_slot) {
  if (slot <= 0 || slot >= WM_MAX_TRAYS || !wm_trays[slot].used ||
      wm_tray_hwnd == NULL) {
    return;
  }
  HICON ic = wm_icon_get(icon_slot);
  NOTIFYICONDATAW nid;
  memset(&nid, 0, sizeof(nid));
  nid.cbSize = sizeof(nid);
  nid.hWnd = wm_tray_hwnd;
  nid.uID = (UINT)slot;
  nid.uFlags = NIF_ICON;
  nid.hIcon = ic;
  if (Shell_NotifyIconW(NIM_MODIFY, &nid)) {
    wm_trays[slot].icon = ic;
  }
}

/* 换图标并标模板图：Windows 通知区按位图原样显示，等同 wm_tray_set_icon
 * （在它定义之后，前置调用会隐式声明成 int 返回、与 void 定义冲突 C2371）。 */
void wm_tray_set_icon_template(int slot, int icon_slot) {
  wm_tray_set_icon(slot, icon_slot);
}

/* 挂右键菜单：menu_handle 是 W20a 句柄表下标（wm_menu_popup_new 建的弹出根）。 */
void wm_tray_set_menu(int slot, int menu_handle) {
  if (slot <= 0 || slot >= WM_MAX_TRAYS || !wm_trays[slot].used) {
    return;
  }
  HMENU m = NULL;
  if (menu_handle > 0 && menu_handle < WM_MAX_MENUS) {
    m = wm_menus[menu_handle];
  }
  wm_trays[slot].menu = m;
}

/* 在光标处弹出右键菜单（TrackPopupMenuEx 阻塞到选中/取消）。选中项的命令 id
 * 压进 wm_menu_push 并返回 1；取消/无菜单返回 0。 */
int wm_tray_popup(int slot) {
  if (slot <= 0 || slot >= WM_MAX_TRAYS || !wm_trays[slot].used ||
      wm_tray_hwnd == NULL) {
    return 0;
  }
  HMENU m = wm_trays[slot].menu;
  if (m == NULL) {
    return 0;
  }
  POINT p;
  GetCursorPos(&p);
  // 微软约定：弹菜单前把 owner 设前台，弹完 PostMessage(WM_NULL) 收尾，
  // 否则菜单可能不消失（焦点不还给别的窗口）。
  SetForegroundWindow(wm_tray_hwnd);
  int cmd = (int)TrackPopupMenuEx(
      m, TPM_RIGHTBUTTON | TPM_RETURNCMD | TPM_NONOTIFY, p.x, p.y,
      wm_tray_hwnd, NULL);
  PostMessageW(wm_tray_hwnd, WM_NULL, 0, 0);
  if (cmd >= WM_MENU_CMD_BASE && cmd < WM_MENU_CMD_BASE + WM_MENU_CMD_MAX) {
    wm_menu_push(cmd);
    return 1;
  }
  return 0;
}

/* 移除托盘图标（NIM_DELETE，幂等）。 */
void wm_tray_remove(int slot) {
  if (slot <= 0 || slot >= WM_MAX_TRAYS || !wm_trays[slot].used) {
    return;
  }
  if (wm_tray_hwnd != NULL) {
    NOTIFYICONDATAW nid;
    memset(&nid, 0, sizeof(nid));
    nid.cbSize = sizeof(nid);
    nid.hWnd = wm_tray_hwnd;
    nid.uID = (UINT)slot;
    Shell_NotifyIconW(NIM_DELETE, &nid);
  }
  HMENU old = wm_trays[slot].menu;
  if (old != NULL) {
    // 两张表都清，避免 wm_menus 留着已销毁的悬垂句柄
    for (int i = 1; i < WM_MAX_MENUS; i++) {
      if (wm_menus[i] == old) {
        wm_menus[i] = NULL;
      }
    }
    DestroyMenu(old);
    wm_trays[slot].menu = NULL;
  }
  wm_trays[slot].used = 0;
  wm_trays[slot].icon = NULL;
  wm_trays[slot].tip[0] = L'\0';
}

/* 取一个待处理托盘事件：out_slot 收槽号、out_kind 收 0 左键 / 1 右键，
 * 返回 1 = 取到、0 = 队列空。宿主每拍调一次。 */
int wm_tray_poll(int32_t *out_slot, int32_t *out_kind) {
  if (wm_tray_ev_count <= 0) {
    return 0;
  }
  int ev = wm_tray_events[wm_tray_ev_head];
  wm_tray_ev_head = (wm_tray_ev_head + 1) % WM_TRAY_EV_MAX;
  wm_tray_ev_count--;
  if (out_slot != NULL) {
    *out_slot = ev / 4;
  }
  if (out_kind != NULL) {
    *out_kind = ev % 4;
  }
  return 1;
}

/* 反读：在用**托盘图标**槽数（通知槽不计，探针/测试用）。 */
int wm_tray_count(void) {
  int n = 0;
  for (int i = 1; i < WM_MAX_TRAYS; i++) {
    if (wm_trays[i].used && wm_trays[i].kind == 0) {
      n++;
    }
  }
  return n;
}

/* 反读：在用**通知气泡**槽数（探针/测试用）。 */
int wm_notify_count(void) {
  int n = 0;
  for (int i = 1; i < WM_MAX_TRAYS; i++) {
    if (wm_trays[i].used && wm_trays[i].kind == 1) {
      n++;
    }
  }
  return n;
}

/* 反读：托盘 tooltip 写进调用方缓冲（UTF-8，返回字节数）。 */
int wm_tray_tooltip(int slot, char *out, int cap) {
  if (slot <= 0 || slot >= WM_MAX_TRAYS || !wm_trays[slot].used ||
      out == NULL || cap <= 1) {
    return 0;
  }
  int n = WideCharToMultiByte(CP_UTF8, 0, wm_trays[slot].tip, -1, out, cap - 1,
                              NULL, NULL);
  if (n <= 0) {
    out[0] = '\0';
    return 0;
  }
  out[n] = '\0';
  return n - 1; // 不计结尾 NUL
}

/* ---- 桌面通知（W21a）Win32 后端：托盘气泡（NIF_INFO）---------------------
 * Windows 的「通知」挂在托盘图标上：先 NIM_ADD 建托盘项，再 NIM_MODIFY 带
 * NIF_INFO 与 szInfoTitle / szInfo 弹气泡（Vista 起这些气泡被系统转成 toast）。
 * 因此本段复用 W20c 的托盘槽表与消息窗，用 `kind == 1` 的槽区分「通知气泡」
 * （只弹、不收点击；点击语义未定义，wm_tray_wndproc 对 kind 1 不入队）。
 *
 * 两条平台差异（写进文档、不假装对齐）：
 *  - `uTimeout` 自 Vista 起被系统忽略：气泡时长由系统（辅助功能设置）定，故
 *    `timeout_ms` 只用于与 Linux 侧同签名，本侧不生效。
 *  - 没有「进度 hint」：Linux 的 `value` hint 传百分比，桌面端画进度条；Win32
 *    气泡无对应物，`progress` 由门面把百分比拼进正文（可见降级，不静默丢弃）。
 *
 * 关闭：Windows 没有「撤下气泡」的独立 API；官方约定的收起形态是再发一次
 * `NIF_INFO` 且 `szInfo` 置空——本侧先这么收，再 NIM_DELETE 摘掉托盘项。 */

/* 通知后端是否可用（同托盘：能建出消息窗即可）。 */
int wm_notify_supported(void) { return wm_tray_ensure(); }

/* 前置声明：wm_notify_send 在建项后要立刻用更新去填气泡（定义在其后）。 */
int wm_notify_update(int slot, const char *title, const char *text, int kind,
                     int urgent);

/* 弹一张气泡通知：icon_slot 是 W20f 图标句柄（0 = 用状态图标），kind 0/1/2
 * = 信息/警告/错误。返回通知 id（>=1，即所属托盘槽号）或 0（表满/失败）。 */
int wm_notify_send(int icon_slot, const char *title, const char *text,
                   int kind, int urgent) {
  (void)urgent; /* 气泡没有打扰级别可设，参数只为与 mac 臂同形 */
  int slot = wm_tray_alloc(1, icon_slot, "");
  if (slot <= 0) {
    return 0;
  }
  if (!wm_notify_update(slot, title, text, kind, urgent)) {
    wm_tray_remove(slot); // 弹不出就还槽，别占着
    return 0;
  }
  return slot;
}

/* 更新（或替换）一张气泡通知：同一槽再发 NIF_INFO，系统即替换原气泡。 */
int wm_notify_update(int slot, const char *title, const char *text, int kind,
                     int urgent) {
  (void)urgent;
  if (slot <= 0 || slot >= WM_MAX_TRAYS || !wm_trays[slot].used ||
      wm_trays[slot].kind != 1 || wm_tray_hwnd == NULL) {
    return 0;
  }
  NOTIFYICONDATAW nid;
  memset(&nid, 0, sizeof(nid));
  nid.cbSize = sizeof(nid);
  nid.hWnd = wm_tray_hwnd;
  nid.uID = (UINT)slot;
  nid.uFlags = NIF_INFO;
  nid.dwInfoFlags = kind == 2 ? NIIF_ERROR : (kind == 1 ? NIIF_WARNING : NIIF_INFO);
  WCHAR *wt = wm_utf8_to_wide(title);
  if (wt != NULL) {
    wcsncpy_s(nid.szInfoTitle, 64, wt, _TRUNCATE);
    free(wt);
  }
  WCHAR *wtxt = wm_utf8_to_wide(text);
  if (wtxt != NULL) {
    wcsncpy_s(nid.szInfo, 256, wtxt, _TRUNCATE);
    free(wtxt);
  }
  if (!Shell_NotifyIconW(NIM_MODIFY, &nid)) {
    return 0;
  }
  memcpy(wm_trays[slot].ntitle, nid.szInfoTitle, sizeof(nid.szInfoTitle));
  return 1;
}

/* 收起气泡并摘掉该通知的托盘项（幂等）。 */
void wm_notify_close(int slot) {
  if (slot <= 0 || slot >= WM_MAX_TRAYS || !wm_trays[slot].used ||
      wm_trays[slot].kind != 1) {
    return;
  }
  if (wm_tray_hwnd != NULL) {
    // 官方收气泡形态：NIF_INFO + 空 szInfo（没有独立的 dismiss API）
    NOTIFYICONDATAW nid;
    memset(&nid, 0, sizeof(nid));
    nid.cbSize = sizeof(nid);
    nid.hWnd = wm_tray_hwnd;
    nid.uID = (UINT)slot;
    nid.uFlags = NIF_INFO;
    nid.szInfo[0] = L'\0';
    nid.szInfoTitle[0] = L'\0';
    Shell_NotifyIconW(NIM_MODIFY, &nid);
  }
  wm_tray_remove(slot);
}

/* 反读：某通知槽当前的气泡标题（UTF-8，返回字节数；0 = 读不到）。 */
int wm_notify_title(int slot, char *out, int cap) {
  if (slot <= 0 || slot >= WM_MAX_TRAYS || !wm_trays[slot].used ||
      wm_trays[slot].kind != 1 || out == NULL || cap <= 1) {
    return 0;
  }
  int n = WideCharToMultiByte(CP_UTF8, 0, wm_trays[slot].ntitle, -1, out,
                              cap - 1, NULL, NULL);
  if (n <= 0) {
    out[0] = '\0';
    return 0;
  }
  out[n] = '\0';
  return n - 1;
}

/* ---- 外部拖入（W23a：跨进程拖放的「拖入」侧）-----------------------------
 * RegisterDragDrop 给窗口挂一个自建的 IDropTarget，OLE 在别的程序往本窗拖东西
 * 的过程中回调它的 DragEnter/DragOver/DragLeave/Drop。回调跑在**本线程的消息
 * 派发**里（wm_pump 转起来才有），所以照旧不向 MoonBit 蹦床：C 只把事件压进
 * 队列，MoonBit 每拍 wm_dragdnd_poll 抽——与托盘/菜单/热键同制。
 * 载荷现取现编码成线形状 `[kind:i32 LE][payload]`（与 widget 的 drag_encode 同
 * 一条编码：FilePaths=4 用 '\n' 连接、Text=1 直给 UTF-8）。格式优先级
 * CF_HDROP > CF_UNICODETEXT；CF_HTML 未接（给 CF_HTML 的程序都同时给纯文本，
 * 走纯文本档），Img 要 CF_DIB 转换另批。
 * 「收不收」分两段回答：DragEnter 先按「格式认不认」给一个承诺效果，之后的
 * 每一次 DragOver/Drop 都读 MoonBit 上一拍写回的 per-window 标志位
 * （wm_dragdnd_set_effect）——于是应用侧 accept 的判断能反映到系统光标与最终
 * 效果上，而 C 仍然不认识 MoonBit。
 * 只做 Win32：Linux 的 GTK DnD（gtk_drag_dest_*）与 macOS 随平台批，那两分支
 * wm_dragdnd_supported 恒 0，门面据此结构化报错，不假装能用。 */

#define WM_DND_EV_MAX 64
// 载荷上限：路径串（UTF-8）+ 4 字节头。文本也走同一块缓冲。
#define WM_DND_PAYLOAD_MAX 65536
// 事件种类：0 进入（带载荷）/1 移动/2 离开（清载荷）/3 松手投递（带载荷）
#define WM_DND_ENTER 0
#define WM_DND_OVER 1
#define WM_DND_LEAVE 2
#define WM_DND_DROP 3
// 线形状里的种类编号（与 widget/drag.mbt 的 data_kind_id 逐值相同）
#define WM_DND_KIND_TEXT 1
#define WM_DND_KIND_PATHS 4

typedef struct {
  IDropTarget iface; // 首成员即 COM 对象（lpVtbl 由 C 侧静态表填）
  HWND hwnd;
  int slot;
  int registered;
  int effect; // MoonBit 每拍写回的效果；DragOver/Drop 读它答 OLE
} WmDropTarget;

typedef struct {
  int slot;
  int kind;
  int x;
  int y;
} WmDndEv;

static WmDropTarget wm_dnd[WM_MAX_WINDOWS]; // 槽 0 未用，与窗口槽号对齐
static WmDndEv wm_dnd_evs[WM_DND_EV_MAX];
static int wm_dnd_head = 0;
static int wm_dnd_count = 0;
static unsigned char wm_dnd_payload[WM_DND_PAYLOAD_MAX];
static int wm_dnd_payload_len = 0; // 0 = 当前没有可用载荷
static int wm_dnd_at = 0;          // 编码写入位置（含 4 字节头）
static WCHAR wm_dnd_wbuf[8192];    // DragQueryFileW 的落地缓冲（长路径友好）
static int wm_ole_ready = -1;      // -1 未试 / 0 不可用 / 1 可用

/* 真机诊断落盘（排查用，不是功能面）：设环境变量 NATIVEGUI_DND_LOG=<文件路径>
 * 时，把拖放链上的关键节点逐条追加写进去——「OLE 起没起、注册成没成、DragEnter
 * 认没认出这份载荷、效果答了什么、MoonBit 写回了什么」。跨进程真拖只能真人跑，
 * 出问题时这一份日志就是把「哪一环答了 NONE」钉下来的读数；没设变量时一个字节
 * 都不写。路径给绝对值最稳（Windows 上 `/tmp` 会解析成 `C:\tmp`）。 */
static void wm_dnd_log(const char *fmt, ...) {
  static char path[512];
  static int tried = 0;
  if (!tried) {
    tried = 1;
    DWORD n =
        GetEnvironmentVariableA("NATIVEGUI_DND_LOG", path, (DWORD)sizeof(path) - 1);
    if (n == 0 || n >= (DWORD)sizeof(path)) {
      path[0] = '\0';
    }
  }
  if (path[0] == '\0') {
    return;
  }
  FILE *f = fopen(path, "a");
  if (f == NULL) {
    // 环境变量给了但打不开（C:\ 根目录常见要管理员）：退到 %TEMP%，避免
    // 「设了变量却一条日志都没有」。
    static char fallback[640];
    static int fb_tried = 0;
    if (!fb_tried) {
      fb_tried = 1;
      char tmp[MAX_PATH];
      DWORD tn = GetTempPathA((DWORD)sizeof(tmp), tmp);
      if (tn > 0 && tn < (DWORD)sizeof(tmp)) {
        snprintf(fallback, sizeof(fallback), "%slibyue_dnd.log", tmp);
      }
    }
    if (fallback[0] != '\0') {
      f = fopen(fallback, "a");
    }
    if (f == NULL) {
      return;
    }
  }
  fprintf(f, "[dnd %lu] ", (unsigned long)GetTickCount());
  va_list ap;
  va_start(ap, fmt);
  vfprintf(f, fmt, ap);
  va_end(ap);
  fputc('\n', f);
  fclose(f);
}

/* OLE 惰性初始化（拖放要求 OLE 子系统起来）。已经跑过 CoInitializeEx(STA)
 * 的线程（任务栏/WIC 那条路）再 OleInitialize 会得到 S_FALSE 或
 * RPC_E_CHANGED_MODE，两者都当「已经起来了」。探测一次就不再重试。 */
static int wm_dnd_ole_init(void) {
  if (wm_ole_ready >= 0) {
    return wm_ole_ready;
  }
  HRESULT hr = OleInitialize(NULL);
  wm_ole_ready =
      (hr == S_OK || hr == S_FALSE || hr == RPC_E_CHANGED_MODE) ? 1 : 0;
  wm_dnd_log("ole_init ready=%d hr=0x%lx", wm_ole_ready, (unsigned long)hr);
  // 常见富文本/文件注册格式的格式号：落点按注册名要数据时，拿这行对号
  // （格式号系统级分配，每台机器数值不同，不能写死）。
  wm_dnd_log("fmt rtf=%u html=%u rtf_noobj=%u filecontents=%u filedesc=%u "
             "richedit=%u plain=%u",
             (unsigned)RegisterClipboardFormatA("Rich Text Format"),
             (unsigned)RegisterClipboardFormatA("HTML Format"),
             (unsigned)RegisterClipboardFormatA("Rich Text Format Without Objects"),
             (unsigned)RegisterClipboardFormatA("FileContents"),
             (unsigned)RegisterClipboardFormatA("FileGroupDescriptorW"),
             (unsigned)RegisterClipboardFormatA("RichEdit Text and Objects"),
             (unsigned)RegisterClipboardFormatA("text/plain"));
  return wm_ole_ready;
}

static void wm_dnd_push(int slot, int kind, int x, int y) {
  if (wm_dnd_count >= WM_DND_EV_MAX) {
    wm_dnd_head = (wm_dnd_head + 1) % WM_DND_EV_MAX;
    wm_dnd_count--;
  }
  int i = (wm_dnd_head + wm_dnd_count) % WM_DND_EV_MAX;
  wm_dnd_evs[i].slot = slot;
  wm_dnd_evs[i].kind = kind;
  wm_dnd_evs[i].x = x;
  wm_dnd_evs[i].y = y;
  wm_dnd_count++;
}

/* 编码：先落 4 字节种类头，再逐段追加 UTF-8 正文（写不下给 0，调用方整条
 * 放弃，不给半截载荷）。 */
static void wm_dnd_put_kind(int id) {
  wm_dnd_payload[0] = (unsigned char)(id & 255);
  wm_dnd_payload[1] = (unsigned char)((id >> 8) & 255);
  wm_dnd_payload[2] = (unsigned char)((id >> 16) & 255);
  wm_dnd_payload[3] = (unsigned char)((id >> 24) & 255);
  wm_dnd_at = 4;
}

static int wm_dnd_put_utf8(const WCHAR *w, int cch) {
  if (cch < 0) {
    cch = lstrlenW(w);
  }
  int need = WideCharToMultiByte(CP_UTF8, 0, w, cch, NULL, 0, NULL, NULL);
  if (need <= 0 || wm_dnd_at + need > WM_DND_PAYLOAD_MAX) {
    return 0;
  }
  int got = WideCharToMultiByte(CP_UTF8, 0, w, cch,
                                (char *)wm_dnd_payload + wm_dnd_at,
                                WM_DND_PAYLOAD_MAX - wm_dnd_at, NULL, NULL);
  if (got <= 0) {
    return 0;
  }
  wm_dnd_at += got;
  return 1;
}

static int wm_dnd_put_raw(const char *s, int n) {
  if (wm_dnd_at + n > WM_DND_PAYLOAD_MAX) {
    return 0;
  }
  memcpy(wm_dnd_payload + wm_dnd_at, s, (size_t)n);
  wm_dnd_at += n;
  return 1;
}

/* 向数据对象取一份 TYMED_HGLOBAL。两条腿都要走：
 * ① 先 `GetDataHere`——我们递一块空 GMEM_MOVEABLE，被调方在同一句柄里重分配填好，
 *    取回的内存归我们 GlobalFree（省掉 IMalloc 释放这条腿）；
 * ② **失败再退 `GetData`**——对方自己分配并返回 medium。这条不是可选的：
 *    资源管理器的数据对象对 CF_HDROP 常只实现 `GetData`（`GetDataHere` 给
 *    E_NOTIMPL/MK_E_UNAVAILABLE），只走①就等于「认不出这份载荷」，效果直接答
 *    NONE ⇒ 系统光标显示禁止、什么也拖不进（真机踩过，探针那只合成对象两条都
 *    实现所以照绿）。走②时所有权在 medium，必须 `ReleaseStgMedium` 释放，
 *    不能再 GlobalFree。
 * `via_medium` 记下这份是谁_alloc_ 的，释放口径跟着走。 */
typedef struct {
  HGLOBAL h;
  int via_medium; // 1 = 用 ReleaseStgMedium 放，0 = 用 GlobalFree 放
  STGMEDIUM medium;
} WmDndBlob;

static int wm_dnd_fetch(IDataObject *dob, CLIPFORMAT cf, WmDndBlob *out) {
  FORMATETC fe;
  fe.cfFormat = cf;
  fe.ptd = NULL;
  fe.dwAspect = DVASPECT_CONTENT;
  fe.lindex = -1;
  fe.tymed = TYMED_HGLOBAL;
  out->h = NULL;
  out->via_medium = 0;
  memset(&out->medium, 0, sizeof(out->medium));
  if (dob == NULL || FAILED(dob->lpVtbl->QueryGetData(dob, &fe))) {
    return 0;
  }
  HGLOBAL g = GlobalAlloc(GMEM_MOVEABLE | GMEM_ZEROINIT, 1);
  if (g == NULL) {
    return 0;
  }
  STGMEDIUM stg;
  memset(&stg, 0, sizeof(stg));
  stg.tymed = TYMED_HGLOBAL;
  stg.hGlobal = g;
  stg.pUnkForRelease = NULL;
  if (SUCCEEDED(dob->lpVtbl->GetDataHere(dob, &fe, &stg))) {
    // GetDataHere 可能换掉句柄，以取回的那块为准
    if (stg.hGlobal != NULL && GlobalSize(stg.hGlobal) > 0) {
      out->h = stg.hGlobal;
      return 1;
    }
    if (stg.hGlobal != NULL) {
      GlobalFree(stg.hGlobal);
    }
    return 0;
  }
  GlobalFree(g);
  // ② 退到 GetData：对方自己分配 medium
  memset(&stg, 0, sizeof(stg));
  if (FAILED(dob->lpVtbl->GetData(dob, &fe, &stg))) {
    return 0;
  }
  if (stg.tymed != TYMED_HGLOBAL || stg.hGlobal == NULL ||
      GlobalSize(stg.hGlobal) == 0) {
    ReleaseStgMedium(&stg);
    return 0;
  }
  out->h = stg.hGlobal;
  out->via_medium = 1;
  out->medium = stg;
  return 1;
}

static void wm_dnd_blob_free(WmDndBlob *b) {
  if (b->h == NULL) {
    return;
  }
  if (b->via_medium) {
    b->medium.hGlobal = b->h;
    ReleaseStgMedium(&b->medium);
  } else {
    GlobalFree(b->h);
  }
  b->h = NULL;
}

/* 把数据对象编码进 wm_dnd_payload，返回是否认出了格式（0 = 本趟拖的东西我们
 * 不认识，效果直接给 DROPEFFECT_NONE）。 */
static int wm_dnd_extract(IDataObject *dob) {
  wm_dnd_payload_len = 0;
  if (dob == NULL) {
    return 0;
  }
  // ① CF_HDROP：资源管理器拖文件/文件夹（最常用的一条）
  WmDndBlob blob;
  if (!wm_dnd_fetch(dob, (CLIPFORMAT)CF_HDROP, &blob)) {
    blob.h = NULL;
  }
  if (blob.h != NULL) {
    HDROP h = (HDROP)GlobalLock(blob.h);
    UINT n = h != NULL ? DragQueryFileW(h, 0xFFFFFFFF, NULL, 0) : 0;
    int ok = n > 0 ? 1 : 0;
    wm_dnd_put_kind(WM_DND_KIND_PATHS);
    for (UINT i = 0; i < n && ok; i++) {
      UINT cch = DragQueryFileW(h, i, wm_dnd_wbuf, 8192);
      if (cch == 0 || cch >= 8192) {
        ok = 0;
        break;
      }
      if (i > 0 && !wm_dnd_put_raw("\n", 1)) {
        ok = 0;
        break;
      }
      if (!wm_dnd_put_utf8(wm_dnd_wbuf, (int)cch)) {
        ok = 0;
        break;
      }
    }
    if (h != NULL) {
      GlobalUnlock(blob.h);
    }
    wm_dnd_blob_free(&blob);
    if (ok) {
      wm_dnd_payload_len = wm_dnd_at;
      return 1;
    }
    return 0;
  }
  // ② CF_UNICODETEXT：纯文本（编辑器、浏览器、文件名拖拽的兜底档）
  if (!wm_dnd_fetch(dob, (CLIPFORMAT)CF_UNICODETEXT, &blob)) {
    blob.h = NULL;
  }
  if (blob.h != NULL) {
    WCHAR *t = (WCHAR *)GlobalLock(blob.h);
    int ok = t != NULL ? 1 : 0;
    wm_dnd_put_kind(WM_DND_KIND_TEXT);
    if (ok && !wm_dnd_put_utf8(t, -1)) {
      ok = 0;
    }
    if (t != NULL) {
      GlobalUnlock(blob.h);
    }
    wm_dnd_blob_free(&blob);
    if (ok) {
      wm_dnd_payload_len = wm_dnd_at;
      return 1;
    }
  }
  return 0;
}

/* 屏幕坐标 → 本窗客户区坐标（折回逻辑单位，与指针事件同一套坐标，控件
 * 矩形直接可用）。 */
static void wm_dnd_local(WmDropTarget *t, POINTL pt, int *out_x, int *out_y) {
  POINT p;
  p.x = pt.x;
  p.y = pt.y;
  *out_x = 0;
  *out_y = 0;
  if (t->hwnd != NULL && ScreenToClient(t->hwnd, &p)) {
    *out_x = wm_logical_of(t->hwnd, p.x);
    *out_y = wm_logical_of(t->hwnd, p.y);
  }
}

static HRESULT STDMETHODCALLTYPE wm_dt_QueryInterface(IDropTarget *This,
                                                     REFIID riid, void **ppv) {
  if (ppv == NULL) {
    return E_POINTER;
  }
  if (riid != NULL && (IsEqualIID(riid, &IID_IUnknown) ||
                       IsEqualIID(riid, &IID_IDropTarget))) {
    *ppv = (void *)This;
    return S_OK;
  }
  *ppv = NULL;
  return E_NOINTERFACE;
}

/* 生命周期由槽表管（进程级静态对象），引用计数只是个 1——OLE 那边的 AddRef/
 * Release 不构成所有权，RevokeDragDrop 才是拆解点。 */
static ULONG STDMETHODCALLTYPE wm_dt_AddRef(IDropTarget *This) {
  (void)This;
  return 1;
}

static ULONG STDMETHODCALLTYPE wm_dt_Release(IDropTarget *This) {
  (void)This;
  return 0;
}

static HRESULT STDMETHODCALLTYPE wm_dt_DragEnter(IDropTarget *This,
                                                 IDataObject *dob,
                                                 DWORD grfKeyState, POINTL pt,
                                                 DWORD *pdwEffect) {
  (void)grfKeyState;
  WmDropTarget *t = (WmDropTarget *)This;
  int x = 0;
  int y = 0;
  wm_dnd_local(t, pt, &x, &y);
  int recognized = wm_dnd_extract(dob);
  DWORD promised = recognized ? (DWORD)DROPEFFECT_COPY : (DWORD)DROPEFFECT_NONE;
  t->effect = (int)promised; // 首拍 MoonBit 还没答，先用承诺值顶着
  if (pdwEffect != NULL) {
    *pdwEffect = promised;
  }
  wm_dnd_log("enter slot=%d recognized=%d payload=%d promised=%d pt=(%d,%d)",
             t->slot, recognized, wm_dnd_payload_len, (int)promised, x, y);
  wm_dnd_push(t->slot, WM_DND_ENTER, x, y);
  return S_OK;
}

static HRESULT STDMETHODCALLTYPE wm_dt_DragOver(IDropTarget *This,
                                                DWORD grfKeyState, POINTL pt,
                                                DWORD *pdwEffect) {
  (void)grfKeyState;
  WmDropTarget *t = (WmDropTarget *)This;
  int x = 0;
  int y = 0;
  wm_dnd_local(t, pt, &x, &y);
  if (pdwEffect != NULL) {
    *pdwEffect = (DWORD)t->effect; // 读 MoonBit 上一拍写回的判断
  }
  // DragOver 每动一下就来一次，只在「答的效果变了」时落一行，免得日志刷屏
  {
    static int last_answered = -1;
    if (t->effect != last_answered) {
      last_answered = t->effect;
      wm_dnd_log("over slot=%d answered=%d pt=(%d,%d)", t->slot, t->effect, x, y);
    }
  }
  wm_dnd_push(t->slot, WM_DND_OVER, x, y);
  return S_OK;
}

static HRESULT STDMETHODCALLTYPE wm_dt_DragLeave(IDropTarget *This) {
  WmDropTarget *t = (WmDropTarget *)This;
  t->effect = (int)DROPEFFECT_NONE;
  wm_dnd_payload_len = 0;
  wm_dnd_push(t->slot, WM_DND_LEAVE, 0, 0);
  return S_OK;
}

static HRESULT STDMETHODCALLTYPE wm_dt_Drop(IDropTarget *This, IDataObject *dob,
                                            DWORD grfKeyState, POINTL pt,
                                            DWORD *pdwEffect) {
  (void)grfKeyState;
  WmDropTarget *t = (WmDropTarget *)This;
  int x = 0;
  int y = 0;
  wm_dnd_local(t, pt, &x, &y);
  // Drop 时再取一次：数据对象在返回后即失效，这里不取就没机会了
  int recognized = wm_dnd_extract(dob);
  DWORD eff = recognized ? (DWORD)t->effect : (DWORD)DROPEFFECT_NONE;
  if (pdwEffect != NULL) {
    *pdwEffect = eff;
  }
  wm_dnd_log("drop slot=%d recognized=%d payload=%d eff=%d pt=(%d,%d)", t->slot,
             recognized, wm_dnd_payload_len, (int)eff, x, y);
  t->effect = (int)DROPEFFECT_NONE;
  wm_dnd_push(t->slot, WM_DND_DROP, x, y);
  return S_OK;
}

static IDropTargetVtbl wm_droptarget_vtbl = {
    wm_dt_QueryInterface, wm_dt_AddRef,   wm_dt_Release,
    wm_dt_DragEnter,      wm_dt_DragOver, wm_dt_DragLeave,
    wm_dt_Drop,
};

/* 拖入后端是否可用（OLE 起得来 + 这一档实现了它）。 */
int wm_dragdnd_supported(void) { return wm_dnd_ole_init(); }

/* 给窗口挂上投放目标（建窗后调；重复调幂等）。返回 1 = 挂上了。 */
int wm_dragdnd_enable(int64_t id) {
  if (id <= 0 || id >= WM_MAX_WINDOWS) {
    return 0;
  }
  WmWindow *w = &wm_windows[(int)id];
  if (w->hwnd == NULL) {
    return 0;
  }
  WmDropTarget *t = &wm_dnd[(int)id];
  if (t->registered) {
    return 1;
  }
  if (!wm_dnd_ole_init()) {
    return 0;
  }
  t->iface.lpVtbl = &wm_droptarget_vtbl;
  t->hwnd = w->hwnd;
  t->slot = (int)id;
  t->effect = (int)DROPEFFECT_NONE;
  HRESULT hr = RegisterDragDrop(w->hwnd, &t->iface);
  if (FAILED(hr)) {
    wm_dnd_log("enable slot=%d FAILED hr=0x%lx", (int)id, (unsigned long)hr);
    return 0;
  }
  t->registered = 1;
  wm_dnd_log("enable slot=%d hwnd=%p ok", (int)id, (void *)w->hwnd);
  return 1;
}

/* 撤销挂接（拆窗前调；未挂/越界静默）。 */
void wm_dragdnd_disable(int64_t id) {
  if (id <= 0 || id >= WM_MAX_WINDOWS) {
    return;
  }
  WmDropTarget *t = &wm_dnd[(int)id];
  if (!t->registered) {
    return;
  }
  RevokeDragDrop(t->hwnd);
  t->registered = 0;
  t->hwnd = NULL;
  t->slot = 0;
  t->effect = (int)DROPEFFECT_NONE;
}

/* 取一个待处理拖入事件：out 收窗口槽号 / 种类（0 进入 1 移动 2 离开 3 投递）/
 * 客户区坐标，返回 1 = 取到、0 = 队列空。宿主每拍调。 */
int wm_dragdnd_poll(int32_t *out_slot, int32_t *out_kind, int32_t *out_x,
                    int32_t *out_y) {
  if (wm_dnd_count <= 0 || out_slot == NULL || out_kind == NULL ||
      out_x == NULL || out_y == NULL) {
    return 0;
  }
  WmDndEv *ev = &wm_dnd_evs[wm_dnd_head];
  *out_slot = ev->slot;
  *out_kind = ev->kind;
  *out_x = ev->x;
  *out_y = ev->y;
  wm_dnd_head = (wm_dnd_head + 1) % WM_DND_EV_MAX;
  wm_dnd_count--;
  return 1;
}

/* 把最近一次「进入/投递」编码好的载荷读进 out（线形状，不是 C 串，别补
 * '\0'），返回字节数；0 = 当前没有可用载荷。cap 不足则截断。 */
int wm_dragdnd_payload(char *out, int cap) {
  if (out == NULL || cap <= 0 || wm_dnd_payload_len <= 0) {
    return 0;
  }
  int n = wm_dnd_payload_len < cap ? wm_dnd_payload_len : cap;
  memcpy(out, wm_dnd_payload, (size_t)n);
  return n;
}

/* MoonBit 每拍写回本窗当前应有的效果（0 none/1 copy/2 move/4 link，与
 * DROPEFFECT_* 同值）；下一次 DragOver/Drop 就按它答 OLE。越界/未挂静默。 */
void wm_dragdnd_set_effect(int64_t id, int effect) {
  if (id <= 0 || id >= WM_MAX_WINDOWS) {
    return;
  }
  if (wm_dnd[(int)id].effect != effect) {
    wm_dnd_log("set_effect slot=%d effect=%d", (int)id, effect);
  }
  wm_dnd[(int)id].effect = effect;
}

/* 读回当前效果（探针/调试用；未挂给 -1）。 */
int wm_dragdnd_effect(int64_t id) {
  if (id <= 0 || id >= WM_MAX_WINDOWS || !wm_dnd[(int)id].registered) {
    return -1;
  }
  return wm_dnd[(int)id].effect;
}

/* 在用投放目标数（探针读回）。 */
int wm_dragdnd_count(void) {
  int n = 0;
  for (int i = 1; i < WM_MAX_WINDOWS; i++) {
    if (wm_dnd[i].registered) {
      n++;
    }
  }
  return n;
}

/* ---- 外部拖出（W23b：把本应用的载荷交给系统）------------------------------
 * 与拖入对称：造一个**只读**的数据对象（CF_UNICODETEXT / CF_HDROP），交给
 * `SHDoDragDrop`（shell32）——它内部就是 DoDragDrop + 默认 IDropSource + 拖放
 * 说明气泡（"复制到 桌面"那种），所以本栈不需要自己实现 IDropSource。
 * 这条调用是**阻塞**的：OLE 自己跑一趟消息循环，直到松手或取消才返回，期间
 * MoonBit 停在调用点上。本窗的 IDropTarget 回调照常打进 C（事件排队），返回后
 * 的下一拍由宿主抽取——所以「拖出后又拖回自己窗口」仍然是通的，只是拖拽途中
 * 没有应用内的实时高亮（效果用的是最后一次写回的承诺值）。
 * 进来的载荷按线形状 `[kind:i32 LE][payload]`（与拖入同一条编码）。Paths 里的
 * 相对路径用 `GetFullPathNameW` 就地解析成绝对路径——CF_HDROP 要求绝对路径，
 * 对方程序才会真去那个位置拿文件。
 * 只做 Win32：GTK/Cocoa 分支给失败桩。 */

#define WM_DS_LIST_MAX 16384 // DROPFILES 之后的宽字符路径表上限（含结尾双空）
#define WM_DS_ONE_MAX 8192   // 单条路径的宽字符缓冲

typedef struct {
  IDataObject iface; // 首成员即 COM 对象
  HGLOBAL hdrop;
  HGLOBAL text;    // CF_UNICODETEXT
  HGLOBAL text_a;  // CF_TEXT（ANSI；有的文本落点只问这一档）
  HGLOBAL text_u8; // "text/plain"/"text/plain;charset=utf-8"（UTF-8 注册格式）
  HGLOBAL rtf;     // "Rich Text Format"（RichEdit 优先认的富文本档）
  HGLOBAL dropeff; // "Preferred DropEffect"（DWORD）
  CLIPFORMAT cf;   // 主格式（文本 = CF_UNICODETEXT；文件 = CF_HDROP）
} WmDragSource;

/* 文本落的注册格式名：WinUI/RichEdit 一类落点按注册名取数据，只给
 * CF_UNICODETEXT/CF_TEXT 会在悬停或投递时被拒。格式号系统级分配，
 * 各机器数值不同，所以运行时注册、按返回值匹配。 */
static CLIPFORMAT wm_dsrc_cf_plain;    // "text/plain"
static CLIPFORMAT wm_dsrc_cf_plain_u8; // "text/plain;charset=utf-8"
static CLIPFORMAT wm_dsrc_cf_rtf;      // "Rich Text Format"
static CLIPFORMAT wm_dsrc_cf_dropeff;  // "Preferred DropEffect"

typedef struct {
  IEnumFORMATETC iface;
  ULONG at; // 已给出的条数（文本档最多 2：Unicode + ANSI，其余 1）
} WmDragEnum;

static WmDragSource wm_dsrc;
static WmDragEnum wm_dsrc_enum;
static WCHAR wm_dsrc_list[WM_DS_LIST_MAX];
static WCHAR wm_dsrc_one[WM_DS_ONE_MAX];
static WCHAR wm_dsrc_abs[WM_DS_ONE_MAX];

/* 放手柄副本：拖完就回收（对方拿到的那份是 GetData 里另 Alloc 的，归它自己）。 */
static void wm_dsrc_release_buffers(void) {
  if (wm_dsrc.hdrop != NULL) {
    GlobalFree(wm_dsrc.hdrop);
    wm_dsrc.hdrop = NULL;
  }
  if (wm_dsrc.text != NULL) {
    GlobalFree(wm_dsrc.text);
    wm_dsrc.text = NULL;
  }
  if (wm_dsrc.text_a != NULL) {
    GlobalFree(wm_dsrc.text_a);
    wm_dsrc.text_a = NULL;
  }
  if (wm_dsrc.text_u8 != NULL) {
    GlobalFree(wm_dsrc.text_u8);
    wm_dsrc.text_u8 = NULL;
  }
  if (wm_dsrc.rtf != NULL) {
    GlobalFree(wm_dsrc.rtf);
    wm_dsrc.rtf = NULL;
  }
  if (wm_dsrc.dropeff != NULL) {
    GlobalFree(wm_dsrc.dropeff);
    wm_dsrc.dropeff = NULL;
  }
  wm_dsrc.cf = 0;
}

/* 指定格式的 FORMATETC。 */
static FORMATETC wm_dsrc_format_cf(CLIPFORMAT cf) {
  FORMATETC fe;
  fe.cfFormat = cf;
  fe.ptd = NULL;
  fe.dwAspect = DVASPECT_CONTENT;
  fe.lindex = -1;
  fe.tymed = TYMED_HGLOBAL;
  return fe;
}

/* 主格式的 FORMATETC。 */
static FORMATETC wm_dsrc_format(void) { return wm_dsrc_format_cf(wm_dsrc.cf); }

/* 当前可枚举的格式列表（文本档给多档，其余一档）；按实际建出来的缓冲排。 */
static int wm_dsrc_cfs(CLIPFORMAT *out, int cap) {
  int n = 0;
  if (wm_dsrc.cf == 0 || cap <= 0) {
    return 0;
  }
  out[n++] = wm_dsrc.cf;
  if (wm_dsrc.cf == (CLIPFORMAT)CF_UNICODETEXT) {
    if (wm_dsrc.text_a != NULL && n < cap) {
      out[n++] = (CLIPFORMAT)CF_TEXT;
    }
    if (wm_dsrc.text_u8 != NULL && wm_dsrc_cf_plain != 0 && n < cap) {
      out[n++] = wm_dsrc_cf_plain;
    }
    if (wm_dsrc.text_u8 != NULL && wm_dsrc_cf_plain_u8 != 0 && n < cap) {
      out[n++] = wm_dsrc_cf_plain_u8;
    }
    if (wm_dsrc.rtf != NULL && wm_dsrc_cf_rtf != 0 && n < cap) {
      out[n++] = wm_dsrc_cf_rtf;
    }
  }
  return n;
}

static int wm_dsrc_enum_count(void) {
  CLIPFORMAT cfs[8];
  return wm_dsrc_cfs(cfs, 8);
}

static FORMATETC wm_dsrc_format_at(int i) {
  CLIPFORMAT cfs[8];
  int n = wm_dsrc_cfs(cfs, 8);
  if (i >= 0 && i < n) {
    return wm_dsrc_format_cf(cfs[i]);
  }
  return wm_dsrc_format();
}

static HGLOBAL wm_dsrc_pick(CLIPFORMAT cf) {
  if (cf == (CLIPFORMAT)CF_HDROP) {
    return wm_dsrc.hdrop;
  }
  if (cf == (CLIPFORMAT)CF_UNICODETEXT) {
    return wm_dsrc.text;
  }
  if (cf == (CLIPFORMAT)CF_TEXT) {
    return wm_dsrc.text_a;
  }
  if (wm_dsrc_cf_plain != 0 && cf == wm_dsrc_cf_plain) {
    return wm_dsrc.text_u8;
  }
  if (wm_dsrc_cf_plain_u8 != 0 && cf == wm_dsrc_cf_plain_u8) {
    return wm_dsrc.text_u8;
  }
  if (wm_dsrc_cf_rtf != 0 && cf == wm_dsrc_cf_rtf) {
    return wm_dsrc.rtf;
  }
  if (wm_dsrc_cf_dropeff != 0 && cf == wm_dsrc_cf_dropeff) {
    return wm_dsrc.dropeff;
  }
  return NULL;
}

static const char *wm_dsrc_cf_name(CLIPFORMAT cf, char *buf, int cap);

static HRESULT STDMETHODCALLTYPE wm_ds_QueryInterface(IDataObject *This,
                                                     REFIID riid, void **ppv) {
  (void)This;
  if (ppv == NULL) {
    return E_POINTER;
  }
  if (riid != NULL && (IsEqualIID(riid, &IID_IUnknown) ||
                       IsEqualIID(riid, &IID_IDataObject))) {
    *ppv = (void *)This;
    return S_OK;
  }
  *ppv = NULL;
  return E_NOINTERFACE;
}

/* 生命周期由调用点管（进程级静态对象，SHDoDragDrop 返回即回收缓冲），
 * 引用计数只是个 1。 */
static ULONG STDMETHODCALLTYPE wm_ds_AddRef(IDataObject *This) {
  (void)This;
  return 1;
}

static ULONG STDMETHODCALLTYPE wm_ds_Release(IDataObject *This) {
  (void)This;
  return 0;
}

static HRESULT STDMETHODCALLTYPE wm_ds_GetData(IDataObject *This, FORMATETC *fet,
                                              STGMEDIUM *out) {
  (void)This;
  if (fet == NULL || out == NULL) {
    return E_POINTER;
  }
  memset(out, 0, sizeof(*out));
  HGLOBAL src = wm_dsrc_pick(fet->cfFormat);
  if (src == NULL || (fet->tymed & TYMED_HGLOBAL) == 0) {
    char nm[128];
    wm_dnd_log("src GetData cf=%u refused tymed=%lx name=%s",
               (unsigned)fet->cfFormat, (unsigned long)fet->tymed,
               wm_dsrc_cf_name(fet->cfFormat, nm, (int)sizeof(nm)));
    return DV_E_FORMATETC;
  }
  wm_dnd_log("src GetData cf=%u size=%lu", (unsigned)fet->cfFormat,
             (unsigned long)GlobalSize(src));
  SIZE_T n = GlobalSize(src);
  HGLOBAL g = GlobalAlloc(GMEM_MOVEABLE, n);
  if (g == NULL) {
    return E_OUTOFMEMORY;
  }
  void *dst = GlobalLock(g);
  void *from = GlobalLock(src);
  if (dst == NULL || from == NULL) {
    GlobalUnlock(g);
    GlobalUnlock(src);
    GlobalFree(g);
    return E_OUTOFMEMORY;
  }
  memcpy(dst, from, n);
  GlobalUnlock(g);
  GlobalUnlock(src);
  out->tymed = TYMED_HGLOBAL;
  out->hGlobal = g;
  out->pUnkForRelease = NULL;
  return S_OK;
}

/* 就地填调用方给的 HGLOBAL（拖入侧 wm_dnd_fetch 用的就是这条）。 */
static HRESULT STDMETHODCALLTYPE wm_ds_GetDataHere(IDataObject *This,
                                                   FORMATETC *fet,
                                                   STGMEDIUM *io) {
  (void)This;
  if (fet == NULL || io == NULL || io->hGlobal == NULL) {
    return E_POINTER;
  }
  HGLOBAL src = wm_dsrc_pick(fet->cfFormat);
  if (src == NULL || (fet->tymed & TYMED_HGLOBAL) == 0) {
    return DV_E_FORMATETC;
  }
  SIZE_T n = GlobalSize(src);
  HGLOBAL g = GlobalReAlloc(io->hGlobal, n, GMEM_MOVEABLE);
  if (g == NULL) {
    return E_OUTOFMEMORY;
  }
  void *dst = GlobalLock(g);
  void *from = GlobalLock(src);
  if (dst == NULL || from == NULL) {
    GlobalUnlock(g);
    GlobalUnlock(src);
    io->hGlobal = g;
    return E_OUTOFMEMORY;
  }
  memcpy(dst, from, n);
  GlobalUnlock(g);
  GlobalUnlock(src);
  io->hGlobal = g;
  io->tymed = TYMED_HGLOBAL;
  return S_OK;
}

/* 注册格式的反查名（0xC000-0xFFFF 才有名字；标准格式给空串）。 */
static const char *wm_dsrc_cf_name(CLIPFORMAT cf, char *buf, int cap) {
  buf[0] = '\0';
  if ((unsigned)cf < 0xC000) {
    return buf;
  }
  int n = GetClipboardFormatNameA((UINT)cf, buf, cap);
  if (n <= 0 || n >= cap) {
    buf[0] = '\0';
  }
  return buf;
}

static HRESULT STDMETHODCALLTYPE wm_ds_QueryGetData(IDataObject *This,
                                                   FORMATETC *fet) {
  (void)This;
  if (fet == NULL) {
    return E_INVALIDARG;
  }
  int hit = wm_dsrc_pick(fet->cfFormat) != NULL;
  if (!hit) {
    char nm[128];
    wm_dnd_log("src query cf=%u tymed=%lx hit=0 name=%s",
               (unsigned)fet->cfFormat, (unsigned long)fet->tymed,
               wm_dsrc_cf_name(fet->cfFormat, nm, (int)sizeof(nm)));
    return DV_E_FORMATETC;
  }
  wm_dnd_log("src query cf=%u tymed=%lx hit=1", (unsigned)fet->cfFormat,
             (unsigned long)fet->tymed);
  return S_OK;
}

static HRESULT STDMETHODCALLTYPE wm_ds_Canonical(IDataObject *This, FORMATETC *in,
                                                 FORMATETC *out) {
  (void)This;
  if (out != NULL) {
    *out = (in != NULL) ? wm_dsrc_format_cf(in->cfFormat) : wm_dsrc_format();
  }
  return S_OK;
}

static HRESULT STDMETHODCALLTYPE wm_ds_SetData(IDataObject *This, FORMATETC *fet,
                                               STGMEDIUM *stg, int fRelease) {
  (void)This;
  (void)fet;
  (void)stg;
  (void)fRelease;
  return E_NOTIMPL; // 只读数据对象
}

/* ---- 格式枚举器（只有一条格式，够用）---- */
static HRESULT STDMETHODCALLTYPE wm_en_QueryInterface(IEnumFORMATETC *This,
                                                     REFIID riid, void **ppv) {
  (void)This;
  if (ppv == NULL) {
    return E_POINTER;
  }
  if (riid != NULL && (IsEqualIID(riid, &IID_IUnknown) ||
                       IsEqualIID(riid, &IID_IEnumFORMATETC))) {
    *ppv = (void *)This;
    return S_OK;
  }
  *ppv = NULL;
  return E_NOINTERFACE;
}

static ULONG STDMETHODCALLTYPE wm_en_AddRef(IEnumFORMATETC *This) {
  (void)This;
  return 1;
}

static ULONG STDMETHODCALLTYPE wm_en_Release(IEnumFORMATETC *This) {
  (void)This;
  return 0;
}

static HRESULT STDMETHODCALLTYPE wm_en_Next(IEnumFORMATETC *This, ULONG celt,
                                           FORMATETC *rgelt,
                                           ULONG *pceltFetched) {
  (void)This;
  if (rgelt == NULL || celt == 0) {
    return E_INVALIDARG;
  }
  ULONG got = 0;
  int total = wm_dsrc_enum_count();
  while (got < celt && (int)wm_dsrc_enum.at < total) {
    rgelt[got++] = wm_dsrc_format_at((int)wm_dsrc_enum.at);
    wm_dsrc_enum.at++;
  }
  if (pceltFetched != NULL) {
    *pceltFetched = got;
  }
  return got == celt ? S_OK : S_FALSE;
}

static HRESULT STDMETHODCALLTYPE wm_en_Skip(IEnumFORMATETC *This, ULONG celt) {
  (void)This;
  int total = wm_dsrc_enum_count();
  wm_dsrc_enum.at += celt;
  if ((int)wm_dsrc_enum.at > total) {
    wm_dsrc_enum.at = (ULONG)total;
  }
  return S_OK;
}

static HRESULT STDMETHODCALLTYPE wm_en_Reset(IEnumFORMATETC *This) {
  (void)This;
  wm_dsrc_enum.at = 0;
  return S_OK;
}

static HRESULT STDMETHODCALLTYPE wm_en_Clone(IEnumFORMATETC *This,
                                            IEnumFORMATETC **out) {
  (void)This;
  if (out != NULL) {
    *out = NULL;
  }
  return E_NOTIMPL; // 单格式枚举器不做分叉
}

static IEnumFORMATETCVtbl wm_dsrc_enum_vtbl = {
    wm_en_QueryInterface, wm_en_AddRef,        wm_en_Release,
    wm_en_Next,           wm_en_Skip,          wm_en_Reset,
    wm_en_Clone,
};

static HRESULT STDMETHODCALLTYPE wm_ds_EnumFormatEtc(IDataObject *This, DWORD dir,
                                                    IEnumFORMATETC **out) {
  (void)This;
  (void)dir;
  if (out == NULL) {
    return E_POINTER;
  }
  wm_dsrc_enum.iface.lpVtbl = &wm_dsrc_enum_vtbl;
  wm_dsrc_enum.at = 0;
  *out = &wm_dsrc_enum.iface;
  return S_OK;
}

static HRESULT STDMETHODCALLTYPE wm_ds_DAdvise(IDataObject *This, FORMATETC *fet,
                                               DWORD advf, IAdviseSink *sink,
                                               DWORD *conn) {
  (void)This;
  (void)fet;
  (void)advf;
  (void)sink;
  if (conn != NULL) {
    *conn = 0;
  }
  return E_NOTIMPL;
}

static HRESULT STDMETHODCALLTYPE wm_ds_DUnadvise(IDataObject *This, DWORD conn) {
  (void)This;
  (void)conn;
  return E_NOTIMPL;
}

static HRESULT STDMETHODCALLTYPE wm_ds_EnumDAdvise(IDataObject *This,
                                                   IEnumSTATDATA **out) {
  (void)This;
  if (out != NULL) {
    *out = NULL;
  }
  return E_NOTIMPL;
}

static IDataObjectVtbl wm_dragsource_vtbl = {
    wm_ds_QueryInterface,  wm_ds_AddRef,       wm_ds_Release,
    wm_ds_GetData,         wm_ds_GetDataHere,  wm_ds_QueryGetData,
    wm_ds_Canonical,       wm_ds_SetData,      wm_ds_EnumFormatEtc,
    wm_ds_DAdvise,         wm_ds_DUnadvise,    wm_ds_EnumDAdvise,
};

/* CF_UNICODETEXT：正文是一段不带结尾 '\0' 的 UTF-8，转宽字符后再补一个 L'\0'
 * （OLE 的文本格式按 NUL 结尾算）。 */
static HGLOBAL wm_dsrc_make_text(const unsigned char *body, int n) {
  int wlen = MultiByteToWideChar(CP_UTF8, 0, (const char *)body, n, NULL, 0);
  if (wlen <= 0) {
    return NULL;
  }
  HGLOBAL g = GlobalAlloc(GMEM_MOVEABLE | GMEM_ZEROINIT,
                          (SIZE_T)(wlen + 1) * sizeof(WCHAR));
  if (g == NULL) {
    return NULL;
  }
  WCHAR *w = (WCHAR *)GlobalLock(g);
  if (w == NULL) {
    GlobalFree(g);
    return NULL;
  }
  int got = MultiByteToWideChar(CP_UTF8, 0, (const char *)body, n, w, wlen);
  GlobalUnlock(g);
  if (got <= 0) {
    GlobalFree(g);
    return NULL;
  }
  // 结尾 L'\0' 由 GMEM_ZEROINIT 留好；解锁后不再碰这块内存。
  return g;
}

/* CF_TEXT：UTF-8 → UTF-16 → 系统 ANSI（CP_ACP），再补 NUL。有的文本落点
 * （含部分记事本/编辑控件）只问 ANSI 这一档；只给 CF_UNICODETEXT 会被当场拒。 */
static HGLOBAL wm_dsrc_make_ansi(const unsigned char *body, int n) {
  int wlen = MultiByteToWideChar(CP_UTF8, 0, (const char *)body, n, NULL, 0);
  if (wlen <= 0) {
    return NULL;
  }
  WCHAR *w = (WCHAR *)malloc((SIZE_T)(wlen + 1) * sizeof(WCHAR));
  if (w == NULL) {
    return NULL;
  }
  if (MultiByteToWideChar(CP_UTF8, 0, (const char *)body, n, w, wlen) != wlen) {
    free(w);
    return NULL;
  }
  w[wlen] = L'\0';
  int alen = WideCharToMultiByte(CP_ACP, 0, w, wlen, NULL, 0, NULL, NULL);
  HGLOBAL g = NULL;
  if (alen > 0) {
    g = GlobalAlloc(GMEM_MOVEABLE | GMEM_ZEROINIT, (SIZE_T)alen + 1);
    if (g != NULL) {
      char *a = (char *)GlobalLock(g);
      if (a != NULL) {
        WideCharToMultiByte(CP_ACP, 0, w, wlen, a, alen, NULL, NULL);
        GlobalUnlock(g);
      } else {
        GlobalFree(g);
        g = NULL;
      }
    }
  }
  free(w);
  return g;
}

/* "text/plain" 一类注册格式：原样 UTF-8 字节 + NUL。 */
static HGLOBAL wm_dsrc_make_utf8(const unsigned char *body, int n) {
  if (n <= 0) {
    return NULL;
  }
  HGLOBAL g = GlobalAlloc(GMEM_MOVEABLE | GMEM_ZEROINIT, (SIZE_T)n + 1);
  if (g == NULL) {
    return NULL;
  }
  char *p = (char *)GlobalLock(g);
  if (p == NULL) {
    GlobalFree(g);
    return NULL;
  }
  memcpy(p, body, (size_t)n);
  GlobalUnlock(g);
  return g;
}

/* "Rich Text Format"：最小 RTF 文档（RichEdit 优先认这一档；中文按 \uN? 转义）。 */
static HGLOBAL wm_dsrc_make_rtf(const unsigned char *body, int n) {
  int wlen = MultiByteToWideChar(CP_UTF8, 0, (const char *)body, n, NULL, 0);
  if (wlen <= 0) {
    return NULL;
  }
  WCHAR *w = (WCHAR *)malloc((SIZE_T)(wlen + 1) * sizeof(WCHAR));
  if (w == NULL) {
    return NULL;
  }
  if (MultiByteToWideChar(CP_UTF8, 0, (const char *)body, n, w, wlen) != wlen) {
    free(w);
    return NULL;
  }
  w[wlen] = L'\0';
  size_t cap = 512 + (size_t)wlen * 12;
  char *buf = (char *)malloc(cap);
  if (buf == NULL) {
    free(w);
    return NULL;
  }
  const char *head =
      "{\\rtf1\\ansi\\ansicpg1252\\deff0{\\fonttbl{\\f0\\fnil Microsoft YaHei;}}"
      "\\viewkind4\\uc1\\pard\\f0\\fs22 ";
  size_t at = strlen(head);
  memcpy(buf, head, at);
  for (int i = 0; i < wlen; i++) {
    WCHAR c = w[i];
    if (c == L'\r') {
      continue;
    }
    if (c == L'\n') {
      memcpy(buf + at, "\\par ", 5);
      at += 5;
      continue;
    }
    if (c == L'\\' || c == L'{' || c == L'}') {
      buf[at++] = '\\';
      buf[at++] = (char)c;
      continue;
    }
    if (c >= 0x20 && c < 0x7F) {
      buf[at++] = (char)c;
      continue;
    }
    int v = (int)c;
    if (v > 32767) {
      v -= 65536; // RTF 的 \uN 用有符号 16 位
    }
    at += (size_t)snprintf(buf + at, cap - at, "\\u%d?", v);
  }
  buf[at++] = '}';
  HGLOBAL g = GlobalAlloc(GMEM_MOVEABLE | GMEM_ZEROINIT, at + 1);
  if (g == NULL) {
    free(buf);
    free(w);
    return NULL;
  }
  char *p = (char *)GlobalLock(g);
  if (p == NULL) {
    GlobalFree(g);
    free(buf);
    free(w);
    return NULL;
  }
  memcpy(p, buf, at);
  GlobalUnlock(g);
  free(buf);
  free(w);
  return g;
}

/* "Preferred DropEffect"：4 字节 DWORD（COPY/MOVE/LINK）。 */
static void wm_dsrc_make_dropeff(DWORD effect) {
  if (wm_dsrc.dropeff != NULL) {
    GlobalFree(wm_dsrc.dropeff);
    wm_dsrc.dropeff = NULL;
  }
  if (wm_dsrc_cf_dropeff == 0) {
    return;
  }
  HGLOBAL g = GlobalAlloc(GMEM_MOVEABLE, sizeof(DWORD));
  if (g == NULL) {
    return;
  }
  DWORD *p = (DWORD *)GlobalLock(g);
  if (p == NULL) {
    GlobalFree(g);
    return;
  }
  *p = effect;
  GlobalUnlock(g);
  wm_dsrc.dropeff = g;
}

/* CF_HDROP：'\n' 分隔的 UTF-8 路径表 → DROPFILES{pFiles,fWide=TRUE} + 每条
 * 一个 L'\0'、整表再补一个 L'\0'。相对路径先 GetFullPathNameW 解析（解析不动
 * 就原样给，对方程序自己判）。 */
static HGLOBAL wm_dsrc_make_hdrop(const unsigned char *body, int n) {
  int used = 0; // 已写进 wm_dsrc_list 的 WCHAR 数（不含最后的第二空）
  int i = 0;
  while (i < n) {
    int start = i;
    while (i < n && body[i] != '\n') {
      i++;
    }
    int seg = i - start;
    i++; // 跳过分隔符
    if (seg <= 0) {
      continue;
    }
    int wlen = MultiByteToWideChar(CP_UTF8, 0, (const char *)body + start, seg,
                                   NULL, 0);
    if (wlen <= 0 || wlen >= WM_DS_ONE_MAX) {
      return NULL;
    }
    if (MultiByteToWideChar(CP_UTF8, 0, (const char *)body + start, seg,
                            wm_dsrc_one, WM_DS_ONE_MAX - 1) != wlen) {
      return NULL;
    }
    wm_dsrc_one[wlen] = L'\0';
    // 绝对化：**输出必须用另一块缓冲**——GetFullPathNameW 就地写回同一块会把
    // 还没读完的输入覆盖掉（实测把「rel\乙.txt」写成「<cwd>\<截断的 cwd>」这种
    // 拼接串，对方程序拿到的是垃圾位置）。解析不动就原样给，不吞掉这条路径。
    DWORD full = GetFullPathNameW(wm_dsrc_one, WM_DS_ONE_MAX, wm_dsrc_abs, NULL);
    const WCHAR *out_path = full > 0 && full < WM_DS_ONE_MAX ? wm_dsrc_abs : wm_dsrc_one;
    DWORD attr = GetFileAttributesW(out_path);
    wm_dnd_log("src hdrop path=%ls resolved=%d exists=%d", out_path,
               (full > 0 && full < WM_DS_ONE_MAX) ? 1 : 0,
               attr != INVALID_FILE_ATTRIBUTES ? 1 : 0);
    if (attr == INVALID_FILE_ATTRIBUTES) {
      // 不存在的路径是「死条目」：资源管理器拒收整趟拖拽。跳过它；全跳完时
      // used==0 走下面的 NULL，拖出失败、组件层回落应用内会话。
      continue;
    }
    int out = lstrlenW(out_path);
    if (used + out + 1 > WM_DS_LIST_MAX - 1) {
      return NULL; // 装不下：整条放弃，不给半截表
    }
    memcpy(wm_dsrc_list + used, out_path, (size_t)(out + 1) * sizeof(WCHAR));
    used += out + 1;
  }
  if (used == 0) {
    return NULL;
  }
  size_t bytes = sizeof(DROPFILES) + (size_t)(used + 1) * sizeof(WCHAR);
  HGLOBAL g = GlobalAlloc(GMEM_MOVEABLE | GMEM_ZEROINIT, bytes);
  if (g == NULL) {
    return NULL;
  }
  unsigned char *p = (unsigned char *)GlobalLock(g);
  if (p == NULL) {
    GlobalFree(g);
    return NULL;
  }
  DROPFILES *hdr = (DROPFILES *)p;
  hdr->pFiles = (DWORD)sizeof(DROPFILES);
  hdr->pt.x = 0;
  hdr->pt.y = 0;
  hdr->fNC = FALSE;
  hdr->fWide = TRUE;
  memcpy(p + sizeof(DROPFILES), wm_dsrc_list, (size_t)used * sizeof(WCHAR));
  // 最后一格已由 GMEM_ZEROINIT 留空 → 整表以双 L'\0' 收尾
  GlobalUnlock(g);
  return g;
}

/* 按线形状填好数据对象（越界种类给 0）。拆出来是为了探针能在不真起拖的情况
 * 下验这只对象——SHDoDragDrop 要真人按下鼠标键才走得动。 */
static int wm_dsrc_fill(int kind, const unsigned char *body, int n) {
  wm_dsrc_release_buffers();
  if (body == NULL || n <= 0) {
    return 0;
  }
  if (wm_dsrc_cf_dropeff == 0) {
    wm_dsrc_cf_dropeff =
        (CLIPFORMAT)RegisterClipboardFormatA("Preferred DropEffect");
  }
  if (kind == WM_DND_KIND_TEXT) {
    if (wm_dsrc_cf_plain == 0) {
      wm_dsrc_cf_plain = (CLIPFORMAT)RegisterClipboardFormatA("text/plain");
    }
    if (wm_dsrc_cf_plain_u8 == 0) {
      wm_dsrc_cf_plain_u8 =
          (CLIPFORMAT)RegisterClipboardFormatA("text/plain;charset=utf-8");
    }
    if (wm_dsrc_cf_rtf == 0) {
      wm_dsrc_cf_rtf =
          (CLIPFORMAT)RegisterClipboardFormatA("Rich Text Format");
    }
    wm_dsrc.text = wm_dsrc_make_text(body, n);
    wm_dsrc.text_a = wm_dsrc_make_ansi(body, n);
    wm_dsrc.text_u8 = wm_dsrc_make_utf8(body, n);
    wm_dsrc.rtf = wm_dsrc_make_rtf(body, n);
    wm_dsrc.cf = (CLIPFORMAT)CF_UNICODETEXT;
    wm_dnd_log("src text n=%d unicode=%d ansi=%d utf8=%d rtf=%d "
               "fmts=%u/%u/%u/%u",
               n, wm_dsrc.text != NULL, wm_dsrc.text_a != NULL,
               wm_dsrc.text_u8 != NULL, wm_dsrc.rtf != NULL,
               (unsigned)wm_dsrc_cf_plain, (unsigned)wm_dsrc_cf_plain_u8,
               (unsigned)wm_dsrc_cf_rtf, (unsigned)wm_dsrc_cf_dropeff);
    return wm_dsrc.text != NULL ? 1 : 0;
  }
  if (kind == WM_DND_KIND_PATHS) {
    wm_dsrc.hdrop = wm_dsrc_make_hdrop(body, n);
    wm_dsrc.cf = (CLIPFORMAT)CF_HDROP;
    return wm_dsrc.hdrop != NULL ? 1 : 0;
  }
  return 0;
}

/* 起一趟系统级拖出：payload 是线形状，allowed 是 DROPEFFECT_* 掩码（1/2/4 的
 * 组合），out_effect 收最终效果（取消给 0）。返回 1 = OLE 走完了这趟（不论
 * 成交与否）、0 = 没走成（越界/种类没有系统级形态/OLE 没起来/调用失败）。
 * **阻塞**直到松手或取消。 */
int wm_dragdnd_send(int64_t id, const char *payload, int len, int allowed,
                    int32_t *out_effect) {
  if (out_effect != NULL) {
    *out_effect = 0;
  }
  if (out_effect == NULL || id <= 0 || id >= WM_MAX_WINDOWS || payload == NULL ||
      len < 4) {
    return 0;
  }
  WmWindow *w = &wm_windows[(int)id];
  if (w->hwnd == NULL || !wm_dnd_ole_init()) {
    return 0;
  }
  int kind = (int)((unsigned char)payload[0] |
                   ((unsigned char)payload[1] << 8) |
                   ((unsigned char)payload[2] << 16) |
                   ((unsigned char)payload[3] << 24));
  if (!wm_dsrc_fill(kind, (const unsigned char *)payload + 4, len - 4)) {
    return 0;
  }
  // 明确告诉落点这趟的意图（与 allowed 同一档；默认复制）
  wm_dsrc_make_dropeff((DWORD)allowed);
  wm_dsrc.iface.lpVtbl = &wm_dragsource_vtbl;
  DWORD effect = 0;
  wm_dnd_log("src send kind=%d allowed=%d cf=%u", kind, allowed,
             (unsigned)wm_dsrc.cf);
  HRESULT hr = SHDoDragDrop(w->hwnd, &wm_dsrc.iface, NULL, (DWORD)allowed,
                             &effect);
  wm_dnd_log("src send done hr=0x%lx effect=%lu", (unsigned long)hr,
             (unsigned long)effect);
  wm_dsrc_release_buffers();
  if (hr != S_OK && hr != DRAGDROP_S_DROP && hr != DRAGDROP_S_CANCEL) {
    return 0;
  }
  *out_effect = (int)effect;
  return 1;
}

/* ---- 任务栏进度（§6.3 接缝项：任务栏进度 / dock 徽标）-----------------------
 * ITaskbarList3 的 SetProgressValue / SetProgressState：任务栏按钮上的进度条
 * 与四种状态（无进度 / 正常 / 错误 / 暂停 / 不确定）。COM 实例进程级单例——
 * 接口本身与窗口无关，目标窗口按 hwnd 区分（句柄从窗口槽拿，与其它 wm_* 同口径
 * 的越界检查：id 越界或窗口未建给 0，不崩不写）。
 * 两条口径：① Win32 无 getter，TBPF_* 状态**不可反读**（与 notify 的 kind→NIIF_*
 * 映射同款），所以只给写入口；探测只报「COM 起没起来」。② GUID 常量
 * （CLSID_TaskbarList / IID_ITaskbarList3）走 uuid.lib 链接期取符号——C 模式
 * 用不了 __uuidof（同 W14 文件对话框、W20f 图标加载两条坑）。
 * Linux / macOS 没有对位的进度语义（LauncherEntry 进度、NSDockTile 计数角标
 * 各属单平台形态），不做跨平台门面合流；本函数只在 Windows 有实体。
 * 本段只管 Windows，其余平台走同族占位（supported 恒 0）。 */
static ITaskbarList3 *wm_taskbar = NULL; // 进程级单例
static int wm_taskbar_tried = 0;         // 探测过一次就不再重试

static int wm_taskbar_ensure(void) {
  if (wm_taskbar != NULL) {
    return 1;
  }
  if (wm_taskbar_tried) {
    return 0;
  }
  wm_taskbar_tried = 1;
  // 已被别的模式初始化过（RPC_E_CHANGED_MODE）不算失败：退回默认再试一次。
  // S_FALSE（本线程已初始化过）同样当成功——进程级单例，反复 CoInitialize
  // 没有副作用，退出时不 Uninitialize（COM 对象随进程收尾）。
  HRESULT hr = CoInitializeEx(NULL, COINIT_APARTMENTTHREADED);
  if (hr == RPC_E_CHANGED_MODE) {
    hr = CoInitialize(NULL);
  }
  if (FAILED(hr)) {
    return 0;
  }
  ITaskbarList3 *ptl = NULL;
  hr = CoCreateInstance(&CLSID_TaskbarList, NULL, CLSCTX_INPROC_SERVER,
                        &IID_ITaskbarList3, (void **)&ptl);
  if (FAILED(hr) || ptl == NULL) {
    return 0;
  }
  if (FAILED(ptl->lpVtbl->HrInit(ptl))) {
    ptl->lpVtbl->Release(ptl);
    return 0;
  }
  wm_taskbar = ptl;
  return 1;
}

int wm_taskbar_supported(void) { return wm_taskbar_ensure(); }

int wm_taskbar_set_progress(int64_t id, int64_t value, int64_t total) {
  if (!wm_taskbar_ensure()) {
    return 0;
  }
  if (id <= 0 || id >= WM_MAX_WINDOWS) {
    return 0;
  }
  HWND h = wm_windows[id].hwnd;
  if (h == NULL) {
    return 0;
  }
  return SUCCEEDED(wm_taskbar->lpVtbl->SetProgressValue(
             wm_taskbar, h, (ULONGLONG)value, (ULONGLONG)total))
             ? 1
             : 0;
}

int wm_taskbar_set_state(int64_t id, int state) {
  if (!wm_taskbar_ensure()) {
    return 0;
  }
  if (id <= 0 || id >= WM_MAX_WINDOWS) {
    return 0;
  }
  HWND h = wm_windows[id].hwnd;
  if (h == NULL) {
    return 0;
  }
  TBPFLAG flag;
  switch (state) {
    case 0:
      flag = TBPF_NOPROGRESS;
      break;
    case 1:
      flag = TBPF_NORMAL;
      break;
    case 2:
      flag = TBPF_ERROR;
      break;
    case 3:
      flag = TBPF_PAUSED;
      break;
    case 4:
      flag = TBPF_INDETERMINATE;
      break;
    default:
      return 0;
  }
  return SUCCEEDED(
             wm_taskbar->lpVtbl->SetProgressState(wm_taskbar, h, flag))
             ? 1
             : 0;
}

// ---- IME（W6 线实装 ImmAssociateContext / WM_IME_*，当前为占位：缓冲恒空，
// MoonBit 侧 pump_ime 读到空即无 preedit/commit，行为与非 Linux 占位一致）----

// legacy IMM32 没有 surrounding-text 接口（那是 TSF 的），这条空操作：
// Windows 的 IME 从自身组合状态取上下文；GTK 侧喂已提交文本是为了让
// IM context 推断上下文，两平台语义在此分叉（记档）。
void wm_im_set_surrounding(int64_t id, const char *text, int caret) {
  (void)id;
  (void)text;
  (void)caret;
}

void wm_im_set_cursor(int64_t id, int x, int y, int w, int h) {
  if (id <= 0 || id >= WM_MAX_WINDOWS) {
    return;
  }
  WmWindow *wm = &wm_windows[id];
  if (wm->hwnd == NULL) {
    return;
  }
  // 入参逻辑单位，折成客户区物理像素存槽（ImmSetCompositionWindow 吃物理）
  wm->im_cx = wm_physical_of(wm->hwnd, x);
  wm->im_cy = wm_physical_of(wm->hwnd, y);
  wm->im_cw = wm_physical_of(wm->hwnd, w);
  wm->im_ch = wm_physical_of(wm->hwnd, h);
  wm->im_cursor_set = 1;
  wm_im_apply_cursor(wm);
}

// 输入法焦点门（GTK 侧的 ibus 教训）：本分支键盘直接走消息泵、IMM 不过滤
// 普通按键，无此问题——空桩保链接。
void wm_im_set_active(int64_t id, int on) {
  (void)id;
  (void)on;
}

// 逻辑焦点切换时清输入法侧未完成的组合串：不清的话前一个框攒下的拼音会在
// 后一个框拿到焦点后 commit 进去（GTK 侧同一条教训）；本侧缓存一并清。
void wm_im_reset(int64_t id) {
  if (id <= 0 || id >= WM_MAX_WINDOWS) {
    return;
  }
  WmWindow *wm = &wm_windows[id];
  if (wm->hwnd != NULL) {
    HIMC himc = ImmGetContext(wm->hwnd);
    if (himc != NULL) {
      ImmNotifyIME(himc, NI_COMPOSITIONSTR, CPS_CANCEL, 0);
      ImmReleaseContext(wm->hwnd, himc);
    }
  }
  wm->preedit_active = 0;
  wm->preedit_len = 0;
  wm->preedit[0] = '\0';
  wm->preedit_caret = 0;
}

// 取一条已提交文本：返回字节数并把内容留在原处供逐字节读，
// 读完必须调 wm_im_commit_done 清零
int wm_im_commit_len(int64_t id) {
  if (id <= 0 || id >= WM_MAX_WINDOWS) {
    return 0;
  }
  return wm_windows[id].commit_len;
}
int wm_im_commit_byte(int64_t id, int index) {
  if (id <= 0 || id >= WM_MAX_WINDOWS) {
    return 0;
  }
  WmWindow *w = &wm_windows[id];
  if (index < 0 || index >= w->commit_len) {
    return 0;
  }
  return (int)(unsigned char)w->commit[index];
}
void wm_im_commit_done(int64_t id) {
  if (id <= 0 || id >= WM_MAX_WINDOWS) {
    return;
  }
  wm_windows[id].commit_len = 0;
  wm_windows[id].commit[0] = '\0';
}
// preedit（组合串）状态：仅供自绘显示，绝不计入文本状态
int wm_im_preedit_len(int64_t id) {
  if (id <= 0 || id >= WM_MAX_WINDOWS) {
    return 0;
  }
  return wm_windows[id].preedit_len;
}
int wm_im_preedit_byte(int64_t id, int index) {
  if (id <= 0 || id >= WM_MAX_WINDOWS) {
    return 0;
  }
  WmWindow *w = &wm_windows[id];
  if (index < 0 || index >= w->preedit_len) {
    return 0;
  }
  return (int)(unsigned char)w->preedit[index];
}
int wm_im_preedit_caret(int64_t id) {
  if (id <= 0 || id >= WM_MAX_WINDOWS) {
    return 0;
  }
  return wm_windows[id].preedit_caret;
}
int wm_im_preedit_active(int64_t id) {
  if (id <= 0 || id >= WM_MAX_WINDOWS) {
    return 0;
  }
  return wm_windows[id].preedit_active;
}

void wm_wakeup(void) {
  if (wm_waker != NULL) {
    PostMessageW(wm_waker, WM_APP + 1, 0, 0);
  }
}

/* ---- 全局快捷键（W20b）实装在下方：表声明在文件头（pump 要用），这里只放
 * 注册/注销/抽取三个入口。 */
/* 本平台是否支持全局快捷键：Win32 的 RegisterHotKey 恒在，回 1。 */
int wm_hotkey_supported(void) { return 1; }
/* 注册全局快捷键：mods 用内核 MOD_* 位（1 shift/2 ctrl/4 alt/8 meta），
 * vk 是 Win32 虚拟键码。返回 id（>=1）或 0 失败（组合键被系统/别的程序占用、
 * 或表满）。RegisterHotKey 用 NULL hwnd = 线程队列。 */
int wm_hotkey_register(int mods, int vk, int keysym) {
  (void)keysym; // X11 口径，本分支不用
  int slot = -1;
  for (int i = 1; i < WM_MAX_HOTKEYS; i++) {
    if (!wm_hotkeys[i]) {
      slot = i;
      break;
    }
  }
  if (slot < 0) {
    return 0;
  }
  UINT m = 0;
  if (mods & 1) {
    m |= MOD_SHIFT;
  }
  if (mods & 2) {
    m |= MOD_CONTROL;
  }
  if (mods & 4) {
    m |= MOD_ALT;
  }
  if (mods & 8) {
    m |= MOD_WIN;
  }
  // 无修饰键的裸键 RegisterHotKey 会失败（系统拒绝），显式判掉给调用方
  if (m == 0) {
    return 0;
  }
  if (!RegisterHotKey(NULL, slot, m | MOD_NOREPEAT, (UINT)vk)) {
    return 0;
  }
  wm_hotkeys[slot] = 1;
  wm_hotkey_fired[slot] = 0;
  return slot;
}

/* 注销：幂等。 */
void wm_hotkey_unregister(int id) {
  if (id <= 0 || id >= WM_MAX_HOTKEYS || !wm_hotkeys[id]) {
    return;
  }
  UnregisterHotKey(NULL, id);
  wm_hotkeys[id] = 0;
  wm_hotkey_fired[id] = 0;
}

/* 取一个已触发的热键 id（无则 0）。每注册一个 WM_HOTKEY 只置位一次。 */
int wm_hotkey_poll(void) {
  if (wm_hotkey_fired_count < 1) {
    return 0;
  }
  for (int i = 1; i < WM_MAX_HOTKEYS; i++) {
    if (wm_hotkey_fired[i]) {
      wm_hotkey_fired[i] = 0;
      wm_hotkey_fired_count--;
      return i;
    }
  }
  return 0;
}

/* UTF-8 → UTF-16（W 系 API 用）；失败/空给 NULL，调用方自己兜空白串。 */
static WCHAR *wm_utf8_to_wide(const char *s) {
  if (s == NULL) {
    return NULL;
  }
  int n = MultiByteToWideChar(CP_UTF8, 0, s, -1, NULL, 0);
  if (n <= 0) {
    return NULL;
  }
  WCHAR *w = (WCHAR *)malloc((size_t)n * sizeof(WCHAR));
  if (w == NULL) {
    return NULL;
  }
  MultiByteToWideChar(CP_UTF8, 0, s, -1, w, n);
  return w;
}

/* ---- 原生菜单（W20a）实装 -------------------------------------------------
 * 逐节点 FFI：MoonBit 侧持「菜单句柄」（本表下标），按模型树自顶向下建。
 *  - wm_menu_bar_new()            建菜单条 → 返回句柄
 *  - wm_menu_new_sub(parent,title) 在 parent 下加子菜单 → 返回子菜单句柄
 *  - wm_menu_add_item(parent,label,kind,role,acc,checked) 加项 → 返回命令 id（0=分隔线）
 * 命令 id 由本侧递增分配、回填给 MoonBit（模型侧 MenuItem.native_id）；点击经
 * WM_COMMAND → 队列 → wm_menu_poll 取回，MoonBit 用 native_id 找回调。
 * 挂窗用 wm_menu_apply(window_id, menu_handle)。 */
int wm_menu_bar_new(void) {
  int slot = -1;
  for (int i = 1; i < WM_MAX_MENUS; i++) {
    if (wm_menus[i] == NULL) {
      slot = i;
      break;
    }
  }
  if (slot < 0) {
    return 0;
  }
  HMENU h = CreateMenu();
  if (h == NULL) {
    return 0;
  }
  wm_menus[slot] = h;
  return slot;
}

/* 建一个弹出菜单根（W20c 托盘右键菜单用；与菜单条同表、同句柄口径）。
 * 与 wm_menu_bar_new 的唯一差别是 CreatePopupMenu 而非 CreateMenu。 */
int wm_menu_popup_new(void) {
  int slot = -1;
  for (int i = 1; i < WM_MAX_MENUS; i++) {
    if (wm_menus[i] == NULL) {
      slot = i;
      break;
    }
  }
  if (slot < 0) {
    return 0;
  }
  HMENU h = CreatePopupMenu();
  if (h == NULL) {
    return 0;
  }
  wm_menus[slot] = h;
  return slot;
}

/* 在父菜单下加子菜单；返回子菜单句柄（0=失败）。 */
int wm_menu_new_sub(int parent, const char *title) {
  if (parent <= 0 || parent >= WM_MAX_MENUS || wm_menus[parent] == NULL) {
    return 0;
  }
  int slot = -1;
  for (int i = 1; i < WM_MAX_MENUS; i++) {
    if (wm_menus[i] == NULL) {
      slot = i;
      break;
    }
  }
  if (slot < 0) {
    return 0;
  }
  HMENU sub = CreatePopupMenu();
  if (sub == NULL) {
    return 0;
  }
  WCHAR *w = wm_utf8_to_wide(title);
  UINT f = MF_POPUP | MF_STRING;
  if (!AppendMenuW(wm_menus[parent], f, (UINT_PTR)sub,
                   w != NULL ? w : L"")) {
    DestroyMenu(sub);
    free(w);
    return 0;
  }
  free(w);
  wm_menus[slot] = sub;
  return slot;
}

/* 在父菜单下加一项。kind: 0 command / 1 check / 2 radio / 3 separator。
 * role: -1 non-role（Win32 无 role，忽略）；acc 是加速键描述串（"" 或无）。
 * checked: check/radio 初值。返回命令 id（>=1000）；分隔线返回 0。 */
int wm_menu_add_item(int parent, const char *label, int kind, int role,
                     const char *acc, int checked) {
  if (parent <= 0 || parent >= WM_MAX_MENUS || wm_menus[parent] == NULL) {
    return 0;
  }
  (void)role; // Win32 无 role 概念：角色项按普通项建，行为由 MoonBit 回调给
  if (kind == 3) {
    AppendMenuW(wm_menus[parent], MF_SEPARATOR, 0, NULL);
    return 0;
  }
  // 先算出待分配的 id，但**成功挂上后才推进游标**：AppendMenuW 有单菜单项数
  // 上限（实测本机 ~1168，见 menu_backend_probe.c），失败还吃 id 会让配额提前
  // 耗尽并与其他菜单的在用 id 相撞。
  int cmd = wm_menu_cmd_next;
  UINT f = MF_STRING;
  if (kind == 1) { // check
    if (checked) {
      f |= MF_CHECKED;
    }
  } else if (kind == 2) { // radio
    if (checked) {
      f |= MF_CHECKED;
    }
  }
  // 标签 + 可选「\t加速键提示」：AppendMenuW 把 '\t' 后的部分右对齐显示
  WCHAR item_label[256];
  item_label[0] = L'\0';
  WCHAR *w = wm_utf8_to_wide(label);
  if (w != NULL) {
    wcsncpy(item_label, w, 200);
    item_label[200] = L'\0';
    free(w);
  }
  if (acc != NULL && acc[0] != '\0' && item_label[0] != L'\0') {
    // 直接当提示串（Win32 上真正生效的加速键表将来另行 RegisterAccelerator）
    size_t cur = wcslen(item_label);
    if (cur < 240) {
      item_label[cur] = L'\t';
      item_label[cur + 1] = L'\0';
      WCHAR *wa = wm_utf8_to_wide(acc);
      if (wa != NULL) {
        wcsncat(item_label, wa, 240 - (int)cur - 1);
        free(wa);
      }
    }
  }
  if (!AppendMenuW(wm_menus[parent], f, (UINT_PTR)cmd, item_label)) {
    return 0;
  }
  // 挂载成功，推进 id 游标；到池尾归位到 BASE（池大小 2048 > 单菜单上限，
  // 故单个菜单不可能自相撞 id）。
  wm_menu_cmd_next = cmd + 1;
  if (wm_menu_cmd_next >= WM_MENU_CMD_BASE + WM_MENU_CMD_MAX) {
    wm_menu_cmd_next = WM_MENU_CMD_BASE;
  }
  return cmd;
}

/* 把菜单条挂到窗口（SetMenu + DrawMenuBar）；bar=0 表示拆掉当前菜单。 */
void wm_menu_apply(int64_t id, int bar) {
  if (id <= 0 || id >= WM_MAX_WINDOWS) {
    return;
  }
  WmWindow *w = &wm_windows[id];
  if (w->hwnd == NULL) {
    return;
  }
  HMENU h = (bar > 0 && bar < WM_MAX_MENUS) ? wm_menus[bar] : NULL;
  SetMenu(w->hwnd, h);
  DrawMenuBar(w->hwnd);
}

/* 抽一个菜单命令 id（无则 0）。入队在 WM_COMMAND 里做。 */
int wm_menu_poll(void) {
  if (wm_menu_fired_count < 1) {
    return 0;
  }
  int cmd = wm_menu_fired[wm_menu_fired_head];
  wm_menu_fired_head = (wm_menu_fired_head + 1) % 64;
  wm_menu_fired_count--;
  return cmd;
}

/* ---- 图标加载（W20f）-----------------------------------------------------
 * 托盘 / 窗口 / 菜单三处的共同前置：把「磁盘图标文件」或「已在内存的像素」变成
 * 一个 HICON。三种入口覆盖三来源：
 *  - wm_icon_load_file(path, size) —— 按扩展名分派：`.ico`/`.bmp` 走
 *    `LoadImageW(LR_LOADFROMFILE)`（Win32 原生图标格式，不必解码），其余
 *    （PNG/JPEG/GIF…）读文件字节走 WIC；size>0 按该边长加载。
 *  - wm_icon_from_png(bytes, len) —— WIC 从**内存**解码 PNG/JPEG/GIF/BMP 到
 *    32bpp BGRA（PNG 没有原生 Win32 入口，只能走 WIC）。
 *  - wm_icon_from_bgra(px, w, h) —— 已是 BGRA（预乘）的像素直接建 icon；`yue/render`
 *    的 Bitmap 正是这个口径（小端 B,G,R,A 预乘），CreateIconIndirect 需要预乘
 *    alpha，两者天然对齐、逐字节直拷。
 * 句柄用进程级表下标（1 起，0 = 失败），与窗口/菜单同制；wm_icon_free 释放
 * HICON 与自建的位图，未释放的随进程退出由系统回收。
 * 表要在 wm_wndproc（WM_SETICON 用）/托盘批之前声明。 */
#define WM_MAX_ICONS 32
typedef struct {
  HICON hicon;
  HBITMAP color; // 自建的 32bpp 位图（LoadImageW 路径为 NULL，由 HICON 自持）
  HBITMAP mask;
} WmIcon;
static WmIcon wm_icons[WM_MAX_ICONS];

/* 前置声明：wm_icon_load_file 的 WIC 回退路径要调它（定义在其后）。 */
int wm_icon_from_png(const unsigned char *data, int len);

static int wm_icon_slot(void) {
  for (int i = 1; i < WM_MAX_ICONS; i++) {
    if (wm_icons[i].hicon == NULL) {
      return i;
    }
  }
  return 0;
}

/* 取槽里的真 HICON（越界/空槽给 NULL）。窗口增强（W20e）的 set_icon 也走它。 */
static HICON wm_icon_get(int slot) {
  if (slot <= 0 || slot >= WM_MAX_ICONS) {
    return NULL;
  }
  return wm_icons[slot].hicon;
}

static int wm_icon_store(HICON ic, HBITMAP color, HBITMAP mask) {
  if (ic == NULL) {
    return 0;
  }
  int slot = wm_icon_slot();
  if (slot == 0) {
    return 0; // 表满：不销毁，交调用方决定（此处调用方会自清）
  }
  wm_icons[slot].hicon = ic;
  wm_icons[slot].color = color;
  wm_icons[slot].mask = mask;
  return slot;
}

/* 32bpp BGRA（自顶向下）→ HICON。mask 用全 0 单色位图；CreateIconIndirect 在
 * 32bpp 颜色位图上认 alpha 通道做混合，故像素必须是**预乘** alpha（与 Bitmap 同）。 */
int wm_icon_from_bgra(const unsigned char *px, int w, int h) {
  if (px == NULL || w <= 0 || h <= 0) {
    return 0;
  }
  BITMAPV5HEADER bi;
  memset(&bi, 0, sizeof(bi));
  bi.bV5Size = sizeof(bi);
  bi.bV5Width = w;
  bi.bV5Height = -h; // 负高 = 自顶向下，与 Bitmap 行序一致
  bi.bV5Planes = 1;
  bi.bV5BitCount = 32;
  bi.bV5Compression = BI_BITFIELDS;
  bi.bV5RedMask = 0x00FF0000u;
  bi.bV5GreenMask = 0x0000FF00u;
  bi.bV5BlueMask = 0x000000FFu;
  bi.bV5AlphaMask = 0xFF000000u;
  HDC hdc = GetDC(NULL);
  void *bits = NULL;
  HBITMAP color =
      CreateDIBSection(hdc, (BITMAPINFO *)&bi, DIB_RGB_COLORS, &bits, NULL, 0);
  ReleaseDC(NULL, hdc);
  if (color == NULL || bits == NULL) {
    if (color != NULL) {
      DeleteObject(color);
    }
    return 0;
  }
  memcpy(bits, px, (size_t)w * (size_t)h * 4u);
  HBITMAP mask = CreateBitmap(w, h, 1, 1, NULL);
  ICONINFO ii;
  memset(&ii, 0, sizeof(ii));
  ii.fIcon = TRUE;
  ii.hbmColor = color;
  ii.hbmMask = mask;
  HICON ic = CreateIconIndirect(&ii);
  if (ic == NULL) {
    DeleteObject(color);
    if (mask != NULL) {
      DeleteObject(mask);
    }
    return 0;
  }
  int slot = wm_icon_store(ic, color, mask);
  if (slot == 0) {
    DestroyIcon(ic);
    DeleteObject(color);
    if (mask != NULL) {
      DeleteObject(mask);
    }
  }
  return slot;
}

/* 把整个文件读进 malloc 缓冲（returned 长度经 out_len）。读不到给 NULL。 */
static unsigned char *wm_read_file_all(const char *path, int *out_len) {
  FILE *f = fopen(path, "rb");
  if (f == NULL) {
    return NULL;
  }
  if (fseek(f, 0, SEEK_END) != 0) {
    fclose(f);
    return NULL;
  }
  long n = ftell(f);
  if (n <= 0 || n > (long)(64 * 1024 * 1024)) { // 64MB 上限防呆
    fclose(f);
    return NULL;
  }
  rewind(f);
  unsigned char *buf = (unsigned char *)malloc((size_t)n);
  if (buf == NULL) {
    fclose(f);
    return NULL;
  }
  size_t got = fread(buf, 1, (size_t)n, f);
  fclose(f);
  if (got != (size_t)n) {
    free(buf);
    return NULL;
  }
  *out_len = (int)n;
  return buf;
}

/* 路径扩展名是否为 ico/bmp（Win32 原生可加载的图标格式）。 */
static int wm_path_is_native_icon(const char *path) {
  const char *dot = strrchr(path, '.');
  if (dot == NULL) {
    return 0;
  }
  char ext[8];
  size_t n = strlen(dot + 1);
  if (n >= sizeof(ext)) {
    return 0;
  }
  for (size_t i = 0; i < n; i++) {
    char c = dot[1 + i];
    if (c >= 'A' && c <= 'Z') {
      c = (char)(c - 'A' + 'a');
    }
    ext[i] = c;
  }
  ext[n] = '\0';
  return strcmp(ext, "ico") == 0 || strcmp(ext, "bmp") == 0;
}

/* 磁盘图标：`.ico`/`.bmp` 走 LoadImageW（原生、最准）；其余（PNG/JPEG/GIF…）
 * 读文件字节走 WIC 解码。两条都失败给 0。size<=0 用系统默认大小。 */
int wm_icon_load_file(const char *path, int size) {
  if (path == NULL || path[0] == '\0') {
    return 0;
  }
  if (wm_path_is_native_icon(path)) {
    WCHAR *wp = wm_utf8_to_wide(path);
    if (wp != NULL) {
      UINT flags = LR_LOADFROMFILE;
      if (size <= 0) {
        flags |= LR_DEFAULTSIZE;
      }
      HICON ic =
          (HICON)LoadImageW(NULL, wp, IMAGE_ICON, size, size, flags);
      free(wp);
      if (ic != NULL) {
        int slot = wm_icon_store(ic, NULL, NULL);
        if (slot == 0) {
          DestroyIcon(ic);
        }
        return slot;
      }
    }
    // 落到 WIC 再试（例如把 PNG 命名成 .bmp 的怪文件）
  }
  int len = 0;
  unsigned char *buf = wm_read_file_all(path, &len);
  if (buf == NULL) {
    return 0;
  }
  int slot = wm_icon_from_png(buf, len);
  free(buf);
  return slot;
}

/* WIC 从内存解码 PNG/JPEG/GIF/BMP → 32bpp BGRA → HICON。COM 已初始化则复用
 * （RPC_E_CHANGED_MODE 说明别的套间先初始化过，WIC 仍可用）。 */
int wm_icon_from_png(const unsigned char *data, int len) {
  if (data == NULL || len <= 0) {
    return 0;
  }
  HRESULT hr = CoInitializeEx(NULL, COINIT_APARTMENTTHREADED);
  if (FAILED(hr) && hr != RPC_E_CHANGED_MODE) {
    return 0;
  }
  IWICImagingFactory *factory = NULL;
  IWICStream *stream = NULL;
  IWICBitmapDecoder *decoder = NULL;
  IWICBitmapFrameDecode *frame = NULL;
  IWICFormatConverter *conv = NULL;
  int slot = 0;
  unsigned char *px = NULL;
  // 用 CLSID_WICImagingFactory1（Vista 起的 WIC 工厂）：头文件在
  // _WIN32_WINNT>=0x0602 时把 CLSID_WICImagingFactory 宏别名到 Win8 才有的
  // Factory2，显式取 1 号可兼容旧系统（vtable 前缀一致，IID 仍用 v1）。
  hr = CoCreateInstance(&CLSID_WICImagingFactory1, NULL, CLSCTX_INPROC_SERVER,
                        &IID_IWICImagingFactory, (void **)&factory);
  if (SUCCEEDED(hr)) {
    hr = factory->lpVtbl->CreateStream(factory, &stream);
  }
  if (SUCCEEDED(hr)) {
    hr = stream->lpVtbl->InitializeFromMemory(stream, (BYTE *)data, (DWORD)len);
  }
  if (SUCCEEDED(hr)) {
    hr = factory->lpVtbl->CreateDecoderFromStream(
        factory, (IStream *)stream, NULL, WICDecodeMetadataCacheOnDemand,
        &decoder);
  }
  if (SUCCEEDED(hr)) {
    hr = decoder->lpVtbl->GetFrame(decoder, 0, &frame);
  }
  if (SUCCEEDED(hr)) {
    hr = factory->lpVtbl->CreateFormatConverter(factory, &conv);
  }
  if (SUCCEEDED(hr)) {
    hr = conv->lpVtbl->Initialize(
        conv, (IWICBitmapSource *)frame, &GUID_WICPixelFormat32bppBGRA,
        WICBitmapDitherTypeNone, NULL, 0.0, WICBitmapPaletteTypeCustom);
  }
  if (SUCCEEDED(hr)) {
    UINT w = 0, h = 0;
    hr = conv->lpVtbl->GetSize(conv, &w, &h);
    if (SUCCEEDED(hr) && w > 0 && h > 0) {
      UINT stride = w * 4u;
      px = (unsigned char *)malloc((size_t)stride * h);
      if (px != NULL) {
        hr = conv->lpVtbl->CopyPixels(conv, NULL, stride, stride * h, px);
        if (SUCCEEDED(hr)) {
          slot = wm_icon_from_bgra(px, (int)w, (int)h);
        }
      } else {
        hr = E_OUTOFMEMORY;
      }
    }
  }
  if (px != NULL) {
    free(px);
  }
  if (conv != NULL) {
    conv->lpVtbl->Release(conv);
  }
  if (frame != NULL) {
    frame->lpVtbl->Release(frame);
  }
  if (decoder != NULL) {
    decoder->lpVtbl->Release(decoder);
  }
  if (stream != NULL) {
    stream->lpVtbl->Release(stream);
  }
  if (factory != NULL) {
    factory->lpVtbl->Release(factory);
  }
  return slot;
}

/* 释放一个图标句柄（幂等）。 */
void wm_icon_free(int slot) {
  if (slot <= 0 || slot >= WM_MAX_ICONS) {
    return;
  }
  if (wm_icons[slot].hicon != NULL) {
    DestroyIcon(wm_icons[slot].hicon);
  }
  if (wm_icons[slot].color != NULL) {
    DeleteObject(wm_icons[slot].color);
  }
  if (wm_icons[slot].mask != NULL) {
    DeleteObject(wm_icons[slot].mask);
  }
  memset(&wm_icons[slot], 0, sizeof(wm_icons[slot]));
}

/* 当前存活图标数（探针/测试用）。 */
int wm_icon_alive(void) {
  int n = 0;
  for (int i = 1; i < WM_MAX_ICONS; i++) {
    if (wm_icons[i].hicon != NULL) {
      n++;
    }
  }
  return n;
}

/* 建图层档位探针：真实现回 1，桩回 0（MoonBit 测试据此跳过）。 */
int wm_icon_backend(void) {
  return 1;
}

/* 取槽里的真 HICON（探针反读用；越界/空槽给 NULL）。 */
void *wm_icon_handle(int slot) {
  return (void *)wm_icon_get(slot);
}

/* ---- 原生消息框（W20d）---------------------------------------------------
 * MessageBoxW 一次调用就把框显示并**模态阻塞**到用户点按钮，返回按钮编号——
 * 没有回调、没有窗口槽，是最适合「阻塞式 FFI」的一条（与热键那种「寄存器 +
 * 泵里抽」不同）。uType 的四段位组合由 MoonBit 侧纯函数算好传进来（见
 * yue/win/message_box.mbt），这里只做宽串转换与调用。
 * hwnd 传 NULL：消息框为进程级（不隶属某窗口）；
 * show_for_window 的挂窗形态留待需要时补（传具体 HWND）。
 * 文本是 UTF-8 Bytes（#borrow），这里转 UTF-16 交给 W 系 API。 */
int wm_message_box(const char *title, const char *text, int utype) {
  WCHAR *wt = wm_utf8_to_wide(title);
  WCHAR *wx = wm_utf8_to_wide(text);
  int r = (int)MessageBoxW(NULL, wx != NULL ? wx : L"", wt != NULL ? wt : L"",
                           (UINT)utype);
  free(wt);
  free(wx);
  return r;
}

int64_t wm_now_ms(void) {
  // 高精度单调毫秒：QPC 换算（先除后乘规避大数溢出，与 wm_now_us 同源）。
  // 原用 GetTickCount64——它按系统定时器格走（默认 15.6ms），8ms 动画拍被
  // 量化成 15.6ms，弹簧位移忽大忽小（2026-11-24 真机 PROF：滚动间隔
  // p50=15.5ms、过渡页 44fps 整）。
  static LARGE_INTEGER freq = {0};
  LARGE_INTEGER c;
  if (freq.QuadPart == 0) {
    QueryPerformanceFrequency(&freq);
  }
  QueryPerformanceCounter(&c);
  return (int64_t)(c.QuadPart / freq.QuadPart) * 1000 +
         (int64_t)((c.QuadPart % freq.QuadPart) * 1000 / freq.QuadPart);
}

int64_t wm_now_us(void) {
  // 微秒单调时钟：帧账本要分辨 60/120Hz 的帧间隔，毫秒精度不够。
  // 先除后乘规避大数溢出
  static LARGE_INTEGER freq = {0};
  LARGE_INTEGER c;
  if (freq.QuadPart == 0) {
    QueryPerformanceFrequency(&freq);
  }
  QueryPerformanceCounter(&c);
  return (int64_t)(c.QuadPart / freq.QuadPart) * 1000000 +
         (int64_t)((c.QuadPart % freq.QuadPart) * 1000000 / freq.QuadPart);
}

// ---- 显示器刷新回调（帧时钟源，与 mac CVDisplayLink 同形态）：后台线程
// 阻塞在 DwmFlush（等桌面合成器下一次刷新），到点置唤醒位并 PostMessage
// 唤醒主循环；主循环 vsync_take 消费后统一跑帧回调。回调线程不做任何绘制。
// 有帧请求才转（wm_vsync_start/stop 由帧时钟按有无待跑回调挂/摘），暂停
// 期间线程睡在事件上，零唤醒。DwmFlush 运行期装载，不占链接面。 ----
typedef HRESULT(WINAPI * WmDwmFlushFn)(void);
static WmDwmFlushFn g_dwm_flush_fn;
static int g_dwm_flush_tried;
static HANDLE g_vsync_thread;
static HANDLE g_vsync_pause_ev; // 自动复位唤醒信号：start/stop 各 Set 一次
static volatile LONG g_vsync_run;
static volatile LONG g_vsync_pending;
static volatile int64_t g_vsync_target_us;
static volatile int g_vsync_hz; // 主显示器刷新率（wm_display_hz 维护）
static volatile int g_vsync_hz_cached;
static int g_vsync_probe; // 0 未探测 1 可用 -1 DwmFlush 装载失败

static void wm_vsync_load(void) {
  if (g_dwm_flush_tried) {
    return;
  }
  g_dwm_flush_tried = 1;
  HMODULE dwm = LoadLibraryW(L"dwmapi.dll");
  if (dwm != NULL) {
    g_dwm_flush_fn = (WmDwmFlushFn)GetProcAddress(dwm, "DwmFlush");
  }
  g_vsync_probe = g_dwm_flush_fn != NULL ? 1 : -1;
}

// 主显示器刷新率：EnumDisplaySettings 读真实值（DWM 不跑的老系统也给不出
// 刷新回调，这里只服务帧周期预算）。缓存一次——主屏刷新率运行期不常变。
int wm_display_hz(void) {
  if (!g_vsync_hz_cached) {
    g_vsync_hz_cached = 1;
    DEVMODEW dm;
    memset(&dm, 0, sizeof dm);
    dm.dmSize = sizeof dm;
    if (EnumDisplaySettingsW(NULL, ENUM_CURRENT_SETTINGS, &dm) &&
        (dm.dmFields & DM_DISPLAYFREQUENCY) && dm.dmDisplayFrequency > 1) {
      g_vsync_hz = (int)dm.dmDisplayFrequency;
    } else {
      g_vsync_hz = 60;
    }
  }
  return g_vsync_hz;
}

static DWORD WINAPI wm_vsync_thread_proc(LPVOID arg) {
  (void)arg;
  for (;;) {
    if (InterlockedCompareExchange(&g_vsync_run, 0, 0) == 0) {
      WaitForSingleObject(g_vsync_pause_ev, INFINITE); // 暂停档：零唤醒
      continue;
    }
    HRESULT hr = g_dwm_flush_fn != NULL ? g_dwm_flush_fn() : E_FAIL;
    if (hr != S_OK) {
      // DWM 不合成（远程会话/驱动限制）：退睡眠一帧，保住节奏下限
      Sleep((DWORD)(1000 / (g_vsync_hz > 1 ? g_vsync_hz : 60)));
    }
    if (InterlockedCompareExchange(&g_vsync_run, 0, 0) == 0) {
      continue;
    }
    double hz = g_vsync_hz > 1 ? (double)g_vsync_hz : 60.0;
    g_vsync_target_us = wm_now_us() + (int64_t)(1000000.0 / hz);
    InterlockedExchange(&g_vsync_pending, 1);
    wm_wakeup();
  }
  return 0;
}

int wm_vsync_supported(void) {
  if (g_vsync_probe == 0) {
    wm_vsync_load();
  }
  return g_vsync_probe > 0 ? 1 : 0;
}

int wm_vsync_start(void) {
  if (!wm_vsync_supported()) {
    return 0;
  }
  if (g_vsync_thread == NULL) {
    g_vsync_pause_ev = CreateEventW(NULL, FALSE, FALSE, NULL);
    if (g_vsync_pause_ev == NULL) {
      return 0;
    }
    g_vsync_thread =
        CreateThread(NULL, 0, wm_vsync_thread_proc, NULL, 0, NULL);
    if (g_vsync_thread == NULL) {
      CloseHandle(g_vsync_pause_ev);
      g_vsync_pause_ev = NULL;
      return 0;
    }
  }
  g_vsync_hz_cached = 0; // 重读：窗口可能在跨屏后开帧
  wm_display_hz();
  InterlockedExchange(&g_vsync_run, 1);
  SetEvent(g_vsync_pause_ev); // 唤起线程出暂停档
  return 1;
}

void wm_vsync_stop(void) {
  InterlockedExchange(&g_vsync_run, 0);
  if (g_vsync_pause_ev != NULL) {
    SetEvent(g_vsync_pause_ev); // 唤起线程进暂停档睡住
  }
}

int wm_vsync_take(void) {
  return (int)InterlockedExchange(&g_vsync_pending, 0);
}

int64_t wm_vsync_target_us(void) {
  return g_vsync_target_us;
}

/* ---- 系统深浅偏好与主色（主题跟随系统用，W13 的 Windows 读数先落这里）----
 * 深浅读 AppsUseLightTheme（0 = dark）；主色读 DWM 的 AccentColor
 * （0xAABBGGRR 口径），转 "#rrggbb"。读不到给空串，退路由 MoonBit 决定。 */
int wm_sys_color_scheme(char *out, int cap) {
  if (out == NULL || cap < 1) {
    return 0;
  }
  out[0] = '\0';
  HKEY key;
  if (RegOpenKeyExW(HKEY_CURRENT_USER,
                    L"Software\\Microsoft\\Windows\\CurrentVersion\\Themes\\Personalize",
                    0, KEY_READ, &key) != ERROR_SUCCESS) {
    return 0;
  }
  DWORD v = 0;
  DWORD size = sizeof(v);
  DWORD type = 0;
  LSTATUS r = RegQueryValueExW(key, L"AppsUseLightTheme", NULL, &type,
                               (LPBYTE)&v, &size);
  RegCloseKey(key);
  if (r != ERROR_SUCCESS || type != REG_DWORD) {
    return 0;
  }
  const char *s = v == 0 ? "dark" : "light";
  int n = (int)strlen(s);
  if (n >= cap) {
    n = cap - 1;
  }
  memcpy(out, s, (size_t)n);
  out[n] = '\0';
  return n;
}

int wm_sys_accent(char *out, int cap) {
  if (out == NULL || cap < 1) {
    return 0;
  }
  out[0] = '\0';
  HKEY key;
  if (RegOpenKeyExW(HKEY_CURRENT_USER, L"Software\\Microsoft\\Windows\\DWM",
                    0, KEY_READ, &key) != ERROR_SUCCESS) {
    return 0;
  }
  DWORD v = 0;
  DWORD size = sizeof(v);
  DWORD type = 0;
  LSTATUS r =
      RegQueryValueExW(key, L"AccentColor", NULL, &type, (LPBYTE)&v, &size);
  RegCloseKey(key);
  if (r != ERROR_SUCCESS || type != REG_DWORD || cap < 8) {
    return 0;
  }
  // 0xAABBGGRR：低三字节 B,G,R
  snprintf(out, (size_t)cap, "#%02x%02x%02x", (unsigned)(v & 0xff),
           (unsigned)((v >> 8) & 0xff), (unsigned)((v >> 16) & 0xff));
  return 7; // "#rrggbb"
}

int64_t wm_local_date(void) {
  SYSTEMTIME st;
  GetLocalTime(&st);
  return (int64_t)st.wYear * 10000 + (int64_t)st.wMonth * 100 + (int64_t)st.wDay;
}

// ---- 原生子件通道（方案 §4.7）——Windows 真实现（平台批）----
// 语义对齐 GTK 桩：surface = 一个 WS_CHILD 面板 HWND（父 = 宿主窗口），WebView2
// 等原生引擎以它为 parent；容器指针经 wm_surface_container() 交给能力层桩
// （C 之间传指针，MoonBit 只搬 int64）。矩形按窗口内容坐标给——整栈物理像素
// 口径（per-monitor v2），客户区坐标即物理像素，无需再换算。
int64_t wm_surface_new(int64_t window_id, int kind, int x, int y, int w,
                       int h) {
  if (window_id <= 0 || window_id >= WM_MAX_WINDOWS) {
    return 0;
  }
  WmWindow *win = &wm_windows[window_id];
  if (win->hwnd == NULL) {
    return 0;
  }
  int sid = 0;
  for (int i = 1; i < WM_MAX_SURFACES; i++) {
    if (wm_surfaces[i].hwnd == NULL) {
      sid = i;
      break;
    }
  }
  if (sid == 0) {
    return 0;
  }
  // 背景刷 NULL：原生引擎（WebView2）自己盖满，避免建窗到首帧之间的闪白；
  // 光标不设——页面内的手型/文本等由引擎自管，与 GTK 桩的容器同语义。
  // 入参逻辑单位，折客户区物理像素摆位（子 HWND 与父客户区同一口径）
  HWND hwnd = CreateWindowExW(
      0, L"yue_wm_surface", L"", WS_CHILD | WS_VISIBLE,
      wm_physical_of(win->hwnd, x), wm_physical_of(win->hwnd, y),
      wm_physical_of(win->hwnd, w > 1 ? w : 1),
      wm_physical_of(win->hwnd, h > 1 ? h : 1), win->hwnd,
      NULL, GetModuleHandleW(NULL), NULL);
  if (hwnd == NULL) {
    return 0;
  }
  wm_surfaces[sid].hwnd = hwnd;
  wm_surfaces[sid].window_id = window_id;
  wm_surfaces[sid].kind = kind;
  wm_surfaces[sid].x = x;
  wm_surfaces[sid].y = y;
  wm_surfaces[sid].w = w;
  wm_surfaces[sid].h = h;
  return (int64_t)sid;
}

void wm_surface_set_rect(int64_t surface_id, int x, int y, int w, int h) {
  if (surface_id <= 0 || surface_id >= WM_MAX_SURFACES) {
    return;
  }
  WmSurface *s = &wm_surfaces[surface_id];
  if (s->hwnd == NULL) {
    return;
  }
  if (s->x == x && s->y == y && s->w == w && s->h == h) {
    return; // 每帧都同步，位置没动就不重排
  }
  s->x = x;
  s->y = y;
  s->w = w;
  s->h = h;
  // 入参逻辑单位，折物理摆位
  MoveWindow(s->hwnd, wm_physical_of(s->hwnd, x), wm_physical_of(s->hwnd, y),
             wm_physical_of(s->hwnd, w > 1 ? w : 1),
             wm_physical_of(s->hwnd, h > 1 ? h : 1), TRUE);
}

void wm_surface_close(int64_t surface_id) {
  if (surface_id <= 0 || surface_id >= WM_MAX_SURFACES) {
    return;
  }
  WmSurface *s = &wm_surfaces[surface_id];
  if (s->hwnd != NULL) {
    DestroyWindow(s->hwnd);
  }
  memset(s, 0, sizeof(WmSurface));
}

// 给能力层的桩用（web 的 WebView2 桩把它转 HWND 当 parentHWND）。
void *wm_surface_container(int64_t surface_id) {
  if (surface_id <= 0 || surface_id >= WM_MAX_SURFACES) {
    return NULL;
  }
  return (void *)wm_surfaces[surface_id].hwnd;
}

// 平台原生窗口句柄（逃生口，见 Window::native_handle）：返回槽窗口的 HWND。
// 槽无效或窗口已拆返回 0。
int64_t wm_native_handle(int64_t id) {
  if (id <= 0 || id >= WM_MAX_WINDOWS) {
    return 0;
  }
  WmWindow *w = &wm_windows[id];
  if (w->hwnd == NULL) {
    return 0;
  }
  return (int64_t)(intptr_t)w->hwnd;
}

// 窗口外壳能力位（Window::shell_caps 的 C 侧，MoonBit 同序解码）：
// 1=title 2=icon 4=min_size 8=drag_rect 16=borderless 32=opacity
// 64=transparent_bg 128=layer。Win32 支全真。
int64_t wm_shell_caps(void) {
  return 511;
}

// 原生弹层窗（Win32 真实现）：无边框 + 不进任务栏/Alt+Tab + transient 到 owner
// （owned 窗恒压在 owner 之上、随其移动、owner 关闭时一并收）。此前这里是空桩，
// 弹层于是带着标题栏按初始 320x200 的普通窗上屏，就是一块白板（Windows 真机反馈）。
//
// want_focus：菜单/下拉/提示这类「键盘属于触发件」的浮层传 0——窗不激活
// （WS_EX_NOACTIVATE + SW_SHOWNA），键盘焦点全程留在 owner 窗，↑↓/回车/Esc
// 走触发件的按键处理；点外收起由宿主侧手势判定（见 overlay_pointer_prelude）。
// 对话框这类要键盘输入的浮层传 1，保持激活行为。真机症状：弹层窗抢焦点后
// 菜单键盘全灭、点触发按钮「关了再开闪一下」、Esc 无论哪端都收不到。
void wm_window_set_popup(int64_t id, int64_t owner_id, int want_focus) {
  if (id <= 0 || id >= WM_MAX_WINDOWS) {
    return;
  }
  WmWindow *w = &wm_windows[id];
  if (w->hwnd == NULL) {
    return;
  }
  SetWindowLongPtrW(w->hwnd, GWL_STYLE, (LONG_PTR)WS_POPUP);
  LONG_PTR ex = GetWindowLongW(w->hwnd, GWL_EXSTYLE) | WS_EX_TOOLWINDOW;
  if (!want_focus) {
    ex |= WS_EX_NOACTIVATE;
  }
  SetWindowLongPtrW(w->hwnd, GWL_EXSTYLE, ex);
  if (owner_id > 0 && owner_id < WM_MAX_WINDOWS &&
      wm_windows[owner_id].hwnd != NULL) {
    SetWindowLongPtrW(w->hwnd, GWLP_HWNDPARENT,
                      (LONG_PTR)wm_windows[owner_id].hwnd);
    w->owner = wm_windows[owner_id].hwnd;
  }
  // 样式改完强制重算框尺寸：不刷这一下，随后的 wm_window_move 里
  // wm_client_offset 还读到旧标题栏+边框的补偿值（真机读数 pos 与 at 差
  // (8,31) 即此），弹层会朝左上偏一个框宽
  SetWindowPos(w->hwnd, NULL, 0, 0, 0, 0,
               SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE |
                   SWP_FRAMECHANGED);
  w->popup = 1;
  w->want_focus = want_focus;
  // 弹层窗不走 GPU present 档：内容小、随开随关，纯光栅贴帧缓冲更稳——
  // swapchain 首帧在窗上屏前提交会丢（mac 真机同款症状：菜单空白、动鼠标才出内容）
  w->l1.dead = 1;
}

// 这扇窗拿到过键盘焦点没有：浮层「失焦即收起」的武装判据（见 WmWindow.focus_gained）
int wm_window_had_focus(int64_t id) {
  if (id <= 0 || id >= WM_MAX_WINDOWS) {
    return 0;
  }
  return wm_windows[id].focus_gained;
}

/* 客户区原点相对整窗原点的偏移（标题栏与边框都算在整窗矩形里）。带边框的窗
 * 摆位要按它补偿，move 与 origin 才互逆；无边框窗与 WS_CHILD 无框，偏移天然
 * 为 0。 */
static void wm_client_offset(HWND hwnd, LONG *dx, LONG *dy) {
  RECT wr;
  POINT cp = { 0, 0 };
  *dx = 0;
  *dy = 0;
  if (!GetWindowRect(hwnd, &wr)) {
    return;
  }
  if (!ClientToScreen(hwnd, &cp)) {
    return;
  }
  *dx = cp.x - wr.left;
  *dy = cp.y - wr.top;
}

/* 摆到屏幕坐标，语义是**客户区原点**（与 mac 臂同口径）。本臂进程声明了
 * Per-Monitor V2，Win32 坐标就是物理像素，与整栈口径一致。 */
void wm_window_move(int64_t id, int x, int y) {
  if (id <= 0 || id >= WM_MAX_WINDOWS) {
    return;
  }
  WmWindow *w = &wm_windows[id];
  if (w->hwnd == NULL) {
    return;
  }
  LONG dx = 0;
  LONG dy = 0;
  wm_client_offset(w->hwnd, &dx, &dy);
  // 入参逻辑单位，折成物理屏幕坐标再减非客户区偏移
  POINT tl = { wm_physical_of(w->hwnd, x) - dx,
               wm_physical_of(w->hwnd, y) - dy }; // 整窗原点（屏幕坐标）
  if (w->desk_embedded && w->desk_host != NULL) {
    // 「图标下」档挂着时是 WS_CHILD，SetWindowPos 收的是**宿主客户区**坐标
    ScreenToClient(w->desk_host, &tl);
  }
  SetWindowPos(w->hwnd, NULL, tl.x, tl.y, 0, 0,
               SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE);
  // 挪完立刻清原位那块（宿主不自绘暴露区）。本档无交互、挪动只由程序驱动，
  // 所以不必节流——详见 wm_desk_repaint_host 的说明。
  wm_desk_repaint_host(w);
}

/* 客户区在屏幕上的原点（逻辑单位，y 从主屏顶向下）。此前本臂是空桩、输出
 * 从不写，MoonBit 侧的 Ref 保持 0——无论窗口摆在哪都读回 (0,0)（真机读数）。
 * 读不到时不写输出，调用方拿 (0,0) 摆位只会贴边，不崩。 */
void wm_window_origin(int64_t id, int32_t *out_x, int32_t *out_y) {
  if (id <= 0 || id >= WM_MAX_WINDOWS) {
    return;
  }
  WmWindow *w = &wm_windows[id];
  if (w->hwnd == NULL) {
    return;
  }
  POINT cp = { 0, 0 };
  if (!ClientToScreen(w->hwnd, &cp)) {
    return;
  }
  if (out_x != NULL) {
    *out_x = wm_logical_of(w->hwnd, cp.x);
  }
  if (out_y != NULL) {
    *out_y = wm_logical_of(w->hwnd, cp.y);
  }
}

/* 改窗口尺寸（原生浮层要先量内容再定框，避免开一个空框再撑大）：参数是
 * 逻辑单位（与窗口账本同口径），折成客户区物理像素后按当前样式外扩成整窗
 * 尺寸再摆；WM_SIZE 的既有记账把 resized 置 1，MoonBit 侧照常收 Resized
 * 事件，不需要宿主自己算新矩形。 */
void wm_window_set_size(int64_t id, int w, int h) {
  if (id <= 0 || id >= WM_MAX_WINDOWS) {
    return;
  }
  WmWindow *win = &wm_windows[id];
  if (win->hwnd == NULL) {
    return;
  }
  int ww = wm_physical_of(win->hwnd, w > 1 ? w : 1);
  int hh = wm_physical_of(win->hwnd, h > 1 ? h : 1);
  DWORD st = (DWORD)GetWindowLongPtrW(win->hwnd, GWL_STYLE);
  DWORD ex = (DWORD)GetWindowLongPtrW(win->hwnd, GWL_EXSTYLE);
  RECT r = {0, 0, ww, hh};
  AdjustWindowRectEx(&r, st, FALSE, ex);
  SetWindowPos(win->hwnd, NULL, 0, 0, r.right - r.left, r.bottom - r.top,
               SWP_NOMOVE | SWP_NOZORDER | SWP_NOACTIVATE);
  // 改尺寸同样会露出原位没画过的宿主面，清一次（档内无交互，不必节流）
  wm_desk_repaint_host(win);
}

/* 全屏开关（播放器要的「铺满整屏」是窗口级动作，不是把控件尺寸改大）：
 * 进屏先记现场（样式 + WINDOWPLACEMENT），样式剥掉装饰换 WS_POPUP 后摆到
 * 最近显示器整屏；退屏原样还原。尺寸变化走 WM_SIZE 的既有记账。 */
void wm_window_set_fullscreen(int64_t id, int on) {
  if (id <= 0 || id >= WM_MAX_WINDOWS) {
    return;
  }
  WmWindow *win = &wm_windows[id];
  if (win->hwnd == NULL || win->fullscreen == (on ? 1 : 0)) {
    return;
  }
  if (on) {
    MONITORINFO mi;
    mi.cbSize = sizeof(mi);
    if (!GetMonitorInfoW(MonitorFromWindow(win->hwnd, MONITOR_DEFAULTTONEAREST),
                         &mi)) {
      return;
    }
    win->fs_style = GetWindowLongPtrW(win->hwnd, GWL_STYLE);
    WINDOWPLACEMENT wp;
    wp.length = sizeof(wp);
    if (!GetWindowPlacement(win->hwnd, &wp)) {
      return;
    }
    win->fs_wp = wp;
    SetWindowLongPtrW(win->hwnd, GWL_STYLE,
                      (win->fs_style & ~WS_OVERLAPPEDWINDOW) | WS_POPUP);
    SetWindowPos(win->hwnd, HWND_TOP, mi.rcMonitor.left, mi.rcMonitor.top,
                 mi.rcMonitor.right - mi.rcMonitor.left,
                 mi.rcMonitor.bottom - mi.rcMonitor.top,
                 SWP_NOOWNERZORDER | SWP_FRAMECHANGED);
    win->fullscreen = 1;
    wm_crash_note("fs enter");
  } else {
    SetWindowLongPtrW(win->hwnd, GWL_STYLE, win->fs_style);
    SetWindowPlacement(win->hwnd, &win->fs_wp);
    SetWindowPos(win->hwnd, NULL, 0, 0, 0, 0,
                 SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER | SWP_NOOWNERZORDER |
                     SWP_FRAMECHANGED);
    win->fullscreen = 0;
    wm_crash_note("fs exit");
  }
}

// 全屏翻转（mac 的 Ctrl+Cmd+F 默认加速键走它；Win32 无系统档加速键，实做只为
// 三平台同一口）：按记录的现场态取反。
void wm_window_toggle_fullscreen(int64_t id) {
  if (id <= 0 || id >= WM_MAX_WINDOWS) {
    return;
  }
  WmWindow *win = &wm_windows[id];
  if (win->hwnd == NULL) {
    return;
  }
  wm_window_set_fullscreen(id, win->fullscreen ? 0 : 1);
}

/* 最大化 / 还原：SW_MAXIMIZE / SW_RESTORE。还原要回到最大化前的矩形与状态，
 * 这一份由系统的 WINDOWPLACEMENT 记着，SW_RESTORE 自己会取回；客户区尺寸变化
 * 走 WM_SIZE 的既有记账，宿主不需要另外算。 */
void wm_window_set_maximized(int64_t id, int on) {
  if (id <= 0 || id >= WM_MAX_WINDOWS) {
    return;
  }
  WmWindow *win = &wm_windows[id];
  if (win->hwnd == NULL) {
    return;
  }
  if (IsZoomed(win->hwnd) == (on ? TRUE : FALSE)) {
    return;
  }
  ShowWindow(win->hwnd, on ? SW_MAXIMIZE : SW_RESTORE);
}

/* 现问平台：IsZoomed 读 WS_MAXIMIZE 位，用户点系统按钮之后同样读得对。 */
int wm_window_is_maximized(int64_t id) {
  if (id <= 0 || id >= WM_MAX_WINDOWS) {
    return 0;
  }
  WmWindow *win = &wm_windows[id];
  if (win->hwnd == NULL) {
    return 0;
  }
  return IsZoomed(win->hwnd) ? 1 : 0;
}

// 本窗已挂的原生子件数（浮层档位判据 `overlay_native_tier` 的读源）。此前是恒 0
// 的桩：Windows 于是永远走图层档，弹层画在自绘底上被 WebView2 子件盖住，
// 「演示菜单只剩一条窄条」（真机反馈）的根因就在这。
int wm_window_surface_count(int64_t id) {
  if (id <= 0 || id >= WM_MAX_WINDOWS) {
    return 0;
  }
  int n = 0;
  for (int i = 1; i < WM_MAX_SURFACES; i++) {
    if (wm_surfaces[i].hwnd != NULL && wm_surfaces[i].window_id == id) {
      n++;
    }
  }
  return n;
}

/* 剪贴板三符号：Windows 的真路径在 sys 桩自己的 CF_UNICODETEXT
 * （`sys/clipboard.mbt` 的 windows 分支不会调到这里），这里只保证符号不断。 */
int wm_clipboard_available(void) { return 0; }
void *wm_clipboard_get_text(int32_t *ok) {
  *ok = 0;
  return moonbit_make_bytes(0, 0);
}
int wm_clipboard_set_text(const char *text) {
  (void)text;
  return 0;
}

/* ---------------- 单实例臂（命名互斥体 + 隐藏顶层窗 + WM_COPYDATA） ----------------
 * 互斥体名 Local\moonbit_libyue_instance_<slug>（会话命名空间，免权限提升），
 * 窗口类名 moonbit_libyue_instance_<slug>。窗口必须是**顶层隐藏窗**而不是
 * HWND_MESSAGE 消息窗：消息窗不在顶层窗枚举表里，跨进程 FindWindowW 查不到。
 * 载荷是门面编好的字节帧（原样搬运，C 侧不解析），收端只 memcpy 进静态缓冲，
 * MoonBit 下一拍 wm_inst_poll/wm_inst_take 抽走——不在对方的 SendMessage 栈里
 * 执行任何应用代码。 */
#define WM_INST_CAP 65536
#define WM_INST_MAGIC 0x59756549
#define WM_INST_CLASS_PREFIX "moonbit_libyue_instance_"
#define WM_INST_MUTEX_PREFIX "Local\\moonbit_libyue_instance_"

static HANDLE wm_inst_mutex = NULL;
static HWND wm_inst_hwnd = NULL;
static char wm_inst_buf[WM_INST_CAP];
static int wm_inst_got = 0; /* >0 = 有一条待抽帧，值即字节数 */
static int wm_inst_errno = 0;

/* UTF-8 名字 → 宽字符（源串按 ASCII 处理，非 ASCII 一律换成 '_'：窗口类名与
 * 互斥体名都只吃门面派生过的 slug）。 */
static void wm_inst_wide(const char *prefix, const char *slug, wchar_t *out,
                         int cap) {
  char raw[320];
  size_t pn = strlen(prefix);
  size_t sn = strlen(slug);
  if (pn >= sizeof(raw)) {
    pn = sizeof(raw) - 1;
  }
  if (pn + sn >= sizeof(raw)) {
    sn = sizeof(raw) - 1 - pn;
  }
  memcpy(raw, prefix, pn);
  for (size_t i = 0; i < sn; i++) {
    unsigned char c = (unsigned char)slug[i];
    raw[pn + i] =
        ((c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') ||
         (c >= '0' && c <= '9') || c == '_' || c == '-') ? (char)c : '_';
  }
  raw[pn + sn] = '\0';
  memset(out, 0, (size_t)cap * sizeof(wchar_t));
  MultiByteToWideChar(CP_UTF8, 0, raw, -1, out, cap);
}

static LRESULT CALLBACK wm_inst_wndproc(HWND hwnd, UINT msg, WPARAM wp,
                                        LPARAM lp) {
  if (msg == WM_COPYDATA) {
    COPYDATASTRUCT *cds = (COPYDATASTRUCT *)lp;
    if (cds != NULL && cds->dwData == WM_INST_MAGIC && wm_inst_got == 0 &&
        cds->cbData > 0) {
      int n = (int)cds->cbData;
      if (n > WM_INST_CAP) {
        n = WM_INST_CAP; /* 超长帧截断到此，门面解码失败即丢弃这一条唤起 */
      }
      memcpy(wm_inst_buf, cds->lpData, (size_t)n);
      wm_inst_got = n;
      /* 把宿主从 MsgWait 里叫回来，好让它当拍就抽这条帧 */
      if (wm_waker != NULL) {
        PostMessageW(wm_waker, WM_APP + 1, 0, 0);
      }
      return TRUE;
    }
    return FALSE;
  }
  return DefWindowProcW(hwnd, msg, wp, lp);
}

int wm_inst_supported(void) { return 1; }

/* 声称进程唯一：1 = 本进程是首实例（互斥体新建成功、隐藏窗已备好），
 * 2 = 已有首实例，<0 = 失败（原因见 wm_inst_last_errno）。 */
int wm_inst_listen(const char *slug) {
  if (slug == NULL) {
    wm_inst_errno = ERROR_INVALID_PARAMETER;
    return -1;
  }
  if (wm_inst_mutex != NULL) {
    return 1; /* 同进程重复声称：幂等 */
  }
  wchar_t mutex_name[256];
  wchar_t class_name[256];
  wm_inst_wide(WM_INST_MUTEX_PREFIX, slug, mutex_name, 256);
  wm_inst_wide(WM_INST_CLASS_PREFIX, slug, class_name, 256);
  HANDLE h = CreateMutexW(NULL, FALSE, mutex_name);
  if (h == NULL) {
    wm_inst_errno = (int)GetLastError();
    return -1;
  }
  if (GetLastError() == ERROR_ALREADY_EXISTS) {
    /* 同进程对同名二次 CreateMutexW 也会给 ERROR_ALREADY_EXISTS，所以幂等
     * 只能靠上面那个 static 句柄守卫，不能靠返回码。 */
    CloseHandle(h);
    return 2;
  }
  WNDCLASSEXW wc;
  memset(&wc, 0, sizeof(wc));
  wc.cbSize = sizeof(wc);
  wc.lpfnWndProc = wm_inst_wndproc;
  wc.hInstance = GetModuleHandleW(NULL);
  wc.lpszClassName = class_name;
  if (!RegisterClassExW(&wc)) {
    DWORD reg_err = GetLastError();
    if (reg_err != ERROR_CLASS_ALREADY_EXISTS) {
      wm_inst_errno = (int)reg_err;
      CloseHandle(h);
      return -1;
    }
  }
  HWND wnd = CreateWindowExW(0, class_name, class_name, WS_POPUP, 0, 0, 0, 0,
                             NULL, NULL, wc.hInstance, NULL);
  if (wnd == NULL) {
    wm_inst_errno = (int)GetLastError();
    CloseHandle(h);
    return -1;
  }
  wm_inst_mutex = h;
  wm_inst_hwnd = wnd;
  return 1;
}

/* 把一帧字节送进首实例：1 = 对方已收下并回执，-1 = 找不到首实例窗口，
 * -2 = 发送失败或对方没在抽消息。 */
int wm_inst_wake(const char *slug, const char *data, int32_t len) {
  if (slug == NULL || data == NULL || len <= 0 || len > WM_INST_CAP) {
    wm_inst_errno = ERROR_INVALID_PARAMETER;
    return -1;
  }
  wchar_t class_name[256];
  wm_inst_wide(WM_INST_CLASS_PREFIX, slug, class_name, 256);
  HWND target = FindWindowW(class_name, NULL);
  if (target == NULL) {
    wm_inst_errno = ERROR_NOT_FOUND;
    return -1;
  }
  COPYDATASTRUCT cds;
  cds.dwData = WM_INST_MAGIC;
  cds.cbData = (DWORD)len;
  cds.lpData = (void *)data;
  LRESULT res = 0;
  if (!SendMessageTimeoutW(target, WM_COPYDATA, 0, (LPARAM)&cds,
                           SMTO_ABORTIFHUNG | SMTO_NORMAL, 3000, &res) ||
      !res) {
    wm_inst_errno = (int)GetLastError();
    return -2;
  }
  return 1;
}

/* 1 = 有一条完整帧可抽，0 = 没有。 */
int wm_inst_poll(void) { return wm_inst_got > 0 ? 1 : 0; }

/* 把最近一条帧抄进 out（抄完即清），返回字节数；没有帧给 0。 */
int wm_inst_take(char *out, int32_t cap) {
  if (out == NULL || cap <= 0 || wm_inst_got <= 0) {
    return 0;
  }
  int n = wm_inst_got < cap ? wm_inst_got : cap;
  memcpy(out, wm_inst_buf, (size_t)n);
  wm_inst_got = 0;
  return n;
}

int wm_inst_last_errno(void) { return wm_inst_errno; }

/* 撤回声称（幂等；进程退出时不调也对，句柄与窗口由系统随进程回收）。 */
void wm_inst_release(void) {
  if (wm_inst_hwnd != NULL) {
    DestroyWindow(wm_inst_hwnd);
    wm_inst_hwnd = NULL;
  }
  if (wm_inst_mutex != NULL) {
    CloseHandle(wm_inst_mutex);
    wm_inst_mutex = NULL;
  }
  wm_inst_got = 0;
}

/* ---------------- inspector 服务臂（命名管道，与 POSIX 套接字臂同符号族） ----------------
 * 四符号 yi_insp_* 与 inspector/stub.c 的 POSIX 实现同族：本平台恰好这一份定义
 * （那边 #ifndef _WIN32 整文件为空）。管道 \\.\pipe\moonbit-inspect-<slug>，
 * 帧协议用长度前缀（[len:i32 LE][payload]，管道没有半关概念，套接字那边的
 * EOF 判帧完在这边换成先读 4 字节长度再读齐载荷）。管道句柄常驻：respond 写回
 * 后 DisconnectNamedPipe（等价「写回后关连接」），同一句柄重新 ConnectNamedPipe
 * 等下一个客户端。
 * 状态机：0 等连接（ConnectNamedPipe 已发起）1 读长度头 2 读载荷 3 请求就绪
 * 4 已取待响应（poll 不再收新，直到 respond 断开重挂）。
 */
#define WM_INSP_CAP 4096
#define WM_INSP_PIPE_PREFIX "\\\\.\\pipe\\moonbit-inspect-"

static HANDLE wm_insp_pipe = NULL; /* 常驻管道句柄（进程退出系统回收） */
static OVERLAPPED wm_insp_ov;
static int wm_insp_stage = 0;
static DWORD wm_insp_want = 0;  /* 本段还要读的字节数 */
static DWORD wm_insp_len = 0;   /* 请求载荷总长（头里来） */
static char wm_insp_buf[WM_INSP_CAP];
static DWORD wm_insp_buf_len = 0;
static int wm_insp_errno = 0;

/* UTF-8 名字 → 宽字符（与 wm_inst_wide 同规：非 [A-Za-z0-9_-] 换 '_'）。 */
static void wm_insp_wide(const char *prefix, const char *slug, wchar_t *out, int cap) {
  char raw[320];
  size_t pn = strlen(prefix);
  size_t sn = strlen(slug);
  if (pn >= sizeof(raw)) { pn = sizeof(raw) - 1; }
  if (pn + sn >= sizeof(raw)) { sn = sizeof(raw) - 1 - pn; }
  memcpy(raw, prefix, pn);
  for (size_t i = 0; i < sn; i++) {
    unsigned char c = (unsigned char)slug[i];
    raw[pn + i] =
        ((c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') ||
         (c >= '0' && c <= '9') || c == '_' || c == '-') ? (char)c : '_';
  }
  raw[pn + sn] = '\0';
  memset(out, 0, (size_t)cap * sizeof(wchar_t));
  MultiByteToWideChar(CP_UTF8, 0, raw, -1, out, cap);
}

/* 断开当前客户端并回到等连接态（句柄保留，overlapped 重新发起）。 */
static void wm_insp_reaccept(void) {
  if (wm_insp_pipe != NULL) {
    DisconnectNamedPipe(wm_insp_pipe);
  }
  wm_insp_stage = 0;
  wm_insp_buf_len = 0;
  wm_insp_len = 0;
  wm_insp_want = 0;
  memset(&wm_insp_ov, 0, sizeof(wm_insp_ov));
  if (!ConnectNamedPipe(wm_insp_pipe, &wm_insp_ov) &&
      GetLastError() != ERROR_IO_PENDING && GetLastError() != ERROR_PIPE_CONNECTED) {
    wm_insp_errno = (int)GetLastError();
  }
}

/* 客户端已连上：发起读长度头。失败 -1（本次连接作废）。 */
static int wm_insp_start_read(DWORD want) {
  wm_insp_buf_len = 0;
  wm_insp_want = want;
  memset(&wm_insp_ov, 0, sizeof(wm_insp_ov));
  if (!ReadFile(wm_insp_pipe, wm_insp_buf, want, NULL, &wm_insp_ov) &&
      GetLastError() != ERROR_IO_PENDING) {
    wm_insp_errno = (int)GetLastError();
    return -1;
  }
  return 0;
}

/* overlapped 读推进：返回 1 读齐、0 未完成、-1 断开/出错。 */
static int wm_insp_read_chunk(void) {
  DWORD got = 0;
  if (GetOverlappedResult(wm_insp_pipe, &wm_insp_ov, &got, FALSE)) {
    wm_insp_buf_len += got;
    wm_insp_want = (wm_insp_want > got) ? (wm_insp_want - got) : 0;
    return wm_insp_want == 0 ? 1 : 0;
  }
  DWORD e = GetLastError();
  if (e == ERROR_IO_INCOMPLETE) {
    return 0;
  }
  wm_insp_errno = (int)e;
  return -1;
}

int yi_insp_listen(const char *path, const char *slug) {
  (void)path; /* 管道臂只用 slug 拼 \\.\pipe\moonbit-inspect-<slug>；完整路径供 POSIX 套接字臂 */
  if (slug == NULL) {
    wm_insp_errno = ERROR_INVALID_PARAMETER;
    return -1;
  }
  if (wm_insp_pipe != NULL) {
    return 1; /* 已在听：幂等 */
  }
  wchar_t pname[256];
  wm_insp_wide(WM_INSP_PIPE_PREFIX, slug, pname, 256);
  HANDLE h = CreateNamedPipeW(
      pname,
      PIPE_ACCESS_DUPLEX | FILE_FLAG_FIRST_PIPE_INSTANCE | FILE_FLAG_OVERLAPPED,
      PIPE_TYPE_BYTE | PIPE_READMODE_BYTE | PIPE_WAIT,
      1, 4096, 4096, 0, NULL);
  if (h == INVALID_HANDLE_VALUE) {
    DWORD e = GetLastError();
    wm_insp_errno = (int)e;
    /* 同名管道已被占（别的实例在听）：调用方按非 1 静默降级不监听 */
    return (e == ERROR_ACCESS_DENIED || e == ERROR_PIPE_BUSY) ? 2 : -1;
  }
  wm_insp_pipe = h;
  memset(&wm_insp_ov, 0, sizeof(wm_insp_ov));
  wm_insp_ov.hEvent = CreateEventW(NULL, TRUE, FALSE, NULL);
  if (wm_insp_ov.hEvent == NULL) {
    wm_insp_errno = (int)GetLastError();
    CloseHandle(wm_insp_pipe);
    wm_insp_pipe = NULL;
    return -1;
  }
  if (!ConnectNamedPipe(h, &wm_insp_ov) &&
      GetLastError() != ERROR_IO_PENDING && GetLastError() != ERROR_PIPE_CONNECTED) {
    wm_insp_errno = (int)GetLastError();
    CloseHandle(wm_insp_ov.hEvent);
    wm_insp_ov.hEvent = NULL;
    CloseHandle(h);
    wm_insp_pipe = NULL;
    return -1;
  }
  wm_insp_stage = 0;
  wm_insp_buf_len = 0;
  wm_insp_len = 0;
  wm_insp_want = 0;
  return 1;
}

int yi_insp_poll(void) {
  if (wm_insp_stage == 3) {
    return 1;
  }
  if (wm_insp_stage == 4 || wm_insp_pipe == NULL) {
    return 0; /* 已取待响应 / 未监听：不收新 */
  }
  if (wm_insp_stage == 0) {
    /* 等客户端连上 */
    DWORD got = 0;
    if (!GetOverlappedResult(wm_insp_pipe, &wm_insp_ov, &got, FALSE)) {
      DWORD e = GetLastError();
      if (e == ERROR_IO_INCOMPLETE) {
        return 0;
      }
      wm_insp_errno = (int)e;
      wm_insp_reaccept();
      return -1;
    }
    if (wm_insp_start_read(4) < 0) {
      wm_insp_reaccept();
      return -1;
    }
    wm_insp_stage = 1;
  }
  for (;;) {
    int r = wm_insp_read_chunk();
    if (r < 0) {
      wm_insp_reaccept();
      return -1;
    }
    if (r == 0) {
      return 0; /* 没读齐，下一拍继续 */
    }
    if (wm_insp_stage == 1) {
      /* 长度头到手：解析载荷长并发起读载荷 */
      const unsigned char *h = (const unsigned char *)wm_insp_buf;
      DWORD plen = (DWORD)h[0] | ((DWORD)h[1] << 8) | ((DWORD)h[2] << 16) |
                   ((DWORD)h[3] << 24);
      if (plen == 0 || plen > WM_INSP_CAP - 4) {
        wm_insp_errno = ERROR_INVALID_PARAMETER;
        wm_insp_reaccept();
        return -1;
      }
      wm_insp_len = plen;
      if (wm_insp_start_read(plen) < 0) {
        wm_insp_reaccept();
        return -1;
      }
      wm_insp_stage = 2;
    } else {
      /* 载荷读齐：请求就绪 */
      wm_insp_stage = 3;
      wm_insp_errno = 0;
      return 1;
    }
  }
}

int yi_insp_take(char *out, int32_t cap) {
  if (wm_insp_stage != 3 || out == NULL || cap <= 0 || wm_insp_len == 0) {
    return 0;
  }
  DWORD n = wm_insp_len < (DWORD)cap ? wm_insp_len : (DWORD)cap;
  memcpy(out, wm_insp_buf, (size_t)n);
  wm_insp_stage = 4; /* 一取就进「待响应」，respond 前不再收新请求 */
  wm_insp_len = 0;
  wm_insp_buf_len = 0;
  return (int32_t)n;
}

int yi_insp_respond(const char *data, int32_t len) {
  if (wm_insp_pipe == NULL) {
    wm_insp_errno = ERROR_INVALID_PARAMETER;
    return -1;
  }
  /* 长度前缀头 + 载荷全量写出（响应可达 256KB，同步 WriteFile 循环） */
  unsigned char head[4];
  head[0] = (unsigned char)(len & 255);
  head[1] = (unsigned char)((len >> 8) & 255);
  head[2] = (unsigned char)((len >> 16) & 255);
  head[3] = (unsigned char)((len >> 24) & 255);
  DWORD put = 0;
  if (!WriteFile(wm_insp_pipe, head, 4, &put, NULL) || put != 4) {
    wm_insp_errno = (int)GetLastError();
    wm_insp_reaccept();
    return -2; /* 客户端先走了：响应丢弃 */
  }
  int32_t off = 0;
  while (off < len) {
    if (!WriteFile(wm_insp_pipe, data + off, (DWORD)(len - off), &put, NULL)) {
      wm_insp_errno = (int)GetLastError();
      wm_insp_reaccept();
      return -2;
    }
    off += (int32_t)put;
  }
  FlushFileBuffers(wm_insp_pipe); /* 客户端 ReadFile 立即可见全量 */
  wm_insp_reaccept(); /* 断开本客户端、同一句柄重新等下一个连接 */
  return 1;
}

int yi_insp_last_errno(void) { return wm_insp_errno; }

/* Windows 无 getuid：路径构造里的 uid 段固定 0（管道名实际只用 slug，
 * 与客户端 insp_stub.c 的 mnginsp_getuid 同口径）。MoonBit 侧
 * inspect_socket_path 的两个平台分支编译进同一个对象文件，这里缺定义
 * 就会在链接引用 inspector 的示例时 LNK2019。 */
int32_t yi_insp_getuid(void) { return 0; }

/* 系统权限 / 屏幕色温的空桩住声明者 sys 的桩（sys/sys_stub.c）：sys 的
 * 白盒测试 exe 只链 sys 包，占位放这边时 Windows 链接 LNK2019。 */

#elif defined(WM_STUB_GTK)

// ---------------- GTK3 后端（Linux，prebuild 专编） ----------------

#include <gtk/gtk.h>
#include <poll.h>
#include <stdarg.h> // 拖出诊断落盘 wm_gtk_dnd_log 的可变参数
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <X11/Xlib.h> // 全局热键 XGrabKey（W22 Linux 档）+ XWithdrawWindow（W23 hide）；x11 的 cflags/libs 已在 prebuild
#include <X11/Xatom.h> // XA_ATOM（W34 运行时改窗口类型）
#include <gdk/gdkx.h> // GDK <-> X11 桥（hide 撤管用）
#if defined(__has_include)
#if __has_include(<X11/extensions/shape.h>)
#include <X11/extensions/shape.h> // XShape*：L1 子窗口的空输入形状（符号在 libXext）
#define WM_L1_XSHAPE 1
#endif
#endif

#define WM_MAX_WINDOWS 32
#define WM_MAX_FDS 64

typedef struct {
  guint32 keysym;
  guint32 code;    // 0 键 / 1 按下键 / 2 按下指针 / 3 释放指针 / 4 滚轮
  gint32 x;
  gint32 y;
  gint32 dx;
  gint32 dy;
  // 精确滚量（GTK smooth 增量；0 = 回退方向刻度）
  double dx_f;
  double dy_f;
  guint32 mods;
} WmEv;

typedef struct {
  GtkWidget *window;
  GtkWidget *area;
  // 内容容器：GtkFixed。绘制区固定在 (0,0) 并跟随窗口尺寸，原生子件（webview
  // 等不可自绘的东西）作为同级的可定位子件挂进来（方案 §4.7 的「容器里放一个
  // 原生子件」）。用 Fixed 而不是 Overlay 是为了事件路由不用做手脚：Fixed 是普通
  // 容器，指针落在子件上归子件、落在别处归绘制区，没有 Overlay 的 pass-through 语义。
  GtkWidget *fixed;
  int need_draw;   // 需要重绘（expose 或尺寸变化后置 1）
  int resized;     // 尺寸变了，本次取事件时回报新宽高
  int closing;     // 窗口管理器请求关闭
  int focus_lost;  // 刚失去键盘焦点（原生浮层据此「点外收起」）
  // 拿到过键盘焦点（focus-in）：浮层「失焦即收起」的武装判据，与 Win/mac 分支同口径
  int focus_gained;
  int popup;       // 这扇窗是弹层窗（wm_window_set_popup 标过；wm_show 据此要 WM 焦点）
  int want_focus;  // 弹层要不要键盘焦点：0 = 不激活（菜单/下拉，键盘归 owner）
  int pending_show; // 弹层延迟显示：等首帧内容 present 后再 map（防空框/闪现）
  // 显隐事件（W23b）：hide/show 真实转换各置一位，wm_event 弹出一次。
  // 隐藏不产生平台失焦事件，宿主靠 Hidden 清在途输入法组合串。
  int hidden_ev;
  int shown_ev;
  int fullscreen; // 上次 wm_window_set_fullscreen 的期望态（翻转键按它取反）
  int width;
  int height;
  const unsigned char *pending; // 待贴的 ARGB32 缓冲（指向下面的 backing）
  int pending_w;
  int pending_h;
  unsigned char *backing; // 后端自己拥有的帧缓冲（跨到下一次 draw 回调仍有效）
  size_t backing_cap;
  WmL1 l1; // GPU present 档（L1）每窗状态（核心在文件末实现 TU 段）
  int trans_want; // 透明意图（wm_set_transparent_bg 记账；逐像素命中形态的开关）
  int ct_want;  // 整窗点击穿透意图（wm_set_click_through 记账）
  int ct2_mode; // 当前 input region 形态：0=整窗 1=逐像素 2=整窗穿透
  GtkIMContext *im;
  int cursor_kind;   // 当前光标形状（0 默认/1 手/2 文本/3 横向/4 纵向），-1 未设过
  char commit[256]; // 已提交文本（UTF-8），MoonBit 逐字节读走后清零
  int commit_len;
  char preedit[256]; // 未提交的组合串，仅用于自绘显示
  int preedit_len;
  int preedit_caret;
  int preedit_active;
  WmEv evs[64];
  WmEv last;
  int ev_head;
  int ev_count;
  // 系统级拖放（W23a/b）：挂接标志、MoonBit 写回的效果（DND flag 0/1/2/4）与
  // 四个信号 handler id。会话级状态（载荷缓存、起拖事件）在进程级单份——同一
  // 时刻只有一条拖放会话，与 widget 侧 drag_current 单例同口径。
  int dnd_dest_on;
  int dnd_effect_wanted;
  gulong dnd_sigs[4];
  // 输入法焦点门：MoonBit 侧焦点控件是输入框（im_context_of 有值）时为 1，
  // 此时 key 事件先过 gtk_im_context_filter_keypress；否则 IM 不碰按键——
  // 挂着 ibus 的会话里 IM 会把字符键全吃进 commit 通道，非输入框焦点时按键
  // 事件就只剩修饰键（真机症状：键盘回显恒 65507 = Control_L）。
  int im_active;
  // 隐藏驻留（W23 hide）：hide 前记下屏幕原点，show 时先摆回原位再 map——
  // XWithdrawWindow 撤管后重 map，WM 会重新摆放窗口
  int hidden;
  int hidden_x;
  int hidden_y;
  // L1 窗口呈现的承载子窗口（口径见 adaptation.md「Linux L1 子窗口承载
  // 落地」节）：全客户区大小、空输入形状（点击穿透回 GTK）、压在兄弟子件
  // 最底层。0 = 未建。
  Window l1_child;
  int l1_child_w; // 已同步到子窗口的尺寸
  int l1_child_h;
} WmWindow;

static WmWindow wm_windows[WM_MAX_WINDOWS];
static int wm_next_id = 1;

// 系统级拖出（W23b）的按下事件副本：起拖发生在指针 Move 的处置里，那已不在
// GTK 派发栈内（gtk_get_current_event 取不到），按下那一刻 copy 存档、抬起释放。
// 同一时刻只有一条拖出会话，进程级单份（使用见「系统级拖放」节）。
static GdkEvent *wm_dnd_press;

// 原生子件槽：一个 GtkFixed 容器，能力层（yue/browser 的 webkit 桩等）通过
// wm_surface_container() 拿到它把自己的控件 put 进去。句柄 = 槽号（1 起）。
#define WM_MAX_SURFACES 64
typedef struct {
  GtkWidget *container;
  int64_t window_id;  // 归属窗口：窗口关闭时这些槽一起清
  int kind;
  int x, y, w, h;
} WmSurface;

static WmSurface wm_surfaces[WM_MAX_SURFACES];

// 修饰位必须与 MoonBit 侧 base/keys.mbt 的 MOD_* 一致：
// 1=shift 2=ctrl 4=alt 8=meta（GTK 自身位值是 1/4/8/16，故显式重映射）。
// 这张表的**权威版本**在 widget/input_map.mbt 的 gtk_mods_to_mods（纯函数、有
// 回归钉住），改这里必须同批改那里——Windows/macOS 后端直接调那份表。
static guint32 wm_mods(guint state) {
  guint32 m = 0;
  if (state & GDK_SHIFT_MASK) {
    m |= 1u;
  }
  if (state & GDK_CONTROL_MASK) {
    m |= 2u;
  }
  if (state & GDK_MOD1_MASK) {
    m |= 4u;
  }
  // Meta/Super 只认这两个位；绝不能把 MOD2 当 Meta——MOD2 就是 NumLock，
  // 平时恒为亮，会让每个按键都带上 Meta，内核据此判定为组合键而丢弃可打印键
  // （实测 mods=8、字符全部打不进去）
  if (state & (GDK_META_MASK | GDK_SUPER_MASK)) {
    m |= 8u;
  }
  return m;
}

static void wm_push(WmWindow *w, const WmEv *ev) {
  // 指针移动先合并：队列里最后一条也是**未消费**的移动时直接替换（位置是状态、
  // 不是流水，只留最新一条语义不丢）。一帧（真机 300–500ms 量级）里能攒下上百条
  // 移动事件，64 槽的队列会被它们塞满，随后的抬起/滚轮就整批丢掉——真机表现正是
  // 「按钮点了没反应、表头点了不排序、滚轮不滚」。合并后队列里任何时刻最多一条
  // 移动，抬起与滚轮不会再被挤掉。只在「最后一条也是移动」时替换：中间夹着
  // 按下/抬起就不动它，FIFO 语义不破。
  if (ev->code == 4u && w->ev_count > 0) {
    int last = (w->ev_head + w->ev_count - 1) % 64;
    if (w->evs[last].code == 4u) {
      w->evs[last] = *ev;
      return;
    }
  }
  if (w->ev_count >= 64) {
    return; // 满了丢弃而不是覆盖：宁可丢一个事件，不能把 FIFO 打乱
  }
  int slot = (w->ev_head + w->ev_count) % 64;
  w->evs[slot] = *ev;
  w->ev_count++;
}

static void wm_store_text(char *dst, int *dst_len, const char *src) {
  int n = 0;
  if (src != NULL) {
    while (src[n] != '\0' && n < 255) {
      dst[n] = src[n];
      n++;
    }
  }
  dst[n] = '\0';
  *dst_len = n;
}

static void wm_on_im_commit(GtkIMContext *im, gchar *text, gpointer data) {
  (void)im;
  WmWindow *w = (WmWindow *)data;
  wm_store_text(w->commit, &w->commit_len, text);
  // 串的所有权在 GTK（信号返回后它自己释放），这里绝不能 g_free ——
  // 实测 free(): double free detected in tcache 2 直接 core dump。探针同此。
}

// 「commit」信号带文本；「preedit-changed」只带上下文，串要用
// gtk_im_context_get_preedit_string 取（探针里就是这个形态，签名照抄会错）
static void wm_on_preedit_changed(GtkIMContext *ctx, gpointer data) {
  WmWindow *w = (WmWindow *)data;
  gchar *str = NULL;
  PangoAttrList *attrs = NULL;
  gint caret = 0;
  gtk_im_context_get_preedit_string(ctx, &str, &attrs, &caret);
  wm_store_text(w->preedit, &w->preedit_len, str != NULL ? str : "");
  // caret 是组合串内的**字节**偏移（MoonBit 侧按 UTF-8 字节管光标，同口径）
  w->preedit_caret = caret > w->preedit_len ? w->preedit_len : caret;
  if (attrs != NULL) {
    pango_attr_list_unref(attrs);
  }
  g_free(str);
}

static void wm_on_preedit_start(GtkIMContext *im, gpointer data) {
  (void)im;
  ((WmWindow *)data)->preedit_active = 1;
}

static void wm_on_preedit_end(GtkIMContext *im, gpointer data) {
  (void)im;
  WmWindow *w = (WmWindow *)data;
  w->preedit_active = 0;
  w->preedit_len = 0;
  w->preedit[0] = '\0';
}

// 输入法上下文必须在 realize 之后才拿得到 client window：早于 realize 时
// gtk_widget_get_window 返回 NULL，set_client_window 等于没做，multicontext
// 就不会挂上任何输入法模块（实测表现为 filter_keypress 恒不消费、拼音原样进文本）
static void wm_on_realize(GtkWidget *area, gpointer data) {
  WmWindow *w = (WmWindow *)data;
  if (w->im == NULL) {
    return;
  }
  GdkWindow *gw = gtk_widget_get_window(area);
  if (gw != NULL) {
    gtk_im_context_set_client_window(w->im, gw);
  }
  // focus_in 只在「输入框持有逻辑焦点」时做：fcitx5 的 GTK 模块装了进程级
  // 按键嗅探器，上下文 focus_in 期间字符键按下会在我们的 handler 之前被它
  // 吃进 preedit/commit——im_active 旗标只挡自家 filter_keypress，拦不住
  // 这一层（真机三相位回证：fcitx 关=全通；fcitx 开=按下被吃/抬起照到；
  // 不挂模块=全通）。门状态经 wm_im_set_active 同步 focus_in/out。
  if (w->im_active) {
    gtk_im_context_focus_in(w->im);
  }
}

static gboolean wm_on_area_focus_in(GtkWidget *area, GdkEventFocus *ev,
                                    gpointer data) {
  (void)area;
  (void)ev;
  WmWindow *w = (WmWindow *)data;
  if (w->im != NULL && w->im_active) {
    gtk_im_context_focus_in(w->im);
  }
  // 给浮层「失焦即收起」武装（见 WmWindow.focus_gained）
  w->focus_gained = 1;
  return FALSE;
}

// 失焦必须 focus_out，否则输入法侧残留未完成组合串（清单第 5 项）
static gboolean wm_on_area_focus_out(GtkWidget *area, GdkEventFocus *ev,
                                     gpointer data) {
  (void)area;
  (void)ev;
  WmWindow *w = (WmWindow *)data;
  if (w->im != NULL) {
    gtk_im_context_focus_out(w->im);
    w->preedit_active = 0;
    w->preedit_len = 0;
    w->preedit[0] = '\0';
  }
  // 原生浮层的「点外收起」只能靠这条：点网页区时按钮事件被 webview 子窗吃掉，
  // 只有焦点转移这件事会告诉我们「用户点了别处」
  w->focus_lost = 1;
  return FALSE;
}

static void wm_mark_draw(WmWindow *w) {
  w->need_draw = 1;
}

// 窗级设备缩放因子：GDK 单位即逻辑单位，因子在贴帧对齐、X 承载子窗与 L1
// 入参折算、wm_scale 出口处消费；X11 无缩放档恒 1。
static double wm_gtk_scale(WmWindow *w) {
  if (w->area != NULL) {
    int k = gtk_widget_get_scale_factor(w->area);
    return k > 0 ? (double)k : 1.0;
  }
  return 1.0;
}

// 逻辑折物理：X 原语与 wgpu surface 收物理像素，与帧位图同口径；四舍五入
// 与 paint_frame 的位图开径一致。负值是整帧哨兵，原样透传。
static int wm_gtk_phys(WmWindow *w, int v) {
  if (v < 0) {
    return -1;
  }
  return (int)((double)v * wm_gtk_scale(w) + 0.5);
}

// 窗级设备缩放因子（MoonBit 出口）：1 逻辑单位折合的物理像素数。账本统一
// 逻辑单位后，MoonBit 侧的帧位图按 逻辑 × 此因子 开物理像素。
double wm_scale(int64_t id) {
  if (id <= 0 || id >= WM_MAX_WINDOWS) {
    return 1.0;
  }
  WmWindow *w = &wm_windows[id];
  return w->area != NULL ? wm_gtk_scale(w) : 1.0;
}

static gboolean wm_on_draw(GtkWidget *area, cairo_t *cr, gpointer data) {
  (void)area;
  WmWindow *w = (WmWindow *)data;
  // GPU 档挂上时 cairo **停手**：像素经 L1 子窗口的 swapchain 直接上屏，
  // 这里的绘制被子窗口盖住反正不可见（两路互覆坑见 adaptation.md）。
  if (w->l1.on) {
    return FALSE;
  }
  // 只在这里贴像素：GdkWindow 的生命周期由 GTK/WM 管，在 draw 之外拿它的
  // cairo 画会在窗口被销毁后打到死窗口上（实测 X 错误 RenderBadPicture）
  if (w->pending != NULL && w->pending_w > 0 && w->pending_h > 0) {
    // 有帧就贴帧、**不置 need_draw**：present 自己每帧都 queue_draw，这里再置脏
    // 就成自维持环（present → draw → 置脏 → 全帧重画 → present → …），应用永不
    // 空闲、输入只能排在一帧之后。重绘请求一律由 MoonBit 侧 schedule_paint 发起。
    cairo_surface_t *surf = cairo_image_surface_create_for_data(
        (unsigned char *)w->pending, CAIRO_FORMAT_ARGB32, w->pending_w,
        w->pending_h, w->pending_w * 4);
    if (cairo_surface_status(surf) == CAIRO_STATUS_SUCCESS) {
      // 位图是物理口径（逻辑 × 设备因子），draw 上下文已被 GDK 预缩放——
      // 设备因子已在 CTM 里。对源面设同一 device scale 后位图与设备像素
      // 1:1；此前再 cairo_scale(k,k) 是缩放两次，k=2 时每帧像素占 4×4 设备
      // 像素（GDK 3.24 实验实证）。cairo_surface_set_device_scale 需 cairo
      // 1.14+，deepin 20.9 基线的 1.16 满足。因子 1 时零变化。
      double k = wm_gtk_scale(w);
      if (k != 1.0) {
        cairo_surface_set_device_scale(surf, k, k);
      }
      cairo_set_source_surface(cr, surf, 0, 0);
      cairo_paint(cr);
    }
    cairo_surface_destroy(surf);
  } else {
    w->need_draw = 1; // 还没有帧可贴：请 MoonBit 画第一帧
  }
  return FALSE;
}

static void wm_on_size_allocate(GtkWidget *area, GdkRectangle *alloc,
                                gpointer data) {
  (void)area;
  WmWindow *w = (WmWindow *)data;
  w->width = alloc->width;
  w->height = alloc->height;
  w->resized = 1;
  w->need_draw = 1;
}

// 缩放档变化（Wayland 跨屏拖动 / 系统改档）：逻辑账本不变、不发新事件——
// 帧位图与 CTM 由 paint_frame 每帧现读因子自动跟上，这里只请一帧重画。
// X11 会话因子启动即定死，基本不触发；win/mac 的同类钩子见各自平台臂。
static void wm_on_scale_notify(GObject *obj, GParamSpec *pspec,
                               gpointer data) {
  (void)obj;
  (void)pspec;
  WmWindow *w = (WmWindow *)data;
  w->need_draw = 1;
}

static gboolean wm_on_key(GtkWidget *widget, GdkEventKey *ev, gpointer data) {
  (void)widget;
  WmWindow *w = (WmWindow *)data;
  // 第一层挡：仅输入框焦点时让自家 IM 上下文过滤（im_active 由 MoonBit 侧按
  // 焦点控件同步，见 wm_im_set_active）——ibus 会话里 IM 把字符键吃进 commit
  // 通道，非输入框焦点就只剩修饰键。第二层（fcitx5 的进程级嗅探器）靠
  // wm_im_set_active 同步 focus_in/out 挡，不在这条路径上。
  if (ev->type == GDK_KEY_PRESS && w->im != NULL && w->im_active &&
      gtk_im_context_filter_keypress(w->im, ev)) {
    return TRUE; // 输入法吃掉了：不推按键事件，改由 commit/preedit 通道回报
  }
  WmEv e;
  memset(&e, 0, sizeof(e));
  e.code = ev->type == GDK_KEY_PRESS ? 0u : 1u;
  // keyval 本身已含 shift 语义（'a' 与 'A' 不同值），不能再小写化
  e.keysym = ev->keyval;
  e.mods = wm_mods(ev->state);
  wm_push(w, &e);
  return TRUE; // 已经交给 MoonBit，不再走 GTK 的控件级派发
}

static gboolean wm_on_button(GtkWidget *widget, GdkEventButton *ev,
                             gpointer data) {
  (void)widget;
  WmWindow *w = (WmWindow *)data;
  WmEv e;
  memset(&e, 0, sizeof(e));
  // code: 0 键按下 1 键释放 2 按钮按下 3 按钮释放 4 指针移动 5 滚轮
  if (ev->type == GDK_BUTTON_RELEASE) {
    e.code = 3u;
    // 按下事件副本随抬起释放（拖出起拖只在「按钮仍按下」时合法）
    if (wm_dnd_press != NULL) {
      gdk_event_free(wm_dnd_press);
      wm_dnd_press = NULL;
    }
  } else {
    e.code = 2u; // 双击对上层同样先是一次按下，双击语义由上层按时间判
    if (ev->type == GDK_BUTTON_PRESS && ev->button == 1) {
      // 系统级拖出（W23b）要在指针 Move 处置里起拖——那已不在 GTK 派发栈内，
      // gtk_get_current_event() 取不到；按下那一刻把事件 copy 一份存档。
      // 每次按下都覆盖：在窗外松手时收不到 release，旧存档会一路留着不发。
      if (wm_dnd_press != NULL) {
        gdk_event_free(wm_dnd_press);
      }
      wm_dnd_press = gdk_event_copy((GdkEvent *)ev);
    }
  }
  e.x = (gint32)ev->x;
  e.y = (gint32)ev->y;
  e.dx = ev->button;
  e.mods = wm_mods(ev->state);
  wm_push(w, &e);
  return TRUE;
}

static gboolean wm_on_motion(GtkWidget *widget, GdkEventMotion *ev,
                             gpointer data) {
  (void)widget;
  WmWindow *w = (WmWindow *)data;
  // 左键仍按着时刷新「起拖现场」：`gtk_drag_begin_with_coordinates` 拿这份事件
  // 的时间戳去抓指针，还按着按下那一刻的旧事件去抓会抓空（真机表现=要拖两次才
  // 拖得出来）。存档随每次带键移动换成了新鲜的那一条。
  if (wm_dnd_press != NULL && (ev->state & GDK_BUTTON1_MASK) != 0) {
    gdk_event_free(wm_dnd_press);
    wm_dnd_press = gdk_event_copy((GdkEvent *)ev);
  }
  WmEv e;
  memset(&e, 0, sizeof(e));
  e.code = 4u;
  e.x = (gint32)ev->x;
  e.y = (gint32)ev->y;
  e.mods = wm_mods(ev->state);
  wm_push(w, &e);
  return TRUE;
}

static gboolean wm_on_scroll(GtkWidget *widget, GdkEventScroll *ev,
                             gpointer data) {
  (void)widget;
  WmWindow *w = (WmWindow *)data;
  WmEv e;
  memset(&e, 0, sizeof(e));
  e.code = 5u;
  e.x = (gint32)ev->x;
  e.y = (gint32)ev->y;
  e.dy = ev->direction == GDK_SCROLL_UP ? 1
                                       : (ev->direction == GDK_SCROLL_DOWN ? -1
                                                                           : 0);
  e.dx = ev->direction == GDK_SCROLL_LEFT
      ? 1
      : (ev->direction == GDK_SCROLL_RIGHT ? -1 : 0);
  {
    double sdx = 0.0;
    double sdy = 0.0;
    if (gdk_event_get_scroll_deltas((GdkEvent *)ev, &sdx, &sdy)) {
      e.dx_f = sdx;
      e.dy_f = sdy;
    } else {
      e.dx_f = e.dx;
      e.dy_f = e.dy;
    }
  }
  e.mods = wm_mods(ev->state);
  wm_push(w, &e);
  return TRUE;
}

// 窗口被 WM/GTK 销毁时必须清空句柄：否则 present 会 queue_draw 到悬垂 widget
// （实测刷一串 gtk_widget_queue_draw: assertion 'GTK_IS_WIDGET' failed）
static void wm_on_destroy(GtkWidget *widget, gpointer data) {
  (void)widget;
  WmWindow *w = (WmWindow *)data;
  w->window = NULL;
  w->area = NULL;
  w->pending = NULL;
  w->need_draw = 0;
  w->closing = 1; // 窗口没了也等于该退出了
  // L1 子窗口随父窗口在 X 侧一起没了：这里只清 XID 防悬垂，绝不能再
  // XDestroyWindow（BadWindow）
  w->l1_child = 0;
}

static gboolean wm_on_delete(GtkWidget *window, GdkEvent *event, gpointer data) {
  (void)window;
  (void)event;
  WmWindow *w = (WmWindow *)data;
  w->closing = 1;
  return TRUE; // 不在此处销毁：先停派发、再拆对象由 MoonBit 侧驱动
}

int wm_init(void) {
  static int argc = 0;
  char **argv = NULL;
  if (!gtk_init_check(&argc, &argv)) {
    return 0; // 没有可用的显示服务，MoonBit 侧据此降级
  }
  return 1;
}

static gboolean wm_on_map(GtkWidget *widget, GdkEvent *ev, gpointer data);

int64_t wm_window_new(int width, int height, const char *title) {
  // 槽位复用：窗口多开多关（附窗反复开合）不能把 32 个槽吃光。判据是 area 为空
  // ——建窗时必设、wm_close 里 memset 清零，于是拆过的槽与从没用过的槽同样可取。
  int id = 0;
  for (int i = 1; i < WM_MAX_WINDOWS; i++) {
    if (wm_windows[i].area == NULL) {
      id = i;
      break;
    }
  }
  if (id == 0) {
    return 0;
  }
  if (id >= wm_next_id) {
    wm_next_id = id + 1;
  }
  WmWindow *w = &wm_windows[id];
  w->width = width > 1 ? width : 1;
  w->height = height > 1 ? height : 1;
  w->window = gtk_window_new(GTK_WINDOW_TOPLEVEL);
  // 背景透视要 32 位 visual，而 visual 只能在 realize **之前**选上（realize 后
  // 再设是空操作）；所以建窗时就选好，不能等 set_transparent_bg 来了再补。
  // 没有合成器时 alpha 被忽略、观感与不选它一致，故无需探测合成器。
  {
    GdkScreen *screen = gtk_window_get_screen(GTK_WINDOW(w->window));
    GdkVisual *rgba = screen != NULL ? gdk_screen_get_rgba_visual(screen) : NULL;
    if (rgba != NULL) {
      gtk_widget_set_visual(w->window, rgba);
    }
  }
  gtk_window_set_title(GTK_WINDOW(w->window), title ? title : "MoonBit");
  gtk_window_set_default_size(GTK_WINDOW(w->window), w->width, w->height);
  w->area = gtk_drawing_area_new();
  gtk_widget_set_can_focus(w->area, TRUE);
  GdkWindow *top = gtk_widget_get_window(w->window);
  (void)top; // realized 之后再设事件掩码
  gtk_widget_add_events(w->area, GDK_KEY_PRESS_MASK | GDK_KEY_RELEASE_MASK |
                                   GDK_BUTTON_PRESS_MASK |
                                   GDK_BUTTON_RELEASE_MASK |
                                   GDK_POINTER_MOTION_MASK |
                                   GDK_SCROLL_MASK);
  // 结构：窗口 → GtkOverlay →{ 主件=绘制区，覆盖件=摆原生子件的 GtkFixed }。
  // 为什么不用「窗口→GtkFixed→绘制区」：Fixed 不拉伸子件，只能把绘制区的
  // size_request 顶到窗口大小，而那是**最小尺寸**，会顺着 Fixed→Window 传回 WM
  // 再把窗撑大一点——拖着右边沿放大时自激，每轮比上一轮宽，松手也不停；
  // libyue 在 window_gtk.cc 里正是靠「清掉 size_request 否则窗口会有最小尺寸」
  // 躲这件事，而它的内容件是 GtkBox 拉伸的，本栈要绝对摆位所以用 Overlay。
  // 绘制区是主件，GtkBin 一定给它整窗尺寸，于是全树不再有任何 size_request。
  GtkWidget *ov = gtk_overlay_new();
  gtk_container_add(GTK_CONTAINER(w->window), ov);
  gtk_container_add(GTK_CONTAINER(ov), w->area);
  w->fixed = gtk_fixed_new();
  // 覆盖件要铺满整窗才裁不掉里面的原生子件：FILL + expand 是 GtkOverlay 的口径
  gtk_widget_set_halign(w->fixed, GTK_ALIGN_FILL);
  gtk_widget_set_valign(w->fixed, GTK_ALIGN_FILL);
  gtk_widget_set_hexpand(w->fixed, TRUE);
  gtk_widget_set_vexpand(w->fixed, TRUE);
  gtk_overlay_add_overlay(GTK_OVERLAY(ov), w->fixed);
  // **必须穿透**：GtkOverlay 默认把落在覆盖件区域的输入路由给覆盖件本身，铺满
  // 整窗就等于把自绘区的点击与滚轮全截了（实测：native-app 里按钮点不动、滚轮
  // 不滚）。TRUE = 事件落到主件；webview 自己有 GdkWindow，照常收它那块的事件。
  gtk_overlay_set_overlay_pass_through(GTK_OVERLAY(ov), w->fixed, TRUE);
  g_signal_connect(w->area, "realize", G_CALLBACK(wm_on_realize), w);
  g_signal_connect(w->area, "focus-in-event", G_CALLBACK(wm_on_area_focus_in), w);
  g_signal_connect(w->area, "focus-out-event",
                   G_CALLBACK(wm_on_area_focus_out), w);
  g_signal_connect(w->area, "draw", G_CALLBACK(wm_on_draw), w);
  g_signal_connect(w->area, "size-allocate", G_CALLBACK(wm_on_size_allocate), w);
  g_signal_connect(w->area, "notify::scale-factor",
                   G_CALLBACK(wm_on_scale_notify), w);
  // map / 从最小化恢复：重配交换链并重放最近一帧（见 wm_on_map）
  g_signal_connect(w->window, "map-event", G_CALLBACK(wm_on_map), w);
  w->im = gtk_im_multicontext_new();
  // use_preedit 语义是「用 preedit 串做内联反馈」：TRUE（默认）才是自绘内联那一档，
  // 填 FALSE 会让输入法改用自带子窗且本环境一条 preedit 信号都不推（G0 实测读反过）
  gtk_im_context_set_use_preedit(w->im, TRUE);
  g_signal_connect(w->im, "commit", G_CALLBACK(wm_on_im_commit), w);
  g_signal_connect(w->im, "preedit-changed", G_CALLBACK(wm_on_preedit_changed), w);
  g_signal_connect(w->im, "preedit-start", G_CALLBACK(wm_on_preedit_start), w);
  g_signal_connect(w->im, "preedit-end", G_CALLBACK(wm_on_preedit_end), w);
  w->ev_head = 0;
  w->ev_count = 0;
  memset(&w->last, 0, sizeof(WmEv));
  g_signal_connect(w->window, "delete-event", G_CALLBACK(wm_on_delete), w);
  g_signal_connect(w->window, "destroy", G_CALLBACK(wm_on_destroy), w);
  // 按键挂到「焦点控件」而不是顶层窗口：这是 G0 探针用真机定下来的挂法
  // （见 docs/zh/adaptation.md「G0 输入法探针纯通道」条——挂窗口层会让事件顺序
  // 与消费判定都不对，输入法接管后尤其明显）。失焦的 area 不接键。
  g_signal_connect(w->area, "key-press-event", G_CALLBACK(wm_on_key), w);
  g_signal_connect(w->area, "key-release-event", G_CALLBACK(wm_on_key), w);
  g_signal_connect(w->area, "button-press-event", G_CALLBACK(wm_on_button), w);
  g_signal_connect(w->area, "button-release-event", G_CALLBACK(wm_on_button),
                   w);
  g_signal_connect(w->area, "motion-notify-event", G_CALLBACK(wm_on_motion),
                   w);
  g_signal_connect(w->area, "scroll-event", G_CALLBACK(wm_on_scroll), w);
  return (int64_t)id;
}

void wm_show(int64_t id) {
  if (id <= 0 || id >= WM_MAX_WINDOWS) {
    return;
  }
  WmWindow *w = &wm_windows[id];
  if (w->window != NULL) {
    if (w->hidden) {
      // 重 map 前先把位置设回 hide 前的原点：XWithdrawWindow 撤管后重新 map，
      // WM 会重新摆放（W23 验收=唤回原位）
      gtk_window_move(GTK_WINDOW(w->window), w->hidden_x, w->hidden_y);
      w->hidden = 0;
      w->shown_ev = 1; // 首次显示不发，只有隐藏过的窗才有「唤回」
    }
    if (w->popup && !w->want_focus) {
      // 菜单/下拉类弹层延迟显示：show 时内容还没 mount，立刻 map 会先露出
      // 空窗（真机症状：菜单出现瞬间闪现/空白），且不向 WM 要焦点——键盘
      // （↑↓/回车/Esc）全程归 owner 触发件。等首帧内容 present 后再 map。
      w->pending_show = 1;
    } else {
      gtk_widget_show_all(w->window);
      gtk_widget_grab_focus(w->area);
      if (w->popup) {
        // 弹层向 WM 要输入焦点：grab_focus 只管应用内焦点，WM 不给焦点则
        // focus-in 永不到来——「失焦即收起」不触发、旧弹层越叠越多（真机读数：
        // 菜单右侧灰柱正是没关掉的上一扇宽窗）。present 走 _NET_ACTIVE_WINDOW
        // 请求，X11 下再补一条 gdk_window_focus 兜底。
        gtk_window_present(GTK_WINDOW(w->window));
        GdkWindow *gw = gtk_widget_get_window(w->window);
        if (gw != NULL) {
          gdk_window_focus(gw, GDK_CURRENT_TIME);
        }
      }
    }
    // 必须把 map 请求推出去并跑一轮就绪事件：GDK 输出缓冲不 flush 的话，
    // X 服务端收不到 map，poll 就只能等到超时（实测 frames=0 的原因）。
    gdk_display_flush(gdk_display_get_default());
    while (gtk_events_pending()) {
      gtk_main_iteration_do(FALSE);
    }
    wm_mark_draw(w);
  }
}

/* 弹层首帧内容就绪后真正 map：菜单类只 show_all（不激活，键盘归 owner），
 * 对话框类照常抢焦点（输入框要打字）。 */
static void wm_popup_materialize(WmWindow *w) {
  if (!w->pending_show || w->window == NULL) {
    return;
  }
  w->pending_show = 0;
  gtk_widget_show_all(w->window);
  if (w->want_focus) {
    gtk_widget_grab_focus(w->area);
    gtk_window_present(GTK_WINDOW(w->window));
    GdkWindow *gw = gtk_widget_get_window(w->window);
    if (gw != NULL) {
      gdk_window_focus(gw, GDK_CURRENT_TIME);
    }
  }
  gdk_display_flush(gdk_display_get_default());
  while (gtk_events_pending()) {
    gtk_main_iteration_do(FALSE);
  }
  wm_mark_draw(w); // 显示后再补一帧：上屏时序不依赖任何平台回调
}

/* 请求该窗下一帧重画：原生弹层 mount 内容后调（show 时内容还没挂上，
 * 首帧画的是空框；不进这条通道，弹层重开要等鼠标事件才出内容）。 */
void wm_window_request_redraw(int64_t id) {
  if (id <= 0 || id >= WM_MAX_WINDOWS) {
    return;
  }
  WmWindow *w = &wm_windows[id];
  if (w->area != NULL) {
    gtk_widget_queue_draw(w->area);
  }
}

int wm_take_repaint_request(int64_t id) {
  (void)id;
  return 0;
}

int wm_l1_health(int64_t id) {
  (void)id;
  return 0;
}

/* 隐藏驻留（W23）：gtk_widget_hide 撤 map + XWithdrawWindow 向 WM 撤管。
 * 语义区别于 XIconifyWindow（最小化进任务栏），这里是完全消失、进程照活。
 * 只在 X11 会话生效（本主链路口径）；幂等：已隐藏再调直接返回。 */
void wm_hide(int64_t id) {
  if (id <= 0 || id >= WM_MAX_WINDOWS) {
    return;
  }
  WmWindow *w = &wm_windows[id];
  if (w->window == NULL || w->hidden) {
    return;
  }
  gint x = 0;
  gint y = 0;
  GdkWindow *gw = gtk_widget_get_window(w->window);
  if (gw != NULL) {
    gdk_window_get_origin(gw, &x, &y); // 顶层窗 get_position 恒 (0,0)，问 GdkWindow
  }
  w->hidden_x = x;
  w->hidden_y = y;
  w->hidden = 1;
  w->hidden_ev = 1;
  gtk_widget_hide(w->window);
  if (gw != NULL && GDK_IS_X11_DISPLAY(gdk_display_get_default())) {
    XWithdrawWindow(gdk_x11_get_default_xdisplay(), gdk_x11_window_get_xid(gw),
                    DefaultScreen(gdk_x11_get_default_xdisplay()));
  }
  gdk_display_flush(gdk_display_get_default());
}

int wm_is_hidden(int64_t id) {
  if (id <= 0 || id >= WM_MAX_WINDOWS) {
    return 0;
  }
  return wm_windows[id].hidden;
}

/* W33 窗口透明度（0–255，255=不透明）。GTK/X11 走 gdk_window_set_opacity（需合成器）。 */
void wm_set_opacity(int64_t id, int alpha) {
  if (id <= 0 || id >= WM_MAX_WINDOWS) return;
  WmWindow *w = &wm_windows[id];
  if (w->window == NULL) return;
  GdkWindow *gw = gtk_widget_get_window(GTK_WIDGET(w->window));
  if (gw == NULL) return;
  double a = (alpha <= 0) ? 0.0 : ((alpha >= 255) ? 1.0 : (alpha / 255.0));
  gdk_window_set_opacity(gw, a);
}

/* 窗口类型档位：0=normal 1=desktop 2=dock */
static void wm_apply_type(GtkWindow *win, GdkWindow *gw, int kind) {
  GdkWindowTypeHint hint = GDK_WINDOW_TYPE_HINT_NORMAL;
  const char *name = "_NET_WM_WINDOW_TYPE_NORMAL";
  switch (kind) {
    case 1:
      hint = GDK_WINDOW_TYPE_HINT_DESKTOP;
      name = "_NET_WM_WINDOW_TYPE_DESKTOP";
      break;
    case 2:
      hint = GDK_WINDOW_TYPE_HINT_DOCK;
      name = "_NET_WM_WINDOW_TYPE_DOCK";
      break;
    default:
      break;
  }
  gtk_window_set_type_hint(win, hint);
  GdkDisplay *disp = gdk_display_get_default();
  if (gw == NULL || !GDK_IS_X11_DISPLAY(disp)) {
    return; // Wayland 无 _NET_WM_WINDOW_TYPE 概念，只留 GDK 提示
  }
  Display *dpy = gdk_x11_get_default_xdisplay();
  Window xid = gdk_x11_window_get_xid(gw);
  Atom type = XInternAtom(dpy, "_NET_WM_WINDOW_TYPE", False);
  Atom value = XInternAtom(dpy, name, False);
  XChangeProperty(dpy, xid, type, XA_ATOM, 32, PropModeReplace,
                  (unsigned char *)&value, 1);
}

/* EWMH 状态客户端消息：请窗口管理器改它自己的内部栈
 * （action：0=REMOVE 1=ADD 2=TOGGLE）。合成器运行期的画序按 WM 的窗口列表排，
 * 客户端直接改 _NET_WM_STATE 属性或 XLowerWindow 只影响 X 侧（map 时的读值与
 * 输入栈），WM 不重新排——必须走这条消息。 */
static void wm_send_state(Display *dpy, Window xid, long action,
                          const char *state_name) {
  XEvent ev;
  memset(&ev, 0, sizeof(ev));
  ev.xclient.type = ClientMessage;
  ev.xclient.window = xid;
  ev.xclient.message_type = XInternAtom(dpy, "_NET_WM_STATE", False);
  ev.xclient.format = 32;
  ev.xclient.data.l[0] = action;
  ev.xclient.data.l[1] = XInternAtom(dpy, state_name, False);
  ev.xclient.data.l[2] = 0;
  ev.xclient.data.l[3] = 1; // source: application
  XSendEvent(dpy, RootWindow(dpy, DefaultScreen(dpy)), False,
             SubstructureRedirectMask | SubstructureNotifyMask, &ev);
  XFlush(dpy);
}

/* W34 窗口层级：0=normal 1=desktop(图标下) 2=always-on-top 3=dock
 * 4=desktop-widget(图标上、普通窗口下，本窗自己收事件)
 *
 * 窗口类型是 map 时读的，对已映射窗改属性 WM 不重新分层——类型档切换一律走
 * 「unmap → 挂新类型 → 原位 remap」；_NET_WM_STATE 是运行期可读的，但画序归
 * WM 的内部栈管，所以要再发一条状态客户端消息。
 * 桌面两档的类型分工：图标下走 DESKTOP 型（挤到 nemo 图标窗之前，事件归桌面），
 * 图标上走 NORMAL 型 + BELOW 态（普通层栈底 = 桌面层之上，本窗照收键鼠）。
 * Dock 档同样保持 NORMAL 型：面板身份全部由 _NET_WM_STATE 显式声明
 * （ABOVE + SKIP_TASKBAR + SKIP_PAGER + STICKY），不借 TYPE_DOCK——换类型会让 WM
 * 顺手摘掉装饰、并把窗口逐出焦点列表，而外观该由用户的窗口设置说了算。 */
void wm_set_layer(int64_t id, int layer) {
  if (id <= 0 || id >= WM_MAX_WINDOWS) return;
  WmWindow *w = &wm_windows[id];
  if (w->window == NULL) return;
  GtkWindow *win = GTK_WINDOW(w->window);
  int desktop = (layer == 1 || layer == 4);
  // 面板身份（不进任务栏、不进窗口列表、跨视口常驻）三档一起要
  int panel = (layer == 1 || layer == 3 || layer == 4);
  // 只有「图标下」需要换窗口类型（TYPE_DESKTOP 才压得到图标之下）。Dock 档
  // 不再借类型表达身份：换 TYPE_DOCK 会连带让 WM 摘掉装饰、不给键盘焦点，
  // 而外观归用户的窗口设置管，本档不越俎代庖——身份改由 _NET_WM_STATE 显式声明。
  int kind = (layer == 1) ? 1 : 0;
  gtk_window_set_keep_below(win, desktop ? TRUE : FALSE);
  gtk_window_set_keep_above(win, (layer == 2 || layer == 3) ? TRUE : FALSE);
  gtk_window_set_skip_taskbar_hint(win, panel ? TRUE : FALSE);
  gtk_window_set_skip_pager_hint(win, panel ? TRUE : FALSE);
  GdkWindow *gw = gtk_widget_get_window(w->window);
  GdkDisplay *disp = gdk_display_get_default();
  wm_apply_type(win, gw, kind);
  if (gw == NULL || !GDK_IS_X11_DISPLAY(disp)) {
    return;
  }
  Display *dpy = gdk_x11_get_default_xdisplay();
  Window xid = gdk_x11_window_get_xid(gw);
  if (xid == 0) {
    return;
  }
  if (w->hidden) {
    XFlush(dpy); // 未映射：类型与状态已挂在属性上，等 wm_show 的 map 生效
    return;
  }
  gint x = 0;
  gint y = 0;
  gdk_window_get_origin(gw, &x, &y);
  gtk_widget_hide(w->window);
  gdk_display_flush(disp);
  XSync(dpy, False); // 让 unmap 真正进服务端，再改类型
  wm_apply_type(win, gw, kind);
  XFlush(dpy);
  gtk_window_move(win, x, y); // 重 map 后 WM 会重新摆放，先归位
  gtk_widget_show(w->window);
  gdk_display_flush(disp);
  while (gtk_events_pending()) {
    gtk_main_iteration_do(FALSE);
  }
  // 画序按 WM 的内部栈排，客户端的 lower 只动 X 输入栈：状态一律请 WM 改，
  // 图标下档再把输入栈也压低，桌面才收得到点击。
  wm_send_state(dpy, xid, desktop ? 1 : 0, "_NET_WM_STATE_BELOW");
  wm_send_state(dpy, xid, (layer == 2 || layer == 3) ? 1 : 0,
                "_NET_WM_STATE_ABOVE");
  wm_send_state(dpy, xid, panel ? 1 : 0, "_NET_WM_STATE_SKIP_TASKBAR");
  wm_send_state(dpy, xid, panel ? 1 : 0, "_NET_WM_STATE_SKIP_PAGER");
  wm_send_state(dpy, xid, panel ? 1 : 0, "_NET_WM_STATE_STICKY");
  if (layer == 1) {
    gdk_window_lower(gw);
  }
  gdk_display_flush(disp);
  XSync(dpy, False);
  while (gtk_events_pending()) {
    gtk_main_iteration_do(FALSE);
  }
  XSync(dpy, False);
  gtk_widget_grab_focus(w->area);
  wm_mark_draw(w);
}

/* 前置声明：wm_set_transparent_bg / wm_set_click_through 先于定义处使用
 * （W-CT2 命中形态同步，定义在下方帧泵邻域）。 */
static void wm_ct2_sync(WmWindow *w);

/* W33 背景透视（GTK 档）：app_paintable 关掉 GTK 自己的底色绘制，visual 已在
 * 建窗时选定 32 位（见 wm_window_new），于是帧里 a=0 的像素真的透出下层。
 * 只切 paintable 是不够的：visual 不是 RGBA 时 GTK 直接把 alpha 丢掉，
 * 而 visual 又只能在 realize 前选——这就是本档「接了却没效果」的那半条。 */
/* 返回档：0=已应用 1=平台无此能力（对齐 Win32 支的透明底返回口径）。 */
int wm_set_transparent_bg(int64_t id, int on) {
  if (id <= 0 || id >= WM_MAX_WINDOWS) return 1;
  WmWindow *w = &wm_windows[id];
  if (w->window == NULL) return 1;
  w->trans_want = on ? 1 : 0;
  gtk_widget_set_app_paintable(w->window, on ? TRUE : FALSE);
  // 切完要重画一次：GTK 不会因为 paintable 变了就自己把旧底清掉
  gtk_widget_queue_draw(w->window);
  wm_mark_draw(w);
  wm_ct2_sync(w); // 透视开关切命中形态（W-CT2）
  return 0;
}

/* 点击穿透（W-CT）：XShape 空输入形状让整窗对鼠标让路（与 L1 子窗口同一
 * 手法），恢复时用整窗矩形重打输入形状。X11-only——Wayland 下没有 X11
 * 连接回 Unsupported；shape.h 没编进（WM_L1_XSHAPE 未定义）同 Unsupported。 */
int wm_set_click_through(int64_t id, int on) {
  if (id <= 0 || id >= WM_MAX_WINDOWS) return 1;
  WmWindow *w = &wm_windows[id];
  if (w->window == NULL) return 1;
#ifndef WM_L1_XSHAPE
  (void)on;
  return 1;
#else
  GdkDisplay *gd = gdk_display_get_default();
  if (gd == NULL) return 1;
  Display *d = gdk_x11_get_default_xdisplay();
  if (d == NULL) return 1; // Wayland：无 X11 连接
  GdkWindow *gw = gtk_widget_get_window(w->window);
  if (gw == NULL) return 1; // 未 realize
  int ev_base = 0, err_base = 0;
  if (XShapeQueryExtension(d, &ev_base, &err_base) == 0) return 1;
  Window xid = gdk_x11_window_get_xid(gw);
  w->ct_want = on ? 1 : 0;
  if (on) {
    XShapeCombineRectangles(d, xid, ShapeInput, 0, 0, NULL, 0, ShapeSet,
                            Unsorted);
    w->ct2_mode = 2;
  } else {
    // 关掉整窗穿透：若这窗开着透明档，逐像素命中即刻接管（restore 形态
    // 交给下一拍 sync；无帧时先回整窗，帧到了 present 再细打）
      w->ct2_mode = 0;
      if (w->trans_want && w->pending != NULL) {
        wm_ct2_sync(w);
      } else {
        // X shape 收物理像素：逻辑值直传在缩放档下只有左上角可点
        XRectangle r;
        r.x = 0;
        r.y = 0;
        r.width = (unsigned short)wm_gtk_phys(w, w->width);
        r.height = (unsigned short)wm_gtk_phys(w, w->height);
        XShapeCombineRectangles(d, xid, ShapeInput, 0, 0, &r, 1, ShapeSet,
                                Unsorted);
      }
    }
  XFlush(d);
  return 0;
#endif
}

/* 逐像素命中（W-CT2）：透明档窗按帧 alpha 生成 input region——a=0 的洞点
 * 穿到下层，可见像素照常收交互（与 Win ULW 的系统命中语义对齐）。行扫描
 * 找 a>0 区间、与上一行同区间矩形纵向合并；矩形数超上限回退整窗（内容基本
 * 铺满时逐像素没有意义，region 复杂度也省了）。X11-only，与整窗穿透同门。 */
#define WM_CT2_MAX_RECTS 256

// 扫描 pending 帧（预乘 BGRA，alpha 在每像素第 4 字节）。回矩形数；-1 = 超
// 上限（调用方回退整窗）。
static int wm_ct2_build(WmWindow *w, XRectangle *out, int cap) {
  int pw = w->pending_w, ph = w->pending_h;
  const unsigned char *pix = w->pending;
  if (pix == NULL || pw < 1 || ph < 1) {
    return 0;
  }
  int n = 0;
  for (int y = 0; y < ph; y++) {
    const unsigned char *row = pix + (size_t)y * (size_t)pw * 4;
    int x = 0;
    while (x < pw) {
      if (row[(size_t)x * 4 + 3] == 0) {
        x++;
        continue;
      }
      int x0 = x;
      while (x < pw && row[(size_t)x * 4 + 3] != 0) {
        x++;
      }
      int merged = 0;
      for (int i = n - 1; i >= 0; i--) {
        if (out[i].y + out[i].height == y && out[i].x == x0 &&
            out[i].width == (unsigned short)(x - x0)) {
          out[i].height = (unsigned short)(out[i].height + 1);
          merged = 1;
          break;
        }
      }
      if (!merged) {
        if (n >= cap) {
          return -1;
        }
        out[n].x = (short)x0;
        out[n].y = (short)y;
        out[n].width = (unsigned short)(x - x0);
        out[n].height = 1;
        n++;
      }
    }
  }
  return n;
}

// 按当前意图打 input region：整窗穿透 > 透明档逐像素 > 整窗恢复。每帧帧变
// 后调（逐像素 region 要跟帧走）；形态没变且不是逐像素时跳过重打。
static void wm_ct2_sync(WmWindow *w) {
#ifndef WM_L1_XSHAPE
  (void)w;
#else
  if (w->window == NULL) return;
  GdkDisplay *gd = gdk_display_get_default();
  if (gd == NULL) return;
  Display *d = gdk_x11_get_default_xdisplay();
  if (d == NULL) return;
  GdkWindow *gw = gtk_widget_get_window(w->window);
  if (gw == NULL) return;
  int ev_base = 0, err_base = 0;
  if (XShapeQueryExtension(d, &ev_base, &err_base) == 0) return;
  Window xid = gdk_x11_window_get_xid(gw);
  if (w->ct_want) {
    return; // 整窗穿透已打（wm_set_click_through），不抢
  }
  if (w->trans_want && w->pending != NULL) {
    XRectangle rects[WM_CT2_MAX_RECTS];
    int n = wm_ct2_build(w, rects, WM_CT2_MAX_RECTS);
    if (n < 0) {
      // 超上限回退整窗：矩形与逐像素档同走物理口径
      XRectangle r;
      r.x = 0;
      r.y = 0;
      r.width = (unsigned short)wm_gtk_phys(w, w->width);
      r.height = (unsigned short)wm_gtk_phys(w, w->height);
      XShapeCombineRectangles(d, xid, ShapeInput, 0, 0, &r, 1, ShapeSet,
                              Unsorted);
      w->ct2_mode = 0;
    } else if (n == 0) {
      // 全透明帧：等效整窗穿透
      XShapeCombineRectangles(d, xid, ShapeInput, 0, 0, NULL, 0, ShapeSet,
                              Unsorted);
      w->ct2_mode = 2;
    } else {
      XShapeCombineRectangles(d, xid, ShapeInput, 0, 0, rects, n, ShapeSet,
                              Unsorted);
      w->ct2_mode = 1;
    }
    return;
  }
  if (w->ct2_mode != 0) {
    XRectangle r;
    r.x = 0;
    r.y = 0;
    r.width = (unsigned short)wm_gtk_phys(w, w->width);
    r.height = (unsigned short)wm_gtk_phys(w, w->height);
    XShapeCombineRectangles(d, xid, ShapeInput, 0, 0, &r, 1, ShapeSet,
                            Unsorted);
    w->ct2_mode = 0;
  }
#endif
}

void wm_size(int64_t id, int32_t *out_w, int32_t *out_h) {
  if (id <= 0 || id >= WM_MAX_WINDOWS) {
    return;
  }
  WmWindow *w = &wm_windows[id];
  if (out_w != NULL) {
    *out_w = w->width;
  }
  if (out_h != NULL) {
    *out_h = w->height;
  }
}

// 键盘焦点现在在谁身上：0 = 本窗没有焦点（整窗失焦，切到别的应用/别的窗），
// 1 = 在绘制区，2 = 在本窗内的某个原生子件（webview）。
// 上层要这条是为了把两种「focus-out」分开：让位给本窗子件 = 用户点了别处，
// 该清掉自绘控件的焦点；整窗失焦 = 不该清，回到本窗时焦点照旧。
int wm_focus_owner(int64_t id) {
  if (id <= 0 || id >= WM_MAX_WINDOWS) {
    return 0;
  }
  WmWindow *w = &wm_windows[id];
  if (w->window == NULL) {
    return 0;
  }
  GtkWidget *f = gtk_window_get_focus(GTK_WINDOW(w->window));
  if (f == NULL) {
    return 0;
  }
  return f == w->area ? 1 : 2;
}

// 消费式取事件：1 = 需要重绘，2 = 尺寸变化（宽高已更新），3 = 请求关闭，
// 0 = 没有待处理事件。一次返回一个，MoonBit 侧循环取到 0 为止。
int wm_event(int64_t id) {
  if (id <= 0 || id >= WM_MAX_WINDOWS) {
    return 0;
  }
  WmWindow *w = &wm_windows[id];
  if (w->ev_count > 0) {
    return 4; // 有输入事件待取（wm_take_event）
  }
  if (w->closing) {
    w->closing = 0;
    return 3;
  }
  if (w->resized) {
    w->resized = 0;
    return 2;
  }
  if (w->focus_lost) {
    w->focus_lost = 0;
    return 5; // 失去键盘焦点（浮层收起用）
  }
  if (w->hidden_ev) {
    w->hidden_ev = 0;
    return 6; // 刚隐藏驻留（宿主据此清在途输入法组合串）
  }
  if (w->shown_ev) {
    w->shown_ev = 0;
    return 7; // 从隐藏驻留唤回
  }
  if (w->need_draw) {
    w->need_draw = 0;
    return 1;
  }
  return 0;
}

// ---- GPU present 档（L1）GTK 适配：surface 源 = 自管 X 子窗口；贴像素
// 路径（wm_on_draw 的 cairo）在 l1.on 时停手。共享核心在文件末「实现
// TU」段。 ----

#if defined(WM_L1_XSHAPE)

// L1 承载子窗口：present 到 GTK 顶层 GdkWindow 会被 GTK 每帧的整窗合成
// 贴图覆盖（窗口停在首帧，实测记录见 adaptation.md）。给 GPU 一扇 GTK
// 不绘制的子窗口——X 对父窗口的绘制被子窗口裁掉，present 内容得以留屏。
static void wm_l1_child_destroy(WmWindow *w) {
  if (w->l1_child != 0) {
    XDestroyWindow((Display *)gdk_x11_get_default_xdisplay(), w->l1_child);
    w->l1_child = 0;
  }
}

static int wm_l1_child_ensure(WmWindow *w) {
  if (w->l1_child != 0) {
    return 1;
  }
  GdkWindow *parent = gtk_widget_get_window(w->window);
  if (parent == NULL || w->width < 1 || w->height < 1) {
    return 0; // 未 realize / 0×0：不标记死，下帧再试
  }
  Display *dpy = (Display *)gdk_x11_get_default_xdisplay();
  Window pxid = gdk_x11_window_get_xid(parent);
  XWindowAttributes pa;
  if (XGetWindowAttributes(dpy, pxid, &pa) == 0) {
    return 0;
  }
  XSetWindowAttributes swa;
  memset(&swa, 0, sizeof swa);
  swa.override_redirect = True; // 不参与 WM
  swa.event_mask = 0;           // 不收事件（输入穿透由空 shape 保证）
  // 子窗是 X 原语，收物理像素：逻辑账本 × 因子，与 L1 surface 同口径——
  // 逻辑值直传在缩放档下只铺出窗口左上角
  int cw = wm_gtk_phys(w, w->width);
  int ch = wm_gtk_phys(w, w->height);
  if (cw < 1 || ch < 1) {
    return 0; // 未 realize / 0×0：不标记死，下帧再试
  }
  Window child =
      XCreateWindow(dpy, pxid, 0, 0, (unsigned)cw, (unsigned)ch,
                    0, pa.depth, InputOutput, pa.visual,
                    CWOverrideRedirect | CWEventMask, &swa);
  if (child == 0) {
    w->l1.dead = 1;
    return 0;
  }
  // 空输入形状：点击/键盘全落到父窗口，事件链一行不改；Shape 不可用则
  // 子窗口会变输入黑洞，本档整体不可用
  int ev_base = 0, err_base = 0;
  if (XShapeQueryExtension(dpy, &ev_base, &err_base) == 0) {
    XDestroyWindow(dpy, child);
    w->l1.dead = 1;
    return 0;
  }
  XShapeCombineRectangles(dpy, child, ShapeInput, 0, 0, NULL, 0, ShapeSet,
                          Unsorted);
  XMapWindow(dpy, child);
  XLowerWindow(dpy, child); // 原生子件（webview 等）保持在其上
  XFlush(dpy);
  w->l1_child = child;
  w->l1_child_w = cw;
  w->l1_child_h = ch;
  return 1;
}

// 子窗口几何跟住客户区，物理像素口径（surface 的释放/重配由共享核心按尺寸
// 自查）
static void wm_l1_child_sync(WmWindow *w) {
  if (w->l1_child == 0) {
    return;
  }
  int cw = wm_gtk_phys(w, w->width);
  int ch = wm_gtk_phys(w, w->height);
  if (w->l1_child_w == cw && w->l1_child_h == ch) {
    return;
  }
  XMoveResizeWindow((Display *)gdk_x11_get_default_xdisplay(), w->l1_child, 0,
                    0, (unsigned)cw, (unsigned)ch);
  w->l1_child_w = cw;
  w->l1_child_h = ch;
  XFlush((Display *)gdk_x11_get_default_xdisplay());
}

static int wm_l1_try(WmWindow *w, const unsigned char *rgba, int bw, int bh,
                     int dx, int dy, int dw, int dh) {
  // 非 X11 会话（Wayland 原生）没有 XID 可挂 surface——永久走 cairo
  // （Wayland 会话臂是后续批，方案「fallback 探测粒度」）
  if (!wm_l1_available() || w->l1.dead ||
      !GDK_IS_X11_DISPLAY(gdk_display_get_default())) {
    return 0;
  }
  // 逐像素透明档仍走 cairo（Win32 臂同口径）：透明档对 window 设
  // app_paintable，L1 子窗口是 opaque 的
  if (gtk_widget_get_app_paintable(w->window)) {
    return 0;
  }
  // 未 map（最小化/隐藏）：present 打在不可见的 surface 上会失败并把该窗标死；
  // 本帧交给 cairo 路径留帧，恢复由 map 事件重配 + 重放。
  if (!gtk_widget_get_mapped(w->window)) {
    return 0;
  }
  if (!wm_l1_child_ensure(w)) {
    return 0;
  }
  wm_l1_child_sync(w);
  if (!w->l1.on) {
    void *surf = wm_l1_surface_xlib(&w->l1, (void *)gdk_x11_get_default_xdisplay(),
                                    (uint64_t)w->l1_child);
    if (surf == NULL) {
      wm_l1_child_destroy(w);
      w->l1.dead = 1;
      return 0;
    }
    // L1 的 sw/sh 是 surface（客户区）物理尺寸：账本是逻辑单位，按窗级
    // 因子折算（位图 bw/bh 恒物理，两口径分离）——win 臂同口径
    int sw = wm_gtk_phys(w, w->width);
    int sh = wm_gtk_phys(w, w->height);
    if (sw < 1 || sh < 1) {
      return 0; // 0×0（最小化）：不标记死，下帧再试
    }
    int r = wm_l1_window_bind(&w->l1, surf, sw, sh, bw, bh);
    if (r != 1) {
      wm_l1_window_drop(&w->l1);
      wm_l1_child_destroy(w);
      w->l1.dead = 1;
      return 0;
    }
    w->l1.on = 1;
  }
  // 脏区逻辑折物理照 win 臂公式：终点与起点各自折算后取差，分母非整除时
  // 不丢行
  return wm_l1_window_present(
      &w->l1, rgba, bw, bh, wm_gtk_phys(w, w->width), wm_gtk_phys(w, w->height),
      wm_gtk_phys(w, dx), wm_gtk_phys(w, dy),
      wm_gtk_phys(w, dx + dw) - wm_gtk_phys(w, dx),
      wm_gtk_phys(w, dy + dh) - wm_gtk_phys(w, dy));
}

#else /* !WM_L1_XSHAPE：没编进 shape 头，本档不可用 */

static void wm_l1_child_destroy(WmWindow *w) {
  (void)w;
}

static int wm_l1_try(WmWindow *w, const unsigned char *rgba, int bw, int bh,
                     int dx, int dy, int dw, int dh) {
  (void)w;
  (void)rgba;
  (void)bw;
  (void)bh;
  (void)dx;
  (void)dy;
  (void)dw;
  (void)dh;
  return 0;
}

static void wm_l1_child_sync(WmWindow *w) {
  (void)w;
}

#endif

// map / 从最小化恢复：0×0 期间按规则跳过重配，这一拍补一次重配并把最近一帧
// 重放一次——静止内容（hello）不必等下一次应用绘制；随后标脏，内容已变的
// 窗照常补新帧。
static gboolean wm_on_map(GtkWidget *widget, GdkEvent *ev, gpointer data) {
  (void)widget;
  (void)ev;
  WmWindow *w = (WmWindow *)data;
  if (w->l1.on && w->pending != NULL && w->pending_w > 0 && w->pending_h > 0 &&
      w->width > 0 && w->height > 0) {
    wm_l1_child_sync(w);
    if (!wm_l1_window_repaint(&w->l1, w->pending, w->pending_w, w->pending_h,
                              wm_gtk_phys(w, w->width),
                              wm_gtk_phys(w, w->height))) {
      // 重配失败由共享核心标 dead：交 cairo 贴最近一帧
      gtk_widget_queue_draw(w->area);
    }
  }
  w->need_draw = 1;
  return FALSE;
}


// 把这一帧拷进后端自己的缓冲。原先 pending 直接指 MoonBit 的 Bitmap，
// 而贴像素发生在**下一次** draw 回调里——那之间 Bitmap 已经没人引用，
// GC 一收就是读已释放内存（症状正是使用者报的：多开一扇大窗/动起来的窗
// 时花屏、自绘区闪烁；expose 每次都会重读那个悬垂指针）。
static void wm_store_frame(WmWindow *w, const unsigned char *rgba, int width,
                           int height) {
  size_t need = (size_t)width * (size_t)height * (size_t)4;
  if (need == 0) {
    return;
  }
  if (w->backing_cap < need) {
    unsigned char *nb = (unsigned char *)realloc(w->backing, need);
    if (nb == NULL) {
      return;
    }
    w->backing = nb;
    w->backing_cap = need;
  }
  memcpy(w->backing, rgba, need);
  w->pending = w->backing;
  w->pending_w = width;
  w->pending_h = height;
}

WmL1 *wm_l1_slot(int64_t id) {
  if (id <= 0 || id >= WM_MAX_WINDOWS || wm_windows[id].area == NULL) {
    return NULL;
  }
  return &wm_windows[id].l1;
}

void wm_present(int64_t id, const unsigned char *rgba, int width, int height,
                int dx, int dy, int dw, int dh) {
  if (id <= 0 || id >= WM_MAX_WINDOWS) {
    return;
  }
  WmWindow *w = &wm_windows[id];
  if (w->area == NULL || rgba == NULL || width < 1 || height < 1) {
    return;
  }
  // 帧先落进后端缓冲：L1 路径也要留最近一帧（map/恢复时重放），cairo 路径
  // 本就要它来贴像素——真正的贴像素在下一次 draw 回调里，那时窗口一定活着、
  // 数据也一定还活着。
  wm_store_frame(w, rgba, width, height);
  // 透明档的逐像素 input region 要跟帧走（W-CT2）：帧数据落定后重打
  wm_ct2_sync(w);
  // GPU 档（L1）：Bitmap 上传纹理 → 全屏 quad → swapchain present。返回 0
  // （没挂上/本帧失败）时逐字回退下面的 cairo 路径——贴的还是同一份
  // Bitmap，逐像素一致。
  if (wm_l1_try(w, rgba, width, height, dx, dy, dw, dh)) {
    wm_popup_materialize(w);
    return;
  }
  // 脏区跟随（滚动帧只贴视口条带）：draw 回调的 cairo 自带 damage 裁剪，
  // queue_draw_area 比整窗 queue_draw 少一整窗的 cairo 重贴
  if (dx >= 0 && dw > 0 && dh > 0) {
    gtk_widget_queue_draw_area(w->area, dx, dy, dw, dh);
  } else {
    gtk_widget_queue_draw(w->area);
  }
  // draw 信号要主循环迭代才派发，而本栈的泵只在**下一拍 wait** 里 pump、且
  // 仅 fd 就绪才跑迭代——timer 到期/poll 超时那拍 ready=0 不 pump，帧就一直
  // 躺在队列里等下一个 X 事件（真机症状：点击后数字 ~1s 才跳、键盘回显停在
  // 第一条）。把「帧已就绪」当急务：当场非阻塞派发一轮（上限防意外重入）。
  // 迭代里可能重入 button/key handler——事件照旧入本窗队列，下一拍照常抽。
  for (int i = 0; i < 8 && gtk_events_pending(); i++) {
    gtk_main_iteration_do(FALSE);
  }
  wm_popup_materialize(w);
}

static void wm_dnd_session_clear(void); // 定义见「系统级拖放」节
static int wm_dnd_active_slot;          // 拖入会话归属窗（0 = 无，定义同上）

void wm_close(int64_t id) {
  if (id <= 0 || id >= WM_MAX_WINDOWS) {
    return;
  }
  WmWindow *w = &wm_windows[id];
  // 归属本窗的原生子件槽一起清：容器随窗口销毁，槽位必须空出来，
  // 否则能力层拿着悬垂的 GtkWidget 指针继续画就是段错误
  for (int i = 1; i < WM_MAX_SURFACES; i++) {
    if (wm_surfaces[i].container != NULL && wm_surfaces[i].window_id == id) {
      memset(&wm_surfaces[i], 0, sizeof(WmSurface));
    }
  }
  // 已被 WM 销毁过则 window 为 NULL，只清记录即可
  if (w->window != NULL) {
    wm_l1_child_destroy(w); // 趁 XID 有效先拆 L1 承载子窗口
    gtk_widget_destroy(w->window);
    w->window = NULL;
    w->area = NULL;
  }
  w->pending = NULL;
  // GPU present 档的每窗对象跟着释放（进程级 instance/device/管线不随窗
  // 释放，进程退出时由 OS/驱动收拾）
  wm_l1_window_drop(&w->l1);
  // 帧缓冲是后端 malloc 的，槽位复用前必须还掉（memset 只会把指针清没、
  // 留下泄漏，下一扇窗复用同一槽时 cap 也一起归零）
  free(w->backing);
  // 拖放挂接与按下事件副本随窗口一起清（信号挂在 window 上、销毁即断）
  if (wm_dnd_active_slot == (int)id) {
    wm_dnd_session_clear();
  }
  if (wm_dnd_press != NULL) {
    gdk_event_free(wm_dnd_press);
    wm_dnd_press = NULL;
  }
  w->dnd_dest_on = 0;
  memset(w, 0, sizeof(WmWindow));
}

// ---- 原生子件通道（方案 §4.7）----
// 语义：子件不被 Painter 绘制、恒覆盖在自绘像素之上、不吃 clip_rect；
// 矩形由 yoga 布局算出后按窗口内容坐标给过来，DPI 换算在后端。

int64_t wm_surface_new(int64_t window_id, int kind, int x, int y, int w,
                       int h) {
  if (window_id <= 0 || window_id >= WM_MAX_WINDOWS) {
    return 0;
  }
  WmWindow *win = &wm_windows[window_id];
  if (win->fixed == NULL) {
    return 0;
  }
  int sid = 0;
  for (int i = 1; i < WM_MAX_SURFACES; i++) {
    if (wm_surfaces[i].container == NULL) {
      sid = i;
      break;
    }
  }
  if (sid == 0) {
    return 0;
  }
  GtkWidget *c = gtk_fixed_new();
  gtk_fixed_put(GTK_FIXED(win->fixed), c, x, y);
  gtk_widget_set_size_request(c, w > 1 ? w : 1, h > 1 ? h : 1);
  gtk_widget_show_all(c);
  // 挂原生子件的窗退回 cairo 呈现：L1 承载子窗口是自管 X 子窗口，与 webview
  // 的原生窗口共存时网页不出像素（2026-11-06 探针：L1 子窗口在 → 网页区显 L1
  // 底色，unmap/destroy 后立即恢复；顺序是「webview 先建、L1 后建」才正常，
  // 而示例是首帧后才建 webview）。子件在的窗不存在回 GPU 的场景，直接永久
  // 回退：拆掉已建的子窗口，下一帧 cairo 补画（wm_on_draw 见 pending 为空会
  // 置 need_draw 请 MoonBit 重画）。
  wm_l1_child_destroy(win);
  wm_l1_window_drop(&win->l1);
  win->l1.dead = 1;
  if (win->area != NULL) {
    gtk_widget_queue_draw(win->area);
  }
  wm_surfaces[sid].container = c;
  wm_surfaces[sid].window_id = window_id;
  wm_surfaces[sid].kind = kind;
  wm_surfaces[sid].x = x;
  wm_surfaces[sid].y = y;
  wm_surfaces[sid].w = w;
  wm_surfaces[sid].h = h;
  return (int64_t)sid;
}

void wm_surface_set_rect(int64_t surface_id, int x, int y, int w, int h) {
  if (surface_id <= 0 || surface_id >= WM_MAX_SURFACES) {
    return;
  }
  WmSurface *s = &wm_surfaces[surface_id];
  if (s->container == NULL) {
    return;
  }
  if (s->x == x && s->y == y && s->w == w && s->h == h) {
    return; // 每帧都同步，位置没动就不重排
  }
  s->x = x;
  s->y = y;
  s->w = w;
  s->h = h;
  gtk_fixed_move(GTK_FIXED(wm_windows[s->window_id].fixed), s->container, x, y);
  gtk_widget_set_size_request(s->container, w > 1 ? w : 1, h > 1 ? h : 1);
}

void wm_surface_close(int64_t surface_id) {
  if (surface_id <= 0 || surface_id >= WM_MAX_SURFACES) {
    return;
  }
  WmSurface *s = &wm_surfaces[surface_id];
  if (s->container != NULL) {
    gtk_widget_destroy(s->container);
  }
  memset(s, 0, sizeof(WmSurface));
}

// 给能力层的桩用（yue/browser 的 webkit 桩把 WebKitWebView 放进这个容器）。
GtkWidget *wm_surface_container(int64_t surface_id) {
  if (surface_id <= 0 || surface_id >= WM_MAX_SURFACES) {
    return NULL;
  }
  return wm_surfaces[surface_id].container;
}

// 平台原生窗口句柄（逃生口，见 Window::native_handle）：返回 GtkWindow 的
// GtkWidget 指针。取法与 wm_surface_container 同一口（槽表直查）；口径钉死
// 在这里——要 XID 等别的形态另开函数，不在本口上扩。槽无效返回 0。
int64_t wm_native_handle(int64_t id) {
  if (id <= 0 || id >= WM_MAX_WINDOWS) {
    return 0;
  }
  WmWindow *win = &wm_windows[id];
  if (win->window == NULL) {
    return 0;
  }
  return (int64_t)(intptr_t)win->window;
}

// 窗口外壳能力位（1=title 2=icon 4=min_size 8=drag_rect 16=borderless
// 32=opacity 64=transparent_bg 128=layer）。X11 支：title/borderless/layer 真；
// opacity 与 transparent_bg 要合成器（_NET_WM_CM_S0 有主才算，没有时
// gdk_window_set_opacity / app_paintable 静默无效，探测口径与之一致）；
// icon/min_size/drag_rect 是空桩、title 读回未实现，都不给位。
int64_t wm_shell_caps(void) {
  int64_t caps = 1 | 16 | 128;
  GdkDisplay *gd = gdk_display_get_default();
  if (gd != NULL) {
    Display *d = gdk_x11_display_get_xdisplay(gd);
    if (d != NULL) {
#ifdef WM_L1_XSHAPE
      // 点击穿透走 XShape 空输入形状，只要扩展在位，不需要合成器
      {
        int ev_base = 0, err_base = 0;
        if (XShapeQueryExtension(d, &ev_base, &err_base) != 0) {
          caps |= 256;
        }
      }
#endif
      Atom cm = XInternAtom(d, "_NET_WM_CM_S0", True);
      if (cm != None && XGetSelectionOwner(d, cm) != None) {
        caps |= 32 | 64;
      }
    }
  }
  return caps;
}

// ---- 原生弹层窗口 ----
// 浮层（下拉/右键菜单/tooltip/toast/对话框）要能盖住 webview 区，就只能是真的
// 顶层窗口——自绘像素永远在原生子件之下（方案 §4.5 的浮层纪律）。
// 必须在 show 之前调：类型提示与 transient 关系在映射时才生效。
// want_focus：菜单/下拉/提示类传 0——窗不接受焦点、map 时也不聚焦，键盘
// （↑↓/回车/Esc）全程归 owner 触发件；对话框类传 1 保持既有焦点行为。
void wm_window_set_popup(int64_t id, int64_t owner_id, int want_focus) {
  if (id <= 0 || id >= WM_MAX_WINDOWS) {
    return;
  }
  WmWindow *w = &wm_windows[id];
  if (w->window == NULL) {
    return;
  }
  if (!want_focus) {
    gtk_window_set_accept_focus(GTK_WINDOW(w->window), FALSE);
    gtk_window_set_focus_on_map(GTK_WINDOW(w->window), FALSE);
  }
  gtk_window_set_decorated(GTK_WINDOW(w->window), FALSE);
  gtk_window_set_type_hint(
      GTK_WINDOW(w->window), GDK_WINDOW_TYPE_HINT_POPUP_MENU);
  gtk_window_set_skip_taskbar_hint(GTK_WINDOW(w->window), TRUE);
  gtk_window_set_skip_pager_hint(GTK_WINDOW(w->window), TRUE);
  // 不设 resizable(FALSE)：无边框窗用户本来就拖不动，而设了 FALSE 之后
  // gtk_window_resize 会被忽略——浮层「先开框、量完内容再收框」就收不了。
  gtk_window_set_resizable(GTK_WINDOW(w->window), TRUE);
  gtk_window_set_keep_above(GTK_WINDOW(w->window), TRUE);
  if (owner_id > 0 && owner_id < WM_MAX_WINDOWS &&
      wm_windows[owner_id].window != NULL) {
    gtk_window_set_transient_for(GTK_WINDOW(w->window),
                                 GTK_WINDOW(wm_windows[owner_id].window));
  }
  w->popup = 1;
  w->want_focus = want_focus;
  // 弹层窗不走 GPU present 档：内容小、随开随关，cairo 贴帧缓冲更稳
  w->l1.dead = 1;
}

// 这扇窗拿到过键盘焦点没有：浮层「失焦即收起」的武装判据（见 WmWindow.focus_gained）
int wm_window_had_focus(int64_t id) {
  if (id <= 0 || id >= WM_MAX_WINDOWS) {
    return 0;
  }
  return wm_windows[id].focus_gained;
}

void wm_window_move(int64_t id, int x, int y) {
  if (id <= 0 || id >= WM_MAX_WINDOWS) {
    return;
  }
  WmWindow *w = &wm_windows[id];
  if (w->window != NULL) {
    gtk_window_move(GTK_WINDOW(w->window), x, y);
  }
}

// 客户区在屏幕上的原点：弹层要按「owner 的原点 + 控件的窗口内矩形」摆位
void wm_window_origin(int64_t id, int32_t *out_x, int32_t *out_y) {
  if (id <= 0 || id >= WM_MAX_WINDOWS) {
    return;
  }
  WmWindow *w = &wm_windows[id];
  if (w->window == NULL) {
    return;
  }
  gint x = 0;
  gint y = 0;
  // gtk_window_get_position 给的是「相对父窗」的坐标，而窗口管理器会把顶层窗
  // reparent 进装饰框架里，于是它恒返回 (0,0)。要屏幕原点必须问 GdkWindow。
  GdkWindow *gw = gtk_widget_get_window(w->window);
  if (gw != NULL) {
    gdk_window_get_origin(gw, &x, &y);
  } else {
    gtk_window_get_position(GTK_WINDOW(w->window), &x, &y);
  }
  if (out_x != NULL) {
    *out_x = x;
  }
  if (out_y != NULL) {
    *out_y = y;
  }
}

// 改窗口尺寸（原生浮层要先量内容再定框，避免开一个空框再撑大）
void wm_window_set_size(int64_t id, int w, int h) {
  if (id <= 0 || id >= WM_MAX_WINDOWS) {
    return;
  }
  WmWindow *win = &wm_windows[id];
  if (win->window == NULL) {
    return;
  }
  int ww = w > 1 ? w : 1;
  int hh = h > 1 ? h : 1;
  // 只 resize 窗口：绘制区是 overlay 的主件，尺寸恒等于窗口，没有要跟着改的请求。
  // （旧结构必须连绘制区的 size_request 一起改，那既是拖窗自增的回路源头，
  //  也是「浮层量完内容收框后缩不回初始大小、留一圈死边」的原因——两个坑同源）
  gtk_window_resize(GTK_WINDOW(win->window), ww, hh);
}

// 全屏开关（播放器要的「铺满整屏」是窗口级动作，不是把控件尺寸改大）
void wm_window_set_fullscreen(int64_t id, int on) {
  if (id <= 0 || id >= WM_MAX_WINDOWS) {
    return;
  }
  WmWindow *win = &wm_windows[id];
  if (win->window == NULL) {
    return;
  }
  if (on) {
    gtk_window_fullscreen(GTK_WINDOW(win->window));
  } else {
    gtk_window_unfullscreen(GTK_WINDOW(win->window));
  }
  win->fullscreen = on ? 1 : 0;
}

// 全屏翻转（mac 的 Ctrl+Cmd+F 默认加速键走它）：GTK 没有同步的态查询口，
// 按上一次的期望态取反；WM 自己改的（F11/显示器）这里追不上，记档取舍。
void wm_window_toggle_fullscreen(int64_t id) {
  if (id <= 0 || id >= WM_MAX_WINDOWS) {
    return;
  }
  WmWindow *win = &wm_windows[id];
  if (win->window == NULL) {
    return;
  }
  wm_window_set_fullscreen(id, win->fullscreen ? 0 : 1);
}

// 最大化 / 还原：gtk_window_maximize / gtk_window_unmaximize（X11 下是
// _NET_WM_STATE_MAXIMIZED_VERT|HORZ，Wayland 是 xdg_toplevel 的 state）。
// 还原后几何由 WM 还原成进最大化前那套，宿主只等 size-allocate。
void wm_window_set_maximized(int64_t id, int on) {
  if (id <= 0 || id >= WM_MAX_WINDOWS) {
    return;
  }
  WmWindow *win = &wm_windows[id];
  if (win->window == NULL) {
    return;
  }
  if (gtk_window_is_maximized(GTK_WINDOW(win->window)) == (on ? TRUE : FALSE)) {
    return;
  }
  if (on) {
    gtk_window_maximize(GTK_WINDOW(win->window));
  } else {
    gtk_window_unmaximize(GTK_WINDOW(win->window));
  }
}

// 现问平台：GTK3 有同步查询口（gtk_window_is_maximized，3.12+），
// 用户点标题栏按钮或 WM 自己最大化之后同样读得对。
int wm_window_is_maximized(int64_t id) {
  if (id <= 0 || id >= WM_MAX_WINDOWS) {
    return 0;
  }
  WmWindow *win = &wm_windows[id];
  if (win->window == NULL) {
    return 0;
  }
  return gtk_window_is_maximized(GTK_WINDOW(win->window)) ? 1 : 0;
}

// 本窗已挂的原生子件数：>0 说明这扇窗里有网页这类「自绘像素盖不住」的东西，
// 浮层就必须走真窗口（方案 §4.5 的浮层纪律）
int wm_window_surface_count(int64_t id) {
  if (id <= 0 || id >= WM_MAX_WINDOWS) {
    return 0;
  }
  int n = 0;
  for (int i = 1; i < WM_MAX_SURFACES; i++) {
    if (wm_surfaces[i].container != NULL && wm_surfaces[i].window_id == id) {
      n++;
    }
  }
  return n;
}

// 跑掉主上下文里已经就绪的事件；不阻塞。
void wm_pump(void) {
  while (g_main_context_pending(NULL)) {
    g_main_context_iteration(NULL, FALSE);
  }
}

// timeout_ms < 0 表示无限等（MoonBit 侧无待办时用），此时必须有人调 wm_wakeup
// 或事件到达才能回来；否则就是死锁，这是漏唤醒的代价。
int wm_wait(int timeout_ms) {
  GMainContext *ctx = g_main_context_default();
  gint priority = 0;
  gint gtimeout = 0;
  GPollFD fds[WM_MAX_FDS];
  gint n;

  // 本机 glib 的加固签名：query 末位要传缓冲区容量、check 末位是 n_fds
  // （与多数文档示例的四参形态不同，实测按 /usr/include/glib-2.0/glib/gmain.h）
  (void)g_main_context_prepare(ctx, &priority);
  n = (gint)g_main_context_query(ctx, priority, &gtimeout, fds, WM_MAX_FDS);
  if (n > WM_MAX_FDS) {
    n = WM_MAX_FDS;
  }
  // -1 = 无限等；否则取「MoonBit 给的预算」与「GLib 自己要求的超时」中较短者
  gint wait_ms;
  if (timeout_ms < 0) {
    wait_ms = gtimeout;
  } else if (gtimeout < 0) {
    wait_ms = (gint)timeout_ms;
  } else {
    wait_ms = timeout_ms < gtimeout ? timeout_ms : gtimeout;
  }

  struct pollfd pf[WM_MAX_FDS];
  for (gint i = 0; i < n; i++) {
    pf[i].fd = fds[i].fd;
    pf[i].events = 0;
    if (fds[i].events & G_IO_IN) {
      pf[i].events |= POLLIN;
    }
    if (fds[i].events & G_IO_OUT) {
      pf[i].events |= POLLOUT;
    }
    if (fds[i].events & G_IO_PRI) {
      pf[i].events |= POLLPRI;
    }
    pf[i].revents = 0;
    fds[i].revents = 0;
  }
  // 注意：这里绝不能再调 g_main_context_wakeup —— 它会把 GLib 内部的唤醒
  // 管道置为可读，poll 立刻返回，外层退化成忙轮询（实测 dt=0、占满 CPU）。
  // 跨线程唤醒由外部调 wm_wakeup() 触发，效果就是让本次 poll 提前返回。
  gint got = poll(pf, n, wait_ms);
  gint ready = 0;
  for (gint i = 0; i < n; i++) {
    fds[i].revents = pf[i].revents;
    if (pf[i].revents != 0) {
      ready++;
    }
  }
  g_main_context_check(ctx, priority, fds, n);
  if (ready > 0 || g_main_context_pending(ctx)) {
    wm_pump();
    return 1;
  }
  (void)got;
  (void)ready;
  return 0;
}

// 取一个输入事件，返回其 code（0 键按下 1 键释放 2 按钮按下 3 按钮释放
// 4 指针移动 5 滚轮），无事件返回 -1。字段随后用 wm_ev_* 读这一条——
// MoonBit 侧不能给 C 传可写数组（传过去的是对象头，写 out[0] 会踩坏它），
// 所以走「取一条 + 逐字段读」而不是七个出参。
int wm_take_event(int64_t id) {
  if (id <= 0 || id >= WM_MAX_WINDOWS) {
    return -1;
  }
  WmWindow *w = &wm_windows[id];
  if (w->ev_count == 0) {
    return -1;
  }
  w->last = w->evs[w->ev_head];
  w->ev_head = (w->ev_head + 1) % 64;
  w->ev_count--;
  return (int)w->last.code;
}

gint32 wm_ev_keysym(int64_t id) {
  return id > 0 && id < WM_MAX_WINDOWS ? (gint32)wm_windows[id].last.keysym : 0;
}
gint32 wm_ev_mods(int64_t id) {
  return id > 0 && id < WM_MAX_WINDOWS ? (gint32)wm_windows[id].last.mods : 0;
}
gint32 wm_ev_x(int64_t id) {
  return id > 0 && id < WM_MAX_WINDOWS ? wm_windows[id].last.x : 0;
}
gint32 wm_ev_y(int64_t id) {
  return id > 0 && id < WM_MAX_WINDOWS ? wm_windows[id].last.y : 0;
}
gint32 wm_ev_button(int64_t id) {
  return id > 0 && id < WM_MAX_WINDOWS ? wm_windows[id].last.dx : 0;
}
gint32 wm_ev_axis(int64_t id) {
  return id > 0 && id < WM_MAX_WINDOWS ? wm_windows[id].last.dy : 0;
}
double wm_ev_button_f(int64_t id) {
  return id > 0 && id < WM_MAX_WINDOWS ? wm_windows[id].last.dx_f : 0.0;
}
double wm_ev_axis_f(int64_t id) {
  return id > 0 && id < WM_MAX_WINDOWS ? wm_windows[id].last.dy_f : 0.0;
}

int wm_pending_events(int64_t id) {
  if (id <= 0 || id >= WM_MAX_WINDOWS) {
    return 0;
  }
  return wm_windows[id].ev_count;
}

void wm_request_focus(int64_t id) {
  if (id <= 0 || id >= WM_MAX_WINDOWS) {
    return;
  }
  WmWindow *w = &wm_windows[id];
  if (w->area != NULL) {
    gtk_widget_grab_focus(w->area);
  }
}

void wm_im_set_surrounding(int64_t id, const char *text, int caret) {
  if (text == NULL) {
    return;
  }
  if (id <= 0 || id >= WM_MAX_WINDOWS) {
    return;
  }
  WmWindow *w = &wm_windows[id];
  if (w->im == NULL) {
    return;
  }
  // 只喂已提交文本：组合串不进 surrounding，否则输入法按错上下文推断。
  // 用探针验证过的四参形态（text, len, cursor 为字节偏移），不走带 SelectionData 的新接口。
  gtk_im_context_set_surrounding(w->im, text, (gint)strlen(text), caret);
}

// 输入法焦点门：MoonBit 侧焦点控件是输入框时传 1。两层都要挡：
// ① 自家 gtk_im_context_filter_keypress（ibus 会话把字符键吃进 commit 通道，
//   非输入框焦点必须绕开，否则按键只剩修饰键——真机症状：回显恒 65507）；
// ② fcitx5 的 GTK 模块装了进程级按键嗅探器，上下文 focus_in 期间字符键按下
//   在 GTK 派发之前就被它吃掉——旗标拦不住，必须 focus_out 上下文本身。
// 所以这里同步 focus_in/out：开=focus_in（G0 条件①，真拼音要它），关=
// focus_out 并清组合串缓存（与失焦路径同一口径）。
void wm_im_set_active(int64_t id, int on) {
  if (id <= 0 || id >= WM_MAX_WINDOWS) {
    return;
  }
  WmWindow *w = &wm_windows[id];
  w->im_active = on ? 1 : 0;
  if (w->im == NULL) {
    return;
  }
  if (on) {
    gtk_im_context_focus_in(w->im);
  } else {
    gtk_im_context_focus_out(w->im);
    w->preedit_active = 0;
    w->preedit_len = 0;
    w->preedit[0] = '\0';
  }
}

// 逻辑焦点从一个输入控件切到另一个时清掉输入法侧未完成的组合串：
// 不清的话，前一个框攒下的拼音会在后一个框拿到焦点后 commit 进去。
// 一并清本侧缓存——输入法在 reset 后不一定再推 preedit-changed，
// 旧串留在缓存里就会被继续画出来。
void wm_im_reset(int64_t id) {
  if (id <= 0 || id >= WM_MAX_WINDOWS) {
    return;
  }
  WmWindow *w = &wm_windows[id];
  if (w->im == NULL) {
    return;
  }
  gtk_im_context_reset(w->im);
  w->preedit_len = 0;
  w->preedit[0] = '\0';
}

// 设绘图区光标形状：0 默认箭头 / 1 手型 / 2 文本 I 形 / 3 横向调整 / 4 纵向调整 /
// 5 隐藏指针。
// 自绘栈没有原生控件，悬停在手型件上时形状只能由宿主按命中路径下发；
// 未 realize（还没有 GdkWindow）或形状没变时什么都不做。
void wm_set_cursor(int64_t id, int kind) {
  if (id <= 0 || id >= WM_MAX_WINDOWS) {
    return;
  }
  WmWindow *w = &wm_windows[id];
  if (w->area == NULL || w->cursor_kind == kind) {
    return;
  }
  GdkWindow *gw = gtk_widget_get_window(w->area);
  if (gw == NULL) {
    return;
  }
  GdkDisplay *dpy = gtk_widget_get_display(w->area);
  GdkCursor *cur = NULL;
  if (kind == 5) {
    /* 5 = 隐藏指针 */
    cur = gdk_cursor_new_for_display(dpy, GDK_BLANK_CURSOR);
  } else {
    const char *name = "default";
    if (kind == 1) {
      name = "pointer";
    } else if (kind == 2) {
      name = "text";
    } else if (kind == 3) {
      name = "ew-resize";
    } else if (kind == 4) {
      name = "ns-resize";
    } else if (kind == 6) {
      name = "grab";
    } else if (kind == 7) {
      name = "grabbing";
    } else if (kind == 8) {
      name = "not-allowed";
    }
    cur = gdk_cursor_new_from_name(dpy, name);
    if (cur == NULL) {
      cur = gdk_cursor_new_from_name(dpy, "default");
    }
  }
  if (cur == NULL) {
    return;
  }
  gdk_window_set_cursor(gw, cur);
  g_object_unref(cur);
  w->cursor_kind = kind;
  gdk_display_flush(dpy);
}

void wm_im_set_cursor(int64_t id, int x, int y, int w_, int h_) {
  if (id <= 0 || id >= WM_MAX_WINDOWS) {
    return;
  }
  WmWindow *w = &wm_windows[id];
  if (w->im == NULL) {
    return;
  }
  GdkRectangle r;
  r.x = x;
  r.y = y;
  r.width = w_;
  r.height = h_;
  gtk_im_context_set_cursor_location(w->im, &r);
}

// 取一条已提交文本：返回字节数并把内容留在原处供逐字节读，
// 读完必须调 wm_im_commit_done 清零
int wm_im_commit_len(int64_t id) {
  if (id <= 0 || id >= WM_MAX_WINDOWS) {
    return 0;
  }
  return wm_windows[id].commit_len;
}

int wm_im_commit_byte(int64_t id, int index) {
  if (id <= 0 || id >= WM_MAX_WINDOWS) {
    return 0;
  }
  WmWindow *w = &wm_windows[id];
  if (index < 0 || index >= w->commit_len) {
    return 0;
  }
  return (int)(guchar)w->commit[index];
}

void wm_im_commit_done(int64_t id) {
  if (id <= 0 || id >= WM_MAX_WINDOWS) {
    return;
  }
  wm_windows[id].commit_len = 0;
  wm_windows[id].commit[0] = '\0';
}

// preedit（组合串）状态：仅供自绘显示，绝不计入文本状态
int wm_im_preedit_len(int64_t id) {
  if (id <= 0 || id >= WM_MAX_WINDOWS) {
    return 0;
  }
  return wm_windows[id].preedit_len;
}

int wm_im_preedit_byte(int64_t id, int index) {
  if (id <= 0 || id >= WM_MAX_WINDOWS) {
    return 0;
  }
  WmWindow *w = &wm_windows[id];
  if (index < 0 || index >= w->preedit_len) {
    return 0;
  }
  return (int)(guchar)w->preedit[index];
}

int wm_im_preedit_caret(int64_t id) {
  if (id <= 0 || id >= WM_MAX_WINDOWS) {
    return 0;
  }
  return wm_windows[id].preedit_caret;
}

int wm_im_preedit_active(int64_t id) {
  if (id <= 0 || id >= WM_MAX_WINDOWS) {
    return 0;
  }
  return wm_windows[id].preedit_active;
}

void wm_wakeup(void) {
  g_main_context_wakeup(g_main_context_default());
}

/* ---- 全局快捷键（W22）GTK 分支真实现见本文件末尾「全局热键（XGrabKey）」
 * 节：X11 用 XGrabKey 排他注册、变体抓取覆盖 CapsLock/NumLock；Xkb 不用，
 * 键码换算走 XKeysymToKeycode。 */

/* ---- 原生菜单（W20a）GTK 分支占位：GTK 端的 GtkMenuBar 属 Linux 后端内部
 * 事务（按新口径不进路线图）；这里给可编译的失败桩，让 MoonBit 侧走「建菜单
 * 失败」语义化路径（句柄 0）。真 GTK 实现将来在 prebuild 的 -DWM_STUB_GTK 侧补。 */
int wm_menu_bar_new(void) { return 0; }
int wm_menu_new_sub(int parent, const char *title) {
  (void)parent;
  (void)title;
  return 0;
}
int wm_menu_add_item(int parent, const char *label, int kind, int role,
                     const char *acc, int checked) {
  (void)parent;
  (void)label;
  (void)kind;
  (void)role;
  (void)acc;
  (void)checked;
  return 0;
}
void wm_menu_apply(int64_t id, int bar) {
  (void)id;
  (void)bar;
}
int wm_menu_poll(void) { return 0; }

/* ---- 图标加载（W20f）GTK 分支占位：HICON 是 Win32 概念，托盘在 Linux 走 SNI
 * 的图标名/像素通道（yue/dbus/sni.mbt），不需要本层转换；给可编译的失败桩，
 * MoonBit 侧走「图标不可用」语义化路径（句柄 0）。 */
int wm_icon_from_bgra(const unsigned char *px, int w, int h) {
  (void)px;
  (void)w;
  (void)h;
  return 0;
}
int wm_icon_load_file(const char *path, int size) {
  (void)path;
  (void)size;
  return 0;
}
int wm_icon_from_png(const unsigned char *data, int len) {
  (void)data;
  (void)len;
  return 0;
}
void wm_icon_free(int slot) { (void)slot; }
int wm_icon_alive(void) { return 0; }
/* 建图层档位探针：GTK 无本层，回 0。 */
int wm_icon_backend(void) { return 0; }
void *wm_icon_handle(int slot) {
  (void)slot;
  return NULL;
}

/* ---- 窗口增强（W20e）GTK 分支：改标题与无边框已实做（下面这两条）；
 * 图标（GdkPixbuf 的源与 Windows 的 HICON 句柄不同宗）、最小尺寸
 * （gtk_window_set_geometry_hints）、自绘标题栏拖拽（gtk_window_begin_move_drag
 * 要按下时的指针与按钮号，本栈还没把这条请求送到窗口层）仍是可编译的空实现，
 * MoonBit 侧调用无害、反读恒 0/false。 */
void wm_set_title(int64_t id, const char *title) {
  if (id <= 0 || id >= WM_MAX_WINDOWS) {
    return;
  }
  WmWindow *win = &wm_windows[id];
  if (win->window == NULL || title == NULL) {
    return;
  }
  gtk_window_set_title(GTK_WINDOW(win->window), title);
}
void wm_set_icon(int64_t id, int icon_slot, int which) {
  (void)id;
  (void)icon_slot;
  (void)which;
}
void wm_set_min_size(int64_t id, int wmin, int hmin) {
  (void)id;
  (void)wmin;
  (void)hmin;
}
void wm_set_drag_rect(int64_t id, int x, int y, int w, int h) {
  (void)id;
  (void)x;
  (void)y;
  (void)w;
  (void)h;
}
void wm_set_borderless(int64_t id, int on) {
  if (id <= 0 || id >= WM_MAX_WINDOWS) {
    return;
  }
  WmWindow *win = &wm_windows[id];
  if (win->window == NULL) {
    return;
  }
  gtk_window_set_decorated(GTK_WINDOW(win->window), on ? FALSE : TRUE);
}
void wm_get_min_size(int64_t id, int32_t *out_w, int32_t *out_h) {
  (void)id;
  if (out_w != NULL) {
    *out_w = 0;
  }
  if (out_h != NULL) {
    *out_h = 0;
  }
}
void wm_get_drag_rect(int64_t id, int32_t *x, int32_t *y, int32_t *w,
                      int32_t *h) {
  (void)id;
  if (x != NULL) {
    *x = 0;
  }
  if (y != NULL) {
    *y = 0;
  }
  if (w != NULL) {
    *w = 0;
  }
  if (h != NULL) {
    *h = 0;
  }
}
int wm_is_borderless(int64_t id) {
  (void)id;
  return 0;
}
int wm_window_title(int64_t id, char *out, int cap) {
  (void)id;
  if (out != NULL && cap > 0) {
    out[0] = '\0';
  }
  return 0;
}

/* ---- 系统级拖放（W23a 拖入 / W23b 拖出）GTK 分支真实现 ----
 * 拖入：gtk_drag_dest_set（flags=0，默认处理一律不用）挂在 GtkWindow 上（坐标
 *   即客户区坐标），四个信号——drag-motion（答 gdk_drag_status + 首次取载荷）、
 *   drag-leave（收会话）、drag-drop（置投递位并自己请求数据）、drag-data-received
 *   （motion 期缓存载荷并发 ENTER，drop 期发 DROP 并 gtk_drag_finish）。
 * 拖出：gtk_drag_begin_with_coordinates 用按下事件的存档起拖（Move 处置里已
 *   不在 GTK 派发栈内，gtk_get_current_event 取不到），drag-data-get 提供数据、
 *   drag-end 收口；wm_dragdnd_send 嵌套跑 gtk_main_iteration 阻塞到 drag-end
 *   ——与 Windows 分支 SHDoDragDrop 的阻塞语义同构。
 * 事件进进程级环形队列，MoonBit 每拍 wm_dragdnd_poll 抽；载荷单缓冲（同一时刻
 * 只有一条会话，与 widget 侧 drag_current 单例同口径）。效果标志沿用门面的
 * DND flag（0/1/2/4，同 DROPEFFECT_*），与 GDK_ACTION_*（0/2/4/8）显式互转。 */
#define WM_DND_Q 64
#define WM_DND_PAYLOAD_MAX 65536

typedef struct {
  int slot, kind, x, y;
} WmDndEv;

static WmDndEv wm_dnd_q[WM_DND_Q];
static int wm_dnd_qh = 0, wm_dnd_qc = 0;
static char wm_dnd_buf[WM_DND_PAYLOAD_MAX]; // 当前会话载荷（线形状）
static int wm_dnd_buf_len;
static int wm_dnd_active_slot;  // 拖入会话归属窗（0 = 无）
static int wm_dnd_have_payload; // motion 期载荷已缓存
static int wm_dnd_enter_sent;
static int wm_dnd_asked; // motion 期已请求过数据（失败不重试，答禁止）
static int wm_dnd_drop_armed;
// 拖出载荷缓存（wm_dragdnd_send 存、drag-data-get 读）
static char wm_dnd_src[WM_DND_PAYLOAD_MAX];
static int wm_dnd_src_len, wm_dnd_src_kind, wm_dnd_src_done, wm_dnd_src_ended,
    wm_dnd_src_action;
static int wm_dnd_src_get_calls; // 对方来取了几回数据（0 = 这趟拖没人接）
// 落点读数只能在 drag-end 回调里当场取：那之后 GTK 收尾就把这条会话的
// GdkDragContext 销毁了，收尾再去读 ctx 是野指针（真机崩在 end 那行之前）。
static long wm_dnd_src_dest_xid = -1;
static int wm_dnd_src_self_dest = 0;
// 起拖时刻（微秒）：会话刚起就收到 drag-end 说明指针 grab 没拿到（Muffin 的 DND
// 管理器在别的会话卡住时会独占指针），这种趟子按「没走成」报，让组件层回落应用内。
static gint64 wm_dnd_src_begin_us = 0;
// 当前投放会话的 GdkDragContext：跨趟比较用它认「新会话」。源自家的会话在本窗
// 收口/abort 时 leave 可能没到，残留状态会让下一趟拖入不再取新载荷。
static GdkDragContext *wm_dnd_ctx = NULL;

static void wm_dnd_ctx_gone(gpointer data, GObject *obj) {
  (void)data;
  if (wm_dnd_ctx == (GdkDragContext *)obj) {
    wm_dnd_ctx = NULL;
  }
}

static void wm_dnd_ctx_set(GdkDragContext *ctx) {
  if (wm_dnd_ctx == ctx) {
    return;
  }
  if (wm_dnd_ctx != NULL) {
    g_object_weak_unref(G_OBJECT(wm_dnd_ctx), wm_dnd_ctx_gone, NULL);
    wm_dnd_ctx = NULL;
  }
  if (ctx != NULL) {
    wm_dnd_ctx = ctx;
    g_object_weak_ref(G_OBJECT(ctx), wm_dnd_ctx_gone, NULL);
  }
}

/* 拖出读数落盘：环境变量 LIBYUE_DND_LOG 给出文件路径时才写，未设即完全静默。
 * 一行一条：起拖（种类/动作档/当时是否抓着指针）、drag-end、收尾后的读数。 */
static void wm_gtk_dnd_log(const char *fmt, ...) {
  const char *path = g_getenv("LIBYUE_DND_LOG");
  if (path == NULL || path[0] == '\0') {
    return;
  }
  FILE *f = fopen(path, "a");
  if (f == NULL) {
    return;
  }
  gint64 now = g_get_real_time();
  fprintf(f, "%lld ", (long long)(now / 1000000));
  va_list ap;
  va_start(ap, fmt);
  vfprintf(f, fmt, ap);
  va_end(ap);
  fputc('\n', f);
  fclose(f);
}

// 本进程是否还抓着指针（GDK 侧读数；deprecated 的
// gdk_display_pointer_is_grabbed 换成 seat 指针设备版）
static int wm_gtk_pointer_grabbed(void) {
  GdkDisplay *disp = gdk_display_get_default();
  GdkSeat *seat = gdk_display_get_default_seat(disp);
  GdkDevice *ptr = (seat != NULL) ? gdk_seat_get_pointer(seat) : NULL;
  if (ptr == NULL) {
    return 0;
  }
  return gdk_display_device_is_grabbed(disp, ptr) ? 1 : 0;
}

// 左键当前是否按着（GDK 侧没有公开的按键查询口，问 X 根窗）
static int wm_gtk_button1_down(void) {
  if (!GDK_IS_X11_DISPLAY(gdk_display_get_default())) {
    return 0;
  }
  Display *xd = gdk_x11_get_default_xdisplay();
  Window root = RootWindow(xd, DefaultScreen(xd));
  Window rr, rc;
  int px, py, cx, cy;
  guint mask = 0;
  if (!XQueryPointer(xd, root, &rr, &rc, &px, &py, &cx, &cy, &mask)) {
    return 0;
  }
  return (mask & Button1Mask) ? 1 : 0;
}

static void wm_dnd_push(int slot, int kind, int x, int y) {
  if (wm_dnd_qc >= WM_DND_Q) {
    return; // 满了丢最旧会乱序，宁可丢新的（同窗口事件队列口径）
  }
  WmDndEv *e = &wm_dnd_q[(wm_dnd_qh + wm_dnd_qc) % WM_DND_Q];
  e->slot = slot;
  e->kind = kind;
  e->x = x;
  e->y = y;
  wm_dnd_qc++;
}

static void wm_dnd_set_payload(const char *data, int len) {
  if (len < 0) {
    len = 0;
  }
  if (len > WM_DND_PAYLOAD_MAX) {
    len = WM_DND_PAYLOAD_MAX;
  }
  memmove(wm_dnd_buf, data, len);
  wm_dnd_buf_len = len;
}

static guint wm_dnd_flag_to_gdk(int flag) {
  guint a = 0;
  if (flag & 1) {
    a |= GDK_ACTION_COPY;
  }
  if (flag & 2) {
    a |= GDK_ACTION_MOVE;
  }
  if (flag & 4) {
    a |= GDK_ACTION_LINK;
  }
  return a;
}

// 只认单一动作；多位同亮按「没成交」（0）——与 widget 侧 drag_effect_of_flag
// 只认 1/2/4 的口径一致，不猜。
static int wm_dnd_gdk_to_flag(guint action) {
  if (action == GDK_ACTION_COPY) {
    return 1;
  }
  if (action == GDK_ACTION_MOVE) {
    return 2;
  }
  if (action == GDK_ACTION_LINK) {
    return 4;
  }
  return 0;
}

static int wm_dnd_encode(char *out, int cap, int kind, const char *body,
                         int blen) {
  if (cap < 4 || blen > cap - 4 || blen < 0) {
    return 0;
  }
  out[0] = (char)(kind & 255);
  out[1] = (char)((kind >> 8) & 255);
  out[2] = (char)((kind >> 16) & 255);
  out[3] = (char)((kind >> 24) & 255);
  memmove(out + 4, body, blen);
  return 4 + blen;
}

// text/uri-list → Paths 正文（\n 连接本地路径）：跳过 # 注释行与空行，
// g_filename_from_uri 解不出（网络 URI 等）的行丢弃。
static int wm_dnd_uris_to_body(const guchar *data, gint len, char *body,
                               int cap) {
  int used = 0;
  gint i = 0;
  while (i < len) {
    gint j = i;
    while (j < len && data[j] != '\n') {
      j++;
    }
    gint end = j;
    if (end > i && data[end - 1] == '\r') {
      end--;
    }
    if (end > i && data[i] != '#') {
      gchar *line = g_strndup((const gchar *)&data[i], (gsize)(end - i));
      gchar *path = line != NULL ? g_filename_from_uri(line, NULL, NULL) : NULL;
      g_free(line);
      if (path != NULL) {
        int pl = (int)strlen(path);
        if (used > 0 && used < cap) {
          body[used++] = '\n';
        }
        if (pl > cap - used - 1) {
          pl = cap - used - 1;
        }
        if (pl > 0) {
          memmove(body + used, path, (size_t)pl);
          used += pl;
        }
        g_free(path);
      }
    }
    i = j + 1;
  }
  body[used < cap ? used : cap - 1] = '\0';
  return used;
}

static void wm_dnd_session_clear(void) {
  wm_dnd_active_slot = 0;
  wm_dnd_have_payload = 0;
  wm_dnd_enter_sent = 0;
  wm_dnd_asked = 0;
  wm_dnd_drop_armed = 0;
}

// GTK 在 GDK_DROP_START 时会先发 drag-leave（反高亮）再发 drag-drop。leave 若
// 当场收会话，紧随其后的 drop 就投不进（MoonBit 侧会话已关）。所以 leave 记成
// 待收，空闲时再落；同一趟里来了 drop 就取消它。
static guint wm_dnd_leave_id = 0;
static int wm_dnd_leave_slot = 0;

static gboolean wm_dnd_flush_leave(gpointer data) {
  (void)data;
  wm_dnd_leave_id = 0;
  int slot = wm_dnd_leave_slot;
  if (slot > 0 && wm_dnd_active_slot == slot && wm_dnd_enter_sent) {
    wm_dnd_push(slot, 2, 0, 0);
  }
  wm_dnd_session_clear();
  return G_SOURCE_REMOVE;
}

static void wm_dnd_cancel_leave(void) {
  if (wm_dnd_leave_id != 0) {
    g_source_remove(wm_dnd_leave_id);
    wm_dnd_leave_id = 0;
  }
}

// 拖入目标表：info 0 = uri-list（→Paths）、1 = 文本（→Text）
static const GtkTargetEntry wm_dnd_targets[] = {
    {"text/uri-list", 0, 0},
    {"UTF8_STRING", 0, 1},
    {"text/plain;charset=utf-8", 0, 1},
    {"STRING", 0, 1},
};

// 按源的 target 列表挑要请求的目标：优先 uri-list，否则文本任一形态。
// 返回 GDK_NONE = 源一样都不给（答禁止）。
static GdkAtom wm_dnd_pick_target(GdkDragContext *ctx) {
  GList *ts = gdk_drag_context_list_targets(ctx);
  GdkAtom text = GDK_NONE;
  for (GList *p = ts; p != NULL; p = p->next) {
    gchar *name = gdk_atom_name(GDK_POINTER_TO_ATOM(p->data));
    if (name == NULL) {
      continue;
    }
    GdkAtom hit = GDK_NONE;
    if (strstr(name, "text/uri-list") != NULL) {
      hit = GDK_POINTER_TO_ATOM(p->data);
    } else if (text == GDK_NONE && (strcmp(name, "UTF8_STRING") == 0 ||
                                    strcmp(name, "text/plain;charset=utf-8") == 0 ||
                                    strcmp(name, "STRING") == 0)) {
      text = GDK_POINTER_TO_ATOM(p->data);
    }
    g_free(name);
    if (hit != GDK_NONE) {
      return hit;
    }
  }
  return text;
}

static gboolean wm_dnd_on_motion(GtkWidget *widget, GdkDragContext *ctx,
                                 gint x, gint y, guint time, gpointer data) {
  (void)x;
  (void)y;
  WmWindow *w = (WmWindow *)data;
  int slot = (int)(w - wm_windows);
  // 同一趟里指针又回来了：取消待收的 leave，会话照旧。
  wm_dnd_cancel_leave();
  if (ctx != wm_dnd_ctx) {
    // 新 GdkDragContext = 新会话。上一趟若是源自家的会话在本窗收口/abort，
    // 或者 leave 漏了，have_payload/asked/enter_sent 会留在账上——这一趟就
    // 不再请求新载荷，系统拖入被旧数据挡死。收掉旧会话、补一条 LEAVE，按新
    // 会话重新取数。
    int old_slot = wm_dnd_active_slot;
    if (old_slot > 0 && wm_dnd_enter_sent) {
      wm_dnd_push(old_slot, 2, 0, 0);
    }
    wm_gtk_dnd_log("dest new slot=%d stale_slot=%d sent=%d have=%d asked=%d",
                   slot, old_slot, wm_dnd_enter_sent, wm_dnd_have_payload,
                   wm_dnd_asked);
    wm_dnd_session_clear();
    wm_dnd_ctx_set(ctx);
  }
  wm_dnd_active_slot = slot;
  guint answer;
  if (wm_dnd_have_payload) {
    // 会话已在跑：发 OVER、答 MoonBit 上一拍写回的效果
    wm_dnd_push(slot, 1, (int)x, (int)y);
    answer = wm_dnd_flag_to_gdk(w->dnd_effect_wanted);
  } else if (wm_dnd_asked) {
    answer = 0; // 请求过了仍没载荷：认不出，禁止光标
  } else {
    // 首次进入：异步请求载荷（到达走 drag-data-received），承诺 COPY
    GdkAtom want = wm_dnd_pick_target(ctx);
    if (want != GDK_NONE) {
      wm_dnd_asked = 1;
      gtk_drag_get_data(widget, ctx, want, time);
      wm_gtk_dnd_log("dest ask slot=%d", slot);
      answer = GDK_ACTION_COPY;
    } else {
      wm_dnd_asked = 1;
      wm_gtk_dnd_log("dest ask slot=%d no_target", slot);
      answer = 0;
    }
  }
  gdk_drag_status(ctx, answer, time);
  return TRUE; // 自答 status（未用 GTK_DEST_DEFAULT_MOTION）
}

static void wm_dnd_on_leave(GtkWidget *widget, GdkDragContext *ctx,
                            guint time, gpointer data) {
  (void)widget;
  (void)ctx;
  (void)time;
  WmWindow *w = (WmWindow *)data;
  int slot = (int)(w - wm_windows);
  wm_gtk_dnd_log("dest leave slot=%d active=%d sent=%d", slot,
                 wm_dnd_active_slot, wm_dnd_enter_sent);
  // 延迟收：drop 前 GTK 必发这一声，当场收会把紧随的投递丢掉。
  wm_dnd_leave_slot = slot;
  wm_dnd_cancel_leave();
  wm_dnd_leave_id = g_idle_add(wm_dnd_flush_leave, NULL);
}

static gboolean wm_dnd_on_drop(GtkWidget *widget, GdkDragContext *ctx,
                               gint x, gint y, guint time, gpointer data) {
  int slot = (int)((WmWindow *)data - wm_windows);
  // drop 紧跟着 leave 来：取消待收的 leave，会话留给下面投递分支收。
  wm_dnd_cancel_leave();
  wm_dnd_active_slot = slot;
  wm_gtk_dnd_log("dest drop slot=%d sent=%d have=%d asked=%d", slot,
                 wm_dnd_enter_sent, wm_dnd_have_payload, wm_dnd_asked);
  wm_dnd_drop_armed = 1; // 数据到达走 data-received 的投递分支
  // 不用 GTK_DEST_DEFAULT_DROP：它在「收到数据」时一律自动 gtk_drag_finish，
  // 而我们在悬停期就请求过数据，会让源在指针还没松手时就被收口（自家窗口的
  // 数据是即时回的，起拖 30ms 内就死；外部拖入也会被提前结束）。投递的数据
  // 请求与 finish 都由本函数 + data-received 的投递分支自己做。
  GdkAtom want = wm_dnd_pick_target(ctx);
  if (want != GDK_NONE) {
    gtk_drag_get_data(widget, ctx, want, time);
  } else {
    wm_dnd_push(slot, 3, (int)x, (int)y);
    wm_dnd_session_clear();
    gtk_drag_finish(ctx, FALSE, FALSE, time);
  }
  return TRUE;
}

static void wm_dnd_on_received(GtkWidget *widget, GdkDragContext *ctx,
                               gint x, gint y, GtkSelectionData *sel,
                               guint info, guint time, gpointer data) {
  (void)widget;
  WmWindow *w = (WmWindow *)data;
  int slot = (int)(w - wm_windows);
  char enc[WM_DND_PAYLOAD_MAX];
  int n = 0;
  gint len = gtk_selection_data_get_length(sel);
  if (sel != NULL && len > 0) {
    if (info == 0) {
      char body[WM_DND_PAYLOAD_MAX];
      int blen = wm_dnd_uris_to_body(gtk_selection_data_get_data(sel), len,
                                     body, (int)sizeof(body) - 1);
      if (blen > 0) {
        n = wm_dnd_encode(enc, (int)sizeof(enc), 4, body, blen);
      }
    } else {
      n = wm_dnd_encode(enc, (int)sizeof(enc), 1,
                        (const char *)gtk_selection_data_get_data(sel), len);
    }
  }
  wm_gtk_dnd_log("dest recv slot=%d n=%d armed=%d sent=%d", slot, n,
                 wm_dnd_drop_armed, wm_dnd_enter_sent);
  if (wm_dnd_drop_armed) {
    // 投递：载荷此刻才到手（或仍没有——发 DROP、载荷保持旧值，widget 侧按空
    // 载荷不开会话/不投递），收会话并答系统成功
    if (n > 0) {
      wm_dnd_set_payload(enc, n);
    }
    wm_dnd_push(slot, 3, (int)x, (int)y);
    wm_dnd_session_clear();
    gtk_drag_finish(ctx, n > 0, FALSE, time);
    return;
  }
  // 会话已收（drop/leave 之后来的迟到回包）：不再开新会话。
  if (wm_dnd_active_slot != slot) {
    wm_gtk_dnd_log("dest recv-late slot=%d n=%d", slot, n);
    return;
  }
  if (n > 0) {
    // motion 期的异步请求结果：缓存载荷并补发 ENTER（指针不动也不会再有
    // motion，ENTER 不能等）。承诺 COPY 记进效果账（同 Windows 的 DragEnter），
    // MoonBit 下一拍写回覆盖
    wm_dnd_set_payload(enc, n);
    wm_dnd_have_payload = 1;
    w->dnd_effect_wanted = 1;
    if (!wm_dnd_enter_sent) {
      wm_dnd_enter_sent = 1;
      wm_dnd_push(slot, 0, (int)x, (int)y);
    }
  }
}

/* 探测一次就不再重试（同 Windows 分支 wm_dnd_ole_init 的口径）：无头档
 * App::step 每拍都会经 drag_external_pump 走到这里，失败结果不缓存等于
 * 每帧白探一次 gtk_init_check。 */
int wm_dragdnd_supported(void) {
  static int ready = -1;
  if (ready >= 0) {
    return ready;
  }
  ready = gtk_init_check(NULL, NULL) ? 1 : 0;
  return ready;
}

int wm_dragdnd_enable(int64_t id) {
  if (id <= 0 || id >= WM_MAX_WINDOWS) {
    return 0;
  }
  WmWindow *w = &wm_windows[id];
  if (w->window == NULL) {
    return 0;
  }
  if (w->dnd_dest_on) {
    return 1; // 幂等
  }
  // flags 0：motion 自答 status，drop 的数据请求与 finish 也自己做
  // （GTK_DEST_DEFAULT_DROP 会在悬停期取到数据时提前 gtk_drag_finish，见
  // wm_dnd_on_drop 的说明）。
  gtk_drag_dest_set(w->window, 0, wm_dnd_targets,
                    (gint)G_N_ELEMENTS(wm_dnd_targets),
                    GDK_ACTION_COPY | GDK_ACTION_MOVE | GDK_ACTION_LINK);
  // 效果记账零值 0（与 Windows 分支同口径：承诺 COPY 随 ENTER 置、
  // MoonBit 写回随后覆盖，挂上而未有会话时读 0）
  w->dnd_sigs[0] = g_signal_connect(w->window, "drag-motion",
                                    G_CALLBACK(wm_dnd_on_motion), w);
  w->dnd_sigs[1] = g_signal_connect(w->window, "drag-leave",
                                    G_CALLBACK(wm_dnd_on_leave), w);
  w->dnd_sigs[2] = g_signal_connect(w->window, "drag-drop",
                                    G_CALLBACK(wm_dnd_on_drop), w);
  w->dnd_sigs[3] = g_signal_connect(w->window, "drag-data-received",
                                    G_CALLBACK(wm_dnd_on_received), w);
  w->dnd_dest_on = 1;
  return 1;
}

void wm_dragdnd_disable(int64_t id) {
  if (id <= 0 || id >= WM_MAX_WINDOWS) {
    return;
  }
  WmWindow *w = &wm_windows[id];
  if (!w->dnd_dest_on) {
    return;
  }
  for (int i = 0; i < 4; i++) {
    if (w->dnd_sigs[i] != 0) {
      g_signal_handler_disconnect(w->window, w->dnd_sigs[i]);
      w->dnd_sigs[i] = 0;
    }
  }
  gtk_drag_dest_unset(w->window);
  w->dnd_dest_on = 0;
  if (wm_dnd_active_slot == (int)id) {
    wm_dnd_session_clear();
  }
}

int wm_dragdnd_poll(int32_t *out_slot, int32_t *out_kind, int32_t *out_x,
                    int32_t *out_y) {
  if (wm_dnd_qc == 0) {
    return 0;
  }
  WmDndEv *e = &wm_dnd_q[wm_dnd_qh];
  wm_dnd_qh = (wm_dnd_qh + 1) % WM_DND_Q;
  wm_dnd_qc--;
  if (out_slot != NULL) {
    *out_slot = (int32_t)e->slot;
  }
  if (out_kind != NULL) {
    *out_kind = (int32_t)e->kind;
  }
  if (out_x != NULL) {
    *out_x = (int32_t)e->x;
  }
  if (out_y != NULL) {
    *out_y = (int32_t)e->y;
  }
  return 1;
}

int wm_dragdnd_payload(char *out, int cap) {
  if (out == NULL || cap <= 0 || wm_dnd_buf_len <= 0) {
    return 0;
  }
  int n = wm_dnd_buf_len < cap ? wm_dnd_buf_len : cap;
  memmove(out, wm_dnd_buf, (size_t)n);
  return wm_dnd_buf_len;
}

void wm_dragdnd_set_effect(int64_t id, int effect) {
  if (id <= 0 || id >= WM_MAX_WINDOWS) {
    return;
  }
  wm_windows[id].dnd_effect_wanted = effect; // DND flag（0/1/2/4）
}

int wm_dragdnd_effect(int64_t id) {
  if (id <= 0 || id >= WM_MAX_WINDOWS) {
    return -1;
  }
  WmWindow *w = &wm_windows[id];
  return w->dnd_dest_on ? w->dnd_effect_wanted : -1;
}

int wm_dragdnd_count(void) {
  int n = 0;
  for (int i = 1; i < WM_MAX_WINDOWS; i++) {
    if (wm_windows[i].dnd_dest_on) {
      n++;
    }
  }
  return n;
}

// 拖出：对方程序要数据时按载荷种类提供（Text→set_text、Paths→绝对化后
// set_uris）
static void wm_dnd_on_data_get(GtkWidget *widget, GdkDragContext *ctx,
                               GtkSelectionData *sel, guint info, guint time,
                               gpointer data) {
  (void)widget;
  (void)ctx;
  (void)info;
  (void)time;
  wm_dnd_src_get_calls++;
  if (sel == NULL || wm_dnd_src_len <= 4) {
    return;
  }
  const char *body = wm_dnd_src + 4;
  int blen = wm_dnd_src_len - 4;
  char tmp[WM_DND_PAYLOAD_MAX];
  int n = blen < (int)sizeof(tmp) - 1 ? blen : (int)sizeof(tmp) - 1;
  memmove(tmp, body, (size_t)n);
  tmp[n] = '\0';
  if (wm_dnd_src_kind == 1) {
    gtk_selection_data_set_text(sel, tmp, n);
    return;
  }
  gchar **parts = g_strsplit(tmp, "\n", 0);
  if (parts == NULL) {
    return;
  }
  int cnt = (int)g_strv_length(parts);
  gchar **uris = g_new0(gchar *, (gsize)cnt + 1);
  int m = 0;
  for (int i = 0; i < cnt; i++) {
    if (parts[i][0] == '\0') {
      continue;
    }
    // 相对路径绝对化（g_canonicalize_filename 以 cwd 为基），对方拿到完整位置
    gchar *abs = g_canonicalize_filename(parts[i], NULL);
    // 不存在的路径是死条目（落点拒收整趟拖拽）：跳过；全跳完时 m==0 不给 uris
    if (abs == NULL ||
        !g_file_test(abs, G_FILE_TEST_EXISTS)) {
      g_free(abs);
      continue;
    }
    gchar *uri = g_filename_to_uri(abs, NULL, NULL);
    g_free(abs);
    if (uri != NULL) {
      uris[m++] = uri;
    }
  }
  if (m > 0) {
    gtk_selection_data_set_uris(sel, uris);
  }
  for (int i = 0; i < m; i++) {
    g_free(uris[i]);
  }
  g_free(uris);
  g_strfreev(parts);
}

/* 拖拽图标：不给的话 GTK 默认拿「发起控件的快照」贴指针，我们的发起控件就是整扇
 * 窗口，视觉上变成一整块窗口跟着指针走。所以两档各显式给一个 32px 图标并取中心
 * 当热点：文件档用该文件自己的系统图标（取不到退回文档图标），文本档用文档图标。
 * 主题里也取不到就留着不动（不假装成功）。 */
static void wm_dnd_set_icon(GdkDragContext *ctx, int kind) {
  GdkScreen *screen = gdk_display_get_default_screen(gdk_display_get_default());
  if (screen == NULL) {
    return;
  }
  GtkIconTheme *theme = gtk_icon_theme_get_for_screen(screen);
  if (theme == NULL) {
    return;
  }
  GdkPixbuf *pb = NULL;
  gchar *abs = NULL;
  if (kind == 4 && wm_dnd_src_len > 4) {
    // 第一个路径（相对路径绝对化，与交给对方的 uri 同口径）
    char first[4096];
    int n = 0;
    int i = 4;
    while (i < wm_dnd_src_len && wm_dnd_src[i] != '\n' &&
           n < (int)sizeof(first) - 1) {
      first[n++] = wm_dnd_src[i++];
    }
    first[n] = '\0';
    if (n > 0) {
      abs = g_canonicalize_filename(first, NULL);
      GFile *f = g_file_new_for_path(abs != NULL ? abs : first);
      GFileInfo *info = (f != NULL)
          ? g_file_query_info(f, G_FILE_ATTRIBUTE_STANDARD_ICON,
                              G_FILE_QUERY_INFO_NONE, NULL, NULL)
          : NULL;
      GIcon *gi = (info != NULL) ? g_file_info_get_icon(info) : NULL;
      if (gi != NULL) {
        g_object_ref(gi); // info 释放后还要用
        GtkIconInfo *ii = gtk_icon_theme_lookup_by_gicon(
            theme, gi, 32, GTK_ICON_LOOKUP_FORCE_SIZE);
        if (ii != NULL) {
          pb = gtk_icon_info_load_icon(ii, NULL);
          g_object_unref(ii);
        }
        g_object_unref(gi);
      }
      if (info != NULL) {
        g_object_unref(info);
      }
      if (f != NULL) {
        g_object_unref(f);
      }
    }
  }
  if (pb == NULL) {
    pb = gtk_icon_theme_load_icon(theme, "text-x-generic", 32,
                                  GTK_ICON_LOOKUP_FORCE_SIZE, NULL);
  }
  if (pb != NULL) {
    gtk_drag_set_icon_pixbuf(ctx, pb, gdk_pixbuf_get_width(pb) / 2,
                             gdk_pixbuf_get_height(pb) / 2);
    g_object_unref(pb);
  }
  g_free(abs);
}

// 会话为什么提前收口：GDK 的 cancel（reason：0=没目标 1=用户取消 2=错误）、
// 协议正常收尾 dnd-finished、GTK 的 drag-failed（result：0=成功 1=没目标
// 2=用户取消 3=超时 4=grab 断了 5=错误）。三声分得清「谁先动的手」。
static void wm_dnd_on_ctx_cancel(GdkDragContext *ctx, GdkDragCancelReason reason,
                                 gpointer data) {
  (void)ctx;
  (void)data;
  wm_gtk_dnd_log("ctx-cancel reason=%d", (int)reason);
}

static void wm_dnd_on_ctx_finished(GdkDragContext *ctx, gpointer data) {
  (void)ctx;
  (void)data;
  wm_gtk_dnd_log("dnd-finished");
}

static gboolean wm_dnd_on_drag_failed(GtkWidget *widget, GdkDragContext *ctx,
                                      GtkDragResult result, gpointer data) {
  (void)widget;
  (void)ctx;
  (void)data;
  wm_gtk_dnd_log("drag-failed result=%d", (int)result);
  return FALSE;
}

static void wm_dnd_on_drag_end(GtkWidget *widget, GdkDragContext *ctx,
                               gpointer data) {  (void)data;
  // selected_action 在 drag-end 时仍可读；映射回 DND flag（多位/未知 → 0）
  wm_dnd_src_action = wm_dnd_gdk_to_flag(
      gdk_drag_context_get_selected_action(ctx));
  // 落点（最后悬停的目标窗 XID、以及它是不是自家窗）只能在这声里取——回调返回后
  // GTK 就把 ctx 收尾销毁，后面再 gdk_drag_context_get_* 全是读野指针
  GdkWindow *dw = gdk_drag_context_get_dest_window(ctx);
  wm_dnd_src_dest_xid = -1;
  wm_dnd_src_self_dest = 0;
  if (dw != NULL) {
    if (GDK_IS_X11_DISPLAY(gdk_display_get_default())) {
      wm_dnd_src_dest_xid = (long)gdk_x11_window_get_xid(dw);
    }
    wm_dnd_src_self_dest = (dw == gtk_widget_get_window(widget)) ? 1 : 0;
  }
  wm_dnd_src_ended = 1;
  wm_dnd_src_done = 1;
  wm_gtk_dnd_log("drag-end action=%d grabbed=%d dest=%ld self=%d",
                 wm_dnd_src_action, wm_gtk_pointer_grabbed(),
                 wm_dnd_src_dest_xid, wm_dnd_src_self_dest);
}

static gboolean wm_dnd_src_timeout(gpointer data) {
  (void)data;
  wm_dnd_src_done = 1; // 救场：协议异常丢了 drag-end 也不能永久卡死调用方
  return G_SOURCE_REMOVE;
}

int wm_dragdnd_send(int64_t id, const char *payload, int len, int allowed,
                    int32_t *out_effect) {
  if (out_effect != NULL) {
    *out_effect = 0;
  }
  const char *why = NULL;
  if (id <= 0 || id >= WM_MAX_WINDOWS || payload == NULL || len < 4 ||
      len > WM_DND_PAYLOAD_MAX) {
    why = "args";
  }
  WmWindow *w = (id > 0 && id < WM_MAX_WINDOWS) ? &wm_windows[id] : NULL;
  if (why == NULL && (w == NULL || w->window == NULL)) {
    why = "no_window";
  }
  if (why == NULL && wm_dnd_press == NULL) {
    why = "no_press"; // 键已抬起，或这一拍没赶上按下
  }
  if (why != NULL) {
    wm_gtk_dnd_log("refuse id=%lld why=%s", (long long)id, why);
    return 0; // 无窗口 / 不在「按钮按下」窗口内（须过阈值那一刻调）
  }
  int kind = (unsigned char)payload[0] | ((unsigned char)payload[1] << 8) |
             ((unsigned char)payload[2] << 16) | ((unsigned char)payload[3] << 24);
  if (kind != 1 && kind != 4) {
    wm_gtk_dnd_log("refuse id=%lld why=kind %d", (long long)id, kind);
    return 0; // Html/Img 无系统级形态（与门面判据一致，双保险）
  }
  guint actions = wm_dnd_flag_to_gdk(allowed);
  if (actions == 0) {
    wm_gtk_dnd_log("refuse id=%lld why=actions %d", (long long)id, allowed);
    return 0;
  }
  memmove(wm_dnd_src, payload, (size_t)len);
  wm_dnd_src_len = len;
  wm_dnd_src_kind = kind;
  GdkDisplay *disp = gdk_display_get_default();
  // src_xid 供 end 那条的 dest= 对照（相等就是投回了自己窗口）。
  long src_xid = -1;
  {
    GdkWindow *sw_ = gtk_widget_get_window(w->window);
    if (sw_ != NULL && GDK_IS_X11_DISPLAY(disp)) {
      src_xid = (long)gdk_x11_window_get_xid(sw_);
    }
  }
  int died = 0;
  int fallback = 0; // 1 = 报「没走成」，组件层回落应用内会话
  // 进程内第一次起拖可能被桌面/GTK 的首次抓取收口（会话在起跑线上就 drag-end，
  // 键还按着）。同一形态用户手动拖第二次就能成，所以死在起跑线上时自动重起一次
  // ——第二次用 NULL 事件（GDK_CURRENT_TIME + 当前指针位），不依赖旧时间戳。
  for (int attempt = 0; attempt < 2; attempt++) {
    wm_dnd_src_done = 0;
    wm_dnd_src_ended = 0;
    wm_dnd_src_action = 0;
    wm_dnd_src_get_calls = 0; // 每趟单独计
    wm_dnd_src_dest_xid = -1;
    wm_dnd_src_self_dest = 0;
    GtkTargetList *targets = gtk_target_list_new(NULL, 0);
    if (kind == 1) {
      gtk_target_list_add_text_targets(targets, 0);
    } else {
      gtk_target_list_add_uri_targets(targets, 0);
    }
    gulong s_get = g_signal_connect(w->window, "drag-data-get",
                                    G_CALLBACK(wm_dnd_on_data_get), w);
    gulong s_end = g_signal_connect(w->window, "drag-end",
                                    G_CALLBACK(wm_dnd_on_drag_end), w);
    gulong s_fail = g_signal_connect(w->window, "drag-failed",
                                     G_CALLBACK(wm_dnd_on_drag_failed), w);
    GdkEvent *start_ev = (attempt == 0) ? wm_dnd_press : NULL;
    GdkDragContext *ctx = gtk_drag_begin_with_coordinates(
        w->window, targets, actions, 1, start_ev, -1, -1);
    gtk_target_list_unref(targets);
    gulong s_cancel = 0, s_fin = 0;
    if (ctx != NULL) {
      s_cancel = g_signal_connect(ctx, "cancel",
                                  G_CALLBACK(wm_dnd_on_ctx_cancel), NULL);
      s_fin = g_signal_connect(ctx, "dnd-finished",
                               G_CALLBACK(wm_dnd_on_ctx_finished), NULL);
    }
    if (ctx == NULL) {
      g_signal_handler_disconnect(w->window, s_get);
      g_signal_handler_disconnect(w->window, s_end);
      g_signal_handler_disconnect(w->window, s_fail);
      return 0;
    }
    // 自持一份引用：drag-end 之后 GTK 会放掉它自己那一份，收尾还要用 ctx 走
    // 超时兜底的 gdk_drag_abort——没有这份引用，那时读的就是野指针。
    g_object_ref(ctx);
    wm_dnd_src_begin_us = g_get_real_time();
    wm_dnd_set_icon(ctx, kind);
    wm_gtk_dnd_log(
        "begin id=%lld kind=%d actions=%u grabbed=%d ev_type=%d src_xid=%ld "
        "try=%d",
        (long long)id, kind, actions, wm_gtk_pointer_grabbed(),
        wm_dnd_press != NULL ? (int)wm_dnd_press->type : -1, src_xid,
        attempt + 1);
    guint timer = g_timeout_add_seconds(60, wm_dnd_src_timeout, w);
    while (!wm_dnd_src_done) {
      gtk_main_iteration();
    }
    g_source_remove(timer);
    gboolean ended = wm_dnd_src_ended;
    g_signal_handler_disconnect(w->window, s_get);
    g_signal_handler_disconnect(w->window, s_end);
    g_signal_handler_disconnect(w->window, s_fail);
    g_signal_handler_disconnect(ctx, s_cancel);
    g_signal_handler_disconnect(ctx, s_fin);
    if (!ended) {
      // 超时兜底：drag 上下文还活着，显式 abort 让 GDK 收尾（否则指针 grab
      // 与拖拽光标会留在系统里）
      gdk_drag_abort(ctx, GDK_CURRENT_TIME);
    }
    // drag-end 只是协议收口的那一声，GTK 的 ungrab 与光标恢复排在它后面的事件里。
    // 本进程从 MoonBit 事件栈里起拖（不在 GTK 派发栈内），后半段没人替我们跑完就
    // 返回上层了——先把挂起事件排空。
    int drained = 0;
    while (drained < 200 && gtk_events_pending()) {
      gtk_main_iteration_do(FALSE);
      drained++;
    }
    // gdk_display_device_is_grabbed 读的是 GDK 自己的 grab 账：ungrab 之后要等
    // 服务端回执（异步 roundtrip）才销账。读之前先 sync，否则「账还没跟上」会被
    // 误判成「grab 没还」。
    gdk_display_sync(disp);
    int grabbed = wm_gtk_pointer_grabbed();
    // 落点读数取 drag-end 回调里存下的那份（dxid/self_dest），不再碰 ctx
    wm_gtk_dnd_log(
        "end id=%lld ended=%d get_calls=%d drained=%d grabbed=%d try=%d",
        (long long)id, (int)ended, wm_dnd_src_get_calls, drained, grabbed,
        attempt + 1);
    if (grabbed) {
      // sync 后账上仍挂着 = 这条会话的指针 grab 确实没还。GTK3 在 X11 用
      // XIGrabDevice 取指针，还也必须走 GDK 的 device ungrab（XIUngrabDevice）；
      // XUngrabPointer 只动 core 指针 grab，对 XI2 grab 无效，也改不了这本账。
      // gdk_seat_ungrab 只还本进程取下的 grab，不碰别家程序。
      GdkSeat *seat = gdk_display_get_default_seat(disp);
      if (seat != NULL) {
        gdk_seat_ungrab(seat);
        gdk_display_sync(disp);
        while (drained < 400 && gtk_events_pending()) {
          gtk_main_iteration_do(FALSE);
          drained++;
        }
      }
      wm_gtk_dnd_log("post-ungrab id=%lld drained=%d grabbed=%d",
                     (long long)id, drained, wm_gtk_pointer_grabbed());
    }
    // 起拖时 GTK 把拖拽光标设在源窗的 GdkWindow 上，drag-end 时复位；复位漏掉
    // 就一路跟着指针走。这里清成 NULL（跟随主题默认形状），并把宿主缓存的形状
    // 置为未知——下一次派发指针移动时按命中路径重装。
    GdkWindow *top = gtk_widget_get_window(w->window);
    GdkWindow *area_gw =
        (w->area != NULL) ? gtk_widget_get_window(w->area) : NULL;
    if (top != NULL) {
      gdk_window_set_cursor(top, NULL);
    }
    if (area_gw != NULL) {
      gdk_window_set_cursor(area_gw, NULL);
    }
    w->cursor_kind = -1;
    gdk_display_flush(disp);
    // 会话没跑起来也按「没走成」收（上面已复位 grab/光标/形状，不留残留）。判据
    // 三件同时成立才算：drag-end 来得比人手拖出一趟还早、这趟没进过任何别家的窗、
    // 鼠标左键此刻仍按着（还在拖，只是协议起不来）。报「没走成」让组件层回落应用内
    // 会话；键已抬起的趟子不报，免得凭空拖出一段。
    gint64 alive_us = g_get_real_time() - wm_dnd_src_begin_us;
    int reached = (wm_dnd_src_dest_xid >= 0 && !wm_dnd_src_self_dest);
    int still_down = wm_gtk_button1_down();
    died = ended && !reached && alive_us < 400000 && still_down;
    if (died) {
      wm_gtk_dnd_log("session-died id=%lld try=%d alive_us=%lld dest=%ld "
                     "self=%d get_calls=%d",
                     (long long)id, attempt + 1, (long long)alive_us,
                     wm_dnd_src_dest_xid, wm_dnd_src_self_dest,
                     wm_dnd_src_get_calls);
    }
    g_object_unref(ctx); // 交回起拖时自持的那一份
    if (died) {
      wm_dnd_src_action = 0; // 起跑线收口没有真正成交，效果按 0 报
    }
    fallback = died;
    if (!died || attempt == 1) {
      break;
    }
    // 重起前把这一趟收尾留下的事件跑干净，并确认键还按着（期间松手就不重试，
    // 免得凭空再拖出一段；键已抬起按「取消」收，不回落应用内）。
    while (gtk_events_pending()) {
      gtk_main_iteration_do(FALSE);
    }
    if (!wm_gtk_button1_down()) {
      fallback = 0;
      break;
    }
    wm_gtk_dnd_log("session-retry id=%lld", (long long)id);
  }
  if (wm_dnd_press != NULL) {
    gdk_event_free(wm_dnd_press);
    wm_dnd_press = NULL;
  }
  if (out_effect != NULL) {
    *out_effect = (int32_t)wm_dnd_src_action;
  }
  return fallback ? 0 : 1;
}

/* ---- 系统托盘（W20c）GTK 分支占位：Linux 的托盘走纯 MoonBit 的 SNI 协议栈
 * （yue/dbus/sni.mbt，会话总线直连面板），不经 GTK 的 GtkStatusIcon（GTK3 里
 * 已弃用且面板不认）。这里给可编译的失败桩：supported 恒 0、建项恒 0，让
 * 门面走「SNI 优先、回退原生」里的原生分支判不可用，最终 user 拿到 SNI。 */
int wm_tray_supported(void) { return 0; }
int wm_tray_new(int icon_slot, const char *tip) {
  (void)icon_slot;
  (void)tip;
  return 0;
}
void wm_tray_set_tooltip(int slot, const char *tip) {
  (void)slot;
  (void)tip;
}
void wm_tray_set_icon(int slot, int icon_slot) {
  (void)slot;
  (void)icon_slot;
}
void wm_tray_set_icon_template(int slot, int icon_slot) {
  (void)slot;
  (void)icon_slot;
}
void wm_tray_set_menu(int slot, int menu_handle) {
  (void)slot;
  (void)menu_handle;
}
int wm_tray_popup(int slot) {
  (void)slot;
  return 0;
}
void wm_tray_remove(int slot) { (void)slot; }
int wm_tray_poll(int32_t *out_slot, int32_t *out_kind) {
  (void)out_slot;
  (void)out_kind;
  return 0;
}
int wm_tray_count(void) { return 0; }
int wm_tray_tooltip(int slot, char *out, int cap) {
  (void)slot;
  if (out != NULL && cap > 0) {
    out[0] = '\0';
  }
  return 0;
}
int wm_menu_popup_new(void) { return 0; }

/* ---- 桌面通知（W21a）GTK 分支占位：Linux 的通知走纯 MoonBit 的
 * org.freedesktop.Notifications（gui/dbus/notify.mbt），不经 GTK；
 * 可编译的失败桩让门面走 DBus 分支（supported 恒 0）。 */
int wm_notify_supported(void) { return 0; }
int wm_notify_send(int icon_slot, const char *title, const char *text,
                   int kind, int urgent) {
  (void)icon_slot;
  (void)title;
  (void)text;
  (void)kind;
  (void)urgent;
  return 0;
}
/* 系统权限 / 屏幕色温的空桩住声明者 sys 的桩（sys/sys_stub.c）：sys 的
 * 白盒测试 exe 只链 sys 包，占位放这边时 Windows 链接 LNK2019。 */
/* 任务栏进度（§6.3）占位：Linux（Unity LauncherEntry）与 macOS（NSDockTile
 * 角标）不做跨平台门面合流，这里的失败桩让调用方走 unsupported 降级，
 * 不断链接符号。 */
int wm_taskbar_supported(void) { return 0; }
int wm_taskbar_set_progress(int64_t id, int64_t value, int64_t total) {
  (void)id;
  (void)value;
  (void)total;
  return 0;
}
int wm_taskbar_set_state(int64_t id, int state) {
  (void)id;
  (void)state;
  return 0;
}
int wm_notify_update(int slot, const char *title, const char *text, int kind,
                     int urgent) {
  (void)slot;
  (void)title;
  (void)text;
  (void)kind;
  (void)urgent;
  return 0;
}
void wm_notify_close(int slot) { (void)slot; }
int wm_notify_count(void) { return 0; }
int wm_notify_title(int slot, char *out, int cap) {
  (void)slot;
  if (out != NULL && cap > 0) {
    out[0] = '\0';
  }
  return 0;
}

/* ---- 原生消息框（W20d）GTK 分支：GtkMessageDialog 跑模态 run()，返回
 * GtkResponseType；MoonBit 侧返回值编号口径与 Win32 对齐（1 OK/2 CANCEL/
 * 3 ABORT/4 RETRY/5 IGNORE/6 YES/7 NO）。uType 里的图标/按钮段由 MoonBit 纯
 * 函数给出，这里反解成 GtkMessageType 与按钮集——各平台映射同一套语义常量，
 * 故两端的「错误 + 是/否/取消」落到各自的等价控件。 */
int wm_message_box(const char *title, const char *text, int utype) {
  GtkMessageType mt = GTK_MESSAGE_INFO;
  switch (utype & 0xF0) {
    case 0x10:
      mt = GTK_MESSAGE_ERROR;
      break;
    case 0x20:
      mt = GTK_MESSAGE_QUESTION;
      break;
    case 0x30:
      mt = GTK_MESSAGE_WARNING;
      break;
    default:
      mt = GTK_MESSAGE_INFO;
      break;
  }
  GtkButtonsType bt = GTK_BUTTONS_OK;
  switch (utype & 0xF) {
    case 0x1:
      bt = GTK_BUTTONS_OK_CANCEL;
      break;
    case 0x2:
      bt = GTK_BUTTONS_NONE; // 中止/重试/忽略：GTK 无常量表，自加按钮
      break;
    case 0x3:
      bt = GTK_BUTTONS_NONE; // 是/否/取消
      break;
    case 0x4:
      bt = GTK_BUTTONS_YES_NO;
      break;
    case 0x5:
      bt = GTK_BUTTONS_NONE; // 重试/取消
      break;
    default:
      bt = GTK_BUTTONS_OK;
      break;
  }
  GtkWidget *dlg =
      gtk_message_dialog_new(NULL, GTK_DIALOG_MODAL, mt, bt, "%s",
                             text != NULL ? text : "");
  if (title != NULL) {
    gtk_window_set_title(GTK_WINDOW(dlg), title);
  }
  // GTK_BUTTONS_NONE 的三组手工补按钮（response 用 Win32 编号语义）
  if ((utype & 0xF) == 0x2) {
    gtk_dialog_add_button(GTK_DIALOG(dlg), "_Abort", 3);
    gtk_dialog_add_button(GTK_DIALOG(dlg), "_Retry", 4);
    gtk_dialog_add_button(GTK_DIALOG(dlg), "_Ignore", 5);
  } else if ((utype & 0xF) == 0x3) {
    gtk_dialog_add_button(GTK_DIALOG(dlg), "_Yes", 6);
    gtk_dialog_add_button(GTK_DIALOG(dlg), "_No", 7);
    gtk_dialog_add_button(GTK_DIALOG(dlg), "_Cancel", 2);
  } else if ((utype & 0xF) == 0x5) {
    gtk_dialog_add_button(GTK_DIALOG(dlg), "_Retry", 4);
    gtk_dialog_add_button(GTK_DIALOG(dlg), "_Cancel", 2);
  }
  gint r = gtk_dialog_run(GTK_DIALOG(dlg));
  gtk_widget_destroy(dlg);
  return (int)r;
}

int64_t wm_now_ms(void) {
  struct timespec ts;
  clock_gettime(CLOCK_MONOTONIC, &ts);
  return (int64_t)ts.tv_sec * 1000 + ts.tv_nsec / 1000000;
}

int64_t wm_now_us(void) {
  // 微秒单调时钟：帧账本要分辨 60/120Hz 的帧间隔，毫秒精度不够
  struct timespec ts;
  clock_gettime(CLOCK_MONOTONIC, &ts);
  return (int64_t)ts.tv_sec * 1000000 + ts.tv_nsec / 1000;
}

int wm_vsync_supported(void) { return 0; }
int wm_vsync_start(void) { return 0; }
void wm_vsync_stop(void) {}
int wm_vsync_take(void) { return 0; }
int64_t wm_vsync_target_us(void) { return 0; }
int wm_display_hz(void) { return 60; }


/* ---- 系统深浅偏好与主色（主题跟随系统用） ----
 * 读 gsettings（GNOME 的 org.gnome.desktop.interface）：color-scheme 优先，
 * 老版本退回 gtk-theme 名字里的 "-dark"。字符串写进调用方给的缓冲并返回长度，
 * 0 表示读不到（非 GNOME 桌面、schema 不存在）——由 MoonBit 侧决定退路。
 * GSettings 对象建一次常驻（每拍轮询新建/销毁会反复走 dconf）。 */
typedef struct {
  GSettings *s;
  GSettingsSchema *schema;
} GsHolder;

static GsHolder gs_iface = { NULL, NULL };
static GsHolder gs_prefs = { NULL, NULL };

/* schema 存在才建 GSettings（非 GNOME 桌面上这些 schema 根本没有）；
 * 建好就常驻，每拍轮询不重复走 dconf。 */
static void gs_open(GsHolder *h, const char *name) {
  if (h->schema != NULL) {
    return;
  }
  GSettingsSchemaSource *src = g_settings_schema_source_get_default();
  if (src == NULL) {
    return;
  }
  h->schema = g_settings_schema_source_lookup(src, name, TRUE);
  if (h->schema != NULL) {
    h->s = g_settings_new(name);
  }
}

static int gs_read(GsHolder *h, const char *key, char *out, int cap) {
  if (out == NULL || cap < 1) {
    return 0;
  }
  out[0] = '\0';
  gs_open(h, h == &gs_iface ? "org.gnome.desktop.interface"
                            : "org.gnome.desktop.wm.preferences");
  if (h->s == NULL || !g_settings_schema_has_key(h->schema, key)) {
    return 0;
  }
  gchar *v = g_settings_get_string(h->s, key);
  if (v == NULL) {
    return 0;
  }
  int n = (int)strlen(v);
  if (n >= cap) {
    n = cap - 1;
  }
  memcpy(out, v, (size_t)n);
  out[n] = '\0';
  g_free(v);
  return n;
}

/* "dark" / "light" / ""（未知）。color-scheme 优先，老版本退回 gtk-theme 名。 */
int wm_sys_color_scheme(char *out, int cap) {
  if (out == NULL || cap < 1) {
    return 0;
  }
  out[0] = '\0';
  char buf[64];
  if (gs_read(&gs_iface, "color-scheme", buf, (int)sizeof(buf)) > 0) {
    if (strstr(buf, "dark") != NULL) {
      return (int)strlen(strcpy(out, "dark"));
    }
    if (strstr(buf, "light") != NULL) {
      return (int)strlen(strcpy(out, "light"));
    }
  }
  if (gs_read(&gs_iface, "gtk-theme", buf, (int)sizeof(buf)) > 0) {
    // 主题名里的 dark/light 大小写不一（Adwaita-dark、Orchis-Teal-Light-Compact）
    for (int i = 0; buf[i] != '\0'; i++) {
      buf[i] = (char)g_ascii_tolower(buf[i]);
    }
    if (strstr(buf, "dark") != NULL) {
      return (int)strlen(strcpy(out, "dark"));
    }
    if (strstr(buf, "light") != NULL) {
      return (int)strlen(strcpy(out, "light"));
    }
  }
  return 0;
}

/* "#rrggbb" / ""（系统没有主色概念）。GNOME 的 accent-color 是**名字**
 * （blue/teal…），查表转 hex；button-settings 里若直接写了十六进制就用它。 */
int wm_sys_accent(char *out, int cap) {
  if (out == NULL || cap < 1) {
    return 0;
  }
  out[0] = '\0';
  char buf[64];
  int n = gs_read(&gs_prefs, "button-settings", buf, (int)sizeof(buf));
  if (n > 0 && buf[0] == '#') {
    return (int)strlen(strcpy(out, buf));
  }
  if (gs_read(&gs_iface, "accent-color", buf, (int)sizeof(buf)) > 0) {
    struct Pair { const char *name; const char *hex; };
    static const struct Pair table[] = {
        { "blue", "#3584e4" },        { "teal", "#2190a4" },
        { "green", "#3a944a" },       { "yellow", "#c88800" },
        { "orange", "#ed5b00" },      { "red", "#da3450" },
        { "pink", "#d56199" },        { "purple", "#9141ac" },
        { "slate", "#6e7688" },       { "violet", "#7d6db8" },
        { "summer-blue", "#6cb5d6" }, { "forest-green", "#6d8762" },
        { "magenta", "#a1529c" },     { NULL, NULL },
    };
    for (int i = 0; table[i].name != NULL; i++) {
      if (strcmp(buf, table[i].name) == 0) {
        return (int)strlen(strcpy(out, table[i].hex));
      }
    }
  }
  return 0;
}

/* 本地时区的今天，打包成 年*10000 + 月*100 + 日（月/日 1 起始）。
 * 用日历时间 + localtime_r 走系统时区；失败返回 0，由 MoonBit 侧决定退路。 */
int64_t wm_local_date(void) {
  time_t now = time(NULL);
  struct tm tm_buf;
  if (now == (time_t)-1 || localtime_r(&now, &tm_buf) == NULL) {
    return 0;
  }
  return (int64_t)(tm_buf.tm_year + 1900) * 10000 +
         (int64_t)(tm_buf.tm_mon + 1) * 100 + (int64_t)tm_buf.tm_mday;
}

// ---------- 文件对话框（sys 线：yue/sys/dialog.mbt 的 GTK 端） ----------

#define WM_DLG_MAX 8
static GtkWidget *wm_dialogs[WM_DLG_MAX];
static int wm_dlg_accepted[WM_DLG_MAX]; // run 后用户确认过才允许取结果

static int64_t wm_dlg_put(GtkWidget *dlg) {
  for (int i = 0; i < WM_DLG_MAX; i++) {
    if (wm_dialogs[i] == NULL) {
      // 槽位号 +1 作句柄（0 保留为无效）
      wm_dialogs[i] = dlg;
      return (int64_t)(i + 1);
    }
  }
  gtk_widget_destroy(dlg);
  return 0;
}

static GtkWidget *wm_dlg_of(int64_t id) {
  if (id <= 0 || id > WM_DLG_MAX) {
    return NULL;
  }
  return wm_dialogs[id - 1];
}

static void wm_dlg_free(int64_t id) {
  if (id <= 0 || id > WM_DLG_MAX) {
    return;
  }
  wm_dlg_accepted[id - 1] = 0;
  if (wm_dialogs[id - 1] != NULL) {
    gtk_widget_destroy(wm_dialogs[id - 1]);
    wm_dialogs[id - 1] = NULL;
  }
}

/* 建 GtkFileChooserDialog：save=0 打开（OPEN）/1 保存（SAVE）。
 * 无显示连接（无头测试环境）时返回 0——句柄无效，各接口安全退化。 */
static int64_t wm_file_dialog_new(int save) {
  if (!gtk_init_check(NULL, NULL)) {
    return 0;
  }
  GtkWidget *dlg = gtk_file_chooser_dialog_new(
      save ? "保存文件" : "打开文件", NULL, save ? GTK_FILE_CHOOSER_ACTION_SAVE
                                                        : GTK_FILE_CHOOSER_ACTION_OPEN,
      "_取消", GTK_RESPONSE_CANCEL, save ? "_保存" : "_打开",
      GTK_RESPONSE_ACCEPT, NULL);
  if (dlg == NULL) {
    return 0;
  }
  return wm_dlg_put(dlg);
}

int64_t wm_file_open_dialog_new(void) { return wm_file_dialog_new(0); }

int64_t wm_file_save_dialog_new(void) { return wm_file_dialog_new(1); }

/* 选项位：1<<0 选文件夹 1<<1 多选 1<<2 显示隐藏。 */
void wm_file_dialog_set_options(int64_t id, int32_t options) {
  GtkFileChooser *fc = GTK_FILE_CHOOSER(wm_dlg_of(id));
  if (fc == NULL) {
    return;
  }
  if (options & 1) {
    gtk_file_chooser_set_action(fc, GTK_FILE_CHOOSER_ACTION_SELECT_FOLDER);
  }
  gtk_file_chooser_set_select_multiple(fc, (options & 2) != 0);
  gtk_file_chooser_set_show_hidden(fc, (options & 4) != 0);
}

/* filters 打包："描述:扩展1,扩展2|描述2:扩展3"（'*' 匹配全部）。 */
void wm_file_dialog_set_filters(int64_t id, const char *filters) {
  GtkFileChooser *fc = GTK_FILE_CHOOSER(wm_dlg_of(id));
  if (fc == NULL || filters == NULL) {
    return;
  }
  // 清旧过滤器（GTK 无清空 API，逐个 remove）
  GSList *old = gtk_file_chooser_list_filters(fc);
  for (GSList *p = old; p != NULL; p = p->next) {
    gtk_file_chooser_remove_filter(fc, GTK_FILE_FILTER(p->data));
  }
  if (old != NULL) {
    g_slist_free(old);
  }
  const char *pos = filters;
  while (*pos != '\0') {
    const char *bar = strchr(pos, '|');
    size_t glen = bar != NULL ? (size_t)(bar - pos) : strlen(pos);
    char group[256];
    if (glen >= sizeof(group)) {
      glen = sizeof(group) - 1;
    }
    memcpy(group, pos, glen);
    group[glen] = '\0';
    const char *colon = strchr(group, ':');
    if (colon != NULL) {
      GtkFileFilter *f = gtk_file_filter_new();
      char desc[128];
      size_t dl = (size_t)(colon - group);
      if (dl >= sizeof(desc)) {
        dl = sizeof(desc) - 1;
      }
      memcpy(desc, group, dl);
      desc[dl] = '\0';
      gtk_file_filter_set_name(f, desc);
      const char *ep = colon + 1;
      while (*ep != '\0') {
        const char *comma = strchr(ep, ',');
        size_t el = comma != NULL ? (size_t)(comma - ep) : strlen(ep);
        char pat[64];
        if (el >= sizeof(pat)) {
          el = sizeof(pat) - 1;
        }
        memcpy(pat, ep, el);
        pat[el] = '\0';
        if (strcmp(pat, "*") == 0) {
          gtk_file_filter_add_pattern(f, "*");
        } else {
          char dotpat[68];
          snprintf(dotpat, sizeof(dotpat), "*.%s", pat);
          gtk_file_filter_add_pattern(f, dotpat);
        }
        ep = comma != NULL ? comma + 1 : ep + el;
      }
      gtk_file_chooser_add_filter(fc, f);
    }
    pos = bar != NULL ? bar + 1 : pos + glen;
  }
}

void wm_file_dialog_set_folder(int64_t id, const char *folder) {
  GtkFileChooser *fc = GTK_FILE_CHOOSER(wm_dlg_of(id));
  if (fc != NULL && folder != NULL) {
    gtk_file_chooser_set_current_folder_uri(fc, folder);
  }
}

void wm_file_dialog_set_filename(int64_t id, const char *filename) {
  GtkFileChooser *fc = GTK_FILE_CHOOSER(wm_dlg_of(id));
  if (fc != NULL && filename != NULL) {
    gtk_file_chooser_set_current_name(fc, filename);
  }
}

/* 模态运行：parent_id 是 wm 窗口槽 id（0 = 无父窗口）。返回 1=确认。 */
int32_t wm_file_dialog_run_for_window(int64_t id, int64_t parent_id) {
  GtkWidget *dlg = wm_dlg_of(id);
  if (dlg == NULL) {
    return 0;
  }
  GtkWidget *parent = parent_id > 0 && parent_id <= WM_MAX_WINDOWS
                          ? wm_windows[(int)parent_id - 1].window
                          : NULL;
  if (parent != NULL) {
    gtk_window_set_transient_for(GTK_WINDOW(dlg), GTK_WINDOW(parent));
  }
  gint resp = gtk_dialog_run(GTK_DIALOG(dlg));
  wm_dlg_accepted[id - 1] = resp == GTK_RESPONSE_ACCEPT;
  return resp == GTK_RESPONSE_ACCEPT ? 1 : 0;
}

/* 用户选中的路径（未确认/多选时取首个；空串 = 无）。
 * 只在 run 后用户确认过才查——未 run 的 chooser 内部文件系统模型
 * 未初始化，取结果会段错误（本机实测 get_uri），提前返回空串。
 * 取 filename 而不是 uri：`get_uri` 给的是百分号编码串（中文目录回来是
 * `/home/x/%E4%B8%8B%E8%BD%BD`、空格是 `%20`），原样喂给文件 API 必失败；
 * `get_filename` 已经是本地 UTF-8 路径。回收站/远端 URI 拿不到本地文件名，
 * 返回空串——与 Windows 侧 `SIGDN_FILESYSPATH` 同口径。 */
void *wm_file_dialog_get_result(int64_t id) {
  GtkFileChooser *fc = GTK_FILE_CHOOSER(wm_dlg_of(id));
  if (fc == NULL || !wm_dlg_accepted[id - 1]) {
    return moonbit_make_bytes(0, 0);
  }
  gchar *name = gtk_file_chooser_get_filename(fc);
  if (name == NULL) {
    return moonbit_make_bytes(0, 0);
  }
  size_t len = strlen(name);
  void *out = moonbit_make_bytes((int)len, 0);
  if (len > 0) {
    memcpy(out, name, len);
  }
  g_free(name);
  return out;
}

/* ---------- 剪贴板（sys/clipboard.mbt 的 Linux 落点）----------
 * GtkClipboard 直接用：本归档已链 GTK3，sys 的 extern 直链 win 桩与
 * `wm_file_*` 是同一条先例。没跑过 gtk_init 的纯命令行消费者（无头测试）
 * 探测给 0，MoonBit 侧退回命令线 xclip——不在这里替宿主 gdk_init。 */
int wm_clipboard_available(void) {
  return gdk_display_get_default() != NULL ? 1 : 0;
}

// 读剪贴板文本（UTF-8）：没有显示服务或没有文本时 *ok=0、给空 Bytes。
void *wm_clipboard_get_text(int32_t *ok) {
  *ok = 0;
  if (!wm_clipboard_available()) {
    return moonbit_make_bytes(0, 0);
  }
  GtkClipboard *cb = gtk_clipboard_get(GDK_SELECTION_CLIPBOARD);
  gchar *t = gtk_clipboard_wait_for_text(cb);
  if (t == NULL) {
    // 首问常输给选区属主握手（Cinnamon 的剪贴板管理器接管后尤甚）：
    // 把已就绪的事件跑一轮再问一次，第二次必中的真机症状由此收掉。
    while (g_main_context_pending(NULL)) {
      g_main_context_iteration(NULL, FALSE);
    }
    t = gtk_clipboard_wait_for_text(cb);
  }
  if (t == NULL) {
    return moonbit_make_bytes(0, 0);
  }
  size_t len = strlen(t);
  void *out = moonbit_make_bytes((int)len, 0);
  if (len > 0) {
    memcpy(out, t, len);
  }
  g_free(t);
  *ok = 1;
  return out;
}

// 写剪贴板。set_text 只登记本进程为选区主人，所以紧跟一次 store 把内容
// 交给会话里的剪贴板管理器——少了它，应用退出后别处就再也读不到。
int wm_clipboard_set_text(const char *text) {
  if (text == NULL || !wm_clipboard_available()) {
    return 0;
  }
  GtkClipboard *cb = gtk_clipboard_get(GDK_SELECTION_CLIPBOARD);
  gtk_clipboard_set_text(cb, text, -1);
  gtk_clipboard_store(cb);
  return 1;
}

/* 关闭并释放对话框（run 之后调用；未 run 过也能安全释放）。 */
void wm_file_dialog_destroy(int64_t id) { wm_dlg_free(id); }

/* ---------------- 全局热键（XGrabKey，W22 的 Linux/X11 档） ----------------
 * 与 Windows 分支三件套同形同语义：id 即槽号（1 起）、fired 位图、poll 由
 * MoonBit 宿主泵里抽取。键码参数在 Windows 分支收 vk、这里按 win/hotkey.mbt
 * 的两套码约定收 X11 keysym（XKeysymToKeycode 现场换键码）。
 * grab 落在本进程自开的 X 连接上（与 GTK 主连接互不相干，被抓的 KeyPress
 * 只进本连接队列，poll 用 XPending 非阻塞抽）。
 * 变体抓取：CapsLock(LockMask)/NumLock(Mod2Mask) 任一状态下热键都得活着，
 * 四个变体一次抓满；ScrollLock(Mod5Mask) 不抓变体，匹配时屏蔽。
 * Wayland 会话恒 unsupported（WAYLAND_DISPLAY 非空即 0）：XWayland 的 grab
 * 只在 X11 窗口持焦点时生效，拿不到真全局性——按「没做」回报，不装成功。 */
#define WM_MAX_HOTKEYS 32

static Display *wm_hk_dpy = NULL;
static Window wm_hk_root = None;
static int wm_hk_keycode[WM_MAX_HOTKEYS]; // 已抓键码；与 wm_hotkeys 同生命周期
static int wm_hk_mods[WM_MAX_HOTKEYS];    // base 修饰位（X11 掩码口径）
static int wm_hotkeys[WM_MAX_HOTKEYS];    // 1 = 已注册；下标即对外 id
static int wm_hotkey_fired[WM_MAX_HOTKEYS]; // 1 = 本轮已触发待取
static int wm_hotkey_fired_count = 0;

static int wm_hk_error_flag = 0;
static int wm_hk_error_trap(Display *d, XErrorEvent *e) {
  (void)d;
  (void)e;
  wm_hk_error_flag = 1;
  return 0;
}

static int wm_hk_x11_mods(int mods) {
  int m = 0;
  if (mods & 1) {
    m |= ShiftMask;
  }
  if (mods & 2) {
    m |= ControlMask;
  }
  if (mods & 4) {
    m |= Mod1Mask; // Alt
  }
  if (mods & 8) {
    m |= Mod4Mask; // Super/Meta
  }
  return m;
}

int wm_hotkey_supported(void) {
  static int probed = -1;
  if (probed >= 0) {
    return probed;
  }
  probed = 0;
  const char *wl = getenv("WAYLAND_DISPLAY");
  if (wl && wl[0]) {
    return probed;
  }
  Display *d = XOpenDisplay(NULL);
  if (!d) {
    return probed;
  }
  XCloseDisplay(d);
  probed = 1;
  return probed;
}

int wm_hotkey_register(int mods, int vk, int keysym) {
  (void)vk; // Windows 口径，本分支不用
  if (!wm_hotkey_supported()) {
    return 0;
  }
  if (!wm_hk_dpy) {
    wm_hk_dpy = XOpenDisplay(NULL);
    if (!wm_hk_dpy) {
      return 0;
    }
    wm_hk_root = DefaultRootWindow(wm_hk_dpy);
  }
  int base = wm_hk_x11_mods(mods);
  if (base == 0) {
    return 0; // 裸键拒绝：整键被抓走太霸道，与 Windows 口径一致
  }
  KeyCode kc = XKeysymToKeycode(wm_hk_dpy, (KeySym)keysym);
  if (kc == 0) {
    return 0;
  }
  int slot = -1;
  for (int i = 1; i < WM_MAX_HOTKEYS; i++) {
    if (!wm_hotkeys[i]) {
      slot = i;
      break;
    }
  }
  if (slot < 0) {
    return 0;
  }
  // XGrabKey 的错误（组合被别的程序占用给 BadAccess）是异步的：临时挂错误
  // 陷阱 + XSync 才知道结果；任一变体失败就整体撤回、按失败回报。
  XSync(wm_hk_dpy, False);
  int (*old_handler)(Display *, XErrorEvent *) =
      XSetErrorHandler(wm_hk_error_trap);
  wm_hk_error_flag = 0;
  const int variants[4] = {0, LockMask, Mod2Mask, LockMask | Mod2Mask};
  for (int i = 0; i < 4; i++) {
    XGrabKey(wm_hk_dpy, kc, (unsigned)(base | variants[i]), wm_hk_root, False,
             GrabModeAsync, GrabModeAsync);
  }
  XSync(wm_hk_dpy, False);
  XSetErrorHandler(old_handler);
  if (wm_hk_error_flag) {
    XUngrabKey(wm_hk_dpy, kc, AnyModifier, wm_hk_root);
    XSync(wm_hk_dpy, False);
    return 0;
  }
  wm_hotkeys[slot] = 1;
  wm_hotkey_fired[slot] = 0;
  wm_hk_keycode[slot] = (int)kc;
  wm_hk_mods[slot] = base;
  return slot;
}

/* 注销：幂等。AnyModifier 一次解掉该键码在本进程抓的所有变体。 */
void wm_hotkey_unregister(int id) {
  if (id <= 0 || id >= WM_MAX_HOTKEYS || !wm_hotkeys[id] || !wm_hk_dpy) {
    return;
  }
  XUngrabKey(wm_hk_dpy, (KeyCode)wm_hk_keycode[id], AnyModifier, wm_hk_root);
  XSync(wm_hk_dpy, False);
  wm_hotkeys[id] = 0;
  if (wm_hotkey_fired[id]) {
    wm_hotkey_fired[id] = 0;
    wm_hotkey_fired_count--;
  }
}

/* 抽一个已触发的热键 id（无则 0）：先排空本连接上的事件（KeyPress 按键码
 * + 有效修饰位匹配到槽；Lock/NumLock/ScrollLock 状态位一律屏蔽），再按
 * 槽号序交出一个 fired。 */
int wm_hotkey_poll(void) {
  if (!wm_hk_dpy) {
    return 0;
  }
  while (XPending(wm_hk_dpy)) {
    XEvent ev;
    XNextEvent(wm_hk_dpy, &ev);
    if (ev.type != KeyPress) {
      continue;
    }
    int state = (int)(ev.xkey.state &
                      (ShiftMask | ControlMask | Mod1Mask | Mod4Mask));
    int kc = (int)ev.xkey.keycode;
    for (int i = 1; i < WM_MAX_HOTKEYS; i++) {
      if (wm_hotkeys[i] && wm_hk_keycode[i] == kc && wm_hk_mods[i] == state) {
        if (!wm_hotkey_fired[i]) {
          wm_hotkey_fired[i] = 1;
          wm_hotkey_fired_count++;
        }
      }
    }
  }
  if (wm_hotkey_fired_count < 1) {
    return 0;
  }
  for (int i = 1; i < WM_MAX_HOTKEYS; i++) {
    if (wm_hotkey_fired[i]) {
      wm_hotkey_fired[i] = 0;
      wm_hotkey_fired_count--;
      return i;
    }
  }
  return 0;
}

/* 单实例：Linux 走 D-Bus 名字声称（dbus/instance.mbt），没有会话总线时走
 * shell 的 POSIX 套接字臂，本支只保证 wm_inst_* 符号不断。 */
int wm_inst_supported(void) { return 0; }
int wm_inst_listen(const char *slug) {
  (void)slug;
  return -1;
}
int wm_inst_wake(const char *slug, const char *data, int32_t len) {
  (void)slug;
  (void)data;
  (void)len;
  return -1;
}
int wm_inst_poll(void) { return 0; }
int wm_inst_take(char *out, int32_t cap) {
  (void)out;
  (void)cap;
  return 0;
}
int wm_inst_last_errno(void) { return 0; }
void wm_inst_release(void) {}


#elif defined(WM_STUB_MAC)

// ---------------- macOS 后端（Cocoa，prebuild 带 -x objective-c 专编） ----------------
//
// 这一支是 Objective-C：本文件由 scripts/prebuild 钩子 的 Darwin 分支带
// `-x objective-c -fobjc-arc -DWM_STUB_MAC` 编成 build/libyue_win_stub_mac.a，
// 经 link_flags 传给 win/sys/web 三个包。moon 的 native-stub 在 macOS 上编本
// 文件时不带这个宏、且落不进 `!defined(__linux__) && !defined(__APPLE__)`
// 那条占位分支，于是编出空翻译单元——与 Linux 的 GTK 完全同一套路（防双定义）。
//
// 三条与 GTK/Win32 支不同的形态约束（都写进 docs/zh/adaptation.md）：
// - **循环归 MoonBit**：不自带 `[NSApp run]`。等待用 `nextEventMatchingMask:
//   untilDate:`（AppKit 自己的阻塞取事件），跑事件用 `sendEvent:` 派给
//   NSView 子类；跨线程唤醒走 `postEvent:` 投一个 NSApplicationDefined 事件，
//   取到它就只当「醒了」、不进队列。
// - **坐标与尺度**：整栈逻辑单位口径，Cocoa 的点（point）就是 MoonBit 的
//   窗口单位，账本、事件、矩形出口全部直通无换算。点↔像素的比例只留在
//   两处贴帧消费点——drawRect 把物理位图折回点摆位、逐像素透明命中把视图
//   点乘回 backing 像素——以及 L1 的 surface 尺寸折算（wm_l1_try）与
//   wm_scale 出口。绘制区视图**不设 isFlipped**：非翻转视图里
//   `CGContextDrawImage` 的图像第一行正好落在矩形顶边（与本栈 Bitmap 同向），
//   鼠标 y 用 `bounds.height - p.y` 换。
// - **菜单/托盘/通知是 App 级**：NSMenu 挂 `[NSApp setMainMenu:]`（macOS 的
//   菜单条属于应用不属于窗口），NSStatusItem 属于状态栏。

#include <stdarg.h> // 拖出诊断 wm_mac_dnd_log 的可变参数
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

#import <Cocoa/Cocoa.h>
#import <UserNotifications/UserNotifications.h>
#import <CoreGraphics/CoreGraphics.h>
#import <CoreText/CoreText.h>
#import <QuartzCore/CAMetalLayer.h> // GPU present 档（L1）：窗口挂 CAMetalLayer
#include <CoreVideo/CVDisplayLink.h> // 刷新回调通道（C1）：CVDisplayLink

// 这个 setter 在新 SDK（macOS 26 的构建机）上不再公开声明，clang 直接报
// 「no visible @interface / no known instance method」，而旧 SDK 上它是真实
// 存在的（`canShowHiddenFiles` 属性）。这里只给 NSObject 做 informal 声明让
// selector 在编译期可见，调用点一律先 respondsToSelector: 再发：SDK 真没有
// 这一口时退回默认行为，不硬写。
// 注：本目录曾在这里顺手声明过 `setSendActionOn:`——那是**猜出来的假名字**
// （AppKit 的口是 `sendActionOn:`，返回旧掩码，没有 setter 形态），守卫恒假
// 让托盘右键动作从来没被注册上，真机表现为「托盘菜单弹不出」。猜 selector
// 名之前先查 SDK 头，别靠 KVC 惯例。
@interface NSObject (WMAppKitOptionalSetters)
- (void)setCanShowHiddenFiles:(BOOL)flag;
@end

#define WM_MAX_WINDOWS 32
#define WM_MAX_SURFACES 64
#define WM_MAX_MENUS 128
#define WM_MAX_ICONS 32
#define WM_MAX_TRAYS 16
#define WM_TRAY_EV_MAX 32
#define WM_DLG_MAX 16
#define WM_MENU_CMD_BASE 1000
#define WM_MENU_CMD_MAX 2048

// 唤醒事件的标记值（NSApplicationDefined 的 data1，别的来源给不到这个数）
#define WM_WAKE_TOKEN 0x77416BUL

typedef struct {
  uint32_t keysym;
  uint32_t code; // 0 键按下 1 键释放 2 按钮按下 3 按钮释放 4 指针移动 5 滚轮
  int32_t x;
  int32_t y;
  int32_t dx;
  int32_t dy;
  // 精确滚量（±1 是方向刻度；这里带幅度：Windows delta/120、GTK smooth 增量、
  // mac scrollingDelta）。0 = 平台只给了方向刻度，消费方回退 int 槽。
  double dx_f;
  double dy_f;
  uint32_t mods;
} WmEv;

@class WMState;
@class WMView;

// 读屏元素（阶段 1 收口）：快照行的轻量 AX 元素。press 动作（VoiceOver 默认
// 交互）压「点一下」进跨平台动作队列——与 Windows UIA 的 Invoke 同一条通道，
// 由 MoonBit 每帧抽走合成指针点击。increment/decrement 等不做（值在组件闭包
// 的 Store 里，桥够不着；如实回 NO，读屏回落键盘交互）。
@interface WMA11yElement : NSAccessibilityElement {
@public
  int wm_idx;       // 快照行号
  uint32_t wm_hash; // 建元时的行内容指纹（复用判据，见 wm_a11y_row_hash）
  NSString *wm_label; // 自持正文：协议 setter 的辅助存储在轻量元素上对外
  NSString *wm_value; // 序列化会读空（真机实测），getter 走自己的 ivar
}
@end

// 绘制区视图：收键鼠、实现 NSTextInputClient（输入法通道）、贴像素。
@interface WMView : NSView <NSTextInputClient> {
@public
  int vsid; // 槽号，一切状态经 wm_state(vsid) 取（不持对象指针，免得拆窗后悬垂）
}
- (void)setSlot:(int)sid;
@end

// 所有窗都建是这个子类：弹层（无边框）默认被 AppKit 拒绝成为 key
// （canBecomeKeyWindow 对 borderless 返回 NO），键盘与「resignKey = 用户点了别处」
// 整族失效，故按标志翻权限。**不能**对已建好的 NSWindow 用 object_setClass 换
// isa——AppKit 给窗挂的内部 KVO（_windowLayerContext）按类记账，换类后 dealloc
// 摘观察者即抛 NSRangeException 崩进程（真机崩溃栈实证），只能建窗起就用子类。
@interface WMWindow : NSWindow {
@public
  int wm_allow_key; // 弹层标志（wm_window_set_popup 置 1）
}
@end
@implementation WMWindow
- (BOOL)canBecomeKeyWindow {
  return wm_allow_key ? YES : [super canBecomeKeyWindow];
}
@end

// 每窗状态：ARC 管理的对象，槽表 strong 引用；拆窗时置 nil 一起回收。
@interface WMState : NSObject <NSWindowDelegate> {
@public
  int sid;
  int need_draw;
  // 框架级「请重绘一帧」请求：由本桩在需要框架重画时置位（显示完成、
  // 弹层内容就绪、外部 request_redraw），主循环每拍消费一次。与 need_draw
  // 分开——后者是 C 自己的贴帧标志（WM_PAINT/expose 消费）。
  int repaint_req;
  int resized;
  int closing;
  int focus_lost;
  // 拿到过键盘焦点（windowDidBecomeKey）：浮层「失焦即收起」的武装判据，
  // 与 Win/GTK 分支同口径。
  int focus_gained;
  // 显隐事件（W23b）：hide/show 真实转换各置一位，wm_event 弹出一次。
  // 隐藏不产生平台失焦事件，宿主靠 Hidden 清在途输入法组合串。
  int hidden_ev;
  int shown_ev;
  int width;  // 逻辑点（整栈逻辑单位口径，点即 MoonBit 的窗口单位）
  int height;
  WmEv evs[64];
  WmEv last;
  int ev_head;
  int ev_count;
  char commit[256];
  int commit_len;
  char preedit[256];
  int preedit_len;
  int preedit_caret;
  int preedit_active;
  int im_cx; // 输入光标矩形（逻辑点，wm_im_set_cursor 落点）
  int im_cy;
  int im_cw;
  int im_ch;
  int cursor_kind; // 0 默认 1 手 2 文本 3 横向 4 纵向
  int min_w;
  int min_h;
  int drag_x;
  int drag_y;
  int drag_w;
  int drag_h;
  int borderless;
  int popup;      // 弹层窗（wm_window_set_popup 标过）
  int want_focus; // 弹层要不要键盘焦点：0 = 不激活（菜单/下拉，键盘归 owner）
  int pending_show; // 弹层延迟显示：等首帧内容 present 后再上屏（防空框/空白帧）
  unsigned char *backing; // 本层拥有的帧缓冲（present 拷进来，drawRect 贴它）
  WmL1 l1; // GPU present 档（L1）每窗状态（核心在文件末实现 TU 段）
  int backing_w;
  int backing_h;
  size_t backing_cap;
  int hidden;    // W23 隐藏驻留：orderOut 后置 1，show 唤回清 0
  int transparent; // 背景透视：opaque=NO 时视图也得跟着声明非不透明，否则 AppKit 按不透明合成、没画的像素露不出来
  int im_active; // 输入法焦点门：0 = 焦点不在输入框，键不经 NSTextInputContext
  NSEvent *down_ev; // 拖出起拖用的按下事件（beginDraggingSession 要求现场引用）
}
@property(nonatomic, strong) NSWindow *win;
@property(nonatomic, strong) WMView *view;
- (void)pushEv:(const WmEv *)e;
- (void)syncSize;
@end

static WMState *wm_windows[WM_MAX_WINDOWS];
static NSView *wm_surf_views[WM_MAX_SURFACES];
static int64_t wm_surf_win[WM_MAX_SURFACES];
static int wm_surf_kind[WM_MAX_SURFACES];
static int wm_surf_x[WM_MAX_SURFACES];
static int wm_surf_y[WM_MAX_SURFACES];
static int wm_surf_w[WM_MAX_SURFACES];
static int wm_surf_h[WM_MAX_SURFACES];

// ---- 小工具 ----

void wm_pump(void); // wm_show 里要先跑一轮就绪事件，实现在下方
// 前置声明：拖放挂接段在文件末尾（窗口拆掉前要撤注册，同 Win32 支的口径）。
void wm_dragdnd_disable(int64_t id);

static WMState *wm_state(int64_t id) {
  if (id <= 0 || id >= WM_MAX_WINDOWS) {
    return nil;
  }
  WMState *s = wm_windows[(int)id];
  return s.view != nil ? s : nil; // 槽已拆：与 GTK 的 area==NULL 同判据
}

static WMState *wm_state_alive(int64_t id) {
  if (id <= 0 || id >= WM_MAX_WINDOWS) {
    return nil;
  }
  return wm_windows[(int)id];
}

static NSString *wm_str(const char *s) {
  if (s == NULL) {
    return nil;
  }
  return [[NSString alloc] initWithBytes:s
                                  length:strlen(s)
                                encoding:NSUTF8StringEncoding];
}

// UTF-8 字节 → moonbit 的 Bytes 对象（返回给 MoonBit 的文本都走这条）
static void *wm_bytes(const char *s) {
  size_t len = s != NULL ? strlen(s) : 0;
  void *out = moonbit_make_bytes((int)len, 0);
  if (len > 0 && out != NULL) {
    memcpy(out, s, len);
  }
  return out;
}

static int wm_clamp_cap(char *out, int cap, const char *s) {
  if (out == NULL || cap < 1) {
    return 0;
  }
  size_t n = s != NULL ? strlen(s) : 0;
  if (n >= (size_t)cap) {
    n = (size_t)(cap - 1);
  }
  if (n > 0 && s != NULL) {
    memcpy(out, s, n);
  }
  out[n] = '\0';
  return (int)n;
}

// 窗口所在屏的点↔像素比例（无窗退回主屏）
static CGFloat wm_scale_of(WMState *s) {
  // win/view 是 ObjC 属性（ARC 管理的对象引用），只能用点取，不能 `->`——
  // 桩里其余 C 字段是 @public 裸字段，两种取法在同一个函数里并存，容易看串
  NSScreen *sc = (s != nil && s.win != nil) ? [s.win screen] : nil;
  if (sc == nil) {
    sc = [NSScreen mainScreen];
  }
  CGFloat f = sc != nil ? [sc backingScaleFactor] : 1.0;
  return f > 0 ? f : 1.0;
}

// 窗级设备缩放因子（MoonBit 出口）：1 逻辑点折合的物理像素数。账本统一
// 逻辑点后，MoonBit 侧的帧位图按 逻辑 × 此因子 开物理像素；已拆窗回 1.0
// （与虚窗哨兵同口径，关窗后的读数不再参与绘制）。
double wm_scale(int64_t id) {
  WMState *s = wm_state_alive(id);
  if (s == nil || s.view == nil) {
    return 1.0;
  }
  return (double)wm_scale_of(s);
}

// 主屏的 Cocoa frame（屏幕坐标换算的基准：Cocoa 是 y 向上、主屏原点在左下）
static NSRect wm_primary_frame(void) {
  NSArray<NSScreen *> *all = [NSScreen screens];
  return all.count > 0 ? [[all firstObject] frame]
                       : NSMakeRect(0, 0, 1920, 1080);
}

// 修饰位必须与 base/keys.mbt 的 MOD_* 一致（1 shift / 2 ctrl / 4 alt / 8 meta）。
// mac 的主修饰是 Command，按 win/hotkey.mbt 的口径（is_mac 时 CmdOrCtrl → 8）
// 映射到 META；Control 键本身给 CTRL，Option 给 ALT。
static uint32_t wm_cocoa_mods(NSUInteger flags) {
  uint32_t m = 0;
  if ((flags & NSEventModifierFlagShift) != 0) {
    m |= 1u;
  }
  if ((flags & NSEventModifierFlagControl) != 0) {
    m |= 2u;
  }
  if ((flags & NSEventModifierFlagOption) != 0) {
    m |= 4u;
  }
  if ((flags & NSEventModifierFlagCommand) != 0) {
    m |= 8u;
  }
  return m;
}

// kVK_*（硬件键位）→ X11 keysym。表与 widget/input_map.mbt 的 mac_vk_to_keysym
// 同值同源（那份是纯函数、有回归钉住），字母/数字不在这里——它们由事件带的
// Unicode 文本给（键盘布局归系统解析）。
static uint32_t wm_mac_vk_keysym(uint16_t code) {
  switch (code) {
    case 36: return 65293u; // kVK_Return → XK_Return
    case 48: return 65289u; // kVK_Tab
    case 49: return 32u;    // kVK_Space
    case 51: return 65288u; // kVK_Delete（退格）
    case 53: return 65307u; // kVK_Escape
    case 76: return 65421u; // KeypadEnter
    case 65: return 65454u; // KeypadDecimal
    case 67: return 65450u; // KeypadMultiply
    case 69: return 65451u; // KeypadPlus
    case 78: return 65453u; // KeypadMinus
    case 75: return 65455u; // KeypadDivide
    case 117: return 65535u; // ForwardDelete → XK_Delete
    case 115: return 65360u; // Home
    case 119: return 65367u; // End
    case 116: return 65365u; // PageUp
    case 121: return 65366u; // PageDown
    case 123: return 65361u; // Left
    case 124: return 65363u; // Right
    case 125: return 65364u; // Down
    case 126: return 65362u; // Up
    case 122: return 65470u; // F1
    case 120: return 65471u;
    case 99: return 65472u;
    case 118: return 65473u;
    case 96: return 65474u;
    case 97: return 65475u;
    case 98: return 65476u;
    case 100: return 65477u;
    case 101: return 65478u;
    case 109: return 65479u;
    case 103: return 65480u;
    case 111: return 65481u; // F12
    default: return 0u;
  }
}

// 事件 → keysym：特判表优先，其余取 charactersIgnoringModifiers 的码点
// （X11 的 Latin-1 段 keysym == 码点，段外按 XK_UNICODE 的 0x01000000+cp）。
static uint32_t wm_keysym_of(NSEvent *ev) {
  uint32_t ks = wm_mac_vk_keysym([ev keyCode]);
  if (ks != 0u) {
    return ks;
  }
  NSString *chars = [ev charactersIgnoringModifiers];
  if ([chars length] == 0u) {
    return 0u;
  }
  unichar c = [chars characterAtIndex:0u];
  if (c == 0x1B) {
    return 65307u; // Escape 在 characters 里是控制字符，按 keysym 给
  }
  if (c < 32u) {
    return 0u; // 其余控制字符：不是可打印键
  }
  if (c < 0x100u) {
    return (uint32_t)c;
  }
  return 0x01000000u + (uint32_t)c;
}

// NSStatusItem / NSMenu / NSImage / 热键的表在下方各自段落里声明。

@implementation WMState
- (void)pushEv:(const WmEv *)e {
  // 指针移动先合并（与 GTK/Win32 支同一条：位置是状态不是流水，只留最新一条）。
  if (e->code == 4u && ev_count > 0) {
    int prev = (ev_head + ev_count - 1) % 64;
    if (evs[prev].code == 4u) {
      evs[prev] = *e;
      return;
    }
  }
  if (ev_count >= 64) {
    return; // 满了丢弃而不是覆盖：宁可丢一个事件,不能把 FIFO 打乱
  }
  int slot = (ev_head + ev_count) % 64;
  evs[slot] = *e;
  ev_count++;
}

// 尺寸同步：contentView 的边界点尺寸即逻辑单位，直接入账（账本统一逻辑点；
// 点↔像素换算只留在 drawRect 贴帧与逐像素命中两处，见 wm_scale_of 消费点）。
// 全屏切换通知也走这里（那条同样带非空 note，但复用逻辑比 nil 参数干净）。
- (void)syncSize {
  if (self.view == nil) {
    return;
  }
  // 优先问窗口，拿不到再退回视图自己的 bounds：`setStyleMask:` 换主题框架的那
  // 一拍会同步发一次 resize，此时视图正从窗口上摘下来，`[self.view window]` 是
  // nil，问出来的边界就是 0x0。
  NSView *cv = self.view.window != nil ? [self.view.window contentView] : nil;
  NSSize pts = cv != nil ? cv.bounds.size : self.view.bounds.size;
  int w = (int)(pts.width + 0.5);
  int h = (int)(pts.height + 0.5);
  // 零读数一律不入账：上层绘制见到 0 就跳过这一帧，而尺寸通知不会再来第二次，
  // 账本从此停在 0 上——弹层窗整块空白就是这么来的（真机探针：窗框 320x200、
  // 内容视图 320x200，桩内尺寸 0x0，present 因宽 0 直接返回）。留着上一次的好值。
  if (w > 0 && h > 0) {
    self->width = w;
    self->height = h;
  }
  self->resized = 1;
  self->need_draw = 1;
  [self.view updateTrackingAreas];
}

- (void)windowDidResize:(NSNotification *)note {
  (void)note;
  [self syncSize];
}

- (void)windowDidExitFullScreen:(NSNotification *)note {
  (void)note;
  [self syncSize];
}

// 跨屏拖动 / 缩放档变化（Retina↔外接 1x 屏、系统设置改缩放）：窗口点数可能
// 不变但设备因子变了——syncSize 重报账本并请一帧；MoonBit 侧每帧现读因子，
// 帧位图与绘制变换自动跟上。
- (void)windowDidChangeBackingProperties:(NSNotification *)note {
  (void)note;
  [self syncSize];
}

- (void)windowDidChangeScreen:(NSNotification *)note {
  (void)note;
  [self syncSize];
}

- (BOOL)windowShouldClose:(NSWindow *)sender {
  (void)sender;
  self->closing = 1; // 不在这里销毁：拆对象由 MoonBit 侧看到事件 3 后调 wm_close
  return NO;
}

- (void)windowDidBecomeKey:(NSNotification *)note {
  (void)note;
  // 给浮层「失焦即收起」武装（见 WMState.focus_gained）：映射期的焦点来回只会
  // 送 resignKey，没当过 key 的窗失焦不算「用户点了别处」。
  self->focus_gained = 1;
}

- (void)windowDidResignKey:(NSNotification *)note {
  (void)note;
  // 整窗让出键盘焦点（切到别的应用 / 切到别的窗）：与窗内转移（WMView 的
  // resignFirstResponder，isKeyWindow 挡着、只报点进网页子件那档）共用一个
  // 标志位，宿主 LostFocus 据此交还输入法会话——少了这条，切换应用后半截
  // 拼音原样挂着、唤回还在（真机实测）。orderOut 隐藏也会走到这里，与
  // Hidden 事件各管各的（失焦交接 + 显隐事件），多清一次幂等无害。
  self->focus_lost = 1;
}

- (void)dealloc {
  if (self->backing != NULL) {
    free(self->backing);
    self->backing = NULL;
    self->backing_cap = 0;
  }
}
@end

@implementation WMView

- (instancetype)initWithFrame:(NSRect)frame {
  self = [super initWithFrame:frame];
  if (self != nil) {
    vsid = 0;
  }
  return self;
}

/* ---- 无障碍（阶段 1）：把 MoonBit 每帧推来的语义快照摊成轻量 AX 元素 ----
 * WMView 是整窗自绘的容器：自己不是元素，子元素就是快照里的那几十个控件。
 * 快照坐标是**物理像素**、原点在客户区左上；这里换点、按非翻转视图翻 y，
 * 再交给窗口换算到屏幕坐标。读屏查询频率低，每次现建数组即可（不做缓存
 * 失效那一套，删掉的控件下一帧自然消失）。 */
- (BOOL)isAccessibilityElement {
  return NO;
}

- (NSString *)accessibilityRole {
  return NSAccessibilityGroupRole;
}

// 元素身份缓存（widget id -> 元素）：读屏拿 token 回来查属性时按**对象身份**
// 解析，每次现建会让旧 token 永远落空——属性查询全回 -25202 CannotComplete，
// 真机实证 VoiceOver 只剩窗标题可念。同 id 且行指纹未变复用同一对象，真变
// 了才重建这一个；快照里消失的 id 由 accessibilityChildren 收尾裁掉。
static NSMutableDictionary *g_a11y_el_cache;

// 行内容指纹：role/name/state/value/text + enabled + 矩形（窗口系），窗
// 原点/尺寸（点）也混进来——元素的屏幕矩形建元时定死，窗动了必须换血。
static uint32_t wm_a11y_row_hash(const WmA11yRow *r, CGFloat ox, CGFloat oy,
                                 CGFloat ow, CGFloat oh) {
  uint32_t h = 2166136261u;
  const char *strs[5] = {r->role, r->name, r->state, r->value, r->text};
  for (int k = 0; k < 5; k++) {
    for (const char *p = strs[k]; *p; p++) {
      h ^= (unsigned char)*p;
      h *= 16777619u;
    }
    h ^= 0xffu;
    h *= 16777619u;
  }
  const int32_t nums[5] = {r->enabled, (int32_t)r->x, (int32_t)r->y,
                           (int32_t)r->w, (int32_t)r->h};
  for (int k = 0; k < 5; k++) {
    h ^= (uint32_t)nums[k];
    h *= 16777619u;
  }
  const CGFloat gs[4] = {ox, oy, ow, oh};
  for (int k = 0; k < 4; k++) {
    uint64_t bits;
    memcpy(&bits, &gs[k], sizeof bits);
    h ^= (uint32_t)bits;
    h *= 16777619u;
    h ^= (uint32_t)(bits >> 32);
    h *= 16777619u;
  }
  return h;
}

static NSString *wm_a11y_ax_role(const char *role) {
  if (!role || !role[0]) {
    return NSAccessibilityGroupRole;
  }
  if (!strcmp(role, "button")) return NSAccessibilityButtonRole;
  if (!strcmp(role, "checkbox")) return NSAccessibilityCheckBoxRole;
  if (!strcmp(role, "radio")) return NSAccessibilityRadioButtonRole;
  if (!strcmp(role, "switch")) return NSAccessibilityCheckBoxRole;
  if (!strcmp(role, "slider")) return NSAccessibilitySliderRole;
  if (!strcmp(role, "stepper")) return NSAccessibilityIncrementorRole;
  if (!strcmp(role, "text_input")) return NSAccessibilityTextFieldRole;
  if (!strcmp(role, "text_area")) return NSAccessibilityTextAreaRole;
  if (!strcmp(role, "select")) return NSAccessibilityPopUpButtonRole;
  if (!strcmp(role, "progress")) return NSAccessibilityProgressIndicatorRole;
  if (!strcmp(role, "text")) return NSAccessibilityStaticTextRole;
  if (!strcmp(role, "heading")) return NSAccessibilityHeadingRole;
  if (!strcmp(role, "link")) return NSAccessibilityLinkRole;
  if (!strcmp(role, "image")) return NSAccessibilityImageRole;
  if (!strcmp(role, "tab")) return NSAccessibilityRadioButtonRole;
  if (!strcmp(role, "menuitem")) return NSAccessibilityMenuItemRole;
  return NSAccessibilityGroupRole;
}

/* 建一行快照的 AX 元素（children / 焦点元素 / hitTest 共用一条构建路径）：
 * 先查身份缓存，同 id 且指纹未变直接还缓存对象（identity 稳定读屏才能查
 * 属性），变了才重建并回填缓存。 */
- (WMA11yElement *)wm_a11y_element_at:(int32_t)i {
  const WmA11yRow *r = wm_a11y_row(i);
  if (r == NULL) {
    return nil;
  }
  // 快照行矩形即逻辑点（与窗口账本同口径，无需换算）；
  // 非翻转视图：y 从顶边量，换到从底边量
  CGFloat box_h = self.bounds.size.height;
  NSRect rect = NSMakeRect(r->x, box_h - r->y - r->h, r->w, r->h);
  NSRect screen = self.window != nil ? [self.window convertRectToScreen:rect] : rect;
  NSRect wframe = self.window != nil ? self.window.frame : NSZeroRect;
  uint32_t h = wm_a11y_row_hash(r, wframe.origin.x, wframe.origin.y,
                                wframe.size.width, wframe.size.height);
  NSNumber *key = [NSNumber numberWithInt:(int)r->id];
  WMA11yElement *cached = [g_a11y_el_cache objectForKey:key];
  if (cached != nil && cached->wm_hash == h) {
    cached->wm_idx = (int)i; // 行号随快照序漂移，身份不变
    return cached;
  }
  // label/value 分通道：VoiceOver 念控件主要读 AXDescription（label）、念
  // 静态文本/标题读 AXValue、念滑杆/进度等值件也读 AXValue——此前桥只映射
  // text 槽，slider 的百分比（value 槽）从来出不去（真机抓到）。
  int textish = !strcmp(r->role, "text") || !strcmp(r->role, "heading");
  int valued = !strcmp(r->role, "slider") || !strcmp(r->role, "progress") ||
               !strcmp(r->role, "stepper") || !strcmp(r->role, "select");
  // text/heading：label 与 value 都给正文（读屏念静态文本走 value、兜底
  // description；实测轻量元素上 value 通道对长文本偶发读空，双通道封死静默）。
  // 其余控件：name 空（按钮等「正文即名字」）时 label 拿 text 顶上。
  const char *nm = textish ? (r->name[0] ? r->name : r->text)
                           : ((valued || r->name[0]) ? r->name : r->text);
  NSString *label = nm[0] ? [NSString stringWithUTF8String:nm] : @"";
  WMA11yElement *el = [WMA11yElement accessibilityElementWithRole:wm_a11y_ax_role(r->role)
                                                             frame:screen
                                                             label:label
                                                           parent:self];
  if (el == nil) {
    return nil;
  }
  el->wm_idx = (int)i;
  el->wm_hash = h;
  el->wm_label = label;
  el->wm_value = nil;
  [el setAccessibilityIdentifier:[NSString stringWithFormat:@"w%d", (int)r->id]];
  [el setAccessibilityEnabled:r->enabled ? YES : NO];
  if (r->text[0] && (textish || r->name[0])) {
    el->wm_value = [NSString stringWithUTF8String:r->text];
  } else if (valued && r->value[0]) {
    el->wm_value = [NSString stringWithUTF8String:r->value];
  }
  if (r->state[0]) {
    [el setAccessibilityRoleDescription:[NSString stringWithUTF8String:r->state]];
  }
  if (g_a11y_el_cache == nil) {
    g_a11y_el_cache = [NSMutableDictionary dictionary];
  }
  [g_a11y_el_cache setObject:el forKey:key];
  return el;
}

- (NSArray *)accessibilityChildren {
  if (g_a11y_el_cache == nil) {
    g_a11y_el_cache = [NSMutableDictionary dictionary];
  }
  NSMutableArray *arr = [NSMutableArray array];
  int32_t n = wm_a11y_count();
  for (int32_t i = 0; i < n; i++) {
    WMA11yElement *el = [self wm_a11y_element_at:i];
    if (el != nil) {
      [arr addObject:el];
    }
  }
  // 裁掉快照里已不存在的 id：删掉的控件元素不能留缓存（token 悬垂 + 只增不减）
  NSMutableArray *dead = nil;
  for (NSNumber *k in g_a11y_el_cache) {
    int32_t kid = k.intValue;
    int32_t found = 0;
    for (int32_t i = 0; i < n; i++) {
      const WmA11yRow *r = wm_a11y_row(i);
      if (r != NULL && r->id == kid) {
        found = 1;
        break;
      }
    }
    if (!found) {
      if (dead == nil) {
        dead = [NSMutableArray array];
      }
      [dead addObject:k];
    }
  }
  for (NSNumber *k in dead) {
    [g_a11y_el_cache removeObjectForKey:k];
  }
  return arr;
}

/* 焦点元素：MoonBit 每帧经 wm_a11y_set_focus 报当前焦点控件 id，这里按 id
 * 找快照行还一个元素；无焦点（0）或已删控件回 nil（窗口级焦点）。 */
- (id)accessibilityFocusedUIElement {
  int32_t f = wm_a11y_focus();
  if (f <= 0) {
    return nil;
  }
  int32_t n = wm_a11y_count();
  for (int32_t i = 0; i < n; i++) {
    const WmA11yRow *r = wm_a11y_row(i);
    if (r != NULL && r->id == f) {
      return [self wm_a11y_element_at:i];
    }
  }
  return nil;
}

/* 屏幕上这个点上最深的那个元素（读屏鼠标跟踪/点击查询） */
- (id)accessibilityHitTest:(NSPoint)point {
  int32_t n = wm_a11y_count();
  int32_t best = -1;
  for (int32_t i = 0; i < n; i++) {
    const WmA11yRow *r = wm_a11y_row(i);
    if (r == NULL || self.window == nil) {
      continue;
    }
    // 快照行矩形即逻辑点（与窗口账本同口径）；非翻转视图 y 顶边量转底边量
    CGFloat box_h = self.bounds.size.height;
    NSRect rect = NSMakeRect(r->x, box_h - r->y - r->h, r->w, r->h);
    NSRect screen = [self.window convertRectToScreen:rect];
    if (point.x >= screen.origin.x && point.x <= screen.origin.x + screen.size.width &&
        point.y >= screen.origin.y && point.y <= screen.origin.y + screen.size.height) {
      best = i; // 快照前序展开，后行更深
    }
  }
  if (best < 0) {
    return self;
  }
  WMA11yElement *el = [self wm_a11y_element_at:best];
  return el != nil ? el : self;
}

- (void)setSlot:(int)sid {
  vsid = sid;
}

- (BOOL)acceptsFirstResponder {
  return YES;
}

// 不设 isFlipped：见文件头「坐标与尺度」。绘制与鼠标换算都按非翻转视图来。

- (void)updateTrackingAreas {
  [super updateTrackingAreas];
  // 自绘 UI 要 hover，就得自己声明 tracking area（GTK 侧是 motion mask 申请）
  for (NSTrackingArea *old in self.trackingAreas) {
    [self removeTrackingArea:old];
  }
  NSTrackingArea *ta = [[NSTrackingArea alloc]
      initWithRect:self.bounds
           options:(NSTrackingMouseMoved | NSTrackingMouseEnteredAndExited |
                    NSTrackingActiveAlways | NSTrackingInVisibleRect)
             owner:self
           userInfo:nil];
  [self addTrackingArea:ta];
}

- (void)resetCursorRects {
  [super resetCursorRects];
  WMState *s = wm_state(vsid);
  if (s == nil) {
    return;
  }
  NSCursor *cur = nil;
  switch (s->cursor_kind) {
    case 1: cur = [NSCursor pointingHandCursor]; break;
    case 6: cur = [NSCursor openHandCursor]; break;
    case 7: cur = [NSCursor closedHandCursor]; break;
    case 2: cur = [NSCursor IBeamCursor]; break;
    case 3: cur = [NSCursor resizeLeftRightCursor]; break;
    case 4: cur = [NSCursor resizeUpDownCursor]; break;
    case 8: cur = [NSCursor operationNotAllowedCursor]; break;
    case 5: {
      /* 5 = 隐藏指针：1×1 透明图的空白光标（无公开 hiddenCursor 口） */
      static NSCursor *blank = nil;
      if (blank == nil) {
        NSImage *img = [[NSImage alloc] initWithSize:NSMakeSize(1, 1)];
        blank = [[NSCursor alloc] initWithImage:img hotSpot:NSMakePoint(0, 0)];
      }
      cur = blank;
      break;
    }
    default: cur = [NSCursor arrowCursor]; break;
  }
  [self addCursorRect:self.bounds cursor:cur];
}

// 事件 → 队列。坐标：视图内点坐标（左下原点）→ 本栈的左上原点逻辑点
// （点即 MoonBit 侧的窗口单位，不再乘设备因子）。
- (void)pushPointer:(NSEvent *)ev code:(uint32_t)code button:(int32_t)button {
  WMState *s = wm_state(vsid);
  if (s == nil) {
    return;
  }
  NSPoint p = [self convertPoint:[ev locationInWindow] fromView:nil];
  WmEv e;
  memset(&e, 0, sizeof(e));
  e.code = code;
  e.x = (int32_t)(p.x + 0.5);
  e.y = (int32_t)(self.bounds.size.height - p.y + 0.5);
  e.dx = button;
  e.mods = wm_cocoa_mods([ev modifierFlags]);
  [s pushEv:&e];
}

// 自绘标题栏的拖拽区：落在区内就交系统拖窗，并且**不入队**按下事件
// （与 Win32 支的 WM_NCHITTEST → HTCAPTION 同语义：应用看不到这一击）。
- (BOOL)tryDragRect:(NSEvent *)ev {
  WMState *s = wm_state(vsid);
  if (s == nil || s->drag_w <= 0 || s->drag_h <= 0) {
    return NO;
  }
  NSPoint p = [self convertPoint:[ev locationInWindow] fromView:nil];
  int px = (int)(p.x + 0.5);
  int py = (int)(self.bounds.size.height - p.y + 0.5);
  if (px < s->drag_x || py < s->drag_y || px >= s->drag_x + s->drag_w ||
      py >= s->drag_y + s->drag_h) {
    return NO;
  }
  [[self window] performWindowDragWithEvent:ev];
  return YES;
}

// 非 key 窗口的首击直接派发给视图（Win32/GTK 语义：点击即生效，没有
// 「第一击只用于激活窗口」的吞没档）。NSView 默认 NO：从别的应用/面板
// 切回来要点两次，第一击凭空消失。
- (BOOL)acceptsFirstMouse:(NSEvent *)ev {
  (void)ev;
  return YES;
}

- (void)mouseDown:(NSEvent *)ev {
  if ([self tryDragRect:ev]) {
    return;
  }
  // 拖出起拖要现场引用这一条按下事件（与 GTK 支存档 button_press 同语义），
  // 入队照常——应用层看见按下、自己决定要不要 dragdnd_send。
  WMState *s = wm_state(vsid);
  if (s != nil) {
    s->down_ev = ev;
  }
  [self pushPointer:ev code:2u button:1];
}

- (void)mouseUp:(NSEvent *)ev {
  [self pushPointer:ev code:3u button:1];
}

- (void)rightMouseDown:(NSEvent *)ev {
  [self pushPointer:ev code:2u button:3];
}

- (void)rightMouseUp:(NSEvent *)ev {
  [self pushPointer:ev code:3u button:3];
}

- (void)otherMouseDown:(NSEvent *)ev {
  // NSMouseEvent.buttonNumber：0 左 1 右 2 中 → 本栈按钮号 1/3/2
  NSInteger n = [ev buttonNumber];
  [self pushPointer:ev code:2u button:(n == 1 ? 3 : (n == 2 ? 2 : 1))];
}

- (void)otherMouseUp:(NSEvent *)ev {
  NSInteger n = [ev buttonNumber];
  [self pushPointer:ev code:3u button:(n == 1 ? 3 : (n == 2 ? 2 : 1))];
}

- (void)mouseMoved:(NSEvent *)ev {
  [self pushPointer:ev code:4u button:0];
}

- (void)mouseDragged:(NSEvent *)ev {
  [self pushPointer:ev code:4u button:0];
}

- (void)rightMouseDragged:(NSEvent *)ev {
  [self pushPointer:ev code:4u button:0];
}

- (void)scrollWheel:(NSEvent *)ev {
  WMState *s = wm_state(vsid);
  if (s == nil) {
    return;
  }
  NSPoint p = [self convertPoint:[ev locationInWindow] fromView:nil];
  WmEv e;
  memset(&e, 0, sizeof(e));
  e.code = 5u;
  e.x = (int32_t)(p.x + 0.5);
  e.y = (int32_t)(self.bounds.size.height - p.y + 0.5);
  // deltaY 单位是点、正数=向上滚；本栈给「每档 ±1」的方向（与 GTK 支同口径）
  e.dy = [ev deltaY] > 0 ? 1 : ([ev deltaY] < 0 ? -1 : 0);
  e.dx = [ev deltaX] > 0 ? -1 : ([ev deltaX] < 0 ? 1 : 0);
  // 精确档：触控板按点连续给（scrollingDelta），普通滚轮按行 ±1；
  // 点值折到「档」量级（÷10，与滚轮一档≈10 点同量级）
  if ([ev hasPreciseScrollingDeltas]) {
    e.dy_f = [ev scrollingDeltaY] / 10.0;
    e.dx_f = 0.0 - [ev scrollingDeltaX] / 10.0;
  } else {
    e.dy_f = [ev deltaY];
    e.dx_f = 0.0 - [ev deltaX];
  }
  e.mods = wm_cocoa_mods([ev modifierFlags]);
  [s pushEv:&e];
}

- (void)keyDown:(NSEvent *)ev {
  WMState *s0 = wm_state(vsid);
  // 输入法分派门（im_active 由 MoonBit 侧按焦点控件同步）：NSTextInputContext
  // 的 handleEvent 会把退格/方向/Home/End/Tab 这类**导航键**当
  // doCommandBySelector 吞掉（返回 YES 就不进队列），而我们的
  // NSTextInputClient 没实现那些动作——吞掉等于键凭空消失（真机实测：输入框
  // 里退格/方向/Home/End/Tab 全部失灵，字符键不受影响）。所以只有「组合串
  // 在飞（候选区还要用方向/回车/空格选词）」或「kVK 映射表外的键（=文字键，
  // 要交给输入法起组合）」才进 handleEvent；功能键直接透传入队。
  uint32_t mapped = wm_mac_vk_keysym([ev keyCode]);
  // 带命令修饰（Cmd/Ctrl）的 keyDown 不进输入法门：TSM 的 handleEvent 会把
  // 这类组合整个消化掉（真机实测：编辑器 Cmd+A/C/V/Z/F 全灭，事件只剩
  // press=false 的 keyUp——keyUp 没有这门所以漏上来了）。命令组合语义归
  // 应用层；Option 保留进门（Option+字母出特殊字符是文字键语义，走布局）。
  NSEventModifierFlags mf = [ev modifierFlags] &
      NSEventModifierFlagDeviceIndependentFlagsMask;
  BOOL command_like =
      (mf & (NSCommandKeyMask | NSControlKeyMask)) != 0;
  NSTextInputContext *ic = s0 != nil && s0->im_active && !command_like &&
      (s0->preedit_active || mapped == 0u) ? [self inputContext] : nil;
  if (ic != nil && [ic handleEvent:ev]) {
    // 输入法吃掉了：不推按键，改由 insertText:/setMarkedText: 通道回报
    WMState *s = wm_state(vsid);
    if (s != nil) {
      s->need_draw = 1;
    }
    [self setNeedsDisplay:YES];
    return;
  }
  WMState *s = wm_state(vsid);
  if (s == nil) {
    return;
  }
  WmEv e;
  memset(&e, 0, sizeof(e));
  e.code = 0u;
  e.keysym = wm_keysym_of(ev);
  e.mods = wm_cocoa_mods([ev modifierFlags]);
  [s pushEv:&e];
}

- (void)keyUp:(NSEvent *)ev {
  WMState *s = wm_state(vsid);
  if (s == nil) {
    return;
  }
  WmEv e;
  memset(&e, 0, sizeof(e));
  e.code = 1u;
  e.keysym = wm_keysym_of(ev);
  e.mods = wm_cocoa_mods([ev modifierFlags]);
  [s pushEv:&e];
}

- (void)flagsChanged:(NSEvent *)ev {
  // 修饰键自身的按下/释放： keycode 查表给 keysym，让上层能识别「只按了 Cmd」
  WMState *s = wm_state(vsid);
  if (s == nil) {
    return;
  }
  WmEv e;
  memset(&e, 0, sizeof(e));
  e.mods = wm_cocoa_mods([ev modifierFlags]);
  uint32_t ks = 0u;
  // 修饰键自身的按下/释放：kVK 值与 X11 keysym 都按 Events.h / Xutil 的表给。
  // 按下还是释放看**这一个键自己的位**在不在 flags 里——不能拿合成后的 mods
  // 判（按住 Cmd 再松开 Shift，mods 仍非零，按 mods 判会把释放报成按下）。
  NSUInteger flags = [ev modifierFlags];
  NSUInteger own = 0;
  switch ([ev keyCode]) {
    case 0x37: ks = 65515u; own = NSEventModifierFlagCommand; break; // Super_L
    case 0x36: ks = 65516u; own = NSEventModifierFlagCommand; break; // Super_R
    case 0x38: ks = 65505u; own = NSEventModifierFlagShift; break;   // Shift_L
    case 0x3C: ks = 65506u; own = NSEventModifierFlagShift; break;   // Shift_R
    case 0x3B: ks = 65507u; own = NSEventModifierFlagControl; break; // Control_L
    case 0x3E: ks = 65508u; own = NSEventModifierFlagControl; break; // Control_R
    case 0x3A: ks = 65406u; own = NSEventModifierFlagOption; break;  // Alt_L
    case 0x3D: ks = 65407u; own = NSEventModifierFlagOption; break;  // Alt_R
    default: break;
  }
  if (ks == 0u) {
    return;
  }
  e.keysym = ks;
  e.code = (flags & own) != 0 ? 0u : 1u; // 自己的位还亮着 = 按下，灭了 = 释放
  [s pushEv:&e];
}

// ---- NSTextInputClient（输入法通道）----
//
// 本栈不持文档，所以「选区/已有文本」一类查询按空答复；实际要用的两件事
// 都在这里落地：组合串（setMarkedText → preedit）与上屏文本
// （insertText → commit），口径与 GTK 支一样是 UTF-8 字节 + 字节偏移光标。

- (BOOL)hasMarkedText {
  WMState *s = wm_state(vsid);
  return s != nil && s->preedit_len > 0;
}

- (NSRange)markedRange {
  WMState *s = wm_state(vsid);
  if (s == nil || s->preedit_len == 0) {
    return NSMakeRange(NSNotFound, 0);
  }
  return NSMakeRange(0, s->preedit_len);
}

- (NSRange)selectedRange {
  return NSMakeRange(NSNotFound, 0);
}

- (NSAttributedString *)attributedSubstringForProposedRange:(NSRange)range
                                                 actualRange:(NSRangePointer)actualRange {
  (void)range;
  (void)actualRange;
  return nil; // 无文档可查：输入法的「取周围文本」按空处理
}

- (NSUInteger)characterIndexForPoint:(NSPoint)point {
  (void)point;
  return NSNotFound; // 无文档模型：给不到字符索引
}

// 候选窗落点：wm_im_set_cursor 给的逻辑点矩形换算成屏幕坐标点
- (NSRect)firstRectForCharacterRange:(NSRange)range
                         actualRange:(NSRangePointer)actualRange {
  (void)range;
  (void)actualRange;
  WMState *s = wm_state(vsid);
  if (s == nil || self.window == nil) {
    return NSZeroRect;
  }
  NSRect r = [self convertRect:NSMakeRect(s->im_cx,
                                          self.bounds.size.height -
                                              (s->im_cy + s->im_ch),
                                          s->im_cw, s->im_ch)
                        toView:nil];
  return [[self window] convertRectToScreen:r];
}

- (void)insertText:(id)str replacementRange:(NSRange)replacementRange {
  (void)replacementRange;
  WMState *s = wm_state(vsid);
  if (s == nil) {
    return;
  }
  NSString *text = nil;
  if ([str isKindOfClass:[NSAttributedString class]]) {
    text = [(NSAttributedString *)str string];
  } else if ([str isKindOfClass:[NSString class]]) {
    text = (NSString *)str;
  }
  if (text == nil) {
    return;
  }
  const char *utf8 = [text UTF8String];
  int n = 0;
  if (utf8 != NULL) {
    while (utf8[n] != '\0' && n < 255) {
      s->commit[n] = utf8[n];
      n++;
    }
  }
  s->commit[n] = '\0';
  s->commit_len = n;
  s->preedit_active = 0;
  s->preedit_len = 0;
  s->preedit[0] = '\0';
  s->need_draw = 1;
}

- (void)doCommandBySelector:(SEL)selector {
  (void)selector; // 组合中的回车/退格由输入法定，本层不额外投键（与 GTK 一致）
}

- (void)setMarkedText:(id)markedText
                 selectedRange:(NSRange)selRange
            replacementRange:(NSRange)replacementRange {
  (void)replacementRange; // 本层没有选区可替换：组合串总是整体覆写 preedit
  WMState *s = wm_state(vsid);
  if (s == nil) {
    return;
  }
  NSString *str = nil;
  if ([markedText isKindOfClass:[NSAttributedString class]]) {
    str = [(NSAttributedString *)markedText string];
  } else if ([markedText isKindOfClass:[NSString class]]) {
    str = (NSString *)markedText;
  }
  if (str == nil) {
    s->preedit_len = 0;
    s->preedit[0] = '\0';
    s->preedit_active = 1;
    s->need_draw = 1;
    return;
  }
  const char *utf8 = [str UTF8String];
  int n = 0;
  if (utf8 != NULL) {
    while (utf8[n] != '\0' && n < 255) {
      s->preedit[n] = utf8[n];
      n++;
    }
  }
  s->preedit[n] = '\0';
  s->preedit_len = n;
  s->preedit_active = 1;
  // selRange.location 是 UTF-16 单元位置，MoonBit 侧按 UTF-8 字节管光标，
  // 这里换算成字节偏移（与 GTK 支的 caret 同口径）
  NSUInteger cut = selRange.location;
  if (cut > [str length]) {
    cut = [str length];
  }
  if (cut > 0) {
    NSString *head = [str substringToIndex:cut];
    long bl = (long)[head lengthOfBytesUsingEncoding:NSUTF8StringEncoding];
    s->preedit_caret = bl > n ? n : (bl < 0 ? 0 : (int)bl);
  } else {
    s->preedit_caret = 0;
  }
  s->need_draw = 1;
}

- (void)unmarkText {
  WMState *s = wm_state(vsid);
  if (s == nil) {
    return;
  }
  s->preedit_active = 0;
  s->preedit_len = 0;
  s->preedit[0] = '\0';
  s->need_draw = 1;
}

- (NSArray *)validAttributesForMarkedText {
  return @[];
}

- (BOOL)resignFirstResponder {
  WMState *s = wm_state(vsid);
  if (s != nil && [self.window isKeyWindow]) {
    // 焦点还在本窗内转移（用户点了本窗的网页子件）→ 浮层「点外收起」
    s->focus_lost = 1;
  }
  if (s != nil) {
    s->preedit_active = 0;
    s->preedit_len = 0;
    s->preedit[0] = '\0';
  }
  return [super resignFirstResponder];
}

// 本视图是否不透明：背景透视开着时必须回 NO，否则 AppKit 仍按不透明视图合成，
// 帧缓冲里 a=0 的像素露不出桌面（真机症状：开了透视跟没开一样）。
- (BOOL)isOpaque {
  WMState *s = wm_state(vsid);
  return (s != nil && s->transparent) ? NO : YES;
}

// 逐像素命中（W-CT2）：透明档窗 a=0 的像素让点击穿到下层，与 Win ULW 的
// 系统命中语义对齐——看得见的部分照常收交互。backing 是预乘 BGRA（小端，
// 内存字节序 B,G,R,A），a=0 即全 0；事件坐标是视图点（原点左下），换算到
// backing 物理像素（原点左上）。整窗穿透档（ignoresMouseEvents）由系统在
// 更外层处理，走不到这里，两者不打架。
- (NSView *)hitTest:(NSPoint)p {
  WMState *s = wm_state(vsid);
  if (s != nil && s->transparent && s->backing != NULL && s->backing_w > 0 &&
      s->backing_h > 0) {
    CGFloat scale = wm_scale_of(s);
    NSInteger px = (NSInteger)(p.x * scale);
    NSInteger py =
        (NSInteger)(((double)self.bounds.size.height - (double)p.y) * scale);
    if (px >= 0 && py >= 0 && px < s->backing_w && py < s->backing_h) {
      const unsigned char *pix = (const unsigned char *)s->backing;
      unsigned char a =
          pix[((size_t)py * (size_t)s->backing_w + (size_t)px) * 4 + 3];
      if (a == 0) {
        return nil;
      }
    }
  }
  return [super hitTest:p];
}

- (void)drawRect:(NSRect)dirtyRect {
  (void)dirtyRect;
  WMState *s = wm_state(vsid);
  if (s == nil) {
    return;
  }
  if (s->l1.on) {
    return; // GPU 档：像素经 swapchain 直接上屏，CG 这一趟什么都不画
  }
  if (s->backing == NULL || s->backing_w < 1 || s->backing_h < 1) {
    s->need_draw = 1; // 还没有帧可贴：请 MoonBit 画第一帧
    return;
  }
  NSGraphicsContext *gc = [NSGraphicsContext currentContext];
  CGContextRef ctx = [gc CGContext];
  if (ctx == NULL) {
    s->need_draw = 1;
    return;
  }
  size_t len = (size_t)s->backing_w * (size_t)s->backing_h * 4u;
  CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
  CGDataProviderRef dp = CGDataProviderCreateWithData(NULL, s->backing, len, NULL);
  CGImageRef img = NULL;
  if (dp != NULL) {
    img = CGImageCreate(s->backing_w, s->backing_h, 8, 32,
                        (size_t)s->backing_w * 4u, cs,
                        (CGBitmapInfo)(kCGImageAlphaPremultipliedFirst |
                                       kCGBitmapByteOrder32Little),
                        dp, NULL, kCGInterpolationNone,
                        kCGRenderingIntentDefault);
  }
  if (img != NULL) {
    // 上一帧**按原尺寸贴左上角**，不拉伸填满视图。拖窗口时视图尺寸先变、
    // MoonBit 的新帧后到，这一段里若把旧帧拉满 bounds，整屏内容就被糊成变形
    // 的一坨（用户观感「resize 时截图拉伸填充窗口」）。稳态下帧宽恰好等于
    // 视图宽，dst 与 bounds 重合，行为不变；只有尺寸不一致的这一瞬才显形。
    // 非翻转视图 y 从底起，所以「贴左上」= origin.y = bounds 高 − 帧高。
    CGFloat f = wm_scale_of(s);
    CGFloat iw = (CGFloat)s->backing_w / f;
    CGFloat ih = (CGFloat)s->backing_h / f;
    NSRect b = self.bounds;
    if (iw > 0.5 && ih > 0.5 && (iw < b.size.width - 0.5 || ih < b.size.height - 0.5)) {
      // 露出的新区域用帧的左上角像素填（自绘 UI 的左上通常是窗口底色），
      // 免得留下系统预铺的拉伸残影
      unsigned char *tl = s->backing;
      CGContextSetRGBFillColor(ctx, (CGFloat)tl[2] / 255.0,
                               (CGFloat)tl[1] / 255.0, (CGFloat)tl[0] / 255.0,
                               1.0);
      CGContextFillRect(ctx, b);
    }
    NSRect dst = (iw > 0.5 && ih > 0.5)
                     ? NSMakeRect(0, b.size.height - ih, iw, ih)
                     : b;
    CGContextDrawImage(ctx, dst, img);
    CGImageRelease(img);
  } else {
    s->need_draw = 1;
  }
  if (dp != NULL) {
    CGDataProviderRelease(dp);
  }
  if (cs != NULL) {
    CGColorSpaceRelease(cs);
  }
}
@end

// 读屏元素的动作：press = 点一下（压跨平台动作队列，MoonBit 侧合成指针
// 点击）。increment/decrement/showMenu 不实现（值在组件闭包里，桥够不着），
// 如实落 NO——读屏回落键盘交互，不装能动。
@implementation WMA11yElement
- (NSString *)accessibilityLabel {
  return self->wm_label ?: @"";
}
- (NSString *)accessibilityValue {
  return self->wm_value ?: @"";
}
- (BOOL)accessibilityPerformPress {
  wm_uia_action_push(self->wm_idx, WM_UIA_ACT_CLICK);
  return YES;
}
@end

// 应用级委托：最后一扇窗关掉**不能**终结进程（循环归 MoonBit）。
// 通知诊断日志（NATIVEGUI_NOTIFY_LOG 指到文件才落盘）：auth / post /
// willPresent 把授权与投递的裁决原话带出来——「已发送却没弹」时靠它分辨
// 授权没过、投递出错还是收下了没呈现。注意日志走 vfprintf，只认 %s/%d。
static void wm_notify_log(const char *fmt, ...);

void wm_wakeup(void);

// UN 前台呈现的口径（2026-10-24 实测定案）：前台横幅的钥匙是**时间敏感档**
// ——content.interruptionLevel=TimeSensitive + 授权带 TimeSensitive 选项
// （老授权用 requestAuthorization 补齐，已决定的选项不重弹框）。没有这一档
// 时，UN 对前台通知的 delegate 呈现询问派发不可靠：空闲偶发可用、应用高频
// 重绘时一律静默（通知照进通知中心，post err 恒 nil），nextEvent /
// CFRunLoopRunInMode / 主循环顶层等待三种原语都救不回来，纯 ObjC [NSApp run]
// 忙循环对照正常——当时误判为手工循环的架构边界，时间敏感档加上后忙循环也
// 正常派发，推翻。delegate 答复的呈现选项必须带 Sound（给什么呈现什么，
// 缺了前台无声）。代价：时间敏感档用户可在系统设置里关，关了回到静默档。

static void wm_notify_log(const char *fmt, ...) {
  const char *path = getenv("NATIVEGUI_NOTIFY_LOG");
  if (path == NULL || path[0] == '\0') {
    return;
  }
  FILE *f = fopen(path, "a");
  if (f == NULL) {
    return;
  }
  va_list ap;
  va_start(ap, fmt);
  vfprintf(f, fmt, ap);
  va_end(ap);
  fputc('\n', f);
  fclose(f);
}

@interface WMAppDelegate : NSObject <NSApplicationDelegate, UNUserNotificationCenterDelegate>
@end

@implementation WMAppDelegate

- (void)userNotificationCenter:(UNUserNotificationCenter *)center
       willPresentNotification:(UNNotification *)notification
         withCompletionHandler:(void (^)(UNNotificationPresentationOptions))handler {
  (void)center;
  // 前台也弹横幅并入中心列表：UN 这条的新系统默认就是前台静默，
  // 想要「点了看得见」必须在这里显式给呈现选项
  handler(UNNotificationPresentationOptionBanner |
          UNNotificationPresentationOptionList |
          UNNotificationPresentationOptionSound);
  wm_notify_log("willPresent id=%s",
                notification.request.identifier != nil
                    ? [notification.request.identifier UTF8String]
                    : "(nil)");
}

- (void)userNotificationCenter:(UNUserNotificationCenter *)center
 didReceiveNotificationResponse:(UNNotificationResponse *)response
         withCompletionHandler:(void (^)(void))handler {
  (void)center;
  handler();
}
- (BOOL)applicationShouldTerminateAfterLastWindowClosed:
    (NSApplication *)sender {
  (void)sender;
  return NO;
}
@end

static WMAppDelegate *wm_app_delegate = nil;

int wm_init(void) {
  @autoreleasepool {
    // 手工跑循环（不用 [NSApp run]），但必须先让 AppKit 建出共享应用对象，
    // 之后所有事件与窗口都挂在这个单例上（NSApp 就是它的宏）
    [NSApplication sharedApplication];
    if (![NSThread isMainThread]) {
      return 0; // AppKit 的类方法要从主线程调（MoonBit 宿主就在主线程，这条是护栏）
    }
    // 非 bundle 的裸二进制也要能被窗口服务接受：Regular 策略让本进程进
    // Dock 与菜单栏（不设为 Regular，NSWindow 建得出来但不会显示）。
    if ([NSApp activationPolicy] == NSApplicationActivationPolicyProhibited) {
      [NSApp setActivationPolicy:NSApplicationActivationPolicyRegular];
    }
    if (wm_app_delegate == nil) {
      wm_app_delegate = [[WMAppDelegate alloc] init];
      [NSApp setDelegate:wm_app_delegate];
    }
    [NSApp finishLaunching];
    return 1;
  }
}

int64_t wm_window_new(int width, int height, const char *title) {
  @autoreleasepool {
    int id = 0;
    for (int i = 1; i < WM_MAX_WINDOWS; i++) {
      if (wm_windows[i] == nil || wm_windows[i].view == nil) {
        id = i;
        break;
      }
    }
    if (id == 0) {
      return 0;
    }
    WMState *s = [[WMState alloc] init];
    s->sid = id;
    s->im_active = 1; // 默认视焦点在输入框：首窗首控件常是 entry
    // 入参即逻辑点（整栈逻辑单位口径）：点尺寸直接建窗入账，不再按所在屏
    // 因子折算——Retina 与 1x 屏同一份代码得到同一逻辑尺寸的窗口。
    double pw = (double)(width > 1 ? width : 1);
    double ph = (double)(height > 1 ? height : 1);
    s->width = width > 1 ? width : 1;
    s->height = height > 1 ? height : 1;
    NSWindowStyleMask mask =
        NSWindowStyleMaskTitled | NSWindowStyleMaskClosable |
        NSWindowStyleMaskMiniaturizable | NSWindowStyleMaskResizable;
    NSWindow *win = [[WMWindow alloc]
        initWithContentRect:NSMakeRect(0, 0, pw, ph)
                  styleMask:mask
                    backing:NSBackingStoreBuffered
                      defer:NO];
    if (win == nil) {
      return 0;
    }
    [win setReleasedWhenClosed:NO];
    [win setTitle:(wm_str(title) ?: @"MoonBit")];
    WMView *view = [[WMView alloc]
        initWithFrame:NSMakeRect(0, 0, pw, ph)];
    [view setSlot:id];
    [view setWantsLayer:NO]; // 走 CGContext 直贴（drawRect 里取当前上下文）
    [win setContentView:view];
    [win setDelegate:s];
    [win setAcceptsMouseMovedEvents:YES];
    [win makeFirstResponder:view];
    s.win = win;
    s.view = view;
    wm_windows[id] = s;
    return (int64_t)id;
  }
}

void wm_show(int64_t id) {
  @autoreleasepool {
    WMState *s = wm_state(id);
    if (s == nil) {
      return;
    }
    int was_hidden = s->hidden;
    if (s->popup) {
      // 弹层延迟显示：show 时内容还没 mount，立刻上屏会先露出空窗（真机症状：
      // 重开菜单要动鼠标才出内容、首现有空白/黑影）。等首帧内容 present 后由
      // wm_popup_materialize 上屏。
      s->pending_show = 1;
    } else {
      [s.win makeKeyAndOrderFront:nil];
      [NSApp activateIgnoringOtherApps:YES];
    }
    [s.view updateTrackingAreas];
    [s.win invalidateCursorRectsForView:s.view];
    s->hidden = 0; // W23 唤回：Cocoa 的 frame 不随 orderOut 丢，无需复位
    if (was_hidden) {
      s->shown_ev = 1; // 首次显示不发，只有隐藏过的窗才有「唤回」
    }
    s->need_draw = 1;
    s->repaint_req = 1; // 显示完成：请框架补一帧（首帧可能早于上屏被丢）
    wm_pump(); // 把映射请求推出去，别让首帧等到下一次 wait
  }
}

/* 弹层首帧内容就绪后真正上屏：菜单类 orderFront 不抢 key，对话框 makeKey。 */
static void wm_popup_materialize(WMState *s) {
  if (!s->pending_show || s.win == nil) {
    return;
  }
  s->pending_show = 0;
  if (s->want_focus) {
    [s.win makeKeyAndOrderFront:nil];
    [NSApp activateIgnoringOtherApps:YES];
  } else {
    [s.win orderFrontRegardless];
  }
  [s.view setNeedsDisplay:YES];
  s->need_draw = 1; // 显示后再补一帧：上屏时序不依赖任何平台回调
  s->repaint_req = 1; // 同上：交给框架重画，别指望平台回调
}

/* 请求该窗下一帧重画：原生弹层 mount 内容后调（show 时内容还没挂上，
 * 首帧画的是空框；不进这条通道，弹层重开要等鼠标移动才出内容）。 */
void wm_window_request_redraw(int64_t id) {
  @autoreleasepool {
    WMState *s = wm_state(id);
    if (s == nil) {
      return;
    }
    s->need_draw = 1;
    s->repaint_req = 1;
    if (s.view != nil) {
      [s.view setNeedsDisplay:YES];
    }
  }
}

int wm_take_repaint_request(int64_t id) {
  @autoreleasepool {
    if (id <= 0 || id >= WM_MAX_WINDOWS) {
      return 0;
    }
    WMState *s = wm_state(id);
    if (s == nil || !s->repaint_req) {
      return 0;
    }
    s->repaint_req = 0;
    return 1;
  }
}

/* 呈现档健康读数（自动化验收用）：0 = 未挂 GPU 档（CPU 贴帧），
 * 1 = 已挂且健康，2 = 已回退（dead）。无头探针据此断言「开窗后要么
 * 挂上、要么已回退」，不会停在一个既不挂也不画的状态。 */
int wm_l1_health(int64_t id) {
  @autoreleasepool {
    WMState *s = wm_state(id);
    if (s == nil) {
      return 0;
    }
    if (s->l1.dead) {
      return 2;
    }
    return s->l1.on ? 1 : 0;
  }
}

// 隐藏驻留（W23）：orderOut 撤出屏幕、进程照活，语义区别于 miniaturize
// （最小化进 Dock）。Cocoa 的 frame 不随 orderOut 丢，makeKeyAndOrderFront
// 原位唤回，无需像 GTK/Win32 那样另存坐标。幂等：已隐藏再调直接返回。
void wm_hide(int64_t id) {
  @autoreleasepool {
    WMState *s = wm_state(id);
    if (s == nil || s->hidden) {
      return;
    }
    s->hidden = 1;
    s->hidden_ev = 1;
    [s.win orderOut:nil];
  }
}

int wm_is_hidden(int64_t id) {
  WMState *s = wm_state(id);
  if (s == nil) {
    return 0;
  }
  return s->hidden;
}

// W33 窗口透明度（0–255，255=不透明）。Cocoa 走 alphaValue（合成器合成，
// 与 GTK 的 gdk_window_set_opacity 同档）。
void wm_set_opacity(int64_t id, int alpha) {
  @autoreleasepool {
    WMState *s = wm_state(id);
    if (s == nil) {
      return;
    }
    double a = (alpha <= 0) ? 0.0 : ((alpha >= 255) ? 1.0 : (alpha / 255.0));
    [s.win setAlphaValue:a];
  }
}

// W34 窗口层级：0=normal 1=desktop(沉底) 2=always-on-top 3=dock 4=桌面小部件。
// Cocoa 除了给 CGWindowLevelForKey 的档位，还要配 collectionBehavior：
// 只改 level 的话窗口仍只属于当前 Space，切 Space / 进全屏 App 就看不见了，
// 用户侧观感是「Dock 档没效果」。三档面板类都按文档口径钉跨工作区。
void wm_set_layer(int64_t id, int layer) {
  @autoreleasepool {
    WMState *s = wm_state(id);
    if (s == nil) {
      return;
    }
    // 桌面两档与 Dock 档都常驻各工作区且不进窗口循环；差别在层级与是否盖全屏
    NSWindowCollectionBehavior panel_behavior =
      NSWindowCollectionBehaviorCanJoinAllSpaces |
      NSWindowCollectionBehaviorStationary |
      NSWindowCollectionBehaviorIgnoresCycle;
    switch (layer) {
    case 1:
      // 图标下：壁纸档，事件归 Finder 的桌面
      [s.win setLevel:CGWindowLevelForKey(kCGDesktopWindowLevelKey)];
      [s.win setCollectionBehavior:panel_behavior];
      break;
    case 4:
      // 图标上、普通窗口下：桌面小部件档，本窗照收键鼠
      [s.win setLevel:CGWindowLevelForKey(kCGDesktopIconWindowLevelKey)];
      [s.win setCollectionBehavior:panel_behavior];
      break;
    case 2:
      [s.win setLevel:CGWindowLevelForKey(kCGFloatingWindowLevelKey)];
      [s.win setCollectionBehavior:NSWindowCollectionBehaviorDefault];
      break;
    case 3:
      // Dock 档：跟系统 Dock 同一层，并且盖在全屏 App 的 Space 之上
      // （FullScreenAuxiliary 是 macOS 上「面板常驻」的正规口径，无 AppBar 那套
      // 预留工作区的公共 API）
      [s.win setLevel:CGWindowLevelForKey(kCGDockWindowLevelKey)];
      [s.win setCollectionBehavior:panel_behavior |
        NSWindowCollectionBehaviorFullScreenAuxiliary];
      break;
    default:
      [s.win setLevel:CGWindowLevelForKey(kCGNormalWindowLevelKey)];
      [s.win setCollectionBehavior:NSWindowCollectionBehaviorDefault];
      break;
    }
  }
}

// W33 背景透明（Cocoa 档）：opaque=NO + 底色给 clear，并让视图自己声明非不透明
// （见 WMView isOpaque）；绘制区不铺底的像素因此会露成透明，桌面从洞里透出。
// 铺了底色的控件照旧不透明——「背景透视」要的就是这个效果，不是整窗 alpha。
/* 返回档：0=已应用 1=平台无此能力（对齐 Win32/GTK 支的透明底返回口径）。 */
int wm_set_transparent_bg(int64_t id, int on) {
  @autoreleasepool {
    WMState *s = wm_state(id);
    if (s == nil) {
      return 1;
    }
    s->transparent = on ? 1 : 0;
    // 半路开透明且已挂 GPU 档：摘掉 Metal 层退回 drawRect 的 CG 直贴
    // （BGRA 预乘带 alpha，配 clearColor/opaque:NO 才真透）。dead 挡住后续
    // present 重挂；退回后 backing 若无帧，drawRect 经 need_draw 请一帧
    if (on && s->l1.on) {
      wm_l1_window_drop(&s->l1);
      s->l1.on = 0;
      s->l1.dead = 1;
      [s.view setWantsLayer:NO];
    }
    [s.win setOpaque:on ? NO : YES];
    [s.win setBackgroundColor:on ? [NSColor clearColor]
                                 : [NSColor windowBackgroundColor]];
    [s.view setNeedsDisplay:YES];
    return 0;
  }
}

/* 点击穿透（W-CT）：ignoresMouseEvents 整窗让路（与夜间色温覆盖层同一
 * 手法）；键盘不受影响，焦点语义 macOS 自己管。 */
int wm_set_click_through(int64_t id, int on) {
  @autoreleasepool {
    WMState *s = wm_state(id);
    if (s == nil) {
      return 1;
    }
    [s.win setIgnoresMouseEvents:on ? YES : NO];
    return 0;
  }
}

void wm_size(int64_t id, int32_t *out_w, int32_t *out_h) {
  WMState *s = wm_state(id);
  if (s == nil) {
    return;
  }
  if (out_w != NULL) {
    *out_w = s->width;
  }
  if (out_h != NULL) {
    *out_h = s->height;
  }
}

// 形参不叫 id：ObjC 里 `id` 是类型名，占用它会让下面的对象转型读成变量。
int wm_focus_owner(int64_t wid) {
  @autoreleasepool {
    WMState *s = wm_state(wid);
    if (s == nil) {
      return 0;
    }
    if ([NSApp keyWindow] != s.win) {
      return 0; // 整窗失焦：上层不该清自绘控件的焦点
    }
    NSResponder *fr = [s.win firstResponder];
    if (fr == nil || (NSObject *)fr == (NSObject *)s.win) {
      return 0;
    }
    return (NSObject *)fr == (NSObject *)s.view ? 1 : 2;
  }
}

// 消费式取事件：1 重绘 / 2 尺寸变化 / 3 请求关闭 / 4 有输入事件 / 5 失去焦点，
// 0 没有。优先级与 GTK/Win32 支一致（输入事件最先）。
int wm_event(int64_t id) {
  WMState *s = wm_state(id);
  if (s == nil) {
    return 0;
  }
  if (s->ev_count > 0) {
    return 4;
  }
  if (s->closing) {
    s->closing = 0;
    return 3;
  }
  if (s->resized) {
    s->resized = 0;
    return 2;
  }
  if (s->focus_lost) {
    s->focus_lost = 0;
    return 5;
  }
  if (s->hidden_ev) {
    s->hidden_ev = 0;
    return 6; // 刚隐藏驻留（宿主据此清在途输入法组合串）
  }
  if (s->shown_ev) {
    s->shown_ev = 0;
    return 7; // 从隐藏驻留唤回
  }
  if (s->need_draw) {
    s->need_draw = 0;
    return 1;
  }
  return 0;
}

int wm_take_event(int64_t id) {
  WMState *s = wm_state(id);
  if (s == nil || s->ev_count == 0) {
    return -1;
  }
  s->last = s->evs[s->ev_head];
  s->ev_head = (s->ev_head + 1) % 64;
  s->ev_count--;
  return (int)s->last.code;
}

int wm_pending_events(int64_t id) {
  WMState *s = wm_state(id);
  return s == nil ? 0 : s->ev_count;
}

int32_t wm_ev_keysym(int64_t id) {
  WMState *s = wm_state(id);
  return s == nil ? 0 : (int32_t)s->last.keysym;
}
int32_t wm_ev_mods(int64_t id) {
  WMState *s = wm_state(id);
  return s == nil ? 0 : (int32_t)s->last.mods;
}
int32_t wm_ev_x(int64_t id) {
  WMState *s = wm_state(id);
  return s == nil ? 0 : s->last.x;
}
int32_t wm_ev_y(int64_t id) {
  WMState *s = wm_state(id);
  return s == nil ? 0 : s->last.y;
}
int32_t wm_ev_button(int64_t id) {
  WMState *s = wm_state(id);
  return s == nil ? 0 : s->last.dx;
}
int32_t wm_ev_axis(int64_t id) {
  WMState *s = wm_state(id);
  return s == nil ? 0 : s->last.dy;
}
double wm_ev_button_f(int64_t id) {
  WMState *s = wm_state(id);
  return s == nil ? 0.0 : s->last.dx_f;
}
double wm_ev_axis_f(int64_t id) {
  WMState *s = wm_state(id);
  return s == nil ? 0.0 : s->last.dy_f;
}

static BOOL wm_is_wake(NSEvent *ev) {
  return ev != nil && [ev type] == NSApplicationDefined &&
         [ev data1] == (NSInteger)WM_WAKE_TOKEN;
}

// 跑掉已就绪的事件，不阻塞。
void wm_pump(void) {
  @autoreleasepool {
    NSEvent *ev;
    while ((ev = [NSApp nextEventMatchingMask:NSEventMaskAny
                                    untilDate:[NSDate distantPast]
                                       inMode:NSDefaultRunLoopMode
                                      dequeue:YES]) != nil) {
      if (wm_is_wake(ev)) {
        continue; // 唤醒位：不进派发
      }
      [NSApp sendEvent:ev];
    }
  }
}

// 等平台事件。timeout_ms < 0 = 无限等（只能靠事件或 wm_wakeup 回来）。
// 这里用 AppKit 自己的阻塞取事件：它内部会跑主 run loop，跨线程
// postEvent:（wm_wakeup）能让它立刻返回——这正是本栈需要的唤醒位。
int wm_wait(int timeout_ms) {
  @autoreleasepool {
    NSDate *until = timeout_ms < 0
                        ? [NSDate distantFuture]
                        : [NSDate dateWithTimeIntervalSinceNow:
                                                  (double)timeout_ms / 1000.0];
    NSEvent *ev = [NSApp nextEventMatchingMask:NSEventMaskAny
                                     untilDate:until
                                        inMode:NSDefaultRunLoopMode
                                       dequeue:YES];
    if (ev == nil) {
      return 0;
    }
    if (!wm_is_wake(ev)) {
      [NSApp sendEvent:ev];
    }
    wm_pump(); // 同批剩下的也一并派发
    return 1;
  }
}

void wm_wakeup(void) {
  @autoreleasepool {
    NSEvent *ev = [NSEvent otherEventWithType:NSApplicationDefined
                                     location:NSZeroPoint
                                modifierFlags:0
                                    timestamp:0
                                 windowNumber:0
                                      context:nil
                                      subtype:0
                                        data1:(NSInteger)WM_WAKE_TOKEN
                                        data2:0];
    if (ev != nil) {
      [NSApp postEvent:ev atStart:NO];
    }
  }
}

// ---- 显示器刷新回调（C1）：CVDisplayLink 到主循环的唤醒位 ----
// 回调线程只记目标上屏时刻并投唤醒位，不碰任何绘制。目标时刻取
// 「回调时刻 + 一个刷新周期」：这一帧会在下一次刷新上屏。
int64_t wm_now_us(void);

static CVDisplayLinkRef g_vsync_link = NULL;
static volatile int g_vsync_pending = 0;
static volatile int64_t g_vsync_target_us = 0;
static volatile double g_vsync_hz = 0.0;
static int g_vsync_probe = 0; // 0 = 未探测，1 = 可用，-1 = 起不来

int wm_vsync_supported(void) {
  if (g_vsync_probe == 0) {
    CVDisplayLinkRef link = NULL;
    if (CVDisplayLinkCreateWithActiveCGDisplays(&link) == kCVReturnSuccess &&
        link != NULL) {
      g_vsync_link = link;
      CVTime p = CVDisplayLinkGetNominalOutputVideoRefreshPeriod(link);
      if (p.timeValue > 0 && p.timeScale > 0) {
        g_vsync_hz = (double)p.timeScale / (double)p.timeValue;
      }
      g_vsync_probe = 1;
    } else {
      g_vsync_probe = -1;
    }
  }
  return g_vsync_probe > 0 ? 1 : 0;
}

static CVReturn wm_vsync_cb(CVDisplayLinkRef link, const CVTimeStamp *now,
                            const CVTimeStamp *out, CVOptionFlags flags_in,
                            CVOptionFlags *flags_out, void *ctx) {
  (void)link;
  (void)now;
  (void)out;
  (void)flags_in;
  (void)flags_out;
  (void)ctx;
  double hz = g_vsync_hz > 1.0 ? g_vsync_hz : 60.0;
  g_vsync_target_us = wm_now_us() + (int64_t)(1000000.0 / hz);
  g_vsync_pending = 1;
  wm_wakeup();
  return kCVReturnSuccess;
}

int wm_vsync_start(void) {
  if (!wm_vsync_supported()) {
    return 0;
  }
  if (CVDisplayLinkIsRunning(g_vsync_link)) {
    return 1;
  }
  CVDisplayLinkSetOutputCallback(g_vsync_link, &wm_vsync_cb, NULL);
  return CVDisplayLinkStart(g_vsync_link) == kCVReturnSuccess ? 1 : 0;
}

void wm_vsync_stop(void) {
  if (g_vsync_link != NULL && CVDisplayLinkIsRunning(g_vsync_link)) {
    CVDisplayLinkStop(g_vsync_link);
  }
}

int wm_vsync_take(void) {
  int p = g_vsync_pending;
  g_vsync_pending = 0;
  return p;
}

int64_t wm_vsync_target_us(void) { return g_vsync_target_us; }

int wm_display_hz(void) {
  if (g_vsync_hz > 1.0) {
    return (int)(g_vsync_hz + 0.5);
  }
  return 60;
}

void wm_request_focus(int64_t id) {
  @autoreleasepool {
    WMState *s = wm_state(id);
    if (s == nil) {
      return;
    }
    [s.win makeKeyWindow];
    [s.win makeFirstResponder:s.view];
  }
}

// ---- GPU present 档（L1）mac 适配：surface 源 = view 的 CAMetalLayer；
// 贴像素路径（drawRect: 的 CG 直贴）在 l1.on 时停手。核心在文件末实现
// TU 段。 ----
// GPU 档死亡收尾：摘掉 Metal 层退回 drawRect 的 CG 直贴（与透明档 10794 同
// 形态）。layer-backed 视图上 drawRect 的 CG 内容不可见——不摘层，L1 中途
// 死亡（设备丢失 / present 连败）就把该窗钉死在永久灰屏上。drop 清掉每窗
// wgpu 对象（surface/纹理/暂存）。
static void wm_l1_fallback_view(WMState *s) {
  // 只要视图上还挂着 Metal 层就摘掉，不能只认 `dead && on`：present 失败时
  // 共享核心可能已把 on 置 0，而层还在——layer-backed 视图上 drawRect 的
  // CG 内容不可见，这一帧的 CPU 兜底像素就永远贴不出来（真机：开窗随机空白，
  // 且鼠标未引起悬停变化时不会再有下一帧，一直空白）。是否永久回退由
  // `l1.dead` 决定，这里只管让本帧可见。
  BOOL gpu_attached = s->l1.on || s->l1.surface != NULL;
  if (gpu_attached) {
    wm_l1_window_drop(&s->l1);
    s->l1.on = 0;
    [s.view setWantsLayer:NO];
  }
}

WmL1 *wm_l1_slot(int64_t id) {
  WMState *s = wm_state(id);
  return s != nil ? &s->l1 : NULL;
}

static int wm_l1_try(WMState *s, const unsigned char *rgba, int bw, int bh) {
  if (!wm_l1_available() || s->l1.dead || s->transparent) {
    wm_l1_fallback_view(s);
    return 0; // 透明档不走 GPU（对齐 Win32 支）：swapchain 帧没有 alpha 语义，
              // 透不出桌面（真机：透明测试窗整窗黑底）
  }
  // L1 的 sw/sh 是 surface（客户区）物理尺寸：账本是逻辑点，按所在屏因子折算
  CGFloat sc = wm_scale_of(s);
  int sw = (int)((double)s->width * sc + 0.5);
  int sh = (int)((double)s->height * sc + 0.5);
  if (!s->l1.on) {
    if (sw < 1 || sh < 1) {
      return 0; // 0×0（最小化）：不标记死，下帧再试
    }
    // 窗口还没真正在屏上时不挂 Metal：此时挂的 CAMetalLayer 尚未完成布局，
    // drawable 尺寸无效，首帧 present 会被合成器丢弃；而 l1.on 之后 drawRect
    // 直接交帧给 Metal，CG 兜底也没了——真机症状「新窗/关于窗打开空白，动
    // 鼠标才出内容」。先返回 0 让调用方走 CPU 贴帧，窗口显示后再挂。
    if (![s.win isVisible]) {
      return 0;
    }
    // 视图改走 layer-backing：Metal 层挂上去（原 drawRect: 的 CG 直贴在
    // l1.on 时停手，见 drawRect:）
    [s.view setWantsLayer:YES];
    // 三个可用 drawable：合成器最多压着两个，60Hz 逐帧上屏时不必在
    // getCurrentTexture 上干等（两个时约每两帧等满一帧，实测 present 6–8ms）
    CAMetalLayer *l1_layer = [CAMetalLayer layer];
    l1_layer.maximumDrawableCount = 3;
    l1_layer.displaySyncEnabled = YES;
    [s.view setLayer:l1_layer];
    // 挂层会重建 backing，尺寸要到下一次布局才生效：这里强制同步布局，
    // 保证紧接着的 bind 与 present 拿到有效 drawable（否则首帧照旧被丢）。
    [s.view layoutSubtreeIfNeeded];
    [s.win layoutIfNeeded];
    void *surf = wm_l1_surface_metal(&s->l1, (__bridge void *)s.view.layer);
    if (surf == NULL) {
      s->l1.dead = 1;
      [s.view setWantsLayer:NO]; // 视图已 layer-backed：不摘层 CG 帧不可见（灰屏）
      return 0;
    }
    int r = wm_l1_window_bind(&s->l1, surf, sw, sh, bw, bh);
    if (r != 1) {
      wm_l1_window_drop(&s->l1);
      s->l1.dead = 1;
      [s.view setWantsLayer:NO];
      return 0;
    }
    s->l1.on = 1;
  }
  // drawableSize 必须显式同步：CAMetalLayer 默认随 layer 的 bounds 推导，而
  // 窗口刚 orderFront 时 view 尚未布局、bounds 可能还是 0——此时 nextDrawable
  // 返回 nil，帧被静默丢弃（真机：同一个开窗操作时而正常、时而空白）。每帧
  // 按客户区物理尺寸钉一次，跨缩放档拖窗也自动跟上。
  {
    CAMetalLayer *ml = (CAMetalLayer *)s.view.layer;
    if (ml != nil && [ml isKindOfClass:[CAMetalLayer class]]) {
      ml.contentsScale = wm_scale_of(s);
      CGSize want = CGSizeMake((CGFloat)sw, (CGFloat)sh);
      if (!CGSizeEqualToSize(ml.drawableSize, want)) {
        ml.drawableSize = want;
      }
    }
  }
  int l1r = wm_l1_window_present(&s->l1, rgba, bw, bh, sw, sh, -1, -1, -1, -1);
  if (l1r != 1) {
    // 本帧已交 CPU 兜底：摘层让 drawRect 的 CG 像素真正可见。偶发失败
    // （首帧 drawable 无效）还要补一次重试，否则静止窗口在 GPU 档恢复前
    // 一直停在 CPU 帧——补一帧，fail_streak 到 2 即永久回退，不会空转。
    wm_l1_fallback_view(s);
    if (!s->l1.dead) {
      s->repaint_req = 1;
    }
    return 0;
  }
  return 1;
}

// present：把帧拷进本层缓冲再请重画（真正的贴像素在下一次 drawRect:，
// 那时窗口与数据都一定还活着——与 GTK 支同一条实测结论）。
void wm_present(int64_t id, const unsigned char *rgba, int width, int height,
                int dx, int dy, int dw, int dh) {
  (void)dx;
  (void)dy;
  (void)dw;
  (void)dh;
  @autoreleasepool {
    WMState *s = wm_state(id);
    if (s == nil || rgba == NULL || width < 1 || height < 1) {
      return;
    }
    // GPU 档（L1）：Bitmap 上传纹理 → 全屏 quad → swapchain present；返回 0
    // （没挂上/本帧失败）时逐字回退下面的帧拷贝 + setNeedsDisplay 路径。
    // 本帧失败把 l1 置 dead 的，当场摘 Metal 层——CG 帧要真的可见
    if (wm_l1_try(s, rgba, width, height)) {
      wm_popup_materialize(s);
      return;
    }
    wm_l1_fallback_view(s);
    size_t need = (size_t)width * (size_t)height * (size_t)4;
    if (s->backing_cap < need) {
      unsigned char *nb = (unsigned char *)realloc(s->backing, need);
      if (nb == NULL) {
        return;
      }
      s->backing = nb;
      s->backing_cap = need;
    }
    memcpy(s->backing, rgba, need);
    s->backing_w = width;
    s->backing_h = height;
    [s.view setNeedsDisplay:YES];
    wm_popup_materialize(s);
  }
}

void wm_close(int64_t id) {
  @autoreleasepool {
    WMState *s = wm_state_alive(id);
    if (s == nil) {
      return;
    }
    wm_l1_window_drop(&s->l1); // GPU 档每窗对象（surface/纹理/暂存）
    wm_dragdnd_disable(id); // 拖放注册要在视图还活着时撤（同 Win32 支）
    // 归属本窗的原生子件槽一起清（视图随窗口销毁）
    for (int i = 1; i < WM_MAX_SURFACES; i++) {
      if (wm_surf_views[i] != nil && wm_surf_win[i] == id) {
        wm_surf_views[i] = nil;
        wm_surf_win[i] = 0;
        wm_surf_kind[i] = 0;
        wm_surf_x[i] = wm_surf_y[i] = wm_surf_w[i] = wm_surf_h[i] = 0;
      }
    }
    if (s.win != nil) {
      [s.win setDelegate:nil];
      [s.win close];
    }
    s.win = nil;
    s.view = nil;
    wm_windows[(int)id] = nil; // 置 nil：ARC 释放对象，dealloc 里还帧缓冲
  }
}

// ---- IME（自绘内联档：MoonBit 拿 preedit 自画、拿 commit 进文本状态）----

void wm_im_set_surrounding(int64_t id, const char *text, int caret) {
  (void)text;
  WMState *s = wm_state(id);
  if (s == nil) {
    return;
  }
  // 本层无文档模型，候选窗位置只靠 wm_im_set_cursor 的矩形；这里 caret
  // 仅用于「输入法问周边文本」时的字节偏移提示，不落状态。
  (void)caret;
}

void wm_im_set_cursor(int64_t id, int x, int y, int w, int h) {
  WMState *s = wm_state(id);
  if (s == nil) {
    return;
  }
  s->im_cx = x;
  s->im_cy = y;
  s->im_cw = w;
  s->im_ch = h;
}

void wm_im_reset(int64_t id) {
  @autoreleasepool {
    WMState *s = wm_state(id);
    if (s == nil) {
      return;
    }
    s->preedit_active = 0;
    s->preedit_len = 0;
    s->preedit[0] = '\0';
    s->commit_len = 0;
    [[s.view inputContext] invalidateCharacterCoordinates];
  }
}

// 输入法焦点门（与 GTK 支的 im_active 同语义）：焦点控件是输入框时 MoonBit
// 传 1。非输入框焦点时字符键不经 NSTextInputContext（拼音一类的 IM 会把
// 字母键拦进组合通道，播放器快捷键就收不到了），keyDown 里按这个门分派。
void wm_im_set_active(int64_t id, int on) {
  WMState *s = wm_state(id);
  if (s == nil) {
    return;
  }
  s->im_active = on ? 1 : 0;
}

int wm_im_commit_len(int64_t id) {
  WMState *s = wm_state(id);
  return s == nil ? 0 : s->commit_len;
}

int wm_im_commit_byte(int64_t id, int index) {
  WMState *s = wm_state(id);
  if (s == nil || index < 0 || index >= s->commit_len) {
    return 0;
  }
  return (int)(unsigned char)s->commit[index];
}

void wm_im_commit_done(int64_t id) {
  WMState *s = wm_state(id);
  if (s == nil) {
    return;
  }
  s->commit_len = 0;
  s->commit[0] = '\0';
}

int wm_im_preedit_len(int64_t id) {
  WMState *s = wm_state(id);
  return s == nil ? 0 : s->preedit_len;
}

int wm_im_preedit_byte(int64_t id, int index) {
  WMState *s = wm_state(id);
  if (s == nil || index < 0 || index >= s->preedit_len) {
    return 0;
  }
  return (int)(unsigned char)s->preedit[index];
}

int wm_im_preedit_caret(int64_t id) {
  WMState *s = wm_state(id);
  return s == nil ? 0 : s->preedit_caret;
}

int wm_im_preedit_active(int64_t id) {
  WMState *s = wm_state(id);
  return s == nil ? 0 : s->preedit_active;
}

// ---- 光标 ----

void wm_set_cursor(int64_t id, int kind) {
  @autoreleasepool {
    WMState *s = wm_state(id);
    if (s == nil) {
      return;
    }
    if (s->cursor_kind == kind) {
      return;
    }
    s->cursor_kind = kind;
    [s.win invalidateCursorRectsForView:s.view];
  }
}

// ---- 窗口属性 ----

void wm_set_title(int64_t id, const char *title) {
  @autoreleasepool {
    WMState *s = wm_state(id);
    if (s == nil) {
      return;
    }
    [s.win setTitle:(wm_str(title) ?: @"")];
  }
}

int wm_window_title(int64_t id, char *out, int cap) {
  @autoreleasepool {
    WMState *s = wm_state(id);
    if (s == nil) {
      return wm_clamp_cap(out, cap, "");
    }
    NSString *t = [s.win title];
    return wm_clamp_cap(out, cap, t != nil ? [t UTF8String] : "");
  }
}

void wm_set_min_size(int64_t id, int wmin, int hmin) {
  @autoreleasepool {
    WMState *s = wm_state(id);
    if (s == nil) {
      return;
    }
    // 入参即逻辑点，直接给 Cocoa（点口径，无需换算）
    s->min_w = wmin;
    s->min_h = hmin;
    [s.win setContentMinSize:NSMakeSize(wmin > 0 ? wmin : 0,
                                        hmin > 0 ? hmin : 0)];
  }
}

void wm_get_min_size(int64_t id, int32_t *out_w, int32_t *out_h) {
  @autoreleasepool {
    WMState *s = wm_state(id);
    if (s == nil) {
      if (out_w != NULL) {
        *out_w = 0;
      }
      if (out_h != NULL) {
        *out_h = 0;
      }
      return;
    }
    NSSize m = [s.win contentMinSize];
    if (out_w != NULL) {
      *out_w = (int)(m.width + 0.5);
    }
    if (out_h != NULL) {
      *out_h = (int)(m.height + 0.5);
    }
  }
}

void wm_set_drag_rect(int64_t id, int x, int y, int w, int h) {
  WMState *s = wm_state(id);
  if (s == nil) {
    return;
  }
  s->drag_x = x;
  s->drag_y = y;
  s->drag_w = w;
  s->drag_h = h;
}

void wm_get_drag_rect(int64_t id, int32_t *x, int32_t *y, int32_t *w,
                      int32_t *h) {
  WMState *s = wm_state(id);
  if (s == nil) {
    if (x != NULL) { *x = 0; }
    if (y != NULL) { *y = 0; }
    if (w != NULL) { *w = 0; }
    if (h != NULL) { *h = 0; }
    return;
  }
  if (x != NULL) { *x = s->drag_x; }
  if (y != NULL) { *y = s->drag_y; }
  if (w != NULL) { *w = s->drag_w; }
  if (h != NULL) { *h = s->drag_h; }
}

void wm_set_borderless(int64_t id, int on) {
  @autoreleasepool {
    WMState *s = wm_state(id);
    if (s == nil) {
      return;
    }
    // 开关状态以真实 styleMask 为准，不信缓存位：系统自己改 mask 的场合（全屏
    // 往返等）会让缓存失真，失真的早退表现为「按了没反应」。
    BOOL now_borderless = ([s.win styleMask] & NSWindowStyleMaskTitled) == 0;
    if (now_borderless == (on ? YES : NO)) {
      return;
    }
    s->borderless = on ? 1 : 0;
    NSWindowStyleMask mask = on
        ? NSWindowStyleMaskBorderless
        : (NSWindowStyleMaskTitled | NSWindowStyleMaskClosable |
           NSWindowStyleMaskMiniaturizable | NSWindowStyleMaskResizable);
    [s.win setStyleMask:mask];
    // 拖窗只认应用声明的拖拽区（tryDragRect → performWindowDragWithEvent），
    // 两档形态都恒关背景拖：`movableByWindowBackground=YES` 让 AppKit 在
    // mouseDown 阶段就把这一击变成窗口拖动，控件根本收不到按下——真机表现是
    // 「切几次无边框之后窗口只能拖动、点什么都没反应」（用户反馈）。
    [s.win setMovableByWindowBackground:NO];
    s->resized = 1;
    s->need_draw = 1;
  }
}

int wm_is_borderless(int64_t id) {
  @autoreleasepool {
    WMState *s = wm_state(id);
    if (s == nil) {
      return 0;
    }
    // Borderless 的值就是 0，`styleMask & Borderless` 恒为 0，照它判「无边框」
    // 永远判不出来（探针：改成 Borderless 后 styleMask=0x0 仍报 0）。反着问 Titled
    // 位，与 wm_set_borderless 里 `now_borderless` 的同一条口径。
    return ([s.win styleMask] & NSWindowStyleMaskTitled) == 0 ? 1 : 0;
  }
}

void wm_window_set_size(int64_t id, int w, int h) {
  @autoreleasepool {
    WMState *s = wm_state(id);
    if (s == nil) {
      return;
    }
    // 入参即逻辑点：点尺寸直接给 Cocoa，账本同步（无需按屏因子折算）
    int ww = w > 1 ? w : 1;
    int hh = h > 1 ? h : 1;
    [s.win setContentSize:NSMakeSize(ww, hh)];
    s->width = ww;
    s->height = hh;
    s->resized = 1;
    s->need_draw = 1;
  }
}

// 内容区左上角在屏幕上的原点（逻辑点，y 从主屏顶向下）——弹层按
// 「owner 原点 + 控件窗口内矩形」摆位，两侧口径必须一致。
void wm_window_origin(int64_t id, int32_t *out_x, int32_t *out_y) {
  @autoreleasepool {
    WMState *s = wm_state(id);
    if (s == nil || s.view == nil) {
      return;
    }
    NSRect content =
        [s.win convertRectToScreen:[s.view convertRect:s.view.bounds toView:nil]];
    NSRect pf = wm_primary_frame();
    if (out_x != NULL) {
      *out_x = (int)(content.origin.x + 0.5);
    }
    if (out_y != NULL) {
      *out_y = (int)(((pf.origin.y + pf.size.height) - NSMaxY(content)) + 0.5);
    }
  }
}

void wm_window_move(int64_t id, int x, int y) {
  @autoreleasepool {
    WMState *s = wm_state(id);
    if (s == nil || s.view == nil) {
      return;
    }
    // 入参即逻辑点（屏幕坐标，y 从主屏顶向下），直接换算
    NSRect content = [s.win convertRectToScreen:
                      [s.view convertRect:s.view.bounds toView:nil]];
    NSRect pf = wm_primary_frame();
    CGFloat cur_top = (pf.origin.y + pf.size.height) - NSMaxY(content);
    CGFloat dx = (CGFloat)x - content.origin.x;
    CGFloat dy = (CGFloat)y - cur_top; // 向下为正
    NSRect fr = [s.win frame];
    [s.win setFrameTopLeftPoint:NSMakePoint(fr.origin.x + dx,
                                            NSMaxY(fr) - dy)];
    s->resized = 1;
    s->need_draw = 1;
  }
}

void wm_window_set_fullscreen(int64_t id, int on) {
  @autoreleasepool {
    WMState *s = wm_state(id);
    if (s == nil) {
      return;
    }
    BOOL is_fs = ([s.win styleMask] & NSWindowStyleMaskFullScreen) != 0;
    if (on && !is_fs) {
      [s.win toggleFullScreen:nil];
    } else if (!on && is_fs) {
      [s.win toggleFullScreen:nil];
    }
  }
}

// 全屏翻转（Ctrl+Cmd+F 默认加速键走它）：态由 AppKit 自己判（styleMask 的
// 全屏位），本层不记，绿色按钮/Control+Cmd+F 两条路都跟着真实态走。
void wm_window_toggle_fullscreen(int64_t id) {
  @autoreleasepool {
    WMState *s = wm_state(id);
    if (s == nil || s.win == nil) {
      return;
    }
    [s.win toggleFullScreen:nil];
  }
}

// 最大化 / 还原：AppKit 只有切换式的 zoom:（按住 Option 点绿色按钮是 zoom，
// 普通点是全屏），所以这里先比态再切——目标态与当前态相同就不动，避免来回翻。
// 还原后 frame 由系统记着（窗口的 standardFrame），zoom: 自己取回。
void wm_window_set_maximized(int64_t id, int on) {
  @autoreleasepool {
    WMState *s = wm_state(id);
    if (s == nil || s.win == nil) {
      return;
    }
    if ([s.win isZoomed] == (on ? YES : NO)) {
      return;
    }
    [s.win zoom:nil];
    s->resized = 1;
    s->need_draw = 1;
  }
}

// 现问平台：isZoomed 读的是窗口当前的 frame 与 standardFrame 是否一致，
// 用户点绿色按钮（zoom 档）之后同样读得对。
int wm_window_is_maximized(int64_t id) {
  @autoreleasepool {
    WMState *s = wm_state(id);
    if (s == nil || s.win == nil) {
      return 0;
    }
    return [s.win isZoomed] ? 1 : 0;
  }
}

// 浮层窗：无边框 + 挂在 owner 之上随其移动。键盘焦点按 want_focus 分档：
// 菜单/下拉类不成为 key 窗（键盘归 owner 触发件），对话框类保持可成 key。
// 拿焦点靠 WMWindow 子类的 wm_allow_key 标志（类与「为什么不能对活窗
// object_setClass」的教训记在文件前部 WMWindow 处）。
void wm_window_set_popup(int64_t id, int64_t owner_id, int want_focus) {
  @autoreleasepool {
    WMState *s = wm_state(id);
    if (s == nil) {
      return;
    }
    [s.win setStyleMask:NSWindowStyleMaskBorderless];
    if ([s.win isKindOfClass:[WMWindow class]]) {
      // 菜单/下拉类弹层不成为 key 窗：键盘留给 owner 的触发件。对话框
      // （want_focus）保持可成 key，输入框才能打字。
      ((WMWindow *)s.win)->wm_allow_key = want_focus ? 1 : 0;
    }
    s->popup = 1;
    s->want_focus = want_focus;
    [s.win setLevel:NSFloatingWindowLevel];
    [s.win setHasShadow:NO];
    [s.win setHidesOnDeactivate:NO];
    s->borderless = 1;
    // 弹层窗不走 GPU present 档：Metal 首帧在窗口上屏前提交会丢（真机症状：
    // 菜单空白、动鼠标才出内容——动鼠标触发重绘补帧）。纯 CG 贴帧缓冲更稳。
    s->l1.dead = 1;
    // 换风格连带换主题框架，那一拍量到的尺寸不可信（见 syncSize 的零读数纪律）：
    // 按当前真实内容边界把账本重算一次，并请重绘，别把首帧留给一个 0 尺寸。
    [s syncSize];
    WMState *owner = wm_state_alive(owner_id);
    if (owner != nil && owner.win != nil && owner != s) {
      [owner.win addChildWindow:s.win ordered:NSWindowAbove];
    }
  }
}

// 这扇窗拿到过键盘焦点没有：浮层「失焦即收起」的武装判据（见 WMState.focus_gained）
int wm_window_had_focus(int64_t id) {
  @autoreleasepool {
    WMState *s = wm_state(id);
    return (s != nil && s->focus_gained) ? 1 : 0;
  }
}

// ---- 原生子件通道（方案 §4.7）----

int64_t wm_surface_new(int64_t window_id, int kind, int x, int y, int w,
                       int h) {
  @autoreleasepool {
    WMState *win = wm_state(window_id);
    if (win == nil) {
      return 0;
    }
    int sid = 0;
    for (int i = 1; i < WM_MAX_SURFACES; i++) {
      if (wm_surf_views[i] == nil) {
        sid = i;
        break;
      }
    }
    if (sid == 0) {
      return 0;
    }
    // 入参即逻辑点（内容坐标左上原点）→ 视图 frame（左下原点、点），直接换
    NSRect parent = win.view.bounds;
    double pw = (w > 1 ? w : 1);
    double ph = (h > 1 ? h : 1);
    NSView *v = [[NSView alloc] initWithFrame:NSMakeRect(
                    x, parent.size.height - y - ph, pw, ph)];
    [v setWantsLayer:YES];
    [win.view addSubview:v];
    wm_surf_views[sid] = v;
    wm_surf_win[sid] = window_id;
    wm_surf_kind[sid] = kind;
    wm_surf_x[sid] = x;
    wm_surf_y[sid] = y;
    wm_surf_w[sid] = w;
    wm_surf_h[sid] = h;
    return (int64_t)sid;
  }
}

void wm_surface_set_rect(int64_t surface_id, int x, int y, int w, int h) {
  @autoreleasepool {
    if (surface_id <= 0 || surface_id >= WM_MAX_SURFACES) {
      return;
    }
    NSView *v = wm_surf_views[(int)surface_id];
    if (v == nil) {
      return;
    }
    if (wm_surf_x[(int)surface_id] == x && wm_surf_y[(int)surface_id] == y &&
        wm_surf_w[(int)surface_id] == w && wm_surf_h[(int)surface_id] == h) {
      return; // 每帧都同步，位置没动就不重排
    }
    WMState *win = wm_state(wm_surf_win[(int)surface_id]);
    if (win == nil) {
      return;
    }
    // 入参即逻辑点：点尺寸直接摆位（无需按屏因子折算）
    NSRect parent = win.view.bounds;
    double pw = (w > 1 ? w : 1);
    double ph = (h > 1 ? h : 1);
    wm_surf_x[(int)surface_id] = x;
    wm_surf_y[(int)surface_id] = y;
    wm_surf_w[(int)surface_id] = w;
    wm_surf_h[(int)surface_id] = h;
    [v setFrame:NSMakeRect(x, parent.size.height - y - ph, pw, ph)];
  }
}

void wm_surface_close(int64_t surface_id) {
  @autoreleasepool {
    if (surface_id <= 0 || surface_id >= WM_MAX_SURFACES) {
      return;
    }
    NSView *v = wm_surf_views[(int)surface_id];
    if (v != nil) {
      [v removeFromSuperview];
    }
    wm_surf_views[(int)surface_id] = nil;
    wm_surf_win[(int)surface_id] = 0;
    wm_surf_kind[(int)surface_id] = 0;
    wm_surf_x[(int)surface_id] = wm_surf_y[(int)surface_id] =
        wm_surf_w[(int)surface_id] = wm_surf_h[(int)surface_id] = 0;
  }
}

// 给能力层的桩用（WebKit 支把 WKWebView 加进这个视图）
void *wm_surface_container(int64_t surface_id) {
  if (surface_id <= 0 || surface_id >= WM_MAX_SURFACES) {
    return NULL;
  }
  return (__bridge void *)wm_surf_views[(int)surface_id];
}

// 平台原生窗口句柄（逃生口，见 Window::native_handle）：返回窗口的 NSWindow*。
// 槽无效或窗口已拆返回 0。
int64_t wm_native_handle(int64_t id) {
  WMState *s = wm_state(id);
  if (s == nil) {
    return 0;
  }
  return (int64_t)(uintptr_t)(__bridge void *)s.win;
}

// 窗口外壳能力位（位表同 GTK 支注释）。Cocoa 支：title/min_size/drag_rect/
// borderless/opacity/transparent_bg/layer 全真；icon 不给——set_icon 在 mac 落
// NSApp 应用图标（应用级），不是窗口族能力。
int64_t wm_shell_caps(void) {
  return 1 | 4 | 8 | 16 | 32 | 64 | 128 | 256;
}

int wm_window_surface_count(int64_t id) {
  int n = 0;
  for (int i = 1; i < WM_MAX_SURFACES; i++) {
    if (wm_surf_views[i] != nil && wm_surf_win[i] == id) {
      n++;
    }
  }
  return n;
}

// ---- 时间 ----

int64_t wm_now_ms(void) {
  struct timespec ts;
  if (clock_gettime(CLOCK_MONOTONIC, &ts) != 0) {
    return 0;
  }
  return (int64_t)ts.tv_sec * 1000 + (int64_t)(ts.tv_nsec / 1000000);
}

int64_t wm_now_us(void) {
  // 微秒单调时钟：帧账本要分辨 60/120Hz 的帧间隔，毫秒精度不够
  struct timespec ts;
  if (clock_gettime(CLOCK_MONOTONIC, &ts) != 0) {
    return 0;
  }
  return (int64_t)ts.tv_sec * 1000000 + (int64_t)(ts.tv_nsec / 1000);
}

int64_t wm_local_date(void) {
  time_t now = time(NULL);
  struct tm tm_local;
  if (localtime_r(&now, &tm_local) == NULL) {
    return 0;
  }
  return (int64_t)(tm_local.tm_year + 1900) * 10000 +
         (int64_t)(tm_local.tm_mon + 1) * 100 + (int64_t)tm_local.tm_mday;
}

// ---- 系统外观（深浅与主色）----

int wm_sys_color_scheme(char *out, int cap) {
  @autoreleasepool {
    if (out == NULL || cap < 1) {
      return 0;
    }
    out[0] = '\0';
    NSAppearance *ap = [NSApp effectiveAppearance];
    if (ap == nil) {
      return 0;
    }
    BOOL dark = NO;
    if (@available(macOS 10.14, *)) {
      dark = [ap bestMatchFromAppearancesWithNames:
                     @[ NSAppearanceNameDarkAqua,
                        NSAppearanceNameAqua ]] == NSAppearanceNameDarkAqua;
    }
    return wm_clamp_cap(out, cap, dark ? "dark" : "light");
  }
}

int wm_sys_accent(char *out, int cap) {
  @autoreleasepool {
    if (out == NULL || cap < 8) {
      return wm_clamp_cap(out, cap, "");
    }
    NSColor *c = nil;
    if (@available(macOS 10.14, *)) {
      c = [NSColor controlAccentColor];
    }
    if (c == nil) {
      c = [NSColor selectedContentBackgroundColor];
    }
    if (c == nil) {
      return wm_clamp_cap(out, cap, "");
    }
    NSColor *rgb = [c colorUsingColorSpace:[NSColorSpace sRGBColorSpace]];
    if (rgb == nil) {
      return wm_clamp_cap(out, cap, "");
    }
    int r = (int)([rgb redComponent] * 255.0 + 0.5);
    int g = (int)([rgb greenComponent] * 255.0 + 0.5);
    int b = (int)([rgb blueComponent] * 255.0 + 0.5);
    char buf[8];
    snprintf(buf, sizeof(buf), "#%02x%02x%02x", r, g, b);
    return wm_clamp_cap(out, cap, buf);
  }
}

// ---- 剪贴板（sys/clipboard.mbt 的 mac 分支走 pbpaste/pbcopy 命令线；
// 这三条符号是 sys 链接 win 归档时必须存在的，这里给 NSPasteboard 真实现）----

int wm_clipboard_available(void) {
  @autoreleasepool {
    return [NSPasteboard generalPasteboard] != nil ? 1 : 0;
  }
}

void *wm_clipboard_get_text(int32_t *ok) {
  @autoreleasepool {
    if (ok != NULL) {
      *ok = 0;
    }
    NSPasteboard *pb = [NSPasteboard generalPasteboard];
    if (pb == nil) {
      return wm_bytes(NULL);
    }
    NSString *t = [pb stringForType:NSPasteboardTypeString];
    if (t == nil) {
      return wm_bytes(NULL);
    }
    if (ok != NULL) {
      *ok = 1;
    }
    return wm_bytes([t UTF8String]);
  }
}

int wm_clipboard_set_text(const char *text) {
  @autoreleasepool {
    NSPasteboard *pb = [NSPasteboard generalPasteboard];
    if (pb == nil || text == NULL) {
      return 0;
    }
    NSString *t = wm_str(text);
    if (t == nil) {
      return 0;
    }
    [pb clearContents];
    return [pb setString:t forType:NSPasteboardTypeString] ? 1 : 0;
  }
}

// ---- 文件对话框（NSOpenPanel / NSSavePanel）----

static NSSavePanel *wm_dialogs[WM_DLG_MAX];
static int wm_dlg_accepted[WM_DLG_MAX];
static int wm_dlg_is_open[WM_DLG_MAX];

static int64_t wm_dlg_put(NSSavePanel *panel, int is_open) {
  for (int i = 0; i < WM_DLG_MAX; i++) {
    if (wm_dialogs[i] == nil) {
      wm_dialogs[i] = panel;
      wm_dlg_accepted[i] = 0;
      wm_dlg_is_open[i] = is_open;
      return (int64_t)(i + 1);
    }
  }
  return 0;
}

static NSSavePanel *wm_dlg_of(int64_t id) {
  if (id <= 0 || id > WM_DLG_MAX) {
    return nil;
  }
  return wm_dialogs[(int)id - 1];
}

static void wm_dlg_free(int64_t id) {
  if (id <= 0 || id > WM_DLG_MAX) {
    return;
  }
  wm_dlg_accepted[(int)id - 1] = 0;
  wm_dlg_is_open[(int)id - 1] = 0;
  wm_dialogs[(int)id - 1] = nil;
}

static int64_t wm_file_dialog_new(int save) {
  @autoreleasepool {
    if (![NSThread isMainThread]) {
      return 0; // AppKit 面板必须在主线程建
    }
    if (save) {
      return wm_dlg_put([NSSavePanel savePanel], 0);
    }
    return wm_dlg_put([NSOpenPanel openPanel], 1);
  }
}

int64_t wm_file_open_dialog_new(void) { return wm_file_dialog_new(0); }
int64_t wm_file_save_dialog_new(void) { return wm_file_dialog_new(1); }

// 选项位：1 选文件夹、2 多选、4 显示隐藏文件。
void wm_file_dialog_set_options(int64_t id, int32_t options) {
  @autoreleasepool {
    NSSavePanel *p = wm_dlg_of(id);
    if (p == nil) {
      return;
    }
    // 三个开关都只在「打开面板」上声明（NSSavePanel 天生单选、也没有
    // canShowHiddenFiles）：多选/选文件夹/显示隐藏对保存面板无意义，
    // 于是保存对话框只吃 FILE_OPTION_SHOW_HIDDEN 之外的语义（按 API 事实给）
    if (wm_dlg_is_open[(int)id - 1]) {
      NSOpenPanel *op = (NSOpenPanel *)p;
      [op setAllowsMultipleSelection:(options & 2) != 0];
      // canChooseDirectories 默认 NO，只关 canChooseFiles 的话面板里什么都
      // 选不了（确认钮恒灰）——「选文件夹」位两把开关都要动。
      [op setCanChooseDirectories:(options & 1) != 0];
      [op setCanChooseFiles:(options & 1) == 0];
      [op setTreatsFilePackagesAsDirectories:YES];
      // canShowHiddenFiles 在 macOS 26 的 SDK 上不再随 NSOpenPanel 公开声明
      // （clang 报 no visible @interface），故按运行时能力设：上面的 informal
      // 声明只让 selector 可见，SDK 里没有这一口就跳过（隐藏文件开关失灵,
      // 其余选项不受影响）。
      if ([op respondsToSelector:@selector(setCanShowHiddenFiles:)]) {
        [op setCanShowHiddenFiles:(options & 4) != 0];
      }
    }
  }
}

// filters 打包："描述:扩展1,扩展2|描述2:扩展3"（'*' 匹配全部）
void wm_file_dialog_set_filters(int64_t id, const char *filters) {
  @autoreleasepool {
    NSSavePanel *p = wm_dlg_of(id);
    if (p == nil || filters == NULL) {
      return;
    }
    NSMutableArray<NSString *> *types = [NSMutableArray array];
    BOOL all = NO;
    const char *pos = filters;
    while (*pos != '\0') {
      const char *bar = strchr(pos, '|');
      size_t glen = bar != NULL ? (size_t)(bar - pos) : strlen(pos);
      char group[256];
      if (glen >= sizeof(group)) {
        glen = sizeof(group) - 1;
      }
      memcpy(group, pos, glen);
      group[glen] = '\0';
      const char *colon = strchr(group, ':');
      if (colon != NULL) {
        const char *ep = colon + 1;
        while (*ep != '\0') {
          const char *comma = strchr(ep, ',');
          size_t el = comma != NULL ? (size_t)(comma - ep) : strlen(ep);
          char pat[64];
          if (el >= sizeof(pat)) {
            el = sizeof(pat) - 1;
          }
          memcpy(pat, ep, el);
          pat[el] = '\0';
          if (strcmp(pat, "*") == 0) {
            all = YES;
          } else if ([types count] < 64) {
            NSString *ext = wm_str(pat);
            if (ext != nil) {
              [types addObject:ext];
            }
          }
          ep = comma != NULL ? comma + 1 : ep + el;
        }
      }
      pos = bar != NULL ? bar + 1 : pos + glen;
    }
    if (all || [types count] == 0) {
      [p setAllowedFileTypes:nil];
    } else {
      [p setAllowedFileTypes:types];
    }
  }
}

// folder 可以是 file:// URI 或本地路径（与 GTK 支同口径）。
void wm_file_dialog_set_folder(int64_t id, const char *folder) {
  @autoreleasepool {
    NSSavePanel *p = wm_dlg_of(id);
    if (p == nil || folder == NULL) {
      return;
    }
    const char *path = folder;
    if (strncmp(path, "file://", 7) == 0) {
      path += 7;
    }
    NSString *s = wm_str(path);
    if (s != nil) {
      [p setDirectoryURL:[NSURL fileURLWithPath:s]];
    }
  }
}

void wm_file_dialog_set_filename(int64_t id, const char *filename) {
  @autoreleasepool {
    NSSavePanel *p = wm_dlg_of(id);
    if (p == nil || filename == NULL) {
      return;
    }
    NSString *s = wm_str(filename);
    if (s != nil) {
      [p setNameFieldStringValue:s];
    }
  }
}

// 模态运行。parent 是 win 的窗口 id——macOS 的应用级模态面板不挂父窗
// （挂窗要走异步 beginSheet，与本栈「一次调用拿到结果」的契约不合），
// 这里按应用级模态跑，parent 只用于把那一侧的窗先带到前台。
int32_t wm_file_dialog_run_for_window(int64_t id, int64_t parent_id) {
  @autoreleasepool {
    NSSavePanel *p = wm_dlg_of(id);
    if (p == nil) {
      return 0;
    }
    WMState *par = wm_state_alive(parent_id);
    if (par != nil && par.win != nil) {
      [NSApp activateIgnoringOtherApps:YES];
      [par.win makeKeyWindow];
    }
    NSInteger r = [p runModal];
    if ((int64_t)(id - 1) >= 0 && id <= WM_DLG_MAX) {
      wm_dlg_accepted[(int)id - 1] = (r == NSModalResponseOK) ? 1 : 0;
    }
    return r == NSModalResponseOK ? 1 : 0;
  }
}

// 选中路径（file:// 已剥；未确认/无结果给空串；多选取首个，与 GTK 支同口径）
void *wm_file_dialog_get_result(int64_t id) {
  @autoreleasepool {
    NSSavePanel *p = wm_dlg_of(id);
    if (p == nil || id < 1 || id > WM_DLG_MAX || !wm_dlg_accepted[(int)id - 1]) {
      return wm_bytes(NULL);
    }
    // URLs 只在 NSOpenPanel 上声明（多选），保存面板退回单值 URL
    NSURL *url = nil;
    if (wm_dlg_is_open[(int)id - 1]) {
      url = [[(NSOpenPanel *)p URLs] firstObject];
    }
    if (url == nil) {
      url = [p URL];
    }
    if (url == nil) {
      return wm_bytes(NULL);
    }
    return wm_bytes([[url path] UTF8String]);
  }
}

void wm_file_dialog_destroy(int64_t id) { wm_dlg_free(id); }

// ---- 全局快捷键（Carbon RegisterEventHotKey）----------------------------
//
// macOS 没有 Win32 的 RegisterHotKey：全局热键的现役公开入口仍是 Carbon 那三个
// 函数（libyue/Chromium 同一条路），事件经 Carbon 事件管理器进 Cocoa 的 run
// loop，所以照旧走「注册 + 泵里抽」，不蹦床回 MoonBit。
//
// 一条必须写出来的平台差异：Carbon 热键认的是 **kVK_*（硬件键位）**，US 布局下
// 与字母/数字一一对应，非 US 布局（Dvorak、法语等）同一物理键的字符不同——这是
// Carbon 自身的语义，不做布局层换算。表外的 vk 返回 0（注册失败），由门面降级。
#import <Carbon/Carbon.h>

#define WM_HOTKEY_MAX 32

typedef struct {
  EventHotKeyRef ref;
  int used;
  int id;
} WmHotkey;

static WmHotkey wm_hotkeys[WM_HOTKEY_MAX];
static int wm_hotkey_fired[WM_HOTKEY_MAX];
static int wm_hotkey_fired_head = 0;
static int wm_hotkey_fired_count = 0;
static EventHandlerRef wm_hotkey_handler = NULL;

// Win32 vk → kVK_*（`Events.h` 的硬件键位值，ANSI 名按 US 布局标注）。
// 未知给 -1（0 是 kVK_ANSI_A，不能当「没查到」用）。
static int wm_vk_to_mac_keycode(int vk) {
  switch (vk) {
    // 字母（kVK 的编号顺序是物理键位顺序，不是字母表顺序）
    case 0x41: return 0x00;  // A
    case 0x42: return 0x0B;  // B
    case 0x43: return 0x08;  // C
    case 0x44: return 0x02;  // D
    case 0x45: return 0x0E;  // E
    case 0x46: return 0x03;  // F
    case 0x47: return 0x05;  // G
    case 0x48: return 0x04;  // H
    case 0x49: return 0x22;  // I
    case 0x4A: return 0x26;  // J
    case 0x4B: return 0x28;  // K
    case 0x4C: return 0x25;  // L
    case 0x4D: return 0x2E;  // M
    case 0x4E: return 0x2D;  // N
    case 0x4F: return 0x1F;  // O
    case 0x50: return 0x23;  // P
    case 0x51: return 0x0C;  // Q
    case 0x52: return 0x0F;  // R
    case 0x53: return 0x01;  // S
    case 0x54: return 0x11;  // T
    case 0x55: return 0x20;  // U
    case 0x56: return 0x09;  // V
    case 0x57: return 0x0D;  // W
    case 0x58: return 0x07;  // X
    case 0x59: return 0x10;  // Y
    case 0x5A: return 0x06;  // Z
    // 数字
    case 0x30: return 0x1D; // 0
    case 0x31: return 0x12; // 1
    case 0x32: return 0x13;
    case 0x33: return 0x14;
    case 0x34: return 0x15;
    case 0x35: return 0x17;
    case 0x36: return 0x16;
    case 0x37: return 0x1A;
    case 0x38: return 0x1C;
    case 0x39: return 0x19;
    // 编辑与导航
    case 0x08: return 0x33; // Backspace（kVK_Delete）
    case 0x09: return 0x30; // Tab
    case 0x0D: return 0x24; // Return
    case 0x1B: return 0x35; // Escape
    case 0x20: return 0x31; // Space
    case 0x21: return 0x74; // PageUp
    case 0x22: return 0x79; // PageDown
    case 0x23: return 0x77; // End
    case 0x24: return 0x73; // Home
    case 0x25: return 0x7B; // Left
    case 0x26: return 0x7E; // Up
    case 0x27: return 0x7C; // Right
    case 0x28: return 0x7D; // Down
    case 0x2E: return 0x75; // Delete（前向删除）
    // 功能键
    case 0x70: return 0x7A; // F1
    case 0x71: return 0x78;
    case 0x72: return 0x63;
    case 0x73: return 0x76;
    case 0x74: return 0x60;
    case 0x75: return 0x61;
    case 0x76: return 0x62;
    case 0x77: return 0x64;
    case 0x78: return 0x65;
    case 0x79: return 0x6D;
    case 0x7A: return 0x67;
    case 0x7B: return 0x6F; // F12
    // US 布局标点（OEM 键）
    case 0xBC: return 0x2B; // ,
    case 0xBE: return 0x2F; // .
    case 0xBF: return 0x2C; // /
    case 0xBA: return 0x29; // ;
    case 0xDE: return 0x27; // '
    case 0xDB: return 0x21; // [
    case 0xDD: return 0x1E; // ]
    case 0xDC: return 0x2A; // 反斜杠键
    case 0xBD: return 0x1B; // -
    case 0xBB: return 0x18; // =
    case 0xC0: return 0x32; // `
    default: return -1;
  }
}

static void wm_hotkey_push(int id);
static OSStatus wm_hotkey_dispatch(EventHandlerCallRef next_handler,
                                   EventRef event, void *user_data);

static int wm_hotkey_ensure(void) {
  if (wm_hotkey_handler != NULL) {
    return 1;
  }
  EventTypeSpec spec;
  spec.eventClass = kEventClassKeyboard;
  spec.eventKind = kEventHotKeyPressed;
  OSStatus st = InstallApplicationEventHandler(
      NewEventHandlerUPP(wm_hotkey_dispatch), 1, &spec, NULL,
      &wm_hotkey_handler);
  return st == noErr ? 1 : 0;
}

// 门面探测（与 GTK 的 X11/Wayland 分档同口径）：Carbon 的注册器装得上就
// 支持——macOS 上没有「会话不支持」的档，装不上只有异常形态。
int wm_hotkey_supported(void) { return wm_hotkey_ensure(); }

static OSStatus wm_hotkey_dispatch(EventHandlerCallRef next_handler,
                                   EventRef event, void *user_data) {
  (void)next_handler;
  (void)user_data;
  EventHotKeyID hkid;
  OSStatus st = GetEventParameter(event, kEventParamDirectObject,
                                  typeEventHotKeyID, NULL, sizeof(hkid), NULL,
                                  &hkid);
  if (st == noErr) {
    wm_hotkey_push((int)hkid.id);
  }
  return noErr;
}

static void wm_hotkey_push(int id) {
  if (wm_hotkey_fired_count >= WM_HOTKEY_MAX) {
    return;
  }
  wm_hotkey_fired[(wm_hotkey_fired_head + wm_hotkey_fired_count) %
                  WM_HOTKEY_MAX] = id;
  wm_hotkey_fired_count++;
}

int wm_hotkey_register(int mods, int vk, int keysym) {
  if (!wm_hotkey_ensure()) {
    return 0;
  }
  (void)keysym; // X11 专用两套码之一：Carbon 按 vk 查 kVK_* 硬件键位表
  int code = wm_vk_to_mac_keycode(vk);
  if (code < 0) {
    return 0;
  }
  int slot = -1;
  for (int i = 1; i < WM_HOTKEY_MAX; i++) {
    if (!wm_hotkeys[i].used) {
      slot = i;
      break;
    }
  }
  if (slot < 0) {
    return 0;
  }
  // 修饰位：1 shift / 2 ctrl / 4 alt / 8 meta（mac 的 meta 就是 Command）
  UInt32 cm = 0;
  if (mods & 1) {
    cm |= shiftKey;
  }
  if (mods & 2) {
    cm |= controlKey;
  }
  if (mods & 4) {
    cm |= optionKey;
  }
  if (mods & 8) {
    cm |= cmdKey;
  }
  EventHotKeyID hkid;
  hkid.signature = FOUR_CHAR_CODE('mbtg');
  hkid.id = (UInt32)slot;
  EventHotKeyRef ref = NULL;
  OSStatus st = RegisterEventHotKey((UInt32)code, cm, hkid,
                                    GetApplicationEventTarget(), 0, &ref);
  if (st != noErr || ref == NULL) {
    return 0;
  }
  wm_hotkeys[slot].ref = ref;
  wm_hotkeys[slot].used = 1;
  wm_hotkeys[slot].id = slot;
  return slot;
}

void wm_hotkey_unregister(int hk_id) {
  if (hk_id <= 0 || hk_id >= WM_HOTKEY_MAX || !wm_hotkeys[hk_id].used) {
    return;
  }
  if (wm_hotkeys[hk_id].ref != NULL) {
    UnregisterEventHotKey(wm_hotkeys[hk_id].ref);
  }
  wm_hotkeys[hk_id].ref = NULL;
  wm_hotkeys[hk_id].used = 0;
  wm_hotkeys[hk_id].id = 0;
}

int wm_hotkey_poll(void) {
  if (wm_hotkey_fired_count <= 0) {
    return 0;
  }
  int id = wm_hotkey_fired[wm_hotkey_fired_head];
  wm_hotkey_fired_head = (wm_hotkey_fired_head + 1) % WM_HOTKEY_MAX;
  wm_hotkey_fired_count--;
  return id;
}

// ---- 图标表（NSImage）----------------------------------------------------

static NSImage *wm_icons[WM_MAX_ICONS];

static void wm_free_buf(void *info, const void *data, size_t size) {
  (void)info;
  (void)size;
  free((void *)data);
}

static int wm_icon_put(NSImage *img) {
  if (img == nil) {
    return 0;
  }
  for (int i = 1; i < WM_MAX_ICONS; i++) {
    if (wm_icons[i] == nil) {
      wm_icons[i] = img;
      return i;
    }
  }
  return 0;
}

static NSImage *wm_icon_of(int slot) {
  if (slot <= 0 || slot >= WM_MAX_ICONS) {
    return nil;
  }
  return wm_icons[slot];
}

// 状态栏档位的图标副本：NSStatusItem 按 NSImage 的**点尺寸**直贴，32px 原图就是
// 32pt，会顶出约 22pt 的菜单栏（真机表现为托盘图标大得离谱）。这里按菜单栏厚度
// 缩一档再返回一份副本，图标表里的原件不动（同一份像素还要给窗口图标用）。
static NSImage *wm_status_icon(int icon_slot) {
  NSImage *src = wm_icon_of(icon_slot);
  if (src == nil) {
    return nil;
  }
  NSSize sz = [src size];
  if (sz.width < 1.0 || sz.height < 1.0) {
    return src;
  }
  CGFloat th = [[NSStatusBar systemStatusBar] thickness];
  CGFloat side = (th >= 1.0 ? th : 22.0) - 6.0;
  CGFloat k = side / (sz.width > sz.height ? sz.width : sz.height);
  NSImage *out = [src copyWithZone:nil];
  [out setSize:NSMakeSize(sz.width * k, sz.height * k)];
  return out;
}

// BGRA 预乘像素（本栈 Bitmap 口径）→ NSImage：与 Win32 支的
// CreateIconIndirect 同一份像素，逐字节直拷。
int wm_icon_from_bgra(const unsigned char *px, int w, int h) {
  @autoreleasepool {
    if (px == NULL || w < 1 || h < 1) {
      return 0;
    }
    size_t len = (size_t)w * (size_t)h * 4u;
    void *copy = malloc(len);
    if (copy == NULL) {
      return 0;
    }
    memcpy(copy, px, len);
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGDataProviderRef dp = CGDataProviderCreateWithData(NULL, copy, len, wm_free_buf);
    if (dp == NULL) {
      free(copy);
      if (cs != NULL) {
        CGColorSpaceRelease(cs);
      }
      return 0;
    }
    CGImageRef img = CGImageCreate(
        w, h, 8, 32, (size_t)w * 4u, cs,
        (CGBitmapInfo)(kCGImageAlphaPremultipliedFirst |
                       kCGBitmapByteOrder32Little),
        dp, NULL, kCGInterpolationNone, kCGRenderingIntentDefault);
    NSImage *out = nil;
    if (img != NULL) {
      out = [[NSImage alloc] initWithCGImage:img size:NSMakeSize(w, h)];
      CGImageRelease(img);
    }
    CGDataProviderRelease(dp); // 触发 wm_free_buf，copy 在这里归还
    if (cs != NULL) {
      CGColorSpaceRelease(cs);
    }
    return wm_icon_put(out);
  }
}

int wm_icon_from_png(const unsigned char *data, int len) {
  @autoreleasepool {
    if (data == NULL || len < 1) {
      return 0;
    }
    NSData *d = [NSData dataWithBytes:(const void *)data length:(size_t)len];
    if (d == nil) {
      return 0;
    }
    return wm_icon_put([[NSImage alloc] initWithData:d]);
  }
}

int wm_icon_load_file(const char *path, int size) {
  @autoreleasepool {
    NSString *p = wm_str(path);
    if (p == nil) {
      return 0;
    }
    NSImage *img = [[NSImage alloc] initWithContentsOfFile:p];
    if (img == nil) {
      return 0;
    }
    if (size > 0) {
      [img setSize:NSMakeSize(size, size)];
    }
    return wm_icon_put(img);
  }
}

void wm_icon_free(int slot) {
  if (slot > 0 && slot < WM_MAX_ICONS) {
    wm_icons[slot] = nil;
  }
}

int wm_icon_alive(void) {
  int n = 0;
  for (int i = 1; i < WM_MAX_ICONS; i++) {
    if (wm_icons[i] != nil) {
      n++;
    }
  }
  return n;
}

/* 建图层档位探针：mac 为真实现，回 1。 */
int wm_icon_backend(void) { return 1; }

void *wm_icon_handle(int slot) {
  return (__bridge void *)wm_icon_of(slot);
}

// which：0 大图标 / 1 小图标 / 2 两者。macOS 只有应用图标一档（Dock 与
// 窗口代理图标同源），三档都落到 applicationIconImage。
void wm_set_icon(int64_t wid, int icon_slot, int which) {
  @autoreleasepool {
    (void)wid;
    (void)which;
    NSImage *img = wm_icon_of(icon_slot);
    if (img == nil) {
      return;
    }
    [NSApp setApplicationIconImage:img];
  }
}

// ---- 原生菜单（NSMenu）---------------------------------------------------
//
// macOS 的菜单条属于 App 不属于窗口：wm_menu_apply 落到 setMainMenu:，多窗
// 共用一份（后挂的赢）。命令一律回本层队列由 MoonBit 按 native_id 派发，
// 不用原生 role——这样三平台的菜单行为是同一条链（与 Win32 支同口径）。

static NSMenu *wm_menus[WM_MAX_MENUS];
static int wm_menu_cmd_next = WM_MENU_CMD_BASE;
static int wm_menu_fired[64];
static int wm_menu_fired_head = 0;
static int wm_menu_fired_count = 0;

static void wm_menu_push(int cmd);

@interface WMMenuTarget : NSObject
- (void)wmMenuItemFired:(NSMenuItem *)sender;
@end

static WMMenuTarget *wm_menu_target = nil;

@implementation WMMenuTarget
- (void)wmMenuItemFired:(NSMenuItem *)sender {
  // NSMenuItem 没有 tag：命令 id 放 representedObject
  id obj = [sender representedObject];
  if ([obj isKindOfClass:[NSNumber class]]) {
    int cmd = (int)[(NSNumber *)obj integerValue];
    if (cmd >= WM_MENU_CMD_BASE && cmd < WM_MENU_CMD_BASE + WM_MENU_CMD_MAX) {
      wm_menu_push(cmd);
    }
  }
}
@end

static void wm_menu_push(int cmd) {
  if (wm_menu_fired_count >= 64) {
    return;
  }
  wm_menu_fired[(wm_menu_fired_head + wm_menu_fired_count) % 64] = cmd;
  wm_menu_fired_count++;
}

static int wm_menu_slot_put(NSMenu *m) {
  if (m == nil) {
    return 0;
  }
  for (int i = 1; i < WM_MAX_MENUS; i++) {
    if (wm_menus[i] == nil) {
      wm_menus[i] = m;
      return i;
    }
  }
  return 0;
}

// 加速键串（"CmdOrCtrl+Shift+Z" 那套语法）→ keyEquivalent + 修饰位。
// 功能键（F1..F12）在本栈的菜单里不给原生快捷键：AppKit 的 function-key
// 快捷键要配额外的 keyEquivalentModifierMask 语义，跨布局不可靠，交给
// MoonBit 侧的按键派发。
static void wm_apply_accel(NSMenuItem *item, const char *acc) {
  if (item == nil || acc == NULL || acc[0] == '\0') {
    return;
  }
  NSString *s = wm_str(acc);
  if (s == nil) {
    return;
  }
  NSUInteger mask = 0;
  unichar key = 0;
  for (NSString *part in [s componentsSeparatedByString:@"+"]) {
    NSString *t = [part stringByTrimmingCharactersInSet:
                      [NSCharacterSet whitespaceCharacterSet]];
    NSString *low = [t lowercaseString];
    if ([low isEqualToString:@"ctrl"] || [low isEqualToString:@"control"]) {
      mask |= NSEventModifierFlagControl;
    } else if ([low isEqualToString:@"shift"]) {
      mask |= NSEventModifierFlagShift;
    } else if ([low isEqualToString:@"alt"] || [low isEqualToString:@"option"] ||
               [low isEqualToString:@"opt"]) {
      mask |= NSEventModifierFlagOption;
    } else if ([low isEqualToString:@"cmd"] || [low isEqualToString:@"command"] ||
               [low isEqualToString:@"super"] || [low isEqualToString:@"win"] ||
               [low isEqualToString:@"meta"] ||
               [low isEqualToString:@"cmdorctrl"] ||
               [low isEqualToString:@"cmdorctl"] ||
               [low isEqualToString:@"commandorcontrol"]) {
      // mac 的主修饰是 Command（win/hotkey.mbt 的 is_mac 口径）
      mask |= NSEventModifierFlagCommand;
    } else if ([t length] == 1u) {
      key = [t characterAtIndex:0u];
    }
  }
  if (key == 0u) {
    return;
  }
  NSString *ks = [[NSString stringWithFormat:@"%C", key] lowercaseString];
  [item setKeyEquivalent:ks];
  [item setKeyEquivalentModifierMask:mask];
}

int wm_menu_bar_new(void) {
  @autoreleasepool {
    if (wm_menu_target == nil) {
      wm_menu_target = [[WMMenuTarget alloc] init];
    }
    return wm_menu_slot_put([[NSMenu alloc] initWithTitle:@""]);
  }
}

int wm_menu_popup_new(void) {
  @autoreleasepool {
    if (wm_menu_target == nil) {
      wm_menu_target = [[WMMenuTarget alloc] init];
    }
    return wm_menu_slot_put([[NSMenu alloc] initWithTitle:@""]);
  }
}

int wm_menu_new_sub(int parent, const char *title) {
  @autoreleasepool {
    if (parent <= 0 || parent >= WM_MAX_MENUS || wm_menus[parent] == nil) {
      return 0;
    }
    NSString *t = wm_str(title) ?: @"";
    NSMenu *sub = [[NSMenu alloc] initWithTitle:t];
    NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:t
                                                 action:nil
                                          keyEquivalent:@""];
    [item setSubmenu:sub];
    [wm_menus[parent] addItem:item];
    return wm_menu_slot_put(sub);
  }
}

// kind：0 command / 1 check / 2 radio / 3 separator。role 在 mac 侧不映射成
// 原生动作（见本节头），只由 MoonBit 的默认标签/加速键表达。
int wm_menu_add_item(int parent, const char *label, int kind, int role,
                     const char *acc, int checked) {
  @autoreleasepool {
    (void)role;
    if (parent <= 0 || parent >= WM_MAX_MENUS || wm_menus[parent] == nil) {
      return 0;
    }
    if (kind == 3) {
      [wm_menus[parent] addItem:[NSMenuItem separatorItem]];
      return 0;
    }
    int cmd = wm_menu_cmd_next;
    NSString *t = wm_str(label) ?: @"";
    NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:t
                                                 action:@selector(wmMenuItemFired:)
                                          keyEquivalent:@""];
    [item setTarget:wm_menu_target];
    [item setRepresentedObject:@(cmd)];
    if (kind == 1 || kind == 2) {
      [item setState:checked ? NSControlStateValueOn : NSControlStateValueOff];
    }
    [item setEnabled:YES];
    wm_apply_accel(item, acc);
    if ([[wm_menus[parent] itemArray] count] >= 4096) {
      return 0; // 与 Win32 支同一条「挂载失败不吃 id」的口径
    }
    [wm_menus[parent] addItem:item];
    wm_menu_cmd_next = cmd + 1;
    if (wm_menu_cmd_next >= WM_MENU_CMD_BASE + WM_MENU_CMD_MAX) {
      wm_menu_cmd_next = WM_MENU_CMD_BASE;
    }
    return cmd;
  }
}

void wm_menu_apply(int64_t wid, int bar) {
  @autoreleasepool {
    (void)wid; // 菜单属于 App：窗口 id 在此不参与
    NSMenu *m = (bar > 0 && bar < WM_MAX_MENUS) ? wm_menus[bar] : nil;
    [NSApp setMainMenu:m];
  }
}

int wm_menu_poll(void) {
  if (wm_menu_fired_count <= 0) {
    return 0;
  }
  int cmd = wm_menu_fired[wm_menu_fired_head];
  wm_menu_fired_head = (wm_menu_fired_head + 1) % 64;
  wm_menu_fired_count--;
  return cmd;
}

// ---- 托盘（NSStatusItem）-------------------------------------------------
//
// Windows 的托盘是「隐藏消息窗 + Shell_NotifyIcon」，macOS 是状态栏项：
// 点击经 NSStatusBarButton 的 action 进本层队列（0 左 / 1 右），右键菜单不在
// 按钮上常驻——`wm_tray_set_menu` 只登记句柄，弹出由宿主调 `wm_tray_popup`
// （与 Win32 支同一条派发链，选中项照样进菜单队列）。

static NSStatusItem *wm_tray_items[WM_MAX_TRAYS];
static NSMenu *wm_tray_menus[WM_MAX_TRAYS];
static int wm_tray_kind[WM_MAX_TRAYS];
static char wm_tray_tips[WM_MAX_TRAYS][128];
static int wm_tray_events[WM_TRAY_EV_MAX];
static int wm_tray_ev_head = 0;
static int wm_tray_ev_count = 0;

@interface WMTrayTarget : NSObject
- (void)wmTrayClicked:(NSView *)sender;
@end

static WMTrayTarget *wm_tray_target = nil;

static void wm_tray_push(int slot, int kind) {
  if (wm_tray_ev_count >= WM_TRAY_EV_MAX) {
    wm_tray_ev_head = (wm_tray_ev_head + 1) % WM_TRAY_EV_MAX;
    wm_tray_ev_count--;
  }
  wm_tray_events[(wm_tray_ev_head + wm_tray_ev_count) % WM_TRAY_EV_MAX] =
      slot * 4 + kind;
  wm_tray_ev_count++;
}

@implementation WMTrayTarget
- (void)wmTrayClicked:(NSView *)sender {
  for (int i = 1; i < WM_MAX_TRAYS; i++) {
    if (wm_tray_items[i] != nil && [wm_tray_items[i] button] == sender) {
      if (wm_tray_kind[i] != 0) {
        return; // 通知槽不收点击（与 Win32 支同语义）
      }
      NSEvent *ev = [NSApp currentEvent];
      int kind = ([ev type] == NSEventTypeRightMouseUp ||
                  [ev type] == NSEventTypeRightMouseDown)
                     ? 1
                     : 0;
      wm_tray_push(i, kind);
      return;
    }
  }
}
@end

int wm_tray_supported(void) {
  @autoreleasepool {
    if ([NSStatusBar systemStatusBar] == nil) {
      return 0;
    }
    if (wm_tray_target == nil) {
      wm_tray_target = [[WMTrayTarget alloc] init];
    }
    return wm_tray_target != nil ? 1 : 0;
  }
}

// 内部：分配槽并落到状态栏。kind 0 托盘图标 / 1 通知槽（mac 的通知另走
// UNUserNotificationCenter，本函数只服务 kind 0）。
static int wm_tray_alloc(int kind, int icon_slot, const char *tip) {
  if (!wm_tray_supported()) {
    return 0;
  }
  if (kind != 0) {
    return 0;
  }
  int slot = -1;
  for (int i = 1; i < WM_MAX_TRAYS; i++) {
    if (wm_tray_items[i] == nil) {
      slot = i;
      break;
    }
  }
  if (slot < 0) {
    return 0;
  }
  NSStatusItem *item = [[NSStatusBar systemStatusBar]
      statusItemWithLength:NSVariableStatusItemLength];
  if (item == nil) {
    return 0;
  }
  [item setHighlightMode:YES];
  NSStatusBarButton *btn = [item button];
  if (btn == nil) {
    [[NSStatusBar systemStatusBar] removeStatusItem:item];
    return 0;
  }
  [btn setImage:wm_status_icon(icon_slot)];
  [btn setImagePosition:NSImageOnly];
  [btn setTitle:@""];
  NSString *tipstr = wm_str(tip);
  if (tipstr != nil) {
    [btn setToolTip:tipstr];
  }
  [btn setTarget:wm_tray_target];
  [btn setAction:@selector(wmTrayClicked:)];
  // 触发掩码：默认只在左键抬起时发动作，右键那条永远收不到（真机：托盘「挂
  // 菜单」之后右键弹不出菜单）。AppKit 这一口叫 `sendActionOn:`——NSCell 与
  // NSControl 都有（传掩码、返回旧掩码；NSStatusItem 上那份 10.14 起标注
  // deprecated 并指名改用 button 的同名口），**没有 `setSendActionOn:` 这个
  // setter**：先前按 KVC 猜的名字过 respondsToSelector: 恒假，等于从来没设过。
  if ([btn respondsToSelector:@selector(sendActionOn:)]) {
    [btn sendActionOn:(NSEventMask)(NSEventMaskLeftMouseUp |
                                    NSEventMaskRightMouseUp)];
  }
  wm_clamp_cap(wm_tray_tips[slot], 128, tip != NULL ? tip : "");
  wm_tray_items[slot] = item;
  wm_tray_menus[slot] = nil;
  wm_tray_kind[slot] = kind;
  return slot;
}

int wm_tray_new(int icon_slot, const char *tip) {
  @autoreleasepool {
    return wm_tray_alloc(0, icon_slot, tip);
  }
}

void wm_tray_set_tooltip(int slot, const char *tip) {
  @autoreleasepool {
    if (slot <= 0 || slot >= WM_MAX_TRAYS || wm_tray_items[slot] == nil) {
      return;
    }
    NSString *s = wm_str(tip);
    if (s == nil) {
      return;
    }
    [[wm_tray_items[slot] button] setToolTip:s];
    wm_clamp_cap(wm_tray_tips[slot], 128, tip);
  }
}

void wm_tray_set_icon(int slot, int icon_slot) {
  if (slot <= 0 || slot >= WM_MAX_TRAYS || wm_tray_items[slot] == nil) {
    return;
  }
  [[wm_tray_items[slot] button] setImage:wm_status_icon(icon_slot)];
}

// 换图标并标成模板图：系统只用 alpha 蒙版按菜单栏明暗自动着色（浅栏黑 /
// 深栏白），源图颜色被忽略——库内置单色剪影走这条（QQ/微信同款机制）；
// 显式彩色位图仍走 wm_tray_set_icon 保持原样。setTemplate 只设在这份
// 菜单栏尺寸副本上，图标表里的原件不动（还要给窗口图标复用）。
void wm_tray_set_icon_template(int slot, int icon_slot) {
  if (slot <= 0 || slot >= WM_MAX_TRAYS || wm_tray_items[slot] == nil) {
    return;
  }
  NSImage *img = wm_status_icon(icon_slot);
  if (img != nil) {
    [img setTemplate:YES];
  }
  [[wm_tray_items[slot] button] setImage:img];
}

void wm_tray_set_menu(int slot, int menu_handle) {
  if (slot <= 0 || slot >= WM_MAX_TRAYS || wm_tray_items[slot] == nil) {
    return;
  }
  wm_tray_menus[slot] =
      (menu_handle > 0 && menu_handle < WM_MAX_MENUS) ? wm_menus[menu_handle]
                                                      : nil;
}

// 在状态栏项处弹出登记的菜单。AppKit 的菜单在自己的事件循环里跑完，
// 选中项的 action 已经把命令压进菜单队列，这里只报「弹没弹起来」。
int wm_tray_popup(int slot) {
  @autoreleasepool {
    if (slot <= 0 || slot >= WM_MAX_TRAYS || wm_tray_items[slot] == nil) {
      return 0;
    }
    NSMenu *m = wm_tray_menus[slot];
    if (m == nil) {
      return 0;
    }
    NSStatusBarButton *btn = [wm_tray_items[slot] button];
    if (btn == nil) {
      return 0;
    }
    BOOL ok = [m popUpMenuPositioningItem:nil
                               atLocation:NSMakePoint(0, btn.bounds.size.height)
                                   inView:btn];
    return ok ? 1 : 0;
  }
}

void wm_tray_remove(int slot) {
  @autoreleasepool {
    if (slot <= 0 || slot >= WM_MAX_TRAYS || wm_tray_items[slot] == nil) {
      return;
    }
    NSStatusItem *item = wm_tray_items[slot];
    [[item button] setTarget:nil];
    [[item button] setAction:nil];
    [[NSStatusBar systemStatusBar] removeStatusItem:item];
    wm_tray_items[slot] = nil;
    wm_tray_menus[slot] = nil;
    wm_tray_kind[slot] = 0;
    wm_tray_tips[slot][0] = '\0';
  }
}

int wm_tray_poll(int32_t *out_slot, int32_t *out_kind) {
  if (wm_tray_ev_count <= 0) {
    return 0;
  }
  int ev = wm_tray_events[wm_tray_ev_head];
  wm_tray_ev_head = (wm_tray_ev_head + 1) % WM_TRAY_EV_MAX;
  wm_tray_ev_count--;
  if (out_slot != NULL) {
    *out_slot = ev / 4;
  }
  if (out_kind != NULL) {
    *out_kind = ev % 4;
  }
  return 1;
}

int wm_tray_count(void) {
  int n = 0;
  for (int i = 1; i < WM_MAX_TRAYS; i++) {
    if (wm_tray_items[i] != nil && wm_tray_kind[i] == 0) {
      n++;
    }
  }
  return n;
}

int wm_tray_tooltip(int slot, char *out, int cap) {
  if (slot <= 0 || slot >= WM_MAX_TRAYS || wm_tray_items[slot] == nil) {
    return wm_clamp_cap(out, cap, "");
  }
  return wm_clamp_cap(out, cap, wm_tray_tips[slot]);
}

// ---- 桌面通知（UNUserNotificationCenter）---------------------------------
//
// mac 通知正路：UNUserNotificationCenter（macOS 10.14 起、26.x 上唯一还会
// 弹横幅的一档）。老 NSUserNotification 在新系统被降级成「只进中心不弹条」，
// shouldPresent 也救不回来（实测）。三条前提：
// ① 进程必须跑在 .app bundle 里（裸二进制连 currentNotificationCenter 都
//    直接 abort——探针回证；打包口 scripts/make_app.sh）；
// ② 首次使用要请求授权（alert|sound），系统在首次发送前给授权框；
// ③ 前台呈现走 delegate 的 willPresent 显式给 Banner|List。
// 槽标识稳定为 native-gui-<slot>：同 identifier 再 post 即覆盖（update 语义），
// close 按 identifier 摘已投递与待投递。标题读数走本层缓存。
static NSString *wm_un_titles[WM_MAX_TRAYS]; // 槽在用标记（非 nil）+ 标题缓存
static NSMutableArray *wm_un_pend = nil; // 授权落定前的排队 content（slot/kind/content）
static BOOL wm_un_auth_done = NO;        // 授权已有裁决（含设置里的历史遗留）
static BOOL wm_un_auth_ok = NO;          // 裁决为 granted

static BOOL wm_un_bundled(void) {
  return [[NSBundle mainBundle] bundleIdentifier] != nil;
}

static NSString *wm_un_ident(int slot) {
  return [[NSString alloc] initWithFormat:@"native-gui-%d", slot];
}

static int wm_un_deliver(int slot, UNMutableNotificationContent *c);

// 把排队的补投掉。只在主线程、授权 granted 后被调。
static void wm_un_flush(void) {
  if (!wm_un_auth_ok || wm_un_pend == nil) {
    return;
  }
  for (NSDictionary *p in wm_un_pend) {
    wm_un_deliver([p[@"slot"] intValue], p[@"content"]);
  }
  [wm_un_pend removeAllObjects];
}

static void wm_un_ensure(void) {
  static BOOL asked = NO;
  if (asked) {
    return;
  }
  asked = YES;
  UNUserNotificationCenter *nc = [UNUserNotificationCenter currentNotificationCenter];
  [nc setDelegate:wm_app_delegate];
  // 先读授权现状：设置里早已允许/拒绝的直接定案，只有没问过（notDetermined）
  // 才弹系统授权框。回调线程不保证是主线程，队列与投递统一回主线程做。
  [nc getNotificationSettingsWithCompletionHandler:^(UNNotificationSettings *s) {
    UNAuthorizationStatus st = s.authorizationStatus;
    dispatch_async(dispatch_get_main_queue(), ^{
      if (st == UNAuthorizationStatusAuthorized ||
          st == UNAuthorizationStatusProvisional) {
        // 老授权（alert|sound 时代给的）缺时间敏感档，provisional 本身就是
        // 静默档（只进中心不弹条）——都补一次全选项请求：已决定的选项不重
        // 弹框，系统只补缺的那一档
        if (st == UNAuthorizationStatusAuthorized &&
            s.timeSensitiveSetting == UNNotificationSettingEnabled) {
          wm_notify_log("auth status=authorized");
          wm_un_auth_done = YES;
          wm_un_auth_ok = YES;
          wm_un_flush();
          return;
        }
        wm_notify_log("auth status=authorized, 补请求时间敏感档");
        [nc requestAuthorizationWithOptions:(UNAuthorizationOptionAlert |
                                             UNAuthorizationOptionSound |
                                             UNAuthorizationOptionTimeSensitive)
                          completionHandler:^(BOOL granted, NSError *err) {
          dispatch_async(dispatch_get_main_queue(), ^{
            wm_notify_log("auth re-grant=%d err=%s",
                          granted ? 1 : 0,
                          err.localizedDescription != nil
                              ? [err.localizedDescription UTF8String]
                              : "(nil)");
            wm_un_auth_done = YES;
            wm_un_auth_ok = granted;
            if (granted) {
              wm_un_flush();
            } else if (wm_un_pend != nil) {
              [wm_un_pend removeAllObjects];
            }
          });
        }];
        return;
      }
      if (st == UNAuthorizationStatusDenied) {
        wm_notify_log("auth status=denied —— 系统设置里本应用的通知总开关是关的");
        wm_un_auth_done = YES;
        wm_un_auth_ok = NO;
        if (wm_un_pend != nil) {
          [wm_un_pend removeAllObjects];
        }
        return;
      }
      wm_notify_log("auth status=notDetermined —— 弹系统授权框");
      [nc requestAuthorizationWithOptions:(UNAuthorizationOptionAlert |
                                           UNAuthorizationOptionSound |
                                           UNAuthorizationOptionTimeSensitive)
                        completionHandler:^(BOOL granted, NSError *err) {
        dispatch_async(dispatch_get_main_queue(), ^{
          wm_notify_log("auth granted=%d err=%s",
                        granted ? 1 : 0,
                        err.localizedDescription != nil
                            ? [err.localizedDescription UTF8String]
                            : "(nil)");
          wm_un_auth_done = YES;
          wm_un_auth_ok = granted;
          if (granted) {
            wm_un_flush();
          } else if (wm_un_pend != nil) {
            [wm_un_pend removeAllObjects];
          }
        });
      }];
    });
  }];
}

// slot>0 = 按同 identifier 覆盖（update 语义）；slot<=0 = 领新槽。返回槽号。
// 授权没落定（授权框还在屏幕上/还没问到）时先排队：未授权状态下 add 的请求
// 被系统静默收下却不投（err 也是 nil），落定后也不会补投。kind 在 mac 上不
// 分级（声音一律默认，见上），参数保留与门面/Win32 同形；urgent 定打扰档。
static int wm_un_post(int slot, const char *title, const char *text, int kind,
                      int urgent) {
  (void)kind;
  UNMutableNotificationContent *c = [UNMutableNotificationContent new];
  NSString *t = wm_str(title);
  NSString *b = wm_str(text);
  if (t != nil) {
    c.title = t;
  }
  if (b != nil) {
    c.body = b;
  }
  // 声音口径对齐 Win32（NIIF 默认有声）：门面暂无静音入口，三平台默认都响
  c.sound = [UNNotificationSound defaultSound];
  if (@available(macOS 12.0, *)) {
    // 时间敏感档决定系统是否前台直接呈现（绕开 delegate 问询——手工循环主循环下
    // delegate 派发不可靠，见下方边界注释）。urgent=0 退 Active：应用在前台忙时
    // 静默，只进通知中心；用户在系统设置关掉时间敏感授权同样是这个结果。
    c.interruptionLevel =
        urgent ? UNNotificationInterruptionLevelTimeSensitive
               : UNNotificationInterruptionLevelActive;
  }
  if (slot <= 0) {
    slot = 1;
    while (slot < WM_MAX_TRAYS && wm_un_titles[slot] != nil) {
      slot++;
    }
    if (slot >= WM_MAX_TRAYS) {
      return 0;
    }
  }
  if (!wm_un_auth_done) {
    if (wm_un_pend == nil) {
      wm_un_pend = [NSMutableArray new];
    }
    if ([wm_un_pend count] < 32) {
      [wm_un_pend addObject:@{ @"slot" : @(slot),
                               @"content" : c }];
    }
    wm_un_titles[slot] = t != nil ? t : @" ";
    return slot;
  }
  if (!wm_un_auth_ok) {
    return 0; // 已被拒：门面按失败报，不假装成功
  }
  return wm_un_deliver(slot, c);
}

static int wm_un_deliver(int slot, UNMutableNotificationContent *c) {
  NSString *ident = wm_un_ident(slot);
  double t0 = [NSDate timeIntervalSinceReferenceDate];
  UNNotificationRequest *req =
      [UNNotificationRequest requestWithIdentifier:ident content:c trigger:nil];
  [[UNUserNotificationCenter currentNotificationCenter]
      addNotificationRequest:req
       withCompletionHandler:^(NSError *err) {
         wm_notify_log("post id=%s at +%.3fs err=%s",
                       [ident UTF8String],
                       [NSDate timeIntervalSinceReferenceDate] - t0,
                       err.localizedDescription != nil
                           ? [err.localizedDescription UTF8String]
                           : "(nil)");
       }];
  wm_un_titles[slot] =
      c.title != nil && [c.title length] > 0 ? c.title : @" ";
  return slot;
}

static int wm_notify_slot_of(int slot) {
  return slot > 0 && slot < WM_MAX_TRAYS ? slot : 0;
}

int wm_notify_supported(void) {
  @autoreleasepool {
    if (!wm_un_bundled()) {
      return 0;
    }
    return [UNUserNotificationCenter currentNotificationCenter] != nil ? 1 : 0;
  }
}

int wm_notify_send(int icon_slot, const char *title, const char *text,
                   int kind, int urgent) {
  @autoreleasepool {
    (void)icon_slot; // mac 的通知不带自定义图标（content 无此入口）
    if (!wm_un_bundled()) {
      return 0;
    }
    wm_un_ensure();
    return wm_un_post(0, title, text, kind, urgent);
  }
}

int wm_notify_update(int slot, const char *title, const char *text, int kind,
                     int urgent) {
  @autoreleasepool {
    if (!wm_un_bundled()) {
      return 0;
    }
    wm_un_ensure();
    return wm_un_post(wm_notify_slot_of(slot), title, text, kind, urgent);
  }
}

void wm_notify_close(int slot) {
  @autoreleasepool {
    if (!wm_un_bundled()) {
      return;
    }
    slot = wm_notify_slot_of(slot);
    if (slot == 0) {
      return;
    }
    NSString *ident = wm_un_ident(slot);
    UNUserNotificationCenter *nc = [UNUserNotificationCenter currentNotificationCenter];
    [nc removeDeliveredNotificationsWithIdentifiers:@[ ident ]];
    [nc removePendingNotificationRequestsWithIdentifiers:@[ ident ]];
    wm_un_titles[slot] = nil;
  }
}

int wm_notify_count(void) {
  int n = 0;
  for (int i = 1; i < WM_MAX_TRAYS; i++) {
    if (wm_un_titles[i] != nil) {
      n++;
    }
  }
  return n;
}

// ---- 系统权限（macOS TCC）------------------------------------------------
//
// 授权是系统面的躲不开场景，这里先落 mac 两档首批消费者要用的：
//   kind 0 = 辅助功能（Accessibility）——窗口管理的激活/关闭要
//   kind 1 = 屏幕录制（Screen Recording）——枚举窗口标题要
// 探测走公开口（AXIsProcessTrusted / CGPreflightScreenCaptureAccess），请求
// 走系统自带引导框（AXIsProcessTrustedWithOptions 的 prompt 版弹「打开系统
// 设置」对话框、CGRequestScreenCaptureAccess 同理）——引导归系统，不替用户
// 点任何东西。状态语义只有「当前已授/未授」两态：TCC 的未请求与拒绝在公开
// API 层不可区分，应用侧语义统一按「未授→请求→引导→用户回来再探」走。

int wm_permission_probe(int kind, int32_t *ok) {
  @autoreleasepool {
    if (ok != NULL) {
      *ok = 1;
    }
    if (kind == 0) {
      return AXIsProcessTrusted() ? 1 : 0;
    }
    if (kind == 1) {
      if (@available(macOS 10.15, *)) {
        return CGPreflightScreenCaptureAccess() ? 1 : 0;
      }
      return 1; // 10.15 前没有屏幕录制权限概念
    }
    if (ok != NULL) {
      *ok = 0; // 未知 kind
    }
    return -1;
  }
}

void wm_permission_request(int kind) {
  @autoreleasepool {
    if (kind == 0) {
      NSDictionary *opts = @{
        (__bridge NSString *)kAXTrustedCheckOptionPrompt : @YES
      };
      AXIsProcessTrustedWithOptions(
          (__bridge CFDictionaryRef)opts); // 弹系统引导对话框
    } else if (kind == 1) {
      if (@available(macOS 10.15, *)) {
        CGRequestScreenCaptureAccess(); // 弹系统引导对话框
      }
    }
  }
}

// ---- 窗口管理（mac 档，sys/windowctl 的 mac 后端）--------------------------
//
// 列表走 CGWindowList（免权限；窗口标题 kCGWindowName 要屏幕录制权限，未授
// 权时标题为空——行按 Windows 桩同口径跳过，列表会显著变短，权限引导在门面
// 侧给）。行格式对齐 Windows 桩：「0x<winid>\t-1\t<title>\n」。
// 激活按归属应用（NSRunningApplication.activate，免授权）——同应用多窗只置
// 前应用，窗口级精确 Raise 要 AX，属后续增强。
// 关闭走 AX（辅助功能权限，缺失时 ok=2 让门面报语义化权限错误）：遍历归属
// 应用的 AXWindows，标题不区分大小写子串匹配，命中按 close button。
//
// ok 出参约定：1 = 成功；0 = 找不到/失败；2 = 权限缺失（辅助功能）。

static pid_t wm_win_pid_for(const char *id_or_title) {
  if (id_or_title == NULL || id_or_title[0] == '\0') {
    return 0;
  }
  CFArrayRef wins = CGWindowListCopyWindowInfo(
      kCGWindowListOptionOnScreenOnly | kCGWindowListExcludeDesktopElements,
      kCGNullWindowID);
  if (wins == NULL) {
    return 0;
  }
  pid_t found = 0;
  int by_id = id_or_title[0] == '0' &&
              (id_or_title[1] == 'x' || id_or_title[1] == 'X');
  unsigned long long wid = by_id ? strtoull(id_or_title + 2, NULL, 16) : 0;
  for (NSDictionary *w in (__bridge NSArray *)wins) {
    NSNumber *num = w[(__bridge NSString *)kCGWindowNumber];
    if (num == nil) {
      continue;
    }
    if (by_id) {
      if (num.unsignedLongLongValue == wid) {
        NSNumber *pid = w[(__bridge NSString *)kCGWindowOwnerPID];
        found = pid != nil ? pid.intValue : 0;
        break;
      }
    } else {
      NSString *name = w[(__bridge NSString *)kCGWindowName];
      if (name == nil || [name length] == 0) {
        continue;
      }
      NSString *needle = [NSString stringWithUTF8String:id_or_title];
      NSRange r = [name rangeOfString:needle
                              options:NSCaseInsensitiveSearch];
      if (r.location != NSNotFound) {
        NSNumber *pid = w[(__bridge NSString *)kCGWindowOwnerPID];
        found = pid != nil ? pid.intValue : 0;
        break;
      }
    }
  }
  CFRelease(wins);
  return found;
}

void *wm_win_list_mac(int32_t *ok) {
  @autoreleasepool {
    *ok = 0;
    CFArrayRef wins = CGWindowListCopyWindowInfo(
        kCGWindowListOptionOnScreenOnly | kCGWindowListExcludeDesktopElements,
        kCGNullWindowID);
    if (wins == NULL) {
      return moonbit_make_bytes(0, 0);
    }
    NSMutableString *blob = [NSMutableString new];
    for (NSDictionary *w in (__bridge NSArray *)wins) {
      NSNumber *num = w[(__bridge NSString *)kCGWindowNumber];
      NSString *name = w[(__bridge NSString *)kCGWindowName];
      if (num == nil || name == nil || [name length] == 0) {
        continue;
      }
      [blob appendFormat:@"0x%llx\t-1\t%@\n",
                         num.unsignedLongLongValue, name];
    }
    CFRelease(wins);
    const char *utf8 = [blob UTF8String];
    int len = (int)strlen(utf8);
    void *out = moonbit_make_bytes(len, 0);
    if (out != NULL) {
      memcpy(out, utf8, (size_t)len);
      *ok = 1;
    }
    return out;
  }
}

// ---- 夜间色温（mac 档）：全屏点击穿透暖色覆盖层 ----------------------------
//
// Night Shift 无公开控制口（CoreBrightness 私有，`com.apple.CoreBrightness`
// 域随版本漂移）——覆盖层是 f.lux 同款替代机制：每屏一扇置顶窗，跨空间常驻
// （含全屏空间）、点击穿透，暖色 alpha 按 percent 换算（0 = 最暖、100 = 中性
// 不盖）。percent 语义与门面一致：覆盖暖度 = (100 - percent)。
// level 取 CGShieldingWindowLevel：色温要盖一切（菜单/ dock / 全屏），与
// Night Shift 的实际效果对位。

static NSMutableArray *wm_tint_windows = nil;

void wm_screen_tint_apply(int32_t percent, int32_t *ok) {
  @autoreleasepool {
    *ok = 0;
    if (wm_tint_windows == nil) {
      wm_tint_windows = [NSMutableArray new];
    }
    for (NSWindow *w in wm_tint_windows) {
      [w orderOut:nil];
    }
    [wm_tint_windows removeAllObjects];
    int32_t warmth =
        100 - (percent < 0 ? 0 : percent > 100 ? 100 : percent);
    if (warmth <= 0) {
      *ok = 1; // 中性：不盖
      return;
    }
    double alpha = warmth / 100.0 * 0.22;
    for (NSScreen *screen in [NSScreen screens]) {
      NSWindow *w = [[NSWindow alloc]
          initWithContentRect:[screen frame]
                    styleMask:NSWindowStyleMaskBorderless
                      backing:NSBackingStoreBuffered
                        defer:NO];
      [w setLevel:CGShieldingWindowLevel()];
      [w setOpaque:NO];
      [w setHasShadow:NO];
      [w setBackgroundColor:
              [NSColor colorWithCalibratedRed:1.0
                                        green:0.55
                                         blue:0.0
                                        alpha:alpha]];
      [w setIgnoresMouseEvents:YES];
      [w setCollectionBehavior:NSWindowCollectionBehaviorCanJoinAllSpaces |
                               NSWindowCollectionBehaviorStationary |
                               NSWindowCollectionBehaviorFullScreenAuxiliary];
      [w orderFrontRegardless];
      [wm_tint_windows addObject:w];
    }
    *ok = 1;
  }
}

int32_t wm_win_activate_mac(const char *id_or_title, int32_t *ok) {
  @autoreleasepool {
    *ok = 0;
    pid_t pid = wm_win_pid_for(id_or_title);
    if (pid == 0) {
      return 0;
    }
    NSRunningApplication *app =
        [NSRunningApplication runningApplicationWithProcessIdentifier:pid];
    if (app == nil) {
      return 0;
    }
    if ([app activateWithOptions:NSApplicationActivateAllWindows]) {
      *ok = 1;
    }
    return 0;
  }
}

int32_t wm_win_close_mac(const char *title, int32_t *ok) {
  @autoreleasepool {
    *ok = 0;
    // 关闭要按到别的应用的关闭按钮：辅助功能权限缺失时给语义化权限错误
    NSDictionary *trustOpts = @{
      (__bridge NSString *)kAXTrustedCheckOptionPrompt : @NO
    };
    if (!AXIsProcessTrustedWithOptions(
            (__bridge CFDictionaryRef)trustOpts)) {
      *ok = 2;
      return 0;
    }
    pid_t pid = wm_win_pid_for(title);
    if (pid == 0) {
      return 0;
    }
    AXUIElementRef app = AXUIElementCreateApplication(pid);
    if (app == nil) {
      return 0;
    }
    CFArrayRef windows = NULL;
    AXUIElementCopyAttributeValue(app, kAXWindowsAttribute,
                                  (CFTypeRef *)&windows);
    int32_t done = 0;
    if (windows != NULL) {
      NSString *needle = [NSString stringWithUTF8String:title];
      for (id w in (__bridge NSArray *)windows) {
        AXUIElementRef win = (__bridge AXUIElementRef)w;
        CFTypeRef t = NULL;
        if (AXUIElementCopyAttributeValue(win, kAXTitleAttribute,
                                          &t) == kAXErrorSuccess &&
            t != NULL) {
          NSString *axTitle =
              CFBridgingRelease(t); // t 为 CFStringRef
          NSRange r = [axTitle rangeOfString:needle
                                     options:NSCaseInsensitiveSearch];
          if (r.location != NSNotFound) {
            CFTypeRef closeBtn = NULL;
            if (AXUIElementCopyAttributeValue(win, kAXCloseButtonAttribute,
                                              &closeBtn) ==
                    kAXErrorSuccess &&
                closeBtn != NULL) {
              AXError pr = AXUIElementPerformAction(
                  (AXUIElementRef)closeBtn, kAXPressAction);
              if (pr == kAXErrorSuccess) {
                done = 1;
              }
              CFRelease(closeBtn);
            }
          }
        }
        if (done) {
          break;
        }
      }
      CFRelease(windows);
    }
    CFRelease(app);
    if (done) {
      *ok = 1;
    }
    return 0;
  }
}

int wm_notify_title(int slot, char *out, int cap) {
  @autoreleasepool {
    slot = wm_notify_slot_of(slot);
    NSString *t = slot == 0 ? nil : wm_un_titles[slot];
    if (t == nil) {
      return wm_clamp_cap(out, cap, "");
    }
    return wm_clamp_cap(out, cap, [t UTF8String]);
  }
}


// ---- 任务栏进度 -----------------------------------------------------------
//
// macOS 没有任务栏按钮：dock 徽标只有一枚文本角标，画不出「进度条 + 状态色」
// 那一档语义。按跨平台门面口径给 supported = 0，让门面走 unsupported 降级，
// 不拿角标冒充进度。
int wm_taskbar_supported(void) { return 0; }
int wm_taskbar_set_progress(int64_t wid, int64_t value, int64_t total) {
  (void)wid;
  (void)value;
  (void)total;
  return 0;
}
int wm_taskbar_set_state(int64_t wid, int state) {
  (void)wid;
  (void)state;
  return 0;
}

// ---- 原生消息框（NSAlert）------------------------------------------------
//
// MoonBit 侧把「图标段 ∪ 按钮段 ∪ 默认钮段」按 Win32 的 uType 口径算好传过来
// （MoonBit 侧门面跨平台同签名），这里按段还原成 NSAlert 的按钮与图标样式，
// 返回值给回 Win32 的 ID* 编号（1 OK / 2 Cancel / 3 Abort / 4 Retry /
// 5 Ignore / 6 Yes / 7 No），门面按同一张表解释。
int wm_message_box(const char *title, const char *text, int utype) {
  @autoreleasepool {
    NSAlert *alert = [[NSAlert alloc] init];
    NSString *t = wm_str(title);
    NSString *x = wm_str(text);
    [alert setMessageText:(t != nil ? t : @"")];
    [alert setInformativeText:(x != nil ? x : @"")];
    // 按钮段 → 按 Win32 的按钮顺序建（NSAlert 的第 N 个钮对应第 N 个返回档）
    int btns = utype & 0xf;
    switch (btns) {
      case 1: // MB_OKCANCEL
        [alert addButtonWithTitle:@"OK"];
        [alert addButtonWithTitle:@"Cancel"];
        break;
      case 2: // MB_ABORTRETRYIGNORE
        [alert addButtonWithTitle:@"Abort"];
        [alert addButtonWithTitle:@"Retry"];
        [alert addButtonWithTitle:@"Ignore"];
        break;
      case 3: // MB_YESNOCANCEL
        [alert addButtonWithTitle:@"Yes"];
        [alert addButtonWithTitle:@"No"];
        [alert addButtonWithTitle:@"Cancel"];
        break;
      case 4: // MB_YESNO
        [alert addButtonWithTitle:@"Yes"];
        [alert addButtonWithTitle:@"No"];
        break;
      case 5: // MB_RETRYCANCEL
        [alert addButtonWithTitle:@"Retry"];
        [alert addButtonWithTitle:@"Cancel"];
        break;
      default: // MB_OK
        [alert addButtonWithTitle:@"OK"];
        break;
    }
    switch ((utype >> 4) & 0xf) {
      case 1: [alert setAlertStyle:NSAlertStyleCritical]; break; // MB_ICONHAND
      case 2: [alert setAlertStyle:NSAlertStyleInformational]; break; // QUESTION
      case 3: [alert setAlertStyle:NSAlertStyleWarning]; break;  // WARNING
      case 4: [alert setAlertStyle:NSAlertStyleInformational]; break; // ASTERISK
      default: break;
    }
    NSInteger r = [alert runModal];
    int index = 0; // 0 第一钮 / 1 第二钮 / 2 第三钮
    if (r == NSAlertSecondButtonReturn) {
      index = 1;
    } else if (r == NSAlertThirdButtonReturn) {
      index = 2;
    }
    // 位置 → Win32 返回值编号（IDOK 1 / IDCANCEL 2 / IDABORT 3 / IDRETRY 4 /
    // IDIGNORE 5 / IDYES 6 / IDNO 7）。默认钮位（MB_DEFBUTTON2/3/4）不映射：
    // NSAlert 的首钮就是默认钮，改顺序会破坏「返回值按段序解释」这条口径，
    // 记档在 docs/zh/adaptation.md 的 macOS 差异里。
    static const int id_map[6][3] = {
        {1, 1, 1}, // OK
        {1, 2, 2}, // OKCancel
        {3, 4, 5}, // AbortRetryIgnore
        {6, 7, 2}, // YesNoCancel
        {6, 7, 7}, // YesNo
        {4, 2, 2}, // RetryCancel
    };
    return id_map[btns > 5 ? 0 : btns][index];
  }
}

/* ---- 系统级拖放（W23a 拖入 / W23b 拖出）macOS Cocoa 分支真实现 ----
 * 拖入：registerForDraggedTypes 挂在绘制区视图上，收文本与文件 URL 两类格式
 *   （文件优先编码，与 Win32 支 CF_HDROP > CF_UNICODETEXT 同优先级）。
 *   draggingEntered/Updated/Exited 对应进 0/移 1/离 2，performDragOperation
 *   给投递 3、draggingEnded 补 2 收口（与 GTK 支 drag-end 同一形态）。载荷在
 *   entered 时**同步**读 pasteboard——Cocoa 的拖拽数据在整个拖拽阶段都在手上，
 *   没有 GTK 那种 motion 期异步取数，也就不需要「已请求过」标记。
 * 拖出：beginDraggingSessionWithItems 引用 mouseDown 存档的按下事件起拖，
 *   wm_dragdnd_send 嵌套泵 nextEventMatchingMask 阻塞到
 *   draggingSession:endedAtPoint（60s 超时救场）——与 GTK/Win32 支的阻塞
 *   语义同构。
 * 效果在门面 DND flag（0/1/2/4）与 NSDragOperation（Copy 1 / Move 16 /
 *   Link 512）之间显式互转；只认单一动作，多位同亮按「没成交」(0) 收，与
 *   widget 侧 drag_effect_of_flag 口径一致。
 * 坐标系照旧：本栈物理像素、左上原点；draggingLocation 与 atPoint 都是窗口
 *   基坐标（左下原点），经视图换算。 */
#define WM_DND_Q 64
#define WM_DND_PAYLOAD_MAX 65536

typedef struct {
  int slot, kind, x, y;
} WmDndEv;

static WmDndEv wm_dnd_q[WM_DND_Q];
static int wm_dnd_qh = 0, wm_dnd_qc = 0;
static char wm_dnd_buf[WM_DND_PAYLOAD_MAX]; // 当前会话载荷（线形状）
static int wm_dnd_buf_len;
static int wm_dnd_active_slot;              // 拖入会话归属窗（0 = 无）
static int wm_dnd_enter_sent[WM_MAX_WINDOWS]; // 每窗：本轮会话是否已给过 0
static int wm_dnd_effect[WM_MAX_WINDOWS];     // 每窗应答效果 flag（MoonBit 每拍写回）
static int wm_dnd_registered[WM_MAX_WINDOWS]; // 每窗拖入挂接位：count/effect 的
// 读数按它来（与 Win32 支 registered 同口径；GTK 支给的是恒 1 的另一种语义，
// 门面试探测试 dragdnd_wbtest 认的是 Win32 这条）。
// 拖出现场：载荷缓存 + allowed + 收口位（同一时刻只有一条出站会话，与 widget
// 侧 drag_current 单例同口径）
static char wm_dnd_src[WM_DND_PAYLOAD_MAX];
static int wm_dnd_src_len, wm_dnd_src_allowed, wm_dnd_src_done, wm_dnd_src_action;

// 真机诊断落盘（与 Win32 支同一条开关）：NATIVEGUI_DND_LOG=<路径> 才写。
static void wm_mac_dnd_log(const char *fmt, ...) {
  const char *path = getenv("NATIVEGUI_DND_LOG");
  if (path == NULL || path[0] == '\0') {
    return;
  }
  FILE *f = fopen(path, "a");
  if (f == NULL) {
    return;
  }
  va_list ap;
  va_start(ap, fmt);
  vfprintf(f, fmt, ap);
  va_end(ap);
  fputc('\n', f);
  fclose(f);
}

static void wm_dnd_push(int slot, int kind, int x, int y) {
  if (wm_dnd_qc >= WM_DND_Q) {
    return; // 满了丢最旧会乱序，宁可丢新的（同窗口事件队列口径）
  }
  WmDndEv *e = &wm_dnd_q[(wm_dnd_qh + wm_dnd_qc) % WM_DND_Q];
  e->slot = slot;
  e->kind = kind;
  e->x = x;
  e->y = y;
  wm_dnd_qc++;
}

static void wm_dnd_set_payload(const char *data, int len) {
  if (len < 0) {
    len = 0;
  }
  if (len > WM_DND_PAYLOAD_MAX) {
    len = WM_DND_PAYLOAD_MAX;
  }
  memmove(wm_dnd_buf, data, (size_t)len);
  wm_dnd_buf_len = len;
}

// 线形状编码 `[kind:i32 LE][body]`（与 widget 的 drag_encode 同一条编码）
static int wm_dnd_encode(char *out, int cap, int kind, const char *body,
                         int blen) {
  if (cap < 4 || blen > cap - 4 || blen < 0) {
    return 0;
  }
  out[0] = (char)(kind & 255);
  out[1] = (char)((kind >> 8) & 255);
  out[2] = (char)((kind >> 16) & 255);
  out[3] = (char)((kind >> 24) & 255);
  memmove(out + 4, body, (size_t)blen);
  return 4 + blen;
}

static int wm_dnd_le32(const char *p) {
  return (int)(((unsigned char)p[0]) | (((unsigned char)p[1]) << 8) |
               (((unsigned char)p[2]) << 16) |
               (((unsigned char)p[3]) << 24));
}

static NSDragOperation wm_dnd_flag_to_ns(int flag) {
  NSDragOperation a = NSDragOperationNone;
  if (flag & 1) {
    a |= NSDragOperationCopy;
  }
  if (flag & 2) {
    a |= NSDragOperationMove;
  }
  if (flag & 4) {
    a |= NSDragOperationLink;
  }
  return a;
}

// 只认单一动作；多位同亮按「没成交」（0）
static int wm_dnd_ns_to_flag(NSDragOperation op) {
  if (op == NSDragOperationCopy) {
    return 1;
  }
  if (op == NSDragOperationMove) {
    return 2;
  }
  if (op == NSDragOperationLink) {
    return 4;
  }
  return 0;
}

// 窗口基坐标（左下原点）→ 本栈逻辑点（左上原点，非翻转视图 y 翻折）
static void wm_dnd_pt(NSView *v, NSPoint win_pt, int *out_x, int *out_y) {
  NSPoint p = [v convertPoint:win_pt fromView:nil];
  if (out_x != NULL) {
    *out_x = (int)(p.x + 0.5);
  }
  if (out_y != NULL) {
    *out_y = (int)(([v bounds].size.height - p.y) + 0.5);
  }
}

static void wm_dnd_push_motion(NSView *v, int px, int py) {
  int slot = (int)((WMView *)v)->vsid;
  if (wm_dnd_qc > 0) {
    WmDndEv *last = &wm_dnd_q[(wm_dnd_qh + wm_dnd_qc - 1 + WM_DND_Q) % WM_DND_Q];
    if (last->slot == slot && last->kind == 1) {
      last->x = px;
      last->y = py;
      return; // 同窗连续移动：原地覆盖取最新（与 GTK/Win32 支合并口径一致）
    }
  }
  wm_dnd_push(slot, 1, px, py);
}

// 拖入现场取载荷并编码进 wm_dnd_buf：文件 URL 优先、其次纯文本；两类都没有
// 给空载荷（上层按「格式不认」收）。
static void wm_dnd_take_dragging(id<NSDraggingInfo> info) {
  static char body[WM_DND_PAYLOAD_MAX];
  wm_dnd_set_payload("", 0);
  if (info == nil) {
    return;
  }
  NSPasteboard *pb = [info draggingPasteboard];
  if (pb == nil) {
    return;
  }
  NSArray *urls = [pb readObjectsForClasses:@[ [NSURL class] ]
                                    options:@{
                                      NSPasteboardURLReadingFileURLsOnlyKey : @YES
                                    }];
  int used = 0;
  int overflow = 0;
  for (NSURL *u in urls) {
    if (u == nil || ![u isFileURL]) {
      continue;
    }
    NSString *p = [u path];
    if (p == nil) {
      continue;
    }
    const char *c = [p UTF8String];
    if (c == NULL) {
      continue;
    }
    int n = (int)strlen(c);
    if (used > 0) {
      if (used + 1 > WM_DND_PAYLOAD_MAX - 4) {
        overflow = 1;
        break;
      }
      body[used++] = '\n';
    }
    if (used + n > WM_DND_PAYLOAD_MAX - 4) {
      overflow = 1;
      break;
    }
    memcpy(body + used, c, (size_t)n);
    used += n;
  }
  if (!overflow && used > 0) {
    wm_dnd_buf_len = wm_dnd_encode(wm_dnd_buf, WM_DND_PAYLOAD_MAX, 4, body, used);
    return;
  }
  NSString *t = [pb stringForType:NSPasteboardTypeString];
  if (t != nil) {
    const char *c = [t UTF8String];
    if (c != NULL) {
      int n = (int)strlen(c);
      wm_dnd_buf_len = wm_dnd_encode(wm_dnd_buf, WM_DND_PAYLOAD_MAX, 1, c, n);
    }
  }
}

@interface WMView (WMDragDrop) <NSDraggingDestination, NSDraggingSource>
@end

@implementation WMView (WMDragDrop)

// ---- 拖入（destination）----

// entered 时的承诺效果（与 Win32 支 DragEnter 同一条口径）：认出格式就先顶一档
// ——源允许的话给复制，否则照源给的掩码回；格式认不出直接 None。首拍 MoonBit
// 还没答，不给承诺值的话这趟会被 AppKit 当场判成「无处可放」，后面的
// updated/prepare/perform 都不会再来问（真机：文件拖不进 mac 窗口）。
static NSDragOperation wm_dnd_promised(id<NSDraggingInfo> sender, int slot) {
  if (wm_dnd_buf_len < 4) {
    return NSDragOperationNone; // 这份格式我们不收
  }
  NSDragOperation mask = [sender draggingSourceOperationMask];
  NSDragOperation eff = wm_dnd_flag_to_ns(wm_dnd_effect[slot]);
  if (eff != NSDragOperationNone && (mask == NSDragOperationNone || (eff & mask))) {
    return eff; // MoonBit 上一拍已经答过
  }
  if (mask & NSDragOperationCopy) {
    return NSDragOperationCopy;
  }
  if (mask & NSDragOperationMove) {
    return NSDragOperationMove;
  }
  if (mask & NSDragOperationLink) {
    return NSDragOperationLink;
  }
  return mask;
}

- (NSDragOperation)draggingEntered:(id<NSDraggingInfo>)sender {
  WMState *s = wm_state(vsid);
  if (s == nil) {
    return NSDragOperationNone;
  }
  int px = 0;
  int py = 0;
  wm_dnd_pt(self, [sender draggingLocation], &px, &py);
  wm_dnd_take_dragging(sender);
  wm_dnd_active_slot = (int)vsid;
  wm_dnd_enter_sent[(int)vsid] = 1;
  NSDragOperation promised = wm_dnd_promised(sender, (int)vsid);
  // 承诺值先顶住 effect 位：Drop 来得比 MoonBit 第一拍快时也不能拒收
  wm_dnd_effect[(int)vsid] = wm_dnd_ns_to_flag(promised);
  wm_dnd_push((int)vsid, 0, px, py);
  return promised;
}

- (NSDragOperation)draggingUpdated:(id<NSDraggingInfo>)sender {
  WMState *s = wm_state(vsid);
  if (s == nil) {
    return NSDragOperationNone;
  }
  int px = 0;
  int py = 0;
  wm_dnd_pt(self, [sender draggingLocation], &px, &py);
  if (!wm_dnd_enter_sent[(int)vsid]) {
    // 有的源只发 updated 不发 entered：按 entered 补发 0（上层靠 0 定基准），
    // 承诺值同 entered 那条一起顶住
    wm_dnd_take_dragging(sender);
    wm_dnd_active_slot = (int)vsid;
    wm_dnd_enter_sent[(int)vsid] = 1;
    NSDragOperation promised = wm_dnd_promised(sender, (int)vsid);
    wm_dnd_effect[(int)vsid] = wm_dnd_ns_to_flag(promised);
    wm_dnd_push((int)vsid, 0, px, py);
    return promised;
  }
  wm_dnd_push_motion(self, px, py);
  // 每拍读 MoonBit 写回的标志位（异步答效果，同 GTK/Win32 支）
  return wm_dnd_flag_to_ns(wm_dnd_effect[(int)vsid]);
}

- (void)draggingExited:(id<NSDraggingInfo>)sender {
  if (wm_dnd_enter_sent[(int)vsid]) {
    int px = 0;
    int py = 0;
    wm_dnd_pt(self, [sender draggingLocation], &px, &py);
    wm_dnd_push((int)vsid, 2, px, py);
    wm_dnd_enter_sent[(int)vsid] = 0;
    if (wm_dnd_active_slot == (int)vsid) {
      wm_dnd_active_slot = 0;
    }
  }
}

- (BOOL)prepareForDragOperation:(id<NSDraggingInfo>)sender {
  (void)sender;
  return wm_dnd_effect[(int)vsid] != 0;
}

- (BOOL)performDragOperation:(id<NSDraggingInfo>)sender {
  if (wm_state(vsid) == nil || wm_dnd_effect[(int)vsid] == 0) {
    return NO; // 没答应收就不消费（同 GTK 支 accept 判定）
  }
  int px = 0;
  int py = 0;
  wm_dnd_pt(self, [sender draggingLocation], &px, &py);
  wm_dnd_take_dragging(sender); // drop 时刻再取一次：投递事件的载荷必须完整
  wm_dnd_push((int)vsid, 3, px, py);
  return YES;
}

- (void)draggingEnded:(id<NSDraggingInfo>)sender {
  (void)sender;
  if (wm_dnd_enter_sent[(int)vsid]) {
    // 收口：投递后的 3 也补一条 2（同 GTK 支 drag-end 的收会话形态）
    wm_dnd_push((int)vsid, 2, 0, 0);
    wm_dnd_enter_sent[(int)vsid] = 0;
  }
  if (wm_dnd_active_slot == (int)vsid) {
    wm_dnd_active_slot = 0;
  }
}

// ---- 拖出（source）----

- (NSDragOperation)draggingSession:(NSDraggingSession *)session
    sourceOperationMaskForDraggingContext:(NSDraggingContext)context {
  (void)session;
  (void)context;
  // 门面的 allowed 位直接映射成掩码
  return wm_dnd_flag_to_ns(wm_dnd_src_allowed);
}

- (void)draggingSession:(NSDraggingSession *)session
         movedWithEvent:(NSEvent *)event
                atPoint:(NSPoint)point {
  (void)session;
  (void)event;
  if (wm_state(vsid) == nil) {
    return;
  }
  int px = 0;
  int py = 0;
  wm_dnd_pt(self, point, &px, &py);
  wm_dnd_push_motion(self, px, py);
}

- (void)draggingSession:(NSDraggingSession *)session
          endedAtPoint:(NSPoint)point
             operation:(NSDragOperation)operation {
  (void)session;
  (void)point;
  wm_mac_dnd_log("src end op=%lu", (unsigned long)operation);
  wm_dnd_src_action = wm_dnd_ns_to_flag(operation);
  wm_dnd_src_done = 1;
}
@end

int wm_dragdnd_supported(void) { return 1; }

int wm_dragdnd_enable(int64_t id) {
  @autoreleasepool {
    WMState *s = wm_state(id);
    if (s == nil || s.view == nil) {
      return 0;
    }
    [s.view registerForDraggedTypes:@[
      NSPasteboardTypeString,
      NSPasteboardTypeFileURL,
    ]];
    if (id > 0 && id < WM_MAX_WINDOWS) {
      wm_dnd_registered[(int)id] = 1; // 重复 enable 幂等
    }
    return 1;
  }
}

void wm_dragdnd_disable(int64_t id) {
  @autoreleasepool {
    if (id <= 0 || id >= WM_MAX_WINDOWS) {
      return;
    }
    wm_dnd_registered[(int)id] = 0;
    wm_dnd_effect[(int)id] = 0;
    if (wm_dnd_active_slot == (int)id) {
      if (wm_dnd_enter_sent[(int)id]) {
        wm_dnd_push((int)id, 2, 0, 0);
      }
      wm_dnd_enter_sent[(int)id] = 0;
      wm_dnd_active_slot = 0;
    }
    WMState *s = wm_state(id);
    if (s != nil && s.view != nil) {
      [s.view unregisterDraggedTypes];
      s->down_ev = nil;
    }
  }
}

int wm_dragdnd_poll(int32_t *out_slot, int32_t *out_kind, int32_t *out_x,
                    int32_t *out_y) {
  @autoreleasepool {
    if (wm_dnd_qc == 0) {
      return 0;
    }
    WmDndEv *e = &wm_dnd_q[wm_dnd_qh];
    wm_dnd_qh = (wm_dnd_qh + 1) % WM_DND_Q;
    wm_dnd_qc--;
    if (out_slot != NULL) {
      *out_slot = e->slot;
    }
    if (out_kind != NULL) {
      *out_kind = e->kind;
    }
    if (out_x != NULL) {
      *out_x = e->x;
    }
    if (out_y != NULL) {
      *out_y = e->y;
    }
    return 1;
  }
}

int wm_dragdnd_payload(char *out, int cap) {
  @autoreleasepool {
    if (out == NULL || cap <= 0) {
      return -1;
    }
    int n = wm_dnd_buf_len < cap ? wm_dnd_buf_len : cap;
    memcpy(out, wm_dnd_buf, (size_t)n);
    return n;
  }
}

void wm_dragdnd_set_effect(int64_t id, int effect) {
  @autoreleasepool {
    if (id <= 0 || id >= WM_MAX_WINDOWS) {
      return;
    }
    if (effect != 0 && effect != 1 && effect != 2 && effect != 4) {
      return; // 门面的 DND flag 只有这四档
    }
    wm_dnd_effect[(int)id] = effect;
  }
}

int wm_dragdnd_effect(int64_t id) {
  @autoreleasepool {
    if (id <= 0 || id >= WM_MAX_WINDOWS || !wm_dnd_registered[(int)id]) {
      return -1; // 未挂接读 -1（Win32 支口径，门面试探测试认这条）
    }
    return wm_dnd_effect[(int)id];
  }
}

int wm_dragdnd_count(void) {
  int n = 0;
  for (int i = 1; i < WM_MAX_WINDOWS; i++) {
    if (wm_dnd_registered[i]) {
      n++;
    }
  }
  return n;
}

// 载荷线形状 → 拖拽项数组：kind 4 = 每路径一个文件 URL 项（Finder 图标错位
// 叠放），kind 1 = 单个文本项（自绘纸片当拖拽图像）。别的 kind（图像/自定
// 格式）暂不接——给空表、门面收 0「这趟没起来」，与 GTK 支同口径。
// `at` 是起拖点在视图坐标系（左下原点）里的位置：拖拽图形的 frame 就按它摆，
// 图标才跟着指针走（摆在视图原点会看着从左下角飞出来，也容易出现「拖不出来」）。
static NSArray<NSDraggingItem *> *wm_dnd_build_items(NSPoint at) {
  NSMutableArray<NSDraggingItem *> *out = [NSMutableArray array];
  if (wm_dnd_src_len < 4) {
    return out;
  }
  int kind = wm_dnd_le32(wm_dnd_src);
  const char *body = wm_dnd_src + 4;
  int blen = wm_dnd_src_len - 4;
  if (blen < 0) {
    return out;
  }
  if (kind == 4) {
    int i = 0;
    int n = 0;
    while (i < blen) {
      int j = i;
      while (j < blen && body[j] != '\n') {
        j++;
      }
      if (j > i) {
        NSString *p = [[NSString alloc]
            initWithBytes:body + i
                   length:(NSUInteger)(j - i)
                 encoding:NSUTF8StringEncoding];
        if (p != nil && [p length] > 0) {
          // 绝对化（三平台同口径：Win32 走 GetFullPathNameW、GTK 走
          // g_canonicalize_filename）：`fileURLWithPath:` 给相对路径建的是
          // **相对 NSURL**，它写不出任何 pasteboard 项，AppKit 于是在
          // beginDraggingSessionWithItems 里抛「There are 0 items on the
          // pasteboard, but N drag images」直接终止进程（真机：showcase
          // 窗口页拖 README.md 到访达）。
          p = [p stringByExpandingTildeInPath];
          if (![p hasPrefix:@"/"]) {
            p = [[NSFileManager defaultManager].currentDirectoryPath
                stringByAppendingPathComponent:p];
          }
          // 归一化 `..` / `~`：粘贴板里带 `..` 段的文件 URL 在访达侧解析不稳
          // （实测拷出来是一个文件夹）。GTK（g_canonicalize_filename）与 Win32
          // （GetFullPathNameW）的绝对化本就归一化，mac 在这里对齐；之后的存在
          // 检查、URL 与日志用的都是同一条干净路径。
          p = [p stringByStandardizingPath];
          BOOL isdir = NO;
          BOOL exists = [[NSFileManager defaultManager] fileExistsAtPath:p
                                                             isDirectory:&isdir];
          wm_mac_dnd_log("src item path=%s exists=%d dir=%d", [p UTF8String],
                         exists ? 1 : 0, isdir ? 1 : 0);
          // 不存在的路径是「死条目」：访达拒收整趟拖拽，跳过它（全跳完时
          // items==0 走 send 的失败分支，组件层回落应用内会话）
          NSURL *url = exists ? [NSURL fileURLWithPath:p] : nil;
          // 建不出 url 的路径不进数组（空 writer 正是那条异常的成因）
          if (url != nil) {
            NSDraggingItem *di =
                [[NSDraggingItem alloc] initWithPasteboardWriter:url];
            NSImage *icon = [[NSWorkspace sharedWorkspace] iconForFile:p];
            [icon setSize:NSMakeSize(48.0, 48.0)];
            NSRect f = NSMakeRect(at.x - 24.0 + n * 8.0,
                                   at.y - 24.0 - n * 8.0, 48.0, 48.0);
            [di setDraggingFrame:f contents:icon];
            [out addObject:di];
            n++;
          }
        }
      }
      i = j + 1;
    }
    return out;
  }
  if (kind == 1) {
    NSString *t = [[NSString alloc] initWithBytes:body
                                           length:(NSUInteger)blen
                                         encoding:NSUTF8StringEncoding];
    if (t == nil || [t length] == 0) {
      return out;
    }
    NSPasteboardItem *pb = [[NSPasteboardItem alloc] init];
    [pb setString:t forType:NSPasteboardTypeString];
    NSDraggingItem *di = [[NSDraggingItem alloc] initWithPasteboardWriter:pb];
    NSString *snip = [t length] > 60 ? [t substringToIndex:60] : t;
    NSImage *img =
        [NSImage imageWithSize:NSMakeSize(180.0, 28.0)
                       flipped:NO
              drawingHandler:^BOOL(NSRect r) {
                NSDictionary *attrs = @{
                  NSForegroundColorAttributeName : [NSColor labelColor],
                  NSFontAttributeName : [NSFont systemFontOfSize:13.0],
                };
                [snip drawInRect:NSInsetRect(r, 6.0, 6.0)
                  withAttributes:attrs];
                return YES;
              }];
    [di setDraggingFrame:NSMakeRect(at.x - 90.0, at.y - 14.0, 180.0, 28.0)
                contents:img];
    [out addObject:di];
    return out;
  }
  return out;
}

int wm_dragdnd_send(int64_t id, const char *payload, int len, int allowed,
                    int32_t *out_effect) {
  @autoreleasepool {
    if (out_effect != NULL) {
      *out_effect = 0;
    }
    // 出站拖拽不要求本窗挂过投放目标（registerForDraggedTypes 只管进不管出）
    if (payload == NULL || len < 4 || len > WM_DND_PAYLOAD_MAX) {
      return 0;
    }
    WMState *s = wm_state(id);
    if (s == nil || s.view == nil) {
      return 0;
    }
    NSEvent *down = s->down_ev; // 按下事件必须在场（与 GTK/Win32 同一条契约）
    if (down == nil) {
      return 0;
    }
    memmove(wm_dnd_src, payload, (size_t)len);
    wm_dnd_src_len = len;
    wm_dnd_src_action = 0;
    wm_dnd_src_done = 0;
    wm_dnd_src_allowed = allowed;
    // 起拖点：按下事件在窗口基坐标（左下原点）→ 视图基坐标，拖拽图形按它摆
    NSPoint at = [s.view convertPoint:[down locationInWindow] fromView:nil];
    NSArray<NSDraggingItem *> *items = wm_dnd_build_items(at);
    wm_mac_dnd_log("src send kind=%d allowed=%d items=%lu",
                   wm_dnd_le32(wm_dnd_src), allowed,
                   (unsigned long)[items count]);
    if ([items count] == 0) {
      return 0;
    }
    s->down_ev = nil; // 用掉即清：下一次按下才会再存
    NSDraggingSession *session =
        [s.view beginDraggingSessionWithItems:items event:down source:s.view];
    if (session == nil) {
      return 0;
    }
    // 嵌套泵：阻塞到 draggingSession:endedAtPoint；泵里照常派发普通事件
    // （泵一停别的窗全冻——同 GTK 支嵌套主循环）。60s 超时救场：
    // cancelDragOperation: 在现 SDK 已标注不再支持，救场按「走完但没成交」收。
    double deadline = [NSDate timeIntervalSinceReferenceDate] + 60.0;
    while (!wm_dnd_src_done &&
           [NSDate timeIntervalSinceReferenceDate] < deadline) {
      NSEvent *ev = [NSApp
          nextEventMatchingMask:NSEventMaskAny
                      untilDate:[NSDate
                                   dateWithTimeIntervalSinceNow:0.004]
                         inMode:NSDefaultRunLoopMode
                        dequeue:YES];
      if (ev != nil && !wm_is_wake(ev)) {
        [NSApp sendEvent:ev];
      }
    }
    if (!wm_dnd_src_done) {
      return 1; // 超时：这趟算走完了，效果 0（没成交），与 GTK 支同口径
    }
    if (out_effect != NULL) {
      *out_effect = wm_dnd_src_action;
    }
    return 1;
  }
}

/* 单实例：macOS 走 shell 的 POSIX 套接字臂（shell_stub.c 的 yi_inst_*），
 * 本支只保证 wm_inst_* 符号不断。 */
int wm_inst_supported(void) { return 0; }
int wm_inst_listen(const char *slug) {
  (void)slug;
  return -1;
}
int wm_inst_wake(const char *slug, const char *data, int32_t len) {
  (void)slug;
  (void)data;
  (void)len;
  return -1;
}
int wm_inst_poll(void) { return 0; }
int wm_inst_take(char *out, int32_t cap) {
  (void)out;
  (void)cap;
  return 0;
}
int wm_inst_last_errno(void) { return 0; }
void wm_inst_release(void) {}

// Linux 缺 GTK 开发包时 prebuild 带 WM_STUB_LINUX_PLACEHOLDER 编降级归档，
// 与其余平台共用这一臂占位（零复制）。平台闸只在后面追加占位宏、不能放宽：
// mac 无宏的 native-stub 编译必须仍落空 TU（否则与 prebuild 的 mac 归档
// 双定义），Linux 无宏同理。
#elif (!defined(__linux__) && !defined(__APPLE__)) || \
    defined(WM_STUB_LINUX_PLACEHOLDER)

/* 剪贴板三符号（占位）：macOS 走 sys 自己的 pbpaste/pbcopy 命令线。 */
int wm_clipboard_available(void) { return 0; }
void *wm_clipboard_get_text(int32_t *ok) {
  *ok = 0;
  return moonbit_make_bytes(0, 0);
}
int wm_clipboard_set_text(const char *text) {
  (void)text;
  return 0;
}

// ---------------- 其余平台（macOS 等）占位 ----------------
// 保证 `moon build --target native` 的符号不断；真后端随各自窗口层落地补。

// 标准头齐备：本臂与尾部「实现 TU」段（a11y 存储、GPU 诊断日志）共用——
// 其余平台臂在文件早处已各自 include，占位臂此前没人编译过，头要自带
#include <stdint.h>
#include <stdio.h>
#include <stdarg.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

int wm_init(void) {
  return 0;
}

int64_t wm_window_new(int width, int height, const char *title) {
  (void)width;
  (void)height;
  (void)title;
  return 0;
}

void wm_show(int64_t id) {
  (void)id;
}

// 隐藏驻留（W23）macOS 占位：orderOut:/makeKeyAndOrderFront: 随 W22 mac 批落地
void wm_hide(int64_t id) { (void)id; }
int wm_is_hidden(int64_t id) {
  (void)id;
  return 0;
}

void wm_set_opacity(int64_t id, int alpha) { (void)id; (void)alpha; }
void wm_set_layer(int64_t id, int layer) { (void)id; (void)layer; }
int wm_set_transparent_bg(int64_t id, int on) { (void)id; (void)on; return 1; }
int wm_set_click_through(int64_t id, int on) { (void)id; (void)on; return 1; }

void wm_size(int64_t id, int32_t *out_w, int32_t *out_h) {
  (void)id;
  (void)out_w;
  (void)out_h;
}

int wm_event(int64_t id) {
  (void)id;
  return 0;
}

// 占位分支没有窗口，也就没有焦点可言：一律 0（= 整窗无焦点，上层不清焦点栈）
int wm_focus_owner(int64_t id) {
  (void)id;
  return 0;
}

int wm_take_event(int64_t id) {
  (void)id;
  return -1;
}

int wm_pending_events(int64_t id) {
  (void)id;
  return 0;
}

int32_t wm_ev_keysym(int64_t id) { (void)id; return 0; }
int32_t wm_ev_mods(int64_t id) { (void)id; return 0; }
int32_t wm_ev_x(int64_t id) { (void)id; return 0; }
int32_t wm_ev_y(int64_t id) { (void)id; return 0; }
int32_t wm_ev_button(int64_t id) { (void)id; return 0; }
int32_t wm_ev_axis(int64_t id) { (void)id; return 0; }
double wm_ev_button_f(int64_t id) { (void)id; return 0.0; }
double wm_ev_axis_f(int64_t id) { (void)id; return 0.0; }

WmL1 *wm_l1_slot(int64_t id) {
  (void)id;
  return NULL;
}

void wm_present(int64_t id, const unsigned char *rgba, int width, int height,
                int dx, int dy, int dw, int dh) {
  (void)id;
  (void)rgba;
  (void)width;
  (void)height;
  (void)dx;
  (void)dy;
  (void)dw;
  (void)dh;
}

void wm_close(int64_t id) {
  (void)id;
}

void wm_pump(void) {}

int wm_wait(int timeout_ms) {
  (void)timeout_ms;
  return 0;
}

void wm_request_focus(int64_t id) { (void)id; }

void wm_im_set_surrounding(int64_t id, const char *text, int caret) {
  (void)id; (void)text; (void)caret;
}
int wm_sys_color_scheme(char *out, int cap) { (void)out; (void)cap; return 0; }
int wm_sys_accent(char *out, int cap) { (void)out; (void)cap; return 0; }

void wm_set_cursor(int64_t id, int kind) {
  (void)id; (void)kind;
}
void wm_im_set_cursor(int64_t id, int x, int y, int w, int h) {
  (void)id; (void)x; (void)y; (void)w; (void)h;
}
void wm_im_set_active(int64_t id, int on) { (void)id; (void)on; }
void wm_im_reset(int64_t id) { (void)id; }
int wm_im_commit_len(int64_t id) { (void)id; return 0; }
int wm_im_commit_byte(int64_t id, int index) { (void)id; (void)index; return 0; }
void wm_im_commit_done(int64_t id) { (void)id; }
int wm_im_preedit_len(int64_t id) { (void)id; return 0; }
int wm_im_preedit_byte(int64_t id, int index) { (void)id; (void)index; return 0; }
int wm_im_preedit_caret(int64_t id) { (void)id; return 0; }
int wm_im_preedit_active(int64_t id) { (void)id; return 0; }

void wm_wakeup(void) {}

/* W20a 菜单占位（macOS 等）：句柄 0 = 建失败，MoonBit 层走语义化降级。
 * macOS 原生档是 NSMenu（ObjectC++ 单独 TU，将来随 mac 平台批补）。*/
int wm_menu_bar_new(void) { return 0; }
int wm_menu_new_sub(int parent, const char *title) {
  (void)parent;
  (void)title;
  return 0;
}
int wm_menu_add_item(int parent, const char *label, int kind, int role,
                     const char *acc, int checked) {
  (void)parent;
  (void)label;
  (void)kind;
  (void)role;
  (void)acc;
  (void)checked;
  return 0;
}
void wm_menu_apply(int64_t id, int bar) {
  (void)id;
  (void)bar;
}
int wm_menu_poll(void) { return 0; }

/* W20f 图标加载占位（macOS 等）：HICON 是 Win32 概念，句柄 0 = 不可用。 */
int wm_icon_from_bgra(const unsigned char *px, int w, int h) {
  (void)px;
  (void)w;
  (void)h;
  return 0;
}
int wm_icon_load_file(const char *path, int size) {
  (void)path;
  (void)size;
  return 0;
}
int wm_icon_from_png(const unsigned char *data, int len) {
  (void)data;
  (void)len;
  return 0;
}
void wm_icon_free(int slot) { (void)slot; }
int wm_icon_alive(void) { return 0; }
/* 建图层档位探针：占位桩回 0。 */
int wm_icon_backend(void) { return 0; }
void *wm_icon_handle(int slot) {
  (void)slot;
  return NULL;
}

/* W20e 窗口增强占位（macOS 等）：空实现 + 反读恒 0。 */
void wm_set_title(int64_t id, const char *title) {
  (void)id;
  (void)title;
}
void wm_set_icon(int64_t id, int icon_slot, int which) {
  (void)id;
  (void)icon_slot;
  (void)which;
}
void wm_set_min_size(int64_t id, int wmin, int hmin) {
  (void)id;
  (void)wmin;
  (void)hmin;
}
void wm_set_drag_rect(int64_t id, int x, int y, int w, int h) {
  (void)id;
  (void)x;
  (void)y;
  (void)w;
  (void)h;
}
void wm_set_borderless(int64_t id, int on) {
  (void)id;
  (void)on;
}
void wm_get_min_size(int64_t id, int32_t *out_w, int32_t *out_h) {
  (void)id;
  if (out_w != NULL) {
    *out_w = 0;
  }
  if (out_h != NULL) {
    *out_h = 0;
  }
}
void wm_get_drag_rect(int64_t id, int32_t *x, int32_t *y, int32_t *w,
                      int32_t *h) {
  (void)id;
  if (x != NULL) {
    *x = 0;
  }
  if (y != NULL) {
    *y = 0;
  }
  if (w != NULL) {
    *w = 0;
  }
  if (h != NULL) {
    *h = 0;
  }
}
int wm_is_borderless(int64_t id) {
  (void)id;
  return 0;
}
int wm_window_title(int64_t id, char *out, int cap) {
  (void)id;
  if (out != NULL && cap > 0) {
    out[0] = '\0';
  }
  return 0;
}

/* W23a 外部拖入占位（macOS 等）：supported 恒 0、挂接恒 0 = 不可用，MoonBit
 * 层走结构化报错（macOS 原生档是 NSView 的 registerDraggedTypes +
 * prepareForNewContents，ObjC++ 单独 TU，将来随 mac 平台批补）。 */
int wm_dragdnd_supported(void) { return 0; }
int wm_dragdnd_enable(int64_t id) {
  (void)id;
  return 0;
}
void wm_dragdnd_disable(int64_t id) { (void)id; }
int wm_dragdnd_poll(int32_t *out_slot, int32_t *out_kind, int32_t *out_x,
                    int32_t *out_y) {
  (void)out_slot;
  (void)out_kind;
  (void)out_x;
  (void)out_y;
  return 0;
}
int wm_dragdnd_payload(char *out, int cap) {
  (void)out;
  (void)cap;
  return 0;
}
void wm_dragdnd_set_effect(int64_t id, int effect) {
  (void)id;
  (void)effect;
}
int wm_dragdnd_effect(int64_t id) {
  (void)id;
  return -1;
}
int wm_dragdnd_count(void) { return 0; }
int wm_dragdnd_send(int64_t id, const char *payload, int len, int allowed,
                    int32_t *out_effect) {
  (void)id;
  (void)payload;
  (void)len;
  (void)allowed;
  if (out_effect != NULL) {
    *out_effect = 0;
  }
  return 0;
}

/* W20c 托盘占位（macOS 等）：supported 恒 0、建项恒 0 = 不可用，MoonBit 层
 * 走语义化降级（macOS 原生档是 NSStatusItem，ObjectC++ 单独 TU，将来随 mac
 * 平台批补）。 */
int wm_tray_supported(void) { return 0; }
int wm_tray_new(int icon_slot, const char *tip) {
  (void)icon_slot;
  (void)tip;
  return 0;
}
void wm_tray_set_tooltip(int slot, const char *tip) {
  (void)slot;
  (void)tip;
}
void wm_tray_set_icon(int slot, int icon_slot) {
  (void)slot;
  (void)icon_slot;
}
void wm_tray_set_icon_template(int slot, int icon_slot) {
  (void)slot;
  (void)icon_slot;
}
void wm_tray_set_menu(int slot, int menu_handle) {
  (void)slot;
  (void)menu_handle;
}
int wm_tray_popup(int slot) {
  (void)slot;
  return 0;
}
void wm_tray_remove(int slot) { (void)slot; }
int wm_tray_poll(int32_t *out_slot, int32_t *out_kind) {
  (void)out_slot;
  (void)out_kind;
  return 0;
}
int wm_tray_count(void) { return 0; }
int wm_tray_tooltip(int slot, char *out, int cap) {
  (void)slot;
  if (out != NULL && cap > 0) {
    out[0] = '\0';
  }
  return 0;
}
int wm_menu_popup_new(void) { return 0; }

/* W21a 通知占位（macOS 等）：supported 恒 0、发/更新恒 0 = 不可用，MoonBit 层
 * 走语义化降级（macOS 的原生档 UNUserNotificationCenter 住 mac 臂）。 */
int wm_notify_supported(void) { return 0; }
int wm_notify_send(int icon_slot, const char *title, const char *text,
                   int kind, int urgent) {
  (void)icon_slot;
  (void)title;
  (void)text;
  (void)kind;
  (void)urgent;
  return 0;
}
/* 任务栏进度（§6.3）占位：Linux（Unity LauncherEntry）与 macOS（NSDockTile
 * 角标）不做跨平台门面合流，这里的失败桩让调用方走 unsupported 降级，
 * 不断链接符号。 */
int wm_taskbar_supported(void) { return 0; }
int wm_taskbar_set_progress(int64_t id, int64_t value, int64_t total) {
  (void)id;
  (void)value;
  (void)total;
  return 0;
}
int wm_taskbar_set_state(int64_t id, int state) {
  (void)id;
  (void)state;
  return 0;
}
int wm_notify_update(int slot, const char *title, const char *text, int kind,
                     int urgent) {
  (void)slot;
  (void)title;
  (void)text;
  (void)kind;
  (void)urgent;
  return 0;
}
void wm_notify_close(int slot) { (void)slot; }
int wm_notify_count(void) { return 0; }
int wm_notify_title(int slot, char *out, int cap) {
  (void)slot;
  if (out != NULL && cap > 0) {
    out[0] = '\0';
  }
  return 0;
}

/* W20d 消息框占位（macOS 等）：返回 0 = 失败，MoonBit 层走语义化降级。
 * macOS 原生档是 NSAlert（ObjectC++ 单独 TU，将来随 mac 平台批补）。*/
int wm_message_box(const char *title, const char *text, int utype) {
  (void)title;
  (void)text;
  (void)utype;
  return 0;
}

/* W22 全局热键占位（macOS 等）：supported 恒 0、注册恒失败——符号必须在，
 * 实现随 mac 平台批（Carbon RegisterEventHotKey）。 */
int wm_hotkey_supported(void) { return 0; }
int wm_hotkey_register(int mods, int vk, int keysym) {
  (void)mods;
  (void)vk;
  (void)keysym;
  return 0;
}
void wm_hotkey_unregister(int id) { (void)id; }
int wm_hotkey_poll(void) { return 0; }

/* 系统权限 / 屏幕色温的空桩住声明者 sys 的桩（sys/sys_stub.c，非 mac 平台
 * 由它的 !defined(__APPLE__) 闸供符号）——这里不再定义一份（占位档会与
 * libsys.a 双定义，真机实测踩到）。 */

/* ---- 文件对话框（占位）：句柄 0 = 建失败，MoonBit 层走语义化降级；
 * run 返 0 = 取消。真实现住 WM_STUB_GTK / WM_STUB_MAC 分支。 ---- */
static int64_t wm_file_dialog_new(int save) {
  (void)save;
  return 0;
}
int64_t wm_file_open_dialog_new(void) {
  return wm_file_dialog_new(0);
}
int64_t wm_file_save_dialog_new(void) {
  return wm_file_dialog_new(1);
}
void wm_file_dialog_set_options(int64_t id, int32_t options) {
  (void)id; (void)options;
}
void wm_file_dialog_set_filters(int64_t id, const char *filters) {
  (void)id; (void)filters;
}
void wm_file_dialog_set_folder(int64_t id, const char *folder) {
  (void)id; (void)folder;
}
void wm_file_dialog_set_filename(int64_t id, const char *filename) {
  (void)id; (void)filename;
}
int32_t wm_file_dialog_run_for_window(int64_t id, int64_t parent_id) {
  (void)id; (void)parent_id;
  return 0;
}
void *wm_file_dialog_get_result(int64_t id) {
  (void)id;
  return NULL;
}
void wm_file_dialog_destroy(int64_t id) { (void)id; }

int64_t wm_now_ms(void) {
  // 真时钟而不是恒 0：无头泵的虚拟时基于墙钟，恒 0 会让定时器/重试拍
  // 永不到期——widget 的 headless 回归死循环（真机实测踩到）。
  // clock_gettime 是 POSIX 标准接口，占位档（缺 GTK 的 Linux）同样可用。
  struct timespec ts;
  clock_gettime(CLOCK_MONOTONIC, &ts);
  return (int64_t)ts.tv_sec * 1000 + ts.tv_nsec / 1000000;
}

int64_t wm_now_us(void) {
  // 占位档退回毫秒时钟换算：精度够跑账本，不引入额外平台依赖
  return wm_now_ms() * 1000;
}

int wm_vsync_supported(void) { return 0; }
int wm_vsync_start(void) { return 0; }
void wm_vsync_stop(void) {}
int wm_vsync_take(void) { return 0; }
int64_t wm_vsync_target_us(void) { return 0; }
int wm_display_hz(void) { return 60; }

int64_t wm_local_date(void) {
  return 0;
}

// 原生子件通道占位（同上：符号必须在，实现随平台批）
int64_t wm_surface_new(int64_t window_id, int kind, int x, int y, int w,
                       int h) {
  (void)window_id; (void)kind; (void)x; (void)y; (void)w; (void)h;
  return 0;
}
void wm_surface_set_rect(int64_t surface_id, int x, int y, int w, int h) {
  (void)surface_id; (void)x; (void)y; (void)w; (void)h;
}
void wm_surface_close(int64_t surface_id) { (void)surface_id; }
void wm_window_set_popup(int64_t id, int64_t owner_id, int want_focus) {
  (void)id; (void)owner_id; (void)want_focus;
}
void wm_window_request_redraw(int64_t id) { (void)id; }

int wm_take_repaint_request(int64_t id) {
  (void)id;
  return 0;
}

int wm_l1_health(int64_t id) {
  (void)id;
  return 0;
}
int wm_window_had_focus(int64_t id) { (void)id; return 0; }
void wm_window_move(int64_t id, int x, int y) { (void)id; (void)x; (void)y; }
void wm_window_origin(int64_t id, int32_t *out_x, int32_t *out_y) {
  (void)id; (void)out_x; (void)out_y;
}

void wm_window_set_size(int64_t id, int w, int h) { (void)id; (void)w; (void)h; }
double wm_scale(int64_t id) { (void)id; return 1.0; }
void wm_window_set_fullscreen(int64_t id, int on) { (void)id; (void)on; }
void wm_window_toggle_fullscreen(int64_t id) { (void)id; }
void wm_window_set_maximized(int64_t id, int on) { (void)id; (void)on; }
int wm_window_is_maximized(int64_t id) { (void)id; return 0; }
int wm_window_surface_count(int64_t id) {
  (void)id;
  return 0;
}
void *wm_surface_container(int64_t surface_id) {
  (void)surface_id;
  return NULL;
}

/* 单实例：本支无原生面，符号占位。 */
int wm_inst_supported(void) { return 0; }
int wm_inst_listen(const char *slug) {
  (void)slug;
  return -1;
}
int wm_inst_wake(const char *slug, const char *data, int32_t len) {
  (void)slug;
  (void)data;
  (void)len;
  return -1;
}
int wm_inst_poll(void) { return 0; }
int wm_inst_take(char *out, int32_t cap) {
  (void)out;
  (void)cap;
  return 0;
}
int wm_inst_last_errno(void) { return 0; }
void wm_inst_release(void) {}

// 平台原生窗口句柄（逃生口）：无窗口后端恒 0。
int64_t wm_native_handle(int64_t id) {
  (void)id;
  return 0;
}

// 窗口外壳能力位：无窗口后端恒 0。
int64_t wm_shell_caps(void) {
  return 0;
}

#endif
// Linux 上 native-stub 的那次编译（无 _WIN32、无 WM_STUB_GTK）落不进任何
// 分支，编出空翻译单元——GTK 实现由 prebuild 的 libyue_win_stub.a 提供，
// 这里绝不能再定义一份（双定义）。

/* 存储只编进「实现 TU」：Win32 原生 / GTK 的 .a / mac 的 .a / Linux 缺包
 * 降级的 _ph.a。native-stub 在 Linux/mac 上编的是空 TU，若也定义就会与 .a
 * 双定义（链接期 multiple definition，已在 Linux 实测踩到）。 */
#if defined(WM_STUB_MAC) || defined(WM_STUB_GTK) || \
    defined(WM_STUB_LINUX_PLACEHOLDER) || \
    (!defined(__linux__) && !defined(__APPLE__))

/* GPU 档环境闸的结论由 MoonBit 侧 native-env 单源给出（首个窗口挂载前调用）：
 * 1 允许 / 0 禁用 / -1 未判（未判时回落到本文件的内联判定，兼容裸接入场景）。
 * 虚拟化与虚拟显卡的判据只在 native-env 留一份，这里不再重复实现。 */
static int g_gpu_env_gate = -1;

void wm_gpu_env_gate(int32_t verdict) { g_gpu_env_gate = (int)verdict; }

/* ================= 语义快照存储（所有平台同一份，平台臂只读） ================= */

static WmA11yRow g_a11y_rows[WM_A11Y_MAX];
static int32_t g_a11y_n = 0;

/* 取下一个制表符分隔的字段写进 dst（越界截断）；返回后 pp 指向分隔符 */
static void wm_a11y_field(const char **pp, const char *end, char *dst, int cap) {
    const char *p = *pp;
    int k = 0;
    while (p < end && *p != '\t' && *p != '\n') {
        if (k < cap - 1) {
            dst[k++] = *p;
        }
        p++;
    }
    dst[k] = 0;
    if (p < end && (*p == '\t' || *p == '\n')) {
        p++;
    }
    *pp = p;
}

void wm_a11y_publish(const uint8_t *blob, int32_t len, int32_t count) {
    const char *p = (const char *)blob;
    const char *end = p + (len > 0 ? len : 0);
    int32_t n = 0;
    while (p < end && n < count && n < WM_A11Y_MAX) {
        WmA11yRow *r = &g_a11y_rows[n];
        char buf[32];
        wm_a11y_field(&p, end, buf, (int)sizeof buf);
        r->id = (int32_t)strtol(buf, NULL, 10);
        wm_a11y_field(&p, end, buf, (int)sizeof buf);
        r->parent = (int32_t)strtol(buf, NULL, 10);
        wm_a11y_field(&p, end, buf, (int)sizeof buf);
        r->enabled = (int32_t)strtol(buf, NULL, 10);
        wm_a11y_field(&p, end, r->role, (int)sizeof r->role);
        wm_a11y_field(&p, end, r->name, (int)sizeof r->name);
        wm_a11y_field(&p, end, r->state, (int)sizeof r->state);
        wm_a11y_field(&p, end, r->value, (int)sizeof r->value);
        wm_a11y_field(&p, end, r->text, (int)sizeof r->text);
        wm_a11y_field(&p, end, buf, (int)sizeof buf);
        r->x = strtod(buf, NULL);
        wm_a11y_field(&p, end, buf, (int)sizeof buf);
        r->y = strtod(buf, NULL);
        wm_a11y_field(&p, end, buf, (int)sizeof buf);
        r->w = strtod(buf, NULL);
        wm_a11y_field(&p, end, buf, (int)sizeof buf);
        r->h = strtod(buf, NULL);
        wm_a11y_field(&p, end, r->kind, (int)sizeof r->kind);
        n++;
    }
    g_a11y_n = n;
}

int32_t wm_a11y_count(void) {
    return g_a11y_n;
}

const WmA11yRow *wm_a11y_row(int32_t i) {
    if (i < 0 || i >= g_a11y_n) {
        return NULL;
    }
    return &g_a11y_rows[i];
}

/* ================= 读屏动作队列（UIA pattern 的动作侧 → MoonBit 泵） =================
 * Windows UIA provider（uia_provider.c）把 Invoke/Toggle/Expand 压成
 * 「(快照行号, 动作)」，MoonBit 侧每帧抽走并合成指针点击。队列放在这里
 * （与快照存储同一个实现 TU 条件）：GTK/mac 没有 provider、无人压，poll 恒 0，
 * 但符号必须全平台有——MoonBit 的 extern 在哪个后端都链。 */

#define WM_UIA_ACT_Q 32 /* 动作码 WM_UIA_ACT_CLICK 在文件头（平台臂也要用） */

static int64_t g_uia_act_q[WM_UIA_ACT_Q];
static int g_uia_act_head = 0; // 消费头（MoonBit 泵）
static int g_uia_act_tail = 0; // 生产尾（UIA 调用）

void wm_uia_action_push(int32_t idx, int act) {
    int next = (g_uia_act_tail + 1) % WM_UIA_ACT_Q;
    if (next == g_uia_act_head) {
        return; // 满：丢新动作（读屏连点比丢一次点击后果小）
    }
    g_uia_act_q[g_uia_act_tail] = ((int64_t)idx << 3) | (int64_t)act;
    g_uia_act_tail = next;
}

/* MoonBit 侧压队列的入口（AT-SPI 的 DoAction 用；与 UIA/AX 的 C 侧压入
 * 同一份队列，只是调用方在 MoonBit 这一侧） */
void wm_a11y_action_push(int32_t idx, int act) {
    wm_uia_action_push(idx, act);
}

int64_t wm_uia_action_poll(void) {
    if (g_uia_act_head == g_uia_act_tail) {
        return 0;
    }
    int64_t v = g_uia_act_q[g_uia_act_head];
    g_uia_act_head = (g_uia_act_head + 1) % WM_UIA_ACT_Q;
    return v;
}

/* 行 TSV 读出：AT-SPI 桥（纯 MoonBit，住 shell 层）与诊断用——把快照行 i
 * 摊成与发布时同一格式的 TSV 写进 out，返回字节数（行不存在/缓冲不够 -1）。
 * 字段序与发布侧一致（widget/a11y.mbt 的 a11y_frame_sync）。 */
int32_t wm_a11y_row_tsv(int32_t i, uint8_t *out, int32_t cap) {
    if (i < 0 || i >= g_a11y_n || out == NULL || cap <= 0) {
        return -1;
    }
    const WmA11yRow *r = &g_a11y_rows[i];
    int n = snprintf((char *)out, (size_t)cap,
                     "%d\t%d\t%d\t%s\t%s\t%s\t%s\t%s\t%.10g\t%.10g\t%.10g\t%.10g\t%s",
                     (int)r->id, (int)r->parent, (int)r->enabled, r->role, r->name,
                     r->state, r->value, r->text, r->x, r->y, r->w, r->h, r->kind);
    if (n < 0 || n >= cap) {
        return -1;
    }
    return (int32_t)n;
}

/* 窗口原点槽（AT-SPI Component 的屏幕坐标用）：MoonBit 每帧报当前窗客户区
 * 原点的物理像素坐标；快照矩形是窗口坐标，屏幕坐标 = 原点 + 矩形。 */
static double g_a11y_win_x = 0.0;
static double g_a11y_win_y = 0.0;

void wm_a11y_set_window_origin(double x, double y) {
    g_a11y_win_x = x;
    g_a11y_win_y = y;
}

double wm_a11y_window_origin_x(void) {
    return g_a11y_win_x;
}

double wm_a11y_window_origin_y(void) {
    return g_a11y_win_y;
}

/* ================= 读屏焦点通道 + 事件上行（AX 通知） =================
 * 焦点：MoonBit 每帧报当前焦点控件 id（0 = 无），读屏据此答
 * 「焦点元素是谁」（mac accessibilityFocusedUIElement 等）。
 * 事件上行：快照内容变了 / 焦点换了，由 MoonBit 调 notify，平台臂把
 * 「该重新读了」发给读屏（mac 发 NSAccessibilityLayoutChanged /
 * FocusedUIElementChanged；Win/GTK 无对位物，计数照记供用例观察）。
 * 快照表是进程级单表，通知按「发布内容与上次不同」判，不过窗细分——
 * 单窗应用（绝对多数）完全正确，多窗最多重读几次，无害。 */

static int32_t g_a11y_focus = 0;
static int32_t g_a11y_layout_notifies = 0;
static int32_t g_a11y_focus_notifies = 0;

void wm_a11y_set_focus(int32_t id) {
    g_a11y_focus = id;
}

int32_t wm_a11y_focus(void) {
    return g_a11y_focus;
}

void wm_a11y_notify_layout_changed(void) {
    g_a11y_layout_notifies++;
#if defined(WM_STUB_MAC)
    for (int i = 1; i < WM_MAX_WINDOWS; i++) {
        WMState *s = wm_windows[i];
        if (s == nil || s.view == nil) {
            continue;
        }
        NSAccessibilityPostNotification(s.view,
                                        NSAccessibilityLayoutChangedNotification);
    }
#endif
}

void wm_a11y_notify_focus_changed(void) {
    g_a11y_focus_notifies++;
#if defined(WM_STUB_MAC)
    for (int i = 1; i < WM_MAX_WINDOWS; i++) {
        WMState *s = wm_windows[i];
        if (s == nil || s.view == nil) {
            continue;
        }
        NSAccessibilityPostNotification(s.view,
                                        NSAccessibilityFocusedUIElementChangedNotification);
    }
#endif
}

int32_t wm_a11y_layout_notify_count(void) {
    return g_a11y_layout_notifies;
}

int32_t wm_a11y_focus_notify_count(void) {
    return g_a11y_focus_notifies;
}


/* ================= GPU present 档（L1，三臂共享核心） =================
 * 语义：wm_present 从「Bitmap 拷进后端缓冲 → 下一次 draw/WM_PAINT 里贴」
 * 升级成「Bitmap 上传纹理 → 全屏 textured quad → swapchain present」；
 * GPU 不可用（没 vendor 归档 / 驱动起不来 / 平台没 surface 源）逐字回退
 * 原路径——回退后贴的还是同一份 Bitmap，**逐像素一致**。
 *
 * 三条纪律：
 * ① wgpu 走 dlopen / LoadLibrary（gui 主模块不占链接面；vendor 头经
 *    __has_include 相对取——缺归档整节编译不进，行为恒等于改造前）；
 * ② 探测进程级一次：.so 缺 / 驱动无后端 = 永久缓存不再试；未 ready
 *    （未 realize、0×0、surface 源没就绪）= 臂侧判「可重试」；对象真建不出
 *    / present 回非 Success = 该窗永久回退（方案「fallback 探测粒度」）；
 * ③ GPU 挂上后各臂的贴像素路径**停手**（GTK 的 draw / Win32 的 WM_PAINT /
 *    mac 的 drawRect——两路互相覆盖，adaptation.md 已记的坑）。
 *
 * 每窗只持 surface/上传纹理/暂存/bindgroup（WmL1，文件头定义）；
 * instance/device/queue/管线/采样器/bgl 进程级跨窗复用。v29 future 风格
 * API（2026-11-04 本机预实证口径）：adapter/device 经回调拿
 * （AllowSpontaneous + wgpuInstanceProcessEvents 泵）。上传纹理
 * BGRA8Unorm——MoonBit 位图是 ARGB32（内存字节 B,G,R,A），与三平台地表
 * 格式同字节序，**零转换**；nearest 采样 1:1 保回退逐像素一致。 */

#if defined(__has_include)
#if __has_include("../../modules/gui-gpu/vendor/include/webgpu/webgpu.h")
#define MNG_L1_WGPU_REAL 1
#include "../../modules/gui-gpu/vendor/include/webgpu/webgpu.h"
#endif
#endif

#if defined(MNG_L1_WGPU_REAL)

// ---- 诊断口：NATIVEGUI_GPU_LOG=1 时往 stderr 打 L1 关键拍 ----
// （探测结论、首窗挂上；门控同 NATIVEGUI_LAYOUT_LOG 一族）
static int l1_log_on(void) {
  const char *env = getenv("NATIVEGUI_GPU_LOG");
  return env != NULL && env[0] != 0 && strcmp(env, "0") != 0;
}

// NATIVEGUI_L1=0 显式禁 GPU present 档（诊断/自救口，同 NATIVEGUI_GPU_LOG
// 一族）：虚拟机/驱动栈上 swapchain 可能「present 报成功但屏不更新」——
// 整窗冻在首帧、而输入与状态照常。设 0 强制走 CPU 贴帧路径。
static int l1_env_disabled(void) {
  const char *env = getenv("NATIVEGUI_L1");
  return env != NULL && strcmp(env, "0") == 0;
}

static void l1_log(const char *fmt, ...) {
  char buf[512];
  va_list ap;
  va_start(ap, fmt);
  vsnprintf(buf, sizeof buf, fmt, ap);
  va_end(ap);
  if (l1_log_on()) {
    // LOG_FILE 改道后 stderr 落 NUL（两流同文件 UCRT 必撞 sharing violation），
    // 诊断走 stdout 流随日志落盘；未改道场景 stdout 本就是终端/管道，等价
    fputs("NATIVEGUI_GPU_LOG: ", stdout);
    fputs(buf, stdout);
    fputc('\n', stdout);
    fflush(stdout);
  }
  // 取证档（NATIVEGUI_CRASH_LOG=1）也落一份：GUI 子系统进程没有终端，
  // stderr 在 PowerShell 里还会因环境变量大小写重名而无法重定向
  wm_crash_note(buf);
}

// ---- wgpu 函数指针表（PFN typedef 取 vendor 头，不手抄签名） ----
#define MNG_L1_FN(name) static WGPUProc##name p_wgpu##name = NULL;
MNG_L1_FN(CreateInstance)
MNG_L1_FN(InstanceCreateSurface)
MNG_L1_FN(InstanceRequestAdapter)
MNG_L1_FN(InstanceProcessEvents)
MNG_L1_FN(AdapterRequestDevice)
MNG_L1_FN(AdapterGetInfo)
MNG_L1_FN(AdapterInfoFreeMembers)
MNG_L1_FN(DeviceGetQueue)
MNG_L1_FN(DeviceCreateBuffer)
MNG_L1_FN(DeviceCreateTexture)
MNG_L1_FN(DeviceCreateShaderModule)
MNG_L1_FN(DeviceCreateRenderPipeline)
MNG_L1_FN(DeviceCreateSampler)
MNG_L1_FN(DeviceCreateBindGroup)
MNG_L1_FN(DeviceCreateCommandEncoder)
MNG_L1_FN(QueueWriteTexture)
MNG_L1_FN(CommandEncoderBeginRenderPass)
MNG_L1_FN(CommandEncoderFinish)
MNG_L1_FN(RenderPassEncoderSetPipeline)
MNG_L1_FN(RenderPassEncoderSetBindGroup)
MNG_L1_FN(RenderPassEncoderDraw)
MNG_L1_FN(RenderPassEncoderEnd)
MNG_L1_FN(QueueSubmit)
MNG_L1_FN(TextureCreateView)
MNG_L1_FN(RenderPipelineGetBindGroupLayout)
MNG_L1_FN(SurfaceConfigure)
MNG_L1_FN(SurfaceGetCurrentTexture)
MNG_L1_FN(SurfaceGetCapabilities)
MNG_L1_FN(SurfaceCapabilitiesFreeMembers)
MNG_L1_FN(SurfacePresent)
MNG_L1_FN(BindGroupRelease)
MNG_L1_FN(BufferRelease)
MNG_L1_FN(TextureViewRelease)
MNG_L1_FN(TextureRelease)
MNG_L1_FN(SurfaceRelease)
MNG_L1_FN(CommandBufferRelease)
MNG_L1_FN(CommandEncoderRelease)
MNG_L1_FN(RenderPassEncoderRelease)

// ---- 进程级状态：库句柄 + 探测结果 + 跨窗复用对象 ----
static void *g_l1_lib;
static int g_l1_probed;
static int g_l1_ok;
static WGPUInstance g_l1_inst;
static WGPUDevice g_l1_device;
static WGPUQueue g_l1_queue;
static WGPURenderPipeline g_l1_pipeline;
static WGPUSampler g_l1_sampler;
static WGPUBindGroupLayout g_l1_bgl;
static char g_l1_missing[160];

// ---- dlopen 层（POSIX dlopen / Win32 LoadLibrary；与 gui-gpu 的
// probe.c、triangle.c 同户型——跨模块不复用 C，各写一份、注释互引） ----
#if defined(_WIN32)
static void *l1_dlopen(const char *p) {
  return (void *)LoadLibraryA(p);
}
static void *l1_dlsym(void *h, const char *n) {
  return (void *)GetProcAddress((HMODULE)h, n);
}
#else
#include <dlfcn.h>
#include <unistd.h> // getcwd（仓库布局候选）
static void *l1_dlopen(const char *p) {
  return dlopen(p, RTLD_NOW | RTLD_LOCAL);
}
static void *l1_dlsym(void *h, const char *n) {
  return dlsym(h, n);
}
#endif

// 库名按平台取 vendor 归档的实际产物：Windows dll / Linux .so / mac .dylib
// （Windows 产物无 lib 前缀；漏了这条 Windows 上候选整链落空）。
#if defined(_WIN32)
#define L1_LIB_BASE "wgpu_native.dll"
#elif defined(__APPLE__)
#define L1_LIB_BASE "libwgpu_native.dylib"
#else
#define L1_LIB_BASE "libwgpu_native.so"
#endif

// 发布包分层形态候选：<exe 目录>/lib/<lib>——collect_bin 的 bin/ + lib/ 布局。
// Windows 档；POSIX 发布形态是 .app 与系统安装，不加这级。拼出完整候选路径
// 返回 1；exe 路径取不到返回 0（与 probe.c / wgpu_core.c 同口径）。
#if defined(_WIN32)
static int l1_exe_lib_candidate(char *out, size_t cap, const char *name) {
  char exe[1024];
  DWORD n = GetModuleFileNameA(NULL, exe, (DWORD)sizeof exe);
  if (n <= 0 || n >= (DWORD)sizeof exe) {
    return 0;
  }
  char *slash = strrchr(exe, '\\');
  char *fslash = strrchr(exe, '/');
  if (fslash && (!slash || fslash > slash)) {
    slash = fslash;
  }
  if (!slash) {
    return 0;
  }
  *slash = 0;
  return snprintf(out, cap, "%s/lib/%s", exe, name) < (int)cap;
}
#endif

// 候选序与 gui-gpu 的 probe.c / wgpu_core.c 一致：环境变量 → exe 目录 lib/ 档
// （Windows）→ vendor 相对路径
// → 仓库布局逐级向上 → 系统名（dlopen/LoadLibrary 试错，不需要 stat；发行的
// 应用走不到仓库布局那两级，裸名走平台搜索序——Windows 把 dll 放 exe 旁即可）。
static int l1_load_lib(void) {
  if (g_l1_lib) {
    return 1;
  }
  const char *env = getenv("MNG_WGPU_LIB");
  // 显式关闭档：off/0/none 不再尝试任何候选，L1 永久回退 CPU 路径。
  // wgpu-native 对 configure 的校验失败是进程级 panic（桩侧拦不住），无 GPU
  // 的 CI runner（xvfb 软渲染队列族不兼容实测炸过）与用户排障都靠这个关。
  if (env && (!strcmp(env, "off") || !strcmp(env, "0") || !strcmp(env, "none"))) {
    snprintf(g_l1_missing, sizeof g_l1_missing, "MNG_WGPU_LIB=%s（显式关闭 L1）", env);
    return 0;
  }
  if (env && env[0]) {
    g_l1_lib = l1_dlopen(env);
  }
  // 发布包形态候选：<exe 目录>/lib/<lib>——env 之后、仓库相对档之前
#if defined(_WIN32)
  if (!g_l1_lib) {
    char cand[1200];
    if (l1_exe_lib_candidate(cand, sizeof cand, L1_LIB_BASE)) {
      g_l1_lib = l1_dlopen(cand);
    }
  }
#endif
  if (!g_l1_lib) {
    g_l1_lib = l1_dlopen("vendor/lib/" L1_LIB_BASE);
  }
  if (!g_l1_lib) {
    g_l1_lib = l1_dlopen("vendor/" L1_LIB_BASE);
  }
  // 仓库布局候选：从 cwd 逐级向上找 <anc>/vendor/lib/<lib> 与
  // <anc>/modules/gui-gpu/vendor/lib/<lib>——应用从 examples/<name> 或仓库根
  // 跑都能找到模块 vendor。三平台同形：Windows 取 cwd 用 GetCurrentDirectoryA
  // （POSIX 用 getcwd），LoadLibraryA 接受 '/' 作分隔符。
  if (!g_l1_lib) {
    char anc[1024];
    int have_cwd = 0;
#if defined(_WIN32)
    DWORD wn = GetCurrentDirectoryA((DWORD)sizeof anc, anc);
    have_cwd = (wn > 0 && wn < (DWORD)sizeof anc);
#else
    have_cwd = (getcwd(anc, sizeof anc) != NULL);
#endif
    if (have_cwd) {
      for (int hop = 0; hop < 16 && !g_l1_lib; hop++) {
        char cand[1200];
        snprintf(cand, sizeof cand, "%s/vendor/lib/%s", anc, L1_LIB_BASE);
        g_l1_lib = l1_dlopen(cand);
        if (!g_l1_lib) {
          snprintf(cand, sizeof cand, "%s/modules/gui-gpu/vendor/lib/%s", anc,
                   L1_LIB_BASE);
          g_l1_lib = l1_dlopen(cand);
        }
        char *slash = strrchr(anc, '/');
#if defined(_WIN32)
        // Windows cwd 用反斜杠：取两种分隔符里更靠右的那个；截到盘符根
        // （如 "D:"）就停，别把盘符再截成空串
        char *bslash = strrchr(anc, '\\');
        if (!slash || (bslash && bslash > slash)) {
          slash = bslash;
        }
#endif
        if (!slash || slash == anc || (size_t)(slash - anc) <= 2) {
          break;
        }
        *slash = 0;
      }
    }
  }
  if (!g_l1_lib) {
    g_l1_lib = l1_dlopen(L1_LIB_BASE);
  }
  if (!g_l1_lib) {
    snprintf(g_l1_missing, sizeof g_l1_missing, "wgpu 库装载失败（L1 回退原路径）");
    return 0;
  }
  return 1;
}

static int l1_load_syms(void) {
#define MNG_L1_LOAD(name)                                         \
  do {                                                            \
    p_wgpu##name = (WGPUProc##name)l1_dlsym(g_l1_lib, "wgpu" #name); \
    if (!p_wgpu##name) {                                          \
      snprintf(g_l1_missing, sizeof g_l1_missing,                 \
               "wgpu 库缺符号 wgpu" #name "（L1 回退原路径）");   \
      return 0;                                                   \
    }                                                             \
  } while (0)
  MNG_L1_LOAD(CreateInstance);
  MNG_L1_LOAD(InstanceCreateSurface);
  MNG_L1_LOAD(InstanceRequestAdapter);
  MNG_L1_LOAD(InstanceProcessEvents);
  MNG_L1_LOAD(AdapterRequestDevice);
  MNG_L1_LOAD(DeviceGetQueue);
  MNG_L1_LOAD(DeviceCreateBuffer);
  MNG_L1_LOAD(DeviceCreateTexture);
  MNG_L1_LOAD(DeviceCreateShaderModule);
  MNG_L1_LOAD(DeviceCreateRenderPipeline);
  MNG_L1_LOAD(DeviceCreateSampler);
  MNG_L1_LOAD(DeviceCreateBindGroup);
  MNG_L1_LOAD(DeviceCreateCommandEncoder);
  MNG_L1_LOAD(QueueWriteTexture);
  MNG_L1_LOAD(CommandEncoderBeginRenderPass);
  MNG_L1_LOAD(CommandEncoderFinish);
  MNG_L1_LOAD(RenderPassEncoderSetPipeline);
  MNG_L1_LOAD(RenderPassEncoderSetBindGroup);
  MNG_L1_LOAD(RenderPassEncoderDraw);
  MNG_L1_LOAD(RenderPassEncoderEnd);
  MNG_L1_LOAD(QueueSubmit);
  MNG_L1_LOAD(TextureCreateView);
  MNG_L1_LOAD(RenderPipelineGetBindGroupLayout);
  MNG_L1_LOAD(SurfaceConfigure);
  MNG_L1_LOAD(SurfaceGetCurrentTexture);
  MNG_L1_LOAD(SurfacePresent);
  // 能力查询/结构释放按可选符号加载：老库没有时按平台保守选档，不整体回退 L1
  p_wgpuSurfaceGetCapabilities =
      (WGPUProcSurfaceGetCapabilities)l1_dlsym(g_l1_lib,
                                               "wgpuSurfaceGetCapabilities");
  p_wgpuSurfaceCapabilitiesFreeMembers =
      (WGPUProcSurfaceCapabilitiesFreeMembers)l1_dlsym(
          g_l1_lib, "wgpuSurfaceCapabilitiesFreeMembers");
  // 适配器型号查询同按可选：老库没有时型号按未知处理，环境闸兜底
  p_wgpuAdapterGetInfo =
      (WGPUProcAdapterGetInfo)l1_dlsym(g_l1_lib, "wgpuAdapterGetInfo");
  p_wgpuAdapterInfoFreeMembers =
      (WGPUProcAdapterInfoFreeMembers)l1_dlsym(g_l1_lib,
                                               "wgpuAdapterInfoFreeMembers");
  MNG_L1_LOAD(BindGroupRelease);
  MNG_L1_LOAD(BufferRelease);
  MNG_L1_LOAD(TextureViewRelease);
  MNG_L1_LOAD(TextureRelease);
  MNG_L1_LOAD(SurfaceRelease);
  MNG_L1_LOAD(CommandBufferRelease);
  MNG_L1_LOAD(CommandEncoderRelease);
  MNG_L1_LOAD(RenderPassEncoderRelease);
#undef MNG_L1_LOAD
  return 1;
}

// ---- future 风格回调（AllowSpontaneous：ProcessEvents 里触发） ----
static volatile int l1_ad_got;
static WGPURequestAdapterStatus l1_ad_status;
static WGPUAdapter l1_adapter;
static void l1_on_adapter(WGPURequestAdapterStatus status, WGPUAdapter adapter,
                          WGPUStringView message, void *u1, void *u2) {
  (void)message;
  (void)u1;
  (void)u2;
  l1_ad_status = status;
  l1_adapter = adapter;
  l1_ad_got = 1;
}

static volatile int l1_dev_got;
static WGPURequestDeviceStatus l1_dev_status;
static void l1_on_device(WGPURequestDeviceStatus status, WGPUDevice device,
                         WGPUStringView message, void *u1, void *u2) {
  (void)message;
  (void)u1;
  (void)u2;
  l1_dev_status = status;
  g_l1_device = device;
  l1_dev_got = 1;
}

// 轮询泵：自发回调只在 ProcessEvents 里触发，1ms 步进等到置位或超时。
static int l1_pump(WGPUInstance inst, volatile int *flag, int max_ms) {
  int waited = 0;
  while (!*flag && waited < max_ms) {
    p_wgpuInstanceProcessEvents(inst);
    if (*flag) {
      return 1;
    }
#if defined(_WIN32)
    Sleep(1);
#else
    usleep(1000);
#endif
    waited += 1;
  }
  return *flag ? 1 : 0;
}

static WGPUStringView l1_sv(const char *s) {
  WGPUStringView v;
  v.data = s;
  v.length = strlen(s);
  return v;
}

// 全屏 textured quad：无顶点缓冲，三个顶点覆盖 NDC（大三角形技巧），
// UV 越界靠 ClampToEdge；采样上传纹理（位图 BGRA8Unorm）。
static const char L1_WGSL[] =
    "struct VOut {\n"
    "  @builtin(position) pos : vec4f,\n"
    "  @location(0) uv : vec2f,\n"
    "}\n"
    "@group(0) @binding(1) var tx : texture_2d<f32>;\n"
    "@group(0) @binding(0) var samp : sampler;\n"
    "@vertex fn vs_main(@builtin(vertex_index) i : u32) -> VOut {\n"
    "  var p = array<vec2f, 3>(vec2f(-1.0, -3.0), vec2f(-1.0, 1.0), vec2f(3.0, 1.0));\n"
    "  var t = array<vec2f, 3>(vec2f(0.0, 2.0), vec2f(0.0, 0.0), vec2f(2.0, 0.0));\n"
    "  var out : VOut;\n"
    "  out.pos = vec4f(p[i], 0.0, 1.0);\n"
    "  out.uv = t[i];\n"
    "  return out;\n"
    "}\n"
    "@fragment fn fs_main(in : VOut) -> @location(0) vec4f {\n"
    "  return textureSampleLevel(tx, samp, in.uv, 0.0);\n"
    "}\n";

// ---- 进程级探测（一次；instance/device/queue/管线/采样器/bgl 跨窗复用） ----

#if defined(_WIN32)
// 虚拟机 / 虚拟显卡环境不启用 GPU 档：此类环境（QEMU/KVM GPU-PV 等）实测
// surface 一经 Configure 后的重配与释放在 wgpu 内部 panic 且不可捕获（见
// windows.md 2026-11-21 定案），而 VM 里 CPU 路径足够。识别走显示适配器
// 名关键词，保守匹配——漏一个新虚拟化平台只是多一层运行时回退兜底。
static int l1_on_virtual_gpu(void) {
  // 第一层：CPUID hypervisor 位（leaf 1 ECX bit 31）——任何 hypervisor
  // 下都置位，不依赖显卡命名
  int regs[4];
  __cpuid(regs, 1);
  if ((regs[2] & (1 << 31)) != 0) {
    l1_log("CPUID hypervisor 位置位——虚拟化环境，GPU 档不启用");
    return 1;
  }
  // 第二层：适配器名关键词兜底（直通/嵌套虚拟化下 hypervisor 位可能不可见）
  DISPLAY_DEVICEW dd;
  int i = 0;
  while (1) {
    memset(&dd, 0, sizeof dd);
    dd.cb = sizeof dd;
    if (!EnumDisplayDevicesW(NULL, i, &dd, 0)) {
      break;
    }
    wchar_t *n = dd.DeviceString;
    if (wcsstr(n, L"Virtual") != NULL || wcsstr(n, L"VMware") != NULL ||
        wcsstr(n, L"QEMU") != NULL || wcsstr(n, L"QXL") != NULL ||
        wcsstr(n, L"Red Hat") != NULL || wcsstr(n, L"VBox") != NULL ||
        wcsstr(n, L"Hyper-V") != NULL || wcsstr(n, L"Parallels") != NULL ||
        wcsstr(n, L"Virtio") != NULL || wcsstr(n, L"Basic Render") != NULL ||
        wcsstr(n, L"Basic Display") != NULL) {
      char narrow[160];
      WideCharToMultiByte(CP_UTF8, 0, n, -1, narrow, (int)sizeof narrow, NULL, NULL);
      l1_log("虚拟显卡（%s）——GPU 档不启用，走 CPU 路径", narrow);
      return 1;
    }
    i++;
  }
  return 0;
}
#elif defined(__linux__)
// Linux 同一条闸（deepin 20.9 VMware 真机崩溃补齐，2026-11-22）：VM 里的
// Vulkan 多为 lavapipe 软件实现，adapter 枚举得到、整链探通，但 X11 surface
// 不支持其队列族——configure 在 wgpu 内部校验 panic，进程级 abort 拦不住。
// VM 里 CPU 路径足够，与 Windows 定案同口径。
static int l1_file_has(const char *path, const char *needle) {
  FILE *f = fopen(path, "r");
  if (f == NULL) {
    return 0;
  }
  char line[512];
  while (fgets(line, sizeof line, f) != NULL) {
    if (strstr(line, needle) != NULL) {
      fclose(f);
      return 1;
    }
  }
  fclose(f);
  return 0;
}

static int l1_on_virtual_gpu(void) {
  // 第一层：/proc/cpuinfo 的 hypervisor 标志（x86 上 QEMU/KVM/VMware/VBox
  // 全置位）；容器读到的是宿主机档案——物理机宿主不受影响
  if (l1_file_has("/proc/cpuinfo", "hypervisor")) {
    l1_log("cpuinfo hypervisor 标志在——虚拟化环境，GPU 档不启用");
    return 1;
  }
  // 第二层：DMI 厂商/产品名关键词兜底（嵌套虚拟化等标志位不可见的形态）
  static const char *dmi_files[] = {
      "/sys/class/dmi/id/sys_vendor",
      "/sys/class/dmi/id/product_name",
      "/sys/class/dmi/id/board_vendor",
      NULL,
  };
  static const char *keys[] = {
      "VMware", "QEMU",    "KVM", "VirtualBox", "VBox",
      "Xen",    "Hyper-V", "Parallels", "Virtio", "BHYVE",
      NULL,
  };
  char buf[512];
  for (int i = 0; dmi_files[i]; i++) {
    FILE *f = fopen(dmi_files[i], "r");
    if (f == NULL) {
      continue;
    }
    if (fgets(buf, sizeof buf, f) != NULL) {
      for (int k = 0; keys[k]; k++) {
        if (strstr(buf, keys[k]) != NULL) {
          fclose(f);
          l1_log("DMI 命中 %s（%s）——GPU 档不启用，走 CPU 路径", keys[k],
                 dmi_files[i]);
          return 1;
        }
      }
    }
    fclose(f);
  }
  return 0;
}
#endif

// 段 A：装载符号 + instance + adapter。0 = 失败（g_l1_missing 已写原因）。
static int l1_probe_adapter(void) {
  if (!l1_load_lib() || !l1_load_syms()) {
    return 0;
  }
  WGPUInstanceDescriptor idesc;
  memset(&idesc, 0, sizeof idesc);
  g_l1_inst = p_wgpuCreateInstance(&idesc);
  if (g_l1_inst == NULL) {
    snprintf(g_l1_missing, sizeof g_l1_missing, "wgpuCreateInstance 失败");
    return 0;
  }
  // adapter（future：回调 + 泵）
  WGPURequestAdapterCallbackInfo acb;
  memset(&acb, 0, sizeof acb);
  acb.mode = WGPUCallbackMode_AllowSpontaneous;
  acb.callback = l1_on_adapter;
  WGPURequestAdapterOptions aopt;
  memset(&aopt, 0, sizeof aopt);
  l1_ad_got = 0;
  (void)p_wgpuInstanceRequestAdapter(g_l1_inst, &aopt, acb);
  if (!l1_pump(g_l1_inst, &l1_ad_got, 5000) ||
      l1_ad_status != WGPURequestAdapterStatus_Success || l1_adapter == NULL) {
    snprintf(g_l1_missing, sizeof g_l1_missing,
             "RequestAdapter 未成功（驱动无可用后端？）");
    return 0;
  }
  return 1;
}

// ---- 适配器型号读取与分档：环境闸的主判据换成显卡本身 ----
// 型号是硬件显卡就放行，型号是虚拟/软件渲染就拦下，型号未知才轮到 CPU 侧
// 环境闸（l1_on_virtual_gpu）。背景：物理机开 Hyper-V / 内核隔离 / WSL2 时
// CPUID hypervisor 位同样置位，按位拦会把真机误判成虚拟机（native-env
// vm.mbt 已记「裸机误报头号来源」并特判；2026-11-25 Windows 真机 components
// 实测 GPU 档被它挡住，任务管理器应用名下无 GPU 引擎）。
static char g_l1_adapter_desc[160];
static int g_l1_adapter_kind; // 0 未知 1 硬件 2 虚拟或软件渲染
static int g_l1_adapter_backend; // WGPUBackendType 原值，诊断用
static int g_l1_adapter_type;    // WGPUAdapterType 原值，诊断用

static char l1_lower_ch(char c) {
  return (c >= 'A' && c <= 'Z') ? (char)(c - 'A' + 'a') : c;
}

// 型号串里找关键词（ASCII 大小写不敏感的子串匹配）
static int l1_desc_has(const char *kw) {
  size_t klen = strlen(kw);
  if (klen == 0) {
    return 0;
  }
  for (const char *h = g_l1_adapter_desc; *h; h++) {
    size_t i = 0;
    while (i < klen && h[i] &&
           l1_lower_ch(h[i]) == l1_lower_ch(kw[i])) {
      i++;
    }
    if (i == klen) {
      return 1;
    }
    if (!h[i]) {
      break;
    }
  }
  return 0;
}

// 关键词表与 l1_on_virtual_gpu 的适配器名表同源；软件渲染各家的名字一并收
static const char *const l1_adapter_virtual_kw[] = {
    "virtual", "vmware", "qemu", "qxl", "red hat", "vbox", "virtualbox",
    "hyper-v", "parallels", "virtio", "basic render", "basic display",
    "llvmpipe", "lavapipe", "swiftshader", "software", NULL,
};
static const char *const l1_adapter_hw_kw[] = {
    "nvidia", "geforce", "quadro", "amd", "radeon", "intel", "arc", "iris",
    "uhd", "apple", "adreno", "snapdragon", "qualcomm", NULL,
};

static void l1_read_adapter_info(void) {
  if (p_wgpuAdapterGetInfo == NULL || l1_adapter == NULL) {
    return; // 老库或无 adapter：型号未知，环境闸兜底
  }
  WGPUAdapterInfo info;
  memset(&info, 0, sizeof info);
  if (p_wgpuAdapterGetInfo(l1_adapter, &info) != WGPUStatus_Success) {
    return;
  }
  g_l1_adapter_backend = (int)info.backendType;
  g_l1_adapter_type = (int)info.adapterType;
  // 描述串优先，空则退设备名、再退厂商串
  const WGPUStringView *pick = &info.description;
  if (pick->data == NULL || pick->length == 0) {
    pick = &info.device;
  }
  if (pick->data == NULL || pick->length == 0) {
    pick = &info.vendor;
  }
  if (pick->data != NULL && pick->length > 0) {
    size_t n = pick->length;
    if (n >= sizeof g_l1_adapter_desc) {
      n = sizeof g_l1_adapter_desc - 1;
    }
    memcpy(g_l1_adapter_desc, pick->data, n);
    g_l1_adapter_desc[n] = 0;
  }
  if (p_wgpuAdapterInfoFreeMembers != NULL) {
    p_wgpuAdapterInfoFreeMembers(info);
  }
  if (info.adapterType == WGPUAdapterType_CPU) {
    g_l1_adapter_kind = 2;
    return;
  }
  for (int i = 0; l1_adapter_virtual_kw[i]; i++) {
    if (l1_desc_has(l1_adapter_virtual_kw[i])) {
      g_l1_adapter_kind = 2;
      return;
    }
  }
  for (int i = 0; l1_adapter_hw_kw[i]; i++) {
    if (l1_desc_has(l1_adapter_hw_kw[i])) {
      g_l1_adapter_kind = 1;
      return;
    }
  }
}

// 段 B：device / queue / 管线 / 采样器 / bind group layout。
static void l1_probe_device(void) {
  // device（future 同款）
  WGPURequestDeviceCallbackInfo dcb;
  memset(&dcb, 0, sizeof dcb);
  dcb.mode = WGPUCallbackMode_AllowSpontaneous;
  dcb.callback = l1_on_device;
  WGPUDeviceDescriptor ddesc;
  memset(&ddesc, 0, sizeof ddesc);
  l1_dev_got = 0;
  (void)p_wgpuAdapterRequestDevice(l1_adapter, &ddesc, dcb);
  if (!l1_pump(g_l1_inst, &l1_dev_got, 5000) ||
      l1_dev_status != WGPURequestDeviceStatus_Success || g_l1_device == NULL) {
    snprintf(g_l1_missing, sizeof g_l1_missing, "RequestDevice 未成功");
    return;
  }
  g_l1_queue = p_wgpuDeviceGetQueue(g_l1_device);
  if (g_l1_queue == NULL) {
    snprintf(g_l1_missing, sizeof g_l1_missing, "DeviceGetQueue 失败");
    return;
  }
  // shader + 管线（nearest 采样 + ClampToEdge）
  WGPUShaderSourceWGSL wsrc;
  memset(&wsrc, 0, sizeof wsrc);
  wsrc.chain.sType = WGPUSType_ShaderSourceWGSL;
  wsrc.code = l1_sv(L1_WGSL);
  WGPUShaderModuleDescriptor smd;
  memset(&smd, 0, sizeof smd);
  smd.nextInChain = &wsrc.chain;
  WGPUShaderModule mod = p_wgpuDeviceCreateShaderModule(g_l1_device, &smd);
  if (mod == NULL) {
    snprintf(g_l1_missing, sizeof g_l1_missing, "WGSL 着色器创建失败");
    return;
  }
  WGPUColorTargetState ct;
  memset(&ct, 0, sizeof ct);
  ct.format = WGPUTextureFormat_BGRA8Unorm;
  ct.writeMask = WGPUColorWriteMask_All;
  WGPUFragmentState frag;
  memset(&frag, 0, sizeof frag);
  frag.module = mod;
  frag.entryPoint = l1_sv("fs_main");
  frag.targetCount = 1;
  frag.targets = &ct;
  WGPUVertexState vert;
  memset(&vert, 0, sizeof vert);
  vert.module = mod;
  vert.entryPoint = l1_sv("vs_main");
  WGPURenderPipelineDescriptor pd;
  memset(&pd, 0, sizeof pd);
  pd.vertex = vert;
  pd.primitive.topology = WGPUPrimitiveTopology_TriangleList;
  pd.primitive.frontFace = WGPUFrontFace_CCW;
  pd.primitive.cullMode = WGPUCullMode_None;
  pd.multisample.count = 1;
  // C 桩 memset 吃不到头文件默认值：mask 默认应为 0xFFFFFFFF，清零后所有
  // 样本被遮掉，quad 一条像素都不出（clear 仍落 → 整窗黑）
  pd.multisample.mask = 0xFFFFFFFFu;
  pd.fragment = &frag;
  g_l1_pipeline = p_wgpuDeviceCreateRenderPipeline(g_l1_device, &pd);
  if (g_l1_pipeline == NULL) {
    snprintf(g_l1_missing, sizeof g_l1_missing, "渲染管线创建失败");
    return;
  }
  WGPUSamplerDescriptor sd;
  memset(&sd, 0, sizeof sd);
  sd.addressModeU = WGPUAddressMode_ClampToEdge;
  sd.addressModeV = WGPUAddressMode_ClampToEdge;
  sd.addressModeW = WGPUAddressMode_ClampToEdge;
  sd.magFilter = WGPUFilterMode_Nearest;
  sd.minFilter = WGPUFilterMode_Nearest;
  // wgpu v29 校验：lodMaxClamp 与 maxAnisotropy 零值直接 abort（C 桩 memset
  // 清零吃不到头文件默认值 lodMaxClamp=32 / maxAnisotropy=1），与 gui-gpu
  // canvas.c 钉过的同一口径
  sd.lodMinClamp = 0.0;
  sd.lodMaxClamp = 32.0;
  sd.maxAnisotropy = 1;
  g_l1_sampler = p_wgpuDeviceCreateSampler(g_l1_device, &sd);
  if (g_l1_sampler == NULL) {
    snprintf(g_l1_missing, sizeof g_l1_missing, "采样器创建失败");
    return;
  }
  g_l1_bgl = p_wgpuRenderPipelineGetBindGroupLayout(g_l1_pipeline, 0);
  if (g_l1_bgl == NULL) {
    snprintf(g_l1_missing, sizeof g_l1_missing, "取管线 bind group layout 失败");
    return;
  }
  g_l1_ok = 1;
}

// 进程级探测主流程：装 adapter → 读型号分档 → 环境闸 → 建 device。
static void l1_probe(void) {
  if (g_l1_probed) {
    return;
  }
  g_l1_probed = 1;
  g_l1_ok = 0;
  g_l1_missing[0] = 0;
  if (l1_env_disabled()) {
    snprintf(g_l1_missing, sizeof g_l1_missing,
             "NATIVEGUI_L1=0 显式禁用，GPU 档不启用");
    l1_log("L1 探测未过，回退各臂原路径：%s", g_l1_missing);
    return;
  }
  if (!l1_probe_adapter()) {
    l1_log("L1 探测未过，回退各臂原路径：%s",
           g_l1_missing[0] ? g_l1_missing : "原因未记");
    return;
  }
  l1_read_adapter_info();
#if defined(_WIN32) || defined(__linux__)
  // 适配器分档先行：型号是硬件显卡就放行（CPU hypervisor 位不影响——物理机
  // 开 Hyper-V / 内核隔离时也置位）；型号是虚拟/软件渲染就拦下；型号未知才
  // 轮到 CPU 侧环境闸（hypervisor 位 / 虚拟显卡名 / DMI）兜底
  if (g_l1_adapter_kind == 2) {
    snprintf(g_l1_missing, sizeof g_l1_missing,
             "适配器非硬件显卡（%s）——GPU 档不启用", g_l1_adapter_desc);
    l1_log("L1 探测未过，回退各臂原路径：%s", g_l1_missing);
    return;
  }
  if (g_l1_adapter_kind == 0 &&
      (g_gpu_env_gate == 0 ||
       (g_gpu_env_gate < 0 && l1_on_virtual_gpu()))) {
    snprintf(g_l1_missing, sizeof g_l1_missing,
             g_gpu_env_gate == 0 ? "环境判定库判定虚拟化/软渲染，GPU 档不启用"
                                 : "虚拟机环境，GPU 档不启用");
    l1_log("L1 探测未过，回退各臂原路径：%s", g_l1_missing);
    return;
  }
#endif
  l1_probe_device();
  if (g_l1_ok) {
    l1_log("L1 探测通过：窗口呈现可挂 GPU 档（%s，backend=%d type=%d）",
           g_l1_adapter_desc[0] ? g_l1_adapter_desc : "适配器型号未知",
           g_l1_adapter_backend, g_l1_adapter_type);
  } else {
    l1_log("L1 探测未过，回退各臂原路径：%s",
           g_l1_missing[0] ? g_l1_missing : "原因未记");
  }
}

int wm_l1_available(void) {
  l1_probe();
  return g_l1_ok;
}

// ---- 每窗帧对象：释放（不动 surface / on / dead） ----
static void l1_note_set(WmL1 *st, const char *reason) {
  if (st == NULL || reason == NULL) {
    return;
  }
  snprintf(st->note, sizeof st->note, "%s", reason);
}

static void l1_release_frame(WmL1 *st) {
  if (st->bind != NULL) {
    p_wgpuBindGroupRelease(st->bind);
    st->bind = NULL;
  }
  if (st->tex_view != NULL) {
    p_wgpuTextureViewRelease(st->tex_view);
    st->tex_view = NULL;
  }
  if (st->tex != NULL) {
    p_wgpuTextureRelease(st->tex);
    st->tex = NULL;
  }
  st->sw = 0;
  st->sh = 0;
  st->tw = 0;
  st->th = 0;
}

// 配 surface 前选合成 alpha 档：优先 Opaque（不透明窗），surface 不支持时取
// 列表首个——X11 surface 常见 [PreMultiplied, Inherit]，硬给 Opaque 会让
// wgpu 校验直接 panic（Linux 真机崩溃：wgpuSurfaceConfigure Validation Error
// "Requested alpha mode Opaque is not in the list of supported alpha modes"）。
// 能力查询符号不可用（老库）时按平台保守选：X11 用 Inherit，win/mac 用 Opaque。
static WGPUCompositeAlphaMode l1_pick_alpha_mode(WGPUSurface surface) {
  if (p_wgpuSurfaceGetCapabilities != NULL) {
    WGPUSurfaceCapabilities caps;
    memset(&caps, 0, sizeof caps);
    if (p_wgpuSurfaceGetCapabilities(surface, l1_adapter, &caps) ==
        WGPUStatus_Success) {
      WGPUCompositeAlphaMode pick = WGPUCompositeAlphaMode_Opaque;
      int found = 0;
      for (size_t i = 0; i < caps.alphaModeCount; i++) {
        if (caps.alphaModes[i] == WGPUCompositeAlphaMode_Opaque) {
          found = 1;
          break;
        }
      }
      if (!found && caps.alphaModeCount > 0) {
        pick = caps.alphaModes[0];
      }
      if (p_wgpuSurfaceCapabilitiesFreeMembers != NULL) {
        p_wgpuSurfaceCapabilitiesFreeMembers(caps);
      }
      return pick;
    }
  }
#if defined(WM_STUB_GTK)
  return WGPUCompositeAlphaMode_Inherit;
#else
  return WGPUCompositeAlphaMode_Opaque;
#endif
}

// 配 surface（sw/sh = 客户区尺寸）+ 建帧对象（bw/bh = 位图尺寸）。
// 1 = 成；-1 = 真失败（调用方标记该窗永久回退）。
static int l1_bind_frame(WmL1 *st, int sw, int sh, int bw, int bh) {
  // surface 与 adapter 不兼容（典型：软渲染 Vulkan 的队列族不支持呈现）时
  // get_capabilities 先行返回 Error——直接 configure 会在 wgpu-native 内部
  // 校验 panic（进程级 abort，桩侧拦不住）；按纪律②在此判死、永久回退。
  // 能力查询符号缺失（老 vendor 归档）时同样判死：没有防线的 configure
  // 一样会炸，宁可不链 GPU。
  if (p_wgpuSurfaceGetCapabilities == NULL) {
    l1_log("L1: 老库缺 GetCapabilities——无防线，永久回退");
    return -1;
  }
  {
    WGPUSurfaceCapabilities caps;
    memset(&caps, 0, sizeof caps);
    if (p_wgpuSurfaceGetCapabilities(st->surface, l1_adapter, &caps) !=
        WGPUStatus_Success) {
      l1_log("L1: surface 与 adapter 不兼容（capabilities=Error）——永久回退");
      return -1;
    }
    if (p_wgpuSurfaceCapabilitiesFreeMembers != NULL) {
      p_wgpuSurfaceCapabilitiesFreeMembers(caps);
    }
  }
  WGPUSurfaceConfiguration cfg;
  memset(&cfg, 0, sizeof cfg);
  cfg.device = g_l1_device;
  cfg.format = WGPUTextureFormat_BGRA8Unorm;
  cfg.usage = WGPUTextureUsage_RenderAttachment;
  cfg.width = (uint32_t)sw;
  cfg.height = (uint32_t)sh;
  cfg.alphaMode = l1_pick_alpha_mode(st->surface);
  cfg.presentMode = WGPUPresentMode_Fifo;
  wm_crash_mark("l1.cfg", sw, sh);
  p_wgpuSurfaceConfigure(st->surface, &cfg);
  st->sw = sw;
  st->sh = sh;
  // 上传纹理（BGRA8Unorm 与位图字节序一致，零转换）
  WGPUTextureDescriptor td;
  memset(&td, 0, sizeof td);
  td.usage = WGPUTextureUsage_TextureBinding | WGPUTextureUsage_CopyDst;
  td.dimension = WGPUTextureDimension_2D;
  td.size.width = (uint32_t)bw;
  td.size.height = (uint32_t)bh;
  td.size.depthOrArrayLayers = 1;
  td.format = WGPUTextureFormat_BGRA8Unorm;
  td.mipLevelCount = 1;
  td.sampleCount = 1;
  st->tex = p_wgpuDeviceCreateTexture(g_l1_device, &td);
  if (st->tex == NULL) {
    return -1;
  }
  st->tw = bw;
  st->th = bh;
  st->tex_view = p_wgpuTextureCreateView(st->tex, NULL);
  if (st->tex_view == NULL) {
    return -1;
  }
  // bind group：binding 0 = 采样器，binding 1 = 上传纹理视图（与 shader 对齐）
  WGPUBindGroupEntry entries[2];
  memset(entries, 0, sizeof entries);
  entries[0].binding = 0;
  entries[0].sampler = g_l1_sampler;
  entries[1].binding = 1;
  entries[1].textureView = st->tex_view;
  WGPUBindGroupDescriptor bgd;
  memset(&bgd, 0, sizeof bgd);
  bgd.layout = g_l1_bgl;
  bgd.entryCount = 2;
  bgd.entries = entries;
  st->bind = p_wgpuDeviceCreateBindGroup(g_l1_device, &bgd);
  if (st->bind == NULL) {
    return -1;
  }
  return 1;
}

// surface 源描述符暂存：wm_l1_surface_* 建面时把整块源描述符抄进每窗状态
static void l1_stash_source(WmL1 *st, const void *desc, size_t len, int stype) {
  if (len > sizeof st->src_desc) {
    return;
  }
  memcpy(st->src_desc, desc, len);
  st->src_stype = stype;
}

void *wm_l1_surface_xlib(WmL1 *st, void *display, uint64_t window) {
  WGPUSurfaceSourceXlibWindow xsrc;
  memset(&xsrc, 0, sizeof xsrc);
  xsrc.chain.sType = WGPUSType_SurfaceSourceXlibWindow;
  xsrc.display = display;
  xsrc.window = window;
  l1_stash_source(st, &xsrc, sizeof xsrc, WGPUSType_SurfaceSourceXlibWindow);
  WGPUSurfaceDescriptor sdesc;
  memset(&sdesc, 0, sizeof sdesc);
  sdesc.nextInChain = &xsrc.chain;
  return (void *)p_wgpuInstanceCreateSurface(g_l1_inst, &sdesc);
}

void *wm_l1_surface_hwnd(WmL1 *st, void *hinstance, void *hwnd) {
  WGPUSurfaceSourceWindowsHWND wsrc;
  memset(&wsrc, 0, sizeof wsrc);
  wsrc.chain.sType = WGPUSType_SurfaceSourceWindowsHWND;
  wsrc.hinstance = hinstance;
  wsrc.hwnd = hwnd;
  l1_stash_source(st, &wsrc, sizeof wsrc, WGPUSType_SurfaceSourceWindowsHWND);
  WGPUSurfaceDescriptor sdesc;
  memset(&sdesc, 0, sizeof sdesc);
  sdesc.nextInChain = &wsrc.chain;
  return (void *)p_wgpuInstanceCreateSurface(g_l1_inst, &sdesc);
}

void *wm_l1_surface_metal(WmL1 *st, void *layer) {
  WGPUSurfaceSourceMetalLayer msrc;
  memset(&msrc, 0, sizeof msrc);
  msrc.chain.sType = WGPUSType_SurfaceSourceMetalLayer;
  msrc.layer = layer;
  l1_stash_source(st, &msrc, sizeof msrc, WGPUSType_SurfaceSourceMetalLayer);
  WGPUSurfaceDescriptor sdesc;
  memset(&sdesc, 0, sizeof sdesc);
  sdesc.nextInChain = &msrc.chain;
  return (void *)p_wgpuInstanceCreateSurface(g_l1_inst, &sdesc);
}

int wm_l1_window_bind(WmL1 *st, void *surface, int sw, int sh, int bw, int bh) {
  st->surface = surface;
  int r = l1_bind_frame(st, sw, sh, bw, bh);
  if (r == 1) {
    l1_log("窗口呈现挂上 GPU 档（surface %dx%d，位图 %dx%d）", sw, sh, bw, bh);
  }
  return r;
}

// 诊断档（NATIVEGUI_GPU_DEBUG，窗口呈现验收判据）：green=只清绿不画 quad
// （present 可见性）；rainbow=每帧换清屏色（后续 present 不被覆盖）。
// 默认关。
static int l1_debug_mode(void) {
  static int mode = -1;
  if (mode < 0) {
    mode = 0;
    const char *v = getenv("NATIVEGUI_GPU_DEBUG");
    if (v != NULL) {
      if (strcmp(v, "green") == 0) {
        mode = 1;
      } else if (strcmp(v, "rainbow") == 0) {
        mode = 2;
      }
    }
  }
  return mode;
}

// GPU 上屏一帧。1 = 已上屏（或无事可上）；0 = 本帧回退原路径。
// GPU 上屏一帧。1 = 已上屏（或无事可上）；0 = 本帧回退原路径。
// dx/dy/dw/dh = 本帧脏区（物理像素，与位图同坐标；负 = 整帧）——增量上传
// 只写脏区子矩形，纹理其余部分保留上一帧内容（滚动条带帧只传视口条带）。
int wm_l1_window_present(WmL1 *st, const unsigned char *rgba, int bw, int bh,
                         int sw, int sh, int dx, int dy, int dw, int dh) {
  // 诊断档（NATIVEGUI_L1_FORCE_FAIL=1）：只让首次 present 失败一次，用来
  // 验证「失败帧必须回落 CPU 可见」这条路径，而不是静默当成功。默认关。
  {
    static int forced = 0;
    const char *ff = getenv("NATIVEGUI_L1_FORCE_FAIL");
    if (!forced && ff != NULL && ff[0] == '1') {
      forced = 1;
      fprintf(stderr, "L1-FORCED-FAIL\n");
      st->fail_streak = 1;
      return 0;
    }
  }
  // 客户区 0×0（最小化）：没东西可上，当已处理
  if (sw < 1 || sh < 1) {
    return 1;
  }
  wm_crash_mark("l1.frame", sw, sh);
  // 最小化回来过：swapchain 在遮挡期间可能已被丢弃/改了尺寸，先把已配尺寸
  // 打回 0 逼下面走重配（重配是幂等的，代价只有重建帧对象一次）
  if (st->stale) {
    st->stale = 0;
    st->sw = 0;
    st->sh = 0;
  }
  // 尺寸变了（客户区或位图）：释放帧对象重配（surface 不变——同一 native 窗）。
  // Windows 不再「尺寸变化永久回退」——那条兜底是 vendor wgpu 在虚拟显卡栈上
  // 再 Configure 会 panic 才加的（2026-11-21 定案），批 1 探测改按适配器型号
  // 判定后虚拟显卡进不了 GPU 档；真硬件显卡走标准重配（与 mac/Linux 同流）。
  if (st->sw != sw || st->sh != sh || st->tw != bw || st->th != bh) {
    wm_crash_mark("l1.rebind", sw, sh);
    l1_release_frame(st);
    if (l1_bind_frame(st, sw, sh, bw, bh) != 1) {
      l1_note_set(st, "重配失败");
      st->on = 0;
      st->dead = 1;
      return 0;
    }
  }
  // 上传：QueueWriteTexture 直写纹理——无 256 行距对齐、无暂存、无中间拷贝；
  // 脏区（物理像素，负 = 整帧）只写子矩形，纹理其余部分保留上一帧内容
  int ux = 0;
  int uy = 0;
  int uw = bw;
  int uh = bh;
  if (dx >= 0 && dy >= 0 && dw > 0 && dh > 0) {
    ux = dx;
    uy = dy;
    uw = dw;
    uh = dh;
    if (ux > bw) {
      ux = bw;
    }
    if (uy > bh) {
      uy = bh;
    }
    if (ux + uw > bw) {
      uw = bw - ux;
    }
    if (uy + uh > bh) {
      uh = bh - uy;
    }
  }
  if (uw < 1 || uh < 1) {
    return 1; // 脏区裁空：没有可上传的像素
  }
  WGPUTexelCopyTextureInfo up;
  memset(&up, 0, sizeof up);
  up.texture = st->tex;
  up.aspect = WGPUTextureAspect_All;
  up.origin.x = (uint32_t)ux;
  up.origin.y = (uint32_t)uy;
  up.origin.z = 0;
  WGPUTexelCopyBufferLayout lay;
  memset(&lay, 0, sizeof lay);
  // 布局 offset 相对 data 指针：脏区起点已折进指针（rgba + 偏移），
  // 这里必须保持 0——再折一次 wgpu 会按 offset+size 越界校验 panic
  lay.offset = 0;
  lay.bytesPerRow = (uint32_t)bw * 4;
  // 未设步长填哨兵 UINT32_MAX；memset 留下的 0 会被当字面量零校验 abort
  lay.rowsPerImage = WGPU_COPY_STRIDE_UNDEFINED;
  WGPUExtent3D ext;
  ext.width = (uint32_t)uw;
  ext.height = (uint32_t)uh;
  ext.depthOrArrayLayers = 1;
  wm_crash_mark("l1.up", uw, uh);
  p_wgpuQueueWriteTexture(g_l1_queue, &up,
                          rgba + ((size_t)uy * (size_t)bw + (size_t)ux) * 4,
                          ((size_t)(uh - 1) * (size_t)bw + (size_t)uw) * 4,
                          &lay, &ext);
  // 取这一帧的 swapchain 纹理（上传已排队，无需 encoder 兜提交）
  WGPUSurfaceTexture stx;
  memset(&stx, 0, sizeof stx);
  p_wgpuSurfaceGetCurrentTexture(st->surface, &stx);
  wm_crash_mark("l1.tex", (long)stx.status, 0);
  if (stx.status != WGPUSurfaceGetCurrentTextureStatus_SuccessOptimal ||
      stx.texture == NULL) {
    if (stx.status == WGPUSurfaceGetCurrentTextureStatus_Outdated) {
      // 窗口尺寸变了 surface 还没跟上：重配，本帧丢（下一帧补）
      WGPUSurfaceConfiguration cfg;
      memset(&cfg, 0, sizeof cfg);
      cfg.device = g_l1_device;
      cfg.format = WGPUTextureFormat_BGRA8Unorm;
      cfg.usage = WGPUTextureUsage_RenderAttachment;
      cfg.width = (uint32_t)sw;
      cfg.height = (uint32_t)sh;
      cfg.alphaMode = l1_pick_alpha_mode(st->surface);
      cfg.presentMode = WGPUPresentMode_Fifo;
      p_wgpuSurfaceConfigure(st->surface, &cfg);
      st->sw = sw;
      st->sh = sh;
    }
    if (stx.texture != NULL) {
      p_wgpuTextureRelease(stx.texture);
    }
    st->fail_streak++;
    // 连续两帧拿不到 drawable（mac 上首帧窗口未布局时 nextDrawable 为 nil；
    // wgpu 会回非 Optimal）→ 该窗永久回退 CPU 贴帧。
    if (st->fail_streak >= 2) {
      l1_note_set(st, "连续取不到 drawable，GPU 档回退 CPU 贴帧");
      st->dead = 1;
    }
    // 本帧没上屏就必须回 0 让调用方走 CPU 贴帧，不能当成功吞掉：首帧
    // drawable 无效是偶发的（窗口尚未布局），吞掉后既没有像素也不会有
    // 下一次绘制，屏就一直空白（真机：同一个开窗操作时好时坏）。
    return 0;
  }
  st->fail_streak = 0;
  WGPUCommandEncoder enc = p_wgpuDeviceCreateCommandEncoder(g_l1_device, NULL);
  if (enc == NULL) {
    l1_note_set(st, "encoder 建不出");
    st->on = 0;
    st->dead = 1;
    p_wgpuTextureRelease(stx.texture);
    return 0;
  }
  WGPUTextureView view = p_wgpuTextureCreateView(stx.texture, NULL);
  if (view == NULL) {
    // 纹理视图建不出重试也无意义：直接永久回退，本帧交 CPU 贴帧
    l1_note_set(st, "纹理视图建不出，GPU 档回退 CPU 贴帧");
    st->dead = 1;
    p_wgpuCommandEncoderRelease(enc);
    p_wgpuTextureRelease(stx.texture);
    return 0;
  }
  WGPURenderPassColorAttachment att;
  memset(&att, 0, sizeof att);
  att.view = view;
  att.loadOp = WGPULoadOp_Clear;
  att.storeOp = WGPUStoreOp_Store;
  att.depthSlice = WGPU_DEPTH_SLICE_UNDEFINED;
  int dbg = l1_debug_mode();
  if (dbg == 1) { // green：纯绿清屏
    att.clearValue.r = 0.0;
    att.clearValue.g = 1.0;
    att.clearValue.b = 0.0;
    att.clearValue.a = 1.0;
  } else if (dbg == 2) { // rainbow：清屏色随帧循环
    static unsigned dbg_frame = 0;
    double t = (double)(dbg_frame++ % 120u) / 120.0;
    att.clearValue.r = t;
    att.clearValue.g = 1.0 - t;
    att.clearValue.b = t < 0.5 ? t * 2.0 : (1.0 - t) * 2.0;
    att.clearValue.a = 1.0;
  } else {
    att.clearValue.r = 0.0;
    att.clearValue.g = 0.0;
    att.clearValue.b = 0.0;
    att.clearValue.a = 1.0;
  }
  WGPURenderPassDescriptor rp;
  memset(&rp, 0, sizeof rp);
  rp.colorAttachmentCount = 1;
  rp.colorAttachments = &att;
  WGPURenderPassEncoder pass = p_wgpuCommandEncoderBeginRenderPass(enc, &rp);
  if (dbg == 0) { // 诊断档只看 clear 色，不画 quad
    p_wgpuRenderPassEncoderSetPipeline(pass, g_l1_pipeline);
    p_wgpuRenderPassEncoderSetBindGroup(pass, 0, st->bind, 0, NULL);
    p_wgpuRenderPassEncoderDraw(pass, 3, 1, 0, 0);
  }
  p_wgpuRenderPassEncoderEnd(pass);
  p_wgpuRenderPassEncoderRelease(pass);
  WGPUCommandBuffer cb = p_wgpuCommandEncoderFinish(enc, NULL);
  if (cb == NULL) {
    // 命令缓冲建不出同样重试无意义：永久回退，本帧交 CPU 贴帧
    l1_note_set(st, "命令缓冲建不出，GPU 档回退 CPU 贴帧");
    st->dead = 1;
    p_wgpuTextureViewRelease(view);
    p_wgpuCommandEncoderRelease(enc);
    if (stx.texture != NULL) {
      p_wgpuTextureRelease(stx.texture);
    }
    return 0;
  }
  p_wgpuQueueSubmit(g_l1_queue, 1, &cb);
  p_wgpuTextureViewRelease(view);
  p_wgpuCommandBufferRelease(cb);
  p_wgpuCommandEncoderRelease(enc);
  // swapchain 纹理的引用必须活过 Present：中途归零 wgpu 视作「surface 已无
  // 当前纹理」，Present 直接 Error——放行放在 Present 之后（含失败分支）
  WGPUStatus ps = p_wgpuSurfacePresent(st->surface);
  if (stx.texture != NULL) {
    p_wgpuTextureRelease(stx.texture);
  }
  p_wgpuInstanceProcessEvents(g_l1_inst);
  if (ps != WGPUStatus_Success) {
    // 设备/表面丢了：该窗永久回退（本帧也当没上屏）
    l1_note_set(st, "present 失败");
    st->on = 0;
    st->dead = 1;
    return 0;
  }
  return 1;
}

// 重配后立即重放最近一帧（GTK 臂 map / 窗口恢复路径）：尺寸账本清零强制
// 走 surface 重配，再把同一张位图 present 一次——静止内容（hello）恢复后
// 不必等下一次应用绘制；0×0 最小化期间照旧跳过重配，恢复这一拍由这里补上。
int wm_l1_window_repaint(WmL1 *st, const unsigned char *rgba, int bw, int bh,
                         int sw, int sh) {
  if (st->surface == NULL || rgba == NULL || bw < 1 || bh < 1 || sw < 1 ||
      sh < 1) {
    return 0;
  }
  l1_release_frame(st);
  return wm_l1_window_present(st, rgba, bw, bh, sw, sh, -1, -1, -1, -1);
}

void wm_l1_window_drop(WmL1 *st) {
  l1_release_frame(st);
#if !defined(_WIN32)
  if (st->surface != NULL) {
    p_wgpuSurfaceRelease(st->surface);
    st->surface = NULL;
  }
#endif
  st->on = 0;
}

// 状态读数（诊断/演示用，MoonBit 侧 @win.gpu_present_status 消费）：
// 回文 Bytes 按 moonbit_make_bytes 契约（本文件头部声明，签名对齐
// ~/.moon/include/moonbit.h）。
void *wm_l1_gpu_status(void) {
  l1_probe();
  const char *s = g_l1_ok ? "on" : (g_l1_missing[0] ? g_l1_missing : "探测未过");
  int n = (int)strlen(s);
  unsigned char *b = (unsigned char *)moonbit_make_bytes(n, 0);
  if (b != NULL) {
    memcpy(b, s, (size_t)n);
  }
  return b;
}

// 每窗呈现档实时读数：挂上 GPU 给 "gpu"；本窗回退给 "cpu：<本窗原因>"，本窗
// 没记原因再退进程级探测结论；窗口已拆给 "无窗"。PROF 与 GPU 画布页消费。
void *wm_window_present_status(int64_t id) {
  // 槽号越界与空窗判定住各臂 wm_l1_slot 内（占位臂恒 NULL）——本节全臂共享，
  // 不能引臂内常量 WM_MAX_WINDOWS（占位档未定义，bare 容器编归档时露馅）。
  WmL1 *st = wm_l1_slot(id);
  char buf[128];
  const char *s = "无窗";
  if (st != NULL) {
    if (st->on && !st->dead) {
      s = "gpu";
    } else if (st->note[0]) {
      snprintf(buf, sizeof buf, "cpu：%s", st->note);
      s = buf;
    } else {
      l1_probe();
      if (g_l1_missing[0]) {
        snprintf(buf, sizeof buf, "cpu：%s", g_l1_missing);
        s = buf;
      } else {
        s = "cpu";
      }
    }
  }
  int n = (int)strlen(s);
  unsigned char *b = (unsigned char *)moonbit_make_bytes(n, 0);
  if (b != NULL) {
    memcpy(b, s, (size_t)n);
  }
  return b;
}

#else /* 没有 wgpu vendor 头（归档没下载）：整节编译不进，行为恒等于改造前 */

int wm_l1_available(void) {
  return 0;
}
void *wm_l1_surface_xlib(WmL1 *st, void *display, uint64_t window) {
  (void)st;
  (void)display;
  (void)window;
  return NULL;
}
void *wm_l1_surface_hwnd(WmL1 *st, void *hinstance, void *hwnd) {
  (void)st;
  (void)hinstance;
  (void)hwnd;
  return NULL;
}
void *wm_l1_surface_metal(WmL1 *st, void *layer) {
  (void)st;
  (void)layer;
  return NULL;
}
void *wm_l1_gpu_status(void) {
  static const char msg[] = "wgpu vendor 归档缺（gui-gpu 未装），L1 未编译";
  int n = (int)(sizeof msg - 1);
  unsigned char *b = (unsigned char *)moonbit_make_bytes(n, 0);
  if (b != NULL) {
    for (int i = 0; i < n; i++) {
      b[i] = (unsigned char)msg[i];
    }
  }
  return b;
}
void *wm_window_present_status(int64_t id) {
  (void)id;
  static const char msg[] = "cpu：wgpu vendor 归档缺（gui-gpu 未装），L1 未编译";
  int n = (int)(sizeof msg - 1);
  unsigned char *b = (unsigned char *)moonbit_make_bytes(n, 0);
  if (b != NULL) {
    for (int i = 0; i < n; i++) {
      b[i] = (unsigned char)msg[i];
    }
  }
  return b;
}
int wm_l1_window_bind(WmL1 *st, void *surface, int sw, int sh, int bw, int bh) {
  (void)st;
  (void)surface;
  (void)sw;
  (void)sh;
  (void)bw;
  (void)bh;
  return -1;
}
int wm_l1_window_present(WmL1 *st, const unsigned char *rgba, int bw, int bh,
                         int sw, int sh, int dx, int dy, int dw, int dh) {
  (void)st;
  (void)rgba;
  (void)bw;
  (void)bh;
  (void)sw;
  (void)sh;
  (void)dx;
  (void)dy;
  (void)dw;
  (void)dh;
  return 0;
}
int wm_l1_window_repaint(WmL1 *st, const unsigned char *rgba, int bw, int bh,
                         int sw, int sh) {
  (void)st;
  (void)rgba;
  (void)bw;
  (void)bh;
  (void)sw;
  (void)sh;
  return 0;
}
void wm_l1_window_drop(WmL1 *st) {
  (void)st;
}

#endif /* MNG_L1_WGPU_REAL */

#endif /* 语义快照存储：仅实现 TU */
