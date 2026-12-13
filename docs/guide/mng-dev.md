# 起应用与编辑器

`mng run` 起应用与编辑器支持。文法见[单文件组件（.mng）](./sfc)，命令与 `mng.toml` 见 [mng 命令与配置](./mng)。

## mng run 循环

```sh
cd my_app && mng run
```

- `mng run` 读 `mng.toml` `[dev]` 段：按 `build` 命令构建，`run` 留空时从 Artifacts 输出抓可执行路径，前台运行——stdio 直连终端，Ctrl-C 结束，退出码透传。
- `mng run --inspect` 给应用注入 `MNG_INSPECT`，检查器通道随起启用；检查器流程一律用它起应用。
- 改 `.mng` 后手动 `mng gen` 重新生成生成码入库，再 `mng run` 起应用看效果。

## VS Code 扩展（tools/vscode-mng）

装法：`cd tools/vscode-mng && npx @vscode/vsce package` 打 vsix 安装（覆盖加 `--force`），或按其 README。能力：

- **着色**：TextMate（script 段 MoonBit / `<style>` 段样式子集 / 模板标签与插值）+ **语义着色**（LSP `semanticTokens`：类型/变量/参数/函数/方法/命名空间分档；任何开语义高亮的主题都区分；LSP 不在退回纯 TextMate）。
- **补全**：标签 = 内置 `ui-*` 表 + 页内/跨包组件；属性 = 组件参数 + `v-*` / `@事件`；表达式 = props/槽/函数名 + 常用模块前缀；类名 = 本文件 `<style>`。
- **hover**：组件参数表；真实类型 hover 经 source map 正投生成码桥 `moon ide` 取编译器答案，任何一步失败回落静态 hover（体验不退化）。
- **跳转**：页内声明、组件源码文件、`@别名.成员`。
- **诊断**：保存即跑 `mng lsp` didSave → 就地重生成 + `moon check`，类型错误经 source map **回投到模板行列**进 Problems（不再对着生成码读报错）。
- **命令面板**：`MNG: 新建页面`（调 `mng new page` 生成并打开）。
- 生成码文件嵌套显示：`*.gen.mbt` 折进模板条目默认收起（只改视图不改磁盘）。

LSP 降级：插件启动对 `mng --version` 握手 `mng-schema` 位，对不上则补全/诊断降级为空，高亮与 snippets 照用。
