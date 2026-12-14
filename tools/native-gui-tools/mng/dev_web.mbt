// mng dev web：web 交付端的 dev 循环——浏览器里看界面与调样式。
//
// 链路（与 web 交付产物同一构建链，「Dev 与 release 同环境」红线）：
//   模板编译（mng gen 同链）→ web 入口包生成（.mng/webgen/，import webshell 与
//   页面包）→ moon build --target js → 产物组装 .mng/web/（宿主 html + main.js +
//   version.txt）→ 内嵌 http 服务（async @http.Server，端口自动挑）→ 开系统默认
//   浏览器 → watch 循环。
//
// 热更双通道（设计文档第六节第 5 条）：
//   - 模板结构 / 源码变了（生成码有非 define_class 行变化）→ 重编 js → bump
//     build rev → 浏览器整页刷新；
//   - 只有 <style> 段变了（生成码只有 define_class 行变化）→ mngkit 直拼 CSS
//     → hot.json → bump hot rev → 页面走覆盖层原位 patch，不重编不刷页、
//     输入框内容与滚动位不丢。

///|
/// dev web 的 usage。
fn usage_dev_web() -> Unit {
  println(
    tmsg(
      "用法：\{inv_prefix[0]} dev web [<某个 .mng>] [--port <端口>] [--no-open] [--poll-ms 300]",
      "Usage: \{inv_prefix[0]} dev web [<one .mng>] [--port <port>] [--no-open] [--poll-ms 300]",
    ),
  )
  println(
    tmsg(
      "  浏览器里看界面与调样式：改 .mng 保存自动生效；只改 <style> 段免编译热替换（不刷页不丢输入）",
      "  Preview & tweak styles in the browser: .mng edits apply on save; <style>-only edits hot-swap without reload",
    ),
  )
}

///|
/// dev web 的会话句柄（watch 循环与 server 共享）。
priv struct WebSession {
  dir : String
  web_dir : String
  mut port : Int32
  mut build_rev : Int32
  mut hot_rev : Int32
  mut hot_json : String
  /// js 产物绝对路径（build_web_pipeline 抓到后写入，组装拷贝用）
  mut js_path : String
}

