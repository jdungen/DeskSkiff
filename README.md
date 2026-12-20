> **Windows:** this fork adds a Windows port in [`windows/`](windows/README.md). Everything else is the original macOS app by Omar Shahine.

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/icon-dark.png">
    <img src="docs/images/icon.png" width="112" alt="DeskSkiff sailboat icon">
  </picture>
</p>
<h1 align="center">DeskSkiff</h1>
<p align="center"><strong>Your UniFi remote desktops, each in its own Mac window.</strong></p>
<p align="center">
  <a href="https://github.com/omarshahine/DeskSkiff/releases/download/v0.7.2-beta.14/DeskSkiff-0.7.2-14.zip"><img alt="Download DeskSkiff 0.7.2 beta for macOS" src="https://img.shields.io/badge/Download_for_Mac-0.7.2_beta-087caa?logo=apple"></a>
  <a href="https://github.com/omarshahine/DeskSkiff/actions/workflows/ci.yml"><img alt="Build and tests" src="https://github.com/omarshahine/DeskSkiff/actions/workflows/ci.yml/badge.svg?branch=main"></a>
  <a href="LICENSE"><img alt="MIT license" src="https://img.shields.io/badge/license-MIT-287857"></a>
</p>

I kept opening Site Manager, finding the Clients page, and hunting for the same few computers. I wanted to double-click a machine and get back to work.

DeskSkiff puts your paired desktops in a native Mac gallery. Search across sites, star the machines you use most, and bring an open session back to the front. Site Manager handles the remote connection. You don’t need an API key.

![Gallery preview showing the three fictional computers Aurora, Ember and Quartz, with a sidebar for favorites, recent machines and open sessions](docs/images/gallery.png)

*This screenshot uses fictional computers in a development build. The public beta shows your paired computers.*

## Get started

**[Download DeskSkiff 0.7.2 beta for Mac](https://github.com/omarshahine/DeskSkiff/releases/download/v0.7.2-beta.14/DeskSkiff-0.7.2-14.zip)** · [Release notes and checksum](https://github.com/omarshahine/DeskSkiff/releases/tag/v0.7.2-beta.14) · [Build from source](#build-from-source)

The universal app runs on Apple silicon and Intel Macs with **macOS 26 or later**. It’s signed with Developer ID and notarized by Apple.

Quit any earlier copy, unzip the download, and drag **DeskSkiff.app** to Applications. Open it from there. Sparkle handles future updates.

You’ll need a Site Manager account with access to an already paired remote desktop.

1. To go straight to your computers on future launches, select **Remember sign-in on this Mac**. Choose **Open Site Manager** and sign in with your password and verification method.
2. DeskSkiff looks for the **Remote Desktops** cards in Clients. The gallery opens automatically when it finds your computers.
3. **Double-click a machine** or choose **Connect**. When you’re done, use **Quit** in the viewer and confirm **End Session**.

Remembered windows check Site Manager for your current computers each time they open. If your session expires, sign in again and the gallery will return. Choose **File → Show Welcome Window** to change the preference or use a passkey in your browser. Turning off the checkbox applies to new windows and leaves open sessions alone.

## Working with desktops

| I want to… | How |
| --- | --- |
| Find a machine | Type part of its name or site. Switch between the gallery and list in the toolbar. |
| Return to a favorite | Click its star, or use **Recent** for the last 20 desktops where playback was detected. |
| Switch windows | Choose **Open Sessions** and click **Show** to bring back an existing viewer. |
| Find a busy machine | Choose **Locate** on an **In use** card to see it in Site Manager. |
| Paste local text | Focus the remote destination and press **⌘V** or click **Paste Text**. |

**Check where you’re pasting.** A terminal can run commands copied with a newline. Paste sends plain text up to 64 KiB through the viewer’s Clipboard control. Check the remote result before retrying. If the shortcut can’t identify an active viewer and an empty input, use **Clipboard** in the viewer directly.

## Can I hear the remote computer?

Starting with the 0.7.3 source build, choose **Listen** in the session window when Site Manager supplies a live audio track with the video. **Mute** silences just that window. **Waiting for audio** means the track is present but isn’t ready yet.

**Video only** means the remote video stream has no live audio track. DeskSkiff checks again during playback in case audio arrives later. Turning up the volume on your Mac can’t add missing audio.

## What if my machines don’t appear?

Open **Site Manager** in the toolbar. Check that **Clients → Remote Desktops** shows the cards you expect. Clear filters, scroll the cards into view, and choose **Scan Cards**.

DeskSkiff reads the cards rendered for your signed-in account. A device in the network client list may have no remote desktop. Different page layouts, translations, or site filters can affect discovery. DeskSkiff checks the selected card again before opening a window and stops if the destination is ambiguous.

**Using a passkey?** Choose **Open in Browser for Passkeys** to use your browser. That session stays in the browser. The gallery and native windows need their own sign-in inside DeskSkiff.

## Star DeskSkiff on GitHub

If DeskSkiff saves you time, [give it a star](https://github.com/omarshahine/DeskSkiff). You can also choose **DeskSkiff → Star DeskSkiff on GitHub**. This opens the repository in your browser, where you decide whether to click **Star**.

After five live sessions, the next time you open **About DeskSkiff** you’ll see an invitation to star the app. It appears only once and never interrupts a remote desktop. If you’ve already used the star button, DeskSkiff skips the invitation.

## Privacy and updates

- The default session is private until you quit. **Remember sign-in on this Mac** also saves the names and sites of favorites and recent machines locally.
- SwiftUI draws the card illustrations. DeskSkiff takes no desktop screenshots for the gallery and doesn’t monitor your clipboard.
- Sparkle checks for signed beta updates every six hours by default. Choose **DeskSkiff → Check for Updates…** to check now. Automatic download and installation are opt-in.

See [Privacy](PRIVACY.md) for what stays on your Mac and what goes over the network.

## Build from source

Use Xcode 26 or later with the macOS 26 SDK. Swift Package Manager resolves the pinned Sparkle dependency. Open `DeskSkiff.xcodeproj`, select **DeskSkiff** and **My Mac**, then press **⌘R**. The local development build uses ad hoc signing.

```sh
git clone https://github.com/omarshahine/DeskSkiff.git
cd DeskSkiff
xcodebuild -project DeskSkiff.xcodeproj -scheme DeskSkiff \
  -destination 'platform=macOS' -disableAutomaticPackageResolution test
```

Debug builds include **Help → Offline Sample**. Release builds omit the sample and its data. The tests use local pages and fictional data. No account or KVM hardware is required. The SwiftUI gallery and [Icon Composer project](App/AppIcon.icon) live in `App/`. WebKit discovery, viewer controls and the library live in `Core/`. Regenerate with [XcodeGen](https://github.com/yonaskolb/XcodeGen) only when changing `project.yml`.

[Release checks and signing](docs/RELEASING.md) · [Report an issue](https://github.com/omarshahine/DeskSkiff/issues/new)

When reporting a problem, include the app build and macOS version. Keep account names, site names, addresses, viewer links and screenshots of live sessions out of public reports.

## License

[MIT](LICENSE) · [Third-party notices](THIRD_PARTY_NOTICES.md)

DeskSkiff is an independent project. Ubiquiti does not sponsor or endorse it. UniFi is a trademark of Ubiquiti Inc.
