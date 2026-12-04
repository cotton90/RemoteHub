# 원격 센터(RemoteHub) PC 설정 - 관리자 PowerShell에 붙여넣어 한 번 실행합니다.
& {
$ErrorActionPreference = 'Stop'
$admin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $admin) {
    Write-Host '관리자 권한이 아닙니다. 시작 버튼 우클릭 > 터미널(관리자)로 다시 열어서 붙여넣어 주세요.' -ForegroundColor Red
    return
}
$key = '__PUBLIC_KEY__'

# 1) Windows 내장 OpenSSH 서버 켜기
$cap = Get-WindowsCapability -Online -Name 'OpenSSH.Server*'
if ($cap.State -ne 'Installed') { Add-WindowsCapability -Online -Name $cap.Name | Out-Null }
Set-Service -Name sshd -StartupType Automatic
Start-Service sshd

# 2) 이 Mac의 키만 허용하고 비밀번호 로그인은 끔
$files = @("$env:ProgramData\ssh\administrators_authorized_keys", "$env:USERPROFILE\.ssh\authorized_keys")
foreach ($f in $files) {
    New-Item -ItemType Directory -Force -Path (Split-Path $f) | Out-Null
    $lines = @(); if (Test-Path $f) { $lines = @(Get-Content $f) }
    if ($lines -notcontains $key) { Set-Content -Path $f -Value ($lines + $key) -Encoding ascii }
}
icacls $files[0] /inheritance:r /grant '*S-1-5-32-544:F' /grant '*S-1-5-18:F' | Out-Null
$cfg = "$env:ProgramData\ssh\sshd_config"
$t = @(Get-Content $cfg) | Where-Object { $_ -notmatch '^\s*#?\s*PasswordAuthentication\s' }
Set-Content -Path $cfg -Value (@('PasswordAuthentication no') + $t) -Encoding ascii
Restart-Service sshd

# 3) 방화벽: Tailscale 주소에서만 SSH 허용
Get-NetFirewallRule -Name 'OpenSSH-Server-In-TCP' -ErrorAction SilentlyContinue | Remove-NetFirewallRule
Get-NetFirewallRule -Name 'RemoteHub-SSH' -ErrorAction SilentlyContinue | Remove-NetFirewallRule
New-NetFirewallRule -Name 'RemoteHub-SSH' -DisplayName 'RemoteHub SSH (Tailscale only)' -Direction Inbound -Protocol TCP -LocalPort 22 -RemoteAddress 100.64.0.0/10 -Action Allow -Profile Any | Out-Null

# 3-2) 원격 데스크톱도 Tailscale 주소에서만 허용 (Windows 기본 규칙은 모든 주소에 열려 있다)
Get-NetFirewallRule -Name 'RemoteHub-RDP*' -ErrorAction SilentlyContinue | Remove-NetFirewallRule
$tailscale = @('100.64.0.0/10', 'fd7a:115c:a1e0::/48')
New-NetFirewallRule -Name 'RemoteHub-RDP-TCP' -DisplayName 'RemoteHub Remote Desktop TCP (Tailscale only)' -Direction Inbound -Protocol TCP -LocalPort 3389 -RemoteAddress $tailscale -Action Allow -Profile Any | Out-Null
New-NetFirewallRule -Name 'RemoteHub-RDP-UDP' -DisplayName 'RemoteHub Remote Desktop UDP (Tailscale only)' -Direction Inbound -Protocol UDP -LocalPort 3389 -RemoteAddress $tailscale -Action Allow -Profile Any | Out-Null
Disable-NetFirewallRule -Name 'RemoteDesktop-UserMode-In-TCP','RemoteDesktop-UserMode-In-UDP','RemoteDesktop-Shadow-In-TCP' -ErrorAction SilentlyContinue

