// 导航族首批：分段控制器 / 面包屑 / 分页 / 步骤条 / 折叠面板。
//
// 两条口径：① CSS `style` 通道未接，只留类型化参数；② 底色与文字色由回调现取、
//    悬停读宿主维护的 `Widget.hovered`——交互态归宿主统一置位，组件不自己处理
//    enter/leave，也不留随重建漂移的私有状态。
// 选中态一律走 `@base.Store[T]`：画法现取 Store，所以外部 `set` 立刻换高亮，
// 订阅只为请求重绘（`follow_store`）。

///|
/// 折叠指示箭头：展开朝下、收起朝右（自绘三角，不吃字体字形）。
fn fold_arrow(
  p : @render.Painter,
  cx : Double,
  cy : Double,
  size : Double,
  open : Bool,
  color : String,
) -> Unit {
  p.set_fill_color(color)
  p.begin_path()
  if open {
    p.move_to(cx - size, cy - size / 2.0)
    p.line_to(cx, cy + size / 2.0)
    p.line_to(cx + size, cy - size / 2.0)
  } else {
    p.move_to(cx - size / 2.0, cy - size)
    p.line_to(cx + size / 2.0, cy)
    p.line_to(cx - size / 2.0, cy + size)
  }
  p.close_path()
  p.fill()
}

///|
/// 一行「文字 + 底色 + 点击」的导航项：底色与文字色由回调现取（入参是本控件，
/// 用来读宿主维护的 `hovered`），`width` 传 0 表示按文本测量定宽。
/// `focusable` 时自动领号进 Tab 链：空格/回车触发 `on_click`，←/↑/→/↓ 调
/// `on_step(∓1)`（由调用方决定方向键换选谁），聚焦时画一圈主题色描边。
fn nav_item(
  text : String,
  height : Double,
  pad_x : Double,
  size : Double,
  weight~ : @text.FontWeight = @text.Normal,
  width~ : Double = 0.0,
  bg~ : (@widget.Widget) -> String = fn(_w : @widget.Widget) -> String { "" },
  fg~ : (@widget.Widget) -> String = fn(_w : @widget.Widget) -> String {
    @theme.theme_text_regular()
  },
  on_click~ : () -> Unit = fn() -> Unit { () },
  focusable~ : Bool = false,
  on_step~ : (Int32) -> Unit = fn(_d : Int32) -> Unit { () },
  skin~ : @style.Style = @style.empty_style(),
  handle~ : (@widget.Widget) -> Unit = default_handle,
) -> @widget.Node {
  let font = @text.Font::new("", size, weight~)
  @widget.node_of_new(fn(w : @widget.Widget) -> @widget.Widget {
    w.kind = "ui-nav-item"
    watch_theme()
    let tw = text_width(text, font)
    let box_w = if width > 0.0 { width } else { tw + pad_x * 2.0 }
    w.node.set_width(@yoga.fixed(box_w))
    w.node.set_height(@yoga.fixed(height))
    if focusable {
      w.focus_id = auto_focus_id(0)
      w.on_key = Some(fn(ev : @widget.KeyEvent) -> Bool {
        if !ev.press {
          return false
        }
        let ks = ev.keysym
        if ks == @base.KS_SPACE || ks == @base.KS_RETURN {
          on_click()
          @widget.invalidate()
          true
        } else if ks == @base.KS_LEFT || ks == @base.KS_UP {
          on_step(-1)
          true
        } else if ks == @base.KS_RIGHT || ks == @base.KS_DOWN {
          on_step(1)
          true
        } else {
          false
        }
      })
    }
    @style.apply(w, skin)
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
      // 「选中 × 悬停」两轴的取色分支是数据态（不是状态桶，§1.5），留在调用方的
      // 调色回调里；样式槽给了同名属性就以样式为准（class 覆盖内置皮肤）
      let st = @style.style_for(self)
      let rad = @theme.radius_ctrl()
      let c = @style.color_of(st.background_color, bg(self))
      if c.length() > 0 {
        p.set_fill_color(c)
        if rad > 0.0 {
          p.fill_round_rect(0.0, 0.0, r.w, r.h, rad)
        } else {
          p.fill_rect(0.0, 0.0, r.w, r.h)
        }
      }
      // 按下反馈：底色之上叠主题色浅底（primary_light）——比悬停更接近主题色；
      // 菜单/分段/面包屑这类底色由「选中 × 悬停」数据态决定，统一叠主题色浅底
      // 即「按下往主题色靠」，与按钮族 pressed 档同一语义
      if self.pressed {
        p.set_fill_color(@theme.theme_primary_light())
        if rad > 0.0 {
          p.fill_round_rect(0.0, 0.0, r.w, r.h, rad)
        } else {
          p.fill_rect(0.0, 0.0, r.w, r.h)
        }
      }
      let _ = @text.draw_box_at(
        p,
        0.0,
        0.0,
        r.w,
        r.h,
        text,
        font,
        @style.color_of(st.color, fg(self)),
        align=@text.Center,
        valign=@text.Center,
      )
      if self.focus_visible {
        p.set_stroke_color(@theme.theme_primary())
        p.set_line_width(1.0)
        if rad > 0.0 {
          p.stroke_round_rect(0.5, 0.5, r.w - 1.0, r.h - 1.0, rad)
        } else {
          p.stroke_rect(0.5, 0.5, r.w - 1.0, r.h - 1.0)
        }
      }
    })
    w.cursor = @widget.CURSOR_HAND
    w.on_pointer = Some(fn(
      self : @widget.Widget,
      ev : @widget.PointerEvent,
    ) -> Bool {
      match ev.kind {
        @widget.PointerKind::Down => true
        @widget.PointerKind::Up => {
          let inside = ev.x >= 0.0 &&
            ev.x <= self.rect.w &&
            ev.y >= 0.0 &&
            ev.y <= self.rect.h
          if inside {
            on_click()
            @widget.invalidate()
          }
          false
        }
        _ => false
      }
    })
    handle(w)
    w
  })
}

///|
/// 悬停才有的底色（未悬停给空串 = 不铺底）。
fn hover_bg(w : @widget.Widget, color : String) -> String {
  if w.hovered {
    color
  } else {
    ""
  }
}

