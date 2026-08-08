using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;
using System.Web.Script.Serialization;

// Opens a web app in a desktop browser as its own app-like window, then
// relabels that window's taskbar identity so Windows shows the web app's
// own icon and name instead of the browser's.
//
// Every window on Windows carries an AppUserModelID, which is what the
// taskbar and Start menu use to decide which icon to show and how to
// group windows. Browsers assign their own AppUserModelID to every window
// the moment it is created, including ad-hoc app windows, so Windows shows
// the browser's icon no matter what shortcut launched it.
//
// This program launches the browser, waits for the new window to appear,
// and overwrites that window's AppUserModelID (and related taskbar
// properties) directly through the Win32 property store API. All settings
// live in config.json next to this executable, so the same binary works
// for any supported browser and any web app.
//
// Two browser families are supported:
//
// Chromium (Brave, Chrome, Edge, Vivaldi, ...): launched with "--app=URL",
// which opens a clean window with no tabs, no address bar, and no toolbar.
// The taskbar-identity fix restores the missing piece: the correct icon.
//
// Firefox: has no equivalent to Chromium's app-window mode in stable
// releases (the old "-chrome" flag that did something similar was removed
// for security reasons years ago). Firefox opens as a normal window, tabs
// and address bar included. The taskbar-identity fix still applies and
// still gets you the correct pinned icon, just on a regular browser
// window rather than a stripped-down one.
class Program
{
    class Config
    {
        public string BrowserExe { get; set; }
        public string BrowserFamily { get; set; } // "chromium" or "gecko"
        public string ProfileDirectory { get; set; } // chromium only; ignored for gecko
        public string AppUrl { get; set; }
        public string IconPath { get; set; }
        public string Aumid { get; set; }
        public string DisplayName { get; set; }
    }

    static readonly string SelfExe = Process.GetCurrentProcess().MainModule.FileName;
    static readonly string SelfDir = Path.GetDirectoryName(SelfExe);

    [DllImport("user32.dll")]
    static extern bool EnumWindows(EnumWindowsProc lpEnumFunc, IntPtr lParam);
    delegate bool EnumWindowsProc(IntPtr hWnd, IntPtr lParam);

    [DllImport("user32.dll")]
    static extern bool IsWindowVisible(IntPtr hWnd);

    [DllImport("user32.dll")]
    static extern uint GetWindowThreadProcessId(IntPtr hWnd, out uint processId);

    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    static extern int GetClassName(IntPtr hWnd, StringBuilder lpClassName, int nMaxCount);

    [DllImport("shell32.dll")]
    static extern int SHGetPropertyStoreForWindow(IntPtr hwnd, ref Guid riid, out IPropertyStore propertyStore);

    [ComImport, InterfaceType(ComInterfaceType.InterfaceIsIUnknown), Guid("886d8eeb-8cf2-4446-8d02-cdba1dbdcf99")]
    interface IPropertyStore
    {
        int GetCount(out uint cProps);
        int GetAt(uint iProp, out PROPERTYKEY pkey);
        int GetValue(ref PROPERTYKEY key, out PROPVARIANT pv);
        int SetValue(ref PROPERTYKEY key, ref PROPVARIANT pv);
        int Commit();
    }

    [StructLayout(LayoutKind.Sequential)]
    struct PROPERTYKEY { public Guid fmtid; public uint pid; }

    [StructLayout(LayoutKind.Sequential)]
    struct PROPVARIANT
    {
        public ushort vt;
        public ushort wReserved1, wReserved2, wReserved3;
        public IntPtr p;
        public int p2;
    }

    static Guid IID_IPropertyStore = new Guid("886d8eeb-8cf2-4446-8d02-cdba1dbdcf99");

    static bool GetProcessName(IntPtr hWnd, out string name)
    {
        name = "";
        try
        {
            uint pid;
            GetWindowThreadProcessId(hWnd, out pid);
            using (var p = Process.GetProcessById((int)pid))
            {
                name = p.ProcessName;
                return true;
            }
        }
        catch { return false; }
    }

