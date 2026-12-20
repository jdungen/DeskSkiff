# Publishing a DeskSkiff beta

The app reads a [signed Sparkle feed](https://raw.githubusercontent.com/omarshahine/DeskSkiff/updates/appcast.xml). A separate `updates` branch keeps the address stable for GitHub prereleases. Each entry points to a versioned release asset. The feed contains one current beta.

## Before merging

1. Increase `CURRENT_PROJECT_VERSION` in `project.yml`, check `MARKETING_VERSION`, and update [the notes](beta.md). Run `xcodegen generate` and commit the generated project, plist and dependency lockfile.
2. Run the Xcode tests and check the offline sample in Debug. Check sign-in, discovery, opening a window, clipboard and updater preferences. Keep real account data out of fixtures and screenshots.
3. Review the changes and pass CI. Publish only from a clean, pushed `main` whose exact commit has passed the push workflow.

## Local release environment

Use a Mac with Xcode 26 or newer, Git, the authenticated GitHub CLI, the App Store Connect CLI (`asc`), Python 3.9+ and OpenSSL 3 or newer on PATH. CI runs offline tests without distribution credentials.

Supply the Apple team, App Store Connect API credentials and the Sparkle signing key through the local release environment. The script uses `APPLE_TEAM_ID`, `ASC_KEY_ID`, `ASC_ISSUER_ID`, `ASC_PRIVATE_KEY_PATH` and `SPARKLE_PRIVATE_KEY`. Xcode must be able to sign for development and export a Developer ID Application build. Never put private keys in the repository, command arguments, issues or release notes.

For a local installation ahead of publication, run `scripts/release.sh --install-local` from a clean, pushed main revision with passing CI. This signs and notarizes the app, verifies the extracted ZIP and installs it in Applications. It requires the Apple credentials and an existing update channel. It stops before signing the feed or creating any GitHub release, and needs no Sparkle private key.

For the initial channel only, set `SPARKLE_BIN` to the resolved package’s `SourcePackages/artifacts/sparkle/Sparkle/bin` directory and run `scripts/release.sh --init-feed`. This publishes a signed empty channel and refuses to replace an existing one.

## Publish

```sh
scripts/release.sh --publish-beta
```

The script checks the previous signed feed and requires a higher build. It archives through `asc`, exports a Developer ID app with Xcode, checks signing and entitlements, submits to Apple’s notary service, staples the ticket and checks Gatekeeper. The offline sample is compiled only with `DEBUG`. CI tests both configurations. CI and the release script reject a Release executable containing sample controls or fictional data. It packages the app and licenses, then signs and verifies both the ZIP and the feed.

A draft GitHub prerelease holds the ZIP, checksum and appcast. The script downloads and verifies those assets before publication. It checks the public download before advancing the feed. The script never force-pushes the feed. If a step fails, inspect the local `dist/` run and any draft before retrying. Keep the last verified channel until the public ZIP passes.

## After publication

Fetch the public feed from the address in the installed app’s Info.plist. GitHub may cache the previous signed feed for several minutes. Compare the file with the release asset and verify the public ZIP before updating both download links and the release notes link in the README.

If the release is public but the feed didn’t advance, check the current `updates` branch, release tag, public asset and signature before doing anything else. A cached feed alone needs no repair. If the branch really is behind and automated publication failed, keep the last verified feed in place and publish a corrected build with a higher number. Never reuse a tag or overwrite a released ZIP.

## Install on the build Mac

After publication the script installs the verified app in `/Applications/DeskSkiff.app`. It refuses to replace a running copy at that path. Quit it before installing. For a local development build, run `scripts/install.sh` with the absolute path to the built DeskSkiff.app. The installer checks the signature, bundle ID, version and updater settings before replacing a copy. If installation fails after publication, retry only this installation step from the verified build.

## Test an upgrade through Sparkle

For an end-to-end test, start with an older signed beta in Applications. Run `scripts/release.sh --publish-beta-for-sparkle-test` instead of `--publish-beta`. This performs the same checks and publication steps, leaving the prior installation in place for the updater. Wait for the public feed to match the signed release asset.

Build the `sparkle-cli` scheme from the pinned Sparkle source. Set `SPARKLE_CLI` to the resulting `sparkle.app/Contents/MacOS/sparkle` executable. For this test, finish any remote sessions and quit DeskSkiff first. That keeps the [Sparkle CLI](https://sparkle-project.org/documentation/sparkle-cli/) from closing sessions and relaunching the app during installation.

```sh
app=/Applications/DeskSkiff.app
"$SPARKLE_CLI" --probe --verbose "$app"
"$SPARKLE_CLI" --check-immediately --verbose "$app"
python3 -B scripts/updates.py check --app "$app"
xcrun stapler validate "$app"
spctl --assess --type execute "$app"
"$SPARKLE_CLI" --probe --verbose "$app"
```

The first probe must detect the new version before installing. Check the upgraded executable against the published ZIP. The final probe should exit with code 4 (no newer update). If publication succeeded but the update failed, diagnose the feed or installer before retrying. Avoid republishing an existing tag.

## Verify

With `SPARKLE_BIN` set, run the local signing tests with a disposable test key. To verify an actual release, use the matching source revision and downloaded files.

```sh
python3 -B -m unittest discover -s scripts -p 'test_*.py'
python3 -B scripts/updates.py verify --feed appcast.xml --archive DeskSkiff-VERSION-BUILD.zip
```

Check the public feed against the release copy and choose **Check for Updates…** in a previous signed build when available. Record the source revision, build and checksum privately. Never upload the archive, export logs, credentials or test output as release assets.
