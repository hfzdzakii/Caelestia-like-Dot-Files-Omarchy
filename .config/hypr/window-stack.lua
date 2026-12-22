-- MRU (Most Recently Used) Stack Window Switcher for ALT + TAB.
--
-- Behavior mirrors workspace-stack.lua (SUPER + TAB):
--   - Holding ALT and pressing TAB (or SHIFT + TAB) walks through a frozen
--     MRU snapshot of windows in the active workspace without changing focus
--     mid-cycle.
--   - Publishes cycle state to $XDG_RUNTIME_DIR/omarchy-deck-window-stack.json
--     so the Quickshell "muham.deck" drawer shows live window preview cards.
--   - Releasing ALT commits focus to the selected window (and raises it).

local DECK_PATH = (os.getenv("XDG_RUNTIME_DIR") or "/tmp") .. "/omarchy-deck-window-stack.json"
local deck_seq = nil

local cycle = {
  active = false,
  mon = nil,
  ws_key = nil,
  list = {},
  index = 1,
}
local watchdog_timer = nil

local function norm_addr(addr)
  if not addr then return "" end
  return tostring(addr):lower():gsub("^0x", "")
end

local function addr_selector(addr)
  local s = tostring(addr or "")
  if s:match("^0x") then return "address:" .. s end
  return "address:0x" .. s
end

local function is_alt_down()
  local ok_l, down_l = pcall(hl.is_key_down, "Alt_L")
  if ok_l and down_l then return true end
  local ok_r, down_r = pcall(hl.is_key_down, "Alt_R")
  if ok_r and down_r then return true end
  return false
end

local function deck_json_string(str)
  local escaped = tostring(str):gsub('[%c"\\]', function(c)
    if c == '"' then return '\\"' end
    if c == "\\" then return "\\\\" end
    return string.format("\\u%04x", c:byte())
  end)
  return '"' .. escaped .. '"'
end

local function deck_next_seq()
  if not deck_seq then
    local base = os.time() * 1000
    local f = io.open(DECK_PATH, "r")
    if f then
      local content = f:read("*a")
      f:close()
      local old = content and tonumber(content:match('"seq"%s*:%s*(%d+)'))
      if old and old > base then base = old end
    end
    deck_seq = base
  end
  deck_seq = deck_seq + 1
  return deck_seq
end

local function publish_deck(phase, mon_name, list, index1)
  pcall(function()
    local addrs = {}
    local items = {}
    for i, w in ipairs(list or {}) do
      local addr = tostring(w.address or "")
      addrs[i] = deck_json_string(addr)
      items[i] = string.format(
        '{"address":%s,"cls":%s,"title":%s}',
        deck_json_string(addr),
        deck_json_string(w.cls or ""),
        deck_json_string(w.title or "")
      )
    end
    local start_addr = list and list[1] and list[1].address or ""
    local json = string.format(
      '{"seq":%d,"phase":%s,"monitor":%s,"list":[%s],"items":[%s],"index":%d,"startWindow":%s,"ts":%.0f}',
      deck_next_seq(),
      deck_json_string(phase),
      deck_json_string(mon_name or ""),
      table.concat(addrs, ","),
      table.concat(items, ","),
      math.max((index1 or 1) - 1, 0),
      deck_json_string(start_addr),
      os.time() * 1000
    )
    local tmp = DECK_PATH .. ".tmp"
    local f = io.open(tmp, "w")
    if not f then return end
    local ok_w = f:write(json)
    f:close()
    if ok_w then os.rename(tmp, DECK_PATH) end
  end)
end

local function stop_watchdog()
  if watchdog_timer then
    pcall(function() watchdog_timer:set_enabled(false) end)
  end
end

local function reset_cycle_state()
  local mon = cycle.mon
  local list = cycle.list
  local idx = cycle.index
  cycle.active = false
  cycle.mon = nil
  cycle.ws_key = nil
  cycle.list = {}
  cycle.index = 1
  return mon, list, idx
end

local function commit_cycle()
  if not cycle.active then return end
  stop_watchdog()

  local mon, deck_list, deck_index = reset_cycle_state()
  local chosen = deck_list[deck_index]
  local start_item = deck_list[1]

  if mon and chosen and chosen.address then
    local active_mon = hl.get_active_monitor()
    local same_start = start_item and norm_addr(chosen.address) == norm_addr(start_item.address)
    if not same_start and active_mon and active_mon.name == mon then
      local target = addr_selector(chosen.address)
      if hl.get_window(target) then
        hl.dispatch(hl.dsp.focus({ window = target }))
        hl.dispatch(hl.dsp.window.alter_zorder({ mode = "top", window = target }))
      end
    end
  end

  publish_deck("idle", mon, deck_list, deck_index)
