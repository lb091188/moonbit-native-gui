// 输入框（单行）全语义：选区、双击选词、拖动插入点、Shift+箭头、undo/redo、
// placeholder、只读、密码遮罩、输入法 commit/preedit 内联。
//
// 三条形态约定：
// ① 文本状态的唯一权威是 `@input.Editor`，组件不另存一份文本；Store 只是它的
//    对外投影（编辑后回写，外部 `set` 时同步进内核）；
// ② 与宿主的接缝是声明式地基那五个回调（`on_key`/`on_commit`/`on_preedit`/
//    `im_context`/`im_cursor`），输入法四条件由 `WindowHost::pump_ime` 统一满足；
// ③ 剪贴板走内核的**内部缓冲**（Ctrl+X/C/V 在框内自洽），系统剪贴板随系统
//    集成批次接进 `sys`——这是记档的降级，不是漏实现。
//
// 下标一律 UTF-8 字节下标且只落码点边界（与内核、IME 同口径）。

///|
/// 密码遮罩显示串（按码点打点，宽度均匀，caret 折算照旧走测量）。
fn mask_of(text : String) -> String {
  let mut out = ""
  for _ in text.to_array() {
    out = out + "•"
  }
  out
}

///|
/// 前缀像素宽（`upto` 字节下标，由调用方保证落在码点边界）。
/// `mask` 为真时按遮罩串测宽——密码框屏幕上画的是等宽圆点，用原文字宽
/// 定位光标/命中会落进点串中间（圆点与数字/汉字的字宽并不相等）。
fn entry_layout(
  ed : @input.Editor,
  font : @text.Font,
  mask : Bool,
  pad~ : Double = 0.0,
) -> @input.TextLayout {
  let measure = fn(t : String, from : Int32, to : Int32) -> Double {
    let raw = byte_slice(t, from, to)
    let shown = if mask { mask_of(raw) } else { raw }
    match @text.measure_font(shown, font) {
      Some(m) => m.width
      None => 0.0
    }
  }
  // 行不可折：给一个量不到的宽，整段就是一行（单行档的 y 不参与定行）
  @input.TextLayout::build(ed.get_text(), 1000000.0, measure, 1.0, pad~)
}

///|
fn prefix_width(
  ed : @input.Editor,
  upto : Int32,
  font : @text.Font,
  mask~ : Bool = false,
) -> Double {
  entry_layout(ed, font, mask).caret_x(upto)
}

///|
/// 像素位置 → 字节下标：逐码点量前缀，取「不超过 x」的最右边界。`pad` 是文本起点。
fn byte_at_x(
  ed : @input.Editor,
  x : Double,
  pad : Double,
  font : @text.Font,
  mask~ : Bool = false,
) -> Int32 {
  entry_layout(ed, font, mask, pad~).hit(x, 0.5)
}

///|
/// 选词：从 `at` 向两侧扩到字母/数字/下划线之外（与内核 `is_word_byte` 同口径，
/// 非 ASCII 一律算词内，中文因此整段连续可选）。
fn word_range(text : String, at : Int32) -> (Int32, Int32) {
  let b = @utf8.encode(text)
  let n = b.length()
  let is_word = fn(i : Int32) -> Bool {
    if i < 0 || i >= n {
      return false
    }
    let v = b[i].to_int()
    (v >= 48 && v <= 57) ||
    (v >= 65 && v <= 90) ||
    (v >= 97 && v <= 122) ||
    v == 95 ||
    v >= 0x80
  }
  let clamped = if at > n { n } else if at < 0 { 0 } else { at }
  let mut start = clamped
  while start > 0 && is_word(start - 1) {
    start = start - 1
  }
  let mut end = clamped
  while end < n && is_word(end) {
    end = end + 1
  }
  (start, end)
}

///|
/// 没显式给 `focus_id` 时自动分配一个（从 1000000 起递增，避开使用者手写的
/// 小序号）。宿主侧 `focus_id=0` 就是「不可聚焦」，让每个调用点自己想起给号，
/// 等于把「输入框点不进、打不了字」埋进每一个示例。
let next_auto_focus : Ref[Int32] = Ref(1000000)