///|
/// 分段控制器 / 顶栏导航（EP Segmented）：选中面板底 + 主题色文字，悬停灰底。
/// 键盘口径：每段各自进 Tab 链，空格/回车选中本段，←/↑ 上一段、→/↓ 下一段
/// （到头环绕，选中随键走；焦点停在按键那一段）。
/// `label_of` 只改**显示**（如本地化标签），`options` 仍是选中值与 `selected` 的取值域。
pub fn segmented(
  options : Array[String],
  selected : @base.Store[String],
  label_of~ : (String) -> String = fn(k) { k },
  class~ : Array[@style.Style] = [],
  handle~ : (@widget.Widget) -> Unit = default_handle,
) -> @widget.Node {
  let items : Array[@widget.Node] = []
  let n = options.length()
  for i = 0; i < n; i = i + 1 {
    let opt = options[i]
    let idx = i
    items.push(
      nav_item(
        label_of(opt),
        30.0,
        16.0,
        13.0,
        bg=fn(w : @widget.Widget) -> String {
          if selected.get() == opt {
            @theme.theme_bg_panel()
          } else {
            hover_bg(w, @theme.theme_border())
          }
        },
        fg=fn(_w : @widget.Widget) -> String {
          if selected.get() == opt {
            @theme.theme_primary()
          } else {
            @theme.theme_text_regular()
          }
        },
        on_click=fn() -> Unit { selected.set(opt) },
        focusable=true,
        on_step=fn(d : Int32) -> Unit {
          selected.set(options[((idx + d) % n + n) % n])
        },
        skin=paint_subset(class),
      ),
    )
  }
  view(
    items,
    direction=@yoga.Row,
    column_gap=4.0,
    padding=2.0,
    align_items=@yoga.AlignItems::Center,
    background_color="border",
    // 轨道默认胶囊形（调用方 class 在后覆写；关圆角时令牌给 0 回直角）
    class=[@style.style(border_radius=@theme.radius_card())] + class,
    handle=fn(w : @widget.Widget) -> Unit {
      follow_store_at(w, selected)
      handle(w)
    },
  )
}

///|
/// 面包屑（EP Breadcrumb）：层级之间插 `/`；**当前项**（就是导航状态里那个值）
/// 深色不可点，其余灰色可点、悬停变主题色。当前项按 `selected` 判、不按位置判——
/// 按位置判会让末项永远点不动，而末项未必是当前页。
pub fn breadcrumb(
  items : Array[String],
  selected : @base.Store[String],
  class~ : Array[@style.Style] = [],
  handle~ : (@widget.Widget) -> Unit = default_handle,
) -> @widget.Node {
  let nodes : Array[@widget.Node] = []
  let n = items.length()
  for i = 0; i < n; i = i + 1 {
    if i > 0 {
      nodes.push(
        nav_item(
          "/",
          24.0,
          2.0,
          13.0,
          bg=fn(_w : @widget.Widget) -> String { "" },
          fg=fn(_w : @widget.Widget) -> String { @theme.theme_text_secondary() },
          on_click=fn() -> Unit { () },
          skin=paint_subset(class),
        ),
      )
    }
    let mine = items[i]
    nodes.push(
      nav_item(
        mine,
        24.0,
        4.0,
        13.0,
        bg=fn(_w : @widget.Widget) -> String { "" },
        fg=fn(w : @widget.Widget) -> String {
          if selected.get() == mine {
            @theme.theme_text_primary()
          } else if w.hovered {
            @theme.theme_primary()
          } else {
            @theme.theme_text_secondary()
          }
        },
        on_click=fn() -> Unit {
          if selected.get() != mine {
            selected.set(mine)
          }
        },
        skin=paint_subset(class),
      ),
    )
  }
  view(
    nodes,
    direction=@yoga.Row,
    align_items=@yoga.AlignItems::Center,
    class~,
    handle=fn(w : @widget.Widget) -> Unit {
      follow_store_at(w, selected)
      handle(w)
    },
  )
}

///|
/// 分页（EP Pagination）：`‹ 1 2 … ›`，当前页主题色实底白字，悬停浅底。
/// `current` 从 1 起；两侧箭头越界时夹到首/末页。
pub fn pagination(
  current : @base.Store[Int32],
  pages : Int32,
  class~ : Array[@style.Style] = [],
  handle~ : (@widget.Widget) -> Unit = default_handle,
) -> @widget.Node {
  let items : Array[@widget.Node] = []
  let hi = if pages > 0 { pages } else { 1 }
  fn step(delta : Int32) -> @widget.Node {
    let right = delta > 0
    @widget.node_of_new(fn(w : @widget.Widget) -> @widget.Widget {
      watch_theme()
      w.node.set_width(@yoga.fixed(28.0))
      w.node.set_height(@yoga.fixed(28.0))
      @style.apply(
        w,
        @style.style(color="text_regular").hover(
          background_color="primary_light",
        ),
      )
      @style.apply(w, paint_subset(class))
      w.on_draw = Some(fn(
        self : @widget.Widget,
        p : @render.Painter,
        r : @base.Rect,
      ) -> Unit {
        // 悬停底色由 hover 桶供（样式没给就是不铺底）
        let st = @style.style_for(self)
        let bg = @style.color_of(st.background_color, "")
        if bg.length() > 0 {
          p.set_fill_color(bg)
          let rad = @theme.radius_ctrl()
          if rad > 0.0 {
            p.fill_round_rect(0.0, 0.0, r.w, r.h, rad)
          } else {
            p.fill_rect(0.0, 0.0, r.w, r.h)
          }
        }
        draw_chevron(
          p,
          r.w / 2.0,
          r.h / 2.0,
          4.0,
          right,
          @style.color_of(st.color, @theme.theme_text_regular()),
        )
      })
      w.cursor = @widget.CURSOR_HAND
      w.on_pointer = Some(fn(
        _self : @widget.Widget,
        ev : @widget.PointerEvent,
      ) -> Bool {
        match ev.kind {
          @widget.PointerKind::Down => true
          @widget.PointerKind::Up => {
            let v = current.get() + delta
            current.set(if v < 1 { 1 } else if v > hi { hi } else { v })
            @widget.invalidate()
            false
          }
          _ => false
        }
      })
      w
    })
  }

  items.push(step(-1))
  for i = 1; i <= hi; i = i + 1 {
    let page = i
    items.push(
      nav_item(
        page.to_string(),
        28.0,
        0.0,
        13.0,
        width=28.0,
        bg=fn(w : @widget.Widget) -> String {
          if current.get() == page {
            @theme.theme_primary()
          } else {
            hover_bg(w, @theme.theme_primary_light())
          }
        },
        fg=fn(_w : @widget.Widget) -> String {
          if current.get() == page {
            "#ffffff"
          } else {
            @theme.theme_text_regular()
          }
        },
        on_click=fn() -> Unit { current.set(page) },
        skin=paint_subset(class),
      ),
    )
  }
  items.push(step(1))
  view(
    items,
    direction=@yoga.Row,
    column_gap=4.0,
    align_items=@yoga.AlignItems::Center,
    class~,
    handle=fn(w : @widget.Widget) -> Unit {
      follow_store_at(w, current)
      handle(w)
    },
  )
}