end

local function cancel_cycle()
  if not cycle.active then return end
  stop_watchdog()
  local mon, deck_list, deck_index = reset_cycle_state()
  publish_deck("idle", mon, deck_list, deck_index)
end

local function start_watchdog()
  if not watchdog_timer then
    watchdog_timer = hl.timer(function()
      if not cycle.active then
        stop_watchdog()
        return
      end
      if not is_alt_down() then
        commit_cycle()
      end
    end, { timeout = 60, type = "repeat" })
  else
    pcall(function() watchdog_timer:set_enabled(true) end)
  end
end

local function active_target_workspace(mon)
  local special = hl.get_active_special_workspace(mon)
  if special and special.name and special.name ~= "" then
    return special, "special:" .. special.name
  end
  local ws = hl.get_active_workspace(mon)
  if not ws then return nil, nil end
  local key = (ws.id and tostring(ws.id)) or tostring(ws.name or "")
  return ws, key
end

local function collect_workspace_windows(ws)
  local wins = {}
  local active = hl.get_active_window()
  local active_norm = active and norm_addr(active.address) or ""

  for _, w in ipairs(hl.get_workspace_windows(ws) or {}) do
    if w and w.address and w.mapped ~= false and not w.hidden then
      local rank = (type(w.focus_history_id) == "number") and w.focus_history_id or 1e6
      if active_norm ~= "" and norm_addr(w.address) == active_norm then
        rank = -1
      end
      table.insert(wins, {
        address = tostring(w.address),
        cls = tostring(w.class or ""),
        title = tostring(w.title or ""),
        rank = rank,
      })
    end
  end

  table.sort(wins, function(a, b)
    if a.rank ~= b.rank then return a.rank < b.rank end
    return a.address < b.address
  end)
  return wins
end

local function step(direction)
  local mon = hl.get_active_monitor()
  if not mon or not mon.name then return end
  local mon_name = mon.name

  local ws, ws_key = active_target_workspace(mon)
  if not ws then return end

  if cycle.active and (cycle.mon ~= mon_name or cycle.ws_key ~= ws_key) then
    cancel_cycle()
  end

  if not cycle.active then
    local snapshot = collect_workspace_windows(ws)
    if #snapshot <= 1 then return end

    cycle.active = true
    cycle.mon = mon_name
    cycle.ws_key = ws_key
    cycle.list = snapshot
    cycle.index = 1
    start_watchdog()
  end

  local count = #cycle.list
  if count <= 1 then
    cancel_cycle()
    return
  end

  if direction > 0 then
    cycle.index = (cycle.index % count) + 1
  else
    cycle.index = ((cycle.index - 2) % count) + 1
  end

  publish_deck("cycling", cycle.mon, cycle.list, cycle.index)
end

local function on_alt_release()
  if cycle.active and not is_alt_down() then
    commit_cycle()
  end
end

hl.on("workspace.active", function()
  if cycle.active then cancel_cycle() end
end)

hl.on("workspace.special_active", function()
  if cycle.active then cancel_cycle() end
end)

hl.on("window.active", function(win)
  if not cycle.active then return end
  -- Cancel if focus shifted externally (e.g. mouse click) during a cycle.
  local start_item = cycle.list[1]
  if win and start_item and norm_addr(win.address) ~= norm_addr(start_item.address) then
    cancel_cycle()
  end
end)

hl.on("window.destroy", function(win)
  if not cycle.active or not win or not win.address then return end
  local target = norm_addr(win.address)
  local removed_idx = nil
  for i, item in ipairs(cycle.list) do
    if norm_addr(item.address) == target then
      removed_idx = i
      table.remove(cycle.list, i)
      break
    end
  end
  if not removed_idx then return end
  if #cycle.list <= 1 then
    cancel_cycle()
    return
  end
  if removed_idx < cycle.index then
    cycle.index = cycle.index - 1
  elseif cycle.index > #cycle.list then
    cycle.index = #cycle.list
  end
  publish_deck("cycling", cycle.mon, cycle.list, cycle.index)
end)

o.rebind("ALT + TAB", "Next window (MRU stack)", function() step(1) end)
o.rebind("ALT + SHIFT + TAB", "Previous window (MRU stack)", function() step(-1) end)

local alt_release_opts = {
  release = true,
  transparent = true,
  ignore_mods = true,
  non_consuming = true,
}
hl.bind("Alt_L", on_alt_release, alt_release_opts)
hl.bind("Alt_R", on_alt_release, alt_release_opts)

o.window_stack = {
  step = step,
  commit = commit_cycle,
  cancel = cancel_cycle,
}
