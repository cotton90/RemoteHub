# RemoteHub "monitor off" task. Runs as SYSTEM (session 0) only when RemoteHub asks for it.
# Sends one "monitor off" to the physical monitors, then exits. It never runs on its own.
$dir = "$env:ProgramData\RemoteHub"
$log = "$dir\monitor-off.log"
function Note($s) { try { Add-Content $log ("{0:MM-dd HH:mm:ss} {1}" -f (Get-Date), $s) } catch { } }
# Keep the log small.
try { if ((Test-Path $log) -and (Get-Item $log).Length -gt 100KB) { Set-Content $log (Get-Content $log -Tail 200) } } catch { }
try {
Add-Type -TypeDefinition @"
using System; using System.Text; using System.Runtime.InteropServices;
public static class RHOff {
  [DllImport("kernel32.dll")] static extern uint WTSGetActiveConsoleSessionId();
  [DllImport("advapi32.dll", SetLastError=true)] static extern bool OpenProcessToken(IntPtr h, uint acc, out IntPtr tok);
  [DllImport("advapi32.dll", SetLastError=true)] static extern bool DuplicateTokenEx(IntPtr tok, uint acc, IntPtr sa, int imp, int type, out IntPtr newTok);
  [DllImport("advapi32.dll", SetLastError=true)] static extern bool SetTokenInformation(IntPtr tok, int cls, ref uint info, int len);
  [DllImport("kernel32.dll")] static extern bool CloseHandle(IntPtr h);
  [StructLayout(LayoutKind.Sequential, CharSet=CharSet.Unicode)] struct STARTUPINFO { public int cb; public string lpReserved; public string lpDesktop; public string lpTitle; public int dwX, dwY, dwXSize, dwYSize, dwXCountChars, dwYCountChars, dwFillAttribute, dwFlags; public short wShowWindow, cbReserved2; public IntPtr lpReserved2, hStdInput, hStdOutput, hStdError; }
  [StructLayout(LayoutKind.Sequential)] struct PROCESS_INFORMATION { public IntPtr hProcess, hThread; public int pid, tid; }
  [DllImport("advapi32.dll", SetLastError=true, CharSet=CharSet.Unicode)] static extern bool CreateProcessAsUser(IntPtr tok, string app, StringBuilder cmd, IntPtr pa, IntPtr ta, bool inherit, uint flags, IntPtr env, string cwd, ref STARTUPINFO si, out PROCESS_INFORMATION pi);
  // Start a hidden process inside the console session (where the physical monitors are) on the given desktop.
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
  # The sign-in / lock screen lives on the winlogon desktop; a signed-in user's screen on the default desktop.
  $a = [RHOff]::Launch($cmd, 'winsta0\winlogon')
  $b = [RHOff]::Launch($cmd, 'winsta0\default')
  Note ("off: winlogon=$a default=$b")
} catch { Note ('error: ' + $_) }
