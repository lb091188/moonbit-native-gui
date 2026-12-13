// build / init / new 子命令与运行命令推导。
// dev watch 编排（HOT/COLD 热更）已随 native 热更移除——起应用走 `mng run`。

///|
/// 逐级建目录（已存在视为成功）。
fn mkdir_p(dir : String) -> Bool {
  let parts = collect_array_dev(
    dir.split("/").filter(fn(x) { x.length() > 0 }).map(fn(x) { x.to_owned() }),
  )
  let mut cur = if dir.has_prefix("/") { "/" } else { "" }
  for p in parts {
    if cur == "/" {
      cur = "/" + p
    } else if cur.length() == 0 {
      cur = p
    } else {
      cur = cur + "/" + p
    }
    let isdir = @fs.is_dir(cur) catch { _ => false }
    if !isdir {
      @fs.create_dir(cur) catch {
        _ => return false
      }
    }
  }
  true
}

///|
/// 反斜杠归一成正斜杠：Windows 原生路径进「只按 `/` 切、拼」的落点前先过这里。
fn slash_of(p : String) -> String {
  let out = StringBuilder()
  for c in chars_of(p) {
    out.write_char(if c == '\\' { '/' } else { c })
  }
  out.to_string()
}

///|
/// 路径 → 相对项目根的包路径（不在根下则退回其目录名）。
/// 分隔符认 `/` 与 `\`：Windows 的 conf_dir 与模板路径天然反斜杠，
/// 只认 `/` 时整条绝对路径会被当包名塞进 map 落点（中间冒号写不出）；
/// 返回统一正斜杠——map 落点要过 mkdir_p（按 `/` 切），反斜杠段切不开。
fn rel_under(root : String, p : String) -> String {
  let rn = slash_of(root)
  let pn = slash_of(p)
  if pn.has_prefix(rn + "/") {
    slash_of(p[root.length() + 1:].to_owned())
  } else {
    slash_of(basename(p))
  }
}

///|
/// dev 的 source map 落点：`.mng/map/<模板相对包路径>/<stem>.gen.mbt.map`。
fn dev_map_path(mng_root : String, conf_dir : String, f : String) -> String {
  let rel = rel_under(conf_dir, parent_dir_of(f))
  mng_root + "/map/" + rel + "/" + stem_of_file(f) + ".gen.mbt.map"
}

///|
/// 写 dev source map（父目录不存在先建；失败只提示，不影响编译主流程）。
fn write_dev_map(mappath : String, map : String, gen_name : String) -> Bool {
  if !mkdir_p(parent_dir_of(mappath)) {
    return false
  }
  spit(mappath, map + "gen " + gen_name + "\n")
}

///|
fn collect_array_dev(it : Iter[String]) -> Array[String] {
  let out : Array[String] = []
  for x in it {
    out.push(x)
  }
  out
}

///|
fn split_cmd(cmd : String) -> (String, Array[String])? {
  let xs = collect_array_dev(cmd.split(" ").map(fn(x) { x.trim().to_owned() }))
  let rest : Array[String] = []
  if xs.length() == 0 {
    return None
  }
  let mut k = 1
  while k < xs.length() {
    rest.push(xs[k])
    k += 1
  }
  Some((xs[0], rest))
}

///|
/// 生成码落点：默认与模板同包；`--out-dir` 给了就强行指过去（调试用）。
fn gen_path(out_dir : String, f : String) -> String {
  let stem = stem_of_file(f)
  if out_dir.length() > 0 {
    out_dir + "/" + stem + ".gen.mbt"
  } else {
    parent_dir_of(f) + "/" + stem + ".gen.mbt"
  }
}

///|
/// 临时日志目录按平台取：Windows 认 TEMP/TMP（`/tmp` 在 Windows CRT 是
/// 「当前盘根下的 tmp」、多半不存在），POSIX 认 TMPDIR（/tmp 兜底）。
fn dev_tmp_dir() -> String {
  match @env.get_env_var("TMPDIR") {
    Some(d) if d != "" => return d
    _ => ()
  }
  match @env.get_env_var("TEMP") {
    Some(d) if d != "" => return d
    _ => ()
  }
  match @env.get_env_var("TMP") {
    Some(d) if d != "" => d
    _ => "/tmp"
  }
}

