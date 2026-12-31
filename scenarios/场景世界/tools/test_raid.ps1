# 仅在隔离副本中追加临时地图。与其他使用相同 config.ini 的测试串行执行。
param(
  [string]$QaRoot='D:\Codex\Tests\场景世界\factorio-qa',
  [string]$Factorio='D:\Steam\steamapps\common\Factorio\bin\x64\Factorio.exe'
)
$ErrorActionPreference='Stop'
$n='raidQA'+[guid]::NewGuid().ToString('N')
$dst=New-Item -ItemType Directory -Path "$QaRoot\scenarios\$n"
Get-ChildItem -LiteralPath (Split-Path $PSScriptRoot -Parent) | Copy-Item -Destination $dst -Recurse
$reg=Join-Path $dst 'maps\init.lua'
$registry=Get-Content -LiteralPath $reg -Raw
if ($registry -notmatch 'local list = \{') { throw '未找到地图注册表' }
$registry.Replace('local list = {',@'
local list = {
  {id="raid_disabled",name="关闭突袭验证",desc="临时",order=99998,map_gen_preset="default"},
  {id="raid_fixture",name="突袭验证",desc="临时",order=99999,map_gen_preset="default",
   raid={enabled=true,protection=2,interval=16,warning=4},
   tests={raid_check="raid.check"}},
'@) | Set-Content -LiteralPath $reg -Encoding utf8NoBOM
& $Factorio --test-scenario $n --test-arg raid_check --test-ticks 10000 -c "$QaRoot\config\config.ini" | Out-Null
$log=Get-Content "$QaRoot\factorio-current.log" -Raw
$log -split "\n" | Select-String -Pattern 'raid_check|Test passed|stack traceback|Error|失败|中止'
if ($LASTEXITCODE -ne 0 -or $log -notmatch '\[raid_check\] 全部通过' -or $log -notmatch 'Test passed at tick' -or
    $log -match 'stack traceback|Error|失败|中止') { throw "突袭测试未通过，隔离副本 $dst" }
