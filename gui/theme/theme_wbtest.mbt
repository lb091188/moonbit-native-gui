// 主题色板与订阅的回归：派生公式的不变量（色相保持、饱和度保底、明度钳制区间、
// 语义色色相轮、混色方向）、非法输入的回落、订阅的通知与退订、快照切换。
// 具体十六进制值只在「公式必然给出」的场合断言，其余断 HSL 不变量——
// 换基准盘颜色不至于整片红。

///|
fn hsl_of(hex : String) -> (Double, Double, Double) {
  match parse_hex(hex) {
    Some((r, g, b)) => rgb_to_hsl(r, g, b)
    None => (-1.0, -1.0, -1.0)
  }
}

///|
fn close(a : Double, b : Double, tol : Double) -> Bool {
  (a - b).abs() <= tol
}

///|
fn all_fields(t : Theme) -> Array[String] {
  [
    t.primary,
    t.primary_light,
    t.primary_hover,
    t.danger_hover,
    t.success,
    t.success_light,
    t.warning,
    t.warning_light,
    t.danger,
    t.danger_light,
    t.info,
    t.info_light,
    t.text_primary,
    t.text_regular,
    t.text_secondary,
    t.border,
    t.fill_hover,
    t.fill_zebra,
    t.bg_page,
    t.bg_panel,
  ]
}

///|
test "预设色板：字段齐备、合法 hex、深浅底相反" {
  let light = default_theme()
  let dark = dark_theme()
  assert_eq(all_fields(light).length(), 20)
  let mut bad = 0
  for t in [light, dark] {
    for c in all_fields(t) {
      match parse_hex(c) {
        Some(_) => ()
        None => bad = bad + 1
      }
    }
  }
  assert_eq(bad, 0)
  let (_, _, ll) = hsl_of(light.bg_page)
  let (_, _, dl) = hsl_of(dark.bg_page)
  assert_eq(ll > 0.9, true)
  assert_eq(dl < 0.2, true)
  // 浅底上文字要深、深底上文字要浅
  let (_, _, tl) = hsl_of(light.text_primary)
  let (_, _, td) = hsl_of(dark.text_primary)
  assert_eq(tl < 0.3 && td > 0.8, true)
}

///|
test "主色派生：色相保持、饱和度保底、明度按模式钳制" {
  // 纯红：h=0 s=1 l=0.5，浅模式区间 0.34..0.52 内不动 → 原样
  let red = theme_from_accent("#FF0000")
  assert_eq(red.primary, "#ff0000")
  // 灰accent（s=0）：饱和度必须被抬到保底 0.45，色相归零
  let grey = theme_from_accent("#808080")
  let (gh, gs, gl) = hsl_of(grey.primary)
  assert_eq(gs > 0.44 && gs < 0.46, true)
  assert_eq(gh < 0.01 || gh > 359.99, true)
  assert_eq(gl >= 0.34 - 0.01 && gl <= 0.52 + 0.01, true)
  // 极亮 accent（白）：明度被钳到浅模式上限 0.52
  let white = theme_from_accent("#FFFFFF")
  let (_, _, wl) = hsl_of(white.primary)
  assert_eq(close(wl, 0.52, 0.02), true)
  // 深模式：暗 accent 被抬到下限 0.55
  let dk = theme_from_accent("#2D68C4", dark=true)
  let (_, _, dl2) = hsl_of(dk.primary)
  assert_eq(dl2 >= 0.55 - 0.02, true)
  // hover 方向：浅模式更深、深模式更亮
  let (_, _, hl) = hsl_of(red.primary_hover)
  assert_eq(hl < 0.5, true)
  let (_, _, dh) = hsl_of(dk.primary_hover)
  assert_eq(dh > dl2, true)
}