///|
pub fn auto_focus_id(explicit : Int32) -> Int32 {
  if explicit != 0 {
    explicit
  } else {
    let v = next_auto_focus.val
    next_auto_focus.val = v + 1
    v
  }
}

///|
/// 单行输入框。文本经 `store` 双向投影；`focus_id` 决定它能否吃键盘焦点
/// （宿主的 Tab 环绕与按键投递都按它走），**不给就自动分配**——输入框默认就该能点进能打字。
pub fn input(
  /// 双向绑定这段文本。
  store : @base.Store[String],
  /// 没输入时显示占位文字。
  placeholder~ : String = "",
  /// 当密码框用，显示成掩码。
  password~ : Bool = false,
  /// 设为只读：可选中不可改。
  read_only~ : Bool = false,
  /// 设字号（逻辑像素）。
  font_size~ : Double = 13.0,
  /// 指定字族，空串走系统默认字族。
  family~ : String = "",
  /// 定死宽度，0 = 按内容测量。
  width~ : Double = 0.0,
  /// 进 Tab 焦点链的序号；传正数才可 Tab 到，0 = 自动领号。
  focus_id~ : Int32 = 0,
  /// 决定光标是否可见的谓词。
  caret_on~ : () -> Bool = fn() -> Bool { true },
  /// 回车时回调。
  on_enter~ : () -> Unit = fn() { () },
  /// 值变化时回调。
  on_change~ : (String) -> Unit = fn(_s : String) { () },
  /// 加一枚清除按钮（有内容且聚焦时出现）。
  clearable~ : Bool = false,
  /// mount 时交出编辑内核：改选区 / 读文本这类组件外的操作用它拿句柄
  /// （步进器的「聚焦全选」即此用法）。
  editor~ : (@input.Editor) -> Unit = fn(_e : @input.Editor) -> Unit { () },
  /// 挂命名样式类（`class_of([...])`）；类排在散参数之后，覆盖散参数。
  class~ : Array[@style.Style] = [],
  /// 挂载后把宿主 Widget 句柄交给调用方（逃生舱）。
  handle~ : (@widget.Widget) -> Unit = default_handle,
) -> @widget.Node {
  let ed = @input.Editor::new()
  attach_system_clipboard(ed)
  let _ = ed.insert_text(store.get())
  let font = @text.Font::new(family, font_size)
  let pad = 4.0
  let mask = password
  let ro = read_only
  // 主修饰键跟着平台走（mac=Cmd），探测一次存下，别每个按键问一遍
  let is_mac = @shell.platform_is_macos()
  let ph = placeholder
  let enter_cb = on_enter
  let change_cb = on_change
  let can_clear = clearable
  // 清空热区：右缘 14x14 一块（✕ 画在它中心）
  let clear_box = fn(r : @base.Rect) -> (Double, Double, Double, Double) {
    (r.w - 18.0, ((r.h - 14.0) / 2.0).max(0.0), 14.0, 14.0)
  }
  let clear_shown = fn(self : @widget.Widget) -> Bool {
    can_clear &&
    !ro &&
    ed.get_text().length() > 0 &&
    (self.hovered || self.focused)
  }
  let last_down = Ref(-1000000L)
  let last_x = Ref(-1000.0)
  let dragging = Ref(false)
  let anchor = Ref(0)
  let push = fn() -> Unit {
    let t = ed.get_text()
    store.set(t)
    change_cb(t)
  }
  let show_text = fn() -> String {
    if mask {
      mask_of(ed.get_text())
    } else {
      ed.get_text()
    }
  }
  // 文本起点：样式槽给了居中就把整串挪到盒中线。光标、选区、点击命中都跟着这
  // 同一个起点——只挪字不挪光标，数字就会和光标各站一处（步进器格踩过）。
  let origin_x = fn(self : @widget.Widget, txt : String) -> Double {
    match @style.style_for(self).text_align {
      Some(@text.TextAlign::Center) =>
        match @text.measure_font(txt, font) {
          Some(m) => ((self.rect.w - m.width) / 2.0).max(pad)
          None => pad
        }
      _ => pad
    }
  }
  let shown_origin = fn(self : @widget.Widget) -> Double {
    let t = show_text()
    origin_x(self, if t.length() == 0 { ph } else { t })
  }
  let caret_at = fn(self : @widget.Widget) -> Double {
    shown_origin(self) + prefix_width(ed, ed.caret_pos(), font, mask~)
  }
  @widget.node_of_new(fn(w : @widget.Widget) -> @widget.Widget {
    w.kind = "ui-input"
    // 表单槽（web 端原生控件绑定）：值读写面走 Editor（与 native 键入
    // 同一条 Editor/Store 通道），原生形态按密码 / 只读语义选
    w.form = Some({
      kind: if mask { "password" } else { "text" },
      placeholder: ph,
      read_only: ro,
      options: [],
      min: "",
      max: "",
      step: "",
      width: if width > 0.0 { width.to_int().to_string() + "px" } else { "" },
      height: "",
      value_get: fn() -> String { ed.get_text() },
      value_set: fn(v : String) -> Unit {
        ed.set_text(v)
        push()
      },
    })
    // 语义面：读屏读当前文本；密码框只报保护态，绝不外泄明文
    w.role = "text_input"
    w.a11y_text = Some(fn(_self : @widget.Widget) -> String? {
      if mask {
        None
      } else {
        Some(ed.get_text())
      }
    })
    w.a11y_state = Some(fn(_self : @widget.Widget) -> (String, String)? {
      if mask {
        Some(("password", ""))
      } else if ro {
        Some(("read_only", ""))
      } else {
        None
      }
    })
    watch_theme()
    editor(ed)
    let off = enabled_cell(None, false)
    w.focus_id = auto_focus_id(focus_id)
    w.cursor = @widget.CURSOR_TEXT
    w.node.set_height(@yoga.fixed(@theme.control_height))
    if width > 0.0 {
      w.node.set_width(@yoga.fixed(width))
    } else {
      w.node.set_min_width(@yoga.fixed(80.0))
    }
    w.on_pre_paint = Some(fn(self : @widget.Widget) -> Unit {
      let st_p = @style.style_for(self)
      let rad_p = @style.number_of(st_p.border_radius, @theme.radius_ctrl())
      self.clip_rounded = rad_p > 0.0
      self.style_clip_radius = rad_p
    })
    w.on_draw = Some(fn(
      self : @widget.Widget,
      p : @render.Painter,
      r : @base.Rect,
    ) -> Unit {
      let lh = @text.line_height_font(font).unwrap_or(18).to_double()
      let ty = ((r.h - lh) / 2.0).max(0.0)
      let st = @style.style_for(self)
      let rad = @style.number_of(st.border_radius, @theme.radius_ctrl())

      p.set_fill_color(
        @style.color_of(st.background_color, @theme.theme_bg_panel()),
      )
      if rad > 0.0 {
        p.fill_round_rect(0.0, 0.0, r.w, r.h, rad)
      } else {
        p.fill_rect(0.0, 0.0, r.w, r.h)
      }
      let txt = show_text()
      let ox = shown_origin(self)
      match ed.selection() {
        Some((s, e)) => {
          let x0 = ox + prefix_width(ed, s, font, mask~)
          let x1 = ox + prefix_width(ed, e, font, mask~)
          p.set_fill_color(@theme.theme_primary_light())
          p.fill_rect(x0, ty, (x1 - x0).max(1.0), lh)
        }
        None => ()
      }
      // 焦点框色改由 focus 桶供（样式没给就回落到主题描边色）
      p.set_stroke_color(
        @style.color_of(st.border_color, @theme.theme_border()),
      )
      p.set_line_width(@style.number_of(st.border_width, 1.0))
      if rad > 0.0 {
        p.round_rect_path(0.5, 0.5, r.w - 1.0, r.h - 1.0, rad)
        p.stroke()
      } else {
        p.stroke_rect(0.0, 0.0, r.w, r.h)
      }
      let pe = ed.preedit_text()
      // 占位符只在「没文本且没组合串」时画：少了组合串这一条，空框里打拼音
      // 屏幕上什么都不出现（组合照常在走），看起来就是「打不进字」——真机踩到。
      if txt.length() == 0 && ph.length() > 0 && pe.length() == 0 {
        // 占位符按它自己的宽度取起点（空文本时光标也落在这个起点上）
        let _ = @text.draw_at(
          p,
          ox,
          ty,
          ph,
          font,
          @theme.theme_text_secondary(),
        )
      } else {
        if txt.length() > 0 {
          let _ = @text.draw_at(
            p,
            ox,
            ty,
            txt,
            font,
            if off.off {
              @theme.theme_text_secondary()
            } else {
              @style.color_of(st.color, @theme.theme_text_regular())
            },
          )
        }
        if pe.length() > 0 {
          // 组合串画在 caret 处并加下划线，且只此一份（内核不并入文本）
          let px = ox + prefix_width(ed, ed.caret_pos(), font, mask~)
          let _ = @text.draw_at(p, px, ty, pe, font, @theme.theme_warning())
          let pw = match @text.measure_font(pe, font) {
            Some(m) => m.width
            None => 0.0
          }
          p.set_fill_color(@theme.theme_warning())
          p.fill_rect(px, ty + lh - 1.0, pw, 1.0)
        }
      }
      if self.focused && !off.off && caret_on() {
        p.set_fill_color(@theme.theme_text_primary())
        p.fill_rect(
          ox + prefix_width(ed, ed.caret_pos(), font, mask~),
          4.0,
          1.0,
          (r.h - 8.0).max(1.0),
        )
      }
      if clear_shown(self) && !off.off {
        let (cx, cy, cw, ch) = clear_box(r)
        // 先盖一小块底色，长文本不至于和 ✕ 叠成一团。
        // 这块是**自绘内容**，吃不到控件的圆角裁切：`clip_rounded` 由本
        // on_draw 才写入，paint_at 在调用前读到的仍是上一帧的值（首帧恒假），
        // 于是只走「自绘后补裁子树」那条。而系统后端的圆角裁剪是近似实现，
        // 靠 clip 也未必贴合——直接按形状画：右两角取控件圆角半径，左两角
        // 直角（底色只贴右侧边缘），与容器圆角自然贴合。
        p.set_fill_color(
          @style.color_of(st.background_color, @theme.theme_bg_panel()),
        )
        if rad > 0.0 {
          p.fill_round_rect4(
            cx - 3.0,
            1.0,
            cw + 5.0,
            r.h - 2.0,
            0.0,
            rad,
            rad,
            0.0,
          )
        } else {
          p.fill_rect(cx - 3.0, 1.0, cw + 5.0, r.h - 2.0)
        }
        p.set_stroke_color(@theme.theme_text_secondary())
        p.set_line_width(1.0)
        p.begin_path()
        p.move_to(cx + 3.0, cy + 3.0)
        p.line_to(cx + cw - 3.0, cy + ch - 3.0)
        p.move_to(cx + cw - 3.0, cy + 3.0)
        p.line_to(cx + 3.0, cy + ch - 3.0)
        p.stroke()
      }
    })
    w.on_key = Some(fn(ev : @widget.KeyEvent) -> Bool {
      if !ev.press || off.off {
        return false
      }
      if ev.keysym == @base.KS_RETURN {
        enter_cb()
        return true
      }
      // 导航键：方向/Home/End/PageUp-Down/Tab（65360..65367 是这一族）与带修饰的组合
      // （含 mac 的 Cmd 族——只读输入框照样要能全选与复制）
      let nav = (ev.mods & (@base.MOD_CTRL | @base.MOD_SHIFT | @base.MOD_META)) !=
        0 ||
        (ev.keysym >= 65360 && ev.keysym <= 65367) ||
        ev.keysym == @base.KS_TAB
      let editing = ev.keysym == @base.KS_BACKSPACE ||
        ev.keysym == @base.KS_DELETE
      if ro && (editing || !nav) {
        // 只读：导航与复制照旧，编辑类按键（含退格/删除/可打印字符）一律不吃
        return false
      }
      let before = ed.get_text()
      let handled = ed.handle_key(ev.keysym, ev.mods, mac=is_mac)
      if handled {
        if ed.get_text() != before {
          push()
        }
        @widget.invalidate()
      }
      handled
    })
    w.on_commit = Some(fn(t : String) -> Bool {
      let _ = ed.insert_text(t)
      push()
      @widget.invalidate()
      true
    })
    w.on_preedit = Some(fn(t : String, _caret : Int32) -> Unit {
      ed.set_preedit(t)
      @widget.invalidate()
    })
    w.on_pointer = Some(fn(
      _self : @widget.Widget,
      ev : @widget.PointerEvent,
    ) -> Bool {
      match ev.kind {
        @widget.PointerKind::Down => {
          if ev.button == 3 {
            // 右键开内置编辑菜单（祖先挂了自定义 context_menu_for 时先轮到祖先）
            return show_edit_menu(
              _self,
              ev.x,
              ev.y,
              ed,
              can_edit=!ro,
              can_copy=!ro && !mask,
              changed=fn() -> Unit {
                push()
                @widget.invalidate()
              },
            )
          }
          if clear_shown(_self) && !off.off {
            let (cx, cy, cw, ch) = clear_box(_self.rect)
            if ev.x >= cx && ev.x <= cx + cw && ev.y >= cy && ev.y <= cy + ch {
              // 点清空：整框清空并回写 Store，这一次按下不再定位光标
              ed.set_text("")
              push()
              dragging.val = false
              @widget.invalidate()
              return true
            }
          }
          let now = @shell.now_ms()
          let dbl = now - last_down.val < 400L &&
            (ev.x - last_x.val).abs() < 4.0
          last_down.val = now
          last_x.val = ev.x
          dragging.val = true
          // 命中口径与绘制共用同一文本起点（居中档不跟着挪，点哪选哪就会偏半串）
          let ox = shown_origin(_self)
          if dbl {
            let (s, e) = word_range(
              ed.get_text(),
              byte_at_x(ed, ev.x, ox, font, mask~),
            )
            ed.select_range(s, e)
          } else {
            let at = byte_at_x(ed, ev.x, ox, font, mask~)
            ed.select_range(at, at)
            anchor.val = at
          }
          @widget.invalidate()
          true
        }
        @widget.PointerKind::Move => {
          if dragging.val {
            // 拖出的部分靠宿主的捕获期投递，选区可以越过框边缘继续走
            ed.select_range(
              anchor.val,
              byte_at_x(ed, ev.x, shown_origin(_self), font, mask~),
            )
            @widget.invalidate()
          }
          dragging.val
        }
        @widget.PointerKind::Up => {
          dragging.val = false
          false
        }
        @widget.PointerKind::Leave => false
      }
    })
    w.im_context = Some(fn() -> (String, Int32)? {
      Some((ed.get_text(), ed.caret_pos()))
    })
    w.im_cursor = Some(fn(self : @widget.Widget) -> @base.Rect? {
      let rect = self.rect
      Some({
        x: rect.x + caret_at(self),
        y: rect.y + 2.0,
        w: 1.0,
        h: (rect.h - 4.0).max(1.0),
      })
    })
    // Store 被外部改动时同步进内核（内核才是文本权威，这里只做投影回灌）
    let sid = store.subscribe_id(fn(t : String) -> Unit {
      if t != ed.get_text() {
        ed.set_text(t)
        @widget.invalidate()
      }
    })
    @base.sub_bag_register(fn() { store.remove(sid) })
    // 内置皮肤（底色/描边/文字色 + 焦点框色）先折槽，class 同名属性覆盖
    fold_style(
      w,
      @style.empty_style(),
      @style.style(
        background_color="bg_panel",
        border_color="border",
        border_width=1.0,
        color="text_regular",
      ).focus(border_color="primary"),
      class,
    )
    handle(w)
    w
  })
}