///|
/// cmd_dev_web 主入口（async：http server 与 watch 循环并发）。
async fn cmd_dev_web(args : Array[String]) -> Int32 {
  let mut filter = ""
  let mut poll_override : Int32? = None
  let mut no_open = false
  let mut port_override : Int32 = 0
  let mut k = 0
  while k < args.length() {
    let a = args[k]
    if a == "--no-open" {
      no_open = true
      k += 1
    } else if a == "--port" && k + 1 < args.length() {
      match parse_int(args[k + 1]) {
        Some(n) => {
          port_override = n
          k += 2
        }
        None => {
          eprintln(tmsg("--port 需要整数", "--port needs an integer"))
          return 2
        }
      }
    } else if a == "--poll-ms" && k + 1 < args.length() {
      match parse_int(args[k + 1]) {
        Some(n) => {
          poll_override = Some(n)
          k += 2
        }
        None => {
          eprintln(tmsg("--poll-ms 需要整数", "--poll-ms needs an integer"))
          return 2
        }
      }
    } else if a.has_prefix("--") {
      eprintln(tmsg("未知参数：" + a, "Unknown argument: " + a))
      usage_dev_web()
      return 2
    } else {
      filter = a
      k += 1
    }
  }
  let cwd = match @env.current_dir() {
    Some(d) => d
    None => "."
  }
  let conf = match load_dev_conf("", "", "", poll_override, cwd) {
    Ok(c) => c
    Err(e) => {
      eprintln(e)
      return 2
    }
  }
  let files = if filter.length() > 0 {
    filter_files(filter)
  } else {
    scan_templates(conf.templates)
  }
  if files.length() == 0 {
    eprintln(tmsg("没扫到 .mng（templates = " + conf.templates.join(", ") + "）", "No .mng found"))
    return 2
  }
  // 首轮：编模板 → 生成码（与 mng dev 同款）
  let mut ok = true
  let codes : Map[String, String] = Map([])
  for f in files {
    match compile_template_to(f) {
      Ok(code) => {
        codes.set(f, code)
      }
      Err(e) => {
        eprintln(f + " 编译失败：")
        eprintln(e)
        ok = false
      }
    }
  }
  if !ok {
    return 1
  }
  // 入口包生成 + js 构建 + 组装
  let mod_name = module_name_at(conf.dir)
  let session : WebSession = {
    dir: conf.dir,
    web_dir: conf.dir + "/.mng/web",
    port: port_override,
    build_rev: 1,
    hot_rev: 0,
    hot_json: "{}",
    js_path: "",
  }
  match build_web_pipeline(session, conf, files, codes, mod_name) {
    Err(e) => {
      eprintln(e)
      return 1
    }
    Ok(js_path) =>
      eprintln("[DEV-WEB] js 产物 " + js_path)
  }
  write_web_assets(session, conf.app_id)
  // http 服务（端口 0 = 自动挑）
  let server = @http.Server(@socket.Addr::parse("127.0.0.1:\{session.port}"))
  let port = server.addr.port()
  session.port = port
  eprintln(
    "[DEV-WEB] http://127.0.0.1:\{port}  （\{session.web_dir}）",
  )
  // 开浏览器
  if !no_open {
    open_browser("http://127.0.0.1:\{port}")
  }
  // watch 循环 + server 并发：server 后台协程，watch 占主协程（async fn 直接
  // 调用即挂起点，MoonBit 无 await 关键字——形态照 async 库 examples）
  @async.with_task_group(root => {
    root.spawn_bg(() =>
      server.run_forever() <| (request, _body, conn) => {
        serve_web(session, request, conn)
      }
    )
    watch_web(session, conf, files, codes, mod_name)
  })
  0
}

///|
/// 编一个模板 → 生成码文本（不落盘；落盘走 write_gen）。
fn compile_template_to(f : String) -> Result[String, String] {
  match slurp(f) {
    Some(src) =>
      match mng_compile(src, f) {
        Ok(r) => Ok(r.code)
        Err(e) => Err(e)
      }
    None => Err("读不到：" + f)
  }
}

///|
/// 生成码落盘 + source map（与 cmd_dev 同款口径；dev 端生成码入库）。
fn write_gen_for(f : String, code : String) -> Unit {
  let gp = gen_path("", f)
  if !spit(gp, code) {
    eprintln("写不出生成码：" + gp)
  }
}

