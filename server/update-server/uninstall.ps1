#Requires -RunAsAdministrator
<#
.SYNOPSIS
  OpenCruise の更新サーバーのサービス・ファイアウォールの設定・プログラムを消す。
.DESCRIPTION
  データ(更新ファイル・設定・登録した車)は消さない。場所は最後に表示するので、要らなければ手で消す。
    powershell -ExecutionPolicy Bypass -File .\uninstall.ps1
#>
param(
    [string]$InstallDir = (Join-Path $env:ProgramFiles 'OpenCruise Update Server'),
    [string]$DataDir = (Join-Path $env:ProgramData 'OpenCruiseUpdateServer')
)
$ErrorActionPreference = 'Stop'
$service = 'OpenCruiseUpdateServer'

$existing = Get-Service -Name $service -ErrorAction SilentlyContinue
if ($existing) {
    if ($existing.Status -ne 'Stopped') {
        Stop-Service -Name $service
        (Get-Service -Name $service).WaitForStatus('Stopped', [TimeSpan]::FromSeconds(60))
    }
    $output = sc.exe delete $service
    if ($LASTEXITCODE -ne 0) { throw "サービスを消せませんでした: $output" }
    Write-Host '- サービスを消しました'
}
Get-NetFirewallRule -Name $service -ErrorAction SilentlyContinue | Remove-NetFirewallRule
Write-Host '- ファイアウォールの設定を消しました'

# 自分が置いたファイルだけを消す(フォルダは、空になったときだけ消す)
foreach ($file in 'OpenCruiseUpdateServer.exe', 'README.md', 'install.ps1', 'uninstall.ps1') {
    $path = Join-Path $InstallDir $file
    if (Test-Path -LiteralPath $path) { Remove-Item -LiteralPath $path -Force }
}
if ((Test-Path -LiteralPath $InstallDir) -and -not (Get-ChildItem -LiteralPath $InstallDir -Force)) { Remove-Item -LiteralPath $InstallDir }
Write-Host '- プログラムを消しました'
if (Test-Path -LiteralPath $DataDir) { Write-Host "データは残してあります: $DataDir(要らなければ、このフォルダを消してください)" }
