-- Per-class DoT tables for the debuff tracker (DoTimer-style). Every class
-- whose spells put a damage-over-time debuff on the cast target is registered
-- here; the engine in ForeverTimers.lua only reads the tables of the player's
-- own class, matched by rank ID.
--
-- Data sources, checked 2026-11:
--  - Warlock and Priest: DoTimerForever's editions (measured on Forever by
--    Xunga), extended here with Holy Fire / Starshards and Corruption's
--    low-rank durations from the same sources.
--  - Every other class: wow4ever.quest spellbook pages (rank spell IDs,
--    levels and per-rank durations, parsed from the page data), cross-checked
--    against Wowhead Forever where possible. Lacerate and Frostfire Bolt use
--    custom Forever IDs — Classic IDs would never have matched.
--
-- Format: ForeverTimers_RegisterClass(CLASS_TOKEN, {
--   spells = { [baseID] = { duration = s, ticks = n, ranks = { ... },
--                            cp = { per-combo-point durations },
--                            rankDurations = { [rankID] = s } } },
--   channels = { [baseID] = true },  -- channeled: timed from CHANNEL_START
-- })
-- Only cast-target spells belong here: no traps, no ground AoEs (Rain of
-- Fire, Consecration, Flamestrike, Blizzard — the DoT cannot be attributed
-- to the cast target), no weapon procs (Deadly / Occult Poison, Ignite) and
-- no heal-over-time spells.
--
-- Not verified in game yet: whether Forever's ranks actually cast with these
-- IDs on the live server (the database could lag a patch). A real aura read
-- still overrides every duration, and /ft hide + the cast-print macro in the
-- README catch anything that never matches.

local CLASSES = {}

-- ------------------------------------------------------------------ WARLOCK --
CLASSES.WARLOCK = {
  spells = {
    [172]     = { duration = 18, ticks = 6, ranks = { 172, 6222, 6223, 7648, 11671, 11672, 25311 },
                  rankDurations = { [172] = 12, [6222] = 15 } },                                    -- Corruption (r1 12 s / r2 15 s)
    [980]     = { duration = 24, ticks = 12, ranks = { 980, 1014, 6217, 11711, 11712, 11713 } },    -- Bane of Agony
    [348]     = { duration = 15, ticks = 5, ranks = { 348, 707, 1094, 2941, 11665, 11667, 11668, 25309 } }, -- Immolate
    [18265]   = { duration = 30, ticks = 10, ranks = { 18265, 18879, 18880, 18881 } },              -- Siphon Life
    [1490]    = { duration = 300, ranks = { 1490, 440892, 1311676, 1311677, 1311680 } },            -- Curse of the Elements
    [702]     = { duration = 120, ranks = { 702, 1108, 6205, 7646, 11707, 11708 } },                -- Curse of Weakness
    [704]     = { duration = 120, ranks = { 704, 7658, 7659, 11717 } },                             -- Curse of Recklessness
    [1714]    = { duration = 30, ranks = { 1714, 11719 } },                                         -- Curse of Tongues
    [18223]   = { duration = 12, ranks = { 18223 } },                                               -- Curse of Exhaustion
    [689]     = { duration = 5, ranks = { 689, 699, 709, 7651, 11699, 11700 } },                    -- Drain Life
    [5138]    = { duration = 5, ranks = { 5138, 6226, 11703, 11704 } },                             -- Drain Mana
    [1120]    = { duration = 15, ranks = { 1120, 8288, 8289, 11675 } },                             -- Drain Soul
    [1316697] = { duration = 6, ticks = 6 },                                                        -- Wrack (Forever)
  },
  channels = { [689] = true, [5138] = true, [1120] = true, [1316697] = true },
}

-- ------------------------------------------------------------------- PRIEST --
CLASSES.PRIEST = {
  spells = {
    [589]    = { duration = 18, ticks = 6, ranks = { 589, 594, 970, 992, 2767, 10892, 10893, 10894 } }, -- Shadow Word: Pain
    [2944]   = { duration = 24, ticks = 8, ranks = { 2944, 19276, 19277, 19278, 19279, 19280 } },   -- Devouring Plague
    [402668] = { duration = 15, ticks = 5 },                                                        -- Vampiric Touch (rune)
    [425204] = { duration = 18, ticks = 6 },                                                        -- Void Plague (rune)
    [15407]  = { duration = 3, ticks = 3, ranks = { 15407, 17311, 17312, 17313, 17314, 18807 } },   -- Mind Flay
    [413259] = { duration = 6 },                                                                    -- Mind Sear (rune)
    [14914]  = { duration = 10, ranks = { 14914, 15262, 15263, 15264, 15265, 15266, 15267, 15261 } }, -- Holy Fire (burn)
    [10797]  = { duration = 6, ticks = 6, ranks = { 10797, 19296, 19299, 19302, 19303, 19304, 19305 } }, -- Starshards (racial channel)
    [9035]   = { duration = 120, ranks = { 9035, 19281, 19282, 19283, 19284, 19285 } },             -- Hex of Weakness
  },
  channels = { [15407] = true, [413259] = true, [10797] = true },
}