///|
/// web 入口包生成 + moon build --target js → 产物路径。
fn build_web_pipeline(
  session : WebSession,
  conf : DevConf,
  files : Array[String],
  codes : Map[String, String],
  mod_name : String,
) -> Result[String, String] {
  let gen_dir = session.dir + "/webgen"
  if !mkdir_p(gen_dir) {
    return Err("建不出目录：" + gen_dir)
  }
  // 页面包推导：模板相对 conf.dir 的目录 = 生成码所在包
  let imports : Array[String] = []
  let calls : Array[String] = []
  let used_alias : Map[String, Bool] = Map([])
  for f in files {
    match codes.get(f) {
      Some(code) => write_gen_for(f, code)
      None => ()
    }
    let pkg_dir = rel_under(conf.dir, parent_dir_of(f))
    let stem = stem_of_file(f)
    // 包路径 = 模板所在目录（相对模块根）；根目录的包 = 模块根包
    let pkg_alias = alias_of("p_" + stem_of_file(pkg_dir + "_" + stem), used_alias)
    let import_path = if pkg_dir == "." {
      mod_name
    } else {
      mod_name + "/" + pkg_dir
    }
    imports.push("\"" + import_path + "\" @" + pkg_alias)
    calls.push("@\{pkg_alias}.\{stem}()")
  }
  // moon.pkg（入口包：webshell + 页面包集合）
  let pkg = StringBuilder()
  pkg.write_string("// web 入口包（mng dev web 生成，勿手改；生成于 webgen/）：\n")
  pkg.write_string("// 挂页面节点 + dev 热更轮询；正式构建（mng build web）同链生成、不带轮询。\n")
  pkg.write_string("import {\n  \"NoahLiu/native-gui/web/webshell\" @webshell,\n")
  for imp in imports {
    pkg.write_string("  " + imp + ",\n")
  }
  pkg.write_string("}\n\npkgtype(kind: \"executable\")\n\nsupported_targets = \"js\"\n")
  let _ = spit(gen_dir + "/moon.pkg", pkg.to_string())
  // main.mbt
  let main_src = StringBuilder()
  main_src.write_string("// GENERATED by mng dev web。DO NOT EDIT。\n")
  main_src.write_string("fn main {\n")
  main_src.write_string("  let ok = @webshell.mount_page([\n")
  for call in calls {
    main_src.write_string("    " + call + ",\n")
  }
  main_src.write_string("  ], title=\"" + conf.app_id + "\")\n")
  main_src.write_string("  if !ok {\n    println(\"WEB-MOUNT-FAIL\")\n  }\n")
  main_src.write_string("  // dev 热更轮询（正式构建的入口不带这一行）\n")
  main_src.write_string("  @webshell.dev_hot_watch()\n")
  main_src.write_string("}\n")
  let _ = spit(gen_dir + "/main.mbt", main_src.to_string())
  // moon build --target js（先杀旧实例不适用——浏览器无进程；直接构建）
  let log = dev_tmp_dir() + "/mng-dev-web-build.log"
  let code = match @proc.run_wait("moon", ["build", gen_dir, "--target", "js"], 600000) {
    Err(e) => return Err("moon build 起不来（" + e + "）")
    Ok(c) => c
  }
  if code != 0 {
    match slurp(log) {
      Some(t) => eprintln(t)
      None => ()
    }
    return Err("moon build --target js 失败（退出码 \{code}）——日志 " + log)
  }
  // Artifacts 抓 js 产物（run_wait 不产日志——单独跑一次带日志的构建太浪费，
  // 直接按 moon 产物路径约定推导：_build/js/debug/build/<gen_dir>/<pkg>/webgen.js）
  // ——这里用 artifact 探测：读 moon build 的 stdout 不经过 proc.run_wait，
  // 改走 spawn_wait 抓输出。
  let (bfile, bargs) = ("moon", ["build", gen_dir, "--target", "js"])
  match @proc.spawn_wait(bfile, bargs, log, 600000) {
    Err(e) => return Err("moon build 起不来（" + e + "）")
    Ok(c) =>
      if c != 0 {
        match slurp(log) {
          Some(t) => eprintln(t)
          None => ()
        }
        return Err("moon build --target js 失败（退出码 \{c}）")
      }
  }
  let text = match slurp(log) {
    Some(t) => t
    None => ""
  }
  match artifact_js_of_log(text, mod_name) {
    Some(p) => {
      session.js_path = p
      Ok(p)
    }
    None => {
      // 兜底：按 moon 产物路径约定推导（_build/js/debug/build/<模块>/webgen/webgen.js）
      let guess = session.dir + "/_build/js/debug/build/" + mod_name + "/webgen/webgen.js"
      let exists = @fs.is_file(guess) catch {
        _ => false
      }
      if exists {
        session.js_path = guess
        Ok(guess)
      } else {
        Err("构建输出里没抓到 js 产物路径（推导 " + guess + " 也不存在）")
      }
    }
  }
}

///|
/// 别名去重（同 stem 不同包场景）。
fn alias_of(base : String, used : Map[String, Bool]) -> String {
  let mut name = base
  let mut i = 2
  while used.contains(name) {
    name = base + "_" + i.to_string()
    i += 1
  }
  used.set(name, true)
  name
}

