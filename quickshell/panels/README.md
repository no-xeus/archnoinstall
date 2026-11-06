# quickshell panels — see ~/.config/waybar/README.md

This config is the popout-shelf half of the top bar system; Waybar is the
other half and drives this one via `qs ipc -c panels call panels toggle
<sound|network|bluetooth|display>`. Full dev notes (file map, gotchas,
theme pipeline, interaction map) live in `~/.config/waybar/README.md` —
kept in one place rather than duplicated here.
