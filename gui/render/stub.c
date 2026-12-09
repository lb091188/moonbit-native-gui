// MoonBit 原生 GUI 栈渲染层的平台桩：一个文件、按平台分支，对外是 ffi 面那套
// cr_*/img_*/fsw_* 统一 API。
//
//   WM_STUB_CAIRO   → cairo 光栅 + GdkPixbuf 解码真实现（Linux）。仅
//                     scripts/prebuild 钩子 带 -DWM_STUB_CAIRO + pkg-config 头
//                     编进 build/librender_cairo_stub.a；moon 的 native-stub
//                     拿不到 cairo 头路径（link_configs 只有链接期字段，实测
//                     同 G0 探针），所以宏不传的那次编译必须编出空，防与
//                     .a 双定义。
//   其余平台        → 光栅部分占位 no-op（Windows/mac，moon native-stub 编）。
//                     Windows 的真渲染走 render 包的**纯 MoonBit 光栅器**（plan
//                     矩阵定案，零第三方依赖）：运行时探针（cr_begin 返回 0）
//                     探到占位即选纯路径，占位只保链接符号不断。图片解码则是
//                     例外——**Windows 已实装**（W9）：光栅器不负责解码，走
//                     WIC（系统组件）；macOS 仍占位，随 mac 窗口层落地。
//   WM_STUB_LINUX_PLACEHOLDER → Linux 缺 GTK 开发包时的降级占位（prebuild
//                     带此宏编 *_ph.a，见 scripts/prebuild.mbtx），与上面的
//                     占位分支同一份实现；Linux 无宏的 native-stub 编译仍然
//                     落不进任何分支（空 TU 口径不动）。
//
// 像素缓冲归 MoonBit（yue/render 的 Bitmap，ARGB32 预乘布局与
// CAIRO_FORMAT_ARGB32 一致），本层不拥有内存、不 free 数据；PNG 编解码本体
// 在 yue/render/png.mbt（纯 MoonBit），不经本层。

#if defined(_WIN32)
// 占位分支用 fopen/memcpy 等标准名（MSVC 的「安全版」后缀只是告警不改语义），
// 必须在任何标准头之前定义才生效
#define _CRT_SECURE_NO_WARNINGS
#endif

#if defined(WM_STUB_CAIRO)

// Cairo 光栅器桥：在调用方的像素缓冲上建 image surface，转调 cairo 的路径/变换/
// 裁剪/填充描边。缓冲归 MoonBit（yue/render 的 Bitmap，ARGB32 预乘布局与
// CAIRO_FORMAT_ARGB32 一致），本层不拥有内存、不 free 数据。
//
// 会话式句柄：cr_begin 拿缓冲地址建 surface+cr，后续调用都带句柄，cr_end 释放。
// 缓冲在会话期间由 MoonBit 侧持有（#borrow），不会因 GC 回收。

#include <cairo.h>
#include <math.h>
#include <stdint.h>
#include <string.h>

void cr_grad_drop(int64_t pid);

#define CR_MAX 16

// 渲染后端探测：系统 C 光栅(cairo/CoreGraphics)=1,纯 MoonBit 光栅=0。
// 供测试按后端分档(系统库的渐变插值/个别混合模式与 cairo 基准有数值差)。
int cr_available(void) {
  return 1;
}

// 后端细档:1=cairo 2=CoreGraphics 3=Direct2D(0=纯光栅,见占位分支)。
int cr_backend_kind(void) {
  return 1;
}

typedef struct {
  cairo_surface_t *surface;
  cairo_t *cr;
  int in_use;
} CrSlot;

static CrSlot cr_slots[CR_MAX];

int64_t cr_begin(unsigned char *data, int width, int height);

int64_t cr_begin(unsigned char *data, int width, int height) {
  if (data == NULL || width < 1 || height < 1) {
    return 0;
  }
  for (int i = 1; i < CR_MAX; i++) {
    if (!cr_slots[i].in_use) {
      cairo_surface_t *s = cairo_image_surface_create_for_data(
          data, CAIRO_FORMAT_ARGB32, width, height, width * 4);
      if (cairo_surface_status(s) != CAIRO_STATUS_SUCCESS) {
        cairo_surface_destroy(s);
        return 0;
      }
      cairo_t *cr = cairo_create(s);
      if (cairo_status(cr) != CAIRO_STATUS_SUCCESS) {
        cairo_destroy(cr);
        cairo_surface_destroy(s);
        return 0;
      }
      cr_slots[i].surface = s;
      cr_slots[i].cr = cr;
      cr_slots[i].in_use = 1;
      return i;
    }
  }
  return 0;
}

void cr_end(int64_t id) {
  if (id > 0 && id < CR_MAX && cr_slots[id].in_use) {
    cairo_destroy(cr_slots[id].cr);
    cairo_surface_destroy(cr_slots[id].surface); // 只销毁 surface 对象，不碰数据
    memset(&cr_slots[id], 0, sizeof(CrSlot));
  }
}

#define CR_OF(id) \
  ((id) > 0 && (id) < CR_MAX && cr_slots[id].in_use ? cr_slots[id].cr : NULL)

void cr_begin_path(int64_t id) {
  cairo_t *cr = CR_OF(id);
  if (cr) {
    cairo_new_path(cr);
  }
}

void cr_close_path(int64_t id) {
  cairo_t *cr = CR_OF(id);
  if (cr) {
    cairo_close_path(cr);
  }
}

void cr_move_to(int64_t id, double x, double y) {
  cairo_t *cr = CR_OF(id);
  if (cr) {
    cairo_move_to(cr, x, y);
  }
}

void cr_line_to(int64_t id, double x, double y) {
  cairo_t *cr = CR_OF(id);
  if (cr) {
    cairo_line_to(cr, x, y);
  }
}

void cr_bezier_to(int64_t id, double x1, double y1, double x2, double y2,
                  double x3, double y3) {
  cairo_t *cr = CR_OF(id);
  if (cr) {
    cairo_curve_to(cr, x1, y1, x2, y2, x3, y3);
  }
}

void cr_arc(int64_t id, double cx, double cy, double r, double a0, double a1) {
  cairo_t *cr = CR_OF(id);
  if (cr) {
    cairo_arc(cr, cx, cy, r, a0, a1);
  }
}

void cr_fill(int64_t id) {
  cairo_t *cr = CR_OF(id);
  if (cr) {
    cairo_fill(cr);
  }
}

void cr_stroke(int64_t id) {
  cairo_t *cr = CR_OF(id);
  if (cr) {
    cairo_stroke(cr);
  }
}

// 取整规则与纯矩形绘制器一致：+0.5 后向下取整（floor），且**在设备空间**取整
// （CTM 里的平移/缩放会改变设备坐标，用户空间取整后再变换会落在分数像素上产生
// 抗锯齿灰边，与纯实现分岔）。矩形类绘制因此不带抗锯齿；路径绘制才走抗锯齿。
static double cr_snap(double v) {
  return floor(v + 0.5);
}

// 用户矩形 → 设备空间取整矩形；含旋转/斜切（矩阵 off-diagonal 非零）时返回 0，
// 调用方按原样绘制（取整语义对旋转矩形无意义，交给抗锯齿）。
static int cr_rect_device(cairo_t *cr, double x, double y, double w, double h,
                          double *out) {
  cairo_matrix_t m;
  cairo_get_matrix(cr, &m);
  if (m.xy != 0.0 || m.yx != 0.0) {
    return 0;
  }
  double x0 = x, y0 = y, x1 = x + w, y1 = y + h;
  cairo_user_to_device(cr, &x0, &y0);
  cairo_user_to_device(cr, &x1, &y1);
  out[0] = cr_snap(x0);
  out[1] = cr_snap(y0);
  out[2] = cr_snap(x1);
  out[3] = cr_snap(y1);
  return 1;
}

// 用设备坐标填一个整数矩形（临时换单位矩阵，裁剪区与算子不受影响）。
static void cr_fill_device(cairo_t *cr, double x0, double y0, double x1,
                           double y1) {
  if (x1 <= x0 || y1 <= y0) {
    return;
  }
  cairo_save(cr);
  cairo_identity_matrix(cr);
  cairo_rectangle(cr, x0, y0, x1 - x0, y1 - y0);
  cairo_fill(cr);
  cairo_restore(cr);
}

void cr_fill_rect(int64_t id, double x, double y, double w, double h) {
  cairo_t *cr = CR_OF(id);
  if (!cr) {
    return;
  }
  double d[4];
  if (cr_rect_device(cr, x, y, w, h, d)) {
    cr_fill_device(cr, d[0], d[1], d[2], d[3]);
  } else {
    cairo_rectangle(cr, x, y, w, h);
    cairo_fill(cr);
  }
}

// 用户点 → 设备空间取整坐标（描边的内缘用）。
static double cr_snap_dev_x(cairo_t *cr, double x, double y) {
  cairo_user_to_device(cr, &x, &y);
  return cr_snap(x);
}

static double cr_snap_dev_y(cairo_t *cr, double x, double y) {
  cairo_user_to_device(cr, &x, &y);
  return cr_snap(y);
}

void cr_stroke_rect(int64_t id, double x, double y, double w, double h) {
  cairo_t *cr = CR_OF(id);
  if (!cr) {
    return;
  }
  // 内侧描边：与 Painter 同口径（Cairo 的 stroke 是居中，不能直接用）
  double lw = cairo_get_line_width(cr);
  if (lw <= 0.0) {
    return;
  }
  double d[4];
  if (!cr_rect_device(cr, x, y, w, h, d)) {
    cairo_rectangle(cr, x, y, w, h);
    cairo_fill(cr);
    return;
  }
  double ox0 = d[0], oy0 = d[1], ox1 = d[2], oy1 = d[3];
  if (ox1 <= ox0 || oy1 <= oy0) {
    return;
  }
  if (w <= 2.0 * lw || h <= 2.0 * lw) {
    cr_fill_device(cr, ox0, oy0, ox1, oy1);
    return;
  }
  double ix0 = cr_snap_dev_x(cr, x + lw, y);
  double ix1 = cr_snap_dev_x(cr, x + w - lw, y);
  double iy0 = cr_snap_dev_y(cr, x, y + lw);
  double iy1 = cr_snap_dev_y(cr, x, y + h - lw);
  cr_fill_device(cr, ox0, oy0, ox1, iy0);
  cr_fill_device(cr, ox0, iy1, ox1, oy1);
  if (ix0 > ox0) {
    cr_fill_device(cr, ox0, iy0, ix0, iy1);
  }
  if (ix1 < ox1) {
    cr_fill_device(cr, ix1, iy0, ox1, iy1);
  }
}

void cr_set_fill_rgba(int64_t id, int r, int g, int b, int a) {
  cairo_t *cr = CR_OF(id);
  if (cr) {
    cairo_set_source_rgba(cr, r / 255.0, g / 255.0, b / 255.0, a / 255.0);
  }
}

void cr_set_stroke_rgba(int64_t id, int r, int g, int b, int a) {
  // Cairo 只有单一 source：描边前调用方自己切 source，这里与填充同实现
  cr_set_fill_rgba(id, r, g, b, a);
}

void cr_set_line_width(int64_t id, double w) {
  cairo_t *cr = CR_OF(id);
  if (cr) {
    cairo_set_line_width(cr, w);
  }
}

/* W35 line_cap / line_join / dash：Cairo 直连；纯软栅档占位（Painter state
 * 里保留字段，具体描边实现暂未吃这三个参数）。 */
void cr_set_line_cap(int64_t id, int cap) {
  cairo_t *cr = CR_OF(id);
  if (!cr) return;
  cairo_line_cap_t c = (cap == 1) ? CAIRO_LINE_CAP_ROUND
                   : (cap == 2) ? CAIRO_LINE_CAP_SQUARE
                   : CAIRO_LINE_CAP_BUTT;
  cairo_set_line_cap(cr, c);
}

void cr_set_line_join(int64_t id, int join) {
  cairo_t *cr = CR_OF(id);
  if (!cr) return;
  cairo_line_join_t j = (join == 1) ? CAIRO_LINE_JOIN_ROUND
                      : (join == 2) ? CAIRO_LINE_JOIN_BEVEL
                      : CAIRO_LINE_JOIN_MITER;
  cairo_set_line_join(cr, j);
}

void cr_set_dash(int64_t id, const double* dashes, int n, double offset) {
  cairo_t *cr = CR_OF(id);
  if (!cr) return;
  if (n <= 0) {
    cairo_set_dash(cr, NULL, 0, 0.0);
  } else {
    cairo_set_dash(cr, dashes, n, offset);
  }
}

/* 虚线数组的三段式通道（MoonBit 侧逐值 add，末次 end 落 cairo_set_dash）：
 * MoonBit 的 FixedArray[Double] 直传 C 的 ABI 没有先例可依，改走「C 侧暂存 +
 * 逐值写」。单线程 UI 循环内使用，静态暂存区无需加锁；容量 16 段，超出丢弃
 * （虚线图案超过 16 段在观感上已无意义）。 */
#define CR_DASH_MAX 16
static double cr_dash_buf[CR_DASH_MAX];
static int cr_dash_n = 0;

void cr_dash_begin(int64_t id) {
  (void)id;
  cr_dash_n = 0;
}

void cr_dash_add(int64_t id, double v) {
  (void)id;
  if (cr_dash_n < CR_DASH_MAX) {
    cr_dash_buf[cr_dash_n++] = v;
  }
}

void cr_dash_end(int64_t id, double offset) {
  cr_set_dash(id, cr_dash_buf, cr_dash_n, offset);
  cr_dash_n = 0;
}

void cr_save(int64_t id) {
  cairo_t *cr = CR_OF(id);
  if (cr) {
    cairo_save(cr);
  }
}

void cr_restore(int64_t id) {
  cairo_t *cr = CR_OF(id);
  if (cr) {
    cairo_restore(cr);
  }
}

void cr_translate(int64_t id, double dx, double dy) {
  cairo_t *cr = CR_OF(id);
  if (cr) {
    cairo_translate(cr, dx, dy);
  }
}

void cr_scale(int64_t id, double sx, double sy) {
  cairo_t *cr = CR_OF(id);
  if (cr) {
    cairo_scale(cr, sx, sy);
  }
}

void cr_rotate(int64_t id, double rad) {
  cairo_t *cr = CR_OF(id);
  if (cr) {
    cairo_rotate(cr, rad);
  }
}

void cr_clip_rect(int64_t id, double x, double y, double w, double h) {
  cairo_t *cr = CR_OF(id);
  if (!cr) {
    return;
  }
  double d[4];
  int ok = cr_rect_device(cr, x, y, w, h, d);
  if (!ok) {
    cairo_rectangle(cr, x, y, w, h);
    cairo_clip(cr);
    cairo_new_path(cr);
    return;
  }
  // 空矩形不比「已无裁剪」更紧，与纯实现同口径（直接 clip 空区域会把整窗裁光）
  if (d[2] > d[0] && d[3] > d[1]) {
    // 裁剪区是图形状态的一部分：不能用 save/restore 包（restore 会把刚设的
    // 裁剪回退掉），改临时换单位矩阵、设完立刻还原（裁剪终值存设备空间，
    // 之后 CTM 再变也不影响已设的裁剪区）。
    cairo_matrix_t keep;
    cairo_get_matrix(cr, &keep);
    cairo_identity_matrix(cr);
    cairo_rectangle(cr, d[0], d[1], d[2] - d[0], d[3] - d[1]);
    cairo_clip(cr);
    cairo_set_matrix(cr, &keep);
    cairo_new_path(cr);
  }
}

void cr_clip(int64_t id) {
  cairo_t *cr = CR_OF(id);
  if (!cr) {
    return;
  }
  // 以当前路径设裁剪并取交；裁完清路径。裁剪区是图形状态的一部分，
  // 与 cr_clip_rect 同口径不用 save/restore 包（cairo 自按设备空间存裁剪）。
  cairo_clip(cr);
  cairo_new_path(cr);
}

