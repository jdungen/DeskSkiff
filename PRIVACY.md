# Privacy in DeskSkiff

DeskSkiff runs on your Mac. It has no DeskSkiff account service, analytics SDK or screen recording service.

## Signing in

You enter credentials on the provider’s own pages inside WebKit. DeskSkiff uses a shared, memory-only web profile for private windows. Quitting clears that profile.

**Remember sign-in on this Mac** lets WebKit persist website data, including cookies. When enabled, launching DeskSkiff or opening a new directory window contacts Site Manager automatically to find your computers. Remote sessions still require you to select a computer and connect.

Choose **File → Show Welcome Window** and uncheck the box to use private mode in future windows. The saved session stays intact. To end it, sign out on the site in a remembered window. Browser passkey sessions are separate.

## What the gallery remembers

The gallery reads the desktop cards on the Clients page and checks the current destination when you connect. It draws the illustrations locally. The playback indicator uses video state and dimensions.

In private mode, favorites and recents last until you quit. The remembered profile stores favorite and recent machine names and site labels in local preferences. The list is shared across remembered windows on this Mac, including after changing accounts. Remove stars and choose **Clear Recent** before switching accounts on a shared Mac. The library stores no viewer links or screen images.

## GitHub stars

DeskSkiff saves a session count up to five and a flag indicating whether it has already asked for a star. These preferences apply across private and remembered windows. The counter contains no machine names, sites, timestamps or account IDs. It increments once per selected viewer when live playback starts. Reconnecting within the same window doesn’t count again.

DeskSkiff never checks your GitHub account or adds a star on your behalf. Choosing the star button opens the public repository in your browser. You can dismiss the invitation without contacting GitHub.

## Viewer audio

DeskSkiff checks whether the active remote video stream includes audio. Listen and Mute control playback inside that viewer. DeskSkiff doesn’t record sound, request microphone access, change system volume or start a separate audio connection.

## Clipboard

The viewer shortcut reads local plain text when you request a paste. It passes the text to Site Manager’s Clipboard control for delivery to the selected machine. A partially completed paste may leave text in the viewer’s panel. Check it before trying again. DeskSkiff doesn’t log that text, retry automatically or continuously sync clipboards.

## Network connections

- Site Manager, its sign-in pages and the remote viewer handle authentication, device information and session traffic. See [Ubiquiti’s privacy policy](https://www.ui.com/legal/privacypolicy/).
- Sparkle requests a signed feed and release files from GitHub. These requests expose normal network metadata such as your IP address. System profiling is disabled. You can turn off scheduled checks in the DeskSkiff menu.
- GitHub hosts public issues. Share only fictional examples and remove identifying details from logs and images.
