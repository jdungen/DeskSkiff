#!/bin/bash
# Direct distribution only. Never submit this build to the Mac App Store.
set -euo pipefail
umask 077
cd "$(dirname "$0")/.."
repo=omarshahine/DeskSkiff
export ASC_BYPASS_KEYCHAIN=1 ASC_TELEMETRY_DISABLED=1
die() { printf '%s\n' "$*" >&2; exit 1; }
mode="${1:-}"
case "$mode" in
    --init-feed|--install-local|--publish-beta|--publish-beta-for-sparkle-test) ;;
    *) die 'Use --init-feed, --install-local, --publish-beta or --publish-beta-for-sparkle-test.' ;;
esac
[[ "$(git remote get-url origin)" == "https://github.com/$repo.git" ||
   "$(git remote get-url origin)" == "git@github.com:$repo.git" ]] || die "Unexpected origin"
sha=$(git rev-parse HEAD)
check_source() {
    [[ "$(git branch --show-current)" == main && -z "$(git status --porcelain)" ]] || die "Require a clean main checkout"
    [[ "$(git rev-parse HEAD)" == "$sha" && "$(git ls-remote origin refs/heads/main | cut -f1)" == "$sha" ]] || die "Source differs from published main"
}
check_source
result=$(gh run list --repo "$repo" --workflow ci.yml --branch main --event push --commit "$sha" \
    --limit 1 --json conclusion --jq '.[0].conclusion')
[[ "$result" == success ]] || die "CI must pass on the exact main revision"
read -r version build tag archive < <(python3 -B scripts/updates.py version)
if [[ "$mode" != --install-local ]]; then
    : "${SPARKLE_PRIVATE_KEY:?Set the signing seed in your local release environment}"
fi
# Only pass the signing seed to the appcast builder.
export -n SPARKLE_PRIVATE_KEY
base=$(git ls-remote origin refs/heads/updates | cut -f1)
mkdir -p dist
dest=$(mktemp -d "$PWD/dist/$tag.XXXXXXXX")
feed="$dest/appcast.xml"
sign_feed() {
    SPARKLE_PRIVATE_KEY="$SPARKLE_PRIVATE_KEY" python3 -B scripts/updates.py sign \
        --signer "$signer" --feed "$feed" "$@"
}
publish_feed() {
    check_source
    [[ "$(git ls-remote origin refs/heads/updates | cut -f1)" == "$base" ]] || die "Feed moved during the release"
    # A separate, fast-forward-only branch keeps the feed valid for prereleases.
    local blob tree commit
    blob=$(git hash-object -w "$feed")
    tree=$(printf '100644 blob %s\tappcast.xml\n' "$blob" | git mktree)
    if [[ -n "$base" ]]; then
        commit=$(git commit-tree "$tree" -p "$base" -m "Publish $1 for source $sha")
    else
        commit=$(git commit-tree "$tree" -m "Publish $1 for source $sha")
    fi
    git push origin "$commit:refs/heads/updates"
    echo "Published update feed $commit"
}
if [[ "$mode" == --init-feed ]]; then
    [[ -z "$base" ]] || die "An update feed already exists"
    signer="${SPARKLE_BIN:?Point SPARKLE_BIN at the resolved Sparkle bin directory}/sign_update"
    sign_feed
    publish_feed "the initial empty feed"
    exit 0
fi

: "${APPLE_TEAM_ID:?Missing Apple team}" "${ASC_KEY_ID:?Missing key ID}" "${ASC_ISSUER_ID:?Missing issuer ID}"
[[ -r "${ASC_PRIVATE_KEY_PATH:?Missing ASC key file}" ]] || die "Cannot read the ASC key file"
[[ -n "$base" ]] || die "Initialize the channel once with --init-feed"
git fetch --quiet origin updates
git show "$base:appcast.xml" > "$dest/previous.xml"
python3 -B scripts/updates.py advance --feed "$dest/previous.xml"
tags=$(git ls-remote origin "refs/tags/$tag")
[[ -z "$tags" ]] || die "That version tag already exists"
asc notarization list --limit 1 --output json > /dev/null
archive_path="$dest/DeskSkiff.xcarchive"
auth=(-allowProvisioningUpdates -authenticationKeyPath "$ASC_PRIVATE_KEY_PATH"
      -authenticationKeyID "$ASC_KEY_ID" -authenticationKeyIssuerID "$ASC_ISSUER_ID")
flags=()
for arg in "${auth[@]}"; do flags+=("--xcodebuild-flag=$arg"); done
# The run directory stays private. Mac apps and notices must be readable by all users.
umask 022
asc xcode archive --project DeskSkiff.xcodeproj --scheme DeskSkiff --configuration Release \
    --destination 'generic/platform=macOS' --archive-path "$archive_path" --source-provenance \
    --derived-data-path "$dest/DerivedData" --xcodebuild-flag=-disableAutomaticPackageResolution \
    --xcodebuild-flag=CODE_SIGN_STYLE=Automatic --xcodebuild-flag="DEVELOPMENT_TEAM=$APPLE_TEAM_ID" \
    --xcodebuild-flag="CODE_SIGN_IDENTITY=Apple Development" "${flags[@]}" > "$dest/archive.json"