-- -------------------------------------------------------------------- DRUID --
CLASSES.DRUID = {
  spells = {
    [8921] = { duration = 12, ticks = 4, ranks = { 8921, 8924, 8925, 8926, 8927, 8928, 8929, 9833, 9834, 9835 },
               rankDurations = { [8921] = 9 } },                                                    -- Moonfire (r1 9 s)
    [5570] = { duration = 12, ticks = 4, ranks = { 5570, 24974, 24975, 24976, 24977, 27078 } },     -- Insect Swarm
    [1079] = { duration = 12, ticks = 6, ranks = { 1079, 9492, 9493, 9752, 9894, 9896 } },          -- Rip (6 ticks every 2 s)
    [1822] = { duration = 9, ticks = 3, ranks = { 1822, 1823, 1824, 9904 } },                       -- Rake
    [339]  = { duration = 27, ranks = { 339, 1062, 5195, 5196, 9852, 9853 },
               rankDurations = { [339] = 12, [1062] = 15, [5195] = 18, [5196] = 21, [9852] = 24, [9853] = 27 } }, -- Entangling Roots (damages on Forever)
    [1328617] = { duration = 15, ranks = { 1328617, 1328616, 414644, 1235826, 1235827 } },          -- Lacerate (Forever IDs)
    [9005] = { duration = 18, ranks = { 9005, 9823, 9827 } },                                       -- Pounce (bleed)
  },
}

-- ------------------------------------------------------------------- HUNTER --
CLASSES.HUNTER = {
  spells = {
    [1978]  = { duration = 15, ticks = 5, ranks = { 1978, 13549, 13550, 13551, 13552, 13553, 13554, 13555, 25295 } }, -- Serpent Sting
    [3674]  = { duration = 30, ranks = { 3674, 14296 } },                                           -- Black Arrow
    [3034]  = { duration = 8, ticks = 4, ranks = { 3034, 14279, 14280 } },                          -- Viper Sting (mana drain)
  },
}

-- ------------------------------------------------------------------- SHAMAN --
CLASSES.SHAMAN = {
  spells = {
    [8050] = { duration = 12, ticks = 4, ranks = { 8050, 8052, 8053, 10447, 10448, 29228 } },       -- Flame Shock
  },
}

-- -------------------------------------------------------------------- ROGUE --
CLASSES.ROGUE = {
  spells = {
    [1943] = { duration = 16, cp = { 8, 10, 12, 14, 16 }, ranks = { 1943, 8639, 8640, 11273, 11274, 11275 } }, -- Rupture
    [703]  = { duration = 18, ticks = 6, ranks = { 703, 8631, 8632, 8633, 11289, 11290 } },         -- Garrote
  },
}

-- ------------------------------------------------------------------ WARRIOR --
CLASSES.WARRIOR = {
  spells = {
    [772] = { duration = 21, ranks = { 772, 6546, 6547, 6548, 11572, 11573, 11574 },
              rankDurations = { [772] = 9, [6546] = 12, [6547] = 15, [6548] = 18,
                                [11572] = 21, [11573] = 21, [11574] = 21 } },                       -- Rend
  },
}

-- --------------------------------------------------------------------- MAGE --
CLASSES.MAGE = {
  spells = {
    [11366] = { duration = 12, ticks = 4, ranks = { 11366, 12505, 12522, 12523, 12524, 12525, 12526, 18809 } }, -- Pyroblast (burn)
    [133]   = { duration = 8, ranks = { 133, 143, 145, 3140, 8400, 8401, 8402, 10148, 10149, 10150, 10151, 25306 },
                rankDurations = { [133] = 4, [143] = 6, [145] = 6 } },                              -- Fireball (burn)
    [401502] = { duration = 9, ranks = { 401502, 1237312, 1237313 } },                              -- Frostfire Bolt (rune)
  },
}

-- Only mutually exclusive families share a slot. Bane of Agony is separate.
for _,id in ipairs({1490,702,704,1714,18223}) do CLASSES.WARLOCK.spells[id].family = "curse" end
for _,id in ipairs({1978,3034}) do CLASSES.HUNTER.spells[id].family = "sting" end

-- Judgement depends on the active Seal. Track readable effects by aura ID.
CLASSES.PALADIN = { spells = {} }

-- ---------------------------------------------------------------------------

-- Called by the engine at ADDON_LOADED with its private table, so this file
-- needs no knowledge of ForeverTimers' internals.
function ForeverTimers_GetClassSpells(token)
  return CLASSES[token]
end
