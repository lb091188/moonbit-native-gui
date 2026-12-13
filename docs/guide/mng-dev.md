# 起应用与编辑器

`mng dev` 日常开发循环与编辑器支持。文法见[单文件组件（.mng）](./sfc)，命令与 `mng.toml` 见 [mng 命令与配置](./mng)。

## mng dev 循环

```sh
cd my_app && mng dev
```

- `mng dev` 读 `mng.toml` `[dev]` 段：首轮全量编译后起应用，自动注入检查器环境 `MNG_INSPECT`；随后监控模板与工程源文件——`.mng` 的内容改动、新增、删除，以及 `.mbt` 非 `.gen.mbt`、`moon.pkg`、`moon.mod`、`moon.work`——一拍内的改动合并，全量重新构建并重启应用；轮询间隔由 `poll-ms` 配置。
- 没有 `.mng` 的纯 MoonBit 工程同样可用：dev 起应用后只盯工程源文件，改动照常自动重启——单文件组件是可选的 watch 面，不是 dev 的前置条件。
- **没有热更**：每次改动都是全量重新生成 + 进程重启；不重启原位生效的热更只在未来的 web 交付端，桌面侧没有。
- `mng run` 是一次性前台运行：构建后起应用、stdio 直连终端、Ctrl-C 结束、退出码透传；`--inspect` 旗标显式注入检查器环境。
- 生成码入库纪律不变：`.mng` 改动的生成码由 `mng dev` / `mng gen` / `mng build` 重新生成入库，CI 比新鲜度。

## VS Code 扩展（tools/vscode-mng）

装法：`cd tools/vscode-mng && npx @vscode/vsce package` 打 vsix 安装（覆盖加 `--force`），或按其 README。能力：

- **着色**：TextMate（script 段 MoonBit / `<style>` 段样式子集 / 模板标签与插值）+ **语义着色**（LSP `semanticTokens`：类型/变量/参数/函数/方法/命名空间分档；任何开语义高亮的主题都区分；LSP 不在退回纯 TextMate）。
- **补全**：标签 = 内置 `ui-*` 表 + 页内/跨包组件；属性 = 组件参数 + `v-*` / `@事件`；表达式 = props/槽/函数名 + 常用模块前缀；类名 = 本文件 `<style>`。
- **hover**：组件参数表；真实类型 hover 经 source map 正投生成码桥 `moon ide` 取编译器答案，任何一步失败回落静态 hover（体验不退化）。
- **跳转**：页内声明、组件源码文件、`@别名.成员`。
- **诊断**：保存即跑 `mng lsp` didSave → 就地重生成 + `moon check`，类型错误经 source map **回投到模板行列**进 Problems（不再对着生成码读报错）。
- **命令面板**：`MNG: 新建页面`——调 `mng new page` 生成并打开；`MNG: dev — 起应用并自动重启`——集成终端对工程根执行 `mng dev`。
- 生成码文件嵌套显示：`*.gen.mbt` 折进模板条目默认收起（只改视图不改磁盘）。

LSP 降级：插件启动对 `mng --version` 握手 `mng-schema` 位，对不上则补全/诊断降级为空，高亮与 snippets 照用。