    static string WindowClassFor(string browserFamily)
    {
        // Every Chromium browser (Brave, Chrome, Edge, Vivaldi, ...) uses the
        // same top-level window class regardless of branding. Firefox uses
        // its own, shared across all Firefox windows.
        return browserFamily.Equals("gecko", StringComparison.OrdinalIgnoreCase)
            ? "MozillaWindowClass"
            : "Chrome_WidgetWin_1";
    }

    // Browsers reuse an already-running instance for new windows opened
    // from the command line (single-instance IPC), so we can't rely on
    // matching a spawned process ID. Instead we snapshot matching windows
    // before launch and look for whichever one is new afterwards.
    static List<IntPtr> ListBrowserTopLevelWindows(string processName, string windowClass)
    {
        var result = new List<IntPtr>();
        EnumWindows((hWnd, lParam) =>
        {
            if (!IsWindowVisible(hWnd)) return true;
            var cls = new StringBuilder(256);
            GetClassName(hWnd, cls, cls.Capacity);
            if (cls.ToString() != windowClass) return true;
            string proc;
            if (GetProcessName(hWnd, out proc) && proc.Equals(processName, StringComparison.OrdinalIgnoreCase))
            {
                result.Add(hWnd);
            }
            return true;
        }, IntPtr.Zero);
        return result;
    }

    static void SetStrProp(IPropertyStore store, string guid, uint pid, string value)
    {
        var key = new PROPERTYKEY { fmtid = new Guid(guid), pid = pid };
        var pv = new PROPVARIANT { vt = 31, p = Marshal.StringToCoTaskMemUni(value) }; // VT_LPWSTR
        store.SetValue(ref key, ref pv);
        Marshal.FreeCoTaskMem(pv.p);
    }

    static void StampWindow(IntPtr hwnd, Config cfg)
    {
        IPropertyStore store;
        int hr = SHGetPropertyStoreForWindow(hwnd, ref IID_IPropertyStore, out store);
        if (hr != 0 || store == null) return;

        const string FMTID = "9F4C2855-9F79-4B39-A8D0-E1D42DE1D5F3"; // System.AppUserModel.*
        SetStrProp(store, FMTID, 5, cfg.Aumid);                        // ID
        SetStrProp(store, FMTID, 2, "\"" + SelfExe + "\"");            // RelaunchCommand
        SetStrProp(store, FMTID, 3, cfg.IconPath + ",0");              // RelaunchIconResource
        SetStrProp(store, FMTID, 4, cfg.DisplayName);                  // RelaunchDisplayNameResource
        store.Commit();
        Marshal.ReleaseComObject(store);
    }

    [STAThread]
    static void Main(string[] args)
    {
        string configPath = Path.Combine(SelfDir, "config.json");
        if (!File.Exists(configPath)) return;

        var cfg = new JavaScriptSerializer().Deserialize<Config>(File.ReadAllText(configPath));
        string processName = Path.GetFileNameWithoutExtension(cfg.BrowserExe);
        string windowClass = WindowClassFor(cfg.BrowserFamily);
        bool isGecko = cfg.BrowserFamily.Equals("gecko", StringComparison.OrdinalIgnoreCase);

        var before = new HashSet<IntPtr>(ListBrowserTopLevelWindows(processName, windowClass));

        var psi = new ProcessStartInfo
        {
            FileName = cfg.BrowserExe,
            Arguments = isGecko
                ? "-new-window \"" + cfg.AppUrl + "\""
                : "--profile-directory=\"" + cfg.ProfileDirectory + "\" --app=\"" + cfg.AppUrl + "\"",
            UseShellExecute = false
        };
        Process.Start(psi);

        IntPtr target = IntPtr.Zero;
        for (int i = 0; i < 150 && target == IntPtr.Zero; i++) // up to ~15s
        {
            Thread.Sleep(100);
            foreach (var h in ListBrowserTopLevelWindows(processName, windowClass))
            {
                if (!before.Contains(h)) { target = h; break; }
            }
        }
        if (target == IntPtr.Zero) return; // browser never opened a new window; give up quietly

        StampWindow(target, cfg);
        Thread.Sleep(1500);
        StampWindow(target, cfg); // reapply once in case the browser re-set its own identity during startup
    }
}
