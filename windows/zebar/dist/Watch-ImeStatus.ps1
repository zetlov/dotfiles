$ErrorActionPreference = "Stop"

$self = Get-CimInstance Win32_Process -Filter "ProcessId = $PID"
$owner = Get-Process -Id $self.ParentProcessId

Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;

public static class ZebarImeStatus {
    private const uint ImeControl = 0x0283;
    private const uint GetOpenStatus = 5;
    private const uint AbortIfHungOrExited = 0x0022;

    [StructLayout(LayoutKind.Sequential)]
    private struct GuiThreadInfo {
        public uint Size, Flags;
        public IntPtr Active, Focus, Capture, MenuOwner, MoveSize, Caret;
        public int Left, Top, Right, Bottom;
    }

    [DllImport("user32.dll")]
    private static extern IntPtr GetForegroundWindow();

    [DllImport("user32.dll")]
    private static extern uint GetWindowThreadProcessId(IntPtr window, IntPtr processId);

    [DllImport("user32.dll")]
    private static extern bool GetGUIThreadInfo(uint thread, ref GuiThreadInfo info);

    [DllImport("user32.dll")]
    private static extern IntPtr GetKeyboardLayout(uint thread);

    [DllImport("imm32.dll")]
    private static extern IntPtr ImmGetDefaultIMEWnd(IntPtr window);

    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    private static extern IntPtr SendMessageTimeout(
        IntPtr window, uint message, UIntPtr wParam, IntPtr lParam,
        uint flags, uint timeout, out UIntPtr result);

    public static string Read() {
        IntPtr foreground = GetForegroundWindow();
        uint thread = GetWindowThreadProcessId(foreground, IntPtr.Zero);
        if (thread == 0) return "unknown";

        var info = new GuiThreadInfo { Size = (uint)Marshal.SizeOf(typeof(GuiThreadInfo)) };
        IntPtr target = GetGUIThreadInfo(thread, ref info) && info.Focus != IntPtr.Zero
            ? info.Focus : foreground;
        uint targetThread = GetWindowThreadProcessId(target, IntPtr.Zero);
        if (targetThread == 0) return "unknown";

        long language = GetKeyboardLayout(targetThread).ToInt64() & 0x3ff;
        if (language == 0x09) return "direct";
        if (language != 0x11) return "unknown";

        IntPtr ime = ImmGetDefaultIMEWnd(target);
        UIntPtr status;
        if (ime == IntPtr.Zero || SendMessageTimeout(ime, ImeControl, new UIntPtr(GetOpenStatus),
                IntPtr.Zero, AbortIfHungOrExited, 100, out status) == IntPtr.Zero ||
                GetForegroundWindow() != foreground) return "unknown";

        return status == UIntPtr.Zero ? "direct" : "kana";
    }
}
'@

try {
  while (-not $owner.HasExited) {
    [Console]::WriteLine([ZebarImeStatus]::Read())
    Start-Sleep -Milliseconds 300
  }
} finally {
  $owner.Dispose()
}
