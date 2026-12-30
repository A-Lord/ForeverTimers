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
  function fr:SetText(v) self.text=v end
  function fr:GetText() return self.text or "" end
  function fr:SetAutoFocus() end
  function fr:SetFocus() end
  function fr:HighlightText() end
  function fr:SetAlpha(a) self.alpha=a end
  function fr:SetWordWrap() end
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
Minimap = fakeFrame(nil)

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
local addon = {}
assert(loadfile("Options.lua"))("ForeverTimers",addon)
assert(loadfile("ForeverTimers.lua"))("ForeverTimers",addon)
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
assert(said[1] and said[1]:find("Welcome", 1, true),
  "first-run hint printed on a fresh DB")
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
assert(target.dots[8921].ticks == 3, "tick count from the class table")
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
assert(blocks.target.pool[1].targetKey=="guid-mouseover","shorter DoT wins across targets")
assert(blocks.target.hdrPool[2].text:find("more targets"),"overflow summary replaces empty header")
SlashCmdList.FOREVERTIMERS("maxbars 10")

-- Out of combat, real reads verify the dots and teach durations: a talented
-- Moonfire (15 s) overrides the table from then on.
C_Secrets = nil
auras.target[1] = { name = "Moonfire", spellId = 8921, icon = "i3", duration = 15,
  expirationTime = now + 15, auraInstanceID = 13, isHarmful = true, byPlayer = true }
ns.test.fire("PLAYER_TARGET_CHANGED")
assert(blocks.target.pool[1].time.text=="15.0","active timer corrected before recast")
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
local channelEnd = now + 3
UnitChannelInfo = function()
  return "Mind Flay", "", "", now * 1000, channelEnd * 1000
end
ns.test.fire("UNIT_SPELLCAST_CHANNEL_START", "player", "c9", 15407)
assert(ns.test.targets["guid-target"].dots[15407], "Mind Flay tracked")
assert(ns.test.targets["guid-target"].dots[15407].channel, "marked as a channel")
assert(blocks.target.pool[1].time.text == "3.0",
  "channel timed from UnitChannelInfo, got " .. tostring(blocks.target.pool[1].time.text))
local targetChannelEnd = ns.test.targets["guid-target"].dots[15407].expirationTime
ns.test.fire("UNIT_SPELLCAST_SENT", "player", "Mob2", "c9b", 15407)
ns.test.fire("UNIT_SPELLCAST_CHANNEL_START", "player", "c9b", 15407)
assert(ns.test.targets["guid-mouseover"].dots[15407], "second enemy channel tracked")
channelEnd = now + 1
ns.test.fire("UNIT_SPELLCAST_CHANNEL_UPDATE", "player", "c9b", 15407)
assert(ns.test.targets["guid-mouseover"].dots[15407].expirationTime == now + 1,
  "channel update changes the active target")
assert(ns.test.targets["guid-target"].dots[15407].expirationTime == targetChannelEnd,
  "channel update leaves the other target unchanged")
ns.test.fire("UNIT_SPELLCAST_CHANNEL_STOP", "player", "c9b", 15407)
assert(not ns.test.targets["guid-mouseover"] or not ns.test.targets["guid-mouseover"].dots[15407],
  "channel stop removes the active target's dot")
assert(ns.test.targets["guid-target"].dots[15407],
  "channel stop leaves the other target's dot")
ns.test.fire("UNIT_SPELLCAST_SENT", "player", "Mob", "c9c", 15407)
ns.test.fire("UNIT_SPELLCAST_CHANNEL_START", "player", "c9c", 15407)
ns.test.fire("UNIT_SPELLCAST_CHANNEL_STOP", "player", "c9c", 15407)
assert(ns.test.targets["guid-target"].dots[15407] == nil, "channel stop removes the dot")
assert(ns.test.targets["guid-target"].dots[1943], "other dots survive a channel stop")
UnitChannelInfo = function()
  return "Mind Flay", "", "", now * 1000, (now + 3) * 1000
end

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

-- /ft off pauses tracking and learning; /ft on resumes both.
local offAura = { name = "Off Test", spellId = 777, icon = "i777", duration = 12,
  expirationTime = now + 12, auraInstanceID = 777, isHarmful = false }