///|
test "语义色取固定色相轮，浅底变体混色方向正确" {
  let t = theme_from_accent("#7A3CF0")
  let (sh, _, _) = hsl_of(t.success)
  let (wh, _, _) = hsl_of(t.warning)
  let (dh, _, _) = hsl_of(t.danger)
  let (ih, _, _) = hsl_of(t.info)
  assert_eq(close(sh, 142.0, 1.0), true)
  assert_eq(close(wh, 36.0, 1.0), true)
  assert_eq(close(dh, 4.0, 1.0), true)
  assert_eq(close(ih, 210.0, 1.0), true)
  // 浅模式：light 变体比本体更亮；深模式：更暗（向面板底混）
  let (_, _, sl) = hsl_of(t.success)
  let (_, _, sll) = hsl_of(t.success_light)
  assert_eq(sll > sl, true)
  let d = theme_from_accent("#7A3CF0", dark=true)
  let (_, _, dsl) = hsl_of(d.success)
  let (_, _, dsll) = hsl_of(d.success_light)
  assert_eq(dsll < dsl, true)
  // primary_light 同理
  let (_, _, pl) = hsl_of(t.primary)
  let (_, _, pll) = hsl_of(t.primary_light)
  assert_eq(pll > pl, true)
}

///|
test "非法 accent 回落内置基准盘" {
  assert_eq(theme_from_accent("not-a-color").primary, default_theme().primary)
  assert_eq(
    theme_from_accent("not-a-color", dark=true).bg_panel,
    dark_theme().bg_panel,
  )
}

///|
test "订阅：apply 通知全部、退订后不再通知、通知用快照" {
  let hits = Ref(0)
  let late = Ref(0)
  let h = on_theme_change(fn() { hits.val = hits.val + 1 })
  // 通知过程中的订阅表是快照：新注册的不在本轮回调里
  let h2 = on_theme_change(fn() {
    late.val = late.val + 1
    let _ = on_theme_change(fn() { () })
  })
  theme_apply(dark_theme())
  assert_eq(hits.val, 1)
  assert_eq(late.val, 1)
  off_theme_change(h)
  theme_apply(default_theme())
  assert_eq(hits.val, 1)
  assert_eq(late.val, 2)
  off_theme_change(h2)
  // 未知句柄与重复退订都是空操作
  off_theme_change(h)
  off_theme_change(-1)
  theme_apply(default_theme())
  assert_eq(hits.val, 1)
  assert_eq(late.val, 2)
}

///|
test "theme_apply 换快照后 getter 跟随" {
  theme_apply(dark_theme())
  assert_eq(theme_current().bg_panel, "#1E2126")
  assert_eq(theme_bg_panel(), "#1E2126")
  assert_eq(theme_bg_page(), "#141518")
  theme_apply(theme_from_accent("#FF0000"))
  assert_eq(theme_primary(), "#ff0000")
  // 焦点环取中性灰，不跟主色
  assert_eq(theme_focus_accent(), theme_text_secondary())
  theme_apply(default_theme())
  assert_eq(theme_bg_panel(), "#FFFFFF")
}

///|
test "控件高度基准：常量与字体实测两路" {
  assert_eq(control_height, 32.0)
  let plain = entry_ctrl_height(false)
  let bordered = entry_ctrl_height(true)
  // 有边框比无边框高 2px（边框各 1px）；13px 字体的行盒要高于字号本身
  assert_eq(close(bordered - plain, 2.0, 0.001), true)
  // 「行盒高于字号」这一路的前提是字体给得出实测行高；判据走真后端直通
  // （measure_real 有值且宽 > 0）——复合入口带回退估算恒有值，占位降级档
  // 会假绿放行（实测踩到：估算行高小于字号，断言红）
  match @text.measure_real("Ag", 13.0) {
    Some(m) =>
      if m.width > 0.0 {
        assert_eq(plain >= 13.0, true)
      } else {
        println("theme: skip (文本测量量出零宽：无字体环境)")
      }
    None => println("theme: skip (无文本测量后端)")
  }
}

