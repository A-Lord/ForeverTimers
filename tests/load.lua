-- Loads ForeverTimers.lua against fake frames and a fake C_UnitAuras, then
-- drives the whole path: events in, scans out, both blocks sorted, timers
-- ticked, own-cast timing under the lockdown, blacklist and slash commands.
-- Everything runs on a controllable clock.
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
local fakeTarget = true
UnitExists = function(u) return u == "player" or (fakeTarget and u == "target") end

-- The event frame is created first, then the CAN_REGISTER_CLICKS probe; then
-- the buff block (frame + drag pad) and the debuff block (frame + drag pad).
local eventFrame, buffsFrame, buffsDrag, debuffsFrame, debuffsDrag

local said, realPrint = {}, print
print = function(...) said[#said + 1] = table.concat({ ... }, " ") end

assert(loadfile("ForeverTimers.lua"))("ForeverTimers", {})
local ns = _G.ForeverTimers
eventFrame, buffsFrame, buffsDrag, debuffsFrame, debuffsDrag =
  frames[1], frames[3], frames[4], frames[5], frames[6]
assert(eventFrame and buffsDrag and debuffsDrag
  and buffsDrag.scripts.OnDragStart and debuffsDrag.scripts.OnDragStart,
  "frames created in toc order")
local blocks = ns.test.blocks

-- Fake auras. Player carries a long buff and a permanent buff; the target
-- carries a short bleed. auraInstanceID is the field the live client sends;
-- one legacy instanceID spell covers the fallback. IDs are unique and stable
-- per application.
local auras = {
  player = {
    { name = "Mark of the Wild", spellId = 1, icon = "i1", duration = 0, expirationTime = 0,
      instanceID = 11, isHarmful = false },
    { name = "Omen of Clarity", spellId = 2, icon = "i2", duration = 900, expirationTime = 1300,
      auraInstanceID = 12, isHarmful = false },
  },
  target = {
    { name = "Rip", spellId = 3, icon = "i3", duration = 12, expirationTime = 409,
      auraInstanceID = 13, isHarmful = true },
  },
}
C_UnitAuras = {
  GetAuraDataByIndex = function(unit, i, filter)
    local list = auras[unit]
    local a = list and list[i]
    if not a then return nil end
    if filter == "HELPFUL" and a.isHarmful then return nil end
    if filter == "HARMFUL" and not a.isHarmful then return nil end
    return a
  end,
}

-- Login: DB defaults appear, both groups scan, each block renders its own.
ns.test.fire("ADDON_LOADED", "ForeverTimers")
assert(ns.DB() and ns.DB().maxBars == 10, "defaults applied")
ns.test.fire("PLAYER_ENTERING_WORLD")
assert(buffsFrame.visible and debuffsFrame.visible, "both blocks show with auras")

local function shownBars()
  local n = 0
  for _, block in pairs(blocks) do
    for _, bar in ipairs(block.pool) do
      if bar.visible then n = n + 1 end
    end
  end
  return n
end
assert(shownBars() == 3, "three bars shown, got " .. shownBars())

-- Blocks do not mix: the player's auras stay in the buff block, Rip in the
-- debuff block, each sorted on its own.
local bp, dp = blocks.player.pool, blocks.target.pool
assert(bp[1].aura.spellId == 2 and bp[2].aura.spellId == 1,
  "buff block sorted timed before permanent")
assert(dp[1].aura.spellId == 3, "debuff block carries the target's bleed")
assert(blocks.player.bars["player:12"] == bp[1], "bars map keyed by group and instance")
assert(blocks.target.bars["target:13"] == dp[1], "bars map keyed by group and instance")
assert(dp[1].time.text == "9.0", "time text at t=400 for exp 409, got " .. tostring(dp[1].time.text))

-- Tick: the fill shrinks, then the expired bar drops and a re-render follows.
now = 408.5
debuffsFrame.scripts.OnUpdate()
assert(dp[1].time.text == "0.5", "tick updates remaining, got " .. tostring(dp[1].time.text))
assert(dp[1].bar.value < 0.1, "fill nearly empty")
now = 409.5
debuffsFrame.scripts.OnUpdate()
assert(not debuffsFrame.visible, "debuff block hides with nothing left")
assert(shownBars() == 2, "two bars after expiry")

-- Target dies and every aura falls off: the debuff block stays hidden while
-- the buff block keeps the player's two. The target group is gone.
for i = 1, #auras.target do auras.target[i] = nil end
fakeTarget = false
ns.test.fire("UNIT_AURA", "target")
assert(shownBars() == 2, "only player bars left, got " .. shownBars())
assert(not debuffsFrame.visible, "debuff block hidden without a target")
assert(not ns.test.seen.target["target:13"], "dropped aura left the seen set")

-- Omen runs out and falls off the unit: the last timed bar goes, the
-- OnUpdate unhooks itself, and the buff block stays up for the permanent Mark.
now = 1301
table.remove(auras.player, 2)
buffsFrame.scripts.OnUpdate()
ns.test.fire("UNIT_AURA", "player")
assert(shownBars() == 1 and blocks.player.pool[1].aura.spellId == 1, "permanent buff survives")
assert(not buffsFrame:GetScript("OnUpdate"), "OnUpdate cleared with nothing timed left")

-- The in-combat aura lockdown: while secrets are active the scan keeps the
-- last known set; the moment they lift, the next event updates.
C_Secrets = { ShouldAurasBeSecret = function() return true end }
auras.target[1] = { name = "Faerie Fire", spellId = 4, icon = "i4", duration = 40,
  expirationTime = now + 40, auraInstanceID = 15, isHarmful = true }
ns.test.fire("UNIT_AURA", "target")
assert(not ns.test.seen.target["target:15"], "locked-down scan keeps the old set")
C_Secrets.ShouldAurasBeSecret = function() return false end
now = 1301.2
fakeTarget = true
ns.test.fire("UNIT_AURA", "target")
debuffsFrame.scripts.OnUpdate()
assert(ns.test.seen.target["target:15"], "scan resumes when the lockdown lifts")
assert(debuffsFrame.visible, "debuff block back with a target")

-- Own casts: the sanctioned combat workaround. Durations are learned from
-- real reads; UNIT_SPELLCAST_SUCCEEDED starts a synthetic bar even under the
-- lockdown, and it retires any stale real bar for the same spell.
assert(ns.DB().learned[3] and ns.DB().learned[3].duration == 12,
  "cast durations learned from scans")
C_Secrets = { ShouldAurasBeSecret = function() return true end }
now = 1313.5
ns.test.fire("UNIT_SPELLCAST_SUCCEEDED", "player", "guid", 3)
assert(blocks.target.bars["cast:3"], "own cast shows a synthetic bar in combat")
assert(dp[1].aura.spellId == 3 and dp[1].time.text == "12.0",
  "synthetic bar timed from the learned duration")
C_Secrets.ShouldAurasBeSecret = function() return false end
auras.target[2] = { name = "Rip", spellId = 3, icon = "i3", duration = 12,
  expirationTime = now + 12, auraInstanceID = 14, isHarmful = true }
now = 1313.6
ns.test.fire("UNIT_AURA", "target")
debuffsFrame.scripts.OnUpdate()
assert(ns.test.seen.target["target:14"], "real aura back after the lockdown")
assert(not blocks.target.bars["cast:3"], "synthetic bar yielded to the real one")
C_Secrets = nil

-- Blacklist through a right-click, locked or not.
assert(dp[1].aura.spellId == 3, "new Rip rendered first")
dp[1].scripts.OnMouseUp(dp[1], "LeftButton")
assert(not ns.DB().black[3], "left click does not blacklist")
dp[1].scripts.OnMouseUp(dp[1], "RightButton")
assert(ns.DB().black[3] == "Rip", "right click blacklists")
assert(said[#said]:find("Rip", 1, true), "blacklist reported")
ns.test.fire("UNIT_AURA", "target")
assert(not ns.test.seen.target["target:14"], "blacklisted aura left the seen set")
ns.DB().black = {}
ns.test.scanAll()
assert(ns.test.seen.target["target:14"], "clearing the blacklist brings it back")

-- A unit the client cannot read right now (loading screen) keeps the old set.
C_UnitAuras.GetAuraDataByIndex = function() error("not available") end
ns.test.scan("target")
assert(ns.test.seen.target["target:14"], "failed scan keeps the previous set")

-- Back to a working client for the command tests.
C_UnitAuras.GetAuraDataByIndex = function(unit, i, filter)
  local list = auras[unit]
  local a = list and list[i]
  if not a then return nil end
  if filter == "HELPFUL" and a.isHarmful then return nil end
  if filter == "HARMFUL" and not a.isHarmful then return nil end
  return a
end

-- /ft off hides everything, /ft on brings it back, settings parse.
SlashCmdList.FOREVERTIMERS("off")
assert(not buffsFrame.visible and not debuffsFrame.visible, "/ft off hides both blocks")
SlashCmdList.FOREVERTIMERS("on")
SlashCmdList.FOREVERTIMERS("maxbars 1")
assert(shownBars() == 2, "maxbars cuts each block's sorted list")
SlashCmdList.FOREVERTIMERS("maxbars 10")
SlashCmdList.FOREVERTIMERS("hide Rip")
assert(ns.DB().black[3] == "Rip", "/ft hide blacklists by name")
assert(said[#said]:find("Rip", 1, true), "hide reported")
assert(shownBars() == 2, "hidden spell left the list")
ns.DB().black = {}
ns.test.scanAll()
SlashCmdList.FOREVERTIMERS("hide Nope")
assert(not ns.DB().black[1] and not ns.DB().black[3], "hide with no match changes nothing")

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

print = realPrint
print("blocks, scan, sort, tick, lockdown, own casts, blacklist, drag, slash OK")
