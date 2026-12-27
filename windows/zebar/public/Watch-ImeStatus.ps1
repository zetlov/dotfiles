$ErrorActionPreference = "Stop"
[Console]::OutputEncoding = [Text.UTF8Encoding]::new($false)

$self = Get-CimInstance Win32_Process -Filter "ProcessId = $PID"
$owner = Get-Process -Id $self.ParentProcessId

Add-Type -TypeDefinition @'
using System;
using System.Globalization;
using System.Runtime.InteropServices;
using System.Text;

public static class ZebarImeStatus {
    private const uint ImeControl = 0x0283;
    private const uint GetOpenStatus = 5;
    private const uint AbortIfHungOrExited = 0x0022;
    private const uint GetThreadLocalInputSettings = 0x104e;
    private const uint TextServiceProfile = 1;
    private static readonly Guid KeyboardCategory = new Guid("34745c63-b2f0-4784-8b67-5e12c8701a31");
    private static readonly Guid ProfilesClass = new Guid("33c53a50-f456-4884-b049-85fd643ecfed");
    private static object profiles;

    public sealed class Status {
        public readonly string mode;
        public readonly string profile;

        public Status(string mode, string profile) {
            this.mode = mode;
            this.profile = profile;
        }
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct GuiThreadInfo {
        public uint Size, Flags;
        public IntPtr Active, Focus, Capture, MenuOwner, MoveSize, Caret;
        public int Left, Top, Right, Bottom;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct InputProfile {
        public uint Kind;
        public ushort Language;
        public Guid Service, Id, Category;
        public IntPtr SubstituteLayout;
        public uint Capabilities;
        public IntPtr Layout;
        public uint Flags;
    }

    [ComImport, Guid("71c6e74c-0f28-11d8-a82a-00065b84435c")]
    [InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    private interface IProfileManager {
        // Unused slots precede GetActiveProfile in the COM interface.
        void ActivateProfile(); void DeactivateProfile(); void GetProfile(); void EnumProfiles();
        void ReleaseInputProcessor(); void RegisterProfile(); void UnregisterProfile();
        [PreserveSig] int GetActiveProfile(ref Guid category, out InputProfile profile);
    }

    [ComImport, Guid("1f02b6c5-7842-4ee6-8a0b-9a24183a95ca")]
    [InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    private interface IProfileDescriptions {
        // Unused slots precede GetLanguageProfileDescription.
        void Register(); void Unregister(); void AddLanguageProfile(); void RemoveLanguageProfile();
        void EnumInputProcessorInfo(); void GetDefaultLanguageProfile(); void SetDefaultLanguageProfile();
        void ActivateLanguageProfile(); void GetActiveLanguageProfile();
        [PreserveSig] int GetLanguageProfileDescription(ref Guid service, ushort language,
            ref Guid profile, [MarshalAs(UnmanagedType.BStr)] out string description);
    }

    [DllImport("user32.dll")]
    private static extern IntPtr GetForegroundWindow();

    [DllImport("user32.dll")]
    private static extern uint GetWindowThreadProcessId(IntPtr window, IntPtr processId);

    [DllImport("user32.dll")]
    private static extern bool GetGUIThreadInfo(uint thread, ref GuiThreadInfo info);

    [DllImport("user32.dll")]
    private static extern IntPtr GetKeyboardLayout(uint thread);

    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    private static extern bool SystemParametersInfo(uint action, uint parameter, out int value, uint flags);

    [DllImport("imm32.dll", CharSet = CharSet.Unicode)]
    private static extern uint ImmGetDescription(IntPtr layout, StringBuilder description, uint capacity);

    [DllImport("imm32.dll")]
    private static extern IntPtr ImmGetDefaultIMEWnd(IntPtr window);

    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    private static extern IntPtr SendMessageTimeout(
        IntPtr window, uint message, UIntPtr wParam, IntPtr lParam,
        uint flags, uint timeout, out UIntPtr result);

    public static Status Read() {
        IntPtr foreground = GetForegroundWindow();
        uint thread = GetWindowThreadProcessId(foreground, IntPtr.Zero);
        if (thread == 0) return new Status("unknown", null);

        var info = new GuiThreadInfo { Size = (uint)Marshal.SizeOf(typeof(GuiThreadInfo)) };
        IntPtr target = GetGUIThreadInfo(thread, ref info) && info.Focus != IntPtr.Zero
            ? info.Focus : foreground;
        uint targetThread = GetWindowThreadProcessId(target, IntPtr.Zero);
        if (targetThread == 0) return new Status("unknown", null);

        IntPtr layout = GetKeyboardLayout(targetThread);
        ushort language = unchecked((ushort)layout.ToInt64());
        string profile = ReadProfile(layout, language);
        string mode = ReadMode(target, language & 0x3ff);
        if (GetForegroundWindow() != foreground || GetKeyboardLayout(targetThread) != layout)
            return new Status("unknown", null);
        return new Status(mode, profile);
    }

    private static string ReadMode(IntPtr target, int language) {
        if (language == 0x09) return "direct";
        if (language != 0x11) return "unknown";
        IntPtr ime = ImmGetDefaultIMEWnd(target);
        UIntPtr status;
        if (ime == IntPtr.Zero || SendMessageTimeout(ime, ImeControl, new UIntPtr(GetOpenStatus),
                IntPtr.Zero, AbortIfHungOrExited, 100, out status) == IntPtr.Zero) return "unknown";

        return status == UIntPtr.Zero ? "direct" : "kana";
    }

    private static string ReadProfile(IntPtr layout, ushort language) {
        if (layout == IntPtr.Zero) return null;
        string description = ReadSessionProfile(language);
        if (!String.IsNullOrWhiteSpace(description)) return description;

        var legacy = new StringBuilder(256);
        if (ImmGetDescription(layout, legacy, (uint)legacy.Capacity) != 0) return legacy.ToString();

        if ((language & 0x3ff) == 0x09) return "English";
        try {
            return CultureInfo.GetCultureInfo(language).EnglishName;
        } catch (CultureNotFoundException) {
            return null;
        }
    }

    private static string ReadSessionProfile(ushort language) {
        // A background process cannot identify another thread's local TSF profile.
        int perThread;
        if (!SystemParametersInfo(GetThreadLocalInputSettings, 0, out perThread, 0) || perThread != 0)
            return null;

        try {
            if (profiles == null) profiles = Activator.CreateInstance(Type.GetTypeFromCLSID(ProfilesClass));
            Guid category = KeyboardCategory;
            InputProfile active;
            if (((IProfileManager)profiles).GetActiveProfile(ref category, out active) != 0 ||
                active.Language != language || active.Kind != TextServiceProfile) return null;
            string description;
            return ((IProfileDescriptions)profiles).GetLanguageProfileDescription(
                ref active.Service, active.Language, ref active.Id, out description) == 0 ? description : null;
        } catch (COMException) {
            return null;
        }
    }
}
'@

try {
  while (-not $owner.HasExited) {
    [Console]::WriteLine(([ZebarImeStatus]::Read() | ConvertTo-Json -Compress))
    Start-Sleep -Milliseconds 300
  }
} finally {
  $owner.Dispose()
}
