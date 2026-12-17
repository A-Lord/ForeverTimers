-- Per-class DoT tables for the debuff tracker (DoTimer-style). Every class
-- whose spells put a damage-over-time debuff on the cast target is registered
-- here; the engine in ForeverTimers.lua only reads the tables of the player's
-- own class, matched by rank ID.
--
-- Warlock and Priest values were measured / sourced on Forever itself (taken
-- from DoTimerForever's editions, Xunga's measurements 2026-10/11). The other
-- classes carry Classic 1.12 values and have NOT been checked against Forever:
-- Forever has custom IDs and quirks (e.g. Curse of the Elements uses custom
-- rank IDs). Any duration learned from a real aura read overrides the table,
-- so a wrong value self-corrects the first time the aura is readable.
--
-- Format: ForeverTimers_RegisterClass(CLASS_TOKEN, {
--   spells = { [baseID] = { duration = s, ticks = n, ranks = { ... },
--                            cp = { per-combo-point durations } } },
--   channels = { [baseID] = true },  -- channeled: timed from CHANNEL_START
-- })
-- Only cast-target spells belong here: no traps (ground target), no weapon
-- procs (Deadly Poison, Ignite, Deep Wounds) — they have no cast to time.

local CLASSES = {}

-- ------------------------------------------------------------------ WARLOCK --
-- Source: DoTimerForever_Warlock 0.9.6 (measured on Forever, 2026-10/11).
CLASSES.WARLOCK = {
  spells = {
    [172]     = { duration = 18, ticks = 6, ranks = { 172, 6222, 6223, 7648, 11671, 11672, 25311 } },          -- Corruption (r1 12 s / 4 ticks, r2 15 s / 5)
    [980]     = { duration = 24, ticks = 12, ranks = { 980, 1014, 6217, 11711, 11712, 11713 } },               -- Bane of Agony
    [348]     = { duration = 15, ticks = 5, ranks = { 348, 707, 1094, 2941, 11665, 11667, 11668, 25309 } },    -- Immolate
    [18265]   = { duration = 30, ticks = 10, ranks = { 18265, 18879, 18880, 18881 } },                         -- Siphon Life
    [1490]    = { duration = 300, ranks = { 1490, 440892, 1311676, 1311677, 1311680 } },                       -- Curse of the Elements
    [702]     = { duration = 120, ranks = { 702, 1108, 6205, 7646, 11707, 11708 } },                           -- Curse of Weakness
    [704]     = { duration = 120, ranks = { 704, 7658, 7659, 11717 } },                                        -- Curse of Recklessness
    [1714]    = { duration = 30, ranks = { 1714, 11719 } },                                                    -- Curse of Tongues
    [18223]   = { duration = 12, ranks = { 18223 } },                                                          -- Curse of Exhaustion
    [689]     = { duration = 5 },                                                                              -- Drain Life
    [5138]    = { duration = 5 },                                                                              -- Drain Mana
    [1120]    = { duration = 15 },                                                                             -- Drain Soul
    [1316697] = { duration = 6, ticks = 6 },                                                                   -- Wrack (Forever)
  },
  channels = { [689] = true, [5138] = true, [1120] = true, [1316697] = true },
}

-- ------------------------------------------------------------------- PRIEST --
-- Source: DoTimerForever_Priest 0.9.6 (Wowhead Forever, 2026-10-18).
CLASSES.PRIEST = {
  spells = {
    [589]    = { duration = 18, ticks = 6, ranks = { 589, 594, 970, 992, 2767, 10892, 10893, 10894 } },  -- Shadow Word: Pain
    [2944]   = { duration = 24, ticks = 8, ranks = { 2944, 19276, 19277, 19278, 19279, 19280 } },        -- Devouring Plague
    [402668] = { duration = 15, ticks = 5 },                                                             -- Vampiric Touch (rune)
    [425204] = { duration = 18, ticks = 6 },                                                             -- Void Plague (rune)
    [15407]  = { duration = 3, ticks = 3, ranks = { 15407, 17311, 17312, 17313, 17314, 18807 } },        -- Mind Flay
    [413259] = { duration = 6 },                                                                         -- Mind Sear (rune)
    [9035]   = { duration = 120 },                                                                       -- Hex of Weakness
  },
  channels = { [15407] = true, [413259] = true },
}