///|
/// Artifacts 段 → js 产物路径（`  <pkg>  js  <abs path>`）。
fn artifact_js_of_log(text : String, mod_name : String) -> String? {
  let mut artifacts = false
  let mut exact = ""
  let mut prefix = ""
  for raw in text.split("\n") {
    let line = raw.to_owned()
    let t = line.trim_end().to_owned()
    if t.trim().to_owned() == "Artifacts:" {
      artifacts = true
      continue
    }
    if !artifacts {
      continue
    }
    if t.length() == 0 || !line.has_prefix("  ") {
      artifacts = false
      continue
    }
    let xs : Array[String] = []
    for x in t.split(" ") {
      if x.length() > 0 {
        xs.push(x.to_owned())
      }
    }
    if xs.length() < 3 {
      continue
    }
    let pkg = xs[0]
    let target = xs[1]
    let cand = xs[xs.length() - 1]
    if target != "js" || !is_abs_path(cand) {
      continue
    }
    if pkg.has_suffix("webgen") || pkg.has_prefix(mod_name) {
      if pkg == mod_name || pkg.has_suffix("webgen") {
        if exact == "" || pkg.has_suffix("webgen") {
          exact = cand
        }
      } else if prefix == "" {
        prefix = cand
      }
    }
  }
  if exact != "" {
    Some(exact)
  } else if prefix != "" {
    Some(prefix)
  } else {
    None
  }
}

///|
/// 组装 .mng/web/：宿主 html（规范形态 + 破缓存参数）+ main.js + version.txt。
fn write_web_assets(session : WebSession, app_id : String) -> Unit {
  if !mkdir_p(session.web_dir) {
    eprintln("建不出目录：" + session.web_dir)
    return
  }
  let js_src = session.js_path
  let js_bytes = slurp(js_src)
  match js_bytes {
    Some(t) => {
      let _ = spit(session.web_dir + "/main.js", t)
    }
    None => eprintln("读不到 js 产物：" + js_src)
  }
  let html = "<!doctype html>\n<html lang=\"zh-CN\">\n  <head>\n    <meta charset=\"utf-8\" />\n    <meta name=\"viewport\" content=\"width=device-width, initial-scale=1\" />\n    <title>\{app_id}</title>\n  </head>\n  <body>\n    <div id=\"natigui-root\"></div>\n    <script defer src=\"main.js?v=\{session.build_rev}\"></script>\n  </body>\n</html>\n"
  let _ = spit(session.web_dir + "/index.html", html)
  let _ = spit(session.web_dir + "/version.txt", "build \{session.build_rev}\nhot \{session.hot_rev}\n")
  let _ = spit(session.web_dir + "/hot.json", session.hot_json)
}

///|
/// http 服务：静态四件 + 热更端点（路径白名单，不开放目录列举）。
async fn serve_web(
  session : WebSession,
  request : @http.Request,
  conn : @http.ServerConnection,
) -> Unit {
  let path = request.path
  let hit = if path == "/" || path == "/index.html" || path.has_prefix("/index.html?") {
    Some(("text/html", session.web_dir + "/index.html"))
  } else if path == "/main.js" || path.has_prefix("/main.js?") {
    Some(("text/javascript", session.web_dir + "/main.js"))
  } else if path == "/version.txt" || path.has_prefix("/version.txt?") {
    Some(("text/plain", session.web_dir + "/version.txt"))
  } else if path == "/hot.json" || path.has_prefix("/hot.json?") {
    Some(("application/json", session.web_dir + "/hot.json"))
  } else {
    None
  }
  match hit {
    Some((mime, file)) =>
      match slurp(file) {
        Some(t) => {
          conn.send_response(200, "OK", extra_headers={
            "Content-Type": mime,
            "Cache-Control": "no-store",
          })
          conn.write_string(t)
          conn.end_response()
        }
        None => {
          conn.send_response(404, "NotFound", extra_headers={ "Content-Type": "text/plain" })
          conn.write_string("missing: " + file)
          conn.end_response()
        }
      }
    None => {
      conn.send_response(404, "NotFound", extra_headers={ "Content-Type": "text/plain" })
      conn.write_string("not found")
      conn.end_response()
    }
  }
}

