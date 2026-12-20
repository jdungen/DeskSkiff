#!/bin/bash
# Install a verified local build without launching or stopping a user's session.
set -euo pipefail
cd "$(dirname "$0")/.."
source_app=${1:?Provide the absolute path of the built DeskSkiff.app}
target=/Applications/DeskSkiff.app
[[ "$source_app" == /*/DeskSkiff.app && -d "$source_app" && ! -L "$source_app" ]] || exit 1
python3 -B scripts/updates.py check --app "$source_app"
[[ ! -L "$target" ]] || { echo 'Refusing to replace a symbolic link' >&2; exit 1; }
if [[ -e "$target" ]]; then
    # Match only the installed executable, without reading process arguments.
    # shellcheck disable=SC2009
    if ps -axo comm= | grep -Fx "$target/Contents/MacOS/DeskSkiff" > /dev/null; then
        echo 'Quit the installed DeskSkiff and retry installation. Its active session has been left alone.' >&2
        exit 1
    fi
    info="$target/Contents/Info.plist"
    [[ $(plutil -extract CFBundleIdentifier raw "$info") == com.omarshahine.DeskSkiff ]] ||
        { echo 'Refusing to replace an app with a different bundle identifier' >&2; exit 1; }
    current=$(plutil -extract CFBundleVersion raw "$info")
    incoming=$(plutil -extract CFBundleVersion raw "$source_app/Contents/Info.plist")
    [[ "$current" =~ ^[0-9]+$ && "$incoming" =~ ^[0-9]+$ && "$current" -le "$incoming" ]] ||
        { echo 'Refusing to downgrade the installed app' >&2; exit 1; }
fi
stage=$(mktemp -d /Applications/.DeskSkiff.XXXXXXXX)
trap '/usr/bin/trash "$stage"' EXIT
ditto "$source_app" "$stage/DeskSkiff.app"
python3 -B scripts/updates.py check --app "$stage/DeskSkiff.app"
# macOS can atomically swap the two bundles. The old copy goes to Trash.
python3 - "$stage/DeskSkiff.app" "$target" <<'PY'
import ctypes
import os
import sys
incoming, target = map(os.fsencode, sys.argv[1:])
libc = ctypes.CDLL(None, use_errno=True)
RENAME_SWAP, RENAME_EXCL = 0x2, 0x4
flag = RENAME_SWAP if os.path.exists(target) else RENAME_EXCL
if libc.renamex_np(incoming, target, flag) != 0:
    raise OSError(ctypes.get_errno(), "Could not install DeskSkiff")
PY
python3 -B scripts/updates.py check --app "$target"
printf 'Installed %s\n' "$target"
