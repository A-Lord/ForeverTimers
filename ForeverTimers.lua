-- ForeverTimers v0.3.0-alpha (WoW Forever 1.60.1)
-- Two independent blocks of timer bars: your buffs, and your debuffs on the
-- target. Each block moves, saves its position, and hides on its own.
-- Bars are keyed by aura instanceID, so a refreshed or re-applied spell is
-- never a stale timer. Own casts are timed from UNIT_SPELLCAST_SUCCEEDED plus
-- durations learned from real reads, so they show instantly under the
-- in-combat aura lockdown — the Cooldown Manager's approach.
-- ns is the addon's private table. Everything the tests need lives on it.
local ADDON, ns = ...
if type(ns) ~= "table" then ns = {} end

local VERSION = "0.3.0-alpha"
local f = CreateFrame("Frame")

-- Forward declarations. render and tickBlock are assigned below; every
-- caller sees the upvalue, so order of definition never matters.
local render, tickBlock

-- ---------------------------------------------------------------- defaults ---

local DEFAULTS = {
  enabled = true,   -- master switch, /ft off
  buffs   = true,   -- your own HELPFUL auras
  debuffs = true,   -- your target's HARMFUL auras
  lock    = true,   -- blocks ignore the mouse when locked (drag overlay off)
  scale   = 1.0,
  maxBars = 10,     -- most urgent auras first, the rest are cut
  width   = 200,
  height  = 15,
  black   = {},     -- [spellID] = name. Right-click a bar to add.
  learned = {},     -- [spellID] = { name, icon, duration, harmful }, from real reads
  pos     = nil,    -- [group] = anchor, set on first drag
}

local DB

-- Zero-config style: nil always falls back to the default, so a half-migrated
-- SavedVariables table can never disable the addon by accident.
local function on(name)
  if not DB or DB[name] == nil then return DEFAULTS[name] end
  return DB[name] and true or false
end

local function num(name)
  if not DB or DB[name] == nil then return DEFAULTS[name] end
  return tonumber(DB[name]) or DEFAULTS[name]
end

local function P(...) print("|cffffd100ForeverTimers|r:", ...) end

-- ------------------------------------------------------------ aura tracking --
-- Two watch groups. A group's auras live in seen[group][key] where
-- key = group .. ":" .. instanceID, which lets bars and expiry cleanup find
-- their way back to the owning block from the key alone.

local GROUPS = {
  player = { unit = "player", filter = "HELPFUL", shown = function() return on("buffs") end },
  target = { unit = "target", filter = "HARMFUL", shown = function() return on("debuffs") end },
}

local seen = {}   -- [group] = { key = auraSnapshot }
local cast = {}   -- [spellID] = pseudo aura from own casts, until the real one is seen

-- Reads every aura of one unit and diffs it into seen[group]. C_UnitAuras.
-- GetAuraDataByIndex is the pcall'd entry point: if the client refuses
-- (loading screen, instance transition), the old set stays and the next
-- UNIT_AURA retries. Nothing here can error into a broken frame.
local function scan(group)
  if not DB then return end
  -- In-combat aura lockdown: while secrets are active, reading a secret aura
  -- throws — including your own buffs — so a scan cannot complete. Keep the
  -- last known set; bars keep ticking from the expiry times learned before
  -- combat. New auras that appear under the lockdown show after it lifts,
  -- except own casts, which the cast event times instead.
  local secrets = C_Secrets and C_Secrets.ShouldAurasBeSecret
  if secrets and secrets() then return end
  local g = GROUPS[group]
  local fresh = {}
  local ok = true
  for i = 1, 40 do
    local okc, aura = pcall(C_UnitAuras.GetAuraDataByIndex, g.unit, i, g.filter)
    if not okc then
      ok = false
      break
    end
    if not aura then break end
    -- The aura table names its id auraInstanceID on current clients and
    -- instanceID on older ones. Accept either; without one the aura has no
    -- stable key, so it is skipped rather than written to a nil index.
    local id = aura.auraInstanceID or aura.instanceID
    if id and not DB.black[aura.spellId] then
      fresh[id] = aura
      -- Learn each timed spell's duration from real reads, so own casts can
      -- be timed under the in-combat lockdown, where reads are impossible.
      local d = aura.duration
      if d and d > 0 then
        DB.learned[aura.spellId] = { name = aura.name, icon = aura.icon,
          duration = d, harmful = aura.isHarmful and true or false }
      end
    end
  end
  if not ok then return end
  local old = seen[group] or {}
  for key in pairs(old) do
    local id = tonumber(key:match(":(%d+)$"))
    if not (id and fresh[id]) then old[key] = nil end
  end
  for id, aura in pairs(fresh) do
    old[group .. ":" .. id] = aura
  end
  seen[group] = old
