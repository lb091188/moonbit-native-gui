# sync 应用:解包 sync.tgz 到 repo -> 删除 delete-list.txt 列出的文件 -> 清理。
# delete-list.txt(mac 侧 scp,UTF8 相对路径)不存在即跳过删除段。
# 解包失败时以 tar 退出码退出,成功清理后退出 0。
tar -xzf C:/natigui/sync.tgz -C C:/natigui/repo
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
if (Test-Path C:/natigui/delete-list.txt) {
  Get-Content -Encoding UTF8 C:/natigui/delete-list.txt | ForEach-Object {
    Remove-Item -LiteralPath ('C:/natigui/repo/' + $_) -Recurse -Force -ErrorAction SilentlyContinue
  }
  Remove-Item C:/natigui/delete-list.txt -ErrorAction SilentlyContinue
}
Remove-Item C:/natigui/sync.tgz -ErrorAction SilentlyContinue
exit 0
