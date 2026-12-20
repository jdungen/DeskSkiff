# DeskSkiff for Windows

A Windows port of [DeskSkiff](https://github.com/omarshahine/DeskSkiff) by Omar Shahine: your UniFi remote
desktops in a gallery, each session in its own window. It is built with WPF and the Microsoft Edge WebView2
control, and it reuses the original app's Site Manager scripts unchanged except for the callback channel.

**Status: beta, not yet tested against a live UniFi Site Manager.** The unit tests and the Windows build run in
GitHub Actions. Discovery, connecting, paste and audio still need a first run on a real PC.

## Get started

1. Download `DeskSkiff-Windows-<version>-win-x64.zip` (or `win-arm64` for ARM PCs, including Windows in
   Parallels on Apple silicon) from the [releases](https://github.com/jdungen/DeskSkiff/releases).
2. Unzip it and run `DeskSkiff.exe`. The build isn't code-signed yet, so SmartScreen may warn on first launch:
   choose **More info → Run anyway**.
3. The app needs the Microsoft Edge WebView2 Runtime. Windows 11 includes it.

Then it works like the Mac app: choose **Open Site Manager**, sign in, and the gallery opens when DeskSkiff finds
your **Remote Desktops** cards. Double-click a machine to open it in its own window.

| I want to… | How |
| --- | --- |
| Find a machine | Type part of its name or site. Switch between gallery and list in the toolbar. |
| Return to a favorite | Click its star, or use **Recent** for the last 20 desktops where playback was detected. |
| Switch windows | Choose **Open Sessions** and click **Show**. |
| Paste local text | Click the remote desktop and press **Ctrl+Shift+V**, or click **Paste Text**. |
| Open another window | **Ctrl+N**, or **⋯ → New Window**. |

**Paste goes one way.** Ctrl+Shift+V sends plain text (up to 64 KiB) from this PC to the remote computer through
the viewer's own **Clipboard** panel, so it only works where Site Manager shows that panel. Copying from the remote
computer back to this PC isn't supported. Plain **Ctrl+V** is left alone and goes to the remote computer, so copy
and paste inside the remote session works as usual. (The Mac app uses ⌘V, which doesn't clash there.) Check where
you're pasting: a terminal can run commands copied with a newline.

## How it differs from the Mac app

| Mac (WebKit) | Windows (WebView2) |
| --- | --- |
| Scripts run in WebKit's `defaultClient` content world | Scripts run in an isolated world created over the DevTools protocol (`Page.createIsolatedWorld`); the directory callback is a `Runtime.addBinding` that exists only in that world |
| `callAsyncJavaScript` with arguments | `Runtime.evaluate` with `awaitPromise`; arguments are JSON literals, never spliced as code |
| Non-persistent data store for private windows | An InPrivate WebView2 profile |
| Default data store when remembering sign-in | A persistent profile under `%LOCALAPPDATA%\DeskSkiff` |
| Gallery drawn over the live web view | `WebView2CompositionControl`, so WPF can draw over it; background throttling is turned off |
| An inline viewer moves into its own window | It stays in the Site Manager view of the main window |
| Sparkle updates, GitHub star prompt | Not ported. Check **⋯ → Releases on GitHub** |

## Privacy

The same rules as the Mac app apply. Private windows forget everything when the last one closes. With **Remember
sign-in on this PC**, the web profile, favorites and recent machine names (site and name only) are saved under
`%LOCALAPPDATA%\DeskSkiff`. The clipboard is read only when you paste. No screenshots are taken.

## Build from source

Requires the .NET 10 SDK.

```powershell
cd windows
dotnet test tests/DeskSkiff.Core.Tests
dotnet run --project src/DeskSkiff.App          # Debug build, includes Try Offline Sample
dotnet publish src/DeskSkiff.App -c Release -r win-x64 --self-contained -p:PublishSingleFile=true
```

The core library and its tests are plain .NET, so they also run on macOS and Linux. On a Mac, the WPF project
compiles (`EnableWindowsTargeting`) but can't run.

## Releases

Push a tag `windows-v<version>` (for example `windows-v0.1.0-beta.1`). The `Windows` workflow tests, publishes
x64 and arm64 builds, and creates a prerelease with ZIPs and `SHA256SUMS`. Tags never collide with the Mac app's
`v*` tags.

## Keeping the scripts in sync

The scripts in `src/DeskSkiff.App/Scripts` were taken from upstream commit
[`1078dfd1c937`](https://github.com/omarshahine/DeskSkiff/commit/1078dfd1c937a7cc4cfb019503d341ad15c4090c). After an upstream change, run
`python3 scripts/sync-scripts.py <path to the DeskSkiff checkout>` from `windows/` and review the diff.

## About this fork

This is [jdungen/DeskSkiff](https://github.com/jdungen/DeskSkiff), a fork of
[omarshahine/DeskSkiff](https://github.com/omarshahine/DeskSkiff). The Windows code lives only in `windows/` and
`.github/workflows/windows.yml`, so the fork can keep syncing with the original. MIT license, see `../LICENSE`.