end

-- UNIT_AURA can fire several times a frame. Scans are throttled with a
-- GetTime cooldown instead of C_Timer: some clients do not run queued
-- C_Timer callbacks in combat, and combat is exactly when these bars must
-- update. The event scans immediately when the cooldown allows; the OnUpdate
-- tick picks up any scan that was deferred by a burst.
local SCAN_GAP = 0.05
local dirtyGroup = {}    -- [group] = true, a scan is wanted
local lastScanTime = {}  -- [group] = GetTime of the last scan

local function scanIfDue(group, now)
  if not DB or not dirtyGroup[group] then return false end
  if now - (lastScanTime[group] or 0) < SCAN_GAP then return false end
  lastScanTime[group] = now
  dirtyGroup[group] = nil
  scan(group)
  return true
end

local function markDirty(group)
  if not DB then return end
  dirtyGroup[group] = true
  if scanIfDue(group, GetTime()) then render() end
end

-- Called from the ticks: any scan deferred by a burst happens here.
local function scanDue()
  local now = GetTime()
  local due = false
  for group in pairs(GROUPS) do
    if scanIfDue(group, now) then due = true end
  end
  return due
end

-- Scan both groups fully (login, /reload, target change).
local function scanAll()
  for group in pairs(GROUPS) do scan(group) end
  render()
end

-- ----------------------------------------------------------------- blocks ----
-- Two frames, one per group, each with its own bar pool, mover pad, drag
-- overlay and saved position. Some clients swallow mouse events on children
-- regardless of EnableMouse, so dragging goes through a full-size overlay
-- that only takes the mouse while unlocked.

local blocks = {}

local COLORS = {
  Curse   = { 0.6, 0.1, 1.0 },
  Disease = { 0.6, 0.4, 0.1 },
  Magic   = { 0.2, 0.6, 1.0 },
  Poison  = { 0.1, 0.9, 0.2 },
}

-- Dispel-type colors. Everything else falls back to buff blue / debuff red.
local function barColor(aura)
  local c = aura.dispelName and COLORS[aura.dispelName]
  if c then return c[1], c[2], c[3] end
  if aura.isHarmful then return 1.0, 0.25, 0.2 end
  return 0.3, 0.75, 1.0
end

-- Under a minute shows tenths, matching how tightly these bars get read.
local function timeText(remaining)
  if remaining >= 3600 then return "1h+" end
  if remaining >= 60 then
    return string.format("%d:%02d", remaining / 60, remaining % 60)
  end
  return string.format("%.1f", remaining)
end

-- Where RegisterForClicks exists (modern clients) a bar registers
-- RightButtonUp only, so left clicks fall through to the world. Where it
-- does not, bars never take the mouse at all and blacklisting goes through
-- /ft hide instead.
local CAN_REGISTER_CLICKS = true
do
  local probe = CreateFrame("Frame")
  CAN_REGISTER_CLICKS = probe.RegisterForClicks ~= nil
end

