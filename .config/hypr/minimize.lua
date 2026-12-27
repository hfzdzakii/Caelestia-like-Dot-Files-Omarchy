-- Minimize to the bottom drawer (Quickshell plugin muham.minimized).
--
-- Omarchy's own SUPER + M does nothing while its dock is off, so this moves the
-- window to the same special workspace itself. The drawer lists what is there.

local MINIMIZED = "special:minimized"

local function is_minimized(win)
  return win and win.workspace and win.workspace.name == MINIMIZED
end

-- The active window when given no address.
local function minimize(address)
  local win
  if address then win = hl.get_window("address:" .. address) else win = hl.get_active_window() end
  if not win or not win.address or is_minimized(win) then return end
  hl.dispatch(hl.dsp.window.move({
    workspace = MINIMIZED,
    follow = false,
    window = "address:" .. win.address,
  }))
end

local function focus(address)
  local target = "address:" .. address
  local win = hl.get_window(target)
  if not win or is_minimized(win) then return end
  hl.dispatch(hl.dsp.focus({ window = target }))
  hl.dispatch(hl.dsp.window.alter_zorder({ mode = "top", window = target }))
end

-- Bring a window back to the workspace in front of the user.
local function restore(address)
  local target = "address:" .. address
  local ws = hl.get_active_workspace(hl.get_active_monitor())
  if not ws or not is_minimized(hl.get_window(target)) then return end
  hl.dispatch(hl.dsp.window.move({ workspace = tostring(ws.id), follow = false, window = target }))
  focus(address)
end

-- Something else focused a minimized window (a notification, a link): restore it
-- instead of letting the hidden workspace slide over the desktop.
hl.on("workspace.special_active", function(ws)
  if not ws or ws.name ~= MINIMIZED then return end
  hl.timer(function()
    local win = hl.get_active_window()
    if is_minimized(win) then restore(win.address) end
  end, { timeout = 20, type = "oneshot" })
end)

o.minimize = { minimize = minimize, restore = restore, focus = focus }

o.rebind("SUPER + M", "Minimize window to the drawer", function() minimize() end)
o.bind("SUPER + CTRL + M", "Minimized windows drawer", "omarchy-shell muham-minimized toggle")

-- The titlebar's minimize button runs Omarchy's command, which is off with the
-- dock. Omarchy adds its buttons after this file loads, so swap the action then.
-- The plugin reloads the config once it is in, so it is always here by that pass.
local bars = hl.plugin.hyprbars
if bars then
  local add_button = bars.add_button
  pcall(function()
    bars.add_button = function(button)
      if button.shape == "minimize" then
        button.action = "hyprctl dispatch 'function() o.minimize.minimize(\"%WINDOW%\") end'"
      end
      return add_button(button)
    end
  end)
end