signer="$dest/DerivedData/SourcePackages/artifacts/sparkle/Sparkle/bin/sign_update"
python3 -B scripts/updates.py check --app "$archive_path/Products/Applications/DeskSkiff.app"
python3 - "$dest/ExportOptions.plist" <<'PY'
import os, plistlib, sys
with open(sys.argv[1], "wb") as stream:
    plistlib.dump(dict(method="developer-id", teamID=os.environ["APPLE_TEAM_ID"],
                       signingStyle="automatic", manageAppVersionAndBuildNumber=False), stream)
PY
# asc xcode export only supports IPA export. Let Xcode export the Developer ID app.
xcodebuild -exportArchive -archivePath "$archive_path" -exportPath "$dest/export" \
    -exportOptionsPlist "$dest/ExportOptions.plist" "${auth[@]}"
app="$dest/export/DeskSkiff.app"
python3 -B scripts/updates.py check --app "$app"
identity=$(codesign -dv --verbose=4 "$app" 2>&1)
grep -q '^Authority=Developer ID Application:' <<<"$identity" || die "Expected Developer ID Application signing"
grep -Fxq "TeamIdentifier=$APPLE_TEAM_ID" <<<"$identity" || die "Unexpected signing team"
grep -q 'flags=.*runtime' <<<"$identity" || die "Missing hardened runtime"
codesign -d --entitlements :- "$app" 2>/dev/null > "$dest/entitlements.plist"
python3 - "$dest/entitlements.plist" <<'PY'
import plistlib, sys
with open(sys.argv[1], "rb") as stream:
    entitlements = plistlib.load(stream)
for key in ["app-sandbox", "network.client"]:
    if not entitlements.get("com.apple.security." + key):
        sys.exit("Missing entitlement " + key)
if entitlements.get("com.apple.security.get-task-allow"):
    sys.exit("Refusing to ship a debuggable build")
PY
if LC_ALL=C grep -aq '/Users/' "$app/Contents/MacOS/DeskSkiff"; then
    die "The application contains a local user path"
fi
if LC_ALL=C grep -aFq -e 'Offline Sample' -e 'Demo Studio' -e 'Sample desktops' -e 'data-sample-viewer' \
    "$app/Contents/MacOS/DeskSkiff"; then
    die "The application contains the development sample"
fi
check_source
ditto -c -k --keepParent "$app" "$dest/notary.zip"
asc notarization submit --file "$dest/notary.zip" --wait --timeout 30m --output json > "$dest/notary.json"
xcrun stapler staple "$app"
xcrun stapler validate "$app"
spctl --assess --type execute "$app"
mkdir "$dest/package"
ditto "$app" "$dest/package/DeskSkiff.app"
cp LICENSE "$dest/package/LICENSE.txt"
cp "$dest/DerivedData/SourcePackages/artifacts/sparkle/Sparkle/LICENSE" "$dest/package/Sparkle-LICENSE.txt"
chmod -R u+rwX,go+rX,go-w "$dest/package"
ditto -c -k "$dest/package" "$dest/$archive"
ditto -x -k "$dest/$archive" "$dest/check"
python3 - "$dest/check" <<'CHECK'
from pathlib import Path
import sys
for entry in Path(sys.argv[1]).rglob("*"):
    if entry.is_symlink():
        continue
    mode = entry.stat().st_mode
    needed = 0o555 if entry.is_dir() or mode & 0o100 else 0o444
    if mode & needed != needed or mode & 0o022:
        sys.exit("Invalid distribution permissions on " + entry.name)
CHECK
python3 -B scripts/updates.py check --app "$dest/check/DeskSkiff.app"
xcrun stapler validate "$dest/check/DeskSkiff.app"
if [[ "$mode" == --install-local ]]; then
    check_source
    scripts/install.sh "$dest/check/DeskSkiff.app"
    printf 'Installed %s build %s locally from %s\n' "$version" "$build" "$sha"
    exit 0
fi
sign_feed --archive "$dest/$archive"
(cd "$dest" && shasum -a 256 "$archive" > SHA256SUMS)
check_source
gh release create "$tag" --repo "$repo" --target "$sha" --prerelease --draft \
    --title "DeskSkiff $version beta (build $build)" --notes-file "docs/beta.md" \
    "$dest/$archive" "$dest/SHA256SUMS" "$feed"
gh release download "$tag" --repo "$repo" --dir "$dest/download"
cmp "$feed" "$dest/download/appcast.xml"
python3 -B scripts/updates.py verify --feed "$feed" --archive "$dest/download/$archive"
check_source
gh release edit "$tag" --repo "$repo" --draft=false --prerelease
curl --proto '=https' --proto-redir '=https' -fsSL --retry 5 --retry-all-errors --retry-max-time 90 \
    "https://github.com/$repo/releases/download/$tag/$archive" -o "$dest/public.zip"
python3 -B scripts/updates.py verify --feed "$feed" --archive "$dest/public.zip"
publish_feed "$tag"
printf 'Published %s build %s from %s\n' "$version" "$build" "$sha"
if [[ "$mode" == --publish-beta-for-sparkle-test ]]; then
    echo 'Kept the previous version installed for the Sparkle upgrade test. See docs/RELEASING.md.'
else
    scripts/install.sh "$dest/check/DeskSkiff.app"
fi