local function makeBlock(key, label, defaultY)
  local b = { key = key, pool = {}, bars = {} }
  b.frame = CreateFrame("Frame", "ForeverTimers" .. label, UIParent)
  b.frame:SetFrameStrata("LOW")
  b.frame:SetClampedToScreen(true)
  -- StartMoving refuses to run unless the frame was marked movable up front.
  b.frame:SetMovable(true)
  b.frame:Hide()

  b.moverPad = b.frame:CreateTexture(nil, "BACKGROUND")
  b.moverPad:SetAllPoints()
  b.moverPad:SetColorTexture(0, 0, 0, 0)

  b.dragPad = CreateFrame("Frame", nil, b.frame)
  b.dragPad:SetAllPoints()
  b.dragPad:SetFrameLevel(100)
  b.dragPad:SetMovable(true)
  b.dragPad:EnableMouse(false)
  b.dragPad:SetScript("OnDragStart", function()
    b.frame:StartMoving()
    b.moverPad:SetColorTexture(1, 1, 0, 0.35)
  end)
  b.dragPad:SetScript("OnDragStop", function()
    b.frame:StopMovingOrSizing()
    b.moverPad:SetColorTexture(1, 1, 0, 0.25)
    local point, _, relPoint, x, y = b.frame:GetPoint(1)
    DB.pos = DB.pos or {}
    DB.pos[key] = { point = point, relPoint = relPoint, x = x, y = y }
  end)
  -- The game calls OnUpdate handlers with the frame, not the block; this
  -- wrapper keeps the block table. One closure per block, made once.
  b.tick = function() tickBlock(b) end

  -- Right-click = blacklist the spell, on clients that support it. On legacy
  -- clients bars never take the mouse; /ft hide does this instead.
  b.frame.defaultY = defaultY
  b.frame:SetScript("OnDragStart", function(self) self:StartMoving() end)
  b.frame:SetScript("OnDragStop", function(self) self:StopMovingOrSizing() end)
  blocks[key] = b
  return b
end

makeBlock("player", "Buffs", 120)
makeBlock("target", "Debuffs", 40)

local function getBar(block, index)
  local bar = block.pool[index]
  if not bar then
    bar = CreateFrame("Frame", nil, block.frame)
    bar:SetHeight(15)
    bar.icon = bar:CreateTexture(nil, "ARTWORK")
    bar.icon:SetSize(16, 16)
    bar.icon:SetPoint("LEFT")
    bar.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    bar.bar = CreateFrame("StatusBar", nil, bar)
    bar.bar:SetPoint("LEFT", bar.icon, "RIGHT", 3, 0)
    bar.bar:SetPoint("RIGHT")
    bar.bar:SetHeight(15)
    bar.bar:SetStatusBarTexture("Interface\\TargetingFrame\\UI-StatusBar")
    bar.bar:GetStatusBarTexture():SetAlpha(0.9)
    bar.bar.bg = bar.bar:CreateTexture(nil, "BACKGROUND")
    bar.bar.bg:SetAllPoints()
    bar.bar.bg:SetColorTexture(0, 0, 0, 0.45)
    bar.bar:SetMinMaxValues(0, 1)
    bar.bar:SetValue(1)
    bar.label = bar.bar:CreateFontString(nil, "OVERLAY")
    bar.label:SetPoint("LEFT", 3, 0)
    bar.label:SetJustifyH("LEFT")
    bar.label:SetFont("Fonts\\FRIZQT__.TTF", 10, "OUTLINE")
    bar.time = bar.bar:CreateFontString(nil, "OVERLAY")
    bar.time:SetPoint("RIGHT", -3, 0)
    bar.time:SetFont("Fonts\\FRIZQT__.TTF", 10, "OUTLINE")
    -- Dark shadow under both texts: white on a bright fill needs it to stay
    -- readable mid-bar, where the fill is at its brightest.
    for _, text in ipairs({ bar.label, bar.time }) do
      text:SetShadowOffset(1, -1)
      text:SetShadowColor(0, 0, 0, 1)
    end
    if CAN_REGISTER_CLICKS then
      bar:RegisterForClicks("RightButtonUp")
      bar:EnableMouse(true)
    end
    bar:SetScript("OnMouseUp", function(self, button)
      if button ~= "RightButton" then return end
      local aura = self.aura
      if aura then
        DB.black[aura.spellId] = aura.name
        P("Hidden: " .. (aura.name or "?") .. " (come back with /ft showall)")
        scanAll()
      end
    end)
    block.pool[index] = bar
  end
  return bar