// 混合模式：按旧契约 BlendMode 的枚举序（nu::BlendMode 数值直传）映射到
// Cairo 算子。pigment 系（乘/屏/叠加/HSL 等）在 image surface 上实测生效，
// 映射表与 libyue 一一对应，无需自实现混合。
void cr_set_operator(int64_t id, int mode) {
  cairo_t *cr = CR_OF(id);
  if (!cr) {
    return;
  }
  cairo_operator_t op;
  switch (mode) {
    case 0: op = CAIRO_OPERATOR_OVER; break;
    case 1: op = CAIRO_OPERATOR_MULTIPLY; break;
    case 2: op = CAIRO_OPERATOR_SCREEN; break;
    case 3: op = CAIRO_OPERATOR_OVERLAY; break;
    case 4: op = CAIRO_OPERATOR_DARKEN; break;
    case 5: op = CAIRO_OPERATOR_LIGHTEN; break;
    case 6: op = CAIRO_OPERATOR_COLOR_DODGE; break;
    case 7: op = CAIRO_OPERATOR_COLOR_BURN; break;
    case 8: op = CAIRO_OPERATOR_SOFT_LIGHT; break;
    case 9: op = CAIRO_OPERATOR_HARD_LIGHT; break;
    case 10: op = CAIRO_OPERATOR_DIFFERENCE; break;
    case 11: op = CAIRO_OPERATOR_EXCLUSION; break;
    case 12: op = CAIRO_OPERATOR_HSL_HUE; break;
    case 13: op = CAIRO_OPERATOR_HSL_SATURATION; break;
    case 14: op = CAIRO_OPERATOR_HSL_COLOR; break;
    case 15: op = CAIRO_OPERATOR_HSL_LUMINOSITY; break;
    case 16: op = CAIRO_OPERATOR_CLEAR; break;
    case 17: op = CAIRO_OPERATOR_SOURCE; break;
    case 18: op = CAIRO_OPERATOR_IN; break;
    case 19: op = CAIRO_OPERATOR_OUT; break;
    case 20: op = CAIRO_OPERATOR_ATOP; break;
    case 21: op = CAIRO_OPERATOR_DEST_OVER; break;
    case 22: op = CAIRO_OPERATOR_DEST_IN; break;
    case 23: op = CAIRO_OPERATOR_DEST_ATOP; break;
    case 24: op = CAIRO_OPERATOR_XOR; break;
    default: return;
  }
  cairo_set_operator(cr, op);
}

// 渐变 pattern 槽：创建 → 逐 stop 追加 → apply（设为 source 并释放）。
// pattern 由 Cairo 引用计数持有，apply 后本层不再保留句柄。
#define GRAD_MAX 16

typedef struct {
  cairo_pattern_t *pat;
  int in_use;
} GradSlot;

static GradSlot grad_slots[GRAD_MAX];

static int64_t grad_take(cairo_pattern_t *pat) {
  if (pat == NULL || cairo_pattern_status(pat) != CAIRO_STATUS_SUCCESS) {
    if (pat) {
      cairo_pattern_destroy(pat);
    }
    return 0;
  }
  for (int i = 1; i < GRAD_MAX; i++) {
    if (!grad_slots[i].in_use) {
      grad_slots[i].pat = pat;
      grad_slots[i].in_use = 1;
      return i;
    }
  }
  cairo_pattern_destroy(pat);
  return 0;
}

int64_t cr_grad_linear(double x0, double y0, double x1, double y1) {
  return grad_take(cairo_pattern_create_linear(x0, y0, x1, y1));
}

int64_t cr_grad_radial(double cx, double cy, double r0, double r1) {
  return grad_take(cairo_pattern_create_radial(cx, cy, r0, cx, cy, r1));
}

void cr_grad_stop(int64_t pid, double offset, int r, int g, int b, int a) {
  if (pid > 0 && pid < GRAD_MAX && grad_slots[pid].in_use) {
    cairo_pattern_add_color_stop_rgba(grad_slots[pid].pat, offset, r / 255.0,
                                      g / 255.0, b / 255.0, a / 255.0);
  }
}

// 设为当前 source 并释放句柄；之后 set_fill_color 等可正常覆盖。
void cr_grad_apply(int64_t id, int64_t pid) {
  cairo_t *cr = CR_OF(id);
  if (cr && pid > 0 && pid < GRAD_MAX && grad_slots[pid].in_use) {
    cairo_set_source(cr, grad_slots[pid].pat);
  }
  cr_grad_drop(pid);
}

void cr_grad_drop(int64_t pid) {
  if (pid > 0 && pid < GRAD_MAX && grad_slots[pid].in_use) {
    cairo_pattern_destroy(grad_slots[pid].pat);
    memset(&grad_slots[pid], 0, sizeof(GradSlot));
  }
}

void cr_flush(int64_t id) {
  cairo_t *cr = CR_OF(id);
  if (cr) {
    cairo_surface_flush(cairo_get_target(cr));
  }
}

// 调用方改过位图后的重灌：cairo 直接画在调用方缓冲上，无操作。
void cr_reseed(int64_t id) { (void)id; }

// 源位图（本栈 Bitmap 布局：ARGB32 预乘）的子矩形 → 目标矩形。目标矩形走
// **设备空间取整**（与 fill_rect 同口径），源矩形可为小数（像素中心采样）；
// 缩放由图案矩阵承担，混合算子与裁剪区沿用会话当前状态。
// 注意：不要把某位图画到它自己（同一块内存既当源又当目标）。
void cr_blit(int64_t id, unsigned char *src, int sw, int sh, double sx,
             double sy, double ssw, double ssh, double dx, double dy,
             double dw, double dh) {
  cairo_t *cr = CR_OF(id);
  if (!cr || src == NULL || sw < 1 || sh < 1) {
    return;
  }
  if (ssw <= 0.0 || ssh <= 0.0 || dw <= 0.0 || dh <= 0.0) {
    return;
  }
  cairo_surface_t *s = cairo_image_surface_create_for_data(
      src, CAIRO_FORMAT_ARGB32, sw, sh, sw * 4);
  if (cairo_surface_status(s) != CAIRO_STATUS_SUCCESS) {
    cairo_surface_destroy(s);
    return;
  }
  // 采样域收在源子矩形内：否则双线性会从子矩形外（邻块像素）取色——
  // 精灵图/图标拼接场景不可接受（子表面把取样空间平移到子矩形原点）。
  cairo_surface_t *sub = cairo_surface_create_for_rectangle(s, sx, sy, ssw, ssh);
  if (cairo_surface_status(sub) != CAIRO_STATUS_SUCCESS) {
    cairo_surface_destroy(sub);
    cairo_surface_destroy(s);
    return;
  }
  // 缩放映射走 CTM（translate + scale 后 set_source_surface），不走
  // `cairo_pattern_set_matrix`：后者的语义实测与直觉相反，缩放下会把内容
  // 推到目标矩形右下角并裁掉（C 层对照实验：源 120 的 (20,20)-(99,99) 方块
  // 缩到 72 时，pattern-matrix 路给出 (33,33)-(71,71)，CTM 路给出正确的
  // (12,12)-(59,59)）。子表面仍保留：它把双线性取样域收在源子矩形内。
  double d[4];
  int snapped = cr_rect_device(cr, dx, dy, dw, dh, d);
  double tx = snapped ? d[0] : dx;
  double ty = snapped ? d[1] : dy;
  double tw = snapped ? (d[2] - d[0]) : dw;
  double th = snapped ? (d[3] - d[1]) : dh;
  if (tw <= 0.0 || th <= 0.0) {
    // 取整后为空：什么都不画
  } else {
    cairo_save(cr);
    if (snapped) {
      cairo_identity_matrix(cr);
    }
    cairo_translate(cr, tx, ty);
    cairo_scale(cr, tw / ssw, th / ssh);
    cairo_set_source_surface(cr, sub, 0.0, 0.0);
    cairo_pattern_t *pat = cairo_get_source(cr);
    // 缩小走双线性避免最近邻锯齿；PAD 让边缘采样不越界成透明缝
    cairo_pattern_set_filter(pat, CAIRO_FILTER_BILINEAR);
    cairo_pattern_set_extend(pat, CAIRO_EXTEND_PAD);
    cairo_rectangle(cr, 0.0, 0.0, ssw, ssh);
    cairo_fill(cr);
    cairo_restore(cr);
  }
  // 图案由 cr 持有（cairo_get_source），不单独销毁
  cairo_surface_destroy(sub);
  cairo_surface_destroy(s);
}

// 把会话的 cairo_t 交给文本层复用：Pango 画在**调用方的上下文**上，Painter 的
// 平移与裁剪才会生效（自建 surface 画字会无视控件原点，整屏文字全跑到窗口左上角
// ——本仓真窗口截图实测）。跨静态库引用：text/stub.c 的 WM_STUB_PANGO 分支里声明同名符号。
void *cr_session_context(int64_t id) {
  return (void *)CR_OF(id);
}

// 视口剔除判交：cairo 档维持「不剔除」现状（见 widget.mbt 视口剔除注释）。
int cr_rect_visible(int64_t id, double x, double y, double w, double h) {
  (void)id; (void)x; (void)y; (void)w; (void)h;
  return 1;
}

// 图片解码与文件写入桥：解码走 GdkPixbuf（GTK3 的既有依赖，零新增运行期
// 依赖），输出**统一转成**本栈 Bitmap 的内部布局（ARGB32 预乘、小端 B,G,R,A），
// 由调用方给缓冲、本层不拥有内存。会话制句柄与 cairo_stub 同形（槽表）。
//
// 静态解码只取首帧；动图（GIF）另走一组「迭代器 + 虚拟时钟」的动画接口
// （见下方 ImgAnim）。

#include <gdk-pixbuf/gdk-pixbuf.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>

#define IMG_MAX 8
#define IMG_ANIM_MAX 8

static GdkPixbuf *img_slots[IMG_MAX];

static int64_t img_take(GdkPixbuf *pb) {
  if (pb == NULL) {
    return 0;
  }
  for (int i = 1; i < IMG_MAX; i++) {
    if (img_slots[i] == NULL) {
      img_slots[i] = pb;
      return i;
    }
  }
  g_object_unref(pb);
  return 0;
}

static GdkPixbuf *img_of(int64_t h) {
  if (h > 0 && h < IMG_MAX) {
    return img_slots[h];
  }
  return NULL;
}

int64_t img_decode_bytes(unsigned char *data, int len);

int64_t img_decode_bytes(unsigned char *data, int len) {
  if (data == NULL || len < 1) {
    return 0;
  }
  GdkPixbufLoader *loader = gdk_pixbuf_loader_new();
  if (loader == NULL) {
    return 0;
  }
  if (!gdk_pixbuf_loader_write(loader, data, (gsize)len, NULL) ||
      !gdk_pixbuf_loader_close(loader, NULL)) {
    g_object_unref(loader);
    return 0;
  }
  GdkPixbuf *pb = gdk_pixbuf_loader_get_pixbuf(loader);
  if (pb != NULL) {
    g_object_ref(pb);
  }
  g_object_unref(loader);
  return img_take(pb);
}

int64_t img_decode_file(const char *path, int len);

int64_t img_decode_file(const char *path, int len) {
  if (path == NULL || len < 1) {
    return 0;
  }
  char buf[4096];
  if (len >= (int)sizeof(buf)) {
    return 0;
  }
  for (int i = 0; i < len; i++) {
    buf[i] = path[i];
  }
  buf[len] = '\0';
  return img_take(gdk_pixbuf_new_from_file(buf, NULL));
}

int img_w(int64_t h) {
  GdkPixbuf *pb = img_of(h);
  return pb ? gdk_pixbuf_get_width(pb) : 0;
}

int img_h(int64_t h) {
  GdkPixbuf *pb = img_of(h);
  return pb ? gdk_pixbuf_get_height(pb) : 0;
}

// 拷进调用方缓冲：ARGB32 预乘小端（字节 B,G,R,A），预乘取整与 Bitmap::paint
// 同一口径（(c*a+127)/255），保证「编码→解码→再编码」字节稳定。
int img_copy(int64_t h, unsigned char *out);

int img_copy(int64_t h, unsigned char *out) {
  GdkPixbuf *pb = img_of(h);
  if (pb == NULL || out == NULL) {
    return 0;
  }
  int w = gdk_pixbuf_get_width(pb);
  int ht = gdk_pixbuf_get_height(pb);
  int nc = gdk_pixbuf_get_n_channels(pb);
  int rs = gdk_pixbuf_get_rowstride(pb);
  int has_a = gdk_pixbuf_get_has_alpha(pb);
  guchar *px = gdk_pixbuf_get_pixels(pb);
  if (px == NULL) {
    return 0;
  }
  for (int y = 0; y < ht; y++) {
    guchar *row = px + (gsize)y * (gsize)rs;
    unsigned char *d = out + (size_t)y * (size_t)w * 4;
    for (int x = 0; x < w; x++) {
      guchar r = row[(size_t)x * nc];
      guchar g = row[(size_t)x * nc + 1];
      guchar b = row[(size_t)x * nc + 2];
      guchar a = has_a ? row[(size_t)x * nc + 3] : 255;
      d[0] = (unsigned char)((b * a + 127) / 255);
      d[1] = (unsigned char)((g * a + 127) / 255);
      d[2] = (unsigned char)((r * a + 127) / 255);
      d[3] = a;
      d += 4;
    }
  }
  return 1;
}

// ---- 动图（GIF）：留一个迭代器句柄，按虚拟时钟逐帧前进 ----
// 静态图取首帧；动图走这一组接口：解码时不前进，组件每拍 advance 一次再
// copy 当前帧。
typedef struct {
  GdkPixbufAnimation *anim;
  GdkPixbufAnimationIter *iter;
  gint64 t_us;   // 虚拟时钟（微秒）：每帧按当前帧 delay 推进
  int w;
  int h;
  int index;     // 当前帧序号（从 0 起，advance 成功才 +1）
} ImgAnim;

static ImgAnim *img_anims[IMG_ANIM_MAX];

static int anim_slot(void) {
  for (int i = 1; i < IMG_ANIM_MAX; i++) {
    if (img_anims[i] == NULL) {
      return i;
    }
  }
  return -1;
}

static ImgAnim *anim_of(int64_t h) {
  if (h <= 0 || h >= IMG_ANIM_MAX) {
    return NULL;
  }
  return img_anims[h];
}

// 当前帧的 delay（毫秒）：GIF 加载器把它写在 pixbuf 的 "tDelay" 选项上，
// 读不到（静态图或加载器没给）时退回 100ms。
static int anim_delay(ImgAnim *a) {
  // 帧时长只有迭代器知道（tDelay 是 gdk-pixbuf 不提供的选项，曾经一直
  // 回退 100ms：400ms 的帧要 4 拍才换，且每帧时长不同的 GIF 会走错节奏）。
  int ms = gdk_pixbuf_animation_iter_get_delay_time(a->iter);
  return ms > 0 ? ms : 100;
}

int64_t img_anim_decode_file(const char *path, int len);

int64_t img_anim_decode_file(const char *path, int len) {
  if (path == NULL || len < 1 || len >= 4096) {
    return 0;
  }
  char buf[4096];
  for (int i = 0; i < len; i++) {
    buf[i] = path[i];
  }
  buf[len] = '\0';
  GdkPixbufAnimation *anim = gdk_pixbuf_animation_new_from_file(buf, NULL);
  if (anim == NULL) {
    return 0;
  }
  int slot = anim_slot();
  if (slot < 0) {
    g_object_unref(anim);
    return 0;
  }
  ImgAnim *a = g_new0(ImgAnim, 1);
  a->anim = anim;
  GTimeVal tv;
  tv.tv_sec = 0;
  tv.tv_usec = 0;
  a->iter = gdk_pixbuf_animation_get_iter(anim, &tv);
  a->t_us = 0;
  a->w = gdk_pixbuf_animation_get_width(anim);
  a->h = gdk_pixbuf_animation_get_height(anim);
  a->index = 0;
  img_anims[slot] = a;
  return (int64_t)slot;
}

int img_anim_is_static(int64_t h);

int img_anim_is_static(int64_t h) {
  ImgAnim *a = anim_of(h);
  return (a == NULL || gdk_pixbuf_animation_is_static_image(a->anim)) ? 1 : 0;
}

int img_anim_w(int64_t h) {
  ImgAnim *a = anim_of(h);
  return a == NULL ? 0 : a->w;
}

int img_anim_h(int64_t h) {
  ImgAnim *a = anim_of(h);
  return a == NULL ? 0 : a->h;
}

int img_anim_delay_ms(int64_t h) {
  ImgAnim *a = anim_of(h);
  return a == NULL ? 0 : anim_delay(a);
}

int img_anim_frame(int64_t h) {
  ImgAnim *a = anim_of(h);
  return a == NULL ? -1 : a->index;
}