///|
/// 步骤条（EP Steps）：数字方块（已完成浅底 / 当前实底白字 / 待办灰底）+ 文字 +
/// 连线；`current` 是 0 起始的当前步下标。
/// 数字方块可点可聚焦：缺省点击/空格/回车切到该步、←/→ 换步（同分段控制器
/// 口径）；传 `on_select` 则点击与方向键交给调用方（如向导里做只读预览，
/// 高亮仍只跟 `current`）。
pub fn steps(
  items : Array[String],
  current : @base.Store[Int32],
  on_select? : (Int32) -> Unit,
  class~ : Array[@style.Style] = [],
  handle~ : (@widget.Widget) -> Unit = default_handle,
) -> @widget.Node {
  let n = items.length()
  // 缺省回调 = 内置切换（点谁高亮谁）；传了就整只交给调用方。都夹回步数域。
  let pick : (Int32) -> Unit = match on_select {
    Some(f) => fn(i : Int32) -> Unit { f((i % n + n) % n) }
    None => fn(i : Int32) -> Unit { current.set((i % n + n) % n) }
  }
  let nodes : Array[@widget.Node] = []
  let n = items.length()
  for i = 0; i < n; i = i + 1 {
    if i > 0 {
      let idx = i
      nodes.push(
        @widget.node_of_new(fn(w : @widget.Widget) -> @widget.Widget {
          watch_theme()
          w.node.set_flex_grow(1.0)
          w.node.set_min_width(@yoga.fixed(8.0))
          w.node.set_height(@yoga.fixed(2.0))
          @style.apply(w, paint_subset(class))
          w.on_draw = Some(fn(
            self : @widget.Widget,
            p : @render.Painter,
            r : @base.Rect,
          ) -> Unit {
            let st = @style.style_for(self)
            p.set_fill_color(
              @style.color_of(
                st.background_color,
                if current.get() >= idx {
                  @theme.theme_primary()
                } else {
                  @theme.theme_border()
                },
              ),
            )
            p.fill_rect(0.0, 0.0, r.w, r.h)
          })
          w
        }),
      )
    }
    nodes.push(
      nav_item(
        (i + 1).to_string(),
        24.0,
        0.0,
        13.0,
        width=24.0,
        bg=fn(_w : @widget.Widget) -> String {
          if i > current.get() {
            @theme.theme_info_light()
          } else if i == current.get() {
            @theme.theme_primary()
          } else {
            @theme.theme_primary_light()
          }
        },
        fg=fn(_w : @widget.Widget) -> String {
          if i > current.get() {
            @theme.theme_text_secondary()
          } else if i == current.get() {
            "#ffffff"
          } else {
            @theme.theme_primary()
          }
        },
        on_click=fn() -> Unit { pick(i) },
        focusable=true,
        on_step=fn(d : Int32) -> Unit { pick(i + d) },
        skin=paint_subset(class),
      ),
    )
    let mine = items[i]
    let idx = i
    nodes.push(
      @widget.node_of_new(fn(w : @widget.Widget) -> @widget.Widget {
        watch_theme()
        let font = @text.Font::new("", 13.0)
        // 宽度在挂载时按测量定（绘制回调里改布局会把 paint 变成布局的写入方）
        w.node.set_width(@yoga.fixed(text_width(mine, font) + 6.0))
        w.node.set_height(@yoga.fixed(24.0))
        @style.apply(w, paint_subset(class))
        w.on_draw = Some(fn(
          self : @widget.Widget,
          p : @render.Painter,
          r : @base.Rect,
        ) -> Unit {
          let st = @style.style_for(self)
          let _ = @text.draw_box_at(
            p,
            0.0,
            0.0,
            r.w,
            r.h,
            mine,
            font,
            @style.color_of(
              st.color,
              if idx <= current.get() {
                @theme.theme_text_primary()
              } else {
                @theme.theme_text_secondary()
              },
            ),
            align=@text.Center,
            valign=@text.Center,
          )
        })
        w
      }),
    )
  }
  view(
    nodes,
    direction=@yoga.Row,
    column_gap=6.0,
    height=40.0,
    align_items=@yoga.AlignItems::Center,
    class~,
    handle=fn(w : @widget.Widget) -> Unit {
      follow_store_at(w, current)
      handle(w)
    },
  )
}

///|
/// 折叠面板（EP Collapse）：点标题行切换内容显隐，各面板独立开合，
/// 默认只有第一个展开。
pub fn collapse(
  panels : Array[(String, Array[@widget.Node])],
  class~ : Array[@style.Style] = [],
  handle~ : (@widget.Widget) -> Unit = default_handle,
) -> @widget.Node {
  let blocks : Array[@widget.Node] = []
  let n = panels.length()
  for i = 0; i < n; i = i + 1 {
    let input = panels[i]
    blocks.push(
      collapse_panel(input.0, input.1, i == 0, skin=paint_subset(class)),
    )
  }
  view(blocks, row_gap=2.0, class~, handle~)
}

