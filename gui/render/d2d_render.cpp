// Windows 渲染层的 Direct2D 实现（C++ TU，由 native-stub 直接编——与 text 层
// dwrite_text.cpp 同例：d2d1_1.h 的 C++ 接口 C TU 编不了，moon 认 .cpp 实测）。
//
// 与 cairo(Linux)/CoreGraphics(mac) 分支逐条同构的 cr_* 接口面：
//   会话槽 16、目标位图归 MoonBit、用户空间 = 内存行坐标（y 向下，D2D 的
//   target 空间天然同向，**无需翻转**）。
//
// 渲染目标：自持 WIC 位图 + CreateWicBitmapRenderTarget（SOFTWARE + BGRA 预乘），
// cr_flush/cr_end 时 EndDraw + Lock 读回拷进调用方缓冲——与文本层 ptw_canvas
// 同款陷阱与解法（WIC 不能 CreateBitmapFromMemory 包外部缓冲，读不回；见
// dwrite_text.cpp 的长注释）。资源跨 cr_begin 复用（尺寸只增不减的槽策略）：
// 文本层实测每调用新建一套是 ~2.6ms，一帧几十次会把窗口拖成「未响应」。
//
// 与 cairo 基准的差异项（真机验证后逐条收紧）：
//   - 混合模式：Direct2D 无逐像素 Porter-Duff 复合面（CG/cairo 有），只
//     SetPrimitiveBlend 四档——copy / plusLighter 两档可对，其余退 SourceOver
//   - cr_clip（路径裁剪）：v1 退化到路径 bbox 的轴对齐裁剪（圆角精确 mask TODO，
//     接口面不变）
//   - cr_arc：折线展开（~8° 步进，弦高误差 <0.3%r），不依赖 D2D 弧的方向语义
//   - cr_stroke 的渐变：D2D DrawPath 吃任意 brush，原生支持（比 CG 的
//     clip+draw 还顺）；brush 端点是「用户空间随 CTM」语义（cairo 是 apply 时
//     固化——差异仅在 apply 与绘制之间改 CTM 的罕见路径）
//
// 槽策略：cr_end 不销毁 WIC/RT/刷子（标记空闲），cr_begin 按尺寸复用；
// 16 槽覆盖「主窗 + 离屏画布」的常见组合，尺寸抖动场景退化为重建。

#if defined(_WIN32)

#define WIN32_LEAN_AND_MEAN
#include <windows.h>

#include <d2d1.h>
#include <d2d1_1.h>    // ID2D1DeviceContext::SetPrimitiveBlend（混合）
#include <d2d1helper.h>
#include <wincodec.h>
#include <math.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <stdio.h>
#include <vector>

// ---------------------------------------------------------------------------
// 进程级工厂：WIC（自建一份，COM 初始化容 S_FALSE / RPC_E_CHANGED_MODE）与
// D2D（SINGLE_THREADED，本栈全部绘制在主线程）。与 text 层各自持一份工厂
//（跨 TU 的匿名 namespace 符号不共享），互不冲突。
// ---------------------------------------------------------------------------

static IWICImagingFactory *g_wic = nullptr;
static ID2D1Factory *g_d2d = nullptr;

static IWICImagingFactory *d2r_wic_factory() {
  if (g_wic != nullptr) {
    return g_wic;
  }
  HRESULT hr = CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);
  if (FAILED(hr) && hr != RPC_E_CHANGED_MODE) {
    return nullptr;
  }
  IWICImagingFactory *f = nullptr;
  if (FAILED(CoCreateInstance(CLSID_WICImagingFactory, nullptr,
                              CLSCTX_INPROC_SERVER,
                              __uuidof(IWICImagingFactory),
                              reinterpret_cast<void **>(&f)))) {
    return nullptr;
  }
  g_wic = f;
  return g_wic;
}

static ID2D1Factory *d2r_d2d_factory() {
  if (g_d2d != nullptr) {
    return g_d2d;
  }
  ID2D1Factory *f = nullptr;
  if (FAILED(D2D1CreateFactory(D2D1_FACTORY_TYPE_SINGLE_THREADED,
                               __uuidof(ID2D1Factory), nullptr,
                               reinterpret_cast<void **>(&f)))) {
    return nullptr;
  }
  g_d2d = f;
  return g_d2d;
}

// ---------------------------------------------------------------------------
// 会话槽
// ---------------------------------------------------------------------------

#define CR_MAX 16
#define CR_DASH_MAX 16
#define GRAD_MAX 16
#define GRAD_STOP_MAX 16

struct CrSlot {
  int in_use;
  int w;
  int h;
  unsigned char *data;             // 拷出目标（会话期间由 MoonBit 持有）
  IWICBitmap *wic;
  ID2D1RenderTarget *rt;
  ID2D1SolidColorBrush *solid;     // 纯色刷（SetColor 复用）
  ID2D1DeviceContext *dctx;        // QI 成功才有（混合模式用）
  ID2D1Brush *grad;                // pending 渐变（apply 设入，fill/stroke 消费）
  int grad_kind;                   // 0 无 / 1 linear / 2 radial
  double gp0x, gp0y, gp1x, gp1y;   // 端点（用户空间）
  double gr0, gr1;
  double lw;                       // 现行线宽
  int blend;                       // 现行算子编号
  bool in_draw;
  // 路径积累（cairo 语义：fill/stroke 消费路径）
  bool has_pt;
  double px, py;                   // 当前点
  std::vector<std::vector<D2D1_POINT_2F>> subs;
  std::vector<bool> sub_closed;
  // 线态
  int cap;
  int join;
  double dashes[CR_DASH_MAX];
  int dash_n;
  double dash_offset;
  int dash_ver;
  ID2D1StrokeStyle *stroke_style;  // 线态指纹变化时重建
  int ss_cap, ss_join, ss_dn;
  int ss_dv; // 虚线图案版本（图案值变了也要重建 StrokeStyle，只比段数会漏）
  // 裁剪栈与变换栈（save/restore 的 D2D 映射：clip 走 Push/Pop 记账，变换走栈）
  std::vector<D2D1_RECT_F> clip_stack;
  std::vector<int> save_depth;
  std::vector<D2D1_MATRIX_3X2_F> xf_stack;
  std::vector<int> blend_stack; // 混合算子是会话状态，save/restore 要成对
  // D2D 自己的裁剪栈记账：EndDraw/BeginDraw 不清裁剪，跨会话会越积越多，
  // 陈旧视口裁剪会把视口外的内容整块裁掉（真机：标记块消失、行还在）。
  int d2d_clips = 0;
};

static CrSlot cr_slots[CR_MAX];

static void d2r_apply_blend(CrSlot *s, int mode);

