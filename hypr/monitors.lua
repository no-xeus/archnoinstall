-- Monitors are matched by their EDID description ("desc:"), not by
-- connector, so the same layout applies whether a screen is plugged into
-- the GPU (card1: DP-1..3, HDMI-A-1) or the motherboard (card0: DP-4,
-- DP-5, HDMI-A-2). Connector-named state elsewhere (desktops, wallpaper,
-- lock screen) is kept in sync by scripts/monitor-ports.sh.
--
-- NOTE: nwg-displays rewrites this file with connector names on Save --
-- swap the outputs back to desc: afterwards.

-- Main: HKC 24E3 (GPU: DP-3, motherboard: DP-4/DP-5)
hl.monitor({
    output = "desc:HKC OVERSEAS LIMITED 24E3 0000000000001",
    mode = "1920x1080@144.0",
    position = "1920x0",
    scale = 1.0,
    vrr = 0
})
-- Second: BenQ EX240N (GPU: HDMI-A-1, motherboard: HDMI-A-2)
hl.monitor({
    output = "desc:BNQ BenQ EX240N ETX8P03703SL0",
    mode = "1920x1080@144.0",
    position = "0x0",
    scale = 1,
    vrr = 0
})
