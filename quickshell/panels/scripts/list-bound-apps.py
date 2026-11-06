#!/usr/bin/env python3
"""Emit the app-launch commands currently bound to a Hyprland key, as JSON,
for the launcher's recent-apps row (which skips apps you already reach by
keybind -- see AppUsage.qml's boundIds).

`hyprctl binds -j` alone can't answer this: Omarchy's Lua config registers
every bind as a closure, so the live list only shows `__lua <n>` as the
dispatcher. So this parses the Lua bind sources statically for the command
side, then keeps only the binds that `hyprctl binds -j` confirms are live
(same mods + key + description) -- which takes care of
o.preinstalled_bindings_enabled() blocks and hl.unbind() overrides without
evaluating any Lua.

Output: [{ "desc": str, "tokens": [str, ...], "cmd": str }]. Any failure
prints [] so the launcher never breaks over this.
"""
import json
import os
import re
import shlex
import subprocess
import sys
from pathlib import Path

SOURCES = sorted(Path("/usr/share/omarchy/default/hypr/bindings").glob("*.lua")) + [
    Path.home() / ".config/hypr/bindings.lua",
]

MODS = {"SHIFT": 1, "CAPS": 2, "CTRL": 4, "CONTROL": 4, "ALT": 8, "MOD2": 16, "MOD3": 32, "SUPER": 64, "WIN": 64, "LOGO": 64, "MOD4": 64, "MOD5": 128}

STR = r'"((?:[^"\\]|\\.)*)"|\'((?:[^\'\\]|\\.)*)\''
BIND_RE = re.compile(r'^\s*o\.bind\(\s*(?:' + STR + r')\s*,\s*(?:' + STR + r'|nil)\s*,\s*(.*)$')
UNBIND_RE = re.compile(r'^\s*hl\.unbind\(\s*(?:' + STR + r')\s*\)')
TABLE_KEY_RE = re.compile(r'\b(omarchy|launch|tui)\s*=\s*(?:' + STR + r')')
LEADING_STR_RE = re.compile(r'^\s*(?:' + STR + r')')


def _s(m, i):
    return m.group(i) if m.group(i) is not None else m.group(i + 1)


def parse_keys(keys):
    parts = [p.strip() for p in keys.split("+")]
    mask = 0
    key = ""
    for p in parts:
        if p.upper() in MODS:
            mask |= MODS[p.upper()]
        else:
            key = p
    return mask, key.lower()


def action_tokens(rest):
    """-> (cmd, tokens) for a literal action, or None for a dynamic one."""
    m = LEADING_STR_RE.match(rest)
    if m:
        cmd = _s(m, 1)
        try:
            toks = shlex.split(cmd)
        except ValueError:
            toks = cmd.split()
        tokens = [os.path.basename(toks[0])] if toks else []
        return cmd, tokens
    if rest.lstrip().startswith("{"):
        m = TABLE_KEY_RE.search(rest)
        if not m:
            return None  # webapp = ... etc. -- no desktop entry to match
        kind, value = m.group(1), _s(m, 2)
        first = value.split()[0] if value.split() else value
        tokens = [os.path.basename(first)]
        if kind == "omarchy":
            tokens.append("omarchy-launch-" + first)
        return value, tokens
    return None


def main():
    binds = {}  # (mask, key, desc) -> {desc, tokens, cmd}; later sources override
    for src in SOURCES:
        try:
            lines = src.read_text(encoding="utf-8").splitlines()
        except OSError:
            continue
        for line in lines:
            if line.lstrip().startswith("--"):
                continue
            m = UNBIND_RE.match(line)
            if m:
                mask, key = parse_keys(_s(m, 1))
                binds = {k: v for k, v in binds.items() if (k[0], k[1]) != (mask, key)}
                continue
            m = BIND_RE.match(line)
            if not m:
                continue
            mask, key = parse_keys(_s(m, 1))
            desc = _s(m, 3) or ""
            act = action_tokens(m.group(5))
            if act is None:
                continue
            cmd, tokens = act
            binds[(mask, key, desc)] = {"desc": desc, "tokens": tokens, "cmd": cmd}

    live = json.loads(subprocess.run(["hyprctl", "binds", "-j"], capture_output=True, text=True, timeout=3).stdout)
    live_keys = {(b.get("modmask", 0), (b.get("key") or "").lower(), b.get("description") or "") for b in live}
    json.dump([v for k, v in binds.items() if k in live_keys], sys.stdout)


if __name__ == "__main__":
    try:
        main()
    except Exception:
        sys.stdout.write("[]")