// 用户矩形 → 设备矩形（四角包围盒）：裁剪记账存设备坐标，重压时不依赖
// 当时的 CTM。控件绘制在 p.translate 之后调 flush（cr_flush），重开批次
// 会按**当时的 CTM** 重压裁剪栈——存用户坐标就会被控件平移再变换一次，
// 裁剪框整体偏移、内容左半边被裁空（真机“悬停后内容空白、移开恢复”）。
static D2D1_RECT_F d2r_device_rect(CrSlot *s, const D2D1_RECT_F &r) {
  D2D1_MATRIX_3X2_F m;
  s->rt->GetTransform(&m);
  const FLOAT xs[4] = {r.left, r.right, r.left, r.right};
  const FLOAT ys[4] = {r.top, r.top, r.bottom, r.bottom};
  FLOAT lx = 1e30f, ly = 1e30f, hx = -1e30f, hy = -1e30f;
  for (int i = 0; i < 4; i++) {
    const FLOAT x = xs[i] * m._11 + ys[i] * m._21 + m._31;
    const FLOAT y = xs[i] * m._12 + ys[i] * m._22 + m._32;
    if (x < lx) lx = x;
    if (x > hx) hx = x;
    if (y < ly) ly = y;
    if (y > hy) hy = y;
  }
  return D2D1::RectF(lx, ly, hx, hy);
}

// D2D 裁剪栈的成对记账：所有 Push/Pop 都走这两个口。存设备矩形给重压用。
static void d2r_push_clip(CrSlot *s, const D2D1_RECT_F &r) {
  D2D1_RECT_F dev = d2r_device_rect(s, r);
  s->rt->PushAxisAlignedClip(r, D2D1_ANTIALIAS_MODE_ALIASED);
  s->d2d_clips++;
  s->clip_stack.push_back(dev);
}

// 重开绘制批次后按记账重压：设备矩形 + 恒等变换，与压入时的 CTM 无关。
static void d2r_repush_clips(CrSlot *s) {
  if (s->clip_stack.empty()) {
    return;
  }
  D2D1_MATRIX_3X2_F keep;
  s->rt->GetTransform(&keep);
  s->rt->SetTransform(D2D1::Matrix3x2F::Identity());
  for (const D2D1_RECT_F &dev : s->clip_stack) {
    s->rt->PushAxisAlignedClip(dev, D2D1_ANTIALIAS_MODE_ALIASED);
    s->d2d_clips++;
  }
  s->rt->SetTransform(keep);
}

static void d2r_pop_clip(CrSlot *s) {
  if (s->d2d_clips > 0) {
    s->rt->PopAxisAlignedClip();
    s->d2d_clips--;
  }
}

static void d2r_pop_all_clips(CrSlot *s) {
  while (s->d2d_clips > 0) {
    d2r_pop_clip(s);
  }
}

static CrSlot *cr_slot(int64_t id) {
  if (id > 0 && id < CR_MAX && cr_slots[id].in_use) {
    return &cr_slots[id];
  }
  return nullptr;
}

static void cr_slot_release_res(CrSlot *s) {
  if (s->solid != nullptr) {
    s->solid->Release();
    s->solid = nullptr;
  }
  if (s->grad != nullptr) {
    s->grad->Release();
    s->grad = nullptr;
  }
  if (s->dctx != nullptr) {
    s->dctx->Release();
    s->dctx = nullptr;
  }
  if (s->stroke_style != nullptr) {
    s->stroke_style->Release();
    s->stroke_style = nullptr;
  }
  if (s->rt != nullptr) {
    s->rt->Release();
    s->rt = nullptr;
  }
  if (s->wic != nullptr) {
    s->wic->Release();
    s->wic = nullptr;
  }
  s->w = 0;
  s->h = 0;
  s->data = nullptr;
}

// EndDraw + WIC Lock 读回整幅拷进调用方缓冲。
// 会话开始：把调用方缓冲的当前内容灌进目标。不能只写 WIC——D2D 的 surface
// 才是权威，直写 WIC 内容不一定可见；改为 Clear + DrawBitmap（要求已在
// BeginDraw 内且没有生效裁剪，调用点保证）。cairo/CG 无此步（直接画在
// 调用方缓冲上）。
static void cr_seed_target(CrSlot *s) {
  if (s->wic == nullptr || s->rt == nullptr || s->data == nullptr) {
    return;
  }
  // 整幅播种必须在恒等变换下做：中途 reseed 发生时当前 CTM 往往带着控件
  // 平移/缩放，不重置会把整幅内容再平移一次（毛玻璃错位、条带首帧颜色错行）。
  D2D1_MATRIX_3X2_F keep;
  s->rt->GetTransform(&keep);
  s->rt->SetTransform(D2D1::Matrix3x2F::Identity());
  s->rt->Clear(D2D1::ColorF(0.0f, 0.0f, 0.0f, 0.0f));
  D2D1_BITMAP_PROPERTIES bp = D2D1::BitmapProperties(
      D2D1::PixelFormat(DXGI_FORMAT_B8G8R8A8_UNORM,
                        D2D1_ALPHA_MODE_PREMULTIPLIED));
  ID2D1Bitmap *bmp = nullptr;
  if (SUCCEEDED(s->rt->CreateBitmap(
          D2D1::SizeU(UINT(s->w), UINT(s->h)), s->data, UINT(s->w) * 4, bp,
          &bmp)) &&
      bmp != nullptr) {
    s->rt->DrawBitmap(bmp, D2D1::RectF(0.0f, 0.0f, (FLOAT)s->w, (FLOAT)s->h),
                      1.0f, D2D1_BITMAP_INTERPOLATION_MODE_LINEAR, nullptr);
    bmp->Release();
  }
  s->rt->SetTransform(keep);
}

// EndDraw 失败时该批绘制整体不提交：WIC 位图里留在会话开始时的旧像素，
// 读回拷进调用方缓冲的也是旧帧——绘制在跑、屏上却冻住，且此前返回值从未
// 被检查、完全无读数。这里把 HRESULT 落 stdout（LOG_FILE 改道后 stderr 落
// NUL——两流同文件 UCRT 必撞 sharing violation，见 gui/win/stub.c——诊断
// 随 stdout 流进同一日志），同一错误族只报一次不刷屏；失败后的恢复靠下一
// 会话干净重开（BeginDraw 新批 + 按记账重压裁剪），持续失败看读数定位根因。
static void cr_report_enddraw(HRESULT hr) {
  if (SUCCEEDED(hr)) {
    return;
  }
  static volatile LONG seen = 0;
  LONG bit = 1L << ((hr >> 16) & 0x1F);
  if (InterlockedOr(&seen, bit) & bit) {
    return; // 该错误族已报过
  }
  fprintf(stdout, "nativegui-d2d: EndDraw 失败 hr=0x%08lX（该批绘制未提交，此族此后不重复报）\n",
          (unsigned long)hr);
  fflush(stdout);
}

