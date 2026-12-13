-- =============================================
--   archenemy - keyboard.lua (warstwa WSPÓLNA)
--   Uniwersalne klawisze multimedialne.
--
--   Bindy zależne od sprzętu (np. klawisze ASUS ROG)
--   są per-maszyna i lądują w generowanym pliku
--   hardware-keys.lua (tworzy go install.sh).
--
--   Konwencja formatu (parsuje ją appbinds.sh — [s] w Super+A):
--   każdy bind w JEDNEJ linii zaczynającej się od `hl.bind(`.
-- =============================================

-- Głośność ({ repeating = true } = dawne binde: trzymanie klawisza powtarza)
-- `; pkill -RTMIN+10 waybar` = natychmiastowe odświeżenie paska głośności
-- (moduł custom/volumebar, signal 10) po klawiszu sprzętowym.
hl.bind("XF86AudioRaiseVolume", hl.dsp.exec_cmd("wpctl set-volume -l 1.5 @DEFAULT_AUDIO_SINK@ 5%+; pkill -RTMIN+10 waybar"), { repeating = true })
hl.bind("XF86AudioLowerVolume", hl.dsp.exec_cmd("wpctl set-volume @DEFAULT_AUDIO_SINK@ 5%-; pkill -RTMIN+10 waybar"), { repeating = true })
hl.bind("XF86AudioMute", hl.dsp.exec_cmd("wpctl set-mute @DEFAULT_AUDIO_SINK@ toggle; pkill -RTMIN+10 waybar"))
hl.bind("XF86AudioMicMute", hl.dsp.exec_cmd("wpctl set-mute @DEFAULT_AUDIO_SOURCE@ toggle"))

-- Multimedia
hl.bind("XF86AudioPlay", hl.dsp.exec_cmd("playerctl play-pause"))
hl.bind("XF86AudioPause", hl.dsp.exec_cmd("playerctl play-pause"))
hl.bind("XF86AudioNext", hl.dsp.exec_cmd("playerctl next"))
hl.bind("XF86AudioPrev", hl.dsp.exec_cmd("playerctl previous"))

-- Powtórzenia dostają identyfikator naciśnięcia. Puszczenie klawisza zamyka
-- serię nawet po zmianie modyfikatorów, blokady ekranu lub submapy.
local laptop_screen = "~/archenemy/scripts/hypr/laptop-screen.sh"
local down_press = 0
local down_session = string.format("%x", math.random(0, 0x7fffffff))
local down_held = false
local function brightness_down()
    if not down_held then down_press = down_press + 1 end
    hl.exec_cmd(laptop_screen .. " down " .. down_session .. "-" .. down_press .. (down_held and " repeat" or ""))
    down_held = true
end
local function brightness_down_release() down_held = false end

hl.bind("XF86MonBrightnessUp", hl.dsp.exec_cmd(laptop_screen .. " up"), { repeating = true })
hl.bind("XF86MonBrightnessDown", brightness_down, { repeating = true })
hl.bind("XF86MonBrightnessDown", brightness_down_release, { release = true, ignore_mods = true, locked = true, dont_inhibit = true, submap_universal = true, allow_input_capture = true, non_consuming = true })

hl.on("monitor.removed", function() hl.exec_cmd(laptop_screen .. " recover") end)
