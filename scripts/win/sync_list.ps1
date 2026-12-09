# sync 列清单:仓库全部文件,相对正斜杠路径,UTF8 stdout。
# 由 local_ci.sh scp 到 win10 后 powershell -File 执行——命令行形态的 $_ 会被
# sshd 外层 powershell 双引号展开成空,文件形态零转义。
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
Get-ChildItem -LiteralPath C:/natigui/repo -Recurse -File |
  ForEach-Object { $_.FullName.Replace('\','/').Replace('C:/natigui/repo/','') }