static void cr_end_draw_and_copy(CrSlot *s) {
  if (!s->in_draw) {
    return;
  }
  // 收笔前必须把本会话所有 PushAxisAlignedClip 配对拍掉：D2D 要求
  // EndDraw 时裁剪栈为空，否则返回 D2DERR_PUSH_POP_UNBALANCED(0x88990016)
  // 并整批丢弃——WIC 位图保留旧像素，画面冻在上一帧。MoonBit 侧的裁剪语义
  // 是「会话级」（如整帧损伤区裁剪不 restore，靠会话结束清理，cairo/光栅
  // 直接画在调用方缓冲上天然如此），所以这层翻译由 D2D 适配负责。
  // 失败后 D2D 内部栈不会重置，下个会话再重压就会越积越多、永久失败——
  // 首帧成功、之后全冻的现场即由此而来。
  d2r_pop_all_clips(s);
  cr_report_enddraw(s->rt->EndDraw(nullptr, nullptr));
  s->in_draw = false;
  s->d2d_clips = 0; // 上面已拍完，这里归零是兜底（EndDraw 也会清裁剪状态）
  IWICBitmapLock *lock = nullptr;
  WICRect wr = {0, 0, s->w, s->h};
  if (SUCCEEDED(s->wic->Lock(&wr, WICBitmapLockRead, &lock))) {
    UINT stride = 0;
    UINT cb = 0;
    BYTE *pixels = nullptr;
    if (SUCCEEDED(lock->GetStride(&stride)) &&
        SUCCEEDED(lock->GetDataPointer(&cb, &pixels)) && pixels != nullptr) {
      const size_t row_bytes = size_t(s->w) * 4;
      if (stride == row_bytes) {
        memcpy(s->data, pixels, row_bytes * size_t(s->h));
      } else {
        for (int y = 0; y < s->h; y++) {
          memcpy(s->data + size_t(y) * row_bytes,
                 pixels + size_t(y) * stride, row_bytes);
        }
      }
    }
    lock->Release();
  }
}

static void cr_begin_draw(CrSlot *s) {
  if (!s->in_draw) {
    s->rt->BeginDraw();
    s->in_draw = true;
    // 重压裁剪前核对 CTM：clip_stack 存的是**用户坐标**，Push 按当前 CTM
    // 变换。若收笔/重开时有未 restore 的 translate 残留，重压的裁剪框会
    // 被平移带走（真机：悬停局部重绘后内容整体右移、左侧空白）。这里把
    // 非零平移落一行读数，便于定位泄漏来源。
    // EndDraw 会带走 Push 的裁剪：按记账重压（设备矩形 + 恒等变换）
    d2r_repush_clips(s);
  }
}

// ---------------------------------------------------------------------------
// 探针与跨包出口
// ---------------------------------------------------------------------------

extern "C" int cr_available(void) {
  return 1;
}

extern "C" int cr_backend_kind(void) {
  return 3; // d2d
}

extern "C" int cr_rect_visible(int64_t id, double x, double y, double w, double h) {
  CrSlot *s = cr_slot(id);
  if (!s) {
    return 0;
  }
  // 当前裁剪框 = clip 栈顶（无裁剪 = 整幅，恒可见）
  if (s->clip_stack.empty()) {
    return 1;
  }
  const D2D1_RECT_F &c = s->clip_stack.back();
  return !(x + w <= c.left || x >= c.right || y + h <= c.top ||
           y >= c.bottom)
             ? 1
             : 0;
}

extern "C" void *cr_session_context(int64_t id) {
  CrSlot *s = cr_slot(id);
  return s ? (void *)s->rt : nullptr;
}

// 盒裁剪（文本直绘的溢出兜底，pt_draw_box_cr/rt_draw_cr 用）：走 render 侧的
// 裁剪栈（Push/Pop 与 cr_save/restore 的深度记账一致，不会错配）。宽或高为 0
// 的轴不裁（用大框）。
extern "C" void cr_push_box_clip(int64_t id, double x, double y, double w, double h) {
  CrSlot *s = cr_slot(id);
  if (!s) {
    return;
  }
  double cw = w > 0.0 ? w : 1e9;
  double ch = h > 0.0 ? h : 1e9;
  D2D1_RECT_F r = D2D1::RectF((FLOAT)x, (FLOAT)y, (FLOAT)(x + cw),
                              (FLOAT)(y + ch));
  d2r_push_clip(s, r);
}

extern "C" void cr_pop_clip(int64_t id) {
  CrSlot *s = cr_slot(id);
  if (!s || s->clip_stack.empty()) {
    return;
  }
  d2r_pop_clip(s);
  s->clip_stack.pop_back();
}

// ---------------------------------------------------------------------------
// 会话生命周期
// ---------------------------------------------------------------------------

extern "C" int64_t cr_begin(unsigned char *data, int width, int height) {
  if (data == nullptr || width < 1 || height < 1) {
    return 0;
  }
  IWICImagingFactory *wic = d2r_wic_factory();
  ID2D1Factory *d2d = d2r_d2d_factory();
  if (wic == nullptr || d2d == nullptr) {
    return 0;
  }
  // 槽复用：尺寸匹配的空闲槽优先（资源全保留）；否则重建首个空闲槽
  CrSlot *s = nullptr;
  int64_t id = 0;
  for (int i = 1; i < CR_MAX; i++) {
    if (!cr_slots[i].in_use && cr_slots[i].w == width &&
        cr_slots[i].h == height && cr_slots[i].rt != nullptr) {
      s = &cr_slots[i];
      id = i;
      break;
    }
  }
  if (s == nullptr) {
    for (int i = 1; i < CR_MAX; i++) {
      if (!cr_slots[i].in_use) {
        s = &cr_slots[i];
        id = i;
        cr_slot_release_res(s);
        break;
      }
    }
  }
  if (s == nullptr) {
    return 0;
  }
  if (s->rt == nullptr) {
    IWICBitmap *wicbmp = nullptr;
    if (FAILED(wic->CreateBitmap(UINT(width), UINT(height),
                                 GUID_WICPixelFormat32bppPBGRA,
                                 WICBitmapCacheOnDemand, &wicbmp))) {
      return 0;
    }
    D2D1_RENDER_TARGET_PROPERTIES props = D2D1::RenderTargetProperties(
        D2D1_RENDER_TARGET_TYPE_SOFTWARE,
        D2D1::PixelFormat(DXGI_FORMAT_B8G8R8A8_UNORM,
                          D2D1_ALPHA_MODE_PREMULTIPLIED),
        96.0f, 96.0f);
    ID2D1RenderTarget *rt = nullptr;
    if (FAILED(d2d->CreateWicBitmapRenderTarget(wicbmp, &props, &rt))) {
      wicbmp->Release();
      return 0;
    }
    ID2D1SolidColorBrush *brush = nullptr;
    if (FAILED(rt->CreateSolidColorBrush(D2D1::ColorF(0.0f, 0.0f, 0.0f, 0.0f),
                                         &brush))) {
      rt->Release();
      wicbmp->Release();
      return 0;
    }
    s->wic = wicbmp;
    s->rt = rt;
    s->solid = brush;
    s->lw = 1.0;
    s->cap = 0;
    s->join = 0;
    s->dash_n = 0;
    s->blend = 0;
  }
  s->in_use = 1;
  s->w = width;
  s->h = height;
  s->data = data;
  // 上一会话残留的 pending 渐变先释放（会话中途结束的渐变不归下一会话）
  if (s->grad != nullptr) {
    s->grad->Release();
    s->grad = nullptr;
  }
  s->grad_kind = 0;
  s->has_pt = false;
  s->subs.clear();
  s->sub_closed.clear();
  s->clip_stack.clear();
  s->save_depth.clear();
  s->xf_stack.clear();
  s->blend_stack.clear();
  // 算子按会话复位：上一会话的 Copy / Add 留着会把本帧的整块填充写成清除
  if (s->blend != 0) {
    s->blend = 0;
    d2r_apply_blend(s, 0);
  }
  // D2D 的裁剪栈跨会话保留，上一会话的视口裁剪必须清掉（否则视口外的内容
  // 整块被裁：真机表现为标记块消失、行还在）
  cr_begin_draw(s);
  d2r_pop_all_clips(s); // 裁剪指令要在 BeginDraw 之后才生效
  cr_seed_target(s);
  // 复用槽时清零变换（上一会话的 SetTransform 残留会污染新会话）
  s->rt->SetTransform(D2D1::Matrix3x2F::Identity());
  return id;
}

