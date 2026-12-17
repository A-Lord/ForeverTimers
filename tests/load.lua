-- Loads ClassSpells.lua + ForeverTimers.lua against fake frames and a fake
-- C_UnitAuras, then drives the whole path: buff scans, DoTimer-style cast
-- timing on multiple enemies (GUID and nameplate keys, ranks, combo points,
-- channels, learned-duration override), out-of-combat verification, expiry
-- ticks, death and blacklist, and the slash commands. Everything runs on a
-- controllable clock.
local now = 400
GetTime = function() return now end

local queued = {}
C_Timer = { After = function(_, fn) queued[#queued + 1] = fn end }
SlashCmdList = {}

-- A fake frame: records scripts, visibility, text. Enough surface for the
-- addon's blocks, their bar pools and their textures.
local function fakeFrame(parent)
  local fr = {
    visible = false,
    children = {},
    scripts = {},
  }
  function fr:SetScript(k, fn) self.scripts[k] = fn end
  function fr:GetScript(k) return self.scripts[k] end
  function fr:Show() self.visible = true end
  function fr:Hide() self.visible = false end
  function fr:IsShown() return self.visible end
  function fr:SetWidth(w) self.width = w end
  function fr:SetHeight(h) self.height = h end
  function fr:SetSize(w, h) self.width, self.height = w, h end
  function fr:SetPoint() end
  function fr:SetAllPoints() end
  function fr:GetPoint() return "CENTER", parent, "CENTER", 0, 0 end
  function fr:ClearAllPoints() end
  function fr:SetFrameStrata() end
  function fr:SetFrameLevel() end
  function fr:GetFrameLevel() return 0 end
  function fr:SetScale() end
  function fr:SetClampedToScreen() end
  function fr:SetMovable() end
  function fr:EnableMouse() end
  function fr:RegisterForDrag() end
  function fr:RegisterForClicks() end
  function fr:RegisterEvent() end
  function fr:UnregisterEvent() end
  function fr:StartMoving() end
  function fr:StopMovingOrSizing() end
  function fr:SetStatusBarColor() end
  function fr:SetStatusBarTexture() end
  function fr:SetMinMaxValues() end
  function fr:SetValue(v) self.value = v end
  function fr:GetStatusBarTexture()
    local t = fakeFrame(self)
    function t:SetAlpha() end
    return t
  end
  function fr:CreateTexture()
    local t = fakeFrame(self)
    function t:SetColorTexture() end
    function t:SetTexture() end
    function t:SetTexCoord() end
    function t:SetAllPoints() end
    return t
  end
  function fr:CreateFontString()
    local fs = fakeFrame(self)
    function fs:SetText(t) self.text = t end
    function fs:SetFont() end
    function fs:SetJustifyH() end
    function fs:SetShadowOffset() end
    function fs:SetShadowColor() end
    function fs:SetTextColor() end
    return fs
  end
  if parent then parent.children[#parent.children + 1] = fr end
  return fr
end

local frames = {}
CreateFrame = function(_, name, parent)
  local fr = fakeFrame(parent)
  frames[#frames + 1] = fr
  return fr
end
UIParent = fakeFrame(nil)

-- Units: the target and a mouseover enemy, plus a nameplate that can stand in
-- for the target when its GUID is hidden (instance mode).
local unitNames = { target = "Mob", mouseover = "Mob2" }
local unitGUIDs = { player = "guid-player", target = "guid-target", mouseover = "guid-mouseover" }
local hostile = { target = true, mouseover = true }
local platesOn = false
UnitExists = function(u)
  return u == "player" or u == "target" or u == "mouseover"
    or (u == "nameplate1" and platesOn)
end
UnitGUID = function(u) return unitGUIDs[u] end
UnitName = function(u) return unitNames[u] end
UnitCanAttack = function(_, u) return hostile[u] and true or false end
UnitIsUnit = function(a, b) return a == b or (a == "target" and b == "nameplate1" and platesOn) end
UnitIsDead = function(u) return u == "target" and deadTarget end
deadTarget = false
InCombatLockdown = function() return false end
GetComboPoints = function() return 3 end
UnitChannelInfo = function()
  return "Mind Flay", "", "", now * 1000, (now + 3) * 1000
end
UnitClass = function() return "Druid", "DRUID" end

-- The client's spell info (names and icons for the cast-driven dots).
C_Spell = {
  GetSpellInfo = function(id)
    local names = { [8921] = "Moonfire", [9833] = "Moonfire", [1943] = "Rupture",
      [15407] = "Mind Flay", [589] = "Shadow Word: Pain" }
    local n = names[id]
    return n and { name = n, iconID = "icon" .. id } or nil
  end,
}

-- The event frame is created first, then the CAN_REGISTER_CLICKS probe; then
-- the buff block (frame + drag pad) and the debuff block (frame + drag pad).
local eventFrame, buffsFrame, buffsDrag, debuffsFrame, debuffsDrag

local said, realPrint = {}, print
print = function(...) said[#said + 1] = table.concat({ ... }, " ") end

assert(loadfile("ClassSpells.lua"))()
assert(loadfile("ForeverTimers.lua"))("ForeverTimers", {})
local ns = _G.ForeverTimers
eventFrame, buffsFrame, buffsDrag, debuffsFrame, debuffsDrag =
  frames[1], frames[3], frames[4], frames[5], frames[6]
assert(eventFrame and buffsDrag and debuffsDrag
  and buffsDrag.scripts.OnDragStart and debuffsDrag.scripts.OnDragStart,
  "frames created in toc order")
local blocks = ns.test.blocks

-- Fake auras. The player carries a long buff and a permanent buff; enemies
-- carry the DoTs a read would see (byPlayer marks auras the HARMFUL|PLAYER
-- filter lets through).
local auras = {
  player = {
    { name = "Mark of the Wild", spellId = 1, icon = "i1", duration = 0, expirationTime = 0,
      instanceID = 11, isHarmful = false },
    { name = "Omen of Clarity", spellId = 2, icon = "i2", duration = 900, expirationTime = 1300,
      auraInstanceID = 12, isHarmful = false },
  },
  target = {},
  mouseover = {},
}
C_UnitAuras = {
  GetAuraDataByIndex = function(unit, i, filter)
    local list = auras[unit]
    local a = list and list[i]
    if not a then return nil end
    if filter:find("HARMFUL") and not a.isHarmful then return nil end
    if filter:find("HELPFUL") and a.isHarmful then return nil end
    if filter:find("PLAYER") and not a.byPlayer then return nil end
    return a
  end,
}

-- Login: DB defaults appear, the class tables flatten, buffs scan.
ns.test.fire("ADDON_LOADED", "ForeverTimers")
assert(ns.DB() and ns.DB().maxBars == 10, "defaults applied")
assert(ns.test.RANK2BASE[8921] == 8921 and ns.test.RANK2BASE[9833] == 8921,
  "Moonfire ranks resolve to one base")
assert(ns.test.SPELLS[8921].duration == 12, "class table active for DRUID")
ns.test.fire("PLAYER_ENTERING_WORLD")
assert(buffsFrame.visible, "buff block shows with auras")
assert(not debuffsFrame.visible, "debuff block hidden before any DoT")

local function shownBars(block)
  local n = 0
  for _, bar in ipairs(block.pool) do
    if bar.visible then n = n + 1 end
  end
  return n
end
assert(shownBars(blocks.player) == 2, "two buff bars shown")
assert(blocks.player.bars["player:12"] == blocks.player.pool[1],
  "buff bars keyed by group and instance")

-- A DoT: cast Moonfire rank 1 (8921, 9 s on Forever) on the target. SENT
-- resolves the destination, SUCCEEDED starts the timer from the class table.
ns.test.fire("UNIT_SPELLCAST_SENT", "player", "Mob", "c1", 8921)
ns.test.fire("UNIT_SPELLCAST_SUCCEEDED", "player", "c1", 8921)
local target = ns.test.targets["guid-target"]
assert(target and target.dots[8921], "cast created a dot on the target's GUID")
assert(target.dots[8921].ticks == 4, "tick count from the class table")
assert(debuffsFrame.visible and shownBars(blocks.target) == 1, "one DoT bar")
assert(blocks.target.hdrPool[1].text == "Mob", "enemy name line")
assert(blocks.target.pool[1].aura.baseID == 8921, "bar carries the dot")
assert(blocks.target.pool[1].time.text == "9.0",
  "rank 1 duration from the table, got " .. tostring(blocks.target.pool[1].time.text))

-- The fill runs down, then the expired dot drops and the block hides.
now = 405.5
debuffsFrame.scripts.OnUpdate()
assert(blocks.target.pool[1].time.text == "3.5", "tick updates remaining")
now = 409.5
debuffsFrame.scripts.OnUpdate()
assert(not debuffsFrame.visible and next(ns.test.targets) == nil,
  "expired dot dropped with its enemy")

-- In-combat lockdown: aura reads are impossible, but the cast still starts an
-- exact timer.
C_Secrets = { ShouldAurasBeSecret = function() return true end }
ns.test.fire("UNIT_SPELLCAST_SENT", "player", "Mob", "c2", 8921)
ns.test.fire("UNIT_SPELLCAST_SUCCEEDED", "player", "c2", 8921)
assert(ns.test.targets["guid-target"].dots[8921].expirationTime == now + 9,
  "cast-timed dot under the lockdown (rank 1 = 9 s)")

-- Any rank lands on the same base timer: Moonfire r10 refreshes it.
ns.test.fire("UNIT_SPELLCAST_SENT", "player", "Mob", "c3", 9833)
ns.test.fire("UNIT_SPELLCAST_SUCCEEDED", "player", "c3", 9833)
assert(ns.test.targets["guid-target"].dots[8921].spellId == 9833,
  "rank matched to the base dot")

-- A second enemy: @mouseover via the SENT destination name.
ns.test.fire("UNIT_SPELLCAST_SENT", "player", "Mob2", "c4", 8921)
ns.test.fire("UNIT_SPELLCAST_SUCCEEDED", "player", "c4", 8921)
assert(ns.test.targets["guid-mouseover"], "second enemy tracked on its own GUID")
assert(shownBars(blocks.target) == 2 and blocks.target.hdrPool[2].text == "Mob2",
  "one name line and one bar per enemy")

-- maxBars cuts the whole debuff block, most urgent first.
SlashCmdList.FOREVERTIMERS("maxbars 1")
assert(shownBars(blocks.target) == 1, "maxbars cuts the debuff block")
SlashCmdList.FOREVERTIMERS("maxbars 10")

-- Out of combat, real reads verify the dots and teach durations: a talented
-- Moonfire (15 s) overrides the table from then on.
C_Secrets = nil
auras.target[1] = { name = "Moonfire", spellId = 8921, icon = "i3", duration = 15,
  expirationTime = now + 15, auraInstanceID = 13, isHarmful = true, byPlayer = true }
ns.test.fire("PLAYER_TARGET_CHANGED")
assert(ns.DB().learned[8921] and ns.DB().learned[8921].duration == 15,
  "verification read learned the real duration")
ns.test.fire("UNIT_SPELLCAST_SENT", "player", "Mob", "c5", 8921)
ns.test.fire("UNIT_SPELLCAST_SUCCEEDED", "player", "c5", 8921)
assert(blocks.target.pool[1].time.text == "15.0",
  "learned duration overrides the table, got " .. tostring(blocks.target.pool[1].time.text))

-- A reset enemy loses its debuffs: verification drops them out of combat.
now = 430
auras.target[1] = nil
ns.test.fire("PLAYER_REGEN_ENABLED")
assert(ns.test.targets["guid-mouseover"] == nil, "vanished dot dropped on the mouseover enemy")
assert(ns.test.targets["guid-target"] == nil, "vanished dot dropped with the enemy")
assert(not debuffsFrame.visible, "debuff block hides with nothing left")

-- Hidden identity (instances): the target's GUID is secret, the nameplate
-- stands in as the key.
unitGUIDs.target = nil
platesOn = true
ns.test.fire("UNIT_SPELLCAST_SENT", "player", "Mob", "c6", 8921)
ns.test.fire("UNIT_SPELLCAST_SUCCEEDED", "player", "c6", 8921)
assert(ns.test.targets["NP:nameplate1:1"], "nameplate key used without a GUID")
now = 450
debuffsFrame.scripts.OnUpdate()
assert(next(ns.test.targets) == nil, "plate dot expires like any other")
platesOn = false
unitGUIDs.target = "guid-target"

-- A dead enemy loses its block at once.
ns.test.fire("UNIT_SPELLCAST_SENT", "player", "Mob", "c7", 8921)
ns.test.fire("UNIT_SPELLCAST_SUCCEEDED", "player", "c7", 8921)
deadTarget = true
ns.test.fire("UNIT_HEALTH", "target")
assert(next(ns.test.targets) == nil, "dead enemy dropped")
deadTarget = false

-- Class switch: Rupture's duration follows the combo points read at send time.
UnitClass = function() return "Rogue", "ROGUE" end
ns.test.fire("ADDON_LOADED", "ForeverTimers")
ns.test.fire("UNIT_SPELLCAST_SENT", "player", "Mob", "c8", 1943)
ns.test.fire("UNIT_SPELLCAST_SUCCEEDED", "player", "c8", 1943)
assert(ns.test.targets["guid-target"].dots[1943].expirationTime == now + 12,
  "3 combo points -> 12 s Rupture, got " ..
  tostring(ns.test.targets["guid-target"].dots[1943].expirationTime - now))

-- Class switch: channels are timed from the channel window itself.
UnitClass = function() return "Priest", "PRIEST" end
ns.test.fire("ADDON_LOADED", "ForeverTimers")
ns.test.fire("UNIT_SPELLCAST_CHANNEL_START", "player", "c9", 15407)
assert(ns.test.targets["guid-target"].dots[15407], "Mind Flay tracked")
assert(ns.test.targets["guid-target"].dots[15407].channel, "marked as a channel")
assert(blocks.target.pool[1].time.text == "3.0",
  "channel timed from UnitChannelInfo, got " .. tostring(blocks.target.pool[1].time.text))
ns.test.fire("UNIT_SPELLCAST_CHANNEL_STOP", "player", "c9", 15407)
assert(ns.test.targets["guid-target"].dots[15407] == nil, "channel stop removes the dot")
assert(ns.test.targets["guid-target"].dots[1943], "other dots survive a channel stop")

-- Right-click blacklists a dot by base ID; /ft showall brings it back.
now = 463   -- the Rupture from the rogue test runs out
debuffsFrame.scripts.OnUpdate()
ns.test.fire("UNIT_SPELLCAST_SENT", "player", "Mob", "c10", 589)
ns.test.fire("UNIT_SPELLCAST_SUCCEEDED", "player", "c10", 589)
assert(shownBars(blocks.target) >= 1, "SW:P bar shown")
blocks.target.pool[1].scripts.OnMouseUp(blocks.target.pool[1], "LeftButton")
assert(not ns.DB().black[589], "left click does not blacklist")
blocks.target.pool[1].scripts.OnMouseUp(blocks.target.pool[1], "RightButton")
assert(ns.DB().black[589] == "Shadow Word: Pain", "right click blacklists by base ID")
ns.test.fire("UNIT_AURA", "target")
assert(shownBars(blocks.target) == 0, "blacklisted dot left the block")
SlashCmdList.FOREVERTIMERS("showall")
assert(ns.DB().black[589] == nil, "showall clears the blacklist")

-- The in-combat aura lockdown: the buff scan keeps the last known set, and
-- own buff casts still get synthetic bars from learned durations.
C_Secrets = { ShouldAurasBeSecret = function() return true end }
table.insert(auras.player, { name = "Power Word: Fortitude", spellId = 5, icon = "i5",
  duration = 1800, expirationTime = now + 1800, auraInstanceID = 15, isHarmful = false })
ns.test.fire("UNIT_AURA", "player")
assert(not blocks.player.bars["player:15"], "locked-down scan keeps the old set")
ns.test.fire("UNIT_SPELLCAST_SUCCEEDED", "player", "c11", 2)
assert(blocks.player.bars["cast:2"], "own buff cast shows a synthetic bar in combat")
assert(blocks.player.bars["cast:2"].aura.expirationTime == now + 900,
  "synthetic bar timed from the learned duration")
C_Secrets = nil
now = now + 0.2
ns.test.fire("UNIT_AURA", "player")
assert(blocks.player.bars["player:15"], "scan resumes when the lockdown lifts")
assert(not blocks.player.bars["cast:2"], "synthetic bar yielded to the real one")

-- A unit the client cannot read right now (loading screen) keeps the old set.
C_UnitAuras.GetAuraDataByIndex = function() error("not available") end
ns.test.scan("player")
assert(blocks.player.bars["player:15"], "failed scan keeps the previous set")
C_UnitAuras.GetAuraDataByIndex = function(unit, i, filter)
  local list = auras[unit]
  local a = list and list[i]
  if not a then return nil end
  if filter:find("HARMFUL") and not a.isHarmful then return nil end
  if filter:find("HELPFUL") and a.isHarmful then return nil end
  if filter:find("PLAYER") and not a.byPlayer then return nil end
  return a
end

-- /ft off hides everything, /ft on brings it back, hide matches dots too.
SlashCmdList.FOREVERTIMERS("off")
assert(not buffsFrame.visible and not debuffsFrame.visible, "/ft off hides both blocks")
SlashCmdList.FOREVERTIMERS("on")
SlashCmdList.FOREVERTIMERS("hide Pain")
assert(ns.DB().black[589] == "Shadow Word: Pain", "/ft hide blacklists dots by name")
SlashCmdList.FOREVERTIMERS("showall")

-- Dragging saves a position per block, /ft reset clears them both.
buffsDrag.scripts.OnDragStart(buffsDrag)
buffsDrag.scripts.OnDragStop(buffsDrag)
assert(ns.DB().pos and ns.DB().pos.player, "buff block position saved")
debuffsDrag.scripts.OnDragStart(debuffsDrag)
debuffsDrag.scripts.OnDragStop(debuffsDrag)
assert(ns.DB().pos.target, "debuff block position saved")
SlashCmdList.FOREVERTIMERS("reset")
assert(ns.DB().pos == nil, "reset clears both positions")

SlashCmdList.FOREVERTIMERS("badcmd")
assert(said[#said]:find("on|off", 1, true), "unknown command prints usage")

-- The buff block still ticks its own bars out: the synthetic cast bar and
-- Omen run out; Fortitude and the permanent Mark keep the block up.
now = 1364
table.remove(auras.player, 2)
buffsFrame.scripts.OnUpdate()
ns.test.fire("UNIT_AURA", "player")
assert(shownBars(blocks.player) == 2, "permanent Mark and Fortitude survive")
assert(blocks.player.bars["cast:2"] == nil and blocks.player.bars["player:12"] == nil,
  "expired synth and Omen left the bars map")

print = realPrint
print("class tables, multi-target DoTs, lockdown casts, verification, channels, blacklist, slash OK")
