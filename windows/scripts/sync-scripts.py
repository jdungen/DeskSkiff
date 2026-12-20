#!/usr/bin/env python3
"""Copy the Site Manager scripts from the Swift sources into the Windows app.

Usage (from windows/): python3 scripts/sync-scripts.py ..
Only two edits are made, both for WebView2: the directory callback channel and the sample-page check.
"""
import pathlib
import re
import sys
import textwrap

root = pathlib.Path(sys.argv[1] if len(sys.argv) > 1 else "..")
out = pathlib.Path(__file__).resolve().parent.parent / "src" / "DeskSkiff.App" / "Scripts"


def grab(path, name, raw=True):
    text = (root / path).read_text()
    pattern = r'static let ' + name + (r' = #"""\n(.*?)\n\s*"""#' if raw else r' = """\n(.*?)\n\s*"""')
    match = re.search(pattern, text, re.S)
    if not match:
        sys.exit(f"Couldn't find {name} in {path}")
    return textwrap.dedent(match.group(1)) + "\n"


def replace(text, old, new):
    if old not in text:
        sys.exit(f"Upstream changed; adapt this edit by hand: {old!r}")
    return text.replace(old, new)


directory = grab("Core/Directory.swift", "script")
directory = replace(directory,
    "window.webkit.messageHandlers.deskSkiffDirectory.postMessage({ticket, result});",
    "// Windows: a DevTools binding that exists only in DeskSkiff's isolated world.\n"
    "        deskSkiffDirectory(JSON.stringify({ticket, result}));")
directory = replace(directory, "(sample ? location.href !== 'about:blank'",
                    "(sample ? !/^(about:blank|data:)/.test(location.href)")
(out / "directory.js").write_text(directory)
(out / "viewer-checks.js").write_text(grab("Core/ViewerPaste.swift", "checks"))
(out / "viewer-panel.js").write_text(grab("Core/ViewerPaste.swift", "panel"))
(out / "viewer-audio.js").write_text(grab("Core/ViewerAudio.swift", "script"))
sample = grab("Core/Directory.swift", "page", raw=False).replace("-apple-system", "'Segoe UI',system-ui")
(out / "sample.html").write_text(sample)
print("Scripts updated in", out)