///|
/// 跑一次 build 并从输出里抓可执行路径（`Artifacts:` 段里属于本模块的那一行）。
/// 只在 `run` 未配置时用；输出由 spawn_wait 原生重定向收进日志——**不走
/// shell**：`sh -c` / `cmd /c` 都要把整条命令串进一个引号参数，Windows 实测
/// cmd 会把引号里的参数吃坏（真机复现：moon 收不到 `.`，clap 报 `[PATH]...`
/// 缺值退出 2）；`mng.toml` 的 build 按单条命令约定写，split_cmd 直拆即用。
fn derive_run(
  build_cmd : String,
  module_name : String,
) -> Result[String, String] {
  let log = dev_tmp_dir() + "/mng-dev-build.log"
  let (bfile, bargs) = match split_cmd(build_cmd) {
    Some((f, a)) => (f, a)
    None => return Err("build 命令为空——请在 mng.toml 配 build")
  }
  match @proc.spawn_wait(bfile, bargs, log, 600000) {
    Err(e) => return Err("build 跑不起来（" + e + "）——请显式配置 run")
    Ok(code) =>
      if code != 0 {
        // 构建失败：把日志尾巴打出来
        match slurp(log) {
          Some(t) => eprintln(t)
          None => ()
        }
        return Err("build 失败（退出码 " + code.to_string() + "）")
      }
  }
  let text = match slurp(log) {
    Some(t) => t
    None => return Err("读不到 build 日志 " + log)
  }
  match artifact_of_log(text, module_name) {
    Some(p) => Ok(p)
    None =>
      Err(
        "build 输出里没抓到本模块的可执行路径——在 mng.toml 补 run",
      )
  }
}

///|
/// 绝对路径判据：POSIX 以 `/` 起头，Windows 认 `C:\…` / `C:/…` 与 UNC `\\…`
/// （moon 的 Artifacts 行在 Windows 上给盘符路径，只认 `/` 会把整段抓空）。
fn is_abs_path(p : String) -> Bool {
  let cs = p.to_array()
  let n = cs.length()
  if n == 0 {
    return false
  }
  if cs[0] == '/' {
    return true
  }
  let is_letter = (cs[0] >= 'a' && cs[0] <= 'z') ||
    (cs[0] >= 'A' && cs[0] <= 'Z')
  if n >= 3 && is_letter && cs[1] == ':' && (cs[2] == '\\' || cs[2] == '/') {
    return true
  }
  n >= 2 && cs[0] == '\\' && cs[1] == '\\'
}

///|
/// `moon build` 的 `Artifacts:` 段 → **属于本模块**的可执行绝对路径。
/// 行形如 `  <包路径>  native  /abs/path`：包路径等于模块名（模块根包）优先，
/// 其次取模块下的子包（如 `cmd/main`）；别家模块的行一律不认（裸 `moon build`
/// 会构建整个 workspace，取「最后一条」会抓错应用）。
fn artifact_of_log(text : String, module_name : String) -> String? {
  if module_name.length() == 0 {
    return None
  }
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
    let xs = collect_array_dev(
      t.split(" ").filter(fn(x) { x.length() > 0 }).map(fn(x) { x.to_owned() }),
    )
    if xs.length() < 2 {
      continue
    }
    let pkg = xs[0]
    let cand = xs[xs.length() - 1]
    if !is_abs_path(cand) {
      continue
    }
    let exists = @fs.is_file(cand) catch { _ => false }
    if !exists {
      continue
    }
    if pkg == module_name {
      exact = cand
      break
    }
    if prefix.length() == 0 && pkg.has_prefix(module_name + "/") {
      prefix = cand
    }
  }
  if exact.length() > 0 {
    Some(exact)
  } else if prefix.length() > 0 {
    Some(prefix)
  } else {
    None
  }
}