///|
/// watch 循环（async）：模板与源文件 diff → hot / build 双通道。
async fn watch_web(
  session : WebSession,
  conf : DevConf,
  files0 : Array[String],
  codes0 : Map[String, String],
  mod_name : String,
) -> Unit {
  let poll = conf.poll_ms
  let files = files0
  let codes = codes0
  // 源文件基线（排除 .mng 目录——webgen / web 产物在里面，监听会自激）
  let src_seen : Map[String, String] = Map([])
  for p in scan_source_files_web(conf.dir) {
    match slurp(p) {
      Some(t) => src_seen.set(p, t)
      None => ()
    }
  }
  ignore(src_seen)
  while true {
    @async.Timer(poll).wait()
    // —— 模板重扫 + 内容 diff ——
    let rescanned = scan_templates(conf.templates)
    let mut structural = false
    let mut style_changed = false
    for f in rescanned {
      let old_code = codes.get_or_default(f, "")
      match compile_template_to(f) {
        Ok(new_code) => {
          if new_code != old_code {
            // 生成码行级 diff：只有 define_class 行变 = 纯 style 段变
            let only_class = only_define_class_lines_changed(old_code, new_code)
            if only_class {
              style_changed = true
            } else {
              structural = true
            }
            codes.set(f, new_code)
          }
        }
        Err(_) => ()
      }
    }
    // —— 源文件 diff ——
    for p in scan_source_files_web(conf.dir) {
      match slurp(p) {
        Some(t) =>
          if src_seen.get_or_default(p, "") != t {
            structural = true
            src_seen.set(p, t)
          }
        None => ()
      }
    }
    ignore(files)
    if structural {
      // build 通道：重建 js + 生成码 + 组装 + bump build rev
      session.build_rev += 1
      for f in rescanned {
        match compile_template_to(f) {
          Ok(code) => {
            write_gen_for(f, code)
            codes.set(f, code)
          }
          Err(_) => ()
        }
      }
      match build_web_pipeline(session, conf, rescanned, codes, mod_name) {
        Ok(_) => {
          write_web_assets(session, conf.app_id)
          eprintln("[DEV-WEB] \{session.build_rev} 重建完成，浏览器自动刷新")
        }
        Err(e) => {
          eprintln("[DEV-WEB] 构建失败，页面不动：" + e)
          session.build_rev -= 1
        }
      }
    } else if style_changed {
      // hot 通道：style 段直拼 CSS → hot.json → bump hot rev（不重编）
      session.hot_rev += 1
      session.hot_json = hot_css_of(rescanned)
      let _ = spit(session.web_dir + "/hot.json", session.hot_json)
      let _ = spit(
        session.web_dir + "/version.txt",
        "build \{session.build_rev}\nhot \{session.hot_rev}\n",
      )
      eprintln("[DEV-WEB] \{session.hot_rev} 样式热替换（不刷页）")
    }
  }
}

///|
/// 生成码行级 diff：仅 define_class 行不同 = 纯 style 段变化。
fn only_define_class_lines_changed(old_code : String, new_code : String) -> Bool {
  let old_other : Map[String, Bool] = Map([])
  for line in old_code.split("\n") {
    let t = line.trim().to_owned()
    if t.length() > 0 && !t.has_prefix("@style.define_class") {
      old_other.set(t, true)
    }
  }
  let new_other : Map[String, Bool] = Map([])
  for line in new_code.split("\n") {
    let t = line.trim().to_owned()
    if t.length() > 0 && !t.has_prefix("@style.define_class") {
      new_other.set(t, true)
    }
  }
  if old_other.length() != new_other.length() {
    return false
  }
  for k, _ in old_other {
    if !new_other.contains(k) {
      return false
    }
  }
  // 至少要有 define_class 行的差异，否则是别的变化
  old_code != new_code
}

