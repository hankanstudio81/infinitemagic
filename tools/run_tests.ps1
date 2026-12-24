# 모든 헤드리스 테스트를 순서대로 실행하고 요약한다.
# 사용: 프로젝트 루트에서  powershell -ExecutionPolicy Bypass -File tools\run_tests.ps1
$godot = "C:\dev\Godot_v4.7-stable_win64.exe\Godot_v4.7-stable_win64_console.exe"
$root = Split-Path -Parent $PSScriptRoot
$suites = @(
    "res://scenes/tests/spell_compiler_test.tscn",
    "res://scenes/tests/combo_scenario_test.tscn",
    "res://scenes/tests/progression_test.tscn",
    "res://scenes/tests/run_flow_test.tscn",
    "res://scenes/tests/arena_smoke_test.tscn"
)
& $godot --headless --path $root --import *> $null
$failed = 0
foreach ($s in $suites) {
    Write-Host "`n==== $s" -ForegroundColor Cyan
    & $godot --headless --path $root $s 2>&1 | Where-Object { $_ -match "PASS|FAIL|RESULT|SCRIPT ERROR|---|\[" } | ForEach-Object { Write-Host $_ }
    if ($LASTEXITCODE -ne 0) { $failed += 1; Write-Host "  -> exit $LASTEXITCODE" -ForegroundColor Red }
}
if ($failed -eq 0) { Write-Host "`nALL SUITES PASSED" -ForegroundColor Green } else { Write-Host "`n$failed SUITE(S) FAILED" -ForegroundColor Red }
exit $failed
