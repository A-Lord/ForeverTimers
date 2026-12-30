-- ForeverTimers v0.4.3-alpha (WoW Forever 1.60.1)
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

local VERSION = "0.4.3-alpha"
local f = CreateFrame("Frame")

-- Forward declarations. render and tickBlock are assigned below; every
-- caller sees the upvalue, so order of definition never matters.
local render, tickBlock
local activeChannel = nil -- { baseID, key } for the one active channel
local minimapButton = nil

-- ---------------------------------------------------------------- defaults ---

local DEFAULTS = {
  pin = true, compact = false, sources = false, sound = false,
  castLead = true, alerts = true, fade = true, extras = false, hots = false,
  theme = "Forever", warning = 3, colors = {}, watch = {}, warnings = {}, caps = {},
  enabled = true,   -- master switch, /ft off
  buffs   = true,   -- your own HELPFUL auras
  debuffs = true,   -- your DoTs on every enemy
  lock    = true,   -- blocks ignore the mouse when locked (drag overlay off)
  minimap = true,   -- minimap settings button
  scale   = 1.0,
  maxBars = 10,     -- most urgent auras first, the rest are cut
  width   = 200,
  height  = 15,
  demo    = false,  -- /ft demo: fake bars in both blocks, for positioning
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

local function deepCopy(value)
  if type(value) ~= "table" then return value end
  local copy = {}
  for k, v in pairs(value) do copy[k] = deepCopy(v) end
  return copy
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
  return name, icon or (DB.learned[spellID] and DB.learned[spellID].icon)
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
  if not DB or not on("enabled") then return end
  -- Demo preview: the fake bars must not be scanned over or learned from.
  if on("demo") then return end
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
    if issecretvalue and (issecretvalue(aura.spellId) or issecretvalue(aura.applications)
        or issecretvalue(aura.duration) or issecretvalue(aura.expirationTime)
        or issecretvalue(aura.icon) or issecretvalue(aura.name)
        or issecretvalue(aura.auraInstanceID) or issecretvalue(aura.instanceID)
        or issecretvalue(aura.dispelName)) then return end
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
    cast[aura.spellId] = nil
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
-- they landed on, known from the per-class tables, so timing continues even
-- under the in-combat aura lockdown, where enemy debuffs cannot be read.
-- Enemies are keyed by GUID when readable, by nameplate token when not.

local targets = {}      -- [key] = { name = "?", dots = { [baseID] = dot } }
local targetOrder = {}  -- keys in the order the enemies were first DoT'ed
local pending = {}
local wake, verifyPending
local checkedKey, missing = nil, {}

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
  if ok and type(guid) == "string" and not IsSecret(guid) and guid ~= "" then
    return guid
  end
  if unit:match("^nameplate%d+$") then return PlateKey(unit) end
  if unit == "target" or unit == "mouseover" or unit == "focus" or unit == "targettarget" then
    local plate = FindPlate(unit)
    return plate and PlateKey(plate)
  end
  return nil
end

local CAST_UNITS = { "target", "mouseover", "focus", "targettarget" }

-- The unit a harmful cast landed on: the destination named by
-- UNIT_SPELLCAST_SENT first (@mouseover / @focus macros send elsewhere),
-- otherwise the target (or a friendly target's target).
local function hostile(unit)
  local ok, value = pcall(UnitCanAttack, "player", unit)
  if ok and not IsSecret(value) then return value end
end

local function unitName(unit)
  local ok, name = pcall(UnitName, unit)
  if ok and not IsSecret(name) and type(name) == "string" and name ~= "" then return name end
end

local function destination(sent)
  local result
  for _,unit in ipairs(CAST_UNITS) do
    if (sent and unitName(unit) == sent or not sent and
        (unit == "target" or unit == "targettarget")) and hostile(unit) then
      local key = UnitKey(unit)
      if key then
        -- A name-only SENT event cannot distinguish identical macro targets.
        -- Wait for an aura read instead of overwriting another mob's timer.
        if result and result.key ~= key then return nil end
        result = { key = key, name = unitName(unit), unit = unit, marker = nil }
        if not sent then return result end
      end
    end
  end
  return result
end

local function consume(guid)
  local record = pending[guid]
  if guid then pending[guid] = nil end
  return record or destination()
end

local function castSeconds(id)
  if C_Spell and C_Spell.GetSpellInfo then
    local ok,info = pcall(C_Spell.GetSpellInfo,id)
    if ok and info and not IsSecret(info.castTime) and type(info.castTime)=="number" then
      return math.max(0,info.castTime/1000)
    end
  end
  return 0
end

local function tickCount(info, duration)
  if not info or not info.ticks then return end
  local count = duration * info.ticks / info.duration
  if count <= 60 and count == math.floor(count) then return count end
end

local function addDot(key, baseID, spellID, duration, expiration, name, icon, verified)
  if not DB or not on("enabled") then return end
  local info = SPELLS[baseID]
  if not duration or duration <= 0 then return end
  local t = targets[key]
  if not t then
    t = { name = "?", dots = {} }
    targets[key] = t
    targetOrder[#targetOrder + 1] = key
  end
  if info and info.family and not verified then
    for id in pairs(t.dots) do
      if SPELLS[id] and SPELLS[id].family == info.family then t.dots[id] = nil end
    end
  end
  local previous = t.dots[baseID]
  if verified and previous and previous.source == "verified" and previous.spellId == spellID
      and previous.expirationTime == expiration and previous.duration == duration then return previous end
  t.dots[baseID] = {
    castSeconds = castSeconds(spellID),
    alerted = previous and previous.expirationTime == expiration and previous.alerted,
    source = verified and "verified" or (info and not info.cp and DB.learned[spellID] and "learned" or "estimated"),
    baseID = baseID, spellId = spellID, name = name, icon = icon,
    duration = duration, expirationTime = expiration,
    isHarmful = true, ticks = tickCount(info, duration),
    channel = CHANNELS[baseID] and true or nil,
  }
  wake()
  return t.dots[baseID]
end

local function dropTarget(key)
  if activeChannel and activeChannel.key == key then activeChannel = nil end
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
  local record = consume(castGUID)
  local key = record and record.key
  if not key then return end
  local dur = CastDuration(baseID, spellID, record.cp or 5)
  local name, icon = SpellIdentity(spellID, baseID)
  addDot(key, baseID, spellID, dur, GetTime() + dur, name, icon)
  local t = targets[key]
  if t and record.name then t.name = record.name end
end

-- Channeled spells: timed from the channel's own window, which also handles
-- talents that change its length.
local function ChannelStart(castGUID, spellID)
  if not on("enabled") then return end
  local baseID = RANK2BASE[spellID]
  if not baseID or not CHANNELS[baseID] then return end
  activeChannel = nil
  local record = consume(castGUID)
  local key = record and record.key
  if not key then return end
  local dur = CastDuration(baseID, spellID)
  local expiration = GetTime() + dur
  local okc, _, _, _, _, endMS = pcall(UnitChannelInfo, "player")
  if okc and not IsSecret(endMS) and type(endMS) == "number" and endMS > 0 then expiration = endMS / 1000 end
  local name, icon = SpellIdentity(spellID, baseID)
  local dot = addDot(key, baseID, spellID, expiration - GetTime(), expiration, name, icon)
  if dot then activeChannel = { baseID = baseID, key = key } end
  local t = targets[key]
  if t and record.name then t.name = record.name end
end

-- Pushback shortens the channel: the timer follows the new end time.
local function ChannelUpdate(spellID)
  if not on("enabled") then return end
  local baseID = RANK2BASE[spellID]
  if not baseID or not CHANNELS[baseID] then return end
  local okc, _, _, _, _, endMS = pcall(UnitChannelInfo, "player")
  if not (okc and not IsSecret(endMS) and type(endMS) == "number" and endMS > 0) then return end
  if not activeChannel or activeChannel.baseID ~= baseID then return end
  local t = targets[activeChannel.key]
  local dot = t and t.dots[baseID]
  if dot and dot.channel then dot.expirationTime = endMS / 1000 end
end

local function ChannelStop(spellID)
  if not on("enabled") then return end
  local baseID = RANK2BASE[spellID]
  if not activeChannel or (baseID and activeChannel.baseID ~= baseID) then return end
  local channel = activeChannel
  activeChannel = nil
  local t = targets[channel.key]
  if not t then return end
  local dot = t.dots[channel.baseID]
  if dot and dot.channel then t.dots[channel.baseID] = nil end
  if not next(t.dots) then dropTarget(channel.key) end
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
local function readEffects(unit, helpful)
  local present = {}
  local filter = helpful and "HELPFUL|PLAYER" or AURA_FILTER
  for i = 1, 255 do
    local ok, aura = pcall(C_UnitAuras.GetAuraDataByIndex, unit, i, filter)
    if not ok then return end
    if not aura then return present end
    if IsSecret(aura.name) or IsSecret(aura.icon) then return end
    local id = aura.spellId
    if IsSecret(id) or IsSecret(aura.duration) or IsSecret(aura.expirationTime)
        or IsSecret(aura.applications) then return end
    local base = not helpful and RANK2BASE[id]
    if id and (base or helpful or DB.extras or DB.watch[id]) and
        (aura.duration or 0) > 0 and (aura.expirationTime or 0) > GetTime() then
      present[base or id] = aura
    end
  end
end

local function marker(unit)
  if not GetRaidTargetIndex then return end
  local ok, index = pcall(GetRaidTargetIndex, unit)
  if ok and not IsSecret(index) then return index end
end

local function VerifyUnit(unit, visited)
  local key = UnitKey(unit)
  if not key or visited[key] then return false end
  local attack = hostile(unit)
  if attack == nil then return false end
  local helpful = not attack
  if helpful and (not DB.hots or unit ~= "target") then return false end
  if UnitIsDead then
    local ok, dead = pcall(UnitIsDead, unit)
    if ok and (IsSecret(dead) or dead) then return false end
  end
  local present = readEffects(unit, helpful)
  if not present then return false end
  visited[key] = true
  local t = targets[key]
  local now = GetTime()
  if t then
    for id,dot in pairs(t.dots) do
      if not dot.channel and not present[id] and
          (dot.source == "verified" or now - (dot.expirationTime - dot.duration) > 2) then
        t.dots[id] = nil
      end
    end
  end
  for id,aura in pairs(present) do
    if not CHANNELS[id] then
      if not helpful and SPELLS[id] and (not DB.learned[aura.spellId] or DB.learned[aura.spellId].duration ~= aura.duration) then
        DB.learned[aura.spellId] = { name = aura.name, icon = aura.icon,
          duration = aura.duration, harmful = true }
      end
      local dot = addDot(key,id,aura.spellId,aura.duration,aura.expirationTime,aura.name,aura.icon,true)
      if dot then
        dot.applications = aura.applications
        dot.isHarmful = not helpful
      end
    end
  end
  t = targets[key]
  if t then
    t.name = unitName(unit) or t.name
    t.marker = marker(unit)
    if not next(t.dots) then dropTarget(key) end
  end
  if unit == "target" and not helpful then
    checkedKey = key
    for id in pairs(DB.watch) do
      if not present[id] and not DB.black[id] then
        local name,icon = SpellIdentity(id,id)
        missing[id] = { baseID=id, spellId=id, name=name or tostring(id), icon=icon, missing=true }
      end
    end
  end
  return t ~= nil or next(missing) ~= nil
end

local function VerifyAll()
  local changed = next(missing) ~= nil
  checkedKey = nil
  wipeTable(missing)
  if DB and on("enabled") and DB.debuffs and not DB.demo and CanVerify() then
    local visited = {}
    for _,unit in ipairs({"target","mouseover","focus"}) do
      if VerifyUnit(unit,visited) then changed = true end
    end
    for _,plate in ipairs(PLATE_UNITS) do
      if UnitExists(plate) and VerifyUnit(plate,visited) then changed = true end
    end
  end
  if changed then render() end
  return changed
end

local function VerifyIfDue()
  local now = GetTime()
  if now - lastVerify < VERIFY_GAP then
    verifyPending = true
    wake()
    return
  end
  lastVerify, verifyPending = now, nil
  VerifyAll()
end

-- Sweep the model even when all bars are hidden. Sleep between deadlines.
local function sweep(now)
  if not on("enabled") then return false end
  local changed = false
  for guid,record in pairs(pending) do
    if record.untilTime <= now then pending[guid] = nil end
  end
  for i = #targetOrder,1,-1 do
    local key = targetOrder[i]
    local dots = targets[key].dots
    for id,dot in pairs(dots) do
      if dot.expirationTime <= now or (not dot.isHarmful and not DB.hots)
          or (dot.isHarmful and dot.source == "verified" and not SPELLS[id] and not DB.extras and not DB.watch[id]) then
        dots[id], changed = nil, true
      end
    end
    if not next(dots) then dropTarget(key) end
  end
  for _,list in ipairs({seen.player or {},cast}) do
    for id,aura in pairs(list) do
      if (aura.expirationTime or 0) > 0 and aura.expirationTime <= now then
        list[id], changed = nil, true
      end
    end
  end
  return changed
end

local nextSweep = 0
local function maintain()
  if not on("enabled") then f:SetScript("OnUpdate",nil) return end
  local now = GetTime()
  if now < nextSweep then return end
  nextSweep = now + 0.1
  if verifyPending then VerifyIfDue() end
  local expired = sweep(now)
  if expired and next(DB.watch) and CanVerify() then VerifyIfDue() end
  if scanDue() or expired then render() end
  if not (next(pending) or next(targets) or next(dirtyGroup) or verifyPending or next(cast)) then
    f:SetScript("OnUpdate",nil)
  end
end
wake = function() f:SetScript("OnUpdate",maintain) end

-- Pausing keeps the current model for a quick resume, but discards work that
-- could otherwise complete after the master switch is turned off.
local function clearTransient()
  wipeTable(pending)
  wipeTable(cast)
  wipeTable(missing)
  wipeTable(dirtyGroup)
  checkedKey = nil
  verifyPending = nil
  f:SetScript("OnUpdate", nil)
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
local palette = {"548BD7","A16AD5","4EAE88","C55558","CA903D","528F99","BB698C"}
local function barColor(aura)
  local id = aura.baseID or aura.spellId
  local hex = DB.colors[id]
  if aura.missing then return .25,.25,.29 end
  if hex then return tonumber(hex:sub(1,2),16)/255, tonumber(hex:sub(3,4),16)/255, tonumber(hex:sub(5),16)/255 end
  if DB.theme == "Class" and RAID_CLASS_COLORS then
    local c = RAID_CLASS_COLORS[select(2,UnitClass("player"))]
    if c then return c.r,c.g,c.b end
  elseif DB.theme == "Minimal" then
    return .35,.58,.65
  elseif DB.theme == "Forever" then
    local color = tonumber(palette[id % #palette + 1],16)
    return math.floor(color/65536)/255, math.floor(color/256)%256/255, color%256/255
  end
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

  local function savePosition()
    local point, _, relPoint, x, y = b.frame:GetPoint(1)
    DB.pos = DB.pos or {}
    DB.pos[key] = { point = point, relPoint = relPoint, x = x, y = y }
  end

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
    savePosition()
  end)
  -- The game calls OnUpdate handlers with the frame, not the block; this
  -- wrapper keeps the block table. One closure per block, made once.
  b.tick = function() tickBlock(b) end

  b.frame.defaultY = defaultY
  b.frame:SetScript("OnDragStart", function(self) self:StartMoving() end)
  b.frame:SetScript("OnDragStop", function(self)
    self:StopMovingOrSizing()
    savePosition()
  end)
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
    bar.stack = bar:CreateFontString(nil,"OVERLAY")
    bar.stack:SetPoint("BOTTOMRIGHT",bar.icon,"BOTTOMRIGHT",0,0)
    bar.stack:SetFont("Fonts\\FRIZQT__.TTF",11,"OUTLINE")
    bar.border = bar:CreateTexture(nil,"BACKGROUND")
    bar.border:SetPoint("TOPLEFT",bar.icon,"TOPLEFT",-1,1)
    bar.border:SetPoint("BOTTOMRIGHT",bar.icon,"BOTTOMRIGHT",1,-1)
    bar.border:SetColorTexture(.035,.035,.05,.95)
    bar.bar.bg:SetColorTexture(.04,.05,.075,.82)
    bar.time:SetJustifyH("RIGHT")
    bar.label:SetWordWrap(false)
    bar.tickTex = {}
    if CAN_REGISTER_CLICKS then
      bar:RegisterForClicks("RightButtonUp")
      bar:EnableMouse(true)
    end
    bar:SetScript("OnMouseUp", function(self, button)
      if button ~= "RightButton" then return end
      -- Demo bars carry fake spell IDs; right-clicking them must not
      -- write junk into the real blacklist.
      if on("demo") then return end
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

-- Demo preview (/ft demo): fixed fake auras for both blocks, so the blocks
-- can be positioned, scaled and sized before any real buff or DoT exists —
-- with nothing tracked, both blocks hide completely and a fresh install has
-- nothing to drag. Expiration times are recomputed on every render, so the
-- preview loops instead of emptying out; scans and verification are gated
-- while it is on, and the fake spell IDs are kept out of the blacklist.
local function demoAuras()
  local now = GetTime()
  return {
    ["demo:1"] = { name = "Mark of the Wild", spellId = 9001,
      icon = "Interface\\Icons\\Spell_Nature_Regeneration",
      duration = 0, expirationTime = 0, isHarmful = false },
    ["demo:2"] = { name = "Power Word: Fortitude", spellId = 9002,
      icon = "Interface\\Icons\\Spell_Holy_WordFortitude",
      duration = 1800, expirationTime = now + 780, isHarmful = false },
    ["demo:3"] = { name = "Inner Fire", spellId = 9003,
      icon = "Interface\\Icons\\Spell_Fire_SealOfFire",
      duration = 30, expirationTime = now + 9.5, isHarmful = false },
  }
end

local DEMO_TARGET_ORDER = { "demo1", "demo2" }

local function demoTargets()
  local now = GetTime()
  return {
    demo1 = { name = "Rageclaw", dots = {
      [9005] = { baseID = 9005, spellId = 9005, name = "Moonfire",
        icon = "Interface\\Icons\\Spell_Nature_WispSplode",
        duration = 12, expirationTime = now + 9.5, isHarmful = true, ticks = 4 },
      [9006] = { baseID = 9006, spellId = 9006, name = "Rip",
        icon = "Interface\\Icons\\Ability_GhoulFrenzy",
        duration = 12, expirationTime = now + 4, isHarmful = true, ticks = 6 },
    } },
    demo2 = { name = "Training Dummy", dots = {
      [9007] = { baseID = 9007, spellId = 9007, name = "Shadow Word: Pain",
        icon = "Interface\\Icons\\Spell_Shadow_ShadowWordPain",
        dispelName = "Magic", duration = 18, expirationTime = now + 14,
        isHarmful = true, ticks = 6 },
    } },
  }
end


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

local function paint(bar,now)
  local dot = bar.aura
  local remain = bar.expires - now
  if remain <= 0 then return end
  local bucket = remain >= 3600 and -3600 or remain >= 60 and -math.floor(remain) or math.floor(remain*10+.5)
  if bucket ~= bar.bucket then
    bar.bucket = bucket
    bar.time:SetText(timeText(remain))
  end
  if not bar.compact then bar.bar:SetValue(math.min(1,remain/bar.duration)) end
  local warning = DB.warnings[dot.baseID] or DB.warning
  local final = dot.ticks and bar.duration/dot.ticks or 1
  if DB.castLead and warning > 0 then warning = warning + (dot.castSeconds or 0) end
  local stage = 0
  if DB.alerts and dot.isHarmful and not dot.channel and warning > 0 then
    if remain <= final then stage = 2
    elseif remain <= warning then stage = 1 end
  end
  if bar.stage ~= stage then
    bar.stage = stage
    if stage == 2 then bar.bar:SetStatusBarColor(.87,.18,.18)
    elseif stage == 1 then bar.bar:SetStatusBarColor(.91,.53,.12)
    else bar.bar:SetStatusBarColor(barColor(dot)) end
    if stage > 0 and DB.sound and not dot.alerted and not DB.demo and PlaySound then
      dot.alerted = true
      pcall(PlaySound,8959)
    end
  end
  local alpha = stage == 2 and .88+.12*math.cos(remain*8) or 1
  if DB.fade then alpha = alpha * math.min(1,remain*5,.45+(now-bar.started)*5) end
  bar:SetAlpha(alpha)
end

local function decorate(bar,aura,width,h,compact)
  if not bar.aura or bar.aura.spellId ~= aura.spellId or bar.expires ~= aura.expirationTime then bar.started = GetTime() end
  bar.aura,bar.compact,bar.bucket,bar.stage = aura,compact,nil,nil
  bar:SetAlpha(1)
  bar:ClearAllPoints()
  bar.bar:ClearAllPoints()
  if compact then
    bar.bar:SetPoint("TOPLEFT",bar.icon,"BOTTOMLEFT",0,0)
    bar.bar:SetPoint("TOPRIGHT",bar.icon,"BOTTOMRIGHT",0,0)
    bar.label:Hide()
    bar.bar:SetValue(1)
  else
    bar.bar:SetPoint("LEFT",bar.icon,"RIGHT",3,0)
    bar.bar:SetPoint("RIGHT")
    bar.label:SetWidth(math.max(1,width-h-58))
    bar.label:Show()
  end
  local count = aura.applications or 0
  local cap = DB.caps[aura.baseID or aura.spellId]
  bar.stack:SetText(count > 1 and tostring(count) or "")
  if cap and count >= cap then bar.stack:SetTextColor(1,.8,.15) else bar.stack:SetTextColor(1,1,1) end
  local prefix = DB.sources and ({estimated="~ ",learned="* ",verified="+ "})[aura.source] or ""
  bar.label:SetText(prefix .. (aura.name or "?"))
  bar.bar:SetStatusBarColor(barColor(aura))
end

tickBlock = function(block)
  local now = GetTime()
  if scanDue() then render() return end
  for _,bar in pairs(block.bars) do
    if bar.timed then
      if bar.expires <= now then
        sweep(now)
        if next(DB.watch) and CanVerify() then VerifyIfDue() end
        render()
        return
      end
      paint(bar,now)
    end
  end
end

-- Rebuilds the buff block from seen[] plus own-cast synths. Sorted
-- soonest-expiry first, permanent auras last, cut at maxBars. Called only
-- when a set changed or a bar expired; the OnUpdate ticks fills without
-- touching this.
local function renderBlock(group)
  local block = blocks[group]
  local g = GROUPS[group]
  if not on("enabled") or (not DB.demo and not g.shown()) then
    block.frame:Hide()
    block.frame:SetScript("OnUpdate", nil)
    return
  end
  local n = 0
  local seenSpells = {}
  -- Demo replaces the real set entirely, so the preview shows the canonical
  -- layout regardless of what is actually on the player.
  local source = on("demo") and demoAuras() or seen[group]
  for key, aura in pairs(source or {}) do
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
  if not on("demo") then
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
  end
  table.sort(sortScratch, function(a, b)
    local at, bt = a.aura.expirationTime or 0, b.aura.expirationTime or 0
    if (at > 0) ~= (bt > 0) then return at > 0 end  -- timed before permanent
    return at < bt
  end)

  local w,h = DB.buffWidth or DB.width, DB.buffHeight or DB.height
  if DB.theme == "Minimal" then h = math.min(h,13) end
  local limit = num("maxBars")
  local shown = math.min(n, limit)
  local anyTimed = false
  local wanted = {}   -- [key] = true, for the bars-map cleanup below
  for i = 1, shown do
    local entry = sortScratch[i]
    wanted[entry.key] = true
    local bar = getBar(block, i)
    local aura = entry.aura
    decorate(bar,aura,w,h,false)
    bar.targetKey = nil
    bar.icon:SetTexture(aura.icon)
    bar.icon:SetSize(h, h)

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
      paint(bar,GetTime())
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
-- under it sorted soonest-expiry first. Pinning changes display order only.
local function renderTargets()
  local block = blocks.target
  local current = DB.demo and "demo1" or ((next(targets) or checkedKey) and UnitKey("target"))
  local source,order = targets,targetOrder
  if DB.demo then source,order = demoTargets(),DEMO_TARGET_ORDER end
  local candidates,groups,names,serial = {},{},{},{}
  local function offer(key,t,id,dot)
    if DB.demo or not DB.black[id] then
      candidates[#candidates+1] = { key=key, target=t, id=id, dot=dot,
        deadline=dot.expirationTime or math.huge }
    end
  end
  if on("enabled") and (DB.demo or DB.debuffs) then
    for _,key in ipairs(order) do
      local t = source[key]
      names[t.name] = (names[t.name] or 0)+1
      serial[key] = names[t.name]
      for id,dot in pairs(t.dots) do offer(key,t,id,dot) end
    end
    if current and current == checkedKey and CanVerify() then
      local t = source[current] or { name=unitName("target") or "?", dots={} }
      for id,dot in pairs(missing) do
        if not t.dots[id] then offer(current,t,id,dot) end
      end
    end
  end
  -- Select globally before pinning or grouping so a refresh cannot bury a shorter timer.
  table.sort(candidates,function(a,b)
    if a.deadline ~= b.deadline then return a.deadline < b.deadline end
    if a.key ~= b.key then return a.key < b.key end
    return a.id < b.id
  end)
  local selected,hidden = {},{}
  for i,row in ipairs(candidates) do
    local key = row.key
    if i <= DB.maxBars then
      if not selected[key] then
        selected[key] = {}
        table.insert(groups,DB.pin and key == current and 1 or #groups+1,key)
      end
      table.insert(selected[key],row)
    elseif not selected[key] then hidden[key] = true end
  end
  local w,h = DB.width,DB.height
  if DB.theme == "Minimal" then h = math.min(h,13) end
  local y,n,timed = 0,0,false
  wipeTable(block.bars)
  for index,key in ipairs(groups) do
    local t = selected[key][1].target
    local active = key == current
    local hdr = getHeader(block,index)
    local mark = t.marker
    if active then mark = marker("target") end
    local prefix = mark and ("|TInterface\\TargetingFrame\\UI-RaidTargetingIcon_"..mark..":12|t ") or ""
    local suffix = (names[t.name] or 0)>1 and (" #"..serial[key]) or ""
    hdr:SetText(prefix..t.name..suffix)
    if not hdr.accent then
      hdr.accent = block.frame:CreateTexture(nil,"ARTWORK")
      hdr.accent:SetSize(3,10)
      hdr.accent:SetColorTexture(1,.74,.23,.95)
    end
    hdr.accent:SetPoint("TOPLEFT",block.frame,"TOPLEFT",-6,-y-1)
    if active then hdr.accent:Show() else hdr.accent:Hide() end
    hdr:SetWidth(w)
    hdr:SetWordWrap(false)
    if active then hdr:SetTextColor(1,.8,.32,1) else hdr:SetTextColor(.76,.8,.88,1) end
    hdr:SetPoint("TOPLEFT",block.frame,"TOPLEFT",0,-y-1)
    hdr:Show()
    y = y+15
    local compact = DB.compact and not active
    local columns = math.max(1,math.floor(w/44))
    for j,row in ipairs(selected[key]) do
      local dot = row.dot
      n = n+1
      local bar = getBar(block,n)
      local size = compact and 40 or h
      decorate(bar,dot,w,size,compact)
      bar.targetKey,bar.baseID = key,row.id
      bar.icon:SetTexture(dot.icon)
      bar.icon:SetSize(size,size)
      bar:SetSize(compact and size or w,size)
      bar.bar:SetHeight(compact and 13 or h)
      bar:SetPoint("TOPLEFT",block.frame,"TOPLEFT",compact and ((j-1)%columns)*44 or 0,-y)
      if not compact then y = y+h+2
      elseif j%columns == 0 or j == #selected[key] then y = y+57 end
      bar.timed = not dot.missing
      bar.time:Show()
      if dot.missing then
        bar.time:SetText("Missing")
        bar.bar:SetValue(1)
      else
        bar.expires,bar.duration = dot.expirationTime,dot.duration
        paint(bar,GetTime())
        timed = true
      end
      updateTicks(bar,not compact and dot.ticks or 0,w-h-3,h)
      bar:Show()
      block.bars["dot:"..key..":"..row.id] = bar
    end
    y = y+3
  end
  local headers = #groups
  if #candidates > n then
    local count = 0
    for _ in pairs(hidden) do count = count+1 end
    headers = headers+1
    local footer = getHeader(block,headers)
    if footer.accent then footer.accent:Hide() end
    footer:SetTextColor(.7,.74,.8,1)
    footer:SetText(string.format("+%d effects  /  %d more targets",#candidates-n,count))
    footer:SetPoint("TOPLEFT",block.frame,"TOPLEFT",0,-y)
    footer:Show()
    y = y+14
  end
  for i=headers+1,#block.hdrPool do
    local hdr=block.hdrPool[i]
    hdr:Hide()
    if hdr.accent then hdr.accent:Hide() end
  end
  for i=n+1,#block.pool do block.pool[i]:Hide() end
  block.frame:SetSize(w,math.max(1,y))
  block.frame:SetScale(DB.scale)
  if n>0 then block.frame:Show() else block.frame:Hide() end
  block.frame:SetScript("OnUpdate",timed and block.tick or nil)
end

render = function()
  sweep(GetTime())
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

local function updateMinimap()
  if not minimapButton then return end
  if on("minimap") then minimapButton:Show() else minimapButton:Hide() end
end

local function setupMinimap()
  if not minimapButton then minimapButton = _G["ForeverTimersMinimapButton"] end
  if not minimapButton and Minimap then
    minimapButton = CreateFrame("Button","ForeverTimersMinimapButton",Minimap)
  end
  if minimapButton and Minimap then
    minimapButton:SetSize(28,28)
    minimapButton:SetPoint("CENTER",Minimap,"CENTER",48,48)
    minimapButton:SetFrameStrata("MEDIUM")
    minimapButton:SetFrameLevel(8)
    minimapButton:EnableMouse(true)
    if not minimapButton.icon then
      minimapButton.icon = minimapButton:CreateTexture(nil,"ARTWORK")
      minimapButton.icon:SetAllPoints()
    end
    minimapButton.icon:SetTexture("Interface\\AddOns\\ForeverTimers\\icon.tga")
    minimapButton:SetScript("OnClick",function() ns.config() end)
    minimapButton:SetScript("OnEnter",function(self)
      if not GameTooltip then return end
      GameTooltip:SetOwner(self,"ANCHOR_LEFT")
      GameTooltip:SetText("ForeverTimers")
      GameTooltip:AddLine("Left-click to open settings",.349,.769,.906)
      GameTooltip:Show()
    end)
    minimapButton:SetScript("OnLeave",function()
      if GameTooltip then GameTooltip:Hide() end
    end)
  end
  updateMinimap()
end

-- ----------------------------------------------------------------- events ----

f:SetScript("OnEvent", function(self, event, ...)
  if DB and event ~= "ADDON_LOADED" and not on("enabled") then return end
  if event == "ADDON_LOADED" then
    if ... ~= ADDON then return end
    if type(ForeverTimersDB) ~= "table" then ForeverTimersDB = {} end
    if type(ForeverTimersCharacter) ~= "table" then
      ForeverTimersCharacter = {}
      for k,v in pairs(ForeverTimersDB) do
        if k ~= "learned" and k ~= "demo" then
          ForeverTimersCharacter[k] = type(v) == "table" and deepCopy(v) or v
        end
      end
      -- Characters get independent copies of legacy nested settings.
      local copy = {}
      for id,name in pairs(ForeverTimersDB.black or {}) do copy[id] = name end
      ForeverTimersCharacter.black = copy
      local positions = ForeverTimersCharacter.pos
      if positions and not positions.point then
        ForeverTimersCharacter.pos = { player = positions.player, target = positions.target }
      end
    end
    DB = ForeverTimersCharacter
    DB.demo = false
    for k, v in pairs(DEFAULTS) do
      if DB[k] == nil then DB[k] = (type(v) == "table" and {}) or v end
    end
    DB.width = math.max(110,math.min(400,tonumber(DB.width) or DEFAULTS.width))
    DB.height = math.max(12,math.min(40,tonumber(DB.height) or DEFAULTS.height))
    DB.maxBars = math.max(1,math.min(40,tonumber(DB.maxBars) or DEFAULTS.maxBars))
    f:UnregisterEvent("ADDON_LOADED")
    ActivateClass()
    if select(2,UnitClass("player")) == "PALADIN" and not DB.initialized then DB.extras = true end
    DB.initialized = true
    ns.setup({db=DB, defaults=DEFAULTS, spells=SPELLS, base=RANK2BASE, name=SpellIdentity,
      blocks=blocks, print=P, update=function()
        setLock(DB.lock)
        updateMinimap()
        scanAll()
        VerifyAll()
      end})
    setupMinimap()
    -- One-block versions saved a single position; it becomes the buff block's.
    if type(DB.pos) == "table" and DB.pos.point then
      DB.pos = { player = DB.pos }
    end
    -- One-time welcome: a fresh install shows nothing until a buff or DoT
    -- exists, so say what the blocks are and how to see and move them.
    if DB.hinted == nil then
      DB.hinted = true
      P("Welcome! Two blocks of timer bars: your buffs, and your DoTs on every enemy you tag.")
      P("Nothing shows until you have one - /ft demo previews both, /ft unlock lets you drag them, /ft config opens settings.")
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
  elseif event == "PLAYER_REGEN_DISABLED" then
    DB.demo = false
    if ns.closeConfig then ns.closeConfig() end
    wipeTable(missing)
    checkedKey = nil
    scanAll()
  elseif event == "RAID_TARGET_UPDATE" then
    for _,unit in ipairs(PLATE_UNITS) do
      local t = targets[UnitKey(unit)]
      if t then t.marker = marker(unit) end
    end
    render()
  elseif event == "PLAYER_TARGET_CHANGED" then
    VerifyAll()
    render()
  elseif event == "UNIT_AURA" then
    local unit = ...
    if unit == "player" then
      markDirty("player")
      wake()
    elseif unit == "target" or unit == "focus" or unit == "mouseover"
        or (unit and unit:match("^nameplate") and (DB.extras or next(targets))) then
      VerifyIfDue()
    end
  elseif event == "UNIT_SPELLCAST_SENT" then
    -- unit, destination name, castGUID, spellID. The destination resolves
    -- @mouseover / @focus macros; combo points are read now, before the
    -- cast consumes them.
    local unit, destName, castGUID, id = ...
    local info = SPELLS[RANK2BASE[tonumber(id)]]
    if unit ~= "player" or not castGUID or not info then return end
    local sent = not IsSecret(destName) and type(destName) == "string" and destName ~= "" and destName
    local record = destination(sent) or {}
    record.untilTime = GetTime() + 30
    if info.cp then
      local ok, cp = pcall(GetComboPoints, "player", record.unit or "target")
      if ok and not IsSecret(cp) and type(cp) == "number" and cp > 0 then record.cp = cp end
    end
    pending[castGUID] = record
    wake()
  elseif event == "UNIT_SPELLCAST_FAILED" or event == "UNIT_SPELLCAST_INTERRUPTED"
      or event == "UNIT_SPELLCAST_FAILED_QUIET" then
    local unit, guid = ...
    if unit == "player" and guid then pending[guid] = nil end
  elseif event == "UNIT_SPELLCAST_SUCCEEDED" then
    -- The combat workaround, two halves: tracked DoTs start estimates from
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
      wake()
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
    if unit == "player" and CHANNELS[RANK2BASE[tonumber(spellID)]] then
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
    if unit and (next(targets) or checkedKey) then
      local okd, dead = pcall(UnitIsDead, unit)
      if okd and not IsSecret(dead) and dead then
        local key = UnitKey(unit)
        if key and (targets[key] or key == checkedKey) then
          if key == checkedKey then checkedKey = nil wipeTable(missing) end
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
    scanAll()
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
for _,event in ipairs({"UNIT_SPELLCAST_FAILED","UNIT_SPELLCAST_FAILED_QUIET","UNIT_SPELLCAST_INTERRUPTED","RAID_TARGET_UPDATE","PLAYER_REGEN_DISABLED"}) do
  pcall(f.RegisterEvent, f, event)
end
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
  if cmd == "config" then
    ns.config()
    return
  elseif cmd == "on" then
    DB.enabled = true
    scanAll()
    VerifyAll()
    P("On")
  elseif cmd == "off" then
    DB.enabled = false
    DB.demo = false
    clearTransient()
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
  elseif cmd == "unlock" then
    setLock(false)
    P("Unlocked: drag the yellow pads to move each block")
  elseif cmd == "demo" then
    if not DB.demo and InCombatLockdown and InCombatLockdown() then P("Preview is available outside combat.") return end
    DB.demo = not on("demo")
    if DB.demo then
      P("Demo: fake bars in both blocks - /ft unlock to drag them, /ft scale / width / height to size them, /ft demo again to go back to real data")
    else
      P("Demo off: showing real data again")
    end
    scanAll()
    if not DB.demo then VerifyAll() end
  elseif cmd == "hide" then
    if on("demo") then
      P("Demo bars are showing - /ft demo to turn it off first, right-clicks and /ft hide would blacklist fake spell IDs")
    else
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
          P("Hidden: " .. table.concat(hits, ", ") .. " (back with /ft unhide " .. (hits[1] or "") .. " or /ft showall)")
          scanAll()
        else
          P("No visible spell matches that name")
        end
      end
    end
  elseif cmd == "unhide" then
    local name = msg:match("^%s*%S+%s+(.+)")
    if not name then
      P("Usage: /ft unhide <part of the spell name> (/ft list shows what is hidden)")
    else
      local needle = name:lower()
      local removed = {}
      for id, hidName in pairs(DB.black) do
        local n = hidName and hidName:lower() or ""
        if n:find(needle, 1, true) then
          removed[#removed + 1] = hidName or ("#" .. tostring(id))
          DB.black[id] = nil
        end
      end
      if removed[1] then
        P("Unhidden: " .. table.concat(removed, ", "))
        scanAll()
      else
        P("Nothing hidden matches that name (/ft list shows the blacklist)")
      end
    end
  elseif cmd == "list" then
    local names = {}
    for id, hidName in pairs(DB.black) do
      names[#names + 1] = (hidName or ("#" .. tostring(id))) .. " (" .. id .. ")"
    end
    if names[1] then
      table.sort(names)
      P(#names .. " hidden: " .. table.concat(names, ", ") .. " - /ft unhide <name> for one, /ft showall for all")
    else
      P("Blacklist is empty - right-click a bar or /ft hide <name> to hide a spell")
    end
  elseif cmd == "status" then
    local hidden = 0
    for _ in pairs(DB.black) do hidden = hidden + 1 end
    P(string.format(
      "enabled %s, buffs %s, enemy DoTs %s, %s, scale %.2f, %dx%d px, max %d bars, %d hidden%s",
      on("enabled") and "on" or "off", on("buffs") and "on" or "off",
      on("debuffs") and "on" or "off",
      on("lock") and "locked" or "unlocked",
      num("scale"), num("width"), num("height"), num("maxBars"), hidden,
      on("demo") and ", demo preview" or ""))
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
      DB[key] = math.max(key=="width" and 110 or key=="height" and 12 or 1, math.min(key=="width" and 400 or 40, math.floor(arg)))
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
    P(VERSION .. " - /ft config | on|off|buffs|debuffs|lock|unlock|demo|hide <name>|unhide <name>|list|status|scale|width|height|maxbars|showall|reset")
  end
  render()
end

-- Test hooks: the harness in tests/load.lua drives these directly. The tables
-- are live references, so assertions see exactly what the bars see.
ns.DB = function() return DB end
ns.test = {
  pending = pending, scan = scan, scanAll = scanAll, render = render, scanDue = scanDue,
  seen = seen, cast = cast, blocks = blocks, GROUPS = GROUPS,
  targets = targets, targetOrder = targetOrder, SPELLS = SPELLS,
  RANK2BASE = RANK2BASE, CHANNELS = CHANNELS,
  UnitKey = UnitKey, VerifyAll = VerifyAll, CanVerify = CanVerify,
  fire = function(event, ...) f:GetScript("OnEvent")(f, event, ...) end,
  setLock = function(v) setLock(v) end,
  minimap = function() return minimapButton end,
}
_G.ForeverTimers = ns
