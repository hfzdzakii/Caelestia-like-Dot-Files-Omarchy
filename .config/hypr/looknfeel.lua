-- Change the default Omarchy look'n'feel.
-- Level 1 Caelestia-inspired aesthetics: soft rounding, frosted glass blur,
-- subtle shadows, breathable gaps, and fluid Material-inspired motion.

-- Opt another application in to Omarchy's standard transparency.
-- Find its class with: hyprctl clients
-- o.transparent_window("my-app")
-- o.transparent_window("my-app", "0.9 0.85") -- Custom active/inactive opacity.

hl.config({
  general = {
    gaps_in = 6,
    gaps_out = 12,
    border_size = 2,
  },

  decoration = {
    rounding = 14,
    rounding_power = 4,

    blur = {
      enabled = true,
      size = 6,
      passes = 3,
      vibrancy = 0.25,
      ignore_opacity = true,
      new_optimizations = true,
    },

    shadow = {
      enabled = true,
      range = 20,
      render_power = 3,
      color = "rgba(00000044)",
    },
  },

  animations = {
    enabled = true,
  },
})

-- Smooth, fluid Material-inspired bezier curves
hl.curve("materialEmphasized", { type = "bezier", points = { { 0.05, 0.7 }, { 0.1, 1.0 } } })
hl.curve("fluidOut", { type = "bezier", points = { { 0.16, 1.0 }, { 0.3, 1.0 } } })
hl.curve("materialStandard", { type = "bezier", points = { { 0.2, 0.0 }, { 0.0, 1.0 } } })

hl.animation({ leaf = "border", enabled = true, speed = 5.0, bezier = "fluidOut" })
hl.animation({ leaf = "windows", enabled = true, speed = 4.2, bezier = "materialEmphasized" })
hl.animation({ leaf = "windowsIn", enabled = true, speed = 4.2, bezier = "materialEmphasized", style = "popin 85%" })
hl.animation({ leaf = "windowsOut", enabled = true, speed = 3.0, bezier = "fluidOut", style = "popin 85%" })
hl.animation({ leaf = "windowsMove", enabled = true, speed = 4.0, bezier = "materialEmphasized" })
hl.animation({ leaf = "fade", enabled = true, speed = 3.5, bezier = "fluidOut" })
hl.animation({ leaf = "fadeIn", enabled = true, speed = 3.0, bezier = "fluidOut" })
hl.animation({ leaf = "fadeOut", enabled = true, speed = 2.5, bezier = "fluidOut" })
hl.animation({ leaf = "layers", enabled = true, speed = 3.8, bezier = "materialEmphasized" })
hl.animation({ leaf = "layersIn", enabled = true, speed = 3.8, bezier = "materialEmphasized", style = "fade" })
hl.animation({ leaf = "layersOut", enabled = true, speed = 2.4, bezier = "fluidOut", style = "fade" })
hl.animation({ leaf = "fadeLayersIn", enabled = true, speed = 3.0, bezier = "fluidOut" })
hl.animation({ leaf = "fadeLayersOut", enabled = true, speed = 2.2, bezier = "fluidOut" })
-- Match workspace slide direction to the Omarchy bar orientation:
-- top/bottom -> horizontal ("slide"), left/right -> vertical ("slidevert").
local function read_omarchy_bar_position()
  local home = os.getenv("HOME") or ""
  local file = io.open(home .. "/.config/omarchy/shell.json", "r")
  if not file then return "top" end
  local content = file:read("*a") or ""
  file:close()

  local _, bar_open = content:find('"bar"%s*:%s*{')
  if not bar_open then return "top" end

  local depth = 1
  local in_string = false
  local escaped = false
  local i = bar_open + 1
  local len = #content

  while i <= len and depth > 0 do
    local ch = content:sub(i, i)
    if in_string then
      if escaped then
        escaped = false
      elseif ch == "\\" then
        escaped = true
      elseif ch == '"' then
        in_string = false
      end
      i = i + 1
    else
      if ch == "{" then
        depth = depth + 1
        i = i + 1
      elseif ch == "}" then
        depth = depth - 1
        i = i + 1
      elseif ch == '"' then
        if depth == 1 then
          local pos = content:match('^"position"%s*:%s*"(%a+)"', i)
          if pos then return pos end
        end
        in_string = true
        i = i + 1
      else
        i = i + 1
      end
    end
  end

  return "top"
end

local bar_position = read_omarchy_bar_position()
local workspace_slide_style = (bar_position == "left" or bar_position == "right") and "slidevert" or "slide"
hl.animation({ leaf = "workspaces", enabled = true, speed = 4.0, bezier = "materialEmphasized", style = workspace_slide_style })

-- Closing a maximized (Super+Alt+F) window keeps the mode: the next window takes its place maximized.
hl.config({ misc = { exit_window_retains_fullscreen = true } })

-- Smaller cursor (Omarchy default: 24).
hl.env("XCURSOR_SIZE", "20")
hl.env("HYPRCURSOR_SIZE", "20")
