#Requires -RunAsAdministrator
<#
.SYNOPSIS
  OpenCruise の更新サーバーを Windows サービスとして入れる(もう入っていれば、新しい版に入れ替える)。
.DESCRIPTION
  OpenCruiseUpdateServer.exe と同じフォルダに置いて、管理者の PowerShell で実行する。
    powershell -ExecutionPolicy Bypass -File .\install.ps1
  行うこと: プログラムを Program Files へコピー / サービスの登録(サービス専用のアカウントで動かす) /
           データの置き場所の権限 / ファイアウォール(家の LAN からの 1 つのポートだけ) / 起動
  入れ替えのときも、データ(更新ファイル・設定・登録した車)はそのまま残る。
.PARAMETER ResetPassword
  管理画面のパスワードを忘れたとき用。消して、このパソコンの管理画面で決め直せるようにする。
#>
param(
    [string]$InstallDir = (Join-Path $env:ProgramFiles 'OpenCruise Update Server'),
    [string]$DataDir = (Join-Path $env:ProgramData 'OpenCruiseUpdateServer'),
    [switch]$ResetPassword
)
$ErrorActionPreference = 'Stop'
$service = 'OpenCruiseUpdateServer'
$account = "NT SERVICE\$service"   # Windows が自動で用意する、このサービス専用のアカウント(パスワードは無い)
$source = Join-Path $PSScriptRoot 'OpenCruiseUpdateServer.exe'
$exe = Join-Path $InstallDir 'OpenCruiseUpdateServer.exe'

function Step([string]$text) { Write-Host "- $text" }
function Invoke-Native([string]$what, [scriptblock]$command) {
    $output = & $command 2>&1
    if ($LASTEXITCODE -ne 0) { throw "$what に失敗しました($LASTEXITCODE): $output" }
}

if (-not (Test-Path -LiteralPath $source)) {
    throw "OpenCruiseUpdateServer.exe が install.ps1 と同じフォルダにありません(作り方は README.md)"
}

# ---- 前の版を止める ----
$existing = Get-Service -Name $service -ErrorAction SilentlyContinue
if ($existing -and $existing.Status -ne 'Stopped') {
    Step '動いているサービスを止めます'
    Stop-Service -Name $service
    (Get-Service -Name $service).WaitForStatus('Stopped', [TimeSpan]::FromSeconds(60))
}

# ---- 設定(ポート) ----
New-Item -ItemType Directory -Force -Path $DataDir | Out-Null
$lanPort = 8765
$tunnelPort = 8766
$configFile = Join-Path $DataDir 'config.json'
if (Test-Path -LiteralPath $configFile) {
    $config = Get-Content -LiteralPath $configFile -Raw -Encoding UTF8 | ConvertFrom-Json
    if ($config.lanPort) { $lanPort = [int]$config.lanPort }
    if ($null -ne $config.tunnelPort) { $tunnelPort = [int]$config.tunnelPort }
}
foreach ($port in @($lanPort, $tunnelPort)) {
    if ($port -le 0) { continue }
    $used = Get-NetTCPConnection -State Listen -LocalPort $port -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($used) {
        $name = (Get-Process -Id $used.OwningProcess -ErrorAction SilentlyContinue).ProcessName
        throw "ポート $port はほかのプログラム($name)が使っています。$configFile の lanPort / tunnelPort を空いている番号に変えてください(無ければ { `"lanPort`": 8775, `"tunnelPort`": 8776 } のように作る)"
    }
}