///|
test "theme_from_system：深浅与主色四态、指纹只在真变了时不同" {
  let none = fn() -> String { "" }
  let dark = fn() -> String { "dark" }
  let light = fn() -> String { "light" }
  let accent = fn() -> String { "#3584e4" }
  let t_none = theme_from_system(none, none)
  let t_dark = theme_from_system(dark, none)
  let t_light = theme_from_system(light, none)
  let t_accent = theme_from_system(dark, accent)
  assert_eq(theme_fingerprint_of(t_none), theme_fingerprint_of(t_light))
  assert_true(theme_fingerprint_of(t_dark) != theme_fingerprint_of(t_light))
  // 主色非空即走派生公式：暗色底 + 强调色主色
  assert_eq(t_accent.primary, theme_from_accent("#3584e4", dark=true).primary)
  assert_eq(
    theme_fingerprint_of(t_accent),
    theme_fingerprint_of(theme_from_accent("#3584e4", dark=true)),
  )
  assert_true(theme_fingerprint_of(t_accent) != theme_fingerprint_of(t_dark))
  // apply 之后 getter 与指纹都跟随新快照
  let before = theme_primary()
  let t = theme_apply_system(none, none)
  assert_eq(theme_primary(), t.primary)
  assert_eq(theme_fingerprint_of(theme_current()), theme_fingerprint_of(t))
  theme_apply(default_theme())
  assert_eq(theme_primary(), before)
}

///|
test "圆角令牌：默认开圆角给 4/6/8，关圆角全为 0，开关可复原" {
  corners_round_set(true)
  assert_eq(radius_ctrl(), 4.0)
  assert_eq(radius_card(), 6.0)
  assert_eq(radius_overlay(), 8.0)
  corners_round_set(false)
  assert_eq(radius_ctrl(), 0.0)
  assert_eq(radius_card(), 0.0)
  assert_eq(radius_overlay(), 0.0)
  corners_round_set(true)
  assert_eq(radius_ctrl(), 4.0)
}

///|
test "from_json：全字段合法加载" {
  let j = [
    "{", "  \"primary\": \"#123456\",", "  \"bg_panel\": \"#abcdef\",",
    "  \"primary_pressed\": \"#0D2A50\",", "  \"danger_pressed\": \"#5C1220\",",
    "  \"chart_palette\": [\"#111111\", \"#222222\", \"#333333\", \"#444444\", \"#555555\"]",
    "}",
  ].join("\n")
  let t = match from_json(j) {
    Ok(t) => t
    Err(e) => abort(e)
  }
  assert_eq(t.primary, "#123456")
  assert_eq(t.bg_panel, "#abcdef")
  assert_eq(t.primary_pressed, "#0D2A50")
  assert_eq(t.danger_pressed, "#5C1220")
  assert_eq(t.chart_palette.length(), 5)
  // 未出现的字段回落浅色基底
  assert_eq(t.border, default_theme().border)
}

///|
test "from_json：部分缺省回落暗色基底" {
  let t = match from_json("{\"primary\": \"#96C\"}", base=dark_theme()) {
    Ok(t) => t
    Err(e) => abort(e)
  }
  assert_eq(t.primary, "#96C")
  assert_eq(t.bg_page, dark_theme().bg_page)
  assert_eq(t.chart_palette, dark_theme().chart_palette)
}

///|
test "from_json：未知字段报错且带字段名" {
  match from_json("{\"primary\": \"#123456\", \"color\": \"#654321\"}") {
    Ok(_) => abort("未知字段应报错")
    Err(e) => assert_true(contains_str_m(e, "color"))
  }
}

///|
test "from_json：name 元数据放行忽略" {
  // themes/ 目录的主题包带 name 显示名，from_json 只管配色——放行忽略、
  // 配色照常加载；name 非字符串仍如实报错
  let j = "{\"name\": \"春节 · 朱红迎新\", \"primary\": \"#C8102E\"}"
  let t = match from_json(j) {
    Ok(t) => t
    Err(e) => abort(e)
  }
  assert_eq(t.primary, "#C8102E")
  match from_json("{\"name\": 3}") {
    Ok(_) => abort("name 非字符串应报错")
    Err(e) => assert_true(contains_str_m(e, "name"))
  }
}