// 前进一帧：把虚拟时钟推过当前帧的停留时长，再问迭代器要不要换帧。
// 返回 1 表示帧真的换了（GIF 加载器按累计时间决定，永不回绕，
// 循环与否由调用方看 `img_anim_frame` 归零判断）。
int img_anim_advance(int64_t h) {
  ImgAnim *a = anim_of(h);
  if (a == NULL) {
    return 0;
  }
  // 每次只把虚拟时钟推「一帧时长 + 1ms」（1ms 是为了不卡在整时长边界上）：
  // 时钟必须与真实时间同速，否则动画会比实际快若干倍。
  // 换不换帧由加载器判定，本层只如实回报——调用方按 `img_anim_delay_ms` 的
  // 节奏反复问即可（io-gif 的首次 advance 只把动画起点锚在当前时刻上，
  // 那一拍必然回报 0，属正常）。
  a->t_us += (gint64)anim_delay(a) * 1000 + 1000;
  GTimeVal tv;
  tv.tv_sec = (glong)(a->t_us / G_USEC_PER_SEC);
  tv.tv_usec = (glong)(a->t_us % G_USEC_PER_SEC);
  if (gdk_pixbuf_animation_iter_advance(a->iter, &tv)) {
    a->index = a->index + 1;
    return 1;
  }
  return 0;
}

int img_anim_copy(int64_t h, unsigned char *out);

int img_anim_copy(int64_t h, unsigned char *out) {
  ImgAnim *a = anim_of(h);
  if (a == NULL || out == NULL) {
    return 0;
  }
  GdkPixbuf *pb = gdk_pixbuf_animation_iter_get_pixbuf(a->iter);
  if (pb == NULL) {
    return 0;
  }
  // 逐帧尺寸可变，本层按解码时给定的整幅尺寸收：对不上就跳过这一帧
  if (gdk_pixbuf_get_width(pb) != a->w || gdk_pixbuf_get_height(pb) != a->h) {
    return 0;
  }
  int nc = gdk_pixbuf_get_n_channels(pb);
  int rs = gdk_pixbuf_get_rowstride(pb);
  int has_a = gdk_pixbuf_get_has_alpha(pb);
  guchar *px = gdk_pixbuf_get_pixels(pb);
  if (px == NULL) {
    return 0;
  }
  for (int y = 0; y < a->h; y++) {
    guchar *row = px + (gsize)y * (gsize)rs;
    unsigned char *d = out + (size_t)y * (size_t)a->w * 4;
    for (int x = 0; x < a->w; x++) {
      guchar r = row[(size_t)x * nc];
      guchar g = row[(size_t)x * nc + 1];
      guchar b = row[(size_t)x * nc + 2];
      guchar al = has_a ? row[(size_t)x * nc + 3] : 255;
      d[0] = (unsigned char)((b * al + 127) / 255);
      d[1] = (unsigned char)((g * al + 127) / 255);
      d[2] = (unsigned char)((r * al + 127) / 255);
      d[3] = al;
      d += 4;
    }
  }
  return 1;
}

void img_anim_free(int64_t h);

void img_anim_free(int64_t h) {
  ImgAnim *a = anim_of(h);
  if (a == NULL) {
    return;
  }
  g_object_unref(a->iter);
  g_object_unref(a->anim);
  g_free(a);
  img_anims[h] = NULL;
}

void img_free(int64_t h);

void img_free(int64_t h) {
  if (h > 0 && h < IMG_MAX && img_slots[h] != NULL) {
    g_object_unref(img_slots[h]);
    img_slots[h] = NULL;
  }
}

// 文件写入（PNG 出图用）。系统层落地前先在此兜底：路径按 UTF-8 字节收，
// 不做编码转换（Linux 上文件名即字节串）。
int fsw_write_file(const char *path, int plen, unsigned char *data, int dlen);

int fsw_write_file(const char *path, int plen, unsigned char *data, int dlen) {
  if (path == NULL || plen < 1 || dlen < 0) {
    return 0;
  }
  char buf[4096];
  if (plen >= (int)sizeof(buf)) {
    return 0;
  }
  for (int i = 0; i < plen; i++) {
    buf[i] = path[i];
  }
  buf[plen] = '\0';
  FILE *f = fopen(buf, "wb");
  if (f == NULL) {
    return 0;
  }
  size_t written = dlen > 0 ? fwrite(data, 1, (size_t)dlen, f) : 0;
  int ok = fclose(f) == 0 && written == (size_t)dlen;
  return ok ? 1 : 0;
}

#elif defined(WM_STUB_MAC)

// ---------------- macOS 后端：CoreGraphics 光栅 + ImageIO 解码 ----------------
//
// 光栅：`cr_*` 一族在 CoreGraphics 上**真实现**，与 Linux cairo 分支逐条同构
// （会话槽 16、目标位图归 MoonBit、调用方用户空间 y 向下）。
//   - 位图格式 BGRA 预乘（小端 B,G,R,A）与 CGBitmapContext 的
//     PremultipliedFirst+32Little 逐位匹配，零转换；Quartz 全程预乘空间，
//     不走另两平台那句 `(c*a+127)/255`（预乘舍入归 Quartz，见下）。
//   - 坐标口径：cairo image surface 的「设备空间」= 内存行坐标（y 向下），
//     CG 的设备空间原点在左下（y 向上），差一个翻转。cr_begin 给上下文叠
//     y 翻转 CTM（translate(0,h)+scale(1,-1)），调用方用户空间即 cairo 口径；
//     取整/快路径的「设备空间」用同一翻转矩阵临时切入（SetCTM），以内存
//     坐标工作。
//   - 差异项：CG 没有「渐变 source 填路径」——cr_fill/stroke 遇 pending
//     渐变走 clip + DrawLinear/RadialGradient（端点在 apply 时经 CTM 固化到
//     内存坐标，与 cairo pattern 语义同）；描边渐变先
//     ReplacePathWithStrokedPath 再 clip。混合模式 0-24 与 CGBlendMode 一一
//     对应（同源 PDF 语义）。图像子矩形用 CGImageCreateWithImageInRect
//     （对 cairo sub-surface：双线性采样域收在子矩形内）。
//   - 文本不进本后端：CoreText 批独立绘制，经 raster_gate 与光栅协调 z 序。
// 解码：ImageIO 的 `CGImageSource`（PNG/JPEG/GIF/WebP 随系统版本，零第三方）。
//
// 一条与 Linux/Windows 不同的取整差（记档在 docs/zh/adaptation.md）：Quartz 的
// 合成分全在**预乘**空间里做，本层拿不到非预乘的 32bpp RGB 画布
// （CGBitmapContext 对 RGB 只认 Premultiplied*/NoneSkip*），所以像素直接以
// 预乘 BGRA 落缓冲，不再走各平台那句 `(c*a+127)/255`。字节序与语义不变，
// 只有预乘那一步的舍入归 Quartz——「编码→解码→再编码逐字节稳定」的判据在
// macOS 侧按「与 ImageIO 自身一致」看，不能与另两平台逐字节对齐。

#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#import <CoreFoundation/CoreFoundation.h>
#import <CoreGraphics/CoreGraphics.h>
#import <ImageIO/ImageIO.h>
#include <math.h>

#define CR_MAX 16

// 渲染后端探测:CoreGraphics 光栅=1(见 cairo 分支同名函数的注释)。
int cr_available(void) {
  return 1;
}

// 后端细档:2=CoreGraphics(1=cairo 3=Direct2D 0=纯光栅)。
int cr_backend_kind(void) {
  return 2;
}

typedef struct {
  CGContextRef ctx;
  int w;
  int h;
  double lw;               // 现行线宽（新 SDK 移除了 GetLineWidth，自己记）
  // pending 渐变（cr_grad_apply 设入；fill/stroke 消费，或被纯色覆盖）
  CGGradientRef grad;
  int grad_kind;            // 0 无 / 1 linear / 2 radial
  CGPoint grad_p0;          // 线性起点；径向内圆心（内存坐标）
  CGPoint grad_p1;          // 线性终点；径向外圆心
  double grad_r0, grad_r1;
  int in_use;
} CrSlot;

static CrSlot cr_slots[CR_MAX];

static CGContextRef cr_of(int64_t id) {
  if (id > 0 && id < CR_MAX && cr_slots[id].in_use) {
    return cr_slots[id].ctx;
  }
  return NULL;
}

static CrSlot *cr_slot(int64_t id) {
  if (id > 0 && id < CR_MAX && cr_slots[id].in_use) {
    return &cr_slots[id];
  }
  return NULL;
}

// 调用方用户空间（y 向下）→ 内存行坐标：经当前 CTM 到 CG 设备空间（y 向上），
// 再翻一次 y。cairo 口径的「设备空间」就是内存行坐标。
static void cr_user_to_mem(CGContextRef ctx, int h, double *x, double *y) {
  CGAffineTransform m = CGContextGetCTM(ctx);
  double dx = m.a * (*x) + m.c * (*y) + m.tx;
  double dy = m.b * (*x) + m.d * (*y) + m.ty;
  *x = dx;
  *y = (double)h - dy;
}

// 内存坐标口径的「当前用户空间」变换：以内存行坐标（y 向下）工作。
static CGAffineTransform cr_flip(int h) {
  return CGAffineTransformMake(1.0, 0.0, 0.0, -1.0, 0.0, (CGFloat)h);
}

// 绝对设置 CTM：新 SDK 移除了 CGContextSetCTM，用「先乘逆阵归一、再乘目标」
// 等价实现。
static void cr_set_ctm(CGContextRef ctx, CGAffineTransform t) {
  CGAffineTransform keep = CGContextGetCTM(ctx);
  CGContextConcatCTM(ctx, CGAffineTransformInvert(keep));
  CGContextConcatCTM(ctx, t);
}

// 取整规则与纯矩形绘制器一致：+0.5 后向下取整（floor），且在**内存坐标**
// 取整（CTM 里的平移/缩放会改变设备坐标，用户空间取整后再变换会落在分数
// 像素上产生抗锯齿灰边，与纯实现分岔）。矩形类绘制因此不带抗锯齿。
static double cr_snap(double v) {
  return floor(v + 0.5);
}

// 用户矩形 → 内存坐标取整矩形；含旋转/斜切时返回 0（交抗锯齿，同 cairo 分支）。
static int cr_rect_mem(CGContextRef ctx, int h, double x, double y, double w,
                       double hh, double *out) {
  CGAffineTransform m = CGContextGetCTM(ctx);
  if (m.c != 0.0 || m.b != 0.0) {
    return 0;
  }
  double x0 = x, y0 = y, x1 = x + w, y1 = y + hh;
  cr_user_to_mem(ctx, h, &x0, &y0);
  cr_user_to_mem(ctx, h, &x1, &y1);
  out[0] = cr_snap(x0);
  out[1] = cr_snap(y0);
  out[2] = cr_snap(x1);
  out[3] = cr_snap(y1);
  return 1;
}

// 用内存坐标填一个整数矩形：纯色走 FillRect；pending 渐变走 clip+draw
//（端点为内存坐标；cairo 快路径 fill 吃当前 source，语义对齐）。
// 两种情况都先把用户空间切到内存坐标（cairo 分支的 identity 同构），
// 否则 mem rect 又被用户变换推走。
static void cr_fill_mem(CGContextRef ctx, CrSlot *s, double x0, double y0,
                        double x1, double y1) {
  if (x1 <= x0 || y1 <= y0) {
    return;
  }
  CGContextSaveGState(ctx);
  // 先切内存坐标再 clip:mem rect 不能再经用户变换(Cairo 分支 identity 同构)
  cr_set_ctm(ctx, cr_flip(s->h));
  CGContextClipToRect(ctx, CGRectMake((CGFloat)x0, (CGFloat)y0,
                                      (CGFloat)(x1 - x0), (CGFloat)(y1 - y0)));
  if (s->grad != NULL) {
    if (s->grad_kind == 2) {
      CGContextDrawRadialGradient(
          ctx, s->grad, s->grad_p0, (CGFloat)s->grad_r0, s->grad_p1,
          (CGFloat)s->grad_r1,
          kCGGradientDrawsBeforeStartLocation | kCGGradientDrawsAfterEndLocation);
    } else {
      CGContextDrawLinearGradient(ctx, s->grad, s->grad_p0, s->grad_p1, kCGGradientDrawsBeforeStartLocation | kCGGradientDrawsAfterEndLocation);
    }
  } else {
    CGContextFillRect(ctx, CGRectMake((CGFloat)x0, (CGFloat)y0,
                                      (CGFloat)(x1 - x0), (CGFloat)(y1 - y0)));
  }
  CGContextRestoreGState(ctx);
}

int64_t cr_begin(unsigned char *data, int width, int height);
void cr_grad_drop(int64_t pid);

int64_t cr_begin(unsigned char *data, int width, int height) {
  if (data == NULL || width < 1 || height < 1) {
    return 0;
  }
  for (int i = 1; i < CR_MAX; i++) {
    if (!cr_slots[i].in_use) {
      CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
      CGContextRef ctx = CGBitmapContextCreate(
          data, (size_t)width, (size_t)height, 8, (size_t)width * 4, cs,
          (CGBitmapInfo)(kCGImageAlphaPremultipliedFirst |
                         kCGBitmapByteOrder32Little));
      if (cs != NULL) {
        CGColorSpaceRelease(cs);
      }
      if (ctx == NULL) {
        return 0;
      }
      // 用户空间 = cairo 口径（y 向下）：叠翻转。内存首行=顶行与设备空间
      // 原点左下相互抵消后，这条 CTM 让「user (x,y) → 内存 (x,y)」。
      CGContextTranslateCTM(ctx, 0.0, (CGFloat)height);
      CGContextScaleCTM(ctx, 1.0, -1.0);
      cr_slots[i].ctx = ctx;
      cr_slots[i].w = width;
      cr_slots[i].h = height;
      cr_slots[i].lw = 1.0;
      cr_slots[i].grad = NULL;
      cr_slots[i].grad_kind = 0;
      cr_slots[i].in_use = 1;
      return i;
    }
  }
  return 0;
}

void cr_end(int64_t id) {
  CrSlot *s = cr_slot(id);
  if (s != NULL) {
    CGContextFlush(s->ctx);
    CFRelease(s->ctx);
    if (s->grad != NULL) {
      CGGradientRelease(s->grad);
    }
    memset(s, 0, sizeof(CrSlot));
  }
}

void cr_begin_path(int64_t id) {
  CGContextRef ctx = cr_of(id);
  if (ctx) {
    CGContextBeginPath(ctx);
  }
}

void cr_close_path(int64_t id) {
  CGContextRef ctx = cr_of(id);
  if (ctx) {
    CGContextClosePath(ctx);
  }
}

void cr_move_to(int64_t id, double x, double y) {
  CGContextRef ctx = cr_of(id);
  if (ctx) {
    CGContextMoveToPoint(ctx, (CGFloat)x, (CGFloat)y);
  }
}

void cr_line_to(int64_t id, double x, double y) {
  CGContextRef ctx = cr_of(id);
  if (ctx) {
    CGContextAddLineToPoint(ctx, (CGFloat)x, (CGFloat)y);
  }
}

void cr_bezier_to(int64_t id, double x1, double y1, double x2, double y2,
                  double x3, double y3) {
  CGContextRef ctx = cr_of(id);
  if (ctx) {
    CGContextAddCurveToPoint(ctx, (CGFloat)x1, (CGFloat)y1, (CGFloat)x2,
                             (CGFloat)y2, (CGFloat)x3, (CGFloat)y3);
  }
}

void cr_arc(int64_t id, double cx, double cy, double r, double a0, double a1) {
  CGContextRef ctx = cr_of(id);
  if (ctx) {
    // cairo_arc：正角沿「y 向下用户空间的角度增加方向」（视觉顺时针）。
    // CG 的路径点在用户空间按数学方向生成，clockwise=false 即角度增加；
    // 翻转 CTM 让它与 cairo 视觉一致。无当前点时 CG 与 cairo 同为从弧
    // 起点开新子路径，有当前点同为先连直线。
    CGContextAddArc(ctx, (CGFloat)cx, (CGFloat)cy, (CGFloat)r, (CGFloat)a0,
                    (CGFloat)a1, 0);
  }
}

void cr_fill(int64_t id) {
  CrSlot *s = cr_slot(id);
  if (s == NULL) {
    return;
  }
  CGContextRef ctx = s->ctx;
  if (s->grad != NULL) {
    // CG 没有「渐变 source 填路径」：clip 到路径后画渐变矩形（端点已固化
    // 为内存坐标），cairo_fill 会消费路径，这里收尾同样清掉。
    CGContextSaveGState(ctx);
    CGContextClip(ctx);
    cr_set_ctm(ctx, cr_flip(s->h));
    if (s->grad_kind == 2) {
      CGContextDrawRadialGradient(ctx, s->grad, s->grad_p0, (CGFloat)s->grad_r0,
s->grad_p1, (CGFloat)s->grad_r1, kCGGradientDrawsBeforeStartLocation | kCGGradientDrawsAfterEndLocation);
    } else {
      CGContextDrawLinearGradient(ctx, s->grad, s->grad_p0, s->grad_p1, kCGGradientDrawsBeforeStartLocation | kCGGradientDrawsAfterEndLocation);
    }
    CGContextRestoreGState(ctx);
    CGContextBeginPath(ctx);
    return;
  }
  // cairo_fill 默认 WINDING 规则，CGContextFillPath 同。
  CGContextFillPath(ctx);
}

