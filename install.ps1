param(
    [switch]$Uninstall,
    [string]$Browser
)

$ErrorActionPreference = "Stop"

$AppUrl       = "https://aistudio.google.com/"
$DisplayName  = "Google AI Studio"
$Aumid        = "AIStudioDesktop.GoogleAIStudio"
$InstallDir   = Join-Path $env:LOCALAPPDATA "AIStudioDesktop"
$ShortcutPath = Join-Path ([Environment]::GetFolderPath("Desktop")) "$DisplayName.lnk"
$RepoRoot     = $PSScriptRoot

function Write-Step($text) {
    Write-Host ""
    Write-Host "==> $text" -ForegroundColor Cyan
}

if ($Uninstall) {
    Write-Step "Removing $DisplayName"
    if (Test-Path $ShortcutPath) { Remove-Item $ShortcutPath -Force }
    if (Test-Path $InstallDir)   { Remove-Item $InstallDir -Recurse -Force }
    Write-Host "Done. If you pinned it to the taskbar, right-click the pin and choose Unpin as well."
    exit 0
}

Write-Host "This will set up $DisplayName as a standalone desktop app backed by a browser you already have installed."
Write-Host "It does not touch your login, bookmarks, or history; it only reads the browser's install location."

# --- 1. find installed browsers ------------------------------------------

Write-Step "Looking for installed browsers"

$programFilesX86 = ${env:ProgramFiles(x86)}

$browserDefs = @(
    @{ Name = "Brave";   Family = "chromium"; Paths = @(
        (Join-Path $env:ProgramFiles "BraveSoftware\Brave-Browser\Application\brave.exe"),
        (Join-Path $programFilesX86 "BraveSoftware\Brave-Browser\Application\brave.exe"),
        (Join-Path $env:LOCALAPPDATA "BraveSoftware\Brave-Browser\Application\brave.exe")
    ) },
    @{ Name = "Chrome";  Family = "chromium"; Paths = @(
        (Join-Path $env:ProgramFiles "Google\Chrome\Application\chrome.exe"),
        (Join-Path $programFilesX86 "Google\Chrome\Application\chrome.exe"),
        (Join-Path $env:LOCALAPPDATA "Google\Chrome\Application\chrome.exe")
    ) },
    @{ Name = "Edge";    Family = "chromium"; Paths = @(
        (Join-Path $programFilesX86 "Microsoft\Edge\Application\msedge.exe"),
        (Join-Path $env:ProgramFiles "Microsoft\Edge\Application\msedge.exe")
    ) },
    @{ Name = "Vivaldi"; Family = "chromium"; Paths = @(
        (Join-Path $env:LOCALAPPDATA "Vivaldi\Application\vivaldi.exe"),
        (Join-Path $env:ProgramFiles "Vivaldi\Application\vivaldi.exe")
    ) },
    @{ Name = "Firefox"; Family = "gecko"; Paths = @(
        (Join-Path $env:ProgramFiles "Mozilla Firefox\firefox.exe"),
        (Join-Path $programFilesX86 "Mozilla Firefox\firefox.exe")
    ) }
)

$found = @()
foreach ($def in $browserDefs) {
    $path = $def.Paths | Where-Object { $_ -and (Test-Path $_) } | Select-Object -First 1
    if ($path) {
        $found += [PSCustomObject]@{ Name = $def.Name; Family = $def.Family; Exe = $path }
    }
}

if ($found.Count -eq 0) {
    Write-Host ""
    Write-Host "Could not find a supported browser on this machine." -ForegroundColor Red
    Write-Host "Install Brave, Chrome, Edge, Vivaldi, or Firefox, sign into Google AI Studio in it, and run this again."
    exit 1
}

Write-Host "Found:"
$found | ForEach-Object { Write-Host "  - $($_.Name)  ($($_.Exe))" }

$selected = $null
if ($Browser) {
    $selected = $found | Where-Object { $_.Name -ieq $Browser } | Select-Object -First 1
    if (-not $selected) {
        Write-Host ""
        Write-Host "You asked for '$Browser' but it was not found on this machine." -ForegroundColor Red
        exit 1
    }
} elseif ($found.Count -eq 1) {
    $selected = $found[0]
} else {
    Write-Host ""
    Write-Host "Which one are you signed into Google with?"
    for ($i = 0; $i -lt $found.Count; $i++) {
        Write-Host "  [$($i + 1)] $($found[$i].Name)"
    }
    $choice = Read-Host "Enter a number"
    $index = 0
    if ([int]::TryParse($choice, [ref]$index) -and $index -ge 1 -and $index -le $found.Count) {
        $selected = $found[$index - 1]
    } else {
        Write-Host "That was not one of the choices." -ForegroundColor Red
        exit 1
    }
}

Write-Host "Using: $($selected.Name)"

if ($selected.Family -eq "gecko") {
    Write-Host ""
    Write-Host "A note about Firefox: it has no equivalent to the clean, tab-free 'app window' mode that" -ForegroundColor Yellow
    Write-Host "Chromium browsers support, so the window will look like normal Firefox (tabs, address bar" -ForegroundColor Yellow
    Write-Host "and all). You will still get the correct pinned taskbar icon, just not the stripped-down window." -ForegroundColor Yellow
}

# --- 2. find the C# compiler that ships with .NET Framework ------------

Write-Step "Looking for a C# compiler"