///|
/// 折叠面板的一块：标题行（底色 + 箭头 + 标题）+ 内容区（预建，靠显隐切换）。
fn collapse_panel(
  title : String,
  body : Array[@widget.Node],
  open0 : Bool,
  skin~ : @style.Style = @style.empty_style(),
) -> @widget.Node {
  let open = Ref(open0)
  let head_font = @text.Font::new("", 13.0, weight=@text.SemiBold)
  @widget.node_of_new(fn(w : @widget.Widget) -> @widget.Widget {
    w.kind = "ui-collapse-panel"
    watch_theme()
    w.node.set_flex_direction(@yoga.Column)
    w.node.set_width(@yoga.percent(100.0))
    let body_w = @widget.Widget::new()
    body_w.node.set_flex_direction(@yoga.Column)
    body_w.node.set_width(@yoga.percent(100.0))
    body_w.set_padding(top=6.0, left=12.0)
    @widget.mount_children(body_w, body)
    body_w.set_visible(open0)
    let head = @widget.Widget::new()
    head.node.set_flex_direction(@yoga.Row)
    head.node.set_width(@yoga.percent(100.0))
    head.node.set_height(@yoga.fixed(34.0))
    // 常态底=info_light、悬停底=primary_light 交给样式桶；箭头是组件记号，留内置
    @style.apply(
      head,
      @style.style(color="text_primary", background_color="info_light").hover(
        background_color="primary_light",
      ),
    )
    @style.apply(head, skin)
    head.on_draw = Some(fn(
      self : @widget.Widget,
      p : @render.Painter,
      r : @base.Rect,
    ) -> Unit {
      let st = @style.style_for(self)
      p.set_fill_color(
        @style.color_of(st.background_color, @theme.theme_info_light()),
      )
      let rad = @theme.radius_ctrl()
      if rad > 0.0 {
        p.fill_round_rect(0.0, 0.0, r.w, r.h, rad)
      } else {
        p.fill_rect(0.0, 0.0, r.w, r.h)
      }
      fold_arrow(p, 14.0, r.h / 2.0, 4.0, open.val, @theme.theme_primary())
      let _ = @text.draw_at(
        p,
        26.0,
        (r.h - 18.0) / 2.0,
        title,
        head_font,
        @style.color_of(st.color, @theme.theme_text_primary()),
      )
    })
    head.cursor = @widget.CURSOR_HAND
    head.on_pointer = Some(fn(
      _self : @widget.Widget,
      ev : @widget.PointerEvent,
    ) -> Bool {
      match ev.kind {
        @widget.PointerKind::Down => true
        @widget.PointerKind::Up => {
          open.val = !open.val
          body_w.set_visible(open.val)
          @widget.invalidate()
          false
        }
        _ => false
      }
    })
    w.append_child(head)
    w.append_child(body_w)
    w
  })
}

// ---- 导航族次批：侧边菜单 / 分组侧边菜单 / 树 / 页签 ----

///|
/// 圆角矩形填充（4px 圆角档的共用入口）：实现已上收门面
/// `@render.Painter::fill_round_rect`，这里保留组件层惯用名。
pub fn fill_round_rect(
  p : @render.Painter,
  x : Double,
  y : Double,
  w : Double,
  h : Double,
  r : Double,
) -> Unit {
  p.fill_round_rect(x, y, w, h, r)
}

///|
/// 侧边菜单一项：40 高、文字左对齐、可选图标、选中态带左缘 3px 强调条。
fn label_for(labels : Array[(String, String)], key : String) -> String {
  for (k, v) in labels {
    if k == key {
      return v
    }
  }
  ""
}

///|
fn menu_item(
  text : String,
  width : Double,
  selected : @base.Store[String],
  icon : @icons.IconKind?,
  label_of~ : () -> String = fn() { "" },
  skin~ : @style.Style = @style.empty_style(),
  focusable~ : Bool = false,
  step~ : (Int32) -> Unit = fn(_d : Int32) { () },
) -> @widget.Node {
  let font = @text.Font::new("", 13.0)
  @widget.node_of_new(fn(w : @widget.Widget) -> @widget.Widget {
    w.kind = "ui-menu-item"
    watch_theme()
    // 语义面：菜单项=按钮角色，正文现算（label_of 绘制期取译，换语言下一帧
    // 快照即刷）——此前裸 widget，读屏只会念「group」（真机 VoiceOver 抓到）
    w.role = "button"
    w.a11y_text = Some(fn(_w : @widget.Widget) -> String? {
      let l = label_of()
      Some(if l.length() > 0 { l } else { text })
    })
    w.node.set_width(@yoga.fixed(width))
    w.node.set_height(@yoga.fixed(40.0))
    if focusable {
      // 导航菜单的键盘口径（与 segmented 同一条）：Tab 链内移动焦点，空格/
      // 回车选中本项，↑/← 上一项、↓/→ 下一项（到头环绕由 step 的取模保证）
      w.focus_id = auto_focus_id(0)
      w.on_key = Some(fn(ev : @widget.KeyEvent) -> Bool {
        if !ev.press {
          return false
        }
        if ev.keysym == @base.KS_SPACE || ev.keysym == @base.KS_RETURN {
          selected.set(text)
          @widget.invalidate()
          true
        } else if ev.keysym == @base.KS_LEFT || ev.keysym == @base.KS_UP {
          step(-1)
          true
        } else if ev.keysym == @base.KS_RIGHT || ev.keysym == @base.KS_DOWN {
          step(1)
          true
        } else {
          false
        }
      })
    }
    // 常态文字色与悬停底走样式（选中态是数据态：底色/文字/强调条留内置配色）；
    // 按下叠主题色浅底（active 桶，与按钮族 pressed 档同一语义）
    @style.apply(
      w,
      @style.style(color="text_primary", border_radius=@theme.radius_ctrl())
        .hover(background_color="fill_hover")
        .active(background_color="primary_light"),
    )
    @style.apply(w, skin)
    w.on_draw = Some(fn(
      self : @widget.Widget,
      p : @render.Painter,
      r : @base.Rect,
    ) -> Unit {
      let st = @style.style_for(self)
      let rad = @style.number_of(st.border_radius, @theme.radius_ctrl())
      let lbl = label_of()
      let shown = if lbl.length() > 0 { lbl } else { text }
      let act = selected.get() == text
      let fg = if act {
        @theme.theme_primary()
      } else {
        @style.color_of(st.color, @theme.theme_text_primary())
      }
      let bg = @style.color_of(st.background_color, "")
      if act {
        p.set_fill_color(@theme.theme_primary_light())
        fill_round_rect(p, 0.0, 0.0, r.w, r.h, rad)
      } else if bg.length() > 0 {
        p.set_fill_color(bg)
        fill_round_rect(p, 0.0, 0.0, r.w, r.h, rad)
      }
      // 按下反馈：叠主题色浅底；选中项本就是浅底，按下加深一档（primary_hover）
      if self.pressed {
        p.set_fill_color(
          if act {
            @theme.theme_primary_hover()
          } else {
            @theme.theme_primary_light()
          },
        )
        fill_round_rect(p, 0.0, 0.0, r.w, r.h, rad)
      }
      if act {
        p.set_fill_color(fg)
        p.fill_rect(0.0, 8.0, 3.0, r.h - 16.0)
      }
      let mut tx = 20.0
      match icon {
        Some(k) => {
          @icons.draw_icon(p, k, 22.0, r.h / 2.0, 6.72, fg)
          tx = 44.0
        }
        None => ()
      }
      let _ = @text.draw_box_at(
        p,
        tx,
        0.0,
        (r.w - tx).max(1.0),
        r.h,
        shown,
        font,
        fg,
        align=@text.Start,
        valign=@text.Center,
      )
      // 聚焦时描一圈主题色（键盘可及性：能聚焦就得看得见焦点在哪）
      if self.focus_visible {
        p.set_stroke_color(@theme.theme_primary())
        p.set_line_width(1.0)
        p.stroke_round_rect(
          0.5,
          0.5,
          r.w - 1.0,
          r.h - 1.0,
          @theme.radius_ctrl(),
        )
      }
    })
    w.cursor = @widget.CURSOR_HAND
    w.on_pointer = Some(fn(
      self : @widget.Widget,
      ev : @widget.PointerEvent,
    ) -> Bool {
      match ev.kind {
        @widget.PointerKind::Down => true
        @widget.PointerKind::Up => {
          let inside = ev.x >= 0.0 &&
            ev.x <= self.rect.w &&
            ev.y >= 0.0 &&
            ev.y <= self.rect.h
          if inside {
            selected.set(text)
            @widget.invalidate()
          }
          false
        }
        _ => false
      }
    })
    w
  })
}

