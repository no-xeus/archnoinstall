#!/usr/bin/env python3
"""Waybar custom/db-meter module: live peak dBFS of the default sink's
monitor stream. Distinct from custom/sound's volume % -- this is a real
signal-level readout, computed straight from captured PCM (parec), not
derived from the volume/gain setting.
"""
import json
import math
import struct
import subprocess
import sys
import time

RATE = 44100
CHUNK_MS = 100
CHUNK_SAMPLES = RATE * CHUNK_MS // 1000
CHUNK_BYTES = CHUNK_SAMPLES * 2  # s16le mono
FLOOR_DB = -60.0
SINK_RECHECK_SECS = 2.0
RETRY_DELAY_SECS = 1.0


def default_monitor():
    out = subprocess.check_output(["pactl", "get-default-sink"], text=True).strip()
    return f"{out}.monitor"


def start_parec(monitor):
    return subprocess.Popen(
        [
            "parec",
            "-d", monitor,
            "--format=s16le",
            f"--rate={RATE}",
            "--channels=1",
            "--latency-msec=50",
        ],
        stdout=subprocess.PIPE,
        stderr=subprocess.DEVNULL,
    )


def peak_to_db(peak):
    if peak <= 0:
        return None  # true digital silence
    db = 20 * math.log10(peak / 32768.0)
    return max(db, FLOOR_DB)


def classify(db):
    if db is None or db <= FLOOR_DB:
        return "floor"
    if db > -1:
        return "clip"
    if db > -12:
        return "loud"
    return "normal"


def format_text(db):
    if db is None or db <= FLOOR_DB:
        return "-∞"
    return f"{db:+.0f}dB"


def emit(db):
    cls = classify(db)
    tooltip = "Output level: -∞ dBFS (peak)" if db is None else f"Output level: {db:.1f} dBFS (peak)"
    print(
        json.dumps({"text": format_text(db), "tooltip": tooltip, "class": cls}),
        flush=True,
    )


def emit_error(message):
    print(
        json.dumps({"text": "db --", "tooltip": message, "class": "error"}),
        flush=True,
    )


def read_exact(stream, n):
    buf = bytearray()
    while len(buf) < n:
        chunk = stream.read(n - len(buf))
        if not chunk:
            return None
        buf.extend(chunk)
    return bytes(buf)


def run():
    try:
        monitor = default_monitor()
    except Exception as e:
        emit_error(f"no default sink: {e}")
        time.sleep(RETRY_DELAY_SECS)
        return

    try:
        proc = start_parec(monitor)
    except FileNotFoundError:
        emit_error("parec not found")
        time.sleep(RETRY_DELAY_SECS)
        return

    last_check = time.monotonic()
    try:
        while True:
            data = read_exact(proc.stdout, CHUNK_BYTES)
            if data is None:
                break

            now = time.monotonic()
            if now - last_check > SINK_RECHECK_SECS:
                last_check = now
                try:
                    current = default_monitor()
                except Exception:
                    current = monitor
                if current != monitor:
                    monitor = current
                    proc.kill()
                    proc.wait()
                    proc = start_parec(monitor)
                    continue

            count = len(data) // 2
            samples = struct.unpack(f"<{count}h", data)
            peak = max(-min(samples, default=0), max(samples, default=0))
            emit(peak_to_db(peak))
    finally:
        proc.kill()
        proc.wait()


def main():
    while True:
        run()


if __name__ == "__main__":
    try:
        main()
    except KeyboardInterrupt:
        sys.exit(0)