-- -------------------------------------------------------------------- DRUID --
-- Classic 1.12 values, unverified on Forever.
CLASSES.DRUID = {
  spells = {
    [8921] = { duration = 12, ticks = 4, ranks = { 8921, 8924, 8925, 8926, 8927, 8928, 8929, 9833, 9834, 9835 } }, -- Moonfire
    [5570] = { duration = 12, ticks = 4, ranks = { 5570, 24974, 24975, 24976, 27078 } },                           -- Insect Swarm
    [1079] = { duration = 12, ticks = 6, ranks = { 1079, 2853, 2854, 2855, 2856, 2857, 2858, 2859, 9849, 9850, 9851, 9894, 9895, 9896 } }, -- Rip (Forever: 6 ticks every 2 s)
    [1822] = { duration = 9, ticks = 3, ranks = { 1822, 1823, 1824, 1825, 1826, 1827, 1828, 1829, 9897, 9898 } },  -- Rake
  },
}

-- ------------------------------------------------------------------- HUNTER --
-- Classic 1.12 values, unverified on Forever. No traps: they are cast at the
-- ground, so the DoT cannot be attributed to the cast target.
CLASSES.HUNTER = {
  spells = {
    [1978] = { duration = 15, ticks = 5, ranks = { 1978, 7576, 7577, 7578, 7579, 7580, 7581, 7582, 7583, 7584 } }, -- Serpent Sting
  },
}

-- ------------------------------------------------------------------- SHAMAN --
-- Classic 1.12 values, unverified on Forever.
CLASSES.SHAMAN = {
  spells = {
    [8050] = { duration = 12, ticks = 4, ranks = { 8050, 8052, 8053, 10447, 10448 } }, -- Flame Shock
  },
}

-- -------------------------------------------------------------------- ROGUE --
-- Classic 1.12 values, unverified on Forever. Rupture's duration depends on
-- the combo points at cast time (8-16 s); Garrote only from stealth openers.
CLASSES.ROGUE = {
  spells = {
    [1943] = { duration = 16, cp = { 8, 10, 12, 14, 16 }, ranks = { 1943, 8639, 11100, 27199 } }, -- Rupture
    [703]  = { duration = 18, ticks = 6 },                                                        -- Garrote
  },
}

-- ------------------------------------------------------------------ WARRIOR --
-- Classic 1.12 values, unverified on Forever. Rend: 15 s on the early ranks,
-- 21 s on the later ones (the exact switch rank is corrected by real reads).
CLASSES.WARRIOR = {
  spells = {
    [772] = { duration = 21, ranks = { 772, 6547, 6552, 6553, 6554, 11574, 11575, 11576 },
              rankDurations = { [772] = 15, [6547] = 15, [6552] = 15 } }, -- Rend
  },
}

-- --------------------------------------------------------------------- MAGE --
-- Classic 1.12 values, unverified on Forever. Pyroblast's burn is timed from
-- the Pyroblast cast itself. Ignite is a crit proc: no cast, not tracked.
CLASSES.MAGE = {
  spells = {
    [11366] = { duration = 12, ticks = 4,
                ranks = { 11366, 12505, 12522, 12523, 12524, 12525, 12526 } }, -- Pyroblast (burn)
  },
}

-- Paladin and Death Knight have no cast-target DoT in this era; no entry.

-- --------------------------------------------------------------------------- 

-- Called by the engine at ADDON_LOADED with its private table, so this file
-- needs no knowledge of ForeverTimers' internals.
function ForeverTimers_GetClassSpells(token)
  return CLASSES[token]
end