void cr_stroke(int64_t id) {
  CrSlot *s = cr_slot(id);
  if (s == NULL) {
    return;
  }
  CGContextRef ctx = s->ctx;
  if (s->grad != NULL) {
    // 描边渐变：当前路径按现行线态换成描边带路径，再 clip + 渐变。
    CGContextSaveGState(ctx);
    CGContextReplacePathWithStrokedPath(ctx);
    CGContextClip(ctx);
    cr_set_ctm(ctx, cr_flip(s->h));
    if (s->grad_kind == 2) {
      CGContextDrawRadialGradient(ctx, s->grad, s->grad_p0, (CGFloat)s->grad_r0,
s->grad_p1, (CGFloat)s->grad_r1, kCGGradientDrawsBeforeStartLocation | kCGGradientDrawsAfterEndLocation);
    } else {
      CGContextDrawLinearGradient(ctx, s->grad, s->grad_p0, s->grad_p1, kCGGradientDrawsBeforeStartLocation | kCGGradientDrawsAfterEndLocation);
    }
    CGContextRestoreGState(ctx);
    CGContextBeginPath(ctx);
    return;
  }
  CGContextStrokePath(ctx);
}

void cr_fill_rect(int64_t id, double x, double y, double w, double h) {
  CrSlot *s = cr_slot(id);
  CGContextRef ctx = cr_of(id);
  if (!ctx || s == NULL) {
    return;
  }
  double d[4];
  if (cr_rect_mem(ctx, s->h, x, y, w, h, d)) {
    cr_fill_mem(ctx, s, d[0], d[1], d[2], d[3]);
  } else {
    // 旋转/斜切：裁剪用户矩形后填（渐变同快路径，cairo rectangle+fill 同语义）
    CGContextSaveGState(ctx);
    CGContextClipToRect(ctx, CGRectMake((CGFloat)x, (CGFloat)y, (CGFloat)w,
                                        (CGFloat)h));
    if (s->grad != NULL) {
      cr_set_ctm(ctx, cr_flip(s->h));
      if (s->grad_kind == 2) {
        CGContextDrawRadialGradient(
            ctx, s->grad, s->grad_p0, (CGFloat)s->grad_r0, s->grad_p1,
            (CGFloat)s->grad_r1,
            kCGGradientDrawsBeforeStartLocation |
                kCGGradientDrawsAfterEndLocation);
      } else {
        CGContextDrawLinearGradient(ctx, s->grad, s->grad_p0, s->grad_p1, kCGGradientDrawsBeforeStartLocation | kCGGradientDrawsAfterEndLocation);
      }
    } else {
      CGContextFillRect(ctx, CGRectMake((CGFloat)x, (CGFloat)y, (CGFloat)w,
                                        (CGFloat)h));
    }
    CGContextRestoreGState(ctx);
  }
}

// 用户点 → 内存坐标取整（描边的内缘用）。
static double cr_snap_dev_x(CGContextRef ctx, int h, double x, double y) {
  cr_user_to_mem(ctx, h, &x, &y);
  return cr_snap(x);
}

static double cr_snap_dev_y(CGContextRef ctx, int h, double x, double y) {
  cr_user_to_mem(ctx, h, &x, &y);
  return cr_snap(y);
}

void cr_stroke_rect(int64_t id, double x, double y, double w, double h) {
  CrSlot *s = cr_slot(id);
  CGContextRef ctx = cr_of(id);
  if (!ctx || s == NULL) {
    return;
  }
  // 内侧描边：与 Painter 同口径（cairo/CG 的 stroke 都是居中，不能直接用）
  double lw = s->lw;
  if (lw <= 0.0) {
    return;
  }
  double d[4];
  if (!cr_rect_mem(ctx, s->h, x, y, w, h, d)) {
    CGContextFillRect(ctx, CGRectMake((CGFloat)x, (CGFloat)y, (CGFloat)w,
                                      (CGFloat)h));
    return;
  }
  double ox0 = d[0], oy0 = d[1], ox1 = d[2], oy1 = d[3];
  if (ox1 <= ox0 || oy1 <= oy0) {
    return;
  }
  if (w <= 2.0 * lw || h <= 2.0 * lw) {
    cr_fill_mem(ctx, s, ox0, oy0, ox1, oy1);
    return;
  }
  double ix0 = cr_snap_dev_x(ctx, s->h, x + lw, y);
  double ix1 = cr_snap_dev_x(ctx, s->h, x + w - lw, y);
  double iy0 = cr_snap_dev_y(ctx, s->h, x, y + lw);
  double iy1 = cr_snap_dev_y(ctx, s->h, x, y + h - lw);
  cr_fill_mem(ctx, s, ox0, oy0, ox1, iy0);
  cr_fill_mem(ctx, s, ox0, iy1, ox1, oy1);
  if (ix0 > ox0) {
    cr_fill_mem(ctx, s, ox0, iy0, ix0, iy1);
  }
  if (ix1 < ox1) {
    cr_fill_mem(ctx, s, ix1, iy0, ox1, iy1);
  }
}

void cr_set_fill_rgba(int64_t id, int r, int g, int b, int a) {
  CrSlot *s = cr_slot(id);
  if (s == NULL) {
    return;
  }
  // 纯色覆盖 pending 渐变（cairo set_source 同语义）
  if (s->grad != NULL) {
    CGGradientRelease(s->grad);
    s->grad = NULL;
    s->grad_kind = 0;
  }
  CGFloat rr = (CGFloat)r / 255.0, gg = (CGFloat)g / 255.0,
          bb = (CGFloat)b / 255.0, aa = (CGFloat)a / 255.0;
  CGContextSetRGBFillColor(s->ctx, rr, gg, bb, aa);
  CGContextSetRGBStrokeColor(s->ctx, rr, gg, bb, aa);
}

void cr_set_stroke_rgba(int64_t id, int r, int g, int b, int a) {
  // 单 source：描边前调用方自己切 source，与填充同实现
  cr_set_fill_rgba(id, r, g, b, a);
}

void cr_set_line_width(int64_t id, double w) {
  CrSlot *s = cr_slot(id);
  if (s == NULL) {
    return;
  }
  s->lw = w < 0.0 ? 0.0 : w;
  CGContextSetLineWidth(s->ctx, (CGFloat)s->lw);
}

// W35 line_cap / line_join / dash：编码同 cairo 分支（0=butt/miter 1=round
// 2=square/bevel），CG 枚举同序直连。
void cr_set_line_cap(int64_t id, int cap) {
  CGContextRef ctx = cr_of(id);
  if (!ctx) return;
  CGLineCap c = (cap == 1) ? kCGLineCapRound
              : (cap == 2) ? kCGLineCapSquare
                           : kCGLineCapButt;
  CGContextSetLineCap(ctx, c);
}

void cr_set_line_join(int64_t id, int join) {
  CGContextRef ctx = cr_of(id);
  if (!ctx) return;
  CGLineJoin j = (join == 1) ? kCGLineJoinRound
               : (join == 2) ? kCGLineJoinBevel
                             : kCGLineJoinMiter;
  CGContextSetLineJoin(ctx, j);
}

void cr_set_dash(int64_t id, const double *dashes, int n, double offset) {
  CGContextRef ctx = cr_of(id);
  if (!ctx) return;
  if (n <= 0) {
    CGContextSetLineDash(ctx, 0.0, NULL, 0);
  } else {
    CGFloat buf[16];
    int m = n > 16 ? 16 : n;
    for (int i = 0; i < m; i++) {
      buf[i] = (CGFloat)dashes[i];
    }
    CGContextSetLineDash(ctx, (CGFloat)offset, buf, m);
  }
}

// 虚线数组的三段式通道（MoonBit 侧逐值 add，末次 end 落 CGContextSetLineDash）。
#define CR_DASH_MAX 16
static double cr_dash_buf[CR_DASH_MAX];
static int cr_dash_n = 0;

void cr_dash_begin(int64_t id) {
  (void)id;
  cr_dash_n = 0;
}

void cr_dash_add(int64_t id, double v) {
  (void)id;
  if (cr_dash_n < CR_DASH_MAX) {
    cr_dash_buf[cr_dash_n++] = v;
  }
}

void cr_dash_end(int64_t id, double offset) {
  cr_set_dash(id, cr_dash_buf, cr_dash_n, offset);
  cr_dash_n = 0;
}

void cr_save(int64_t id) {
  CGContextRef ctx = cr_of(id);
  if (ctx) {
    CGContextSaveGState(ctx);
  }
}

void cr_restore(int64_t id) {
  CGContextRef ctx = cr_of(id);
  if (ctx) {
    CGContextRestoreGState(ctx);
  }
}

void cr_translate(int64_t id, double dx, double dy) {
  CGContextRef ctx = cr_of(id);
  if (ctx) {
    CGContextTranslateCTM(ctx, (CGFloat)dx, (CGFloat)dy);
  }
}

void cr_scale(int64_t id, double sx, double sy) {
  CGContextRef ctx = cr_of(id);
  if (ctx) {
    CGContextScaleCTM(ctx, (CGFloat)sx, (CGFloat)sy);
  }
}

void cr_rotate(int64_t id, double rad) {
  CGContextRef ctx = cr_of(id);
  if (ctx) {
    // 与 cairo_rotate 同一数学矩阵（[cos -sin; sin cos]），无需换向
    CGAffineTransform m = CGAffineTransformMake((CGFloat)cos(rad),
                                                (CGFloat)sin(rad),
                                                (CGFloat)-sin(rad),
                                                (CGFloat)cos(rad), 0.0, 0.0);
    CGContextConcatCTM(ctx, m);
  }
}

void cr_clip_rect(int64_t id, double x, double y, double w, double h) {
  CrSlot *s = cr_slot(id);
  CGContextRef ctx = cr_of(id);
  if (!ctx || s == NULL) {
    return;
  }
  double d[4];
  if (!cr_rect_mem(ctx, s->h, x, y, w, h, d)) {
    CGContextClipToRect(ctx, CGRectMake((CGFloat)x, (CGFloat)y, (CGFloat)w,
                                        (CGFloat)h));
    CGContextBeginPath(ctx);
    return;
  }
  // 空矩形不比「已无裁剪」更紧（同 cairo 分支）。裁剪区是图形状态：
  // 不能用 save/restore 包（会回退刚设的裁剪），临时切翻转矩阵、设完即还原
  //（CG 的 clip 以设备空间存储，之后 CTM 再变不影响）。
  if (d[2] > d[0] && d[3] > d[1]) {
    CGAffineTransform keep = CGContextGetCTM(ctx);
    cr_set_ctm(ctx, cr_flip(s->h));
    CGContextClipToRect(ctx, CGRectMake(d[0], d[1], d[2] - d[0], d[3] - d[1]));
    cr_set_ctm(ctx, keep);
    CGContextBeginPath(ctx);
  }
}

void cr_clip(int64_t id) {
  CGContextRef ctx = cr_of(id);
  if (!ctx) {
    return;
  }
  // 以当前路径设裁剪并取交；裁完清路径（cairo_clip 清路径，CG 不清，补上）。
  CGContextClip(ctx);
  CGContextBeginPath(ctx);
}

// 混合模式：BlendMode 枚举序直传，与 CGBlendMode 同源（PDF/cairo 语义）一一对应。
void cr_set_operator(int64_t id, int mode) {
  CGContextRef ctx = cr_of(id);
  if (!ctx) {
    return;
  }
  CGBlendMode op;
  switch (mode) {
    case 0: op = kCGBlendModeNormal; break;
    case 1: op = kCGBlendModeMultiply; break;
    case 2: op = kCGBlendModeScreen; break;
    case 3: op = kCGBlendModeOverlay; break;
    case 4: op = kCGBlendModeDarken; break;
    case 5: op = kCGBlendModeLighten; break;
    case 6: op = kCGBlendModeColorDodge; break;
    case 7: op = kCGBlendModeColorBurn; break;
    case 8: op = kCGBlendModeSoftLight; break;
    case 9: op = kCGBlendModeHardLight; break;
    case 10: op = kCGBlendModeDifference; break;
    case 11: op = kCGBlendModeExclusion; break;
    case 12: op = kCGBlendModeHue; break;
    case 13: op = kCGBlendModeSaturation; break;
    case 14: op = kCGBlendModeColor; break;
    case 15: op = kCGBlendModeLuminosity; break;
    case 16: op = kCGBlendModeClear; break;
    case 17: op = kCGBlendModeCopy; break;
    case 18: op = kCGBlendModeSourceIn; break;
    case 19: op = kCGBlendModeSourceOut; break;
    case 20: op = kCGBlendModeSourceAtop; break;
    case 21: op = kCGBlendModeDestinationOver; break;
    case 22: op = kCGBlendModeDestinationIn; break;
    case 23: op = kCGBlendModeDestinationAtop; break;
    case 24: op = kCGBlendModeXOR; break;
    default: return;
  }
  CGContextSetBlendMode(ctx, op);
}

// 渐变构建槽：创建 → 逐 stop 追加 → apply（按当时 CTM 固化到内存坐标并建
// CGGradient 挂会话）。坐标口径与 cairo pattern 一致（set_source 时固化）。
#define GRAD_MAX 16
#define GRAD_STOP_MAX 16

typedef struct {
  int kind;                // 1 linear / 2 radial
  double x0, y0, x1, y1;   // linear 端点；radial 中心（x0,y0) 与 (x1,y1)
  double r0, r1;
  double off[GRAD_STOP_MAX];
  double comp[GRAD_STOP_MAX * 4];
  int n;
  int in_use;
} GradSlot;

static GradSlot grad_slots[GRAD_MAX];

static int64_t grad_take(int kind, double x0, double y0, double x1, double y1,
                         double r0, double r1) {
  for (int i = 1; i < GRAD_MAX; i++) {
    if (!grad_slots[i].in_use) {
      memset(&grad_slots[i], 0, sizeof(GradSlot));
      grad_slots[i].kind = kind;
      grad_slots[i].x0 = x0;
      grad_slots[i].y0 = y0;
      grad_slots[i].x1 = x1;
      grad_slots[i].y1 = y1;
      grad_slots[i].r0 = r0;
      grad_slots[i].r1 = r1;
      grad_slots[i].in_use = 1;
      return i;
    }
  }
  return 0;
}

int64_t cr_grad_linear(double x0, double y0, double x1, double y1) {
  return grad_take(1, x0, y0, x1, y1, 0.0, 0.0);
}

int64_t cr_grad_radial(double cx, double cy, double r0, double r1) {
  return grad_take(2, cx, cy, cx, cy, r0, r1);
}

void cr_grad_stop(int64_t pid, double offset, int r, int g, int b, int a) {
  if (pid > 0 && pid < GRAD_MAX && grad_slots[pid].in_use) {
    GradSlot *gs = &grad_slots[pid];
    if (gs->n < GRAD_STOP_MAX) {
      gs->off[gs->n] = offset;
      gs->comp[gs->n * 4 + 0] = (double)r / 255.0;
      gs->comp[gs->n * 4 + 1] = (double)g / 255.0;
      gs->comp[gs->n * 4 + 2] = (double)b / 255.0;
      gs->comp[gs->n * 4 + 3] = (double)a / 255.0;
      gs->n++;
    }
  }
}

void cr_grad_drop(int64_t pid) {
  if (pid > 0 && pid < GRAD_MAX && grad_slots[pid].in_use) {
    memset(&grad_slots[pid], 0, sizeof(GradSlot));
  }
}

// 设为当前 source（挂会话 pending），之后 set_fill_color 可覆盖。
void cr_grad_apply(int64_t id, int64_t pid) {
  CrSlot *s = cr_slot(id);
  if (s != NULL && pid > 0 && pid < GRAD_MAX && grad_slots[pid].in_use &&
      grad_slots[pid].n >= 2) {
    GradSlot *gs = &grad_slots[pid];
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGGradientRef g = cs != NULL
        ? CGGradientCreateWithColorComponents(
              cs, (const CGFloat *)gs->comp, (const CGFloat *)gs->off,
              (size_t)gs->n)
        : NULL;
    if (cs != NULL) {
      CGColorSpaceRelease(cs);
    }
    if (g != NULL) {
      if (s->grad != NULL) {
        CGGradientRelease(s->grad);
      }
      // 端点/圆心按 apply 时的用户空间固化到内存坐标（cairo pattern 同语义）
      double x0 = gs->x0, y0 = gs->y0, x1 = gs->x1, y1 = gs->y1;
      cr_user_to_mem(s->ctx, s->h, &x0, &y0);
      cr_user_to_mem(s->ctx, s->h, &x1, &y1);
      s->grad = g;
      s->grad_kind = gs->kind;
      s->grad_p0 = CGPointMake((CGFloat)x0, (CGFloat)y0);
      s->grad_p1 = CGPointMake((CGFloat)x1, (CGFloat)y1);
      s->grad_r0 = gs->r0;
      s->grad_r1 = gs->r1;
    }
  }
  cr_grad_drop(pid);
}

