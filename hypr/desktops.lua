-- Per-monitor desktops (2026-09-27). Every monitor has its own desktops
-- 1..X instead of sharing Hyprland's global workspace numbers: monitor k
-- (the bar's numbering) owns the global ids (k-1)*10 + 1 .. (k-1)*10 + X,
-- so DP-3 = 1..X and the second monitor = 11..1X. Which monitor is k and
-- each monitor's X come from the Settings app (Settings > Workspaces),
-- written to hypr/desktops-data.lua; the matching persistent workspace
-- rules are in hypr/workspaces.lua (same writer). Source of truth:
-- ~/.local/state/quickshell/settings-desktops.json.
--
-- Hand-written, not generated: only desktops-data.lua is rewritten by the
-- Settings app. Loaded after hypr.bindings so these replace Omarchy's
-- global-number binds from default/hypr/bindings/tiling.lua.
--
--   SUPER + 1..0                 desktop N of the focused monitor
--   SUPER + SHIFT + 1..0         move window there (follow)
--   SUPER + SHIFT + ALT + 1..0   move window there silently
--   SUPER + TAB / SHIFT + TAB    next/previous desktop on this monitor
--   SUPER + scroll               same
--   SUPER + F1..F4               focus monitor 1..4 (cursor to its center)
--   SUPER + SHIFT + F1..F4       send window to that monitor's current desktop
--   SUPER + SHIFT + ALT + arrows send window to the adjacent monitor's
--                                current desktop (Omarchy moved the whole
--                                workspace, which broke per-monitor numbering)
--
-- `qs_desktops` is global so the logic can be driven without a keyboard:
--   hyprctl repl 'qs_desktops.focus(2)'

local ok, data = pcall(require, "hypr.desktops-data")
if not ok or type(data) ~= "table" or type(data.monitors) ~= "table" then
  return -- no Settings state yet: Omarchy's global binds stay as they are
end

local M = { data = data }
_G.qs_desktops = M

local function entry(name)
  for k, m in ipairs(data.monitors) do
    if m.name == name then
      return m, k
    end
  end
end

-- Global workspace id of desktop n on a monitor (default: focused), nil if
-- the monitor isn't configured or has fewer than n desktops.
function M.id(n, monitor)
  monitor = monitor or hl.get_active_monitor()
  local e = monitor and entry(monitor.name)
  if not e or n < 1 or n > e.count then
    return nil
  end
  return e.base + n
end

function M.focus(n)
  local id = M.id(n)
  if id then
    hl.dispatch(hl.dsp.focus({ workspace = tostring(id) }))
  end
end

function M.move(n, follow)
  local id = M.id(n)
  if not id then
    return
  end
  if follow == false then
    hl.dispatch(hl.dsp.window.move({ workspace = tostring(id), follow = false }))
  else
    hl.dispatch(hl.dsp.window.move({ workspace = tostring(id) }))
  end
end

local function center(mon)
  local s = (mon.scale and mon.scale > 0) and mon.scale or 1
  return { x = math.floor(mon.x + mon.width / s / 2), y = math.floor(mon.y + mon.height / s / 2) }
end

-- Focus monitor k and put the mouse on it (same as the bar's left-click).
function M.monitor(k)
  local e = data.monitors[k]
  local mon = e and hl.get_monitor(e.name)
  if not mon or not mon.width then
    return
  end
  hl.dispatch(hl.dsp.focus({ monitor = e.name }))
  hl.dispatch(hl.dsp.cursor.move(center(mon)))
end

-- Active window -> the desktop currently shown on monitor `name`.
local function send_to(name)
  local ws = hl.get_active_workspace(name)
  if ws and ws.id then
    hl.dispatch(hl.dsp.window.move({ workspace = tostring(ws.id) }))
  end
end

function M.send(k)
  local e = data.monitors[k]
  if e then
    send_to(e.name)
  end
end

-- Nearest monitor in a direction, by centers (l/r/u/d).
function M.send_dir(dir)
  local cur = hl.get_active_monitor()
  if not cur then
    return
  end
  local c = center(cur)
  local best, best_d
  for _, m in ipairs(hl.get_monitors()) do
    if m.name ~= cur.name and m.width then
      local p = center(m)
      local dx, dy = p.x - c.x, p.y - c.y
      local ahead = (dir == "l" and dx < 0) or (dir == "r" and dx > 0) or (dir == "u" and dy < 0) or (dir == "d" and dy > 0)
      local d = dx * dx + dy * dy
      if ahead and (not best_d or d < best_d) then
        best, best_d = m, d
      end
    end
  end
  if best then
    send_to(best.name)
  end
end

local function rebind(keys, description, fn)
  hl.unbind(keys)
  o.bind(keys, description, fn)
end

for n = 1, 10 do
  local key = "code:" .. tostring(n + 9)
  rebind("SUPER + " .. key, "Switch to desktop " .. n .. " on this monitor", function() M.focus(n) end)
  rebind("SUPER + SHIFT + " .. key, "Move window to desktop " .. n .. " on this monitor", function() M.move(n) end)
  rebind("SUPER + SHIFT + ALT + " .. key, "Move window silently to desktop " .. n .. " on this monitor", function() M.move(n, false) end)
end

rebind("SUPER + TAB", "Next desktop on this monitor", hl.dsp.focus({ workspace = "m+1" }))
rebind("SUPER + SHIFT + TAB", "Previous desktop on this monitor", hl.dsp.focus({ workspace = "m-1" }))
rebind("SUPER + mouse_down", "Next desktop on this monitor", hl.dsp.focus({ workspace = "m+1" }))
rebind("SUPER + mouse_up", "Previous desktop on this monitor", hl.dsp.focus({ workspace = "m-1" }))

for k = 1, 4 do
  rebind("SUPER + F" .. k, "Focus monitor " .. k, function() M.monitor(k) end)
  rebind("SUPER + SHIFT + F" .. k, "Send window to monitor " .. k, function() M.send(k) end)
end

for dir, key in pairs({ l = "LEFT", r = "RIGHT", u = "UP", d = "DOWN" }) do
  rebind("SUPER + SHIFT + ALT + " .. key, "Send window to monitor " .. ({ l = "left", r = "right", u = "above", d = "below" })[dir], function() M.send_dir(dir) end)
end