///|
fn icon_for(
  icons : Array[(String, @icons.IconKind)],
  name : String,
) -> @icons.IconKind? {
  for kv in icons {
    if kv.0 == name {
      return Some(kv.1)
    }
  }
  None
}

///|
/// 侧边导航菜单（EP Menu）：悬停浅灰、选中主题浅底 + 主题色文字 + 左缘强调条。
/// `selected` 是共享状态，主区可以订阅同一个 Store 做页面联动。
/// `labels` / `label_of` 只改显示（本地化标签，优先级 labels > label_of > 原文）；
/// `focusable=true` 时各项进 Tab 链，空格/回车选中本项、↑←/↓→ 环绕换选
/// （与分组菜单组内同一口径，整份 items 即一个组）。
pub fn menu(
  items : Array[String],
  selected : @base.Store[String],
  icons~ : Array[(String, @icons.IconKind)] = [],
  labels~ : Array[(String, String)] = [],
  label_of~ : (String) -> String = fn(_k) { "" },
  focusable~ : Bool = false,
  width~ : Double = 180.0,
  class~ : Array[@style.Style] = [],
  handle~ : (@widget.Widget) -> Unit = default_handle,
) -> @widget.Node {
  let nodes : Array[@widget.Node] = []
  let n = items.length()
  for i = 0; i < n; i = i + 1 {
    let it = items[i]
    let idx = i
    nodes.push(
      menu_item(
        it,
        width - 12.0,
        selected,
        icon_for(icons, it),
        label_of=fn() {
          let a = label_for(labels, it)
          if a.length() > 0 {
            a
          } else {
            label_of(it)
          }
        },
        skin=paint_subset(class),
        focusable~,
        step=fn(d : Int32) {
          // 环绕换选：方向键的落点与点击一致（换 selected 本身）
          selected.set(items[((idx + d) % n + n) % n])
          @widget.invalidate()
        },
      ),
    )
  }
  view(
    nodes,
    width~,
    row_gap=2.0,
    padding=6.0,
    align_items=@yoga.AlignItems::FlexStart,
    class~,
    handle=fn(w : @widget.Widget) -> Unit {
      follow_store_at(w, selected)
      handle(w)
    },
  )
}

///|
/// 分组侧边菜单：组标题行（次要色小字 + 折叠箭头）+ 组内菜单项。
/// `foldable=true` 时点标题收起/展开组内项（默认全展开）。
pub fn menu_sections(
  sections : Array[(String, Array[String])],
  selected : @base.Store[String],
  icons~ : Array[(String, @icons.IconKind)] = [],
  labels~ : Array[(String, String)] = [],
  label_of~ : (String) -> String = fn(_k) { "" },
  foldable~ : Bool = true,
  width~ : Double = 180.0,
  class~ : Array[@style.Style] = [],
  handle~ : (@widget.Widget) -> Unit = default_handle,
) -> @widget.Node {
  let blocks : Array[@widget.Node] = []
  for sec in sections {
    let title = sec.0
    let items = sec.1
    let nodes : Array[@widget.Node] = []
    let skin = paint_subset(class)
    let n = items.length()
    for i = 0; i < n; i = i + 1 {
      let it = items[i]
      let idx = i
      nodes.push(
        menu_item(
          it,
          width - 12.0,
          selected,
          icon_for(icons, it),
          label_of=fn() {
            let a = label_for(labels, it)
            if a.length() > 0 {
              a
            } else {
              label_of(it)
            }
          },
          skin~,
          focusable=true,
          step=fn(d : Int32) {
            // 组内环绕换选：方向键的落点与点击一致（换 selected 本身）
            selected.set(items[((idx + d) % n + n) % n])
            @widget.invalidate()
          },
        ),
      )
    }
    let open = Ref(true)
    let head_font = @text.Font::new("", 12.0)
    // 组内项直接建控件（不是 Node）：标题行的收起回调要拿得到它
    let body = @widget.Widget::new()
    body.node.set_flex_direction(@yoga.Column)
    body.node.set_gap(2.0, 0.0)
    body.node.set_align_items(@yoga.AlignItems::FlexStart)
    @widget.mount_children(body, nodes)
    let head = @widget.node_of_new(fn(w : @widget.Widget) -> @widget.Widget {
      w.kind = "ui-menu-group"
      watch_theme()
      // 组名进读屏（现算译文）：此前组标题行是裸 widget，念「group」无名
      w.a11y_text = Some(fn(_w : @widget.Widget) -> String? {
        Some(@i18n.t_or("nav.g." + title, title))
      })
      w.node.set_width(@yoga.fixed(width - 12.0))
      w.node.set_height(@yoga.fixed(24.0))
      @style.apply(w, @style.style(color="text_secondary"))
      @style.apply(w, paint_subset(class))
      w.on_draw = Some(fn(
        self : @widget.Widget,
        p : @render.Painter,
        r : @base.Rect,
      ) -> Unit {
        let st = @style.style_for(self)
        // 组标题绘制期现取译文（key=`nav.g.<组名>`）：换语言重绘即刷，不留建树旧字
        let _ = @text.draw_box_at(
          p,
          4.0,
          0.0,
          r.w,
          r.h,
          @i18n.t_or("nav.g." + title, title),
          head_font,
          @style.color_of(st.color, @theme.theme_text_secondary()),
          align=@text.Start,
          valign=@text.Center,
        )

        if foldable {
          fold_arrow(
            p,
            r.w - 10.0,
            r.h / 2.0,
            3.5,
            open.val,
            @theme.theme_text_secondary(),
          )
        }
      })
      w.cursor = @widget.CURSOR_HAND
      w.on_pointer = Some(fn(
        _self : @widget.Widget,
        ev : @widget.PointerEvent,
      ) -> Bool {
        match ev.kind {
          @widget.PointerKind::Down => foldable
          @widget.PointerKind::Up => {
            if foldable {
              open.val = !open.val
              body.set_visible(open.val)
              @widget.invalidate()
            }
            false
          }
          _ => false
        }
      })
      w
    })
    blocks.push(head)
    blocks.push(@widget.node_of(body))
  }
  view(blocks, row_gap=2.0, padding=6.0, width~, class~, handle=fn(
    w : @widget.Widget,
  ) -> Unit {
    follow_store_at(w, selected)
    handle(w)
  })
}

