# RemoteHub monitor guard. Runs as SYSTEM (session 0), started whenever a Remote Desktop connection begins.
# It only works while a remote session is connected: if something turns the physical monitors back on,
# it switches them off again. It never runs at startup and does nothing when nobody is connected remotely.
# The first "off" after connecting is RemoteHub's job (5 s after the desktop appears); the guard waits for it.
# It also turns the case lighting off when a remote session starts (lights.ps1); signing in at the PC turns it back on.
$dir = "$env:ProgramData\RemoteHub"
$log = "$dir\guard.log"
function Note($s) { try { Add-Content $log ("{0:MM-dd HH:mm:ss} {1}" -f (Get-Date), $s) } catch { } }
# Keep the log small.
try { if ((Test-Path $log) -and (Get-Item $log).Length -gt 100KB) { Set-Content $log (Get-Content $log -Tail 200) } } catch { }
try {
Add-Type -TypeDefinition @"
using System; using System.Text; using System.Runtime.InteropServices;
public static class RHGuard {
  public delegate uint Cb(IntPtr ctx, uint type, IntPtr setting);
  [StructLayout(LayoutKind.Sequential)] public struct P { public Cb Callback; public IntPtr Context; }
  [DllImport("powrprof.dll")] static extern uint PowerSettingRegisterNotification(ref Guid g, uint flags, ref P p, out IntPtr h);
  public static volatile int Display = -1;   // 0 off, 1 on, 2 dimmed
  static Cb keep;
  static uint On(IntPtr ctx, uint type, IntPtr setting) { Display = Marshal.ReadInt32(setting, 20); return 0; }
  public static uint Watch() {
    Guid g = new Guid("6FE69556-704A-47A0-8F24-C28D936FDA47");
    keep = new Cb(On); P p = new P(); p.Callback = keep; IntPtr h;
    return PowerSettingRegisterNotification(ref g, 2, ref p, out h);
  }
  [DllImport("kernel32.dll")] public static extern uint WTSGetActiveConsoleSessionId();
  [DllImport("advapi32.dll", SetLastError=true)] static extern bool OpenProcessToken(IntPtr h, uint acc, out IntPtr tok);
  [DllImport("advapi32.dll", SetLastError=true)] static extern bool DuplicateTokenEx(IntPtr tok, uint acc, IntPtr sa, int imp, int type, out IntPtr newTok);
  [DllImport("advapi32.dll", SetLastError=true)] static extern bool SetTokenInformation(IntPtr tok, int cls, ref uint info, int len);
  [DllImport("kernel32.dll")] static extern bool CloseHandle(IntPtr h);
  [StructLayout(LayoutKind.Sequential, CharSet=CharSet.Unicode)] struct STARTUPINFO { public int cb; public string lpReserved; public string lpDesktop; public string lpTitle; public int dwX, dwY, dwXSize, dwYSize, dwXCountChars, dwYCountChars, dwFillAttribute, dwFlags; public short wShowWindow, cbReserved2; public IntPtr lpReserved2, hStdInput, hStdOutput, hStdError; }
  [StructLayout(LayoutKind.Sequential)] struct PROCESS_INFORMATION { public IntPtr hProcess, hThread; public int pid, tid; }
  [DllImport("advapi32.dll", SetLastError=true, CharSet=CharSet.Unicode)] static extern bool CreateProcessAsUser(IntPtr tok, string app, StringBuilder cmd, IntPtr pa, IntPtr ta, bool inherit, uint flags, IntPtr env, string cwd, ref STARTUPINFO si, out PROCESS_INFORMATION pi);
  // Start a hidden process inside the console session on the given desktop.
  public static string Launch(string cmd, string desktop) {
    IntPtr t, d;
    if (!OpenProcessToken(System.Diagnostics.Process.GetCurrentProcess().Handle, 0xF01FF, out t)) return "OpenProcessToken failed " + Marshal.GetLastWin32Error();
    if (!DuplicateTokenEx(t, 0xF01FF, IntPtr.Zero, 1, 1, out d)) { CloseHandle(t); return "DuplicateTokenEx failed " + Marshal.GetLastWin32Error(); }
    uint sid = WTSGetActiveConsoleSessionId();
    string r;
    if (!SetTokenInformation(d, 12, ref sid, 4)) r = "SetTokenInformation failed " + Marshal.GetLastWin32Error();
    else {
      STARTUPINFO si = new STARTUPINFO(); si.cb = Marshal.SizeOf(typeof(STARTUPINFO)); si.lpDesktop = desktop;
      PROCESS_INFORMATION pi;
      if (!CreateProcessAsUser(d, null, new StringBuilder(cmd), IntPtr.Zero, IntPtr.Zero, false, 0x08000000, IntPtr.Zero, null, ref si, out pi)) r = "CreateProcessAsUser failed " + Marshal.GetLastWin32Error();
      else { CloseHandle(pi.hProcess); CloseHandle(pi.hThread); r = "ok"; }
    }
    CloseHandle(d); CloseHandle(t);
    return r;
  }
}
"@
  $cmd = 'powershell.exe -NoProfile -ExecutionPolicy Bypass -File "' + "$dir\monitor-off.ps1" + '"'
  # While a remote session is connected, the physical monitors show the lock screen (winlogon desktop).
  function Send-Off { [RHGuard]::Launch($cmd, 'winsta0\winlogon') }
  # A connected RDP session shows up in qwinsta as rdp-tcp#N; a disconnected one loses that name.
  function Test-Remote { [bool]((qwinsta 2>$null) -match 'rdp-tcp#') }
  function Set-Lights($state) { try { & powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$dir\lights.ps1" $state | Out-Null } catch { Note ('lights ' + $state + ': ' + $_) } }

  $created = $false
  $mutex = New-Object System.Threading.Mutex($true, 'Global\RemoteHubGuard', [ref]$created)
  if (-not $created) {
    # A guard is already watching. If it is just finishing (quick reconnect), take over from it; otherwise leave.
    $got = $false
    try { $got = $mutex.WaitOne(8000) } catch [System.Threading.AbandonedMutexException] { $got = $true }
    if (-not $got) { exit }
  }
  try {
    [RHGuard]::Watch() | Out-Null
    # The connection may not be listed yet. Nobody connected remotely: nothing to guard.
    for ($i = 0; $i -lt 20 -and -not (Test-Remote); $i++) { Start-Sleep -Seconds 1 }
    if (-not (Test-Remote)) { exit }
    Set-Lights off
    # Leave the first "off" to RemoteHub: wait until the display has gone off once.
    # If that never comes (connected from another device), start guarding after 30 s anyway.
    for ($i = 0; $i -lt 30 -and [RHGuard]::Display -ne 0; $i++) { Start-Sleep -Seconds 1 }
    if (-not (Test-Remote)) { exit }
    Note 'guard: remote session connected, watching the display'
    $sent = 0; $lastSend = [DateTime]::MinValue; $quick = 0; $wait = 3; $tick = 0
    while ($true) {
      # The display state arrives by notification; only the "still connected?" check costs a process, so do it every 3 s.
      if ($tick % 3 -eq 0 -and -not (Test-Remote)) { break }
      $tick++
      if ([RHGuard]::Display -ne 0 -and ((Get-Date) - $lastSend).TotalSeconds -ge $wait) {
        # If the display keeps coming straight back on, slow down instead of fighting it.
        if (((Get-Date) - $lastSend).TotalSeconds -lt 10) { $quick++ } else { $quick = 0 }
        $wait = if ($quick -ge 5) { 60 } else { 3 }
        $r = Send-Off; $sent++; $lastSend = Get-Date
        Note ('display was on, off: ' + $r)
      }
      Start-Sleep -Seconds 1
    }
    Note ("guard: remote session ended, sent off {0} time(s)" -f $sent)
  } finally { $mutex.ReleaseMutex() }
} catch { Note ('error: ' + $_) }