///|
/// 项目级生产构建：按 mng.toml（或默认推导）扫全工程 .mng，逐个产生产形态
/// 生成码写回模板同包 `<stem>.gen.mbt`，source map 落 `.mng/map/`。
/// 与 dev 形态共用同一条生成码路径，会互相覆盖——提交前选一种并保持一致。
fn build_project_at(root : String) -> Int32 {
  let conf = match load_dev_conf("", "", "", root) {
    Ok(c) => c
    Err(e) => {
      eprintln(e)
      return 2
    }
  }
  // appmeta 单源(mng.toml [package]):没配打包跳过,失败只提示不挡 build
  match sync_appmeta(conf.dir) {
    Err(e) => eprintln(tmsg("appmeta：" + e, "appmeta: " + e))
    Ok(_) => ()
  }
  let files = scan_templates(conf.templates)
  if files.length() == 0 {
    eprintln(
      tmsg(
        "没扫到 .mng（templates = " + conf.templates.join(", ") + "）",
        "No .mng found (templates = " + conf.templates.join(", ") + ")",
      ),
    )
    return 2
  }
  match collision_msg(files) {
    Some(m) => {
      eprintln(m)
      return 2
    }
    None => ()
  }
  let mng_root = conf.dir + "/.mng"
  if !mkdir_p(mng_root + "/map") {
    eprintln(
      tmsg(
        "建不出目录：" + mng_root + "/map",
        "Cannot create directory: " + mng_root + "/map",
      ),
    )
    return 1
  }
  let mut ok = true
  for f in files {
    let src = match slurp(f) {
      Some(s) => s
      None => {
        eprintln(tmsg("读不到：" + f, "Cannot read: " + f))
        ok = false
        continue
      }
    }
    match mng_compile(src, f) {
      Err(e) => {
        eprintln(tmsg(f + " 编译失败：", f + " compile failed:"))
        eprintln(e)
        ok = false
      }
      Ok(r) => {
        let gp = gen_path("", f)
        if !spit(gp, r.code) {
          eprintln(
            tmsg(
              "写不出生成码：" + gp,
              "Cannot write generated code: " + gp,
            ),
          )
          ok = false
          continue
        }
        let mappath = dev_map_path(mng_root, conf.dir, f)
        if !write_dev_map(mappath, r.map, basename(gp)) {
          eprintln(
            tmsg(
              "写不出 source map：" + mappath,
              "Cannot write source map: " + mappath,
            ),
          )
        }
        println("OK " + gp)
      }
    }
  }
  if !ok {
    return 1
  }
  println(
    tmsg(
      "BUILD " +
      files.length().to_string() +
      " 个模板 → 生产形态生成码",
      "BUILD " +
      files.length().to_string() +
      " templates -> production generated code",
    ),
  )
  0
}

///|
fn cmd_build_project() -> Int32 {
  let cwd = match @env.current_dir() {
    Some(d) => d
    None => "."
  }
  build_project_at(cwd)
}

///|
/// init 子命令：在模块根写 mng.toml 样板（已有则不动）。
fn cmd_init(_args : Array[String]) -> Int32 {
  let cwd = match @env.current_dir() {
    Some(d) => d
    None => "."
  }
  let (root, _kind) = match find_project_root(cwd) {
    Some(x) => x
    None => {
      println(
        tmsg(
          "找不到 moon.mod / moon.work——在模块里跑", "moon.mod / moon.work not found — run inside a module",
        ),
      )
      return 1
    }
  }
  let path = root + "/mng.toml"
  match fs_read(path) {
    Some(_) => {
      println(
        tmsg(
          "已存在：" + path + "（未覆盖）",
          "Already exists: " + path + " (left untouched)",
        ),
      )
      return 0
    }
    None => ()
  }
  if !spit(path, mng_toml_template()) {
    println(tmsg("写不出：" + path, "Cannot write: " + path))
    return 1
  }
  println("OK " + path)
  0
}

///|
/// new 子命令：`new <工程名>` / `new app <工程名>` 生成可跑工程脚手架；
/// `new page <路径>` 生成单页 .mng 样板（可带包内路径，如 pages/about）。
fn cmd_new(args : Array[String]) -> Int32 {
  if args.length() == 1 {
    return scaffold_new_app(args[0])
  }
  if args.length() == 2 {
    if args[0] == "app" {
      return scaffold_new_app(args[1])
    }
    if args[0] == "page" {
      return new_page(args[1])
    }
    if args[0] == "--app" {
      println(
        tmsg(
          "new 的 --app 已改版：`mng new <工程名>` 即建工程（或显式 `mng new app <工程名>`）",
          "new --app has been renamed: `mng new <name>` creates a project (or explicit `mng new app <name>`)",
        ),
      )
      return 2
    }
  }
  println(
    tmsg(
      "new 用法：`mng new <工程名>` 建工程；`mng new page <页路径>` 出单页样板",
      "new usage: `mng new <name>` creates a project; `mng new page <path>` creates a single-page sample",
    ),
  )
  2
}

///|
/// 工程脚手架入口：在当前目录下建 `<名字>/` 工程。
fn scaffold_new_app(raw_name : String) -> Int32 {
  let cwd = match @env.current_dir() {
    Some(d) => d
    None => "."
  }
  scaffold_app_at(cwd, raw_name)
}

