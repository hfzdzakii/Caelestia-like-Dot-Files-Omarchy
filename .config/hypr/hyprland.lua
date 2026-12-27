-- Learn how to configure Hyprland: https://wiki.hypr.land/Configuring/Start/

-- Omarchy's bootstrap keeps path setup out of this user config.
dofile((os.getenv("OMARCHY_PATH") or "/usr/share/omarchy") .. "/default/hypr/bootstrap.lua")

-- Disable all Omarchy default bindings. Add your own in hypr/bindings.lua.
-- omarchy_default_bindings = false
--
-- Or disable only bindings for Omarchy's preinstalled apps/web apps while
-- keeping core window-manager bindings:
-- omarchy_preinstalled_bindings = false

-- Load Omarchy defaults.
require("default.hypr.omarchy")

-- Put your personal overrides in these files. They're loaded after Omarchy's
-- defaults so package updates can improve the defaults without rewriting your
-- ~/.config/hypr files.
require("hypr.monitors")
require("hypr.input")
require("hypr.bindings")
require("hypr.looknfeel")
require("hypr.autostart")

-- Toggle config flags dynamically.
require("default.hypr.toggles")
require("hypr.glass") -- after the toggles: it builds on bar-glassy

-- Add any other personal Hyprland configuration below.
-- o.window("qemu", { workspace = "5" })

-- Keep Steam Friends List within 1080p @ 1.6x logical screen height (1200x675).
o.window({ class = "steam", title = "Friends List" }, { size = { 340, 560 }, center = true })

-- Open Steam Proton games (e.g. Silksong steam_app_1030300) in true fullscreen
-- so the left bar hides and 1080p XWayland windows are not clipped at 1.6x scale.
o.window("^steam_app_\\d+$", { fullscreen = true })

-- Focus newly opened windows on the active workspace and re-assert keyboard focus
-- briefly after map so XWayland/CEF/Electron apps don't drop initial
-- WM_TAKE_FOCUS input until you switch workspaces.
hl.on("window.open", function(window)
  if not window or not window.address then
    return
  end

  local class = window.class or ""
  local title = window.title or ""

  -- Skip empty XWayland drag/helper surfaces and Telegram focus-stealing popups.
  if class == "" and title == "" then
    return
  end
  if class == "org.telegram.desktop" then
    return
  end

  local addr = window.address
  local ws = window.workspace
  local active_ws = hl.get_active_workspace()

  -- Only focus windows opening on the current workspace so background launches
  -- on other workspaces never pull you away.
  if ws and active_ws and ws.id == active_ws.id then
    hl.dispatch(hl.dsp.focus({ window = "address:" .. addr }))
  end

  -- Re-assert focus once after layout/fullscreen animations settle.
  hl.timer(function()
    local active = hl.get_active_window()
    if active and active.address == addr then
      hl.dispatch(hl.dsp.focus({ window = "address:" .. addr }))
    end
  end, { timeout = 400, type = "oneshot" })
end)

-- Let self-animated shell drawers handle their own QML animations cleanly
-- without Hyprland fading or clipping them with a second layer animation.
hl.layer_rule({
  match = { namespace = "^(caelestia-(launcher|dashboard|session|popout-chrome)|muham-deck(-stack)?|muham-minimized(-hotedge)?|omarchy-osd(-(dual|power))?|omarchy-notifications|omarchy-keyboard-panel(-dismiss)?)$" },
  no_anim = true,
  animation = "none",
})
