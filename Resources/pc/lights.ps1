# Switch OMEN case lights off for remote use, or return them to their own effect.
# settle follows the current session state; RAM and GPU lighting are separate.
param([string]$Mode)
$code = 1; $label = 'lights'; $message = ''
try {
  if ($args.Count -ne 0 -or $Mode -notin @('off', 'on', 'settle')) { throw 'usage: lights.ps1 off|on|settle' }
  $Mode = $Mode.ToLowerInvariant(); $label = "lights $Mode"
  Add-Type -ErrorAction Stop -TypeDefinition @"
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Runtime.InteropServices;
using System.Security.AccessControl;
using System.Security.Principal;
using System.Text;
using System.Threading;
using Microsoft.Win32.SafeHandles;

public static class RHLights {
  const int Feature = 2, Success = 0x00110000;
  const ushort Page = 0x59;
  public sealed class Result {
    public int Ok;
    public string Mode;
    public readonly List<string> Errors = new List<string>();
  }
  [DllImport("hid.dll")] static extern void HidD_GetHidGuid(out Guid guid);
  [DllImport("hid.dll")][return: MarshalAs(UnmanagedType.U1)] static extern bool HidD_GetAttributes(SafeFileHandle h, ref Attributes attributes);
  [DllImport("hid.dll")][return: MarshalAs(UnmanagedType.U1)] static extern bool HidD_GetPreparsedData(SafeFileHandle h, out IntPtr data);
  [DllImport("hid.dll")][return: MarshalAs(UnmanagedType.U1)] static extern bool HidD_FreePreparsedData(IntPtr data);
  [DllImport("hid.dll")] static extern int HidP_GetCaps(IntPtr data, out Caps caps);
  [DllImport("hid.dll")] static extern int HidP_GetValueCaps(int type, [Out] ValueCaps[] values, ref ushort count, IntPtr data);
  [DllImport("hid.dll")] static extern int HidP_InitializeReportForID(int type, byte id, IntPtr data, [Out] byte[] report, uint length);
  [DllImport("hid.dll")] static extern int HidP_SetUsageValue(int type, ushort page, ushort collection, ushort usage, uint value, IntPtr data, [In, Out] byte[] report, uint length);
  [DllImport("hid.dll")] static extern int HidP_GetUsageValue(int type, ushort page, ushort collection, ushort usage, out uint value, IntPtr data, [In] byte[] report, uint length);
  [DllImport("hid.dll", SetLastError=true)][return: MarshalAs(UnmanagedType.U1)] static extern bool HidD_SetFeature(SafeFileHandle h, [In] byte[] report, uint length);
  [DllImport("hid.dll", SetLastError=true)][return: MarshalAs(UnmanagedType.U1)] static extern bool HidD_GetFeature(SafeFileHandle h, [In, Out] byte[] report, uint length);
  [DllImport("setupapi.dll", CharSet=CharSet.Unicode, ExactSpelling=true, SetLastError=true)] static extern IntPtr SetupDiGetClassDevsW(ref Guid guid, IntPtr enumerator, IntPtr parent, uint flags);
  [DllImport("setupapi.dll", SetLastError=true)] static extern bool SetupDiEnumDeviceInterfaces(IntPtr set, IntPtr device, ref Guid guid, uint index, ref InterfaceData data);
  [DllImport("setupapi.dll", CharSet=CharSet.Unicode, ExactSpelling=true, SetLastError=true)] static extern bool SetupDiGetDeviceInterfaceDetailW(IntPtr set, ref InterfaceData data, IntPtr detail, uint size, out uint required, IntPtr device);
  [DllImport("setupapi.dll", SetLastError=true)] static extern bool SetupDiDestroyDeviceInfoList(IntPtr set);
  [DllImport("kernel32.dll", CharSet=CharSet.Unicode, ExactSpelling=true, SetLastError=true)] static extern SafeFileHandle CreateFileW(string path, uint access, uint share, IntPtr security, uint disposition, uint flags, IntPtr template);
  [DllImport("kernel32.dll")] static extern uint WTSGetActiveConsoleSessionId();
  [DllImport("wtsapi32.dll", CharSet=CharSet.Unicode, ExactSpelling=true, SetLastError=true)] static extern bool WTSEnumerateSessionsW(IntPtr server, uint reserved, uint version, out IntPtr sessions, out uint count);
  [DllImport("wtsapi32.dll", CharSet=CharSet.Unicode, ExactSpelling=true, SetLastError=true)] static extern bool WTSQuerySessionInformationW(IntPtr server, uint session, int infoClass, out IntPtr buffer, out uint bytes);
  [DllImport("wtsapi32.dll")] static extern void WTSFreeMemory(IntPtr buffer);

  [StructLayout(LayoutKind.Sequential)] struct SessionInfo { public uint Id; public IntPtr Name; public int State; }
  [StructLayout(LayoutKind.Sequential)] struct Attributes { public uint Size; public ushort Vendor, Product, Version; }
  [StructLayout(LayoutKind.Sequential)] struct InterfaceData { public uint Size; public Guid ClassGuid; public uint Flags; public IntPtr Reserved; }
  [StructLayout(LayoutKind.Sequential)] struct Caps {
    public ushort Usage, UsagePage, InputLength, OutputLength, FeatureLength;
    [MarshalAs(UnmanagedType.ByValArray, SizeConst=17)] public ushort[] Reserved;
    public ushort LinkCount, InputButtons, InputValues, InputIndices, OutputButtons, OutputValues, OutputIndices, FeatureButtons, FeatureValues, FeatureIndices;
  }
  [StructLayout(LayoutKind.Sequential)] struct ValueCaps {
    public ushort UsagePage; public byte ReportID, IsAlias;
    public ushort BitField, LinkCollection, LinkUsage, LinkUsagePage;
    public byte IsRange, IsStringRange, IsDesignatorRange, IsAbsolute, HasNull, Reserved;
    public ushort BitSize, ReportCount;
    [MarshalAs(UnmanagedType.ByValArray, SizeConst=5)] public ushort[] Reserved2;
    public uint UnitsExp, Units; public int LogicalMin, LogicalMax, PhysicalMin, PhysicalMax;
    // For a non-range cap, UsageMin is Usage and UsageMax is reserved.
    public ushort UsageMin, UsageMax, StringMin, StringMax, DesignatorMin, DesignatorMax, DataMin, DataMax;
  }
  static Exception Win32(string step) {
    return new InvalidOperationException(step + " failed (Win32 " + Marshal.GetLastWin32Error() + ")");
  }
  static void Check(int status, string step) {
    if (status != Success) throw new InvalidOperationException(step + " failed (HID 0x" + ((uint)status).ToString("X8") + ")");
  }
  static List<string> Paths(Result result) {
    var paths = new List<string>(); Guid guid; HidD_GetHidGuid(out guid);
    IntPtr set = SetupDiGetClassDevsW(ref guid, IntPtr.Zero, IntPtr.Zero, 0x12);
    if (set == IntPtr.Zero || set == new IntPtr(-1)) throw Win32("enumerate devices");
    try {
      for (uint i = 0; ; i++) {
        var data = new InterfaceData(); data.Size = (uint)Marshal.SizeOf(typeof(InterfaceData));
        if (!SetupDiEnumDeviceInterfaces(set, IntPtr.Zero, ref guid, i, ref data)) {
          if (Marshal.GetLastWin32Error() == 259) break;
          throw Win32("enumerate interface " + i);
        }
        uint required;
        bool sized = SetupDiGetDeviceInterfaceDetailW(set, ref data, IntPtr.Zero, 0, out required, IntPtr.Zero);
        if (sized || Marshal.GetLastWin32Error() != 122) throw Win32("size interface " + i);
        if (required < 8 || required > Int32.MaxValue) throw new InvalidOperationException("invalid interface size");
        IntPtr buffer = Marshal.AllocHGlobal((int)required);
        try {
          // Unicode cbSize is 8 on x64 and 6 on x86; DevicePath still starts at byte 4.
          Marshal.WriteInt32(buffer, IntPtr.Size == 8 ? 8 : 6);
          if (!SetupDiGetDeviceInterfaceDetailW(set, ref data, buffer, required, out required, IntPtr.Zero)) throw Win32("read interface " + i);
          string path = Marshal.PtrToStringUni(IntPtr.Add(buffer, 4));
          // This is only a prefilter; device attributes and top-level usage gate every write.
          if (path != null && path.IndexOf("vid_0416&pid_5020", StringComparison.OrdinalIgnoreCase) >= 0) paths.Add(path);
        } finally { Marshal.FreeHGlobal(buffer); }
      }
    } finally {
      if (!SetupDiDestroyDeviceInfoList(set)) result.Errors.Add("device list cleanup failed");
    }
    return paths;
  }
  static ValueCaps Find(ValueCaps[] values, ushort link, ushort usage) {
    ValueCaps? found = null;
    foreach (var value in values) {
      bool contains = value.IsRange != 0 ? value.UsageMin <= usage && usage <= value.UsageMax : value.UsageMin == usage;
      if (value.UsagePage != Page || value.LinkUsagePage != Page || value.LinkUsage != link || !contains) continue;
      if (found.HasValue && (found.Value.ReportID != value.ReportID || found.Value.LinkCollection != value.LinkCollection))
        throw new InvalidOperationException("ambiguous usage 0x" + usage.ToString("X2"));
      found = value;
    }
    if (!found.HasValue) throw new InvalidOperationException("missing usage 0x" + usage.ToString("X2") + " in collection 0x" + link.ToString("X2"));
    return found.Value;
  }
  static byte[] Report(IntPtr data, ushort length, byte id) {
    var report = new byte[length];
    Check(HidP_InitializeReportForID(Feature, id, data, report, (uint)report.Length), "initialize report " + id);
    return report;
  }
  static void Put(IntPtr data, ValueCaps[] values, byte[] report, ushort link, ushort usage, uint value) {
    var field = Find(values, link, usage);
    if (field.ReportID != report[0]) throw new InvalidOperationException("inconsistent report for usage 0x" + usage.ToString("X2"));
    Check(HidP_SetUsageValue(Feature, Page, field.LinkCollection, usage, value, data, report, (uint)report.Length), "set usage 0x" + usage.ToString("X2"));
  }
  static void Write(SafeFileHandle handle, byte[] report, string step) {
    if (!HidD_SetFeature(handle, report, (uint)report.Length)) throw Win32(step);
  }
  static void Apply(SafeFileHandle handle, IntPtr data, Caps caps, ValueCaps[] values, bool dark) {
    var control = Report(data, caps.FeatureLength, Find(values, 0x70, 0x71).ReportID);
    Put(data, values, control, 0x70, 0x71, dark ? 0u : 1u);
    byte[] range = null;
    if (dark) {
      var countField = Find(values, 0x02, 0x03);
      var attributes = Report(data, caps.FeatureLength, countField.ReportID);
      if (!HidD_GetFeature(handle, attributes, (uint)attributes.Length)) throw Win32("read lamp count");
      uint count;
      Check(HidP_GetUsageValue(Feature, Page, countField.LinkCollection, 0x03, out count, data, attributes, (uint)attributes.Length), "decode lamp count");
      if (count == 0 || count > UInt16.MaxValue) throw new InvalidOperationException("invalid lamp count " + count);
      // Validate the whole dark report before disabling the device's own effect.
      range = Report(data, caps.FeatureLength, Find(values, 0x60, 0x61).ReportID);
      Put(data, values, range, 0x60, 0x55, 1);
      Put(data, values, range, 0x60, 0x61, 0);
      Put(data, values, range, 0x60, 0x62, count - 1);
      foreach (ushort usage in new ushort[] { 0x51, 0x52, 0x53, 0x54 }) Put(data, values, range, 0x60, usage, 0);
    }
    Write(handle, control, "set autonomous mode");
    if (!dark) return;
    try { Write(handle, range, "set dark range"); }
    catch (Exception error) {
      // A failed dark update must not silently strand the device in manual mode.
      try { Put(data, values, control, 0x70, 0x71, 1); Write(handle, control, "restore autonomous mode"); }
      catch (Exception restore) { throw new InvalidOperationException(error.Message + "; " + restore.Message); }
      throw new InvalidOperationException(error.Message + "; autonomous mode restored");
    }
  }
  // A null mode checks presence without changing LEDs, even on a headless PC.
  static Result Set(bool? dark) {
    if (Marshal.SizeOf(typeof(Caps)) != 64 || Marshal.SizeOf(typeof(ValueCaps)) != 72 || Marshal.SizeOf(typeof(Attributes)) != 12)
      throw new InvalidOperationException("unexpected HID structure layout");
    var result = new Result(); int index = 0;
    foreach (string path in Paths(result)) {
      string tag = "zone " + (++index); int mi = path.IndexOf("mi_", StringComparison.OrdinalIgnoreCase);
      if (mi >= 0 && mi + 5 <= path.Length) tag += " (" + path.Substring(mi, 5) + ")";
      IntPtr data = IntPtr.Zero; bool changed = false; int errorsBefore = result.Errors.Count;
      try {
        using (var info = CreateFileW(path, 0, 3, IntPtr.Zero, 3, 0, IntPtr.Zero)) {
          if (info.IsInvalid) throw Win32("open device metadata");
          var attributes = new Attributes(); attributes.Size = (uint)Marshal.SizeOf(typeof(Attributes));
          if (!HidD_GetAttributes(info, ref attributes)) throw new InvalidOperationException("read device attributes failed");
          if (attributes.Vendor != 0x0416 || attributes.Product != 0x5020) continue;
          if (!HidD_GetPreparsedData(info, out data)) throw new InvalidOperationException("read preparsed data failed");
          Caps caps; Check(HidP_GetCaps(data, out caps), "read capabilities");
          if (caps.UsagePage != Page || caps.Usage != 0x01) continue;
          if (caps.FeatureLength < 2 || caps.FeatureValues == 0) throw new InvalidOperationException("missing feature reports");
          if (dark.HasValue) {
            ushort count = caps.FeatureValues; var values = new ValueCaps[count];
            Check(HidP_GetValueCaps(Feature, values, ref count, data), "read feature capabilities");
            Array.Resize(ref values, count);
            using (var handle = CreateFileW(path, 0xC0000000, 3, IntPtr.Zero, 3, 0, IntPtr.Zero)) {
              if (handle.IsInvalid) throw Win32("open lights");
              Apply(handle, data, caps, values, dark.Value);
            }
          }
          changed = true;
        }
      } catch (Exception error) { result.Errors.Add(tag + ": " + error.Message); }
      finally {
        if (data != IntPtr.Zero && !HidD_FreePreparsedData(data)) result.Errors.Add(tag + ": preparsed-data cleanup failed");
      }
      if (changed && result.Errors.Count == errorsBefore) result.Ok++;
    }
    return result;
  }
  static Mutex OpenGate() {
    const string name = "Global\\RemoteHubLights";
    var security = new MutexSecurity();
    security.SetAccessRuleProtection(true, false);
    foreach (var sid in new[] { WellKnownSidType.LocalSystemSid, WellKnownSidType.BuiltinAdministratorsSid })
      security.AddAccessRule(new MutexAccessRule(new SecurityIdentifier(sid, null), MutexRights.FullControl, AccessControlType.Allow));
    bool created;
    try { return new Mutex(false, name, out created, security); }
    catch (UnauthorizedAccessException) {
      // An existing gate may permit waiting/releasing without granting full control.
      return Mutex.OpenExisting(name, MutexRights.Synchronize | MutexRights.Modify);
    }
  }
  static List<SessionInfo> Sessions() {
    IntPtr buffer = IntPtr.Zero;
    try {
      uint count;
      if (!WTSEnumerateSessionsW(IntPtr.Zero, 0, 1, out buffer, out count)) throw Win32("enumerate sessions");
      if (count > 0 && buffer == IntPtr.Zero) throw new InvalidOperationException("missing session data");
      var sessions = new List<SessionInfo>(); int size = Marshal.SizeOf(typeof(SessionInfo));
      for (uint i = 0; i < count; i++)
        sessions.Add((SessionInfo)Marshal.PtrToStructure(IntPtr.Add(buffer, checked((int)i * size)), typeof(SessionInfo)));
      return sessions;
    } finally { if (buffer != IntPtr.Zero) WTSFreeMemory(buffer); }
  }
  static ushort Protocol(uint session) {
    IntPtr buffer = IntPtr.Zero;
    try {
      uint bytes;
      if (!WTSQuerySessionInformationW(IntPtr.Zero, session, 16, out buffer, out bytes)) throw Win32("read session protocol");
      if (buffer == IntPtr.Zero || bytes < 2) throw new InvalidOperationException("missing session protocol");
      return (ushort)Marshal.ReadInt16(buffer);
    } finally { if (buffer != IntPtr.Zero) WTSFreeMemory(buffer); }
  }
  static string User(uint session) {
    IntPtr buffer = IntPtr.Zero;
    try {
      uint bytes;
      if (!WTSQuerySessionInformationW(IntPtr.Zero, session, 5, out buffer, out bytes)) throw Win32("read console user");
      if (buffer == IntPtr.Zero || bytes < 2) throw new InvalidOperationException("missing console user data");
      return Marshal.PtrToStringUni(buffer);
    } finally { if (buffer != IntPtr.Zero) WTSFreeMemory(buffer); }
  }
  static bool Locked(uint console) {
    var processes = Process.GetProcessesByName("LogonUI");
    try {
      foreach (var process in processes) if ((uint)process.SessionId == console) return true;
      return false;
    } finally { foreach (var process in processes) process.Dispose(); }
  }
  sealed class Reading {
    public string Mode, Key;
    public Reading(string mode, string key) { Mode = mode; Key = key; }
  }
  static Reading ReadSession() {
    var sessions = Sessions(); var remote = new List<uint>(); string uncertain = null;
    foreach (var session in sessions) {
      // Active, Connected and Shadow have a client; ConnectQuery is still in transition.
      if (session.State < 0 || session.State > 3) continue;
      try {
        ushort protocol = Protocol(session.Id);
        if (protocol == 2) {
          if (session.State == 2) uncertain = "RDP connection is changing";
          else remote.Add(session.Id);
        } else if (protocol != 0) uncertain = "unknown session protocol";
      } catch (Exception error) { uncertain = error.Message; }
    }
    if (remote.Count > 0) {
      remote.Sort();
      return new Reading("off", "rdp:" + String.Join(",", remote));
    }
    if (uncertain != null) throw new InvalidOperationException(uncertain);
    uint console = WTSGetActiveConsoleSessionId();
    if (console == UInt32.MaxValue) throw new InvalidOperationException("console is attaching or detaching");
    SessionInfo? current = null;
    foreach (var session in sessions) if (session.Id == console) current = session;
    if (!current.HasValue) throw new InvalidOperationException("console session is changing");
    string user = User(console); bool locked = Locked(console);
    if (WTSGetActiveConsoleSessionId() != console) throw new InvalidOperationException("console session changed");
    bool nobody = String.IsNullOrEmpty(user);
    if (!nobody && !locked && current.Value.State != 0) throw new InvalidOperationException("console is not active yet");
    // WTS identifies the signed-in user even before Explorer starts.
    return new Reading(nobody || locked ? "off" : "on", console + "|" + current.Value.State + "|" + user + "|" + locked);
  }
  static string Settle(out string reason) {
    var clock = Stopwatch.StartNew(); Reading previous = null; reason = "session state kept changing";
    while (clock.Elapsed.TotalSeconds < 10) {
      try {
        var current = ReadSession();
        if (previous != null && current.Mode == previous.Mode && current.Key == previous.Key) return current.Mode;
        previous = current; reason = "session state kept changing";
      } catch (Exception error) { previous = null; reason = error.Message; }
      Thread.Sleep(1000);
    }
    return null;
  }
  static void SaveState(string directory, string mode) {
    Directory.CreateDirectory(directory);
    string path = Path.Combine(directory, "lights.state");
    string temp = Path.Combine(directory, "lights." + Guid.NewGuid().ToString("N") + ".tmp");
    try {
      byte[] data = Encoding.ASCII.GetBytes(mode + "\r\n");
      using (var file = new FileStream(temp, FileMode.CreateNew, FileAccess.Write, FileShare.None)) {
        file.Write(data, 0, data.Length); file.Flush(true);
      }
      for (int attempt = 0; ; attempt++) {
        try {
          if (File.Exists(path)) File.Replace(temp, path, null); else File.Move(temp, path);
          return;
        } catch (IOException error) {
          // A status reader may briefly hold the old file open without delete sharing.
          int win32 = error.HResult & 0xFFFF;
          if (attempt >= 9 || (win32 != 32 && win32 != 33)) throw;
          Thread.Sleep(100);
        }
      }
    } finally { if (File.Exists(temp)) File.Delete(temp); }
  }
  public static Result Run(string mode, string directory) {
    if (mode == "settle") Thread.Sleep(2000);
    using (var gate = OpenGate()) {
      bool held = false;
      try {
        try { held = gate.WaitOne(15000); } catch (AbandonedMutexException) { held = true; }
        if (!held) throw new TimeoutException("lighting mutex wait exceeded 15 seconds; unchanged");
        if (mode == "settle") {
          var present = Set(null);
          if (present.Errors.Count > 0) { present.Ok = 0; return present; }
          if (present.Ok == 0) return present;
          string reason; mode = Settle(out reason);
          if (mode == null) {
            var skipped = new Result(); skipped.Errors.Add("session state unconfirmed: " + reason + "; unchanged");
            return skipped;
          }
        }
        var result = Set(mode == "off"); result.Mode = mode;
        if (result.Errors.Count == 0 && result.Ok > 0) {
          try { SaveState(directory, mode); }
          catch (Exception error) { result.Errors.Add("state write failed after lighting changed: " + error.Message); }
        }
        return result;
      } finally { if (held) gate.ReleaseMutex(); }
    }
  }
}
"@
  $result = [RHLights]::Run($Mode, (Join-Path $env:ProgramData 'RemoteHub'))
  if ($Mode -eq 'settle' -and $result.Mode) { $label += ' -> ' + $result.Mode }
  if ($result.Errors.Count -gt 0) { $message = ('{0} zones ok; {1}' -f $result.Ok, ($result.Errors -join '; ')) }
  else {
    $message = if ($result.Ok -eq 0) { 'device absent' } else { '{0} zones ok' -f $result.Ok }
    $code = 0
  }
} catch { $message = 'failed: ' + $_.Exception.GetBaseException().Message }
try {
  $dir = Join-Path $env:ProgramData 'RemoteHub'
  [IO.Directory]::CreateDirectory($dir) | Out-Null
  $line = '{0:MM-dd HH:mm:ss} {1}: {2}' -f (Get-Date), $label, ($message -replace '[\r\n]+', ' ')
  Add-Content -LiteralPath (Join-Path $dir 'guard.log') -Value $line -Encoding ascii -ErrorAction Stop
} catch { [Console]::Error.WriteLine('lights: could not write guard.log'); $code = 1 }
exit $code
