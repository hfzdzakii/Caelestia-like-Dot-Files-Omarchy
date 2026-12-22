-- MRU (Most Recently Used) Stack Workspace Switcher for SUPER + TAB.
--
-- Behavior:
--   - Maintains a per-monitor MRU stack of existing non-special workspaces
--     (index 1 is always the active/most-recently-used workspace).
--   - Any normal workspace switch (SUPER + 1..9, bar click, gesture, etc.)
--     immediately moves that workspace to the top of the stack.
--   - Holding SUPER and pressing TAB (or SHIFT + TAB) walks through a frozen
--     snapshot of the MRU stack without reordering mid-cycle.
--   - Releasing SUPER commits the selected workspace to the top of the stack:
--       [1,2,3,4,5] -> pick 4 -> [4,1,2,3,5] -> pick 1 -> [1,4,2,3,5]
--       -> pick 3 -> [3,1,4,2,5] -> pick 1 -> [1,3,4,2,5] -> pick 5 -> [5,1,3,4,2]

local STATE_PATH = (os.getenv("XDG_RUNTIME_DIR") or "/tmp") .. "/omarchy-workspace-stack.state"

local stacks = {}
local cycle = {
  active = false,
  mon = nil,
  list = {},
  index = 1,
  expected_ws = nil,
  pending_ws = {},
}
local recent_dispatches = {}
local dispatch_gen = 0
local watchdog_timer = nil

local function is_valid_ws(ws)
  return ws ~= nil and not ws.special and type(ws.id) == "number" and ws.id > 0
end

local function is_super_down()
  local ok_l, down_l = pcall(hl.is_key_down, "Super_L")
  if ok_l and down_l then return true end
  local ok_r, down_r = pcall(hl.is_key_down, "Super_R")
  if ok_r and down_r then return true end
  return false
end

-- Deck state publishing (read by the Quickshell "muham.deck" workspace preview).
-- Purely additive: everything here is pcall-wrapped and never affects switching.
-- File contract: { seq, phase "idle"|"cycling", monitor, list[], index (0-based), startWorkspace, ts }.
-- seq strategy: module-level counter, +1 per write. It starts at max(seq found in the
-- previous file, os.time() * 1000), so a `hyprctl reload` (module state reset) or a
-- Hyprland restart can never make seq go backwards (that would need >1000 writes/second).
local DECK_PATH = (os.getenv("XDG_RUNTIME_DIR") or "/tmp") .. "/omarchy-deck-stack.json"
local deck_seq = nil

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