void cr_flush(int64_t id) {
  CGContextRef ctx = cr_of(id);
  if (ctx) {
    CGContextFlush(ctx);
  }
}

// 调用方改过位图后的重灌：CoreGraphics 直接画在调用方缓冲上，无操作。
void cr_reseed(int64_t id) { (void)id; }

// 把会话的 CGContext 交给文本层复用(与 cairo 分支同名函数同模式:那边给
// cairo_t 给 Pango,这边给 CGContext 给 CoreText)。CoreText 画在调用方的
// 上下文上,Painter 的平移/裁剪才会生效;文本层自行局部反转画字(见
// text/stub.c 的 pt_draw_para_ctx)。返回前不改变 CTM/裁剪。
void *cr_session_context(int64_t id) {
  return (void *)cr_of(id);
}

// 视口剔除判交(widget_cull_skip 用):本地矩形(当前用户空间)与设备裁剪框
// 是否相交。四角经 CTM 映到内存坐标取包围盒,与设备裁剪框(翻 y 同口径)判交
// ——与纯 MoonBit 光栅器的 Raster 判交同语义,给 CG 后端补回剔除能力
// (注释见 widget.mbt:整树重画 550ms/帧 的真机主因)。
int cr_rect_visible(int64_t id, double x, double y, double w, double h) {
  CGContextRef ctx = cr_of(id);
  CrSlot *s = cr_slot(id);
  if (!ctx || !s) {
    return 0;
  }
  double px[4] = {x, x + w, x, x + w};
  double py[4] = {y, y, y + h, y + h};
  CGAffineTransform m = CGContextGetCTM(ctx);
  double minx = 1e30, miny = 1e30, maxx = -1e30, maxy = -1e30;
  for (int i = 0; i < 4; i++) {
    double dx = m.a * px[i] + m.c * py[i] + m.tx;
    double dy = m.b * px[i] + m.d * py[i] + m.ty;
    double mx = dx, my = (double)s->h - dy;
    if (mx < minx) minx = mx;
    if (mx > maxx) maxx = mx;
    if (my < miny) miny = my;
    if (my > maxy) maxy = my;
  }
  CGRect b = CGContextGetClipBoundingBox(ctx);
  double bx0 = b.origin.x;
  double bx1 = b.origin.x + b.size.width;
  double by0 = (double)s->h - (b.origin.y + b.size.height);
  double by1 = (double)s->h - b.origin.y;
  return !(maxx <= bx0 || minx >= bx1 || maxy <= by0 || miny >= by1) ? 1 : 0;
}

// 源位图（本栈 Bitmap 布局：BGRA 预乘小端，与 CGImage 同 info）的子矩形 →
// 目标矩形。目标矩形走**内存坐标取整**（与 fill_rect 同口径），源矩形可为
// 小数；CGImageCreateWithImageInRect 对 cairo sub-surface（双线性采样域收在
// 子矩形内）。混合算子与裁剪区沿用会话当前状态。
// 注意：不要把某位图画到它自己（同一块内存既当源又当目标）。
void cr_blit(int64_t id, unsigned char *src, int sw, int sh, double sx,
             double sy, double ssw, double ssh, double dx, double dy,
             double dw, double dh) {
  CrSlot *s = cr_slot(id);
  if (!s || src == NULL || sw < 1 || sh < 1) {
    return;
  }
  if (ssw <= 0.0 || ssh <= 0.0 || dw <= 0.0 || dh <= 0.0) {
    return;
  }
  // 子矩形收进源位图（cairo 的 sub-surface 越界会失败，这里取交集防呆）
  double x0 = sx < 0.0 ? 0.0 : (sx > (double)sw ? (double)sw : sx);
  double y0 = sy < 0.0 ? 0.0 : (sy > (double)sh ? (double)sh : sy);
  double x1 = sx + ssw < 0.0 ? 0.0 : (sx + ssw > (double)sw ? (double)sw : sx + ssw);
  double y1 = sy + ssh < 0.0 ? 0.0 : (sy + ssh > (double)sh ? (double)sh : sy + ssh);
  if (x1 - x0 < 0.5 || y1 - y0 < 0.5) {
    return;
  }
  CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
  CGDataProviderRef prov = CGDataProviderCreateWithData(
      NULL, src, (size_t)sw * (size_t)sh * 4, NULL);
  CGImageRef full = prov != NULL && cs != NULL
      ? CGImageCreate((size_t)sw, (size_t)sh, 8, 32, (size_t)sw * 4, cs,
                      (CGBitmapInfo)(kCGImageAlphaPremultipliedFirst |
                                     kCGBitmapByteOrder32Little),
                      prov, NULL, false, kCGRenderingIntentDefault)
      : NULL;
  if (cs != NULL) {
    CGColorSpaceRelease(cs);
  }
  if (full == NULL) {
    if (prov != NULL) {
      CFRelease(prov);
    }
    return;
  }
  CGImageRef sub = full;
  if (x0 > 0.0 || y0 > 0.0 || x1 < (double)sw || y1 < (double)sh) {
    sub = CGImageCreateWithImageInRect(full,
                                       CGRectMake((CGFloat)x0, (CGFloat)y0,
                                                  (CGFloat)(x1 - x0),
                                                  (CGFloat)(y1 - y0)));
  }
  CGContextRef ctx = s->ctx;
  double d[4];
  int snapped = cr_rect_mem(ctx, s->h, dx, dy, dw, dh, d);
  double tx = snapped ? d[0] : dx;
  double ty = snapped ? d[1] : dy;
  double tw = snapped ? (d[2] - d[0]) : dw;
  double th = snapped ? (d[3] - d[1]) : dh;
  if (tw <= 0.0 || th <= 0.0) {
    // 取整后为空：什么都不画
  } else {
    CGContextSaveGState(ctx);
    if (snapped) {
      // 内存坐标口径（子图 → 取整后的目标矩形，cairo 分支 identity 同构）
      cr_set_ctm(ctx, cr_flip(s->h));
    }
    // 子图已是独立 image（采样域收在子矩形内），直接映射目标矩形；
    // 基准空间 y 向下而 image 原点在左下：局部翻转让 image 正置
    //（真机实验定案：翻转 CTM + Translate(0,y+h)+Scale(1,-1) + rect(x,0,w,h)）。
    CGContextTranslateCTM(ctx, 0.0, (CGFloat)(ty + th));
    CGContextScaleCTM(ctx, 1.0, -1.0);
    CGContextSetInterpolationQuality(ctx, kCGInterpolationMedium);
    CGContextDrawImage(ctx, CGRectMake((CGFloat)tx, 0.0, (CGFloat)tw,
                                       (CGFloat)th), sub);
    CGContextRestoreGState(ctx);
  }
  if (sub != full) {
    CGImageRelease(sub);
  }
  CGImageRelease(full);
  CFRelease(prov);
}

// ---- 静态图 ----

#define IMG_MAX 8

typedef struct {
  CGImageRef img; // +1 归本表，img_free 里 CGImageRelease
  int w;
  int h;
} MacImg;

static MacImg img_slots[IMG_MAX];

static int64_t img_take(CGImageRef img, int w, int h) {
  if (img == NULL || w < 1 || h < 1) {
    if (img != NULL) {
      CGImageRelease(img);
    }
    return 0;
  }
  for (int i = 1; i < IMG_MAX; i++) {
    if (img_slots[i].img == NULL) {
      img_slots[i].img = img;
      img_slots[i].w = w;
      img_slots[i].h = h;
      return (int64_t)i;
    }
  }
  CGImageRelease(img);
  return 0;
}

static CGImageSourceRef source_from_bytes(const void *data, size_t len) {
  CFDataRef d = CFDataCreate(NULL, (const UInt8 *)data, (CFIndex)len);
  if (d == NULL) {
    return NULL;
  }
  CGImageSourceRef s = CGImageSourceCreateWithData(d, NULL);
  CFRelease(d);
  return s;
}

static int64_t img_decode_with_source(CGImageSourceRef src) {
  if (src == NULL) {
    return 0;
  }
  CGImageRef img = CGImageSourceCreateImageAtIndex(src, 0, NULL);
  int64_t h = 0;
  if (img != NULL) {
    h = img_take(img, (int)CGImageGetWidth(img), (int)CGImageGetHeight(img));
  }
  CFRelease(src);
  return h;
}

int64_t img_decode_bytes(unsigned char *data, int len) {
  if (data == NULL || len < 1) {
    return 0;
  }
  return img_decode_with_source(source_from_bytes((const void *)data, (size_t)len));
}

int64_t img_decode_file(const char *path, int len) {
  if (path == NULL || len < 1) {
    return 0;
  }
  char buf[4096];
  if (len >= (int)sizeof(buf)) {
    return 0;
  }
  memcpy(buf, path, (size_t)len);
  buf[len] = '\0';
  CFStringRef p = CFStringCreateWithCString(NULL, buf, kCFStringEncodingUTF8);
  if (p == NULL) {
    return 0;
  }
  CFURLRef url = CFURLCreateWithFileSystemPath(NULL, p, kCFURLPOSIXPathStyle, false);
  CGImageSourceRef src = url != NULL ? CGImageSourceCreateWithURL(url, NULL) : NULL;
  if (url != NULL) {
    CFRelease(url);
  }
  CFRelease(p);
  return img_decode_with_source(src);
}

static CGImageRef img_of(int64_t h) {
  if (h <= 0 || h >= IMG_MAX) {
    return NULL;
  }
  return img_slots[h].img;
}

int img_w(int64_t h) {
  if (h <= 0 || h >= IMG_MAX) {
    return 0;
  }
  return img_slots[h].w;
}

int img_h(int64_t h) {
  if (h <= 0 || h >= IMG_MAX) {
    return 0;
  }
  return img_slots[h].h;
}

// 把 CGImage 画进调用方缓冲：预乘 BGRA（小端 B,G,R,A），与本栈 Bitmap 同源。
// CGBitmapContext 的数据顺序是「内存首行 = 顶行」，而用户空间原点在左下，
// 两者相互抵消，于是 CGContextDrawImage 直出正置像素（不需要翻 y）。
static int draw_cg_to_bgra(CGImageRef img, unsigned char *out, int w, int h) {
  if (img == NULL || out == NULL || w < 1 || h < 1) {
    return 0;
  }
  CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
  CGContextRef ctx = CGBitmapContextCreate(
      out, (size_t)w, (size_t)h, 8, (size_t)w * 4, cs,
      (CGBitmapInfo)(kCGImageAlphaPremultipliedFirst | kCGBitmapByteOrder32Little));
  if (cs != NULL) {
    CGColorSpaceRelease(cs);
  }
  if (ctx == NULL) {
    return 0;
  }
  CGContextDrawImage(ctx, CGRectMake(0, 0, w, h), img);
  CGContextFlush(ctx);
  CFRelease(ctx);
  return 1;
}

int img_copy(int64_t h, unsigned char *out) {
  if (h <= 0 || h >= IMG_MAX) {
    return 0;
  }
  return draw_cg_to_bgra(img_slots[h].img, out, img_slots[h].w, img_slots[h].h);
}

void img_free(int64_t h) {
  if (h > 0 && h < IMG_MAX && img_slots[h].img != NULL) {
    CGImageRelease(img_slots[h].img);
    img_slots[h].img = NULL;
    img_slots[h].w = 0;
    img_slots[h].h = 0;
  }
}

// ---- 动图（GIF）：ImageIO 逐帧合成 ----
//
// ImageIO 给的是**原始子矩形帧**（与 WIC 同一条事实：它不替调用方合成），这里
// 自建整幅画布逐帧合成，口径与 Windows 分支一一对应：
//   - 画布 BGRA、**直通**（非预乘）alpha；合成 dst = src*a + dst*(1-a)；
//   - 帧矩形取 GIF 字典里的 `ImageRectangle`（CGRect 字典表示）（原点=画布左上，y 向下），
//     缺键按整幅 (0,0,w,h)；
//   - disposal（GIF 字典里的 `DisposalMethod`，Number）：2=画完清矩形，
//     3=还原到画本帧前的快照（快照必须在画之前存），0/1/未知=保留；
//   - 延时 `kCGImagePropertyGIFDelayTime`（秒，Number），向下取整到毫秒、
//     读不到退回 100；
//   - 帧号单调递增不回绕（与 Linux/Windows 同口径）；`img_anim_copy` 出口把
//     直通 BGRA 预乘（本栈 Bitmap 是预乘口径，静态图那条也如此）。
// 注：`DisposalMethod` 是 Apple 公开常量（kCGImagePropertyGIFDisposalMethod，键值即
// 字符串 "DisposalMethod"，在 GIF 子字典内）；`ImageRectangle` 才不在公开清单上，实测可读
// （CGRect 字典表示）。真机 showcase 复验已过（2026-11-06：自转/暂停继续/缩放档/透明底）。

#define IMG_MAX_FRAMES 256

typedef struct {
  CGImageSourceRef src;   // +1 归本表
  int count;              // 帧数（>=1）
  int w, h;               // 画布逻辑尺寸
  int index;              // 单调帧号
  int canvas_frame;       // 画布里现在是哪一显示帧（-1=空）
  unsigned char *canvas;  // w*h*4 直通 BGRA
  unsigned char *snap;    // disposal=3 快照
} MacAnim;

static MacAnim *img_anims[IMG_MAX];

static MacAnim *anim_of(int64_t h) {
  if (h <= 0 || h >= IMG_MAX) {
    return NULL;
  }
  return img_anims[h];
}

static int anim_slot(void) {
  for (int i = 1; i < IMG_MAX; i++) {
    if (img_anims[i] == NULL) {
      return i;
    }
  }
  return -1;
}

// 取帧 k 的 GIF 子字典属性（CFNumber/CFDictionary 都走这条）
static CFTypeRef anim_gif_prop(CGImageSourceRef src, int k, CFStringRef key) {
  CFDictionaryRef d = CGImageSourceCopyPropertiesAtIndex(src, (size_t)k, NULL);
  if (d == NULL) {
    return NULL;
  }
  CFDictionaryRef gif = (CFDictionaryRef)CFDictionaryGetValue(d, kCGImagePropertyGIFDictionary);
  CFTypeRef v = NULL;
  if (gif != NULL && CFGetTypeID(gif) == CFDictionaryGetTypeID()) {
    const void *raw = CFDictionaryGetValue(gif, key);
    if (raw != NULL) {
      v = CFRetain(raw); // CFRetain(NULL) 会当场 abort，必须先判
    }
  }
  CFRelease(d);
  return v; // 调用方 CFRelease；NULL 表示没有
}

static double anim_num_or(CGImageSourceRef src, int k, CFStringRef key, double dflt) {
  CFTypeRef v = anim_gif_prop(src, k, key);
  double out = dflt;
  if (v != NULL && CFGetTypeID(v) == CFNumberGetTypeID()) {
    CFNumberGetValue((CFNumberRef)v, kCFNumberDoubleType, &out);
  }
  if (v != NULL) {
    CFRelease(v);
  }
  return out;
}

