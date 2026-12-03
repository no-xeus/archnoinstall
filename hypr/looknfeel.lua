-- Change the default Omarchy look'n'feel.

-- https://wiki.hypr.land/Configuring/Basics/Variables/#general
-- hl.config({
--   general = {
--     -- No gaps between windows or borders.
--     gaps_in = 0,
--     gaps_out = 0,
--     border_size = 0,
--
--     -- Change to niri-like side-scrolling layout.
--     layout = "scrolling",
--   },
-- })

-- https://wiki.hypr.land/Configuring/Basics/Variables/#decoration
-- hl.config({
--   decoration = {
--     -- Use round window corners.
--     rounding = 8,
--
--     -- Dim unfocused windows (0.0 = no dim, 1.0 = fully dimmed).
--     dim_inactive = true,
--     dim_strength = 0.15,
--   },
-- })

-- https://wiki.hypr.land/Configuring/Basics/Variables/#animations
-- hl.config({
--   animations = {
--     -- Disable all animations.
--     enabled = false,
--   },
-- })

-- https://wiki.hypr.land/Configuring/Basics/Variables/#layout
-- hl.config({
--   layout = {
--     -- Avoid overly wide single-window layouts on wide screens.
--     single_window_aspect_ratio = { 1, 1 },
--   },
-- })

-- https://wiki.hypr.land/Configuring/Layouts/Scrolling-Layout/
-- hl.config({
--   scrolling = {
--     -- See only one column per screen instead of two.
--     column_width = 0.97,
--   },
-- })

-- Terminals: transparency comes from kitty's background_opacity
-- (~/.config/kitty/kitty.conf), so drop Omarchy's window-wide default opacity
-- here to keep text crisp and avoid stacking two opacities.
o.window({ tag = "terminal" }, { tag = "-default-opacity", opacity = "1 1" })

-- Never change a monitor's color profile on its own. The BenQ on HDMI-A-2
-- advertises HDR10, so with the defaults a fullscreen video flagged HDR/wide
-- color switched it to HDR (10-bit, PQ) and back on exit: a mode change that
-- also makes that monitor drop and re-sync. send_content_type tells the
-- monitor "video/game" content, which can make it swap picture presets.
hl.config({ render = { cm_auto_hdr = 0, send_content_type = false } })
