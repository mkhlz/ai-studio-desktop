# Google AI Studio Desktop

A small Windows tool that turns [Google AI Studio](https://aistudio.google.com/) into what feels like a standalone desktop app, while it is actually just your regular browser running underneath. It keeps your existing login, and shows up in the taskbar with AI Studio's own icon instead of the browser's.

Works with Brave, Chrome, Edge, and Vivaldi (all Chromium based) or Firefox. The installer detects what you have and asks if you have more than one.

## Why this exists

Browsers give you two ways to turn a website into an app-like shortcut, and each one is broken in a different way.

If you install AI Studio as a proper app through a Chromium browser's "Create Shortcut" option, Windows shows the correct icon when you pin it, but the browser adds a URL bar on top of the window every time you click a link that goes outside the app's own pages. That URL bar is Chromium's built-in anti-phishing warning for "you have left the app", and there is no supported setting to turn it off per app.

If you instead make a plain shortcut that launches the browser with `--app=https://aistudio.google.com/`, you get a clean window with no URL bar at all. But Windows has no idea this window is "AI Studio". As far as Windows is concerned it is just another browser window, so the moment you pin it to the taskbar, it falls back to the regular browser icon.

This tool gets you both: the clean window from the second approach, with the correct icon and identity from the first.

## How it works

Every window on Windows carries an invisible label called an AppUserModelID. The taskbar does not decide which icon to show by looking at the window; it looks at this label and asks "who does this window say it is". Browsers stamp their own label onto every window the instant they create one, including app windows, so a plain `--app=` window introduces itself to Windows as "the browser", and the browser's icon is what you see.

This tool launches the browser with the AI Studio app window as usual, waits for that window to appear, and then reaches in through a Windows API (`SHGetPropertyStoreForWindow`) and overwrites that window's label directly, along with a few related properties that tell Windows what icon and name to use and what command to run if you relaunch it from a taskbar pin. It does this a second time about a second and a half later, in case the browser tries to reassert its own label while the page is still loading.

You will briefly see the browser's own icon flash in the taskbar for a second when you launch it. That is expected: it is the window wearing the browser's label for the instant before this tool relabels it.

## Browser support

Chromium browsers (Brave, Chrome, Edge, Vivaldi) support a real app-window mode: no tabs, no address bar, no toolbar, just the page. This tool gets that window and fixes its icon.

Firefox does not have an equivalent app-window mode in stable releases (the old `-chrome` flag that did something similar was removed years ago for security reasons). So on Firefox, this tool still fixes the taskbar icon, but the window itself looks like ordinary Firefox, tabs and address bar included. That is a Firefox limitation, not something this tool can currently work around.

## What you get

- A desktop shortcut that opens AI Studio in your browser, signed in as you already are
- On Chromium browsers, a clean window with no tabs and no address bar
- The real AI Studio icon in the taskbar, both before and after pinning
- No new login, no separate browser profile, no new dependency running in the background

## What this is not

This does not sandbox AI Studio away from your browser, and it does not stop links from opening in a normal browser window if AI Studio opens them in a new tab. It is a taskbar identity fix, not a separate browser engine. If you want a fully isolated app with its own window chrome and no relationship to any browser at all, the more thorough (and heavier) route is a small WebView2-based wrapper, which is a different project with a different tradeoff: you would need to sign in again, but you would have zero dependency on any existing browser. This repository is for people who are fine staying on the browser they already use and just want the taskbar experience to behave.

## Requirements

- Windows 10 or 11
- Brave, Chrome, Edge, Vivaldi, or Firefox installed, and you already signed into Google in it
- Nothing else. The installer uses the C# compiler that ships with every copy of Windows, so there is no separate SDK or runtime to install.

## Installation

Open PowerShell and run:

```powershell
irm https://raw.githubusercontent.com/mkhlz/ai-studio-desktop/main/install.ps1 | iex
```

Or, if you would rather not pipe a script straight from the internet (a completely reasonable instinct), clone the repository and read `install.ps1` yourself first:

```powershell
git clone https://github.com/mkhlz/ai-studio-desktop.git
cd ai-studio-desktop
.\install.ps1
```

If double-clicking is more your speed, `install.cmd` in the repository does the same thing without needing to open a terminal.

The script will:

1. Look for Brave, Chrome, Edge, Vivaldi, and Firefox, and ask you to pick if it finds more than one (or pass `-Browser Chrome`, for example, to skip the prompt)
2. Build the small launcher program from source, right there on your machine
3. Put it in `%LOCALAPPDATA%\AIStudioDesktop`
4. Create a shortcut on your Desktop with the correct icon and identity already attached
5. Try to pin that shortcut to your taskbar automatically

That last step is best effort. Recent versions of Windows restrict programmatic taskbar pinning for security reasons, so depending on your Windows build, the script may not be able to do it for you. If it cannot, it will tell you, and all that is left is right-clicking the Desktop shortcut yourself and choosing "Pin to taskbar".

## Uninstalling

```powershell
.\install.ps1 -Uninstall
```

This removes the Desktop shortcut and everything the installer put in `%LOCALAPPDATA%\AIStudioDesktop`. If you pinned it to the taskbar, unpin it the normal way (right-click the pinned icon, Unpin from taskbar) as well.

## Using this for a different site

Nothing in `src/AppLauncher.cs` is specific to AI Studio. All the details, including which browser to launch, which URL to open, what icon to show, and what identity label to use, live in `config.json`, which the installer generates next to the compiled program. Point `AppUrl` at a different site, swap in a different icon, and rerun the build step, and the same trick works for any site you want pinned as its own app, on any of the supported browsers.

## License

GNU General Public License v3.0 (GPL-3.0). See `LICENSE`.
