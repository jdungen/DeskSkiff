# Privacy in DeskSkiff

DeskSkiff runs on your Mac. It has no DeskSkiff account service, analytics SDK or screen recording service.

## Signing in

You enter credentials on the provider’s own pages inside WebKit. DeskSkiff uses a shared, memory-only web profile for private windows. Quitting clears that profile. The sample has a separate in-memory profile.

**Remember sign-in on this Mac** lets WebKit persist website data, including cookies. Unchecking the box opens future windows in private mode and leaves the saved session intact. To end the saved session, sign out on the site in a remembered window. Browser passkey sessions are separate.

## What the gallery remembers

The gallery reads the desktop cards on the Clients page and checks the current destination when you connect. It draws the illustrations locally. The playback indicator uses video state and dimensions.

Private and sample favorites and recents last until quit. The remembered profile stores favorite and recent machine names and site labels in local preferences. The list is shared across remembered windows on this Mac, including after changing accounts. Remove stars and choose **Clear Recent** before switching accounts on a shared Mac. The library stores no viewer links or screen images.

## Clipboard

The viewer shortcut reads local plain text when you request a paste. It passes the text to Site Manager’s Clipboard control for delivery to the selected machine. A partially completed paste may leave text in the viewer’s panel. Check it before trying again. DeskSkiff doesn’t log that text, retry automatically or continuously sync clipboards.

## Network connections

- Site Manager, its sign-in pages and the remote viewer handle authentication, device information and session traffic. See [Ubiquiti’s privacy policy](https://www.ui.com/legal/privacypolicy/).
- Sparkle requests a signed feed and release files from GitHub. These requests expose normal network metadata such as your IP address. System profiling is disabled. You can turn off scheduled checks in the DeskSkiff menu. **Offline Sample** needs no Site Manager account, but the app’s update preference still applies.
- GitHub hosts public issues. Share only fictional examples and remove identifying details from logs and images.
