# Runs as SYSTEM inside the console session (where the physical monitors are). Sends one "monitor off".
param([int]$Mode = 2)
try {
Add-Type -Namespace RH -Name M -MemberDefinition @"
[DllImport("user32.dll")] public static extern IntPtr GetDesktopWindow();
[DllImport("user32.dll")] public static extern IntPtr DefWindowProc(IntPtr hWnd, uint Msg, IntPtr wParam, IntPtr lParam);
[DllImport("user32.dll")] public static extern bool PostMessage(IntPtr hWnd, uint Msg, IntPtr wParam, IntPtr lParam);
"@
  [RH.M]::PostMessage([IntPtr]0xffff, 0x0112, [IntPtr]0xF170, [IntPtr]$Mode) | Out-Null
  [RH.M]::DefWindowProc([RH.M]::GetDesktopWindow(), 0x0112, [IntPtr]0xF170, [IntPtr]$Mode) | Out-Null
} catch { }