///|
/// 树节点（自引用：子节点表可为空）。
pub(all) struct TreeNode {
  label : String
  children : Array[TreeNode]
}

///|
/// 树形控件（EP Tree）：缩进层级 + 点击展开/收起（有子节点才画箭头）。
fn build_tree_rows(
  into : @widget.Widget,
  nodes : Array[TreeNode],
  level : Int32,
  skin~ : @style.Style = @style.empty_style(),
) -> Unit {
  let font = @text.Font::new("", 13.0)
  for nd in nodes {
    let has_kids = nd.children.length() > 0
    let open = Ref(false)
    let row = @widget.Widget::new()
    row.node.set_flex_direction(@yoga.Row)
    row.node.set_width(@yoga.fixed(260.0))
    row.node.set_height(@yoga.fixed(32.0))
    row.set_margin(left=level.to_double() * 18.0)
    // 标签色与悬停底走样式（箭头记号与「有才悬停」的条件留组件语义）
    @style.apply(
      row,
      @style.style(color="text_primary").hover(background_color="fill_hover"),
    )
    @style.apply(row, skin)
    row.on_draw = Some(fn(
      self : @widget.Widget,
      p : @render.Painter,
      r : @base.Rect,
    ) -> Unit {
      let st = @style.style_for(self)
      let bg = @style.color_of(st.background_color, "")
      if has_kids && bg.length() > 0 {
        p.set_fill_color(bg)
        p.fill_round_rect(0.0, 0.0, r.w, r.h, @theme.radius_ctrl())
      }
      if has_kids {
        // 实心小三角：展开朝下、收起朝右
        p.set_fill_color(@theme.theme_text_secondary())
        p.begin_path()
        if open.val {
          p.move_to(2.0, 12.0)
          p.line_to(10.0, 12.0)
          p.line_to(6.0, 18.0)
        } else {
          p.move_to(4.0, 11.0)
          p.line_to(10.0, 16.0)
          p.line_to(4.0, 21.0)
        }
        p.close_path()
        p.fill()
      }
      let _ = @text.draw_box_at(
        p,
        14.0,
        0.0,
        (r.w - 14.0).max(1.0),
        r.h,
        nd.label,
        font,
        @style.color_of(st.color, @theme.theme_text_primary()),
        align=@text.Start,
        valign=@text.Center,
      )
    })
    let kids = @widget.Widget::new()
    kids.node.set_flex_direction(@yoga.Column)
    kids.set_visible(false)
    if has_kids {
      build_tree_rows(kids, nd.children, level + 1, skin~)
    }
    row.cursor = @widget.CURSOR_HAND
    row.on_pointer = Some(fn(
      _self : @widget.Widget,
      ev : @widget.PointerEvent,
    ) -> Bool {
      match ev.kind {
        @widget.PointerKind::Down => has_kids
        @widget.PointerKind::Up => {
          if has_kids {
            open.val = !open.val
            kids.set_visible(open.val)
            @widget.invalidate()
          }
          false
        }
        _ => false
      }
    })
    into.append_child(row)
    into.append_child(kids)
  }
}

///|
/// 树形控件：`root` 是顶层节点表，逐层缩进，点有子节点的行展开/收起。
pub fn tree(
  root : Array[TreeNode],
  class~ : Array[@style.Style] = [],
  handle~ : (@widget.Widget) -> Unit = default_handle,
) -> @widget.Node {
  @widget.node_of_new(fn(w : @widget.Widget) -> @widget.Widget {
    w.kind = "ui-tree"
    watch_theme()
    w.node.set_flex_direction(@yoga.Column)
    w.node.set_width(@yoga.percent(100.0))
    build_tree_rows(w, root, 0, skin=paint_subset(class))
    fold_style(w, @style.empty_style(), @style.empty_style(), class)
    handle(w)
    w
  })
}

