-- ForeverTimers v0.4.1-alpha (WoW Forever 1.60.1)
-- Two independent blocks of timer bars: your buffs, and your DoTs on the
-- enemies you cast them on. The buff block reads the player's auras; the
-- debuff block is a DoTimer-style tracker: every DoT is timed from your own
-- cast (UNIT_SPELLCAST_SUCCEEDED plus a per-class duration table, which stay
-- readable under the in-combat aura lockdown), on every enemy at once, and
-- verified against real aura reads whenever the client allows them. Bars are
-- keyed by enemy + spell, so a refreshed spell is never a stale timer.
-- ns is the addon's private table. Everything the tests need lives on it.
local ADDON, ns = ...
if type(ns) ~= "table" then ns = {} end

local VERSION = "0.4.1-alpha"
local f = CreateFrame("Frame")

-- Forward declarations. render and tickBlock are assigned below; every
-- caller sees the upvalue, so order of definition never matters.
local render, tickBlock

-- ---------------------------------------------------------------- defaults ---

local DEFAULTS = {
  enabled = true,   -- master switch, /ft off
  buffs   = true,   -- your own HELPFUL auras
  debuffs = true,   -- your DoTs on every enemy
  lock    = true,   -- blocks ignore the mouse when locked (drag overlay off)
  scale   = 1.0,
  maxBars = 10,     -- most urgent auras first, the rest are cut
  width   = 200,
  height  = 15,
  black   = {},     -- [baseSpellID] = name. Right-click a bar to add.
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

-- ------------------------------------------------------------ class spells ---
-- Per-class DoT tables (ClassSpells.lua) flattened into rank lookups. Only the
-- player's own class is active. A spell absent from the tables is not tracked
-- — that is what makes the debuff block cast-timed and combat-proof.

local SPELLS     = {}   -- baseID = { duration, ticks, cp?, rankDurations? }
local RANK2BASE  = {}   -- any rank ID = baseID
local CHANNELS   = {}   -- baseID = true, timed from CHANNEL_START

local function wipeTable(t)
  for k in pairs(t) do t[k] = nil end
end

local function ActivateClass()
  wipeTable(SPELLS)
  wipeTable(RANK2BASE)
  wipeTable(CHANNELS)
  local token = select(2, UnitClass("player"))
  local def = ForeverTimers_GetClassSpells and ForeverTimers_GetClassSpells(token)
  if not def then return end
  for baseID, info in pairs(def.spells) do
    SPELLS[baseID] = info
    RANK2BASE[baseID] = baseID
    for _, r in ipairs(info.ranks or {}) do RANK2BASE[r] = baseID end
  end
  for baseID in pairs(def.channels or {}) do CHANNELS[baseID] = true end
end

-- Duration of a cast: what a real aura read taught us for this exact rank
-- (talent-modified values) first, then the rank's specific duration, then the
-- base duration. Combo-point finishers (Rupture) use the points read at cast
-- send time. The learned fallback for the base ID is only trusted when the
-- spell has no rank list, so rank 1's duration never leaks into rank 10.
local function CastDuration(baseID, spellID, comboPoints)
  local info = SPELLS[baseID]
  if info.cp then return info.cp[comboPoints] or info.cp[#info.cp] end
  local l = DB and DB.learned and DB.learned[spellID]
  if l and l.duration and l.duration > 0 then return l.duration end
  local specific = info.rankDurations and info.rankDurations[spellID]
  if specific then return specific end
  if not info.ranks then
    l = DB and DB.learned and DB.learned[baseID]
    if l and l.duration and l.duration > 0 then return l.duration end
  end
  return info.duration
end

-- Name and icon for display: the client's spell info first, then a real read.
local function SpellIdentity(spellID, baseID)
  local name, icon
  if C_Spell and C_Spell.GetSpellInfo then
    local ok, si = pcall(C_Spell.GetSpellInfo, spellID)
    if ok and si then name, icon = si.name, si.iconID or si.originalIconID end
  end
  if not name and GetSpellInfo then
    local ok, n, _, i = pcall(GetSpellInfo, spellID)
    if ok then name, icon = n, i end
  end
  if not name then
    local l = DB and DB.learned and (DB.learned[spellID] or DB.learned[baseID])
    name = l and l.name
  end
  return name, icon
end

-- ------------------------------------------------------------ buff tracking --
-- The player's own auras, scanned from C_UnitAuras whenever readable. Under
-- the in-combat lockdown the last known set is kept and own casts are timed
-- from the cast event instead.

local GROUPS = {
  player = { unit = "player", filter = "HELPFUL", shown = function() return on("buffs") end },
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

-- Scans the buff group fully (login, /reload) and re-renders everything.
local function scanAll()
  for group in pairs(GROUPS) do scan(group) end
  render()
end

-- ----------------------------------------------------------- DoT tracking ----
-- DoTimer-style: your harmful casts start (or restart) a timer on the enemy
-- they landed on, known from the per-class tables, so the timer is exact even
-- under the in-combat aura lockdown, where enemy debuffs cannot be read.
-- Enemies are keyed by GUID when readable, by nameplate token when not.

local targets = {}      -- [key] = { name = "?", dots = { [baseID] = dot } }
local targetOrder = {}  -- keys in the order the enemies were first DoT'ed
local sentName = {}     -- [castGUID] = destination name (UNIT_SPELLCAST_SENT)
local sentCP = {}       -- [castGUID] = combo points at cast send time

-- Forever hides enemy identity inside instances (secret GUIDs and names).
-- Secret values must never be used as keys or compared, only shown.
local issecretvalue = issecretvalue
local function IsSecret(v) return issecretvalue and issecretvalue(v) or false end

local PLATE_UNITS = {}
for i = 1, 40 do PLATE_UNITS[i] = "nameplate" .. i end
local plateSerial, plateKey = {}, {}

-- A nameplate token is reused by another mob once its plate is removed, so
-- each appearance gets its own key; a removed plate unlinks its key.
local function PlateKey(token)
  local key = plateKey[token]
  if not key then
    plateSerial[token] = (plateSerial[token] or 0) + 1
    key = "NP:" .. token .. ":" .. plateSerial[token]
    plateKey[token] = key
  end
  return key
end

local function ForgetPlate(token)
  plateKey[token] = nil
end

local function FindPlate(unit)
  for i = 1, 40 do
    local plate = PLATE_UNITS[i]
    if UnitExists(plate) then
      local ok, same = pcall(UnitIsUnit, unit, plate)
      if ok and not IsSecret(same) and same then return plate end
    end
  end
end

-- Stable identity of an enemy: its GUID, or — while hidden — its nameplate.
local function UnitKey(unit)
  if not unit or not UnitExists(unit) then return nil end
  local ok, guid = pcall(UnitGUID, unit)
  if ok and type(guid) == "string" and guid ~= "" and not IsSecret(guid) then
    return guid
  end
  if unit:match("^nameplate%d+$") then return PlateKey(unit) end
  if unit == "target" then
    local plate = FindPlate("target")
    return plate and PlateKey(plate)
  end
  return nil
end

local CAST_UNITS = { "target", "mouseover", "focus", "targettarget" }

-- The unit a harmful cast landed on: the destination named by
-- UNIT_SPELLCAST_SENT first (@mouseover / @focus macros send elsewhere),
-- otherwise the target (or a friendly target's target).
local function CastUnit(sent)
  local function canAttack(u)
    local ok, hostile = pcall(UnitCanAttack, "player", u)
    return ok and not IsSecret(hostile) and hostile
  end
  local function nameOf(u)
    local ok, n = pcall(UnitName, u)
    return ok and type(n) == "string" and n ~= "" and not IsSecret(n) and n or nil
  end
  if sent and sent ~= "" then
    for _, u in ipairs(CAST_UNITS) do
      if nameOf(u) == sent and canAttack(u) then return u end
    end
  end
  if canAttack("target") then return "target" end
  if canAttack("targettarget") then return "targettarget" end
end

local function addDot(key, baseID, spellID, duration, expiration, name, icon)
  local info = SPELLS[baseID]
  if not info or not duration or duration <= 0 or DB.black[baseID] then return end
  local t = targets[key]
  if not t then
    t = { name = "?", dots = {} }
    targets[key] = t
    targetOrder[#targetOrder + 1] = key
  end
  t.dots[baseID] = {
    baseID = baseID, spellId = spellID, name = name, icon = icon,
    duration = duration, expirationTime = expiration,
    isHarmful = true, ticks = info.ticks,
    channel = CHANNELS[baseID] and true or nil,
  }
end

local function dropTarget(key)
  targets[key] = nil
  for i = #targetOrder, 1, -1 do
    if targetOrder[i] == key then
      table.remove(targetOrder, i)
      break
    end
  end
end

-- A cast landed: start (or restart) that spell's timer on its destination.
local function CastLanded(castGUID, spellID)
  local baseID = RANK2BASE[spellID]
  if not baseID or CHANNELS[baseID] then return end
  local cu = CastUnit(castGUID and sentName[castGUID])
  local key = cu and UnitKey(cu)
  if not key then return end
  local dur = CastDuration(baseID, spellID, (castGUID and sentCP[castGUID]) or 5)
  local name, icon = SpellIdentity(spellID, baseID)
  addDot(key, baseID, spellID, dur, GetTime() + dur, name, icon)
  local t = targets[key]
  if t and t.name == "?" then
    local okn, n = pcall(UnitName, cu)
    if okn and type(n) == "string" and n ~= "" and not IsSecret(n) then t.name = n end
  end
  sentName[castGUID] = nil
  sentCP[castGUID] = nil
end

-- Channeled spells: timed from the channel's own window, which also handles
-- talents that change its length.
local function ChannelStart(castGUID, spellID)
  local baseID = RANK2BASE[spellID]
  if not baseID or not CHANNELS[baseID] then return end
  local cu = CastUnit(castGUID and sentName[castGUID])
  local key = cu and UnitKey(cu)
  if not key then return end
  local dur = CastDuration(baseID, spellID)
  local expiration = GetTime() + dur
  local okc, _, _, _, _, endMS = pcall(UnitChannelInfo, "player")
  if okc and type(endMS) == "number" and endMS > 0 then expiration = endMS / 1000 end
  local name, icon = SpellIdentity(spellID, baseID)
  addDot(key, baseID, spellID, expiration - GetTime(), expiration, name, icon)
  local t = targets[key]
  if t and t.name == "?" then
    local okn, n = pcall(UnitName, cu)
    if okn and type(n) == "string" and n ~= "" and not IsSecret(n) then t.name = n end
  end
  sentName[castGUID] = nil
  sentCP[castGUID] = nil
end

-- Pushback shortens the channel: the timer follows the new end time.
local function ChannelUpdate(spellID)
  local baseID = RANK2BASE[spellID]
  if not baseID or not CHANNELS[baseID] then return end
  local okc, _, _, _, _, endMS = pcall(UnitChannelInfo, "player")
  if not (okc and type(endMS) == "number" and endMS > 0) then return end
  for _, key in ipairs(targetOrder) do
    local dot = targets[key].dots[baseID]
    if dot and dot.channel then dot.expirationTime = endMS / 1000 end
  end
end

local function ChannelStop(spellID)
  local baseID = RANK2BASE[spellID]
  local emptied
  for _, key in ipairs(targetOrder) do
    local t = targets[key]
    for b, dot in pairs(t.dots) do
      if dot.channel and (not baseID or b == baseID) then t.dots[b] = nil end
    end
    if next(t.dots) == nil then emptied = emptied or {} emptied[#emptied + 1] = key end
  end
  if emptied then
    for _, k in ipairs(emptied) do dropTarget(k) end
  end
end

-- Out-of-combat verification. Enemy debuffs are hidden in combat but readable
-- again outside it: reads drop the DoTs a reset mob lost, add tracked ones a
-- missed event skipped, and learn real (talent-modified) durations.
local AURA_FILTER = "HARMFUL|PLAYER"
local VERIFY_GAP = 0.5
local lastVerify = 0

local function CanVerify()
  if not C_UnitAuras or not C_UnitAuras.GetAuraDataByIndex then return false end
  local secrets = C_Secrets and C_Secrets.ShouldAurasBeSecret
  if secrets and secrets() then return false end
  if InCombatLockdown and InCombatLockdown() then return false end
  return true
end

-- unit's player debuffs -> baseID -> aura, or false on a read error
local function ReadPlayerDebuffs(unit)
  local present = {}
  for i = 1, 40 do
    local okc, aura = pcall(C_UnitAuras.GetAuraDataByIndex, unit, i, AURA_FILTER)
    if not okc then return nil end
    if not aura then break end
    local baseID = RANK2BASE[aura.spellId]
    if baseID then
      present[baseID] = aura
      local d = aura.duration
      if d and d > 0 then
        DB.learned[aura.spellId] = { name = aura.name, icon = aura.icon,
          duration = d, harmful = true }
      end
    end
  end
  return present
end

-- Returns true when the target's dots changed.
local function VerifyUnit(unit, visited)
  local key = UnitKey(unit)
  if not key or not targets[key] or visited[key] then return false end
  visited[key] = true
  local present = ReadPlayerDebuffs(unit)
  if not present then return false end
  local now = GetTime()
  local t = targets[key]
  local changed = false
  for baseID, dot in pairs(t.dots) do
    -- Channels end on their own events; recent casts get a 2 s grace in case
    -- the application is not visible yet.
    if not dot.channel and not present[baseID]
        and now - (dot.expirationTime - dot.duration) > 2 then
      t.dots[baseID] = nil
      changed = true
    end
  end
  for baseID, aura in pairs(present) do
    if SPELLS[baseID] and not t.dots[baseID] and not DB.black[baseID] then
      addDot(key, baseID, aura.spellId, aura.duration, aura.expirationTime,
        aura.name, aura.icon)
      changed = true
    end
  end
  if t.name == "?" then
    local okn, n = pcall(UnitName, unit)
    if okn and type(n) == "string" and n ~= "" and not IsSecret(n) then t.name = n end
  end
  if changed and next(t.dots) == nil then dropTarget(key) end
  return changed
end

local function VerifyAll()
  if not DB or next(targets) == nil or not CanVerify() then return false end
  local visited = {}
  local changed = false
  for _, u in ipairs({ "target", "mouseover", "focus" }) do
    if VerifyUnit(u, visited) then changed = true end
  end
  for i = 1, 40 do
    local plate = PLATE_UNITS[i]
    if UnitExists(plate) and VerifyUnit(plate, visited) then changed = true end
  end
  if changed then render() end
  return changed
end

-- UNIT_AURA bursts out of combat: verify at most every VERIFY_GAP.
local function VerifyIfDue()
  local now = GetTime()
  if now - lastVerify < VERIFY_GAP then return end
  lastVerify = now
  VerifyAll()
end

-- ----------------------------------------------------------------- blocks ----
-- Two frames: the buff block, and the debuff anchor the per-enemy groups
-- stack into. Each has its own bar pool, mover pad, drag overlay and saved
-- position. Some clients swallow mouse events on children regardless of
-- EnableMouse, so dragging goes through a full-size overlay that only takes
-- the mouse while unlocked.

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
  local b = { key = key, pool = {}, bars = {}, hdrPool = {} }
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
    bar.tickTex = {}
    if CAN_REGISTER_CLICKS then
      bar:RegisterForClicks("RightButtonUp")
      bar:EnableMouse(true)
    end
    bar:SetScript("OnMouseUp", function(self, button)
      if button ~= "RightButton" then return end
      local aura = self.aura
      if aura then
        local id = aura.baseID or aura.spellId
        DB.black[id] = aura.name or ("#" .. tostring(id))
        P("Hidden: " .. (aura.name or "?") .. " (come back with /ft showall)")
        scanAll()
      end
    end)
    block.pool[index] = bar
  end
  return bar
end

-- One small name line per enemy with DoTs, pooled like the bars.
local function getHeader(block, index)
  local hdr = block.hdrPool[index]
  if not hdr then
    hdr = block.frame:CreateFontString(nil, "OVERLAY")
    hdr:SetFont("Fonts\\FRIZQT__.TTF", 9, "OUTLINE")
    hdr:SetTextColor(0.85, 0.85, 0.85, 1)
    hdr:SetJustifyH("LEFT")
    hdr:SetShadowOffset(1, -1)
    hdr:SetShadowColor(0, 0, 0, 1)
    block.hdrPool[index] = hdr
  end
  return hdr
end

-- ----------------------------------------------------------------- render ----

-- Reused entry tables, one per slot: aura churn re-renders often, and the
-- sorted list is rebuilt from scratch each time. Never kept across calls.
local sortScratch = {}

-- DoT tick marks: thin lines at each tick of the remaining duration, DoTimer's
-- visual signature. The status bar spans from the icon (width h) plus a 3 px
-- gap to the row's right edge.
local function updateTicks(bar, numTicks, innerWidth, height)
  local tex = bar.tickTex
  numTicks = numTicks or 0
  if numTicks < 2 then
    for i = 1, #tex do tex[i]:Hide() end
    return
  end
  for i = 1, numTicks - 1 do
    local line = tex[i]
    if not line then
      line = bar.bar:CreateTexture(nil, "OVERLAY")
      line:SetWidth(1)
      line:SetColorTexture(1, 1, 1, 0.3)
      tex[i] = line
    end
    local x = (i / numTicks) * innerWidth
    line:SetPoint("TOPLEFT", bar.bar, "TOPLEFT", x, 0)
    line:SetPoint("BOTTOMLEFT", bar.bar, "TOPLEFT", x, -height)
    line:Show()
  end
  for i = numTicks, #tex do tex[i]:Hide() end
end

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
      local bar = block.bars[key]
      if bar and bar.targetKey then
        -- A DoT ran out: remove it from its enemy, drop emptied enemies.
        local t = targets[bar.targetKey]
        if t then
          t.dots[bar.baseID] = nil
          if next(t.dots) == nil then dropTarget(bar.targetKey) end
        end
      else
        local group = key:match("^([^:]+):")
        if seen[group] then seen[group][key] = nil end
        if group == "cast" then cast[tonumber(key:match(":(%d+)$"))] = nil end
      end
      block.bars[key] = nil
    end
    render()
  end
end

-- Rebuilds the buff block from seen[] plus own-cast synths. Sorted
-- soonest-expiry first, permanent auras last, cut at maxBars. Called only
-- when a set changed or a bar expired; the OnUpdate ticks fills without
-- touching this.
local function renderBlock(group)
  local block = blocks[group]
  local g = GROUPS[group]
  if not on("enabled") or not g.shown() then
    block.frame:Hide()
    block.frame:SetScript("OnUpdate", nil)
    return
  end
  local n = 0
  local seenSpells = {}
  for key, aura in pairs(seen[group] or {}) do
    n = n + 1
    seenSpells[aura.spellId] = true
    local entry = sortScratch[n] or {}
    sortScratch[n] = entry
    entry.key = key
    entry.aura = aura
  end
  -- Own casts timed under the lockdown: shown until the real aura is seen,
  -- so a fresh cast never waits for combat to end. An expired synth (its
  -- OnUpdate never saw it, e.g. the real aura was up the whole time) is
  -- dropped here rather than shown once with a negative time.
  for spellId, aura in pairs(cast) do
    if aura.expirationTime <= GetTime() then
      cast[spellId] = nil
    elseif not aura.isHarmful and not seenSpells[spellId] and not DB.black[spellId] then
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
    bar.targetKey = nil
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
    updateTicks(bar, 0, 0)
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

-- Rebuilds the debuff block: one name line per enemy with your DoTs, its bars
-- under it sorted soonest-expiry first, enemies in the order they were
-- DoT'ed. Cut at maxBars over the whole block.
local function renderTargets()
  local block = blocks.target
  if not on("enabled") or not on("debuffs") or next(targetOrder) == nil then
    block.frame:Hide()
    block.frame:SetScript("OnUpdate", nil)
    return
  end
  local w, h = num("width"), num("height")
  local inner = math.max(10, w - h - 3)
  local limit = num("maxBars")
  local yOff, hdrShown, barsShown, anyTimed = 0, 0, 0, false
  local wanted = {}

  for _, key in ipairs(targetOrder) do
    local t = targets[key]
    local n = 0
    for baseID, dot in pairs(t.dots) do
      if not DB.black[baseID] then
        n = n + 1
        local entry = sortScratch[n] or {}
        sortScratch[n] = entry
        entry.baseID = baseID
        entry.dot = dot
      end
    end
    if n > 0 then
      table.sort(sortScratch, function(a, b)
        return (a.dot.expirationTime or 0) < (b.dot.expirationTime or 0)
      end)
      -- name line for this enemy
      hdrShown = hdrShown + 1
      local hdr = getHeader(block, hdrShown)
      hdr:SetText(t.name or "?")
      hdr:SetPoint("TOPLEFT", block.frame, "TOPLEFT", 0, -yOff - 1)
      hdr:Show()
      yOff = yOff + 11
      for i = 1, n do
        if barsShown >= limit then break end
        local entry = sortScratch[i]
        local dot = entry.dot
        barsShown = barsShown + 1
        local bar = getBar(block, barsShown)
        local bk = "dot:" .. key .. ":" .. entry.baseID
        bar.aura = dot
        bar.targetKey = key
        bar.baseID = entry.baseID
        bar.icon:SetTexture(dot.icon)
        bar.icon:SetSize(h, h)
        bar.label:SetText(dot.name or "?")
        local r, gc, b = barColor(dot)
        bar.bar:SetStatusBarColor(r, gc, b)
        bar:SetWidth(w)
        bar:SetHeight(h)
        bar.bar:SetHeight(h)
        bar:SetPoint("TOPLEFT", block.frame, "TOPLEFT", 0, -yOff)
        yOff = yOff + h + 2
        local remaining = dot.expirationTime - GetTime()
        bar.timed = true
        bar.expires = dot.expirationTime
        bar.duration = (dot.duration and dot.duration > 0) and dot.duration or 1
        bar.bar:SetValue(math.min(1, remaining / bar.duration))
        bar.time:SetText(timeText(remaining))
        bar.time:Show()
        updateTicks(bar, dot.ticks, inner, h)
        bar:Show()
        wanted[bk] = true
        block.bars[bk] = bar
        anyTimed = true
      end
    end
    for i = 1, n do sortScratch[i] = nil end
  end

  for i = hdrShown + 1, #block.hdrPool do block.hdrPool[i]:Hide() end
  for i = barsShown + 1, #block.pool do block.pool[i]:Hide() end
  for key in pairs(block.bars) do
    if not wanted[key] then block.bars[key] = nil end
  end

  block.frame:SetSize(w, math.max(1, yOff))
  block.frame:SetScale(num("scale"))
  if barsShown > 0 then
    block.frame:Show()
    block.frame:SetScript("OnUpdate", anyTimed and block.tick or nil)
  else
    block.frame:Hide()
    block.frame:SetScript("OnUpdate", nil)
  end
end

render = function()
  renderBlock("player")
  renderTargets()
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
    ActivateClass()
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
  elseif event == "PLAYER_ENTERING_WORLD" then
    scanAll()
    VerifyAll()
  elseif event == "PLAYER_TARGET_CHANGED" then
    VerifyAll()
    render()
  elseif event == "UNIT_AURA" then
    local unit = ...
    if unit == "player" then
      markDirty("player")
    elseif unit == "target" then
      VerifyIfDue()
    end
  elseif event == "UNIT_SPELLCAST_SENT" then
    -- unit, destination name, castGUID, spellID. The destination resolves
    -- @mouseover / @focus macros; combo points are read now, before the
    -- cast consumes them.
    local unit, destName, castGUID = ...
    if unit == "player" and castGUID then
      if type(destName) == "string" and destName ~= "" and not IsSecret(destName) then
        sentName[castGUID] = destName
      end
      local okc, cp = pcall(GetComboPoints, "player", "target")
      sentCP[castGUID] = (okc and type(cp) == "number" and cp > 0 and not IsSecret(cp)) and cp or 5
    end
  elseif event == "UNIT_SPELLCAST_SUCCEEDED" then
    -- The combat workaround, two halves: tracked DoTs start exact timers from
    -- the class tables (casts stay readable under the lockdown), and own
    -- buffs get synthetic bars from durations learned from real reads.
    local unit, castGUID, spellID = ...
    if unit ~= "player" then return end
    spellID = tonumber(spellID) or spellID
    if RANK2BASE[spellID] then
      CastLanded(castGUID, spellID)
      render()
      return
    end
    local learned = DB and DB.learned and DB.learned[spellID]
    if learned and learned.duration > 0 and not learned.harmful then
      for key, aura in pairs(seen.player or {}) do
        if aura.spellId == spellID then seen.player[key] = nil end
      end
      cast[spellID] = {
        name = learned.name, icon = learned.icon, spellId = spellID,
        duration = learned.duration,
        expirationTime = GetTime() + learned.duration,
        isHarmful = false,
      }
      render()
    end
  elseif event == "UNIT_SPELLCAST_CHANNEL_START" then
    local unit, castGUID, spellID = ...
    if unit == "player" then
      spellID = tonumber(spellID) or spellID
      ChannelStart(castGUID, spellID)
      render()
    end
  elseif event == "UNIT_SPELLCAST_CHANNEL_UPDATE" then
    local unit, _, spellID = ...
    if unit == "player" then
      spellID = tonumber(spellID) or spellID
      if RANK2BASE[spellID] then
        ChannelUpdate(spellID)
        render()
      end
    end
  elseif event == "UNIT_SPELLCAST_CHANNEL_STOP" then
    local unit, _, spellID = ...
    if unit == "player" then
      spellID = tonumber(spellID) or spellID
      if RANK2BASE[spellID] then
        ChannelStop(spellID)
        render()
      end
    end
  elseif event == "UNIT_HEALTH" then
    -- A dead enemy's DoTs are gone; drop its block instead of ticking it out.
    local unit = ...
    if unit and targets and next(targets) then
      local okd, dead = pcall(UnitIsDead, unit)
      if okd and not IsSecret(dead) and dead then
        local key = UnitKey(unit)
        if key and targets[key] then
          dropTarget(key)
          render()
        end
      end
    end
  elseif event == "NAME_PLATE_UNIT_REMOVED" then
    -- Instance mode: the token can be given to another mob, so its key is
    -- unlinked for good; the enemy's block fades out with its timers.
    local unit = ...
    if unit then
      local key = plateKey[unit]
      ForgetPlate(unit)
      if key and targets[key] then
        dropTarget(key)
        render()
      end
    end
  elseif event == "PLAYER_REGEN_ENABLED" then
    -- Debuffs readable again: drop the DoTs a reset enemy lost. Checked
    -- again shortly after, in case the game clears them a bit later.
    VerifyAll()
    if C_Timer and C_Timer.After then
      C_Timer.After(1, VerifyAll)
      C_Timer.After(3, VerifyAll)
    end
  end
end)
f:RegisterEvent("ADDON_LOADED")
f:RegisterEvent("PLAYER_ENTERING_WORLD")
f:RegisterEvent("PLAYER_TARGET_CHANGED")
f:RegisterEvent("UNIT_AURA")
f:RegisterEvent("UNIT_SPELLCAST_SENT")
f:RegisterEvent("UNIT_HEALTH")
f:RegisterEvent("NAME_PLATE_UNIT_REMOVED")
f:RegisterEvent("PLAYER_REGEN_ENABLED")
-- The cast events drive the combat workaround; registering an unknown event
-- throws on this client, so these are guarded like the client docs advise.
pcall(f.RegisterEvent, f, "UNIT_SPELLCAST_SUCCEEDED")
pcall(f.RegisterEvent, f, "UNIT_SPELLCAST_CHANNEL_START")
pcall(f.RegisterEvent, f, "UNIT_SPELLCAST_CHANNEL_UPDATE")
pcall(f.RegisterEvent, f, "UNIT_SPELLCAST_CHANNEL_STOP")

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
    P("Enemy DoTs: " .. (DB.debuffs and "on" or "off"))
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
      for key in pairs(targets) do
        for baseID, dot in pairs(targets[key].dots) do
          local n = dot.name and dot.name:lower()
          if n and n:find(needle, 1, true) and not DB.black[baseID] then
            DB.black[baseID] = dot.name
            hits[#hits + 1] = dot.name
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
  targets = targets, targetOrder = targetOrder, SPELLS = SPELLS,
  RANK2BASE = RANK2BASE, CHANNELS = CHANNELS,
  UnitKey = UnitKey, VerifyAll = VerifyAll, CanVerify = CanVerify,
  fire = function(event, ...) f:GetScript("OnEvent")(f, event, ...) end,
  setLock = function(v) setLock(v) end,
}
_G.ForeverTimers = ns