// 把 CGImage 画进 RGBA 直通缓冲（行宽 w*4），返回 1 成功。
// GIF 帧是索引色位图：CGBitmapContext 的 RGB 目标只认 8bpp 组件图，画索引图
// 会直接失败（实测症状=合成全透明、动图一片空白），所以先试常规路径，失败
// 退回「按调色板手工展开像素」那条（GIF 只有 Indexed 与少量 Direct 形态）。
static int cg_to_rgba_indexed(CGImageRef img, unsigned char *buf, int w, int h) {
  CGImageRef bmp = img;
  CGDataProviderRef provider = NULL;
  // 帧矩形可能比图像小：取子图再读原始索引，越界像素按整图裁掉
  CGImageRef cropped = NULL;
  size_t bw = CGImageGetWidth(img), bh = CGImageGetHeight(img);
  if ((int)bw != w || (int)bh != h) {
    cropped = CGImageCreateWithImageInRect(img, CGRectMake(0, 0, w, h));
    if (cropped != NULL) {
      bmp = cropped;
    }
  }
  provider = CGImageGetDataProvider(bmp);
  const UInt8 *data = NULL;
  CFDataRef raw = provider != NULL ? CGDataProviderCopyData(provider) : NULL;
  int ok = 0;
  if (raw != NULL) {
    data = CFDataGetBytePtr(raw);
    size_t stride = CGImageGetBytesPerRow(bmp);
    CGColorSpaceModel model = CGColorSpaceGetModel(CGImageGetColorSpace(bmp));
    CGImageAlphaInfo alpha = CGImageGetAlphaInfo(bmp) & 0x7;
    if (model == kCGColorSpaceModelIndexed && data != NULL) {
      CGColorSpaceRef img_cs = CGImageGetColorSpace(bmp);
      const UInt8 *pal = NULL;
      size_t pal_len = 0;
      if (img_cs != NULL) {
        UInt8 tmp[256 * 4];
        size_t n = CGColorSpaceGetColorTableCount(img_cs);
        if (n > 0 && n <= 256) {
          CGColorSpaceGetColorTable(img_cs, tmp);
          pal = tmp;
          pal_len = n * 4; // 该 API 恒按 RGBA 每项 4 字节吐出
        }
      }
      if (pal != NULL && pal_len >= 4) {
        int opaque = alpha == kCGImageAlphaNone || alpha == kCGImageAlphaNoneSkipLast ||
          alpha == kCGImageAlphaNoneSkipFirst;
        for (int y = 0; y < h; y++) {
          const UInt8 *row = data + (size_t)y * stride;
          unsigned char *out = buf + ((size_t)y * w) * 4;
          for (int x = 0; x < w; x++) {
            int idx = row[x];
            const UInt8 *c = pal + (size_t)idx * 4;
            out[0] = c[0];
            out[1] = c[1];
            out[2] = c[2];
            out[3] = opaque ? 255 : c[3];
            out += 4;
          }
        }
        ok = 1;
      }
    } else if (data != NULL &&
               CGImageGetBitsPerPixel(bmp) == 32 &&
               (CGImageGetAlphaInfo(bmp) & 0x7) == kCGImageAlphaLast) {
      // 8bit RGBA 直通原样拷（本栈只在 GIF 这条路用它，字节序按系统默认）
      for (int y = 0; y < h; y++) {
        memcpy(buf + ((size_t)y * w) * 4, data + (size_t)y * stride, (size_t)w * 4);
      }
      ok = 1;
    }
  }
  if (raw != NULL) {
    CFRelease(raw);
  }
  if (cropped != NULL) {
    CGImageRelease(cropped);
  }
  return ok;
}

static int cg_to_rgba(CGImageRef img, unsigned char *buf, int w, int h) {
  CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
  CGContextRef ctx = CGBitmapContextCreate(
      buf, (size_t)w, (size_t)h, 8, (size_t)w * 4, cs,
      (CGBitmapInfo)(kCGImageAlphaLast | kCGBitmapByteOrderDefault));
  if (cs != NULL) {
    CGColorSpaceRelease(cs);
  }
  int ok = 0;
  if (ctx != NULL) {
    // CGBitmapContext 原点在左下、行 0 在内存首行=顶行；DrawImage 按用户空间画，
    // 两者抵消后 buf 收到顶行优先的正置像素（与 draw_cg_to_bgra 同结论）。
    CGContextDrawImage(ctx, CGRectMake(0, 0, w, h), img);
    CGContextFlush(ctx);
    CFRelease(ctx);
    ok = 1;
  }
  if (!ok) {
    ok = cg_to_rgba_indexed(img, buf, w, h);
  }
  return ok;
}

static int anim_frame_info(MacAnim *a, int k, int *delay, int *disposal,
                           int *lx, int *ly, int *lw, int *lh) {
  *delay = (int)(anim_num_or(a->src, k, kCGImagePropertyGIFDelayTime, 0.1) *
                 1000.0);
  if (*delay <= 0) {
    *delay = 100; // 口径同 Linux/Windows：读不到退 100ms
  }
  // disposal 与帧矩形两键不在 Apple 公开清单上，键值即这两个字符串；读不到按默认
  *disposal = (int)anim_num_or(a->src, k, CFSTR("DisposalMethod"), 0);
  *lx = 0;
  *ly = 0;
  *lw = a->w;
  *lh = a->h;
  CFTypeRef r = anim_gif_prop(a->src, k, CFSTR("ImageRectangle"));
  if (r != NULL && CFGetTypeID(r) == CFDictionaryGetTypeID()) {
    CGRect rect = CGRectZero;
    if (CGRectMakeWithDictionaryRepresentation((CFDictionaryRef)r, &rect) &&
        rect.size.width > 0 && rect.size.height > 0) {
      *lx = (int)(rect.origin.x + 0.5);
      *ly = (int)(rect.origin.y + 0.5);
      *lw = (int)(rect.size.width + 0.5);
      *lh = (int)(rect.size.height + 0.5);
    }
  }
  if (r != NULL) {
    CFRelease(r);
  }
  return *lw > 0 && *lh > 0;
}

// 帧像素叠进画布（直通 alpha 源覆盖），只碰矩形与画布的交叠区。
static void anim_blend(MacAnim *a, const unsigned char *rgba, int fw, int fh,
                       int lx, int ly, int lw, int lh) {
  int x0 = lx < 0 ? 0 : lx;
  int y0 = ly < 0 ? 0 : ly;
  int x1 = lx + lw;
  int y1 = ly + lh;
  if (x1 > a->w) {
    x1 = a->w;
  }
  if (y1 > a->h) {
    y1 = a->h;
  }
  for (int y = y0; y < y1; y++) {
    int sy = y - ly;
    if (sy >= fh) {
      continue;
    }
    for (int x = x0; x < x1; x++) {
      int sx = x - lx;
      if (sx >= fw) {
        continue;
      }
      const unsigned char *s = rgba + ((size_t)sy * fw + sx) * 4;
      unsigned char *d = a->canvas + ((size_t)y * a->w + x) * 4;
      int al = s[3];
      if (al == 255) {
        d[0] = s[2];
        d[1] = s[1];
        d[2] = s[0];
        d[3] = 255;
      } else if (al > 0) {
        int da = d[3];
        d[0] = (unsigned char)((s[2] * al + d[0] * (255 - al) + 127) / 255);
        d[1] = (unsigned char)((s[1] * al + d[1] * (255 - al) + 127) / 255);
        d[2] = (unsigned char)((s[0] * al + d[2] * (255 - al) + 127) / 255);
        d[3] = (unsigned char)(al + da * (255 - al) / 255);
      }
    }
  }
}

static void anim_clear_rect(MacAnim *a, int lx, int ly, int lw, int lh) {
  int x0 = lx < 0 ? 0 : lx;
  int y0 = ly < 0 ? 0 : ly;
  int x1 = lx + lw > a->w ? a->w : lx + lw;
  int y1 = ly + lh > a->h ? a->h : ly + lh;
  for (int y = y0; y < y1; y++) {
    memset(a->canvas + ((size_t)y * a->w + x0) * 4, 0, (size_t)(x1 - x0) * 4);
  }
}

// 把画布合成到显示帧 idx：从上一个已合成帧继续；回绕（idx 不大于当前合成帧）重头合成。
static void anim_render(MacAnim *a, int idx) {
  if (a->canvas_frame == idx) {
    return;
  }
  size_t bytes = (size_t)a->w * (size_t)a->h * 4;
  int start;
  if (a->canvas_frame >= 0 && idx == a->canvas_frame + 1) {
    start = idx; // 增量续画
  } else {
    memset(a->canvas, 0, bytes);
    a->canvas_frame = -1;
    start = 0;
  }
  for (int k = start; k <= idx; k++) {
    // 先按上一帧的 disposal 收拾画布，再画本帧（copy 出口停在「本帧可见」态）
    if (k > 0) {
      int pd = 0;
      int p2 = 0;
      int plx = 0, ply = 0, plw = 0, plh = 0;
      if (anim_frame_info(a, k - 1, &pd, &p2, &plx, &ply, &plw, &plh)) {
        if (p2 == 2) {
          anim_clear_rect(a, plx, ply, plw, plh);
        } else if (p2 == 3) {
          memcpy(a->canvas, a->snap, bytes);
        }
      }
    }
    int delay = 0;
    int disposal = 0;
    int lx = 0, ly = 0, lw = 0, lh = 0;
    if (!anim_frame_info(a, k, &delay, &disposal, &lx, &ly, &lw, &lh)) {
      continue;
    }
    if (disposal == 3) {
      memcpy(a->snap, a->canvas, bytes); // 要在画本帧**之前**存
    }
    CGImageRef img =
        CGImageSourceCreateImageAtIndex(a->src, (size_t)k, NULL);
    if (img != NULL) {
      int fw = (int)CGImageGetWidth(img);
      int fh = (int)CGImageGetHeight(img);
      unsigned char *px = (unsigned char *)malloc((size_t)fw * fh * 4);
      if (px != NULL) {
        if (cg_to_rgba(img, px, fw, fh)) {
          anim_blend(a, px, fw, fh, lx, ly, lw, lh);
        }
        free(px);
      }
      CGImageRelease(img);
    }
    a->canvas_frame = k;
  }
}

int64_t img_anim_decode_file(const char *path, int len) {
  if (path == NULL || len < 1) {
    return 0;
  }
  char buf[4096];
  if (len >= (int)sizeof(buf)) {
    return 0;
  }
  memcpy(buf, path, (size_t)len);
  buf[len] = '\0';
  CFStringRef p = CFStringCreateWithCString(NULL, buf, kCFStringEncodingUTF8);
  if (p == NULL) {
    return 0;
  }
  CFURLRef url = CFURLCreateWithFileSystemPath(NULL, p, kCFURLPOSIXPathStyle, false);
  CFRelease(p);
  if (url == NULL) {
    return 0;
  }
  CGImageSourceRef src = CGImageSourceCreateWithURL(url, NULL);
  CFRelease(url);
  if (src == NULL) {
    return 0;
  }
  size_t count = CGImageSourceGetCount(src);
  if (count < 1 || count > (size_t)IMG_MAX_FRAMES) {
    CFRelease(src);
    return 0;
  }
  CGImageRef first = CGImageSourceCreateImageAtIndex(src, 0, NULL);
  if (first == NULL) {
    CFRelease(src);
    return 0;
  }
  int sw = (int)CGImageGetWidth(first);
  int sh = (int)CGImageGetHeight(first);
  CGImageRelease(first);
  if (sw < 1 || sh < 1) {
    CFRelease(src);
    return 0;
  }
  int slot = anim_slot();
  if (slot < 0) {
    CFRelease(src);
    return 0;
  }
  MacAnim *a = (MacAnim *)calloc(1, sizeof(MacAnim));
  if (a == NULL) {
    CFRelease(src);
    return 0;
  }
  size_t bytes = (size_t)sw * (size_t)sh * 4;
  a->src = src;
  a->count = (int)count;
  a->w = sw;
  a->h = sh;
  a->canvas = (unsigned char *)calloc(bytes, 1);
  a->snap = (unsigned char *)malloc(bytes);
  a->canvas_frame = -1;
  a->index = 0;
  if (a->canvas == NULL || a->snap == NULL) {
    free(a->canvas);
    free(a->snap);
    free(a);
    CFRelease(src);
    return 0;
  }
  img_anims[slot] = a;
  return (int64_t)slot;
}

// 单帧（PNG/JPEG 或单帧 GIF）算静图：组件按静帧画，不排自转。
int img_anim_is_static(int64_t h) {
  MacAnim *a = anim_of(h);
  return (a == NULL || a->count <= 1) ? 1 : 0;
}

int img_anim_w(int64_t h) {
  MacAnim *a = anim_of(h);
  return a == NULL ? 0 : a->w;
}

int img_anim_h(int64_t h) {
  MacAnim *a = anim_of(h);
  return a == NULL ? 0 : a->h;
}

int img_anim_delay_ms(int64_t h) {
  MacAnim *a = anim_of(h);
  if (a == NULL) {
    return 0;
  }
  int idx = (int)(((long)a->index % (long)a->count + a->count) % a->count);
  int ms = (int)(anim_num_or(a->src, idx, kCGImagePropertyGIFDelayTime, 0.1) *
                 1000.0);
  return ms > 0 ? ms : 100;
}

// 单调递增、不回绕：与 Linux/Windows 同口径（组件侧 looping 判据三平台一致）。
int img_anim_frame(int64_t h) {
  MacAnim *a = anim_of(h);
  return a == NULL ? -1 : a->index;
}

int img_anim_advance(int64_t h) {
  MacAnim *a = anim_of(h);
  if (a == NULL || a->count <= 1) {
    return 0;
  }
  a->index = a->index + 1;
  return 1;
}

int img_anim_copy(int64_t h, unsigned char *out) {
  MacAnim *a = anim_of(h);
  if (a == NULL || out == NULL) {
    return 0;
  }
  int idx = (int)((long)a->index % (long)a->count);
  anim_render(a, idx);
  if (a->canvas_frame != idx) {
    return 0;
  }
  // 直通 BGRA → 预乘（本栈 Bitmap 口径），与静态图那条归 Quartz 预乘略有舍入差，
  // 记档 adaptation.md。
  size_t n = (size_t)a->w * (size_t)a->h;
  for (size_t i = 0; i < n; i++) {
    unsigned char *d = out + i * 4;
    const unsigned char *s = a->canvas + i * 4;
    int al = s[3];
    d[0] = (unsigned char)((s[0] * al + 127) / 255);
    d[1] = (unsigned char)((s[1] * al + 127) / 255);
    d[2] = (unsigned char)((s[2] * al + 127) / 255);
    d[3] = (unsigned char)al;
  }
  return 1;
}

void img_anim_free(int64_t h) {
  MacAnim *a = anim_of(h);
  if (a == NULL) {
    return;
  }
  if (a->src != NULL) {
    CFRelease(a->src);
  }
  free(a->canvas);
  free(a->snap);
  free(a);
  img_anims[h] = NULL;
}

// 落盘（PNG 导出用）：纯写字节，与后端无关，POSIX 路径即可。
int fsw_write_file(const char *path, int plen, unsigned char *data, int dlen) {
  if (path == NULL || plen < 1 || dlen < 0) {
    return 0;
  }
  char buf[4096];
  if (plen >= (int)sizeof(buf)) {
    return 0;
  }
  memcpy(buf, path, (size_t)plen);
  buf[plen] = '\0';
  FILE *f = fopen(buf, "wb");
  if (f == NULL) {
    return 0;
  }
  size_t written = dlen > 0 ? fwrite(data, 1, (size_t)dlen, f) : 0;
  int ok = fclose(f) == 0 && written == (size_t)dlen;
  return ok ? 1 : 0;
}

// （cr_session_context 真实现见前：CoreText 直绘到会话上下文）

// Linux 缺 GTK 开发包时 prebuild 带 WM_STUB_LINUX_PLACEHOLDER 编降级归档，
// 与其余平台共用这一臂占位（零复制）。平台闸只在后面追加占位宏、不能放宽：
// mac 无宏的 native-stub 编译必须仍落空 TU（否则与 prebuild 的 mac 归档
// 双定义），Linux 无宏同理。
#elif (!defined(__linux__) && !defined(__APPLE__)) || \
    defined(WM_STUB_LINUX_PLACEHOLDER)

// 其余平台的后端随各自窗口层落地时补。

#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#if defined(_WIN32)
#define WIN32_LEAN_AND_MEAN
#include <windows.h> // fsw_write_file 的宽字符路径路由
// 图片解码（W9）走 WIC：COM 初始化与 CoCreateInstance 在 objbase.h，GUID 常量由
// wincodec.h 声明、链接期取 windowscodecs.lib（C 模式用不了 __uuidof，同 W20f）
#include <objbase.h>
#include <wincodec.h>
#endif