extern "C" void cr_end(int64_t id) {
  CrSlot *s = cr_slot(id);
  if (s == nullptr) {
    return;
  }
  // 会话结束核对 CTM：translate/scale 若在控件绘制里泄漏（save/restore 不
  // 配对），残留在会话末尾；下一帧 cr_begin 会清零，但本帧后续内容已被推走
  // （真机：悬停局部重绘后内容整体右移、左侧空白）。落一行读数定位来源。
  {
    D2D1_MATRIX_3X2_F m;
    s->rt->GetTransform(&m);
    if (m._31 != 0.0f || m._32 != 0.0f || m._11 != 1.0f || m._22 != 1.0f) {
      fprintf(stdout,
              "nativegui-d2d: 会话结束 CTM 残留 tx=%.1f ty=%.1f "
              "scale=(%.3f,%.3f)\n",
              (double)m._31, (double)m._32, (double)m._11, (double)m._22);
      fflush(stdout);
    }
  }
  cr_end_draw_and_copy(s);
  s->clip_stack.clear();
  s->save_depth.clear();
  if (s->grad != nullptr) {
    s->grad->Release();
    s->grad = nullptr;
  }
  s->grad_kind = 0;
  s->in_use = 0; // 资源保留：下个同尺寸会话直接复用
}

// 会话中位图被调用方改过（毛玻璃写回、滚动条带搬行）后的重灌：先收笔结束
// 本段绘制，把调用方缓冲现状灌进目标，再重开一段。cairo/CG 直接画在调用方
// 缓冲上，没有这一步。
extern "C" void cr_reseed(int64_t id) {
  CrSlot *s = cr_slot(id);
  if (!s) {
    return;
  }
  if (s->in_draw) {
    // 同 cr_end_draw_and_copy：收笔前拍完裁剪，避免 PUSH_POP_UNBALANCED
    d2r_pop_all_clips(s);
    cr_report_enddraw(s->rt->EndDraw(nullptr, nullptr));
    s->in_draw = false;
    s->d2d_clips = 0;
  }
  // 播种要覆盖整幅：裸 BeginDraw（不带裁剪）→ 播种 → 按记账重压
  s->rt->BeginDraw();
  s->in_draw = true;
  cr_seed_target(s);
  d2r_repush_clips(s);
}

extern "C" void cr_flush(int64_t id) {
  CrSlot *s = cr_slot(id);
  if (s == nullptr) {
    return;
  }
  cr_end_draw_and_copy(s);
  cr_begin_draw(s);
}

// ---------------------------------------------------------------------------
// 路径积累
// ---------------------------------------------------------------------------

extern "C" void cr_begin_path(int64_t id) {
  CrSlot *s = cr_slot(id);
  if (!s) {
    return;
  }
  s->subs.clear();
  s->sub_closed.clear();
  s->has_pt = false;
}

extern "C" void cr_move_to(int64_t id, double x, double y) {
  CrSlot *s = cr_slot(id);
  if (!s) {
    return;
  }
  D2D1_POINT_2F p = {(float)x, (float)y};
  s->subs.push_back(std::vector<D2D1_POINT_2F>(1, p));
  s->sub_closed.push_back(false);
  s->has_pt = true;
  s->px = x;
  s->py = y;
}

extern "C" void cr_line_to(int64_t id, double x, double y) {
  CrSlot *s = cr_slot(id);
  if (!s) {
    return;
  }
  if (s->subs.empty()) {
    cr_move_to(id, x, y); // 防御：cairo 无当前点的 line_to 是未定义，给个落点
    return;
  }
  D2D1_POINT_2F p = {(float)x, (float)y};
  s->subs.back().push_back(p);
  s->px = x;
  s->py = y;
}

extern "C" void cr_close_path(int64_t id) {
  CrSlot *s = cr_slot(id);
  if (!s || s->subs.empty()) {
    return;
  }
  s->sub_closed.back() = true;
  // cairo：close 后当前点回到子路径起点
  const D2D1_POINT_2F &first = s->subs.back().front();
  s->px = first.x;
  s->py = first.y;
}

extern "C" void cr_bezier_to(int64_t id, double x1, double y1, double x2, double y2,
                  double x3, double y3) {
  // 三次贝塞尔折线展开（10 段，弦高误差 <0.1%，避免 sink 级曲线的状态管理）
  CrSlot *s = cr_slot(id);
  if (!s) {
    return;
  }
  const double x0 = s->px, y0 = s->py;
  const int STEPS = 10;
  for (int i = 1; i <= STEPS; i++) {
    double t = (double)i / STEPS;
    double u = 1.0 - t;
    double bx = u * u * u * x0 + 3 * u * u * t * x1 + 3 * u * t * t * x2 +
                t * t * t * x3;
    double by = u * u * u * y0 + 3 * u * u * t * y1 + 3 * u * t * t * y2 +
                t * t * t * y3;
    D2D1_POINT_2F p = {(float)bx, (float)by};
    if (s->subs.empty()) {
      s->subs.push_back(std::vector<D2D1_POINT_2F>(1, p));
      s->sub_closed.push_back(false);
    } else {
      s->subs.back().push_back(p);
    }
  }
  s->has_pt = true;
  s->px = x3;
  s->py = y3;
}

extern "C" void cr_arc(int64_t id, double cx, double cy, double r, double a0, double a1) {
  // cairo_arc：正角沿「y 向下空间的角度增加方向」（视觉顺时针）；a1<a0 按
  // 增加方向跨圈；跨度 ≥2π 画整圆。有当前点先连直线到弧起点（与 D2D 的
  // BeginFigure 语义同），无当前点从弧起点开新子路径。
  CrSlot *s = cr_slot(id);
  if (!s || r <= 0.0) {
    return;
  }
  double span = a1 - a0;
  if (span >= 6.28318530717958647692) {
    span = 6.28318530717958647692;
  } else if (span <= 0.0) {
    span += 6.28318530717958647692;
    if (span <= 0.0) {
      return;
    }
  }
  double sx = cx + r * cos(a0);
  double sy = cy + r * sin(a0);
  if (s->has_pt) {
    cr_line_to(id, sx, sy);
  } else {
    cr_move_to(id, sx, sy);
  }
  const int steps = (int)ceil(span / 0.14); // ~8° 步进
  if (steps < 2) {
    return;
  }
  for (int i = 1; i <= steps; i++) {
    double a = a0 + span * (double)i / (double)steps;
    cr_line_to(id, cx + r * cos(a), cy + r * sin(a));
  }
}