///|
test "from_json：类型不符与非法颜色值报错" {
  match from_json("{\"primary\": 3}") {
    Ok(_) => abort("非字符串应报错")
    Err(e) => assert_true(contains_str_m(e, "primary"))
  }
  match from_json("{\"border\": \"#zzzzzz\"}") {
    Ok(_) => abort("非法颜色应报错")
    Err(e) => assert_true(contains_str_m(e, "border"))
  }
  match from_json("{\"chart_palette\": [\"#111111\", 2]}") {
    Ok(_) => abort("色板混类型应报错")
    Err(e) => assert_true(contains_str_m(e, "chart_palette"))
  }
  match from_json("{\"chart_palette\": \"#111111\"}") {
    Ok(_) => abort("色板非数组应报错")
    Err(e) => assert_true(contains_str_m(e, "chart_palette"))
  }
}

///|
test "from_json：顶层非对象与坏 JSON 报错、显式空色板合法" {
  match from_json("[1, 2]") {
    Ok(_) => abort("数组顶层应报错")
    Err(e) => assert_true(contains_str_m(e, "对象"))
  }
  match from_json("{\"primary\": }") {
    Ok(_) => abort("坏 JSON 应报错")
    Err(e) => assert_true(contains_str_m(e, "解析失败"))
  }
  let t = match from_json("{\"chart_palette\": []}") {
    Ok(t) => t
    Err(e) => abort(e)
  }
  assert_eq(t.chart_palette.length(), 0)
}

///|
fn contains_str_m(haystack : String, needle : String) -> Bool {
  haystack.contains(needle)
}

///|
test "theme_is_dark：按页面底亮度分档" {
  theme_apply(default_theme())
  assert_false(theme_is_dark())
  theme_apply(dark_theme())
  assert_true(theme_is_dark())
  theme_apply(default_theme())
}

///|
test "设计令牌四阶：getter 越界夹取、静态令牌与基准同步" {
  // 静态间距令牌与基准档锁同步（双份定义的防漂移钉）
  let base = [space_2, space_4, space_6, space_8, space_12, space_16, space_24]
  assert_eq(base, space_scale_base)
  // 基准档取值与越界夹取
  assert_eq(theme_space(0), 2.0)
  assert_eq(theme_space(6), 24.0)
  assert_eq(theme_space(-1), 2.0)
  assert_eq(theme_space(99), 24.0)
  assert_eq(theme_radius(0), 4.0)
  assert_eq(theme_radius(2), 8.0)
  assert_eq(theme_radius(9), 8.0)
  assert_eq(theme_type_size(3), 18.0)
  assert_eq(theme_duration(1), 120.0)
  // 换定制阶后 getter 跟随
  theme_apply({
    ..default_theme(),
    space_scale: [3.0, 5.0, 9.0],
    duration_scale: [100.0],
  })
  assert_eq(theme_space(1), 5.0)
  assert_eq(theme_space(5), 9.0) // 末档夹取
  assert_eq(theme_duration(2), 100.0)
  theme_apply(default_theme())
}

///|
test "from_json：四阶定制，缺省回落基准" {
  let t = match
    from_json(
      "{\"space_scale\": [4.0, 8.0, 12.0], \"duration_scale\": [100, 150]}",
    ) {
    Ok(t) => t
    Err(e) => abort(e)
  }
  assert_eq(t.space_scale, [4.0, 8.0, 12.0])
  assert_eq(t.duration_scale, [100.0, 150.0])
  assert_eq(t.radius_scale, radius_scale_base)
  assert_eq(t.type_scale, type_scale_base)
  // 非法形态报错
  match from_json("{\"space_scale\": [1, \"x\"]}") {
    Ok(_) => abort("非数字应报错")
    Err(e) => assert_true(e.contains("数字数组"))
  }
  match from_json("{\"radius_scale\": []}") {
    Ok(_) => abort("空阶应报错")
    Err(e) => assert_true(e.contains("空数组"))
  }
}