# ---- プログラム ----
Step "プログラムを置きます: $InstallDir"
New-Item -ItemType Directory -Force -Path $InstallDir | Out-Null
if ((Resolve-Path -LiteralPath $PSScriptRoot).Path.TrimEnd('\') -ne (Resolve-Path -LiteralPath $InstallDir).Path.TrimEnd('\')) {
    Copy-Item -LiteralPath $source -Destination $exe -Force
    foreach ($file in 'install.ps1', 'uninstall.ps1', 'README.md') {
        $from = Join-Path $PSScriptRoot $file
        if (Test-Path -LiteralPath $from) { Copy-Item -LiteralPath $from -Destination $InstallDir -Force }
    }
}
Unblock-File -LiteralPath $exe

# ---- サービス ----
$binary = "`"$exe`" --data `"$DataDir`""
if ($existing) {
    Step 'サービスの設定を新しくします'
    $target = Get-CimInstance -ClassName Win32_Service -Filter "Name='$service'"
    $result = Invoke-CimMethod -InputObject $target -MethodName Change -Arguments @{ PathName = $binary }
    if ($result.ReturnValue -ne 0) { throw "サービスの設定を変えられませんでした($($result.ReturnValue))" }
} else {
    Step 'サービスを登録します'
    New-Service -Name $service -BinaryPathName $binary -DisplayName 'OpenCruise 更新サーバー' `
        -Description 'OpenCruise のアプリと OS の更新ファイルを、車へ配ります' -StartupType Automatic | Out-Null
}
Invoke-Native 'サービスのアカウントの設定' { sc.exe config $service obj= $account start= delayed-auto }
Invoke-Native 'サービスが落ちたときの設定' { sc.exe failure $service reset= 86400 actions= restart/5000/restart/30000/restart/60000 }
if (-not [System.Diagnostics.EventLog]::SourceExists($service)) { [System.Diagnostics.EventLog]::CreateEventSource($service, 'Application') }

# ---- データの置き場所: SYSTEM・管理者・このサービスだけ ----
Step "データの置き場所: $DataDir"
Invoke-Native 'データの置き場所の権限の設定' {
    icacls.exe $DataDir /inheritance:r /grant:r '*S-1-5-18:(OI)(CI)F' '*S-1-5-32-544:(OI)(CI)F' "${account}:(OI)(CI)M" /Q
}

# ---- ファイアウォール: 家の LAN(プライベート・ドメイン)から、LAN 用のポートだけ ----
Step "ファイアウォール: TCP $lanPort を、同じ LAN からだけ通します"
Get-NetFirewallRule -Name $service -ErrorAction SilentlyContinue | Remove-NetFirewallRule
New-NetFirewallRule -Name $service -DisplayName 'OpenCruise 更新サーバー(LAN)' -Direction Inbound -Action Allow -Protocol TCP `
    -LocalPort $lanPort -Program $exe -Profile Private, Domain -RemoteAddress LocalSubnet | Out-Null

if ($ResetPassword) {
    Step '管理画面のパスワードを消します'
    Invoke-Native 'パスワードを消す処理' { & $exe --data $DataDir --reset-password }
}

# ---- 起動 ----
Step 'サービスを起動します'
Start-Service -Name $service
$ready = $false
foreach ($i in 1..30) {
    try {
        $null = Invoke-WebRequest -UseBasicParsing -Uri "http://127.0.0.1:$lanPort/index.json" -TimeoutSec 2
        $ready = $true
        break
    } catch { Start-Sleep -Milliseconds 500 }
}
if (-not $ready) { throw "サービスが応答しません。イベント ビューアー(Windows ログ > Application、ソース $service)を見てください" }

$addresses = @(Get-NetIPConfiguration | Where-Object { $_.IPv4DefaultGateway } | ForEach-Object { $_.IPv4Address.IPAddress })
Write-Host ''
Write-Host '入りました。' -ForegroundColor Green
Write-Host "  管理画面(このパソコン)  : http://localhost:$lanPort/admin"
foreach ($address in $addresses) { Write-Host "  家の中のアドレス          : http://${address}:$lanPort (車の設定と、ビルドする PC に入れる)" }
Write-Host "  フォルダに置いて入れる場所: $(Join-Path $DataDir 'inbox')"
if ($tunnelPort -gt 0) { Write-Host "  Cloudflare Tunnel の行き先: http://127.0.0.1:$tunnelPort" }
$public = @(Get-NetConnectionProfile -ErrorAction SilentlyContinue | Where-Object { $_.NetworkCategory -eq 'Public' })
if ($public.Count -gt 0) {
    Write-Warning ("ネットワーク「{0}」が「パブリック」なので、車やほかの PC からつながりません。家の LAN なら「プライベート」に変えてください(README.md の「つながらないとき」)" -f ($public.Name -join '」「'))
}
Write-Host ''
Write-Host 'はじめてのときは、このパソコンで管理画面を開いて、パスワードを決めてください。'
if ([Environment]::UserInteractive) { try { Start-Process "http://localhost:$lanPort/admin" } catch { } }