// ---------------------------------------------------------------------------
// 路径几何 → D2D，填充/描边
// ---------------------------------------------------------------------------

static ID2D1PathGeometry *cr_build_path(ID2D1Factory *f, CrSlot *s) {
  bool any = false;
  for (const auto &pts : s->subs) {
    if (!pts.empty()) {
      any = true;
      break;
    }
  }
  if (!any) {
    return nullptr;
  }
  ID2D1PathGeometry *g = nullptr;
  if (FAILED(f->CreatePathGeometry(&g))) {
    return nullptr;
  }
  ID2D1GeometrySink *sink = nullptr;
  if (FAILED(g->Open(&sink))) {
    g->Release();
    return nullptr;
  }
  sink->SetFillMode(D2D1_FILL_MODE_WINDING);
  for (size_t i = 0; i < s->subs.size(); i++) {
    const auto &pts = s->subs[i];
    if (pts.empty()) {
      continue;
    }
    sink->BeginFigure(pts[0], D2D1_FIGURE_BEGIN_FILLED);
    if (pts.size() > 1) {
      sink->AddLines(&pts[1], UINT(pts.size() - 1));
    }
    sink->EndFigure(s->sub_closed[i] ? D2D1_FIGURE_END_CLOSED
                                     : D2D1_FIGURE_END_OPEN);
  }
  if (FAILED(sink->Close())) {
    sink->Release();
    g->Release();
    return nullptr;
  }
  sink->Release();
  return g;
}

static void cr_clear_path(CrSlot *s) {
  s->subs.clear();
  s->sub_closed.clear();
  s->has_pt = false;
}

extern "C" void cr_fill(int64_t id) {
  CrSlot *s = cr_slot(id);
  if (!s) {
    return;
  }
  ID2D1PathGeometry *g = cr_build_path(d2r_d2d_factory(), s);
  ID2D1Brush *b = s->grad != nullptr ? s->grad : (ID2D1Brush *)s->solid;
  if (g != nullptr && b != nullptr) {
    // RenderTarget 面是 FillGeometry（FillPath 只在 ID2D1DeviceContext 上）
    s->rt->FillGeometry(g, b);
  }
  if (g != nullptr) {
    g->Release();
  }
  cr_clear_path(s);
}

extern "C" void cr_stroke(int64_t id) {
  CrSlot *s = cr_slot(id);
  if (!s) {
    return;
  }
  ID2D1PathGeometry *g = cr_build_path(d2r_d2d_factory(), s);
  ID2D1Brush *b = s->grad != nullptr ? s->grad : (ID2D1Brush *)s->solid;
  if (g != nullptr && b != nullptr) {
    // 线态指纹变化时重建 StrokeStyle（cap/join/dash 都在其中；dash 数值
    // 变化必经 cr_set_dash 重建，指纹只记个数）
    bool stale = s->stroke_style == nullptr || s->ss_cap != s->cap ||
                 s->ss_join != s->join || s->ss_dn != s->dash_n ||
                 s->ss_dv != s->dash_ver;
    if (stale) {
      D2D1_STROKE_STYLE_PROPERTIES sp;
      sp.startCap = s->cap == 1   ? D2D1_CAP_STYLE_ROUND
                    : s->cap == 2 ? D2D1_CAP_STYLE_SQUARE
                                  : D2D1_CAP_STYLE_FLAT;
      sp.endCap = sp.startCap;
      sp.dashCap = s->cap == 1 ? D2D1_CAP_STYLE_ROUND : D2D1_CAP_STYLE_FLAT;
      sp.lineJoin = s->join == 1   ? D2D1_LINE_JOIN_ROUND
                    : s->join == 2 ? D2D1_LINE_JOIN_BEVEL
                                   : D2D1_LINE_JOIN_MITER;
      sp.miterLimit = 10.0f;
      sp.dashStyle = s->dash_n > 0 ? D2D1_DASH_STYLE_CUSTOM
                                   : D2D1_DASH_STYLE_SOLID;
      sp.dashOffset = (FLOAT)s->dash_offset;
      if (s->stroke_style != nullptr) {
        s->stroke_style->Release();
        s->stroke_style = nullptr;
      }
      ID2D1Factory *d2d = d2r_d2d_factory();
      if (d2d != nullptr) {
        if (s->dash_n > 0) {
          FLOAT buf[CR_DASH_MAX];
          // D2D 的 dash 数组以线宽为单位，cairo 用用户单位——按线宽折算
          const double lw = s->lw > 0.0 ? s->lw : 1.0;
          for (int i = 0; i < s->dash_n; i++) {
            buf[i] = (FLOAT)(s->dashes[i] / lw);
          }
          d2d->CreateStrokeStyle(&sp, buf, UINT(s->dash_n), &s->stroke_style);
        } else {
          d2d->CreateStrokeStyle(&sp, nullptr, 0, &s->stroke_style);
        }
        s->ss_cap = s->cap;
        s->ss_join = s->join;
        s->ss_dn = s->dash_n;
        s->ss_dv = s->dash_ver;
      }
    }
    // 同理 DrawPath → DrawGeometry（线宽与虚线样式显式下传）
    s->rt->DrawGeometry(g, b, (FLOAT)s->lw, s->stroke_style);
  }
  if (g != nullptr) {
    g->Release();
  }
  cr_clear_path(s);
}

// ---------------------------------------------------------------------------
// 矩形快路径（内存坐标取整口径同 cairo 分支；渐变走 brush 填矩形）
// ---------------------------------------------------------------------------

// 用户矩形 → 内存坐标取整（与 cairo/CG 分支同口径：+0.5 floor；含旋转/
// 斜切时返回 false 交抗锯齿）。D2D 的 target 空间本来就是内存坐标（y 向下），
// 只需过 CTM 再取整。
static bool cr_rect_mem(CrSlot *s, double x, double y, double w, double h,
                        double *out) {
  D2D1_MATRIX_3X2_F m;
  s->rt->GetTransform(&m);
  if (m._12 != 0.0f || m._21 != 0.0f) {
    return false;
  }
  double x0 = m._11 * x + m._31;
  double y0 = m._22 * y + m._32;
  double x1 = m._11 * (x + w) + m._31;
  double y1 = m._22 * (y + h) + m._32;
  out[0] = floor(x0 + 0.5);
  out[1] = floor(y0 + 0.5);
  out[2] = floor(x1 + 0.5);
  out[3] = floor(y1 + 0.5);
  return true;
}

