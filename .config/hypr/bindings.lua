-- Keep only your personal keybinding overrides here. Add new bindings with
-- o.bind or replace defaults with o.rebind.

-- See current bindings and descriptions:
--   omarchy menu keybindings --print

-- To disable every Omarchy default binding, set this in
-- ~/.config/hypr/hyprland.lua before require("default.hypr.omarchy"), then add
-- only the bindings you want below:
--   omarchy_default_bindings = false

-- To disable all preinstalled app/webapp bindings, set:
--   omarchy_preinstalled_bindings = false

-- Add a new binding.
-- o.bind("SUPER + SHIFT + R", "SSH", "alacritty -e ssh your-server")

-- Change an existing binding. o.rebind takes the same arguments as o.bind.
-- This example replaces the default file manager with Flea.
-- o.rebind("SUPER + SHIFT + F", "File manager", { launch = "flea" })

-- Disable a default binding without replacing it.
-- hl.unbind("SUPER + SHIFT + B")

-- Logitech MX Keys examples:
-- o.bind("SUPER + H", nil, "voxtype record toggle")
-- o.bind("SUPER + PERIOD", nil, { panel = "omarchy.emojis" })

-- Pop-out default (1300x900) is bigger than the laptop's logical screen (1200x675 at scale 1.6),
-- so the window got clipped. Use a size that fits.
o.rebind("SUPER + O", "Pop window out (float & pin)", "omarchy-hyprland-window-pop 960 540")

-- Floating keeps the tiled size by default, which is nearly the whole screen for
-- a lone window. Start at 60% of the monitor, centered, instead.
o.rebind("SUPER + T", "Toggle window floating/tiling", function()
  local win = hl.get_active_window()
  if not win or not win.address then return end
  local target = "address:" .. win.address
  if win.floating then
    hl.dispatch(hl.dsp.window.float({ action = "off", window = target }))
    return
  end

  -- A full-width or fullscreen window would ignore the new size.
  if (win.fullscreen or 0) ~= 0 then
    hl.dispatch(hl.dsp.window.fullscreen_state({ internal = 0, client = 0, window = target }))
  end
  hl.dispatch(hl.dsp.window.float({ action = "on", window = target }))
  local mon = win.monitor or hl.get_active_monitor()
  if not mon then return end
  local w, h = mon.width / mon.scale, mon.height / mon.scale
  if (mon.transform or 0) % 2 == 1 then w, h = h, w end
  hl.dispatch(hl.dsp.window.resize({ x = math.floor(w * 0.6), y = math.floor(h * 0.62), window = target }))
  hl.dispatch(hl.dsp.window.center({ window = target }))
end)

-- Remove unwanted default bindings (also removes them from Super + K).
hl.unbind("SUPER + SHIFT + code:201") -- Copilot -> Omarchy menu
hl.unbind("SUPER + CTRL + T")         -- Theme menu
hl.unbind("SUPER + CTRL + W")         -- Background switcher (keep SUPER + CTRL + SPACE)
hl.unbind("SUPER + SHIFT + RETURN")   -- Browser (reserve RETURN for Terminal/Tmux/Herdr)
-- Mission Control window overview (replaces default Close window; keep SUPER + Q).
o.rebind("SUPER + W", "Mission Control", "omarchy-shell shell toggle muham.overview")
hl.unbind("SUPER + SPACE")            -- Omarchy menu (moved to SUPER + ALT + R)
hl.unbind("SUPER + SHIFT + CTRL + SPACE") -- Theme menu (moved to SUPER + SHIFT + SPACE)
hl.unbind("SUPER + CTRL + P")         -- Power profile panel (unused on custom bar)

-- Move Browser bindings off SHIFT.
hl.unbind("SUPER + SHIFT + B")
o.bind("SUPER + B", "Browser", { omarchy = "browser" })

hl.unbind("SUPER + SHIFT + ALT + B")
o.bind("SUPER + ALT + B", "Browser (private)", { omarchy = "browser --private" })

-- Level 2 Caelestia aesthetics: Material You dynamic wallpaper & palette generator
-- Replaces SUPER + ALT + SPACE (was: Apps).
o.rebind("SUPER + ALT + SPACE", "Wallpaper deck (Material You)", "omarchy-shell muham-deck openMode wallpaper")
-- Same deck on SUPER + CTRL + SPACE (was: default Background switcher menu).
o.rebind("SUPER + CTRL + SPACE", "Wallpaper deck (Material You)", "omarchy-shell muham-deck openMode wallpaper")
o.bind("SUPER + SHIFT + CTRL + ALT + SPACE", "Random Material You wallpaper", "/home/muham/.local/bin/omarchy-material-wallpaper --random")
-- Clipboard history in the same deck (was: Omarchy clipboard panel). Delete this line to get the panel back.
o.rebind("SUPER + CTRL + V", "Clipboard deck", "omarchy-shell muham-deck openMode clipboard")
-- Emoji grid in the same deck (was: Omarchy emojis panel).
o.rebind("SUPER + CTRL + E", "Emoji deck", "omarchy-shell muham-deck openMode emoji")

-- Swap SUPER + R (was: Apps grid) with Caelestia Quick Launcher.
o.bind("SUPER + R", "Caelestia Quick Launcher", "omarchy-shell shell toggle caelestia.launcher")