$cscCandidates = @(
    (Join-Path $env:WINDIR "Microsoft.NET\Framework64\v4.0.30319\csc.exe"),
    (Join-Path $env:WINDIR "Microsoft.NET\Framework\v4.0.30319\csc.exe")
)
$Csc = $cscCandidates | Where-Object { Test-Path $_ } | Select-Object -First 1

if (-not $Csc) {
    Write-Host ""
    Write-Host "Could not find csc.exe (the .NET Framework C# compiler)." -ForegroundColor Red
    Write-Host "This ships with Windows by default, so something unusual is going on with this machine."
    exit 1
}
Write-Host "Found compiler at: $Csc"

# --- 3. lay out the install directory -----------------------------------

Write-Step "Setting up $InstallDir"

New-Item -ItemType Directory -Force -Path $InstallDir | Out-Null
Copy-Item (Join-Path $RepoRoot "assets\icon.ico") (Join-Path $InstallDir "icon.ico") -Force

$config = @{
    BrowserExe       = $selected.Exe
    BrowserFamily    = $selected.Family
    ProfileDirectory = "Default"
    AppUrl           = $AppUrl
    IconPath         = (Join-Path $InstallDir "icon.ico")
    Aumid            = $Aumid
    DisplayName      = $DisplayName
} | ConvertTo-Json

Set-Content -Path (Join-Path $InstallDir "config.json") -Value $config -Encoding UTF8

# --- 4. compile the launcher ---------------------------------------------

Write-Step "Building the launcher"

$exePath = Join-Path $InstallDir "AppLauncher.exe"
$srcPath = Join-Path $RepoRoot "src\AppLauncher.cs"

& $Csc /nologo /target:winexe /out:"$exePath" /reference:System.Web.Extensions.dll "$srcPath"
if ($LASTEXITCODE -ne 0 -or -not (Test-Path $exePath)) {
    Write-Host "Build failed. See the compiler output above." -ForegroundColor Red
    exit 1
}
Write-Host "Built: $exePath"

# --- 5. create the desktop shortcut, with a matching identity stamped in it ---

Write-Step "Creating the desktop shortcut"

$shell = New-Object -ComObject WScript.Shell
$shortcut = $shell.CreateShortcut($ShortcutPath)
$shortcut.TargetPath = $exePath
$shortcut.IconLocation = (Join-Path $InstallDir "icon.ico") + ",0"
$shortcut.WorkingDirectory = $InstallDir
$shortcut.Description = "$DisplayName (runs through $($selected.Name), keeps its own taskbar icon)"
$shortcut.Save()

Add-Type @'
using System;
using System.Runtime.InteropServices;
using System.Runtime.InteropServices.ComTypes;

public class ShortcutIdentity {
    [ComImport, Guid("00021401-0000-0000-C000-000000000046")]
    class ShellLink { }

    [ComImport, InterfaceType(ComInterfaceType.InterfaceIsIUnknown), Guid("886d8eeb-8cf2-4446-8d02-cdba1dbdcf99")]
    interface IPropertyStore {
        int GetCount(out uint cProps);
        int GetAt(uint iProp, out PROPERTYKEY pkey);
        int GetValue(ref PROPERTYKEY key, out PROPVARIANT pv);
        int SetValue(ref PROPERTYKEY key, ref PROPVARIANT pv);
        int Commit();
    }

    [StructLayout(LayoutKind.Sequential)]
    struct PROPERTYKEY { public Guid fmtid; public uint pid; }

    [StructLayout(LayoutKind.Sequential)]
    struct PROPVARIANT {
        public ushort vt;
        public ushort wReserved1, wReserved2, wReserved3;
        public IntPtr p;
        public int p2;
    }

    public static void SetAumid(string shortcutPath, string aumid) {
        var link = (IPersistFile)new ShellLink();
        link.Load(shortcutPath, 2); // read/write
        var store = (IPropertyStore)link;

        var pkey = new PROPERTYKEY { fmtid = new Guid("9F4C2855-9F79-4B39-A8D0-E1D42DE1D5F3"), pid = 5 };
        var pv = new PROPVARIANT { vt = 31, p = Marshal.StringToCoTaskMemUni(aumid) };

        store.SetValue(ref pkey, ref pv);
        store.Commit();
        ((IPersistFile)link).Save(shortcutPath, true);

        Marshal.FreeCoTaskMem(pv.p);
        Marshal.ReleaseComObject(link);
    }
}
'@

[ShortcutIdentity]::SetAumid($ShortcutPath, $Aumid)
Write-Host "Created: $ShortcutPath"

# --- 6. best-effort taskbar pin ------------------------------------------

Write-Step "Pinning to the taskbar"

$pinned = $false
try {
    $shellApp = New-Object -ComObject Shell.Application
    $folder = $shellApp.Namespace((Split-Path $ShortcutPath))
    $item = $folder.ParseName((Split-Path $ShortcutPath -Leaf))
    $verb = $item.Verbs() | Where-Object { ($_.Name -replace '&', '') -match 'Pin to taskbar' }
    if ($verb) {
        $verb.DoIt()
        $pinned = $true
    }
} catch { }

if ($pinned) {
    Write-Host "Requested a taskbar pin. Check your taskbar; Windows sometimes needs a moment."
} else {
    Write-Host "Windows did not expose an automatic pin option on this system (this varies by Windows version)."
    Write-Host "Right-click the shortcut on your Desktop and choose 'Pin to taskbar' to finish."
}

Write-Step "Done"
Write-Host "$DisplayName is ready at: $ShortcutPath"
Write-Host "Run it once, wait a couple of seconds for the icon to settle, then pin it if you have not already."