extern "C" void cr_fill_rect(int64_t id, double x, double y, double w, double h) {
  CrSlot *s = cr_slot(id);
  if (!s) {
    return;
  }
  ID2D1Brush *b = s->grad != nullptr ? s->grad : (ID2D1Brush *)s->solid;
  double d[4];
  bool mem_ok = cr_rect_mem(s, x, y, w, h, d);
  if (mem_ok) {
    D2D1_MATRIX_3X2_F keep;
    s->rt->GetTransform(&keep);
    s->rt->SetTransform(D2D1::Matrix3x2F::Identity());
    s->rt->FillRectangle(D2D1::RectF((FLOAT)d[0], (FLOAT)d[1], (FLOAT)d[2],
                                     (FLOAT)d[3]),
                         b);
    s->rt->SetTransform(keep);
  } else {
    s->rt->FillRectangle(D2D1::RectF((FLOAT)x, (FLOAT)y, (FLOAT)(x + w),
                                     (FLOAT)(y + h)),
                         b);
  }
}

extern "C" void cr_stroke_rect(int64_t id, double x, double y, double w, double h) {
  CrSlot *s = cr_slot(id);
  if (!s) {
    return;
  }
  // 内侧描边：与 Painter 同口径（cairo/CG/D2D 的 stroke 都是居中），四带填充
  double lw = s->lw;
  if (lw <= 0.0) {
    return;
  }
  ID2D1Brush *b = s->grad != nullptr ? s->grad : (ID2D1Brush *)s->solid;
  double d[4];
  if (!cr_rect_mem(s, x, y, w, h, d)) {
    s->rt->FillRectangle(D2D1::RectF((FLOAT)x, (FLOAT)y, (FLOAT)(x + w),
                                     (FLOAT)(y + h)),
                         b);
    return;
  }
  D2D1_MATRIX_3X2_F keep;
  s->rt->GetTransform(&keep);
  s->rt->SetTransform(D2D1::Matrix3x2F::Identity());
  double ox0 = d[0], oy0 = d[1], ox1 = d[2], oy1 = d[3];
  if (ox1 <= ox0 || oy1 <= oy0) {
    s->rt->SetTransform(keep);
    return;
  }
  if (w <= 2.0 * lw || h <= 2.0 * lw) {
    s->rt->FillRectangle(D2D1::RectF((FLOAT)ox0, (FLOAT)oy0, (FLOAT)ox1,
                                     (FLOAT)oy1),
                         b);
    s->rt->SetTransform(keep);
    return;
  }
  double ix0 = floor(ox0 + lw + 0.5), iy0 = floor(oy0 + lw + 0.5);
  double ix1 = floor(ox1 - lw + 0.5), iy1 = floor(oy1 - lw + 0.5);
  struct Band {
    double x, y, w2, h2;
  };
  Band bands[4] = {
      {ox0, oy0, ox1 - ox0, iy0 - oy0},
      {ox0, iy1, ox1 - ox0, oy1 - iy1},
      {ox0, iy0, ix0 - ox0, iy1 - iy0},
      {ix1, iy0, ox1 - ix1, iy1 - iy0},
  };
  for (const Band &bd : bands) {
    if (bd.w2 > 0.0 && bd.h2 > 0.0) {
      s->rt->FillRectangle(D2D1::RectF((FLOAT)bd.x, (FLOAT)bd.y,
                                       (FLOAT)(bd.x + bd.w2),
                                       (FLOAT)(bd.y + bd.h2)),
                           b);
    }
  }
  s->rt->SetTransform(keep);
}

// ---------------------------------------------------------------------------
// 状态：颜色 / 线态 / 变换 / 裁剪 / 算子
// ---------------------------------------------------------------------------

static double cr_dash_buf[CR_DASH_MAX];
static int cr_dash_n_store = 0;

extern "C" void cr_set_fill_rgba(int64_t id, int r, int g, int b, int a) {
  CrSlot *s = cr_slot(id);
  if (!s) {
    return;
  }
  // 纯色覆盖 pending 渐变（cairo set_source 同语义）
  if (s->grad != nullptr) {
    s->grad->Release();
    s->grad = nullptr;
    s->grad_kind = 0;
  }
  s->solid->SetColor(D2D1::ColorF((FLOAT)r / 255.0f, (FLOAT)g / 255.0f,
                                  (FLOAT)b / 255.0f, (FLOAT)a / 255.0f));
}

extern "C" void cr_set_stroke_rgba(int64_t id, int r, int g, int b, int a) {
  // 单 source：描边前调用方自己切 source，与填充同实现
  cr_set_fill_rgba(id, r, g, b, a);
}

extern "C" void cr_set_line_width(int64_t id, double w) {
  CrSlot *s = cr_slot(id);
  if (s) {
    s->lw = w < 0.0 ? 0.0 : w;
  }
}

extern "C" void cr_set_line_cap(int64_t id, int cap) {
  CrSlot *s = cr_slot(id);
  if (s) {
    s->cap = cap; // 0=butt(flat) 1=round 2=square，与 D2D 枚举序同
  }
}

extern "C" void cr_set_line_join(int64_t id, int join) {
  CrSlot *s = cr_slot(id);
  if (s) {
    s->join = join; // 0=miter 1=round 2=bevel
  }
}

extern "C" void cr_set_dash(int64_t id, const double *dashes, int n, double offset) {
  CrSlot *s = cr_slot(id);
  if (!s) {
    return;
  }
  s->dash_offset = offset;
  s->dash_ver++;
  s->dash_n = n > 0 && n <= CR_DASH_MAX ? n : 0;
  if (s->dash_n > 0) {
    for (int i = 0; i < s->dash_n; i++) {
      s->dashes[i] = dashes[i];
    }
  }
}

extern "C" void cr_dash_begin(int64_t id) {
  (void)id;
  // 与 cairo 分支同形：MoonBit 逐值 add，末次 end 落 set_dash
  cr_dash_n_store = 0;
}

extern "C" void cr_dash_add(int64_t id, double v) {
  (void)id;
  if (cr_dash_n_store < CR_DASH_MAX) {
    cr_dash_buf[cr_dash_n_store++] = v;
  }
}

extern "C" void cr_dash_end(int64_t id, double offset) {
  cr_set_dash(id, cr_dash_buf, cr_dash_n_store, offset);
  cr_dash_n_store = 0;
}

// 仿射复合（行向量 p*M 约定）：结果 R 满足 p*R = (p*a)*b —— 先 a 后 b。
// D2D1_MATRIX_3X2_F 的字段是 _11/_12/_21/_22/_31/_32（没有 a/b/c/d/tx/ty）。
static D2D1_MATRIX_3X2_F cr_mul(const D2D1_MATRIX_3X2_F &a,
                                const D2D1_MATRIX_3X2_F &b) {
  D2D1_MATRIX_3X2_F r;
  r._11 = a._11 * b._11 + a._12 * b._21;
  r._12 = a._11 * b._12 + a._12 * b._22;
  r._21 = a._21 * b._11 + a._22 * b._21;
  r._22 = a._21 * b._12 + a._22 * b._22;
  r._31 = a._31 * b._11 + a._32 * b._21 + b._31;
  r._32 = a._31 * b._12 + a._32 * b._22 + b._32;
  return r;
}

