// 主题集回归（「主题集」卡的判据面）：themes/ 目录每套主题 JSON 逐个
// from_json 应全 Ok——文件 schema 与库侧 name 放行对账；观感归真机。

///|
test "themes 目录节日主题 JSON 全部可加载" {
  let dir = "../../themes"
  let entries = match @sys.fsx_list_dir(dir) {
    Ok(xs) => xs
    Err(_) => abort("列举 themes/ 失败——wbtest 的 cwd 应为包目录")
  }
  let mut n = 0
  for name in entries {
    if !name.has_suffix(".json") {
      continue
    }
    n = n + 1
    let src = match @sys.sys_read_text_file(dir + "/" + name) {
      Some(s) => s
      None => abort(name + " 读取失败")
    }
    // name 元数据放行 + 配色字段全量合法
    match @theme.from_json(src) {
      Ok(_) => ()
      Err(e) => abort(name + " schema 不符：" + e)
    }
  }
  assert_true(n >= 4)
}