#if !defined(_WIN32)
// Linux 占位降级(WM_STUB_LINUX_PLACEHOLDER)的 cr_* 空桩:走纯 MoonBit 光栅,
// 探针返回 0/恒可见。Windows 的真实现住 d2d_render.cpp(Direct2D),不在这编
// ——两平台共用这一臂、按 _WIN32 分闸。
int64_t cr_begin(unsigned char *data, int width, int height) {
  (void)data; (void)width; (void)height; return 0;
}
// 渲染后端探测:占位分支走纯 MoonBit 光栅,返回 0。
int cr_available(void) {
  return 0;
}
// 后端细档:占位降级=0(纯光栅)。
int cr_backend_kind(void) {
  return 0;
}
// 视口剔除判交:占位分支无渲染会话,恒可见。
int cr_rect_visible(int64_t id, double x, double y, double w, double h) {
  (void)id; (void)x; (void)y; (void)w; (void)h;
  return 1;
}
void cr_end(int64_t id) { (void)id; }
void cr_begin_path(int64_t id) { (void)id; }
void cr_close_path(int64_t id) { (void)id; }
void cr_move_to(int64_t id, double x, double y) { (void)id; (void)x; (void)y; }
void cr_line_to(int64_t id, double x, double y) { (void)id; (void)x; (void)y; }
void cr_bezier_to(int64_t id, double a, double b, double c, double d, double e, double f) {
  (void)id; (void)a; (void)b; (void)c; (void)d; (void)e; (void)f;
}
void cr_arc(int64_t id, double cx, double cy, double r, double a0, double a1) {
  (void)id; (void)cx; (void)cy; (void)r; (void)a0; (void)a1;
}
void cr_fill(int64_t id) { (void)id; }
void cr_stroke(int64_t id) { (void)id; }
void cr_fill_rect(int64_t id, double x, double y, double w, double h) {
  (void)id; (void)x; (void)y; (void)w; (void)h;
}
void cr_stroke_rect(int64_t id, double x, double y, double w, double h) {
  (void)id; (void)x; (void)y; (void)w; (void)h;
}
void cr_set_fill_rgba(int64_t id, int r, int g, int b, int a) {
  (void)id; (void)r; (void)g; (void)b; (void)a;
}
void cr_set_stroke_rgba(int64_t id, int r, int g, int b, int a) {
  (void)id; (void)r; (void)g; (void)b; (void)a;
}
void cr_set_line_width(int64_t id, double w) { (void)id; (void)w; }
void cr_set_line_cap(int64_t id, int cap) { (void)id; (void)cap; }
void cr_set_line_join(int64_t id, int join) { (void)id; (void)join; }
void cr_set_dash(int64_t id, const double* dashes, int n, double offset) {
  (void)id; (void)dashes; (void)n; (void)offset;
}
void cr_dash_begin(int64_t id) { (void)id; }
void cr_dash_add(int64_t id, double v) { (void)id; (void)v; }
void cr_dash_end(int64_t id, double offset) { (void)id; (void)offset; }
void cr_save(int64_t id) { (void)id; }
void cr_restore(int64_t id) { (void)id; }
void cr_translate(int64_t id, double dx, double dy) { (void)id; (void)dx; (void)dy; }
void cr_scale(int64_t id, double sx, double sy) { (void)id; (void)sx; (void)sy; }
void cr_rotate(int64_t id, double rad) { (void)id; (void)rad; }
void cr_clip_rect(int64_t id, double x, double y, double w, double h) {
  (void)id; (void)x; (void)y; (void)w; (void)h;
}
void cr_clip(int64_t id) { (void)id; }
void cr_set_operator(int64_t id, int mode) { (void)id; (void)mode; }
int64_t cr_grad_linear(double x0, double y0, double x1, double y1) {
  (void)x0; (void)y0; (void)x1; (void)y1; return 0;
}
int64_t cr_grad_radial(double cx, double cy, double r0, double r1) {
  (void)cx; (void)cy; (void)r0; (void)r1; return 0;
}
void cr_grad_stop(int64_t pid, double offset, int r, int g, int b, int a) {
  (void)pid; (void)offset; (void)r; (void)g; (void)b; (void)a;
}
void cr_grad_apply(int64_t id, int64_t pid) { (void)id; (void)pid; }
void cr_grad_drop(int64_t pid) { (void)pid; }
void cr_flush(int64_t id) { (void)id; }
void cr_reseed(int64_t id) { (void)id; }
void cr_blit(int64_t id, unsigned char *src, int sw, int sh, double sx,
             double sy, double ssw, double ssh, double dx, double dy,
             double dw, double dh) {
  (void)id; (void)src; (void)sw; (void)sh; (void)sx; (void)sy; (void)ssw;
  (void)ssh; (void)dx; (void)dy; (void)dw; (void)dh;
}
#endif // !_WIN32(Linux 占位降级的 cr_* 空桩;Windows 真实现住 d2d_render.cpp)

// ---- 图片解码 ----
// Windows 走 WIC（windowscodecs.lib，系统组件，零第三方依赖），与平台矩阵定案
// 一致：渲染是纯 MoonBit 光栅器，只有解码借系统能力。macOS 仍占位（各自动图线
// 随 mac 窗口层落地）。
//
// 三条实测事实（`experiment/img_probe` 探针在真 Windows SDK 下回证）：
//  1. WIC 的 GIF 解码器给的是**原始子矩形帧**——`GetSize` 报帧矩形（实测
//     12x12）、偏移在 `/imgdesc/Left|Top`（实测 14/14），它不替调用方合成；
//     整幅合成是本层职责（Linux 侧 GdkPixbuf 的动画迭代器是替我们做了的）。
//  2. 透明索引**已由 WIC 应用**（帧像素 alpha 实测 0 与 255 两档），所以本层
//     只需「alpha==0 的像素不动画布」——GIF 的透明是「此处保留前帧」而非混合，
//     非透明像素则整像素覆盖。
//  3. `/grctlext/Delay` 单位是**厘秒**（GIF 规格），×10 才是毫秒。
#if defined(_WIN32)

#define IMG_MAX 8
#define IMG_ANIM_MAX 8
// 帧数上限只防病态文件：像素按需现解、不缓存，内存与帧数无关；但回绕时要从 0
// 重放合成，超大帧数的 GIF 会让那一拍变慢，故留一道闸。
#define IMG_MAX_FRAMES 4096

typedef struct {
  unsigned char *px; // straight BGRA（w*h*4），与 Linux 分支的 GdkPixbuf 中间态同形
  int w;
  int h;
} WicImg;

static WicImg img_slots[IMG_MAX];

// WIC 工厂：进程级单例。COM 已初始化则复用（RPC_E_CHANGED_MODE 说明别的套间
// 先初始化过，WIC 仍可用，同 W20f 图标加载）。
static IWICImagingFactory *g_wic = NULL;
static int g_wic_tried = 0;

static IWICImagingFactory *wic_factory(void) {
  if (g_wic != NULL) {
    return g_wic;
  }
  if (g_wic_tried) {
    return NULL;
  }
  g_wic_tried = 1;
  HRESULT hr = CoInitializeEx(NULL, COINIT_APARTMENTTHREADED);
  if (FAILED(hr) && hr != RPC_E_CHANGED_MODE) {
    return NULL;
  }
  // 取 1 号工厂：头文件在 _WIN32_WINNT>=0x0602 时把 CLSID_WICImagingFactory
  // 宏别名到 Win8 才有的 Factory2，显式取 1 号兼容旧系统（vtable 前缀一致，
  // IID 仍用 v1）。C 模式用不了 __uuidof，GUID 常量链接期取（W20f 同款）。
  IWICImagingFactory *f = NULL;
  hr = CoCreateInstance(&CLSID_WICImagingFactory1, NULL, CLSCTX_INPROC_SERVER,
                        &IID_IWICImagingFactory, (void **)&f);
  if (FAILED(hr) || f == NULL) {
    return NULL;
  }
  g_wic = f;
  return g_wic;
}

// UTF-8 → UTF-16：WIC 的文件入口要宽字符，A 版按 ANSI 代码页解中文路径会错
// （同 W14 sys 侧「路径一律 UTF-8 进、宽字符 API 出」的口径）。调用方 free。
static wchar_t *wic_wide(const char *s, int len) {
  if (s == NULL || len < 1) {
    return NULL;
  }
  int n = MultiByteToWideChar(CP_UTF8, 0, s, len, NULL, 0);
  if (n <= 0) {
    return NULL;
  }
  wchar_t *w = (wchar_t *)malloc(((size_t)n + 1) * sizeof(wchar_t));
  if (w == NULL) {
    return NULL;
  }
  MultiByteToWideChar(CP_UTF8, 0, s, len, w, n);
  w[n] = L'\0';
  return w;
}

// PROPVARIANT → int；非整型变体给 -1。
static int wic_prop_int(PROPVARIANT *v) {
  switch (v->vt) {
  case VT_UI1: return (int)v->bVal;
  case VT_UI2: return (int)v->uiVal;
  case VT_UI4: return (int)v->ulVal;
  case VT_I1: return (int)v->cVal;
  case VT_I2: return (int)v->iVal;
  case VT_I4: return (int)v->lVal;
  default: return -1;
  }
}

static int wic_query_int(IWICMetadataQueryReader *r, const wchar_t *name, int *out) {
  PROPVARIANT v;
  PropVariantInit(&v);
  HRESULT hr = r->lpVtbl->GetMetadataByName(r, name, &v);
  int val = SUCCEEDED(hr) ? wic_prop_int(&v) : -1;
  PropVariantClear(&v);
  if (val < 0) {
    return 0;
  }
  *out = val;
  return 1;
}

// GIF 的**逻辑屏幕**尺寸（`/logscrdesc/*`）；非 GIF（PNG/JPEG…）没有这两个
// 属性，给 0 让调用方退回帧尺寸。
static void wic_screen_size(IWICBitmapDecoder *dec, UINT *w, UINT *h) {
  *w = 0;
  *h = 0;
  IWICMetadataQueryReader *r = NULL;
  if (FAILED(dec->lpVtbl->GetMetadataQueryReader(dec, &r)) || r == NULL) {
    return;
  }
  int v = 0;
  if (wic_query_int(r, L"/logscrdesc/Width", &v)) {
    *w = (UINT)v;
  }
  if (wic_query_int(r, L"/logscrdesc/Height", &v)) {
    *h = (UINT)v;
  }
  r->lpVtbl->Release(r);
}

// 一帧 → straight BGRA（w*h*4，行距 w*4）。失败给 NULL。
static unsigned char *wic_frame_bgra(IWICImagingFactory *f,
                                     IWICBitmapFrameDecode *frame, UINT *out_w,
                                     UINT *out_h) {
  IWICFormatConverter *conv = NULL;
  unsigned char *px = NULL;
  HRESULT hr = f->lpVtbl->CreateFormatConverter(f, &conv);
  if (SUCCEEDED(hr)) {
    hr = conv->lpVtbl->Initialize(conv, (IWICBitmapSource *)frame,
                                  &GUID_WICPixelFormat32bppBGRA,
                                  WICBitmapDitherTypeNone, NULL, 0.0,
                                  WICBitmapPaletteTypeCustom);
  }
  if (SUCCEEDED(hr)) {
    UINT w = 0;
    UINT h = 0;
    hr = conv->lpVtbl->GetSize(conv, &w, &h);
    if (SUCCEEDED(hr) && w > 0 && h > 0) {
      UINT stride = w * 4u;
      px = (unsigned char *)malloc((size_t)stride * (size_t)h);
      if (px != NULL) {
        if (FAILED(conv->lpVtbl->CopyPixels(conv, NULL, stride, stride * h, px))) {
          free(px);
          px = NULL;
        } else {
          *out_w = w;
          *out_h = h;
        }
      }
    }
  }
  if (conv != NULL) {
    conv->lpVtbl->Release(conv);
  }
  return px;
}

// 一帧的 GIF 元数据：帧停留（毫秒，缺省/0 统一成 100，与 Linux 分支同口径）、
// disposal 方式、帧在逻辑屏幕里的偏移与尺寸。
static void wic_frame_meta(IWICBitmapFrameDecode *frame, int *delay_ms,
                           int *disposal, int *left, int *top, UINT *fw,
                           UINT *fh) {
  *delay_ms = 100;
  *disposal = 0;
  *left = 0;
  *top = 0;
  UINT w = 0;
  UINT h = 0;
  frame->lpVtbl->GetSize(frame, &w, &h);
  *fw = w;
  *fh = h;
  IWICMetadataQueryReader *r = NULL;
  if (FAILED(frame->lpVtbl->GetMetadataQueryReader(frame, &r)) || r == NULL) {
    return;
  }
  int v = 0;
  if (wic_query_int(r, L"/grctlext/Delay", &v) && v > 0) {
    *delay_ms = v * 10; // 厘秒 → 毫秒
  }
  if (wic_query_int(r, L"/grctlext/Disposal", &v)) {
    *disposal = v;
  }
  if (wic_query_int(r, L"/imgdesc/Left", &v)) {
    *left = v;
  }
  if (wic_query_int(r, L"/imgdesc/Top", &v)) {
    *top = v;
  }
  r->lpVtbl->Release(r);
}

// 把一帧画到整幅画布：alpha==0 的像素跳过（GIF 透明 = 保留前帧），其余整像素
// 覆盖。越界像素丢弃（帧矩形允许超出逻辑屏幕）。
static void wic_draw_frame(unsigned char *canvas, UINT cw, UINT ch,
                           const unsigned char *px, UINT fw, UINT fh, int left,
                           int top) {
  for (UINT y = 0; y < fh; y++) {
    int cy = top + (int)y;
    if (cy < 0 || cy >= (int)ch) {
      continue;
    }
    for (UINT x = 0; x < fw; x++) {
      int cx = left + (int)x;
      if (cx < 0 || cx >= (int)cw) {
        continue;
      }
      const unsigned char *s = px + ((size_t)y * (size_t)fw + (size_t)x) * 4;
      if (s[3] == 0) {
        continue;
      }
      unsigned char *d = canvas + ((size_t)cy * (size_t)cw + (size_t)cx) * 4;
      d[0] = s[0];
      d[1] = s[1];
      d[2] = s[2];
      d[3] = s[3];
    }
  }
}

// disposal==2（restore to background）：把帧矩形清成全透明。
static void wic_clear_rect(unsigned char *canvas, UINT cw, UINT ch, int left,
                           int top, UINT fw, UINT fh) {
  for (UINT y = 0; y < fh; y++) {
    int cy = top + (int)y;
    if (cy < 0 || cy >= (int)ch) {
      continue;
    }
    for (UINT x = 0; x < fw; x++) {
      int cx = left + (int)x;
      if (cx < 0 || cx >= (int)cw) {
        continue;
      }
      unsigned char *d = canvas + ((size_t)cy * (size_t)cw + (size_t)cx) * 4;
      d[0] = 0;
      d[1] = 0;
      d[2] = 0;
      d[3] = 0;
    }
  }
}

// 解码第一帧（静态图入口）。GIF 按**逻辑屏幕**尺寸合成——与 Linux 的
// GdkPixbuf 一致（GdkPixbuf 的 gif 加载器给的就是屏幕尺寸的第一帧），
// 首帧是子矩形时不会被裁成帧矩形大小。
static unsigned char *wic_decode_first(IWICBitmapDecoder *dec, UINT *out_w,
                                       UINT *out_h) {
  IWICImagingFactory *f = wic_factory();
  if (f == NULL) {
    return NULL;
  }
  IWICBitmapFrameDecode *frame = NULL;
  if (FAILED(dec->lpVtbl->GetFrame(dec, 0, &frame)) || frame == NULL) {
    return NULL;
  }
  UINT fw = 0;
  UINT fh = 0;
  unsigned char *px = wic_frame_bgra(f, frame, &fw, &fh);
  int delay = 0;
  int disposal = 0;
  int left = 0;
  int top = 0;
  wic_frame_meta(frame, &delay, &disposal, &left, &top, &fw, &fh);
  frame->lpVtbl->Release(frame);
  if (px == NULL) {
    return NULL;
  }
  UINT sw = 0;
  UINT sh = 0;
  wic_screen_size(dec, &sw, &sh);
  if (sw == 0 || sh == 0) {
    sw = fw;
    sh = fh;
    left = 0;
    top = 0;
  }
  if (left == 0 && top == 0 && sw == fw && sh == fh) {
    *out_w = fw;
    *out_h = fh;
    return px; // 整幅即帧矩形，省一次拷贝
  }
  unsigned char *canvas = (unsigned char *)calloc((size_t)sw * (size_t)sh * 4, 1);
  if (canvas == NULL) {
    free(px);
    return NULL;
  }
  wic_draw_frame(canvas, sw, sh, px, fw, fh, left, top);
  free(px);
  *out_w = sw;
  *out_h = sh;
  return canvas;
}

static int64_t img_take_px(unsigned char *px, UINT w, UINT h) {
  if (px == NULL || w == 0 || h == 0) {
    free(px);
    return 0;
  }
  for (int i = 1; i < IMG_MAX; i++) {
    if (img_slots[i].px == NULL) {
      img_slots[i].px = px;
      img_slots[i].w = (int)w;
      img_slots[i].h = (int)h;
      return i;
    }
  }
  free(px);
  return 0;
}

static WicImg *img_of(int64_t h) {
  if (h > 0 && h < IMG_MAX && img_slots[h].px != NULL) {
    return &img_slots[h];
  }
  return NULL;
}