///|
/// 页签（EP Tabs，顶部形态）：页签头行（选中主题色文字 + 底部 2px 指示条，
/// 悬停变深）+ 内容区预建、靠显隐切换。`selected` 是页序号 Store（0 起始），
/// 不传则内部建一个。
pub fn tabs(
  pages : Array[(String, @widget.Node)],
  selected? : @base.Store[Int32],
  class~ : Array[@style.Style] = [],
  handle~ : (@widget.Widget) -> Unit = default_handle,
) -> @widget.Node {
  let n = pages.length()
  @widget.node_of_new(fn(w : @widget.Widget) -> @widget.Widget {
    w.kind = "ui-tabs"
    watch_theme()
    let sel = match selected {
      Some(s) => s
      None => @base.Store::new(0)
    }
    w.node.set_flex_direction(@yoga.Column)
    w.node.set_width(@yoga.percent(100.0))
    let font = @text.Font::new("", 13.0)
    let head = @widget.Widget::new()
    head.node.set_flex_direction(@yoga.Row)
    head.node.set_height(@yoga.fixed(36.0))
    head.node.set_width(@yoga.percent(100.0))
    let panels : Array[@widget.Widget] = []
    w.append_child(head)
    fn show(i : Int32) -> Unit {
      // 先显示新页再隐藏旧页：反序会让「新页未显示、旧页已隐藏」的
      // 中间态把外层容器按 0 内容算高
      if i >= 0 && i < n {
        panels[i].set_visible(true)
      }
      for j = 0; j < n; j = j + 1 {
        if j != i {
          panels[j].set_visible(false)
        }
      }
      @widget.invalidate()
    }

    for i = 0; i < n; i = i + 1 {
      let idx = i
      let title = pages[i].0
      let tw = text_width(title, font)
      let tab = @widget.Widget::new()
      tab.node.set_width(@yoga.fixed(tw + 28.0))
      tab.node.set_height(@yoga.fixed(36.0))
      tab.set_margin(right=8.0)
      // 未选中文字的常态色/悬停色交给样式基块与 hover 桶；选中态（含下划线）是数据态
      @style.apply(
        tab,
        @style.style(color="text_secondary").hover(color="text_regular"),
      )
      @style.apply(tab, paint_subset(class))
      tab.on_draw = Some(fn(
        self : @widget.Widget,
        p : @render.Painter,
        r : @base.Rect,
      ) -> Unit {
        let st = @style.style_for(self)
        let act = sel.get() == idx
        let color = if act {
          @theme.theme_primary()
        } else {
          @style.color_of(st.color, @theme.theme_text_secondary())
        }
        // 按下反馈：tab 常态无底色，按下叠主题色浅底
        if self.pressed {
          p.set_fill_color(@theme.theme_primary_light())
          p.fill_rect(0.0, 0.0, r.w, r.h)
        }
        let _ = @text.draw_box_at(
          p,
          14.0,
          0.0,
          (r.w - 14.0).max(1.0),
          r.h,
          title,
          font,
          color,
          align=@text.Start,
          valign=@text.Center,
        )

        if act {
          p.set_fill_color(@theme.theme_primary())
          p.fill_rect(0.0, r.h - 2.0, r.w, 2.0)
        }
      })
      tab.cursor = @widget.CURSOR_HAND
      tab.on_pointer = Some(fn(
        _self : @widget.Widget,
        ev : @widget.PointerEvent,
      ) -> Bool {
        match ev.kind {
          @widget.PointerKind::Down => true
          @widget.PointerKind::Up => {
            sel.set(idx)
            false
          }
          _ => false
        }
      })
      head.append_child(tab)
      let page = @widget.Widget::new()
      page.node.set_flex_direction(@yoga.Column)
      page.node.set_width(@yoga.percent(100.0))
      // 面板吃满剩余高且允许被压：tabs 根被外部给定确定高时，页内容才能
      // 接纵滚（scroll_view 视口要的是受约束的父高）。min 双 0 是关键——
      // yoga 的 flex 子项 min-size 缺省 auto（下限=min-content），不放开
      // 收缩永远触发不了，面板会被内容顶到自然高（同 scroll_view 视口的
      // 既有口径）。外高没约束时 grow 不生效，面板照旧按内容取高，既有
      // 消费者不受影响。左右内边距对称。
      page.node.set_flex_grow(1.0)
      page.node.set_min_height(@yoga.fixed(0.0))
      page.node.set_min_width(@yoga.fixed(0.0))
      page.set_padding(top=6.0, left=6.0, right=6.0)
      let _ = (pages[i].1.mount)(page)
      page.set_visible(sel.get() == idx)
      w.append_child(page)
      panels.push(page)
    }
    let sid = sel.signal().subscribe(fn(i : Int32) -> Unit { show(i) })
    @base.sub_bag_register(fn() { sel.signal().remove(sid) })
    follow_store_at(w, sel)
    fold_style(w, @style.empty_style(), @style.empty_style(), class)
    handle(w)
    w
  })
}