table.insert(auras.player, offAura)
SlashCmdList.FOREVERTIMERS("off")
assert(not buffsFrame.visible and not debuffsFrame.visible, "/ft off hides both blocks")
ns.test.fire("UNIT_AURA", "player")
assert(ns.DB().learned[777] == nil, "/ft off does not learn auras")
ns.test.fire("UNIT_SPELLCAST_SENT", "player", "Mob2", "offcast", 589)
assert(not ns.test.pending.offcast, "/ft off ignores cast sends")
ns.test.fire("UNIT_SPELLCAST_SUCCEEDED", "player", "offcast", 589)
assert(not ns.test.targets["guid-mouseover"], "/ft off ignores cast landings")
table.remove(auras.player)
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
buffsFrame.scripts.OnDragStart(buffsFrame)
buffsFrame.scripts.OnDragStop(buffsFrame)
assert(ns.DB().pos and ns.DB().pos.player, "frame drag path saves buff position")
debuffsFrame.scripts.OnDragStart(debuffsFrame)
debuffsFrame.scripts.OnDragStop(debuffsFrame)
assert(ns.DB().pos.target, "frame drag path saves debuff position")
SlashCmdList.FOREVERTIMERS("reset")

SlashCmdList.FOREVERTIMERS("badcmd")
assert(said[#said]:find("on|off", 1, true), "unknown command prints usage")

-- Demo preview: both blocks show the fake bars even with nothing real tracked.
SlashCmdList.FOREVERTIMERS("demo")
assert(buffsFrame.visible and debuffsFrame.visible, "demo shows both blocks")
assert(shownBars(blocks.player) == 3, "three demo buff bars")
assert(shownBars(blocks.target) == 3, "three demo dot bars")
assert(blocks.target.hdrPool[1].text == "Rageclaw" and blocks.target.hdrPool[2].text == "Training Dummy",
  "demo enemy name lines")
assert(blocks.target.pool[1].aura.baseID == 9006, "demo dots sorted soonest first")
-- Scans and verification are gated in demo: a real aura event cannot touch it.
ns.test.fire("UNIT_AURA", "player")
assert(shownBars(blocks.player) == 3 and blocks.player.bars["player:15"] == nil,
  "demo survives a real aura event")
-- Right-clicking a demo bar, and /ft hide during demo, must not blacklist
-- the fake spell IDs.
blocks.player.pool[1].scripts.OnMouseUp(blocks.player.pool[1], "RightButton")
assert(next(ns.DB().black) == nil, "demo bars are not blacklisted")
SlashCmdList.FOREVERTIMERS("hide Moonfire")
assert(next(ns.DB().black) == nil, "/ft hide is gated during demo")
-- An expired demo bar refreshes instead of emptying the preview.
now = now + 10
buffsFrame.scripts.OnUpdate()
assert(shownBars(blocks.player) == 3, "expired demo bar comes back")
-- Verification on leaving preview can only retain a still-present effect.
auras.target[1]={spellId=589,name="Shadow Word: Pain",duration=18,
  expirationTime=now+5,isHarmful=true,byPlayer=true}
-- Back to real data: demo keys leave the bars map.
SlashCmdList.FOREVERTIMERS("demo")
assert(blocks.player.bars["demo:1"] == nil and shownBars(blocks.player) == 3,
  "demo off: real buffs again")

-- Blacklist management: /ft list, /ft unhide for a single spell.
SlashCmdList.FOREVERTIMERS("hide Pain")
assert(ns.DB().black[589] == "Shadow Word: Pain", "hide works after demo")
SlashCmdList.FOREVERTIMERS("list")
assert(said[#said]:find("Shadow Word: Pain (589)", 1, true),
  "/ft list shows hidden spells with their IDs")
SlashCmdList.FOREVERTIMERS("unhide nope")
assert(ns.DB().black[589], "an unmatched /ft unhide keeps the entry")
SlashCmdList.FOREVERTIMERS("unhide pain")
assert(ns.DB().black[589] == nil, "/ft unhide removes one entry, case-insensitive")
SlashCmdList.FOREVERTIMERS("list")
assert(said[#said]:find("empty", 1, true), "/ft list reports an empty blacklist")

-- /ft unlock and /ft status.
SlashCmdList.FOREVERTIMERS("unlock")
assert(ns.DB().lock == false, "/ft unlock unlocks")
SlashCmdList.FOREVERTIMERS("status")
assert(said[#said]:find("unlocked", 1, true) and said[#said]:find("scale", 1, true),
  "/ft status prints the current settings")
SlashCmdList.FOREVERTIMERS("lock")
assert(ns.DB().lock == true, "/ft lock re-locks")
-- The welcome hint never repeats, not even across class-switch reloads.
local hints = 0
for _, s in ipairs(said) do
  if s:find("Welcome", 1, true) then hints = hints + 1 end
end
assert(hints == 1, "first-run hint shown exactly once")

-- The buff block still ticks its own bars out: the synthetic cast bar and
-- Omen run out; Fortitude and the permanent Mark keep the block up.
now = 1364
table.remove(auras.player, 2)
buffsFrame.scripts.OnUpdate()
ns.test.fire("UNIT_AURA", "player")
assert(shownBars(blocks.player) == 2, "permanent Mark and Fortitude survive")
assert(blocks.player.bars["cast:2"] == nil and blocks.player.bars["player:12"] == nil,
  "expired synth and Omen left the bars map")

local db,fire=ns.DB(),ns.test.fire
auras.target={}
fire("UNIT_SPELLCAST_SENT","player","Mob","ordinary",123456)
assert(not ns.test.pending.ordinary)
fire("UNIT_SPELLCAST_SENT","player","Mob","failed",589)
assert(ns.test.pending.failed)
fire("UNIT_SPELLCAST_INTERRUPTED","player","failed",589)
assert(not ns.test.pending.failed)
unitNames.mouseover="Mob"
fire("UNIT_SPELLCAST_SENT","player","Mob","ambiguous",589)
fire("UNIT_SPELLCAST_SUCCEEDED","player","ambiguous",589)
assert(not next(ns.test.targets),"no fabricated identity on ambiguous name-only cast")
unitNames.mouseover="Mob2"
fire("UNIT_SPELLCAST_SENT","player","Mob","original",589)
unitGUIDs.target="other"
fire("UNIT_SPELLCAST_SUCCEEDED","player","original",589)
assert(ns.test.targets["guid-target"] and not ns.test.targets.other,"send-time identity survives retarget")
unitGUIDs.target="guid-target"
db.debuffs=false
ns.test.render()
now=now+40
eventFrame.scripts.OnUpdate()
assert(not next(ns.test.targets),"hidden timers expire")
db.debuffs=true
db.watch[589]=true
ns.test.VerifyAll()
assert(blocks.target.pool[1].aura.missing,"verified absence")
C_Secrets={ShouldAurasBeSecret=function() return true end}
fire("PLAYER_REGEN_DISABLED")
assert(not debuffsFrame.visible,"unknown is not missing")
C_Secrets=nil
db.extras=true
auras.target[1]={spellId=123456,name="Proc",duration=12,applications=4,
  expirationTime=now+12,isHarmful=true,byPlayer=true}
ns.test.VerifyAll()
assert(blocks.target.pool[1].stack.text=="4","read-only proc stacks")
db.colors[589]="aabbcc"
local exported=ns.profile.export()
db.colors={}
assert(ns.profile.import(exported) and db.colors[589]=="aabbcc","profile round trip")
assert(not ns.profile.import(exported..";width=999") and db.colors[589]=="aabbcc","atomic validation")
SlashCmdList.FOREVERTIMERS("config")
local function click(title)
  for _,fr in ipairs(frames) do
    if fr.text==title and fr.scripts.OnClick then fr.scripts.OnClick(fr) return fr end
  end
  error("missing button "..title)
end
local function clickContaining(text)
  for _,fr in ipairs(frames) do
    if fr.text and fr.text:find(text,1,true) and fr.scripts.OnClick then
      fr.scripts.OnClick(fr)
      return fr
    end
  end
  error("missing button containing "..text)
end
local trackingTab = click("Tracking")
local minimapButton = ns.test.minimap()
assert(minimapButton and minimapButton.visible, "minimap button shows by default")
clickContaining("Minimap button")
assert(not db.minimap and not minimapButton.visible, "config disables minimap button")
clickContaining("Minimap button")
assert(db.minimap and minimapButton.visible, "config re-enables minimap button")
local oldConfig = ns.config
local configCalls = 0
ns.config = function() configCalls = configCalls + 1 end
minimapButton.scripts.OnClick(minimapButton)
ns.config = oldConfig
assert(configCalls == 1, "minimap click opens settings")
local appearanceTab = click("Appearance")
assert(appearanceTab.active and not trackingTab.active, "selected settings tab is highlighted")
click("Theme    /    Forever")
assert(db.theme=="Classic")
click("Live preview")
assert(db.demo)
fire("PLAYER_REGEN_DISABLED")
assert(not db.demo)
SlashCmdList.FOREVERTIMERS("config")
click("Profiles")
click("Class preset")
assert(db.watch[589])
click("Export")
click("Import")
click("Close")
db.demo=true
UnitClass=function() return "Hunter","HUNTER" end
fire("ADDON_LOADED","ForeverTimers")
assert(not db.demo)
fire("UNIT_SPELLCAST_SUCCEEDED","player","s1",1978)
fire("UNIT_SPELLCAST_SUCCEEDED","player","s2",3034)
local dots=ns.test.targets["guid-target"].dots
assert(not dots[1978] and dots[3034],"sting replacement")
db.compact=true
db.sources=true
db.sound=true
local alerts=0
PlaySound=function() alerts=alerts+1 end
fire("UNIT_SPELLCAST_SENT","player","Mob2","compact",1978)
fire("UNIT_SPELLCAST_SUCCEEDED","player","compact",1978)
local secondary=blocks.target.bars["dot:guid-mouseover:1978"]
assert(secondary.compact and secondary.label.text:find("~"),"compact estimates")
now=now+6
debuffsFrame.scripts.OnUpdate()
debuffsFrame.scripts.OnUpdate()
assert(alerts==1 and blocks.target.pool[1].stage==2,"final tick and single sound")
db.hots=true
hostile.target=false
auras.target[1]={spellId=123,name="Renew",duration=12,expirationTime=now+12,byPlayer=true}
fire("PLAYER_TARGET_CHANGED")
assert(ns.test.targets["guid-target"].dots[123],"readable friendly timer")
for _,class in ipairs({"PALADIN","PRIEST","SHAMAN","HUNTER","DRUID","WARRIOR","MAGE","ROGUE","WARLOCK"}) do
  local def=assert(ForeverTimers_GetClassSpells(class))
  local ids={}
  for base,info in pairs(def.spells) do
    assert(info.duration>0)
    for _,rank in ipairs(info.ranks or {base}) do
      assert(not ids[rank],"duplicate rank in "..class)
      ids[rank]=true
    end
  end
end
-- Legacy account settings are deep-copied into character-local settings.
local account = {
  colors = { [589] = "aabbcc" },
  watch = { [589] = true },
  warnings = { [589] = 4 },
  caps = { [589] = 2 },
  black = { [589] = "Shadow Word: Pain" },
  pos = {
    player = { point = "CENTER", relPoint = "CENTER", x = 1, y = 2 },
    target = { point = "CENTER", relPoint = "CENTER", x = 3, y = 4 },
  },
  learned = { [589] = { name = "Shadow Word: Pain", duration = 18 } },
  demo = true,
}
ForeverTimersDB = account
ForeverTimersCharacter = nil
fire("ADDON_LOADED", "ForeverTimers")
local migrated = ns.DB()
for _, key in ipairs({ "colors", "watch", "warnings", "caps", "black" }) do
  assert(migrated[key] ~= account[key], key .. " migration copies table")
end
assert(migrated.pos ~= account.pos and migrated.pos.player ~= account.pos.player,
  "migration copies nested positions")
migrated.colors[589] = "ffffff"
migrated.watch[589] = nil
migrated.pos.player.x = 99
assert(account.colors[589] == "aabbcc", "character color edit does not leak")
assert(account.watch[589] == true, "character watch edit does not leak")
assert(account.pos.player.x == 1, "character position edit does not leak")
assert(migrated.learned ~= account.learned, "learned durations are character-local")
assert(not migrated.demo, "demo is not migrated")

print = realPrint
print("class tables, multi-target DoTs, lockdown casts, verification, channels, blacklist, slash OK")