-- list: array of workspace ids (frozen snapshot), index1: 1-based position in `list`
-- (converted to the 0-based `index` of the file format here).
local function publish_deck(phase, mon_name, list, index1)
  pcall(function()
    local ids = {}
    for i, id in ipairs(list or {}) do
      ids[i] = string.format("%d", math.floor(id))
    end
    local start_ws = list and list[1]
    local json = string.format(
      '{"seq":%d,"phase":%s,"monitor":%s,"list":[%s],"index":%d,"startWorkspace":%d,"ts":%.0f}',
      deck_next_seq(),
      deck_json_string(phase),
      deck_json_string(mon_name or ""),
      table.concat(ids, ","),
      math.max((index1 or 1) - 1, 0),
      start_ws and math.floor(start_ws) or 0,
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

local function save_state()
  local file = io.open(STATE_PATH, "w")
  if not file then return end
  for mon_name, stack in pairs(stacks) do
    local parts = {}
    for _, id in ipairs(stack) do
      table.insert(parts, tostring(id))
    end
    file:write(mon_name .. ":" .. table.concat(parts, ",") .. "\n")
  end
  file:close()
end

local function load_state()
  local file = io.open(STATE_PATH, "r")
  if not file then return end
  for line in file:lines() do
    local mon_name, ids_str = line:match("^([^:]+):(.*)$")
    if mon_name and ids_str then
      local stack = {}
      local seen = {}
      for num in ids_str:gmatch("%d+") do
        local id = tonumber(num)
        if id and id > 0 and not seen[id] then
          seen[id] = true
          table.insert(stack, id)
        end
      end
      stacks[mon_name] = stack
    end
  end
  file:close()
end

local function monitor_workspace_set(mon_name)
  local existing = {}
  local ordered = {}
  for _, ws in ipairs(hl.get_workspaces() or {}) do
    if is_valid_ws(ws) and ws.monitor and ws.monitor.name == mon_name then
      if not existing[ws.id] then
        existing[ws.id] = true
        table.insert(ordered, ws.id)
      end
    end
  end
  table.sort(ordered)
  return existing, ordered
end

local function sync_monitor_stack(mon_name, active_ws_id)
  if not mon_name or mon_name == "" then return {} end

  local existing, ordered = monitor_workspace_set(mon_name)
  if active_ws_id and not existing[active_ws_id] then
    existing[active_ws_id] = true
    table.insert(ordered, active_ws_id)
    table.sort(ordered)
  end

  local prev = stacks[mon_name] or {}
  local next_stack = {}
  local seen = {}

  for _, id in ipairs(prev) do
    if existing[id] and not seen[id] then
      seen[id] = true
      table.insert(next_stack, id)
    end
  end

  for _, id in ipairs(ordered) do
    if not seen[id] then
      seen[id] = true
      table.insert(next_stack, id)
    end
  end

  if active_ws_id and existing[active_ws_id] then
    for i, id in ipairs(next_stack) do
      if id == active_ws_id then
        table.remove(next_stack, i)
        break
      end
    end
    table.insert(next_stack, 1, active_ws_id)
  end

  stacks[mon_name] = next_stack
  return next_stack
end

local function promote(mon_name, ws_id)
  if not mon_name or type(ws_id) ~= "number" or ws_id <= 0 then return end
  sync_monitor_stack(mon_name, ws_id)
  save_state()
end

local function remove_workspace(ws_id)
  if type(ws_id) ~= "number" then return end
  local changed = false
  for _, stack in pairs(stacks) do
    for i = #stack, 1, -1 do
      if stack[i] == ws_id then
        table.remove(stack, i)
        changed = true
      end
    end
  end
  if changed then save_state() end
end

local function stop_watchdog()
  if watchdog_timer then
    pcall(function() watchdog_timer:set_enabled(false) end)
  end
end

local function commit_cycle()
  if not cycle.active then return end
  stop_watchdog()

  local mon = cycle.mon
  local chosen_id = cycle.list[cycle.index]
  local deck_list, deck_index = cycle.list, cycle.index

  cycle.active = false
  cycle.mon = nil
  cycle.list = {}
  cycle.index = 1
  cycle.expected_ws = nil
  cycle.pending_ws = {}

  if mon and chosen_id then
    -- Deferred switch: move to the card selected when SUPER was released. Skip
    -- it when the selection is still the workspace the cycle started on, or when
    -- the active monitor changed mid-cycle (the chosen workspace belongs to the
    -- old monitor and must not steal focus).
    local start_id = deck_list[1]
    local active_mon = hl.get_active_monitor()
    if chosen_id ~= start_id and active_mon and active_mon.name == mon then
      hl.dispatch(hl.dsp.focus({ workspace = tostring(chosen_id) }))
    end
    promote(mon, chosen_id)
  end
  publish_deck("idle", mon, deck_list, deck_index)
end

local function cancel_cycle()
  if not cycle.active then return end
  stop_watchdog()
  local deck_mon, deck_list, deck_index = cycle.mon, cycle.list, cycle.index
  cycle.active = false
  cycle.mon = nil
  cycle.list = {}
  cycle.index = 1
  cycle.expected_ws = nil
  cycle.pending_ws = {}
  publish_deck("idle", deck_mon, deck_list, deck_index)
end

local function start_watchdog()
  if not watchdog_timer then
    watchdog_timer = hl.timer(function()
      if not cycle.active then
        stop_watchdog()
        return
      end
      if not is_super_down() then
        commit_cycle()
      end
    end, { timeout = 60, type = "repeat" })
  else
    pcall(function() watchdog_timer:set_enabled(true) end)
  end
end

local function close_active_special(mon)
  local special = hl.get_active_special_workspace(mon)
  if not special or not special.name or special.name == "" then
    return false
  end
  local name = special.name:gsub("^special:", "")
  if name == "" then return false end
  hl.dispatch(hl.dsp.workspace.toggle_special(name))
  return true
end

local function step(direction)
  local mon = hl.get_active_monitor()
  if not mon or not mon.name then return end
  local mon_name = mon.name

  if cycle.active and cycle.mon ~= mon_name then
    commit_cycle()
  end

  if not cycle.active then
    if close_active_special(mon) then return end

    local active_ws = hl.get_active_workspace(mon)
    local active_id = is_valid_ws(active_ws) and active_ws.id or nil
    local synced = sync_monitor_stack(mon_name, active_id)
    if #synced <= 1 then return end

    local snapshot = {}
    for i, id in ipairs(synced) do
      snapshot[i] = id
    end

    cycle.active = true
    cycle.mon = mon_name
    cycle.list = snapshot
    cycle.index = 1
    cycle.expected_ws = nil
    cycle.pending_ws = {}
    start_watchdog()
  end

  local count = #cycle.list
  if count <= 1 then
    commit_cycle()
    return
  end

  if direction > 0 then
    cycle.index = (cycle.index % count) + 1
  else
    cycle.index = ((cycle.index - 2) % count) + 1
  end

  -- The workspace stays put while SUPER is held: only the selection (and the
  -- Deck preview driven by the published state) follows. commit_cycle() does
  -- the real switch when SUPER is released.
  publish_deck("cycling", cycle.mon, cycle.list, cycle.index)
end

local function on_super_release()
  if cycle.active and not is_super_down() then
    commit_cycle()
  end
end

-- Seed stacks on startup / reload.
load_state()
for _, mon in ipairs(hl.get_monitors() or {}) do
  if mon and mon.name then
    local active_ws = hl.get_active_workspace(mon)
    local active_id = is_valid_ws(active_ws) and active_ws.id or nil
    sync_monitor_stack(mon.name, active_id)
  end
end
save_state()

-- Keep MRU stack updated on every normal workspace change and removal.
hl.on("workspace.active", function(ws)
  if not is_valid_ws(ws) then return end
  local mon = ws.monitor or hl.get_active_monitor()
  if not mon or not mon.name then return end

  if cycle.active and cycle.mon == mon.name then
    local pending = cycle.pending_ws[ws.id]
    if pending and pending > 0 then
      cycle.pending_ws[ws.id] = pending > 1 and (pending - 1) or nil
      recent_dispatches[ws.id] = nil
      return
    end
    if cycle.expected_ws == ws.id or recent_dispatches[ws.id] ~= nil then
      recent_dispatches[ws.id] = nil
      return
    end
    cancel_cycle()
  elseif cycle.active then
    cancel_cycle()
  end

  promote(mon.name, ws.id)
end)

hl.on("workspace.removed", function(ws)
  if ws and type(ws.id) == "number" then
    remove_workspace(ws.id)
  end
end)

hl.on("workspace.special_active", function()
  if cycle.active then cancel_cycle() end
end)

-- Rebind SUPER + TAB / SUPER + SHIFT + TAB to MRU stack cycling.
o.rebind("SUPER + TAB", "Next workspace (MRU stack)", function() step(1) end)
o.rebind("SUPER + SHIFT + TAB", "Previous workspace (MRU stack)", function() step(-1) end)

-- Commit the selected workspace to the top of the stack as soon as SUPER is released.
local super_release_opts = {
  release = true,
  transparent = true,
  ignore_mods = true,
  non_consuming = true,
}
hl.bind("Super_L", on_super_release, super_release_opts)
hl.bind("Super_R", on_super_release, super_release_opts)

-- Expose inspection/testing helpers.
o.workspace_stack = {
  step = step,
  commit = commit_cycle,
  promote = promote,
  get_stack = function(mon_name)
    local name = mon_name or (hl.get_active_monitor() and hl.get_active_monitor().name)
    if not name then return {} end
    return stacks[name] or {}
  end,
  set_stack = function(mon_name, list)
    if not mon_name or type(list) ~= "table" then return end
    stacks[mon_name] = list
    save_state()
  end,
}