extern "C" void cr_save(int64_t id) {
  CrSlot *s = cr_slot(id);
  if (!s) {
    return;
  }
  // D2D 无 save/restore：裁剪恢复点用「重压当前框」记账，变换压栈
  s->save_depth.push_back((int)s->clip_stack.size());
  D2D1_MATRIX_3X2_F xf;
  s->rt->GetTransform(&xf);
  s->xf_stack.push_back(xf);
  s->blend_stack.push_back(s->blend);
}

extern "C" void cr_restore(int64_t id) {
  CrSlot *s = cr_slot(id);
  if (!s || s->save_depth.empty()) {
    return;
  }
  int depth = s->save_depth.back();
  s->save_depth.pop_back();
  while ((int)s->clip_stack.size() > depth) {
    d2r_pop_clip(s);
    s->clip_stack.pop_back();
  }
  if (!s->xf_stack.empty()) {
    s->rt->SetTransform(s->xf_stack.back());
    s->xf_stack.pop_back();
  }
  if (!s->blend_stack.empty()) {
    int prev = s->blend_stack.back();
    s->blend_stack.pop_back();
    if (prev != s->blend) {
      s->blend = prev;
      d2r_apply_blend(s, prev);
    }
  }
}

extern "C" void cr_translate(int64_t id, double dx, double dy) {
  CrSlot *s = cr_slot(id);
  if (!s) {
    return;
  }
  D2D1_MATRIX_3X2_F old;
  s->rt->GetTransform(&old);
  D2D1_MATRIX_3X2_F t = D2D1::Matrix3x2F::Translation((FLOAT)dx, (FLOAT)dy);
  s->rt->SetTransform(cr_mul(t, old)); // 坐标系平移 = 左乘（点先平移）
}

extern "C" void cr_scale(int64_t id, double sx, double sy) {
  CrSlot *s = cr_slot(id);
  if (!s) {
    return;
  }
  D2D1_MATRIX_3X2_F old;
  s->rt->GetTransform(&old);
  D2D1_MATRIX_3X2_F m = D2D1::Matrix3x2F::Scale(D2D1::SizeF((FLOAT)sx,
                                                            (FLOAT)sy),
                                                D2D1::Point2F(0.0f, 0.0f));
  s->rt->SetTransform(cr_mul(m, old));
}

extern "C" void cr_rotate(int64_t id, double rad) {
  CrSlot *s = cr_slot(id);
  if (!s) {
    return;
  }
  D2D1_MATRIX_3X2_F old;
  s->rt->GetTransform(&old);
  // cairo 正角在 y 向下空间 = 视觉顺时针 = D2D Rotation 的正角
  D2D1_MATRIX_3X2_F m =
      D2D1::Matrix3x2F::Rotation((FLOAT)(rad * 180.0 / 3.14159265358979323846));
  s->rt->SetTransform(cr_mul(m, old));
}

extern "C" void cr_clip_rect(int64_t id, double x, double y, double w, double h) {
  CrSlot *s = cr_slot(id);
  if (!s || (w <= 0.0 || h <= 0.0)) {
    return; // 空矩形不比「已无裁剪」更紧（同 cairo 分支）
  }
  D2D1_RECT_F r = D2D1::RectF((FLOAT)x, (FLOAT)y, (FLOAT)(x + w),
                              (FLOAT)(y + h));
  d2r_push_clip(s, r);
}

extern "C" void cr_clip(int64_t id) {
  // 以当前路径设裁剪：v1 退化到路径 bbox 轴对齐裁剪（圆角精确 mask TODO，
  // 接口面不变）。裁完清路径（cairo_clip 同口径）。
  CrSlot *s = cr_slot(id);
  if (!s) {
    return;
  }
  double minx = 1e30, miny = 1e30, maxx = -1e30, maxy = -1e30;
  bool any = false;
  for (const auto &pts : s->subs) {
    for (const auto &pt : pts) {
      any = true;
      if (pt.x < minx) minx = pt.x;
      if (pt.x > maxx) maxx = pt.x;
      if (pt.y < miny) miny = pt.y;
      if (pt.y > maxy) maxy = pt.y;
    }
  }
  if (any) {
    D2D1_RECT_F r = D2D1::RectF((FLOAT)minx, (FLOAT)miny, (FLOAT)maxx,
                                (FLOAT)maxy);
    d2r_push_clip(s, r);
  }
  cr_clear_path(s);
}

// 混合模式：Direct2D 没有逐像素 Porter-Duff 复合 API（那是 CG/cairo 的能力），
// ID2D1DeviceContext 只有 SetPrimitiveBlend 四档——COPY / ADD 两档对上 CG 的
// 17 copy 与 25 plusLighter，其余（含 16 clear、18..24）v1 一律退 SourceOver。
// WIC 软件目标上 QI ID2D1DeviceContext 多半失败，失败即保持 SourceOver；
// blend_wbtest 已按后端分档。
// 算子下发：Direct2D 只有 SetPrimitiveBlend 四档，COPY/ADD 两档能对，
// 其余（含 clear 与 Porter-Duff 系）v1 退 SourceOver。dctx 拿不到就保持现状。
static void d2r_apply_blend(CrSlot *s, int mode) {
  if (s == nullptr) {
    return;
  }
  if (s->dctx == nullptr) {
    s->rt->QueryInterface(__uuidof(ID2D1DeviceContext),
                          reinterpret_cast<void **>(&s->dctx));
  }
  if (s->dctx == nullptr) {
    return;
  }
  D2D1_PRIMITIVE_BLEND pb = D2D1_PRIMITIVE_BLEND_SOURCE_OVER;
  if (mode == 17) {
    pb = D2D1_PRIMITIVE_BLEND_COPY;
  } else if (mode == 25) {
    pb = D2D1_PRIMITIVE_BLEND_ADD;
  }
  s->dctx->SetPrimitiveBlend(pb);
}

extern "C" void cr_set_operator(int64_t id, int mode) {
  CrSlot *s = cr_slot(id);
  if (!s) {
    return;
  }
  s->blend = mode;
  d2r_apply_blend(s, mode);
}

// ---------------------------------------------------------------------------
// 渐变（apply 固化端点为用户空间语义；brush 随 CTM 绘制）
// ---------------------------------------------------------------------------

struct CrGrad {
  int kind;              // 1 linear / 2 radial
  double x0, y0, x1, y1; // linear 端点；radial 中心（x0,y0)/(x1,y1)
  double r0, r1;
  double off[GRAD_STOP_MAX];
  double comp[GRAD_STOP_MAX * 4];
  int n;
  int in_use;
};

static CrGrad grad_slots[GRAD_MAX];