-- Level 3 Caelestia aesthetics: Bezel-Merged Top Drawer & Material Session Overlay
o.bind("SUPER + D", "Caelestia Top Drawer", "omarchy-shell caelestia-dashboard toggleTab dashboard")
-- Swap SUPER + ESCAPE (was: System menu) with Material Session Overlay
o.rebind("SUPER + ESCAPE", "Caelestia Session Overlay", "omarchy-shell shell toggle caelestia.session")
o.bind("SUPER + SHIFT + ESCAPE", "System menu", { menu = "system" })

-- Level 3 Extended Caelestia plugins (Notification Center, Utilities, Launcher, Style Studio)
o.bind("SUPER + ALT + N", "Notification Center", "omarchy-shell shell toggle caelestia.notif-center")
o.bind("SUPER + ALT + T", "Top Drawer (Tools)", "omarchy-shell caelestia-dashboard toggleTab tools")
-- Reminders live in the drawer's calendar, where they survive a restart (was: Omarchy's own).
o.rebind("SUPER + CTRL + R", "New reminder", "omarchy-shell caelestia-dashboard addReminder")
o.rebind("SUPER + CTRL + ALT + R", "Show reminders", "omarchy-shell caelestia-dashboard toggleTab calendar")
hl.unbind("SUPER + SHIFT + CTRL + R") -- Clear reminders
o.bind("SUPER + ALT + R", "Omarchy menu", { menu = "root" })
o.bind("SUPER + SHIFT + R", "Apps", "omarchy-shell omarchy.dock apps")
o.rebind("SUPER + SHIFT + SPACE", "Theme deck", "omarchy-shell muham-deck openMode theme")
o.bind("SUPER + CTRL + ALT + SPACE", "Wallpaper & Style Studio", "omarchy-shell shell toggle caelestia.style")

-- Lid switch: always turn off display immediately when lid closes (even on AC
-- where cat screensaver stays active while open), and restore cleanly on open.
o.rebind("switch:on:Lid Switch", nil, "/home/muham/.local/bin/omarchy-lid-close-smart", { locked = true })
o.rebind("switch:off:Lid Switch", nil, "/home/muham/.local/bin/omarchy-lid-open-smart", { locked = true })

-- MRU stack workspace switcher for SUPER + TAB / SUPER + SHIFT + TAB.
require("hypr.workspace-stack")

-- MRU stack window switcher for ALT + TAB / ALT + SHIFT + TAB.
require("hypr.window-stack")

-- SUPER + M minimizes to the bottom drawer (muham.minimized), SUPER + CTRL + M opens it.
require("hypr.minimize")

-- Require pressing SUPER + Q twice within 2 seconds to close the active window,
-- showing an OSD confirmation pill on the first press.
do
  local pending_addr = nil
  local pending_gen = 0
  local confirm_ms = 2000

  o.rebind("SUPER + Q", "Close window (press 2x)", function()
    -- Mission Control covers the desktop: act on its selected card, not on the
    -- window hidden underneath. It does its own press-twice confirmation.
    if #hl.get_layers({ namespace = "muham-overview" }) > 0 then
      hl.exec_cmd("omarchy-shell shell summon muham.overview " .. o.shell_quote('{"action":"closeSelected"}'))
      return
    end

    local win = hl.get_active_window()
    if not win or not win.address then
      return
    end

    if pending_addr == win.address then
      pending_addr = nil
      pending_gen = pending_gen + 1
      hl.exec_cmd("omarchy-shell -q osd close")
      hl.dispatch(hl.dsp.window.close())
      return
    end

    pending_addr = win.address
    pending_gen = pending_gen + 1
    local gen = pending_gen

    hl.exec_cmd("omarchy-osd -i leave -m " .. o.shell_quote("Press Super+Q again to close") .. " -d " .. confirm_ms)

    hl.timer(function()
      if pending_gen == gen then
        pending_addr = nil
      end
    end, { timeout = confirm_ms, type = "oneshot" })
  end)
end

-- Docker TUI per compose project: pick a project first, then lazydocker scoped to it.
-- Replaces the default SUPER + SHIFT + D (lazydocker with every container mixed).
o.rebind("SUPER + SHIFT + D", "Docker (per project)", { tui = "/home/muham/.local/bin/omarchy-docker-project-tui" })

hl.bind("CTRL + ALT + P", hl.dsp.global("com.t3tools.T3Code:capture-window"))

-- Cycle laptop power profile (Turbo / Balance / Power Saver) and show right-edge PowerDrawer.
-- Only bind MSI WMI / scenario keysyms (triggered by Fn+F7 or F7 when Fn-lock is active),
-- leaving plain F7 unbound for normal application use.
o.bind("XF86Launch1", "Cycle power mode", "omarchy-shell -q osd powerCycle")
o.bind("XF86Launch2", nil, "omarchy-shell -q osd powerCycle")
o.bind("XF86Launch6", nil, "omarchy-shell -q osd powerCycle")
o.bind("XF86Tools", nil, "omarchy-shell -q osd powerCycle")
o.bind("F15", nil, "omarchy-shell -q osd powerCycle")
o.bind("code:248", nil, "omarchy-shell -q osd powerCycle")
