#!/usr/bin/env bash
# Toggles bluetooth power via bluetoothctl (right-click on the bluetooth module).
set -euo pipefail

if bluetoothctl show 2>/dev/null | grep -q "Powered: yes"; then
  bluetoothctl power off >/dev/null
else
  bluetoothctl power on >/dev/null
fi