end

-- ----------------------------------------------------------------- render ----

-- Reused entry tables, one per slot: aura churn re-renders often, and the
-- sorted list is rebuilt from scratch each time. Never kept across calls.
local sortScratch = {}

-- The OnUpdate for one block. Runs only while that block shows a timed bar;
-- render clears it the moment the list is all-permanent or empty. A bar past
-- its expiry is dropped here (the aura usually vanished first, which
-- re-renders instead), and any scan a UNIT_AURA burst deferred happens now.
tickBlock = function(block)
  if scanDue() then
    render()
    return
  end
  local now = GetTime()
  local expired
  for key, bar in pairs(block.bars) do
    if bar.timed then
      local remaining = bar.expires - now
      if remaining <= 0 then
        expired = expired or {}
        expired[#expired + 1] = key
      else
        bar.bar:SetValue(math.min(1, remaining / bar.duration))
        bar.time:SetText(timeText(remaining))
      end
    end
  end
  if expired then
    for _, key in ipairs(expired) do
      local group = key:match("^([^:]+):")
      if seen[group] then seen[group][key] = nil end
      if group == "cast" then cast[tonumber(key:match(":(%d+)$"))] = nil end
      block.bars[key] = nil
    end
    render()
  end
end

-- Rebuilds one block's bars from seen[] plus own-cast synths. Sorted
-- soonest-expiry first, permanent auras last, cut at maxBars. Called only
-- when a set changed or a bar expired; the OnUpdate ticks fills without
-- touching this.
local function renderBlock(group)
  local block = blocks[group]
  local g = GROUPS[group]
  if not on("enabled") or not g.shown()
      or (group == "target" and not UnitExists("target")) then
    block.frame:Hide()
    block.frame:SetScript("OnUpdate", nil)
    return
  end
  local n = 0
  local seenSpells = {}
  for key, aura in pairs(seen[group] or {}) do
    n = n + 1
    local entry = sortScratch[n] or {}
    sortScratch[n] = entry
    entry.key = key
    entry.aura = aura
    seenSpells[aura.spellId] = true
  end
  -- Own casts timed under the lockdown: shown until the real aura is seen,
  -- so a fresh cast never waits for combat to end.
  for spellId, aura in pairs(cast) do
    local castGroup = aura.isHarmful and "target" or "player"
    if castGroup == group and not seenSpells[spellId] and not DB.black[spellId] then
      n = n + 1
      local entry = sortScratch[n] or {}
      sortScratch[n] = entry
      entry.key = "cast:" .. spellId
      entry.aura = aura
    end
  end
  table.sort(sortScratch, function(a, b)
    local at, bt = a.aura.expirationTime or 0, b.aura.expirationTime or 0
    if (at > 0) ~= (bt > 0) then return at > 0 end  -- timed before permanent
    return at < bt
  end)

  local w, h = num("width"), num("height")
  local limit = num("maxBars")
  local shown = math.min(n, limit)
  local anyTimed = false
  local wanted = {}   -- [key] = true, for the bars-map cleanup below
  for i = 1, shown do
    local entry = sortScratch[i]
    wanted[entry.key] = true
    local bar = getBar(block, i)
    local aura = entry.aura
    bar.aura = aura
    bar.icon:SetTexture(aura.icon)
    bar.icon:SetSize(h, h)
    bar.label:SetText(aura.name or "?")
    local r, gc, b = barColor(aura)
    bar.bar:SetStatusBarColor(r, gc, b)
    bar:SetWidth(w)
    bar:SetHeight(h)
    bar.bar:SetHeight(h)
    bar:SetPoint("TOPLEFT", block.frame, "TOPLEFT", 0, -((i - 1) * (h + 2)))
    bar:SetFrameLevel(i)
    if aura.expirationTime and aura.expirationTime > 0 then
      bar.timed = true
      bar.expires = aura.expirationTime
      bar.duration = (aura.duration and aura.duration > 0) and aura.duration or 1
      bar.bar:SetValue(math.min(1, (aura.expirationTime - GetTime()) / bar.duration))
      bar.time:SetText(timeText(aura.expirationTime - GetTime()))
      bar.time:Show()
      anyTimed = true
    else
      bar.timed = false
      bar.bar:SetValue(1)
      bar.time:Hide()
    end
    bar:Show()
    block.bars[entry.key] = bar
  end
  for i = shown + 1, #block.pool do block.pool[i]:Hide() end
  for key in pairs(block.bars) do
    if not wanted[key] then block.bars[key] = nil end
  end
  for i = 1, n do sortScratch[i] = nil end

  block.frame:SetSize(w, math.max(1, shown) * (h + 2) - 2)
  block.frame:SetScale(num("scale"))
  if n > 0 then
    block.frame:Show()
    block.frame:SetScript("OnUpdate", anyTimed and block.tick or nil)
  else
    block.frame:Hide()
    block.frame:SetScript("OnUpdate", nil)
  end
end

render = function()
  renderBlock("player")
  renderBlock("target")
end

-- ---------------------------------------------------------------- movement ---
-- Locked or unlocked, the drag overlay is the only dragger; it takes the
-- mouse only while unlocked, so it can never interfere with normal play.
-- The yellow pad shows which blocks are unlocked.

local function setLock(locked)
  DB.lock = locked and true or false
  for _, block in pairs(blocks) do
    block.frame:EnableMouse(not DB.lock)
    block.frame:RegisterForDrag(DB.lock and nil or "LeftButton")
    block.dragPad:EnableMouse(not DB.lock)
    block.dragPad:RegisterForDrag(DB.lock and nil or "LeftButton")
    block.moverPad:SetColorTexture(1, 1, 0, DB.lock and 0 or 0.25)
  end
end

-- ----------------------------------------------------------------- events ----

f:SetScript("OnEvent", function(self, event, ...)
  if event == "ADDON_LOADED" then
    if ... ~= ADDON then return end
    if type(ForeverTimersDB) ~= "table" then ForeverTimersDB = {} end
    DB = ForeverTimersDB
    for k, v in pairs(DEFAULTS) do
      if DB[k] == nil then DB[k] = (type(v) == "table" and {}) or v end
    end
    f:UnregisterEvent("ADDON_LOADED")
    -- One-block versions saved a single position; it becomes the buff block's.
    if type(DB.pos) == "table" and DB.pos.point then
      DB.pos = { player = DB.pos }
    end
    for key, block in pairs(blocks) do
      local p = DB.pos and DB.pos[key]
      if p then
        block.frame:SetPoint(p.point, UIParent, p.relPoint, p.x, p.y)
      else
        block.frame:SetPoint("CENTER", UIParent, "CENTER", 0, block.frame.defaultY)
      end
    end
    setLock(DB.lock ~= false)
    scanAll()
  elseif event == "PLAYER_ENTERING_WORLD" or event == "PLAYER_TARGET_CHANGED" then
    scanAll()
  elseif event == "UNIT_AURA" then
    local unit = ...
    if unit == "player" then markDirty("player")
    elseif unit == "target" then markDirty("target") end
  elseif event == "UNIT_SPELLCAST_SUCCEEDED" then
    -- The combat workaround: own casts stay readable under the lockdown, and
    -- each timed spell's duration was learned from real reads. A cast starts
    -- a synthetic bar immediately and retires any stale real bar for the
    -- same spell, so a mid-combat recast resets the timer instead of hiding
    -- behind outdated data.
    local unit, _, spellID = ...
    spellID = tonumber(spellID) or spellID
    local learned = DB and DB.learned and DB.learned[spellID]
    if unit == "player" and learned and learned.duration > 0 then
      for group in pairs(GROUPS) do
        for key, aura in pairs(seen[group] or {}) do
          if aura.spellId == spellID then seen[group][key] = nil end
        end
      end
      cast[spellID] = {
        name = learned.name, icon = learned.icon, spellId = spellID,
        duration = learned.duration,
        expirationTime = GetTime() + learned.duration,
        isHarmful = learned.harmful,
      }
      render()
    end
  end
end)
f:RegisterEvent("ADDON_LOADED")
f:RegisterEvent("PLAYER_ENTERING_WORLD")
f:RegisterEvent("PLAYER_TARGET_CHANGED")
f:RegisterEvent("UNIT_AURA")
-- The cast event drives the combat workaround; registering an unknown event
-- throws on this client, so this one is guarded like the client docs advise.
pcall(f.RegisterEvent, f, "UNIT_SPELLCAST_SUCCEEDED")

-- ------------------------------------------------------------ slash commands -

SLASH_FOREVERTIMERS1 = "/ft"
SLASH_FOREVERTIMERS2 = "/forevertimers"
SlashCmdList.FOREVERTIMERS = function(msg)
  if not DB then return end
  local cmd = (msg or ""):lower():match("^%s*(%S+)")
  local arg = tonumber(msg:match("^%s*%S+%s+(%S+)"))
  if cmd == "on" then
    DB.enabled = true
    P("On")
  elseif cmd == "off" then
    DB.enabled = false
    P("Off")
  elseif cmd == "buffs" then
    DB.buffs = not on("buffs")
    P("Your buffs: " .. (DB.buffs and "on" or "off"))
  elseif cmd == "debuffs" then
    DB.debuffs = not on("debuffs")
    P("Target debuffs: " .. (DB.debuffs and "on" or "off"))
  elseif cmd == "lock" then
    setLock(not on("lock"))
    P(DB.lock and "Locked" or "Unlocked: drag the yellow pads to move each block")
  elseif cmd == "hide" then
    local name = msg:match("^%s*%S+%s+(.+)")
    if not name then
      P("Usage: /ft hide <part of the spell name>")
    else
      local needle = name:lower()
      local hits = {}
      for group in pairs(GROUPS) do
        for _, aura in pairs(seen[group] or {}) do
          local n = aura.name and aura.name:lower()
          if n and n:find(needle, 1, true) and not DB.black[aura.spellId] then
            DB.black[aura.spellId] = aura.name
            hits[#hits + 1] = aura.name
          end
        end
      end
      if hits[1] then
        P("Hidden: " .. table.concat(hits, ", ") .. " (back with /ft showall)")
        scanAll()
      else
        P("No visible spell matches that name")
      end
    end
  elseif cmd == "showall" then
    local count = 0
    for _ in pairs(DB.black) do count = count + 1 end
    DB.black = {}
    P("Blacklist cleared (" .. count .. " spells show again)")
    scanAll()
  elseif cmd == "scale" then
    if arg and arg >= 0.5 and arg <= 3 then
      DB.scale = arg
      P("Scale: " .. arg)
    else
      P("Usage: /ft scale 0.5 - 3 (now " .. num("scale") .. ")")
    end
  elseif cmd == "width" or cmd == "height" or cmd == "maxbars" then
    if arg and arg >= 1 then
      local key = cmd == "maxbars" and "maxBars" or cmd
      DB[key] = math.min(300, math.floor(arg))
      P(cmd .. ": " .. DB[key])
    else
      P("Usage: /ft " .. cmd .. " <number>")
    end
  elseif cmd == "reset" then
    DB.pos = nil
    for _, block in pairs(blocks) do
      block.frame:ClearAllPoints()
      block.frame:SetPoint("CENTER", UIParent, "CENTER", 0, block.frame.defaultY)
    end
    P("Positions reset")
  else
    P(VERSION .. " - /ft on|off|buffs|debuffs|lock|hide <name>|scale|width|height|maxbars|showall|reset")
  end
  render()
end

-- Test hooks: the harness in tests/load.lua drives these directly. The tables
-- are live references, so assertions see exactly what the bars see.
ns.DB = function() return DB end
ns.test = {
  scan = scan, scanAll = scanAll, render = render, scanDue = scanDue,
  seen = seen, cast = cast, blocks = blocks, GROUPS = GROUPS,
  fire = function(event, ...) f:GetScript("OnEvent")(f, event, ...) end,
  setLock = function(v) setLock(v) end,
}
_G.ForeverTimers = ns