///|
/// 穿梭框（EP Transfer）：左右两列，点行选中（方块标记），中间 `›`/`‹` 把选中项
/// 在两列间移动。两列面板至少 `height` 高（项多了自己长高，不会被裁），默认
/// 200×160——原来 160×60 小得不像可操作的列表。两列数据各由一个 `Store[Array[String]]` 驱动，外部改数据即整列
/// 重建；重建式列表的行不持订阅（选中集合是自持的两张表），所以重建次数不会
/// 累积死订阅。
pub fn transfer(
  left_items : @base.Store[Array[String]],
  right_items : @base.Store[Array[String]],
  width~ : Double = 200.0,
  height~ : Double = 160.0,
  item_height~ : Double = 24.0,
  class~ : Array[@style.Style] = [],
  handle~ : (@widget.Widget) -> Unit = default_handle,
) -> @widget.Node {
  @widget.node_of_new(fn(w : @widget.Widget) -> @widget.Widget {
    w.kind = "ui-transfer"
    watch_theme()
    w.node.set_flex_direction(@yoga.Row)
    w.node.set_align_items(@yoga.AlignItems::Center)
    w.node.set_gap(0.0, 6.0)
    let font = @text.Font::new("", 13.0)
    let left_sel : Ref[Array[String]] = Ref([])
    let right_sel : Ref[Array[String]] = Ref([])
    let left_box = @widget.Widget::new()
    let right_box = @widget.Widget::new()
    left_box.node.set_flex_direction(@yoga.Column)
    right_box.node.set_flex_direction(@yoga.Column)
    for box in [left_box, right_box] {
      box.node.set_width(@yoga.fixed(width))
      box.node.set_min_height(@yoga.fixed(height))
      @style.apply(
        box,
        @style.style(
          background_color="bg_panel",
          border_color="border",
          border_width=1.0,
        ),
      )
      @style.apply(box, paint_subset(class))
      box.on_draw = Some(fn(
        self : @widget.Widget,
        p : @render.Painter,
        r : @base.Rect,
      ) -> Unit {
        let st = @style.style_for(self)
        let rad = @style.number_of(st.border_radius, @theme.radius_card())
        p.set_fill_color(
          @style.color_of(st.background_color, @theme.theme_bg_panel()),
        )
        if rad > 0.0 {
          p.fill_round_rect(0.0, 0.0, r.w, r.h, rad)
        } else {
          p.fill_rect(0.0, 0.0, r.w, r.h)
        }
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
      })
    }

    fn contains(arr : Array[String], s : String) -> Bool {
      for x in arr {
        if x == s {
          return true
        }
      }
      false
    }

    fn without(arr : Array[String], s : String) -> Array[String] {
      let out : Array[String] = []
      for x in arr {
        if x != s {
          out.push(x)
        }
      }
      out
    }

    fn with_added(arr : Array[String], s : String) -> Array[String] {
      let out = arr.copy()
      out.push(s)
      out
    }

    fn build_list(
      box : @widget.Widget,
      items : @base.Store[Array[String]],
      sel : Ref[Array[String]],
    ) -> Unit {
      for name in items.get() {
        let mine = name
        let row_w = @widget.Widget::new()
        row_w.node.set_width(@yoga.percent(100.0))
        row_w.node.set_height(@yoga.fixed(item_height))
        @style.apply(
          row_w,
          @style.style(color="text_regular").hover(
            background_color="fill_hover",
          ),
        )
        @style.apply(row_w, paint_subset(class))
        row_w.on_draw = Some(fn(
          self : @widget.Widget,
          p : @render.Painter,
          r : @base.Rect,
        ) -> Unit {
          let st = @style.style_for(self)
          let on = contains(sel.val, mine)
          let bg = @style.color_of(st.background_color, "")
          if bg.length() > 0 {
            p.set_fill_color(bg)
            // 行高亮内缩 2px 走圆角：贴边会被圆角框啃出方角缺口
            p.fill_round_rect(
              2.0,
              0.0,
              (r.w - 4.0).max(1.0),
              r.h,
              @theme.radius_ctrl(),
            )
          }
          // 选择标记方圆随令牌：开=正圆，关=方块
          let mark = @theme.radius_ctrl()
          p.set_fill_color(
            if on {
              @theme.theme_primary()
            } else {
              @theme.theme_border()
            },
          )
          if mark > 0.0 {
            p.fill_round_rect(6.0, (r.h - 8.0) / 2.0, 8.0, 8.0, 4.0)
          } else {
            p.fill_rect(6.0, (r.h - 8.0) / 2.0, 8.0, 8.0)
          }
          let _ = @text.draw_box_at(
            p,
            20.0,
            0.0,
            (r.w - 20.0).max(1.0),
            r.h,
            mine,
            font,
            @style.color_of(st.color, @theme.theme_text_regular()),
            align=@text.Start,
            valign=@text.Center,
          )
        })
        row_w.cursor = @widget.CURSOR_HAND
        row_w.on_pointer = Some(fn(
          _self : @widget.Widget,
          ev : @widget.PointerEvent,
        ) -> Bool {
          match ev.kind {
            @widget.PointerKind::Down => true
            @widget.PointerKind::Up => {
              sel.val = if contains(sel.val, mine) {
                without(sel.val, mine)
              } else {
                with_added(sel.val, mine)
              }
              @widget.invalidate()
              false
            }
            _ => false
          }
        })
        box.append_child(row_w)
      }
    }

    fn render_all() -> Unit {
      left_box.clear_children()
      right_box.clear_children()
      build_list(left_box, left_items, left_sel)
      build_list(right_box, right_items, right_sel)
      @widget.invalidate()
    }

    let sid_l = left_items
      .signal()
      .subscribe(fn(_v : Array[String]) -> Unit { render_all() })
    @base.sub_bag_register(fn() { left_items.signal().remove(sid_l) })
    let sid_r = right_items
      .signal()
      .subscribe(fn(_v : Array[String]) -> Unit { render_all() })
    @base.sub_bag_register(fn() { right_items.signal().remove(sid_r) })

    fn move_items(
      from : @base.Store[Array[String]],
      to : @base.Store[Array[String]],
      sel : Ref[Array[String]],
    ) -> Unit {
      let moving = sel.val
      let remain : Array[String] = []
      for x in from.get() {
        if !contains(moving, x) {
          remain.push(x)
        }
      }
      let merged = to.get().copy()
      for x in moving {
        merged.push(x)
      }
      from.set(remain)
      to.set(merged)
      sel.val = []
    }

    fn mid_btn(to_right : Bool) -> @widget.Widget {
      let b = @widget.Widget::new()
      b.node.set_width(@yoga.fixed(32.0))
      b.node.set_height(@yoga.fixed(28.0))
      @style.apply(
        b,
        @style.style(color="text_regular", background_color="info_light").hover(
          background_color="primary_light",
        ),
      )
      @style.apply(b, paint_subset(class))
      b.on_draw = Some(fn(
        self : @widget.Widget,
        p : @render.Painter,
        r : @base.Rect,
      ) -> Unit {
        let st = @style.style_for(self)
        p.set_fill_color(
          @style.color_of(st.background_color, @theme.theme_info_light()),
        )
        p.fill_round_rect(0.0, 0.0, r.w, r.h, @theme.radius_ctrl())
        draw_chevron(
          p,
          r.w / 2.0,
          r.h / 2.0,
          4.0,
          to_right,
          @style.color_of(st.color, @theme.theme_text_regular()),
        )
      })
      b.cursor = @widget.CURSOR_HAND
      b.on_pointer = Some(fn(
        _self : @widget.Widget,
        ev : @widget.PointerEvent,
      ) -> Bool {
        match ev.kind {
          @widget.PointerKind::Down => true
          @widget.PointerKind::Up => {
            if to_right {
              move_items(left_items, right_items, left_sel)
            } else {
              move_items(right_items, left_items, right_sel)
            }
            false
          }
          _ => false
        }
      })
      b
    }

    w.append_child(left_box)
    w.append_child(mid_btn(true))
    w.append_child(mid_btn(false))
    w.append_child(right_box)
    render_all()
    fold_style(w, @style.empty_style(), @style.empty_style(), class)
    handle(w)
    w
  })
}
