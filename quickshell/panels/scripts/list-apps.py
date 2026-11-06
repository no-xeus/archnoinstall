#!/usr/bin/env python3
"""Emit installed .desktop applications as JSON for the launcher panel.

No `Quickshell.Services.Applications`/DesktopEntries module exists in this
box's Quickshell build (0.3.0 -- checked /usr/lib/qt6/qml/Quickshell/Services,
only Greetd/Mpris/Notifications/Pam/Pipewire/Polkit/SystemTray/UPower are
there), so this hand-rolls the .desktop scan instead. Launching still goes
through `gtk-launch <id>` (not the parsed Exec= here) so Terminal=true /
field-code handling stays correct -- Exec is only read for informational
purposes, never invoked directly.
"""
import configparser
import json
import os
import re
import shlex
import sys
from pathlib import Path

SEARCH_DIRS = [
    "/usr/share/applications",
    "/usr/local/share/applications",
    str(Path.home() / ".local/share/applications"),
    "/var/lib/flatpak/exports/share/applications",
    str(Path.home() / ".local/share/flatpak/exports/share/applications"),
]


def exec_basename(exec_line: str) -> str:
    """First real program in an Exec= line, basename only -- used by the
    launcher's usage tracker (window class -> app) and by
    list-bound-apps.py's keybinding match. Skips env/VAR=val/uwsm-app
    wrappers; `flatpak run X` yields X."""
    try:
        toks = shlex.split(exec_line)
    except ValueError:
        toks = exec_line.split()
    i = 0
    while i < len(toks):
        t = toks[i]
        base = os.path.basename(t)
        if base == "env" or ("=" in t and not t.startswith("-")):
            i += 1
        elif base == "uwsm-app":
            i += 1
            if i < len(toks) and toks[i] == "--":
                i += 1
        elif base == "flatpak" and i + 1 < len(toks) and toks[i + 1] == "run":
            rest = [x for x in toks[i + 2:] if not x.startswith("-")]
            return rest[0] if rest else ""
        else:
            return base
    return ""


def parse_desktop_file(path: Path):
    cp = configparser.ConfigParser(interpolation=None, strict=False)
    try:
        cp.read(path, encoding="utf-8")
    except (configparser.Error, UnicodeDecodeError, OSError):
        return None
    if "Desktop Entry" not in cp:
        return None
    entry = cp["Desktop Entry"]

    if entry.get("Type", "Application") != "Application":
        return None
    if entry.getboolean("NoDisplay", fallback=False):
        return None
    if entry.getboolean("Hidden", fallback=False):
        return None
    name = entry.get("Name")
    if not name:
        return None

    return {
        "id": path.stem,
        "name": name,
        "genericName": entry.get("GenericName", ""),
        "icon": entry.get("Icon", ""),
        "categories": entry.get("Categories", ""),
        "terminal": entry.getboolean("Terminal", fallback=False),
        "wmClass": entry.get("StartupWMClass", ""),
        "exec": exec_basename(entry.get("Exec", "")),
        # Whole Exec= minus %f/%U-style field codes -- lets
        # list-bound-apps.py match a bind whose command is the exact same
        # line (e.g. the Settings entry's `qs ipc ...` vs SUPER+I).
        "cmd": re.sub(r"\s*%[a-zA-Z]", "", entry.get("Exec", "")).strip(),
    }


def main():
    apps = {}
    for d in SEARCH_DIRS:
        dp = Path(d)
        if not dp.is_dir():
            continue
        for f in sorted(dp.glob("*.desktop")):
            parsed = parse_desktop_file(f)
            if parsed:
                apps[parsed["id"]] = parsed  # later dirs (user-level) win

    result = sorted(apps.values(), key=lambda a: a["name"].lower())
    json.dump(result, sys.stdout)


if __name__ == "__main__":
    main()
