#!/usr/bin/env python3
"""Emit installed Omarchy themes (name + accent/background swatch colors +
first background image) as JSON. Used by the launcher's quick theme-switcher
and the Settings app's Themes section. Reads colors.toml directly rather
than shelling awk/grep per theme."""
import json
import sys
import tomllib
from pathlib import Path

THEMES_DIR = Path("/usr/share/omarchy/themes")
CURRENT_NAME_FILE = Path.home() / ".local/state/omarchy/current/theme.name"
IMAGE_SUFFIXES = {".jpg", ".jpeg", ".png", ".webp", ".gif", ".bmp"}


def first_background(theme_dir: Path) -> str:
    bg_dir = theme_dir / "backgrounds"
    if not bg_dir.is_dir():
        return ""
    candidates = sorted(
        p for p in bg_dir.iterdir()
        if p.is_file() and p.suffix.lower() in IMAGE_SUFFIXES
    )
    return str(candidates[0]) if candidates else ""


def main():
    current = ""
    if CURRENT_NAME_FILE.is_file():
        current = CURRENT_NAME_FILE.read_text().strip()

    themes = []
    if THEMES_DIR.is_dir():
        for d in sorted(THEMES_DIR.iterdir()):
            colors_file = d / "colors.toml"
            if not colors_file.is_file():
                continue
            try:
                data = tomllib.loads(colors_file.read_text())
            except (tomllib.TOMLDecodeError, OSError):
                continue
            themes.append({
                "id": d.name,
                "accent": data.get("accent", "#7aa2f7"),
                "background": data.get("background", "#1a1b26"),
                "current": d.name == current,
                "wallpaper": first_background(d),
            })

    json.dump(themes, sys.stdout)


if __name__ == "__main__":
    main()