int64_t img_decode_bytes(unsigned char *data, int len) {
  if (data == NULL || len < 1) {
    return 0;
  }
  IWICImagingFactory *f = wic_factory();
  if (f == NULL) {
    return 0;
  }
  IWICStream *st = NULL;
  IWICBitmapDecoder *dec = NULL;
  unsigned char *px = NULL;
  UINT w = 0;
  UINT h = 0;
  if (SUCCEEDED(f->lpVtbl->CreateStream(f, &st)) && st != NULL &&
      SUCCEEDED(st->lpVtbl->InitializeFromMemory(st, (BYTE *)data, (DWORD)len)) &&
      SUCCEEDED(f->lpVtbl->CreateDecoderFromStream(
          f, (IStream *)st, NULL, WICDecodeMetadataCacheOnDemand, &dec)) &&
      dec != NULL) {
    px = wic_decode_first(dec, &w, &h);
  }
  if (dec != NULL) {
    dec->lpVtbl->Release(dec);
  }
  if (st != NULL) {
    st->lpVtbl->Release(st);
  }
  return img_take_px(px, w, h);
}

int64_t img_decode_file(const char *path, int len) {
  if (path == NULL || len < 1) {
    return 0;
  }
  IWICImagingFactory *f = wic_factory();
  if (f == NULL) {
    return 0;
  }
  wchar_t *w = wic_wide(path, len);
  if (w == NULL) {
    return 0;
  }
  IWICBitmapDecoder *dec = NULL;
  unsigned char *px = NULL;
  UINT iw = 0;
  UINT ih = 0;
  if (SUCCEEDED(f->lpVtbl->CreateDecoderFromFilename(
          f, w, NULL, GENERIC_READ, WICDecodeMetadataCacheOnDemand, &dec)) &&
      dec != NULL) {
    px = wic_decode_first(dec, &iw, &ih);
  }
  if (dec != NULL) {
    dec->lpVtbl->Release(dec);
  }
  free(w);
  return img_take_px(px, iw, ih);
}

int img_w(int64_t h) {
  WicImg *s = img_of(h);
  return s == NULL ? 0 : s->w;
}

int img_h(int64_t h) {
  WicImg *s = img_of(h);
  return s == NULL ? 0 : s->h;
}

// 拷进调用方缓冲：ARGB32 预乘小端（字节 B,G,R,A），预乘取整与 Bitmap::paint
// 同一口径（(c*a+127)/255）——与 Linux 分支逐字同式，保证「编码→解码→再编码」
// 字节稳定。
int img_copy(int64_t h, unsigned char *out) {
  WicImg *s = img_of(h);
  if (s == NULL || out == NULL) {
    return 0;
  }
  for (int y = 0; y < s->h; y++) {
    const unsigned char *src = s->px + (size_t)y * (size_t)s->w * 4;
    unsigned char *d = out + (size_t)y * (size_t)s->w * 4;
    for (int x = 0; x < s->w; x++) {
      unsigned a = src[3];
      d[0] = (unsigned char)((src[0] * a + 127) / 255);
      d[1] = (unsigned char)((src[1] * a + 127) / 255);
      d[2] = (unsigned char)((src[2] * a + 127) / 255);
      d[3] = (unsigned char)a;
      src += 4;
      d += 4;
    }
  }
  return 1;
}

void img_free(int64_t h) {
  if (h > 0 && h < IMG_MAX && img_slots[h].px != NULL) {
    free(img_slots[h].px);
    img_slots[h].px = NULL;
    img_slots[h].w = 0;
    img_slots[h].h = 0;
  }
}

// ---- 动图（GIF）----
// 与 Linux 分支同接口同语义：解码时留在第一帧，组件每拍 advance 一次再取当前帧。
// 像素**按需现解**（不把 N 帧全缓进内存），合成结果缓在 canvas 上——同一帧被反复
// 取（每拍重绘）时不重复解码。
typedef struct {
  IWICBitmapDecoder *dec; // 持有文件句柄，帧现解；释放时一并关掉
  int count;
  int w;
  int h;                 // 逻辑屏幕尺寸
  unsigned char *canvas; // 当前合成结果（straight BGRA）
  int canvas_frame;      // canvas 反映的帧号（-1 = 空）
  unsigned char *snap;   // disposal==3（还原到前一帧）的快照
  int64_t index;         // 单调递增的对外帧号（与 Linux 分支同口径，见 img_anim_frame）
} WicAnim;

static WicAnim *img_anims[IMG_ANIM_MAX];

static int anim_slot(void) {
  for (int i = 1; i < IMG_ANIM_MAX; i++) {
    if (img_anims[i] == NULL) {
      return i;
    }
  }
  return -1;
}

static WicAnim *anim_of(int64_t h) {
  if (h <= 0 || h >= IMG_ANIM_MAX) {
    return NULL;
  }
  return img_anims[h];
}

// 第 k 帧的元数据（不取像素，便宜）。
static int anim_frame_info(WicAnim *a, int k, int *delay_ms, int *disposal,
                           int *left, int *top, UINT *fw, UINT *fh) {
  IWICBitmapFrameDecode *fr = NULL;
  if (FAILED(a->dec->lpVtbl->GetFrame(a->dec, (UINT)k, &fr)) || fr == NULL) {
    return 0;
  }
  wic_frame_meta(fr, delay_ms, disposal, left, top, fw, fh);
  fr->lpVtbl->Release(fr);
  return 1;
}

static unsigned char *anim_frame_px(WicAnim *a, int k, UINT *fw, UINT *fh) {
  IWICImagingFactory *f = wic_factory();
  if (f == NULL) {
    return NULL;
  }
  IWICBitmapFrameDecode *fr = NULL;
  if (FAILED(a->dec->lpVtbl->GetFrame(a->dec, (UINT)k, &fr)) || fr == NULL) {
    return NULL;
  }
  unsigned char *px = wic_frame_bgra(f, fr, fw, fh);
  fr->lpVtbl->Release(fr);
  return px;
}

// 把 canvas 推进到显示帧 idx。逐帧前进走增量（只收尾上一帧的 disposal 再画本帧）；
// 跳帧/回绕则从 0 重放（disposal==3 要「画本帧之前的画布」，重放天然给出）。
static void anim_render(WicAnim *a, int idx) {
  if (a->canvas_frame == idx) {
    return;
  }
  size_t bytes = (size_t)a->w * (size_t)a->h * 4;
  int k_first;
  if (a->canvas_frame >= 0 && a->canvas_frame + 1 == idx) {
    k_first = idx; // 本帧已在画布上，只需先按上一帧的 disposal 收尾
  } else {
    memset(a->canvas, 0, bytes);
    a->canvas_frame = -1;
    k_first = 0;
  }
  for (int k = k_first; k <= idx; k++) {
    if (k > 0) {
      // 上一帧（k-1）的收尾：只要 disposal 与矩形，延时用不上
      int prev_delay = 0;
      int d = 0;
      int l = 0;
      int t = 0;
      UINT fw = 0;
      UINT fh = 0;
      if (anim_frame_info(a, k - 1, &prev_delay, &d, &l, &t, &fw, &fh)) {
        if (d == 2) {
          wic_clear_rect(a->canvas, (UINT)a->w, (UINT)a->h, l, t, fw, fh);
        } else if (d == 3) {
          memcpy(a->canvas, a->snap, bytes);
        }
      }
    }
    int delay = 0;
    int disposal = 0;
    int left = 0;
    int top = 0;
    UINT fw = 0;
    UINT fh = 0;
    if (!anim_frame_info(a, k, &delay, &disposal, &left, &top, &fw, &fh)) {
      continue;
    }
    if (disposal == 3) {
      memcpy(a->snap, a->canvas, bytes); // 要在画本帧**之前**存
    }
    UINT pw = 0;
    UINT ph = 0;
    unsigned char *px = anim_frame_px(a, k, &pw, &ph);
    if (px != NULL) {
      wic_draw_frame(a->canvas, (UINT)a->w, (UINT)a->h, px, pw, ph, left, top);
      free(px);
    }
    a->canvas_frame = k;
  }
}

int64_t img_anim_decode_file(const char *path, int len) {
  if (path == NULL || len < 1) {
    return 0;
  }
  IWICImagingFactory *f = wic_factory();
  if (f == NULL) {
    return 0;
  }
  wchar_t *w = wic_wide(path, len);
  if (w == NULL) {
    return 0;
  }
  IWICBitmapDecoder *dec = NULL;
  HRESULT hr = f->lpVtbl->CreateDecoderFromFilename(
      f, w, NULL, GENERIC_READ, WICDecodeMetadataCacheOnDemand, &dec);
  free(w);
  if (FAILED(hr) || dec == NULL) {
    return 0;
  }
  UINT count = 0;
  dec->lpVtbl->GetFrameCount(dec, &count);
  if (count < 1 || count > (UINT)IMG_MAX_FRAMES) {
    dec->lpVtbl->Release(dec);
    return 0;
  }
  UINT sw = 0;
  UINT sh = 0;
  wic_screen_size(dec, &sw, &sh);
  if (sw == 0 || sh == 0) {
    IWICBitmapFrameDecode *fr = NULL;
    if (FAILED(dec->lpVtbl->GetFrame(dec, 0, &fr)) || fr == NULL) {
      dec->lpVtbl->Release(dec);
      return 0;
    }
    fr->lpVtbl->GetSize(fr, &sw, &sh);
    fr->lpVtbl->Release(fr);
  }
  if (sw == 0 || sh == 0) {
    dec->lpVtbl->Release(dec);
    return 0;
  }
  int slot = anim_slot();
  if (slot < 0) {
    dec->lpVtbl->Release(dec);
    return 0;
  }
  WicAnim *a = (WicAnim *)calloc(1, sizeof(WicAnim));
  if (a == NULL) {
    dec->lpVtbl->Release(dec);
    return 0;
  }
  size_t bytes = (size_t)sw * (size_t)sh * 4;
  a->dec = dec;
  a->count = (int)count;
  a->w = (int)sw;
  a->h = (int)sh;
  a->canvas = (unsigned char *)calloc(bytes, 1);
  a->snap = (unsigned char *)malloc(bytes);
  a->canvas_frame = -1;
  a->index = 0;
  if (a->canvas == NULL || a->snap == NULL) {
    free(a->canvas);
    free(a->snap);
    free(a);
    dec->lpVtbl->Release(dec);
    return 0;
  }
  img_anims[slot] = a;
  return (int64_t)slot;
}

// 单帧（PNG/JPEG 或单帧 GIF）算静图：组件按静帧画，不排自转。
int img_anim_is_static(int64_t h) {
  WicAnim *a = anim_of(h);
  return (a == NULL || a->count <= 1) ? 1 : 0;
}

int img_anim_w(int64_t h) {
  WicAnim *a = anim_of(h);
  return a == NULL ? 0 : a->w;
}

int img_anim_h(int64_t h) {
  WicAnim *a = anim_of(h);
  return a == NULL ? 0 : a->h;
}

int img_anim_delay_ms(int64_t h) {
  WicAnim *a = anim_of(h);
  if (a == NULL) {
    return 0;
  }
  int delay = 100;
  int d = 0;
  int l = 0;
  int t = 0;
  UINT fw = 0;
  UINT fh = 0;
  anim_frame_info(a, (int)(a->index % (int64_t)a->count), &delay, &d, &l, &t, &fw,
                  &fh);
  return delay;
}

// 单调递增、不回绕：与 Linux 分支同口径（GdkPixbuf 的迭代器同样只加不减），
// 组件侧 `looping=false` 的「帧号回到 0」判据因此在两平台都不触发——不改
// 这条既有语义，见 docs/zh/adaptation.md。
int img_anim_frame(int64_t h) {
  WicAnim *a = anim_of(h);
  return a == NULL ? -1 : (int)a->index;
}

// 前进一帧：帧号 +1，显示帧取模。多帧动画每次都是真换帧（模空间里相邻两帧
// 必不同），故恒回报 1；单帧恒 0。
int img_anim_advance(int64_t h) {
  WicAnim *a = anim_of(h);
  if (a == NULL || a->count <= 1) {
    return 0;
  }
  a->index = a->index + 1;
  return 1;
}

int img_anim_copy(int64_t h, unsigned char *out) {
  WicAnim *a = anim_of(h);
  if (a == NULL || out == NULL) {
    return 0;
  }
  int idx = (int)(a->index % (int64_t)a->count);
  anim_render(a, idx);
  if (a->canvas_frame != idx) {
    return 0;
  }
  // straight BGRA → 预乘，与 img_copy 同式
  for (int y = 0; y < a->h; y++) {
    const unsigned char *src = a->canvas + (size_t)y * (size_t)a->w * 4;
    unsigned char *d = out + (size_t)y * (size_t)a->w * 4;
    for (int x = 0; x < a->w; x++) {
      unsigned al = src[3];
      d[0] = (unsigned char)((src[0] * al + 127) / 255);
      d[1] = (unsigned char)((src[1] * al + 127) / 255);
      d[2] = (unsigned char)((src[2] * al + 127) / 255);
      d[3] = (unsigned char)al;
      src += 4;
      d += 4;
    }
  }
  return 1;
}

void img_anim_free(int64_t h) {
  WicAnim *a = anim_of(h);
  if (a == NULL) {
    return;
  }
  if (a->dec != NULL) {
    a->dec->lpVtbl->Release(a->dec);
  }
  free(a->canvas);
  free(a->snap);
  free(a);
  img_anims[h] = NULL;
}

#else

// 其余平台（macOS）：各自动图线随 mac 窗口层落地时补。
int64_t img_decode_bytes(unsigned char *data, int len) {
  (void)data; (void)len; return 0;
}
int64_t img_decode_file(const char *path, int len) {
  (void)path; (void)len; return 0;
}
int img_w(int64_t h) { (void)h; return 0; }
int img_h(int64_t h) { (void)h; return 0; }
int img_copy(int64_t h, unsigned char *out) { (void)h; (void)out; return 0; }
void img_free(int64_t h) { (void)h; }

// 动图（GIF）：无后端，一律「解不出动图」，组件退回静帧
int64_t img_anim_decode_file(const char *path, int len) { (void)path; (void)len; return 0; }
int img_anim_is_static(int64_t h) { (void)h; return 1; }
int img_anim_w(int64_t h) { (void)h; return 0; }
int img_anim_h(int64_t h) { (void)h; return 0; }
int img_anim_delay_ms(int64_t h) { (void)h; return 0; }
int img_anim_frame(int64_t h) { (void)h; return -1; }
int img_anim_advance(int64_t h) { (void)h; return 0; }
int img_anim_copy(int64_t h, unsigned char *out) { (void)h; (void)out; return 0; }
void img_anim_free(int64_t h) { (void)h; }

#endif
// 落盘（PNG 导出用）：把内存里的字节写进 path（UTF-8 字节串）。这条路径
// 不依赖任何图形后端——纯 MoonBit 的 png.mbt 出字节，本函数只管写字节，
// 所以占位分支也要真实现（写死 return 0 会让图表导出在 Windows 上恒失败）。
int fsw_write_file(const char *path, int plen, unsigned char *data, int dlen) {
  if (path == NULL || plen < 1 || dlen < 0) {
    return 0;
  }
  char buf[4096];
  if (plen >= (int)sizeof(buf)) {
    return 0;
  }
  memcpy(buf, path, (size_t)plen);
  buf[plen] = '\0';
  FILE *f;
#if defined(_WIN32)
  // 宽字符路由：A 版按 ANSI 代码页解路径，中文用户名目录（%TEMP% 常见）
  // 会写到错的地方甚至失败
  int n = MultiByteToWideChar(CP_UTF8, 0, buf, -1, NULL, 0);
  if (n <= 0) {
    return 0;
  }
  wchar_t *wp = (wchar_t *)malloc(sizeof(wchar_t) * (size_t)n);
  if (wp == NULL) {
    return 0;
  }
  MultiByteToWideChar(CP_UTF8, 0, buf, -1, wp, n);
  f = _wfopen(wp, L"wb");
  free(wp);
#else
  f = fopen(buf, "wb");
#endif
  if (f == NULL) {
    return 0;
  }
  size_t written = dlen > 0 ? fwrite(data, 1, (size_t)dlen, f) : 0;
  return (fclose(f) == 0 && written == (size_t)dlen) ? 1 : 0;
}

#if !defined(_WIN32)
void *cr_session_context(int64_t id) {
  (void)id;
  return 0;
}
#endif // !_WIN32(Windows 由 d2d_render.cpp 提供)


#endif
// Linux 上 native-stub 的那次编译（无宏）落不进任何分支，编出空翻译单元——
// 真实现由 prebuild 的归档提供，这里绝不能再定义一份（双定义）。