# 4) 모니터 끄기 작업과 모니터 지킴이
#    - 모니터 끄기 작업: 원격 센터가 필요할 때(켜진 직후, 원격 접속 직후, "모니터 끄기" 버튼) 실행해서 PC 모니터를 한 번 끈다.
#    - 모니터 지킴이: 원격 접속 중에만 돈다. 무언가가 PC 모니터를 다시 켜면 다시 끈다.
#      원격 접속이 시작되면 본체 불빛도 끈다(lights.ps1).
#    PC가 켜질 때 저절로 모니터를 끄는 일은 없다.
$dir = "$env:ProgramData\RemoteHub"
New-Item -ItemType Directory -Force -Path $dir | Out-Null
# 예전 버전이 남긴 작업과 파일 정리, 돌고 있는 예전 지킴이 끝내기
'RemoteHubConsoleOff','RemoteHubSessionOff' | ForEach-Object { Unregister-ScheduledTask -TaskName $_ -Confirm:$false -ErrorAction SilentlyContinue }
Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" | Where-Object { $_.CommandLine -match 'guard\.ps1' } | ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
'c-off.ps1','console-launch.ps1','console-watch.ps1','session-watch.ps1','console.log' | ForEach-Object { Remove-Item "$dir\$_" -ErrorAction SilentlyContinue }
@'
__MONITOR_OFF_PS1__
'@ | Set-Content -Path "$dir\monitor-off.ps1" -Encoding ascii
@'
__MONITOR_OFF_RUN_PS1__
'@ | Set-Content -Path "$dir\monitor-off-run.ps1" -Encoding ascii
@'
__GUARD_PS1__
'@ | Set-Content -Path "$dir\guard.ps1" -Encoding ascii
@'
__LIGHTS_PS1__
'@ | Set-Content -Path "$dir\lights.ps1" -Encoding ascii
$principal = New-ScheduledTaskPrincipal -UserId 'SYSTEM' -RunLevel Highest
# 모니터 끄기 작업: 자동으로 실행되는 조건(트리거)은 없다. 원격 센터가 실행할 때만 돈다.
$action = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument "-NoProfile -ExecutionPolicy Bypass -File `"$dir\monitor-off-run.ps1`""
$settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit (New-TimeSpan -Minutes 2) -MultipleInstances Parallel
Register-ScheduledTask -TaskName 'RemoteHubMonitorOff' -Action $action -Principal $principal -Settings $settings -Force | Out-Null
# 모니터 지킴이: 원격 접속이 시작될 때마다 실행된다. (부팅할 때는 실행되지 않는다)
$cls = Get-CimClass -ClassName MSFT_TaskSessionStateChangeTrigger -Namespace Root/Microsoft/Windows/TaskScheduler
$onRemote = New-CimInstance -CimClass $cls -Property @{StateChange = 3} -ClientOnly
$guardAction = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument "-NoProfile -ExecutionPolicy Bypass -File `"$dir\guard.ps1`""
$guardSettings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit ([TimeSpan]::Zero) -MultipleInstances Parallel
Register-ScheduledTask -TaskName 'RemoteHubGuard' -Action $guardAction -Trigger $onRemote -Principal $principal -Settings $guardSettings -Force | Out-Null
# Signing in over Remote Desktop for the first time after a start is a sign-in, not a "remote connect" to an
# existing session, so the trigger above can miss it. At every sign-in: if a remote session is connected and
# no guard is watching yet, start the guard. (Signing in at the PC itself does nothing.)
$check = "Start-Sleep -Seconds 3; if ((qwinsta 2>`$null) -match 'rdp-tcp#') { if (-not (Get-CimInstance Win32_Process -Filter `"Name='powershell.exe'`" | Where-Object { `$_.CommandLine -match 'guard\.ps1' })) { Start-ScheduledTask -TaskName 'RemoteHubGuard' } }"
$logonAction = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument ("-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -Command `"" + $check + "`"")
Register-ScheduledTask -TaskName 'RemoteHubGuardLogon' -Action $logonAction -Trigger (New-ScheduledTaskTrigger -AtLogOn) -Principal $principal -Settings (New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries) -Force | Out-Null
# 본체 불빛: 원격 센터로 켜거나, 원격 접속하거나, 화면을 잠그면 꺼지고, PC 앞에서 직접 로그인하거나 잠금을 풀면 다시 켜진다.
# 로그인·잠금·잠금 해제 때마다 lights.ps1이 "지금" 상태를 보고 맞춘다 (일이 겹쳐도 마지막 상태가 맞게 남는다).
'RemoteHubLightsOn','RemoteHubLightsOff' | ForEach-Object { Unregister-ScheduledTask -TaskName $_ -Confirm:$false -ErrorAction SilentlyContinue }
$lightsAction = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument "-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$dir\lights.ps1`" settle"
$onLock = New-CimInstance -CimClass $cls -Property @{StateChange = 7} -ClientOnly
$onUnlock = New-CimInstance -CimClass $cls -Property @{StateChange = 8} -ClientOnly
$lightsSettings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit (New-TimeSpan -Minutes 2) -MultipleInstances Parallel
Register-ScheduledTask -TaskName 'RemoteHubLights' -Action $lightsAction -Trigger @((New-ScheduledTaskTrigger -AtLogOn), $onLock, $onUnlock) -Principal $principal -Settings $lightsSettings -Force | Out-Null

# 5) 잠금 화면에서는 5초 뒤 모니터 끄기 (원격 접속이 없을 때도 잠금 화면이 켜져 있지 않게)
powercfg /setacvalueindex SCHEME_CURRENT 7516b95f-f776-4464-8c53-06167f40cc99 8ec4b3a5-6868-48c2-be75-4f3044be88a7 5
powercfg /setdcvalueindex SCHEME_CURRENT 7516b95f-f776-4464-8c53-06167f40cc99 8ec4b3a5-6868-48c2-be75-4f3044be88a7 5

# 6) 원격으로 켜진 뒤 2분 지나면 다시 절전되는 규칙 끄기 (작업을 돌려 놓고 연결을 끊어도 계속 켜져 있음)
powercfg /setacvalueindex SCHEME_CURRENT 238c9fa8-0aad-41ed-83f4-97be242c8f20 7bc4a2f9-d8fc-4469-b07b-33eb785aaca0 0
powercfg /setdcvalueindex SCHEME_CURRENT 238c9fa8-0aad-41ed-83f4-97be242c8f20 7bc4a2f9-d8fc-4469-b07b-33eb785aaca0 0
powercfg /setactive SCHEME_CURRENT

# 7) 화면이 꺼져도 본체는 잠들지 않는 방식으로 전환 (재부팅해야 적용됨)
reg add 'HKLM\SYSTEM\CurrentControlSet\Control\Power' /v PlatformAoAcOverride /t REG_DWORD /d 0 /f | Out-Null

# 8) Tailscale을 Windows 로그인 없이도 켜 두기 (재부팅 직후에도 원격 접속 가능)
$ts = "$env:ProgramFiles\Tailscale\tailscale.exe"
if (Test-Path $ts) { & $ts set --unattended=true }

Write-Host ''
Write-Host '적용하려면 PC를 한 번 재부팅하세요.' -ForegroundColor Yellow
Write-Host "완료. 원격 센터의 '사용자 이름' 칸에 넣을 값: $env:USERNAME" -ForegroundColor Green
}

