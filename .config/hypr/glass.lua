-- The Glassy look (Style Studio > Surface): Omarchy blurs only behind the bar.
-- Blur behind the frame, drawers and popouts too, while Glassy is on.
local state = os.getenv("XDG_STATE_HOME") or (os.getenv("HOME") .. "/.local/state")
local flag = io.open(state .. "/omarchy/toggles/hypr/bar-glassy.lua", "r")
if not flag then return end
flag:close()

-- Softer than Omarchy's glass, so text behind a drawer melts away, and dark
-- enough that light text stays readable over a white window.
hl.config({
  decoration = {
    blur = { size = 6, passes = 3, brightness = 0.65, vibrancy = 0.5, noise = 0.012 },
  },
})

-- xray: every surface blurs the wallpaper alone. Blurring what is really behind
-- each one gave the bar, frame and drawers different tints where they meet, and
-- let the frame's outline show through a drawer lying on it.
hl.layer_rule({
  match = { namespace = "^omarchy-bar$" },
  xray = true,
})

hl.layer_rule({
  match = { namespace = "^(caelestia-(frame|launcher|dashboard)|muham-deck(-stack)?|muham-minimized|omarchy-osd(-(dual|power))?|omarchy-notifications|omarchy-keyboard-panel)$" },
  blur = true,
  xray = true,
  ignore_alpha = 0.3,
})

-- Above its 0.5 dimmed backdrop, so only the card itself is glass.
hl.layer_rule({
  match = { namespace = "^caelestia-style$" },
  blur = true,
  xray = true,
  ignore_alpha = 0.55,
})

-- Same for the session drawer and its 0.62 backdrop.
hl.layer_rule({
  match = { namespace = "^caelestia-session$" },
  blur = true,
  xray = true,
  ignore_alpha = 0.7,
})