static int64_t grad_take(int kind, double x0, double y0, double x1, double y1,
                         double r0, double r1) {
  for (int i = 1; i < GRAD_MAX; i++) {
    if (!grad_slots[i].in_use) {
      memset(&grad_slots[i], 0, sizeof(CrGrad));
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

extern "C" int64_t cr_grad_linear(double x0, double y0, double x1, double y1) {
  return grad_take(1, x0, y0, x1, y1, 0.0, 0.0);
}

extern "C" int64_t cr_grad_radial(double cx, double cy, double r0, double r1) {
  return grad_take(2, cx, cy, cx, cy, r0, r1);
}

extern "C" void cr_grad_stop(int64_t pid, double offset, int r, int g, int b, int a) {
  if (pid > 0 && pid < GRAD_MAX && grad_slots[pid].in_use) {
    CrGrad *gs = &grad_slots[pid];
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

extern "C" void cr_grad_drop(int64_t pid) {
  if (pid > 0 && pid < GRAD_MAX && grad_slots[pid].in_use) {
    memset(&grad_slots[pid], 0, sizeof(CrGrad));
  }
}

extern "C" void cr_grad_apply(int64_t id, int64_t pid) {
  CrSlot *s = cr_slot(id);
  if (s != nullptr && pid > 0 && pid < GRAD_MAX && grad_slots[pid].in_use &&
      grad_slots[pid].n >= 2 && s->rt != nullptr) {
    CrGrad *gs = &grad_slots[pid];
    D2D1_GRADIENT_STOP stops[GRAD_STOP_MAX];
    for (int i = 0; i < gs->n; i++) {
      stops[i].position = (FLOAT)gs->off[i];
      stops[i].color = D2D1::ColorF((FLOAT)gs->comp[i * 4 + 0],
                                    (FLOAT)gs->comp[i * 4 + 1],
                                    (FLOAT)gs->comp[i * 4 + 2],
                                    (FLOAT)gs->comp[i * 4 + 3]);
    }
    ID2D1GradientStopCollection *sc = nullptr;
    if (SUCCEEDED(s->rt->CreateGradientStopCollection(
            stops, UINT(gs->n), D2D1_GAMMA_2_2, D2D1_EXTEND_MODE_CLAMP, &sc))) {
      ID2D1Brush *b = nullptr;
      if (gs->kind == 1) {
        ID2D1LinearGradientBrush *lb = nullptr;
        if (SUCCEEDED(s->rt->CreateLinearGradientBrush(
                D2D1::LinearGradientBrushProperties(
                    D2D1::Point2F((FLOAT)gs->x0, (FLOAT)gs->y0),
                    D2D1::Point2F((FLOAT)gs->x1, (FLOAT)gs->y1)),
                sc, &lb))) {
          b = lb;
        }
      } else {
        ID2D1RadialGradientBrush *rb = nullptr;
        if (SUCCEEDED(s->rt->CreateRadialGradientBrush(
                D2D1::RadialGradientBrushProperties(
                    D2D1::Point2F((FLOAT)gs->x0, (FLOAT)gs->y0),
                    D2D1::Point2F(0.0f, 0.0f), (FLOAT)gs->r1, (FLOAT)gs->r1),
                sc, &rb))) {
          b = rb;
        }
      }
      sc->Release();
      if (b != nullptr) {
        if (s->grad != nullptr) {
          s->grad->Release();
        }
        s->grad = b;
        s->grad_kind = gs->kind;
        s->gp0x = gs->x0;
        s->gp0y = gs->y0;
        s->gp1x = gs->x1;
        s->gp1y = gs->y1;
        s->gr0 = gs->r0;
        s->gr1 = gs->r1;
      }
    }
  }
  cr_grad_drop(pid);
}

// ---------------------------------------------------------------------------
// 位图 blit（视频帧主路径）
// ---------------------------------------------------------------------------

extern "C" void cr_blit(int64_t id, unsigned char *src, int sw, int sh, double sx,
             double sy, double ssw, double ssh, double dx, double dy,
             double dw, double dh) {
  CrSlot *s = cr_slot(id);
  if (!s || src == nullptr || sw < 1 || sh < 1) {
    return;
  }
  if (ssw <= 0.0 || ssh <= 0.0 || dw <= 0.0 || dh <= 0.0) {
    return;
  }
  // 子矩形收进源位图（cairo sub-surface 的采样域约束同款）
  double x0 = sx < 0.0 ? 0.0 : (sx > (double)sw ? (double)sw : sx);
  double y0 = sy < 0.0 ? 0.0 : (sy > (double)sh ? (double)sh : sy);
  double x1 = sx + ssw < 0.0 ? 0.0
                             : (sx + ssw > (double)sw ? (double)sw : sx + ssw);
  double y1 = sy + ssh < 0.0 ? 0.0
                             : (sy + ssh > (double)sh ? (double)sh : sy + ssh);
  if (x1 - x0 < 0.5 || y1 - y0 < 0.5) {
    return;
  }
  ID2D1Bitmap *bmp = nullptr;
  D2D1_BITMAP_PROPERTIES bp = D2D1::BitmapProperties(
      D2D1::PixelFormat(DXGI_FORMAT_B8G8R8A8_UNORM,
                        D2D1_ALPHA_MODE_PREMULTIPLIED));
  if (FAILED(s->rt->CreateBitmap(D2D1::SizeU(UINT(sw), UINT(sh)), src,
                                 UINT(sw) * 4, bp, &bmp))) {
    return;
  }
  D2D1_RECT_F sr = D2D1::RectF((FLOAT)x0, (FLOAT)y0, (FLOAT)x1, (FLOAT)y1);
  // 目标矩形走内存坐标取整（与 fill_rect 同口径，cairo 分支同语义）：缩放
  // 落在分数像素上会整帧发虚。取整后为空则不画。
  double d[4];
  if (!cr_rect_mem(s, dx, dy, dw, dh, d)) {
    bmp->Release();
    return;
  }
  if (d[2] <= d[0] || d[3] <= d[1]) {
    bmp->Release();
    return;
  }
  D2D1_MATRIX_3X2_F keep;
  s->rt->GetTransform(&keep);
  s->rt->SetTransform(D2D1::Matrix3x2F::Identity());
  D2D1_RECT_F dr = D2D1::RectF((FLOAT)d[0], (FLOAT)d[1], (FLOAT)d[2],
                               (FLOAT)d[3]);
  // 双线性 + 子矩形采样（D2D 对 bitmap 边缘 clamp，不渗邻块）
  // ID2D1RenderTarget::DrawBitmap 的实参序是（位图, 目标矩形, 不透明度,
  // 插值档, 源矩形*），interpolationMode 走 D2D1_BITMAP_INTERPOLATION_MODE。
  s->rt->DrawBitmap(bmp, dr, 1.0f, D2D1_BITMAP_INTERPOLATION_MODE_LINEAR, &sr);
  s->rt->SetTransform(keep);
  bmp->Release();
}

#else

// 非 Windows 平台：本文件整体编出空翻译单元（占位分支的 cr_* 空桩由
// stub.c 提供，接口面见文件头注释）。

#endif // _WIN32