///|
/// style 段 → hot.json 文本（类名 → CSS 声明串；基档规则，状态桶后续批）。
fn hot_css_of(files : Array[String]) -> String {
  let map : Map[String, String] = Map([])
  for f in files {
    match slurp(f) {
      Some(src) =>
        for r in @mngkit.style_rules_of(src) {
          if r.state != "" {
            continue
          }
          let css = StringBuilder()
          for (prop, expr) in r.props {
            let v = @mngkit.style_expr_to_css(prop, expr)
            if v != "" {
              css.write_string(css_prop_name(prop))
              css.write_string(":")
              css.write_string(v)
              css.write_string(";")
            }
          }
          if css.to_string() != "" {
            map.set(r.cls, css.to_string())
          }
        }
      None => ()
    }
  }
  let out = StringBuilder()
  out.write_string("{")
  let mut first = true
  for k, v in map {
    if !first {
      out.write_string(",")
    }
    first = false
    out.write_string("\"")
    out.write_string(json_escape_text(k))
    out.write_string("\":\"")
    out.write_string(json_escape_text(v))
    out.write_string("\"")
  }
  out.write_string("}")
  out.to_string()
}

///|
/// JSON 字符串转义（类名与 CSS 声明串进 hot.json 用；CSS 值可能带引号）。
fn json_escape_text(s : String) -> String {
  let out = StringBuilder()
  for ch in s {
    if ch == '"' {
      out.write_string("\\\"")
    } else if ch == '\\' {
      out.write_string("\\\\")
    } else if ch == '\n' {
      out.write_string("\\n")
    } else if ch == '\r' {
      out.write_string("\\r")
    } else if ch == '\t' {
      out.write_string("\\t")
    } else {
      out.write_char(ch)
    }
  }
  out.to_string()
}

///|
/// mngkit 属性名（snake）→ CSS 属性名（kebab）。
fn css_prop_name(prop : String) -> String {
  let out = StringBuilder()
  for ch in prop {
    if ch >= 'A' && ch <= 'Z' {
      out.write_char('-')
      out.write_char((ch.to_int() + 32).unsafe_to_char())
    } else if ch == '_' {
      out.write_char('-')
    } else {
      out.write_char(ch)
    }
  }
  out.to_string()
}

///|
/// dev web 的源文件扫描（与 dev 同款但排除 .mng 目录——入口包与产物在里面）。
fn scan_source_files_web(root : String) -> Array[String] {
  let out : Array[String] = []
  scan_source_dir_web(root, out)
  out.sort()
  out
}

///|
fn scan_source_dir_web(dir : String, out : Array[String]) -> Unit {
  let entries = fs_ls(dir)
  entries.sort()
  for name in entries {
    if name == "_build" ||
      name == ".mooncakes" ||
      name == "node_modules" ||
      name == "target" ||
      name == ".git" ||
      name == ".mng" ||
      name == "webgen" {
      continue
    }
    if name.has_prefix(".") {
      continue
    }
    let p = dir + "/" + name
    let isdir = @fs.is_dir(p) catch { _ => false }
    if isdir {
      scan_source_dir_web(p, out)
      continue
    }
    if (name.has_suffix(".mbt") && !name.has_suffix(".gen.mbt")) ||
      name == "moon.pkg" ||
      name == "moon.pkg.json" ||
      name == "moon.mod" ||
      name == "moon.work" {
      out.push(p)
    }
  }
}

///|
/// 系统默认浏览器开页面。
fn open_browser(url : String) -> Unit {
  // mac open / linux xdg-open / win cmd start；失败静默（用户自己开也行）
  match @proc.run_wait("open", [url], 10000) {
    Ok(_) => return
    Err(_) => ()
  }
  match @proc.run_wait("xdg-open", [url], 10000) {
    Ok(_) => return
    Err(_) => ()
  }
  let _ = @proc.run_wait("cmd", ["/c", "start", url], 10000)
}
