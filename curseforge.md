# ForeverTimers

Lightweight timer bars for WoW Forever (1.60.1): **your buffs, and your DoTs
on every enemy you cast them on** — DoTimer-style. Zero config, near-zero
cost: one OnUpdate per block, and it only runs while a timed bar is on screen.

## Your DoTs on every enemy at once

Every enemy you cast a DoT on gets its own name line and bar group in the
debuff block, tracked simultaneously — swap targets freely, every timer keeps
running. Bars carry tick marks at each damage tick.

The client hides enemy debuffs from addons during combat, so instead of
reading auras, ForeverTimers starts an **exact timer the moment your cast
lands**, using a per-class spell table. That means:

- timers are correct from the first cast, even mid-combat;
- a recast resets the timer instead of hiding behind a stale one;
- channels (Drain Life, Mind Flay, Starshards, …) are timed from the channel
  window itself — pushback included;
- Rupture follows your combo points.

**All classes are covered, with rank IDs checked against the Forever
databases.** Forever mixes Classic, TBC and custom spell IDs per spell, so a
Classic-only list would silently miss most higher ranks. Moonfire rank 1 is
9 s, Rend scales 9→12→15→18→21 s by rank, Pyroblast / Fireball /
Frostfire Bolt burns, Black Arrow, Holy Fire, Lacerate, Pounce and damaging
Entangling Roots are all tracked. When a real aura read is possible (out of
combat), its duration overrides the table — talent-modified values win.

Not tracked: traps, ground AoEs (Rain of Fire, Consecration, Flamestrike,
Blizzard) and weapon procs (Deadly Poison, Ignite) — those never land on the
cast target, so there is nothing to time.

## Your buffs

Your own buffs as bars, soonest expiry first, with icon, name and countdown
(`9.0` under a minute, `1:23` above). Own casts show up **instantly, even in
combat** — durations are learned from real reads and timed from the cast
event, the same trick the built-in Cooldown Manager uses. Permanent auras
(Mark of the Wild, auras) show as full bars with no countdown.

## Commands

| Command | Effect |
| --- | --- |
| `/ft` | list commands |
| `/ft on` / `/ft off` | master switch |
| `/ft buffs` | toggle your buffs |
| `/ft debuffs` | toggle the DoT tracker |
| `/ft lock` | locked = bars ignore the mouse; unlocked = drag the yellow pad |
| `/ft hide <name>` | hide every visible spell matching that name |
| `/ft scale 0.5-3` | UI scale of the blocks |
| `/ft width 200` / `/ft height 15` | bar row size |
| `/ft maxbars 10` | most urgent auras first, the rest are cut |
| `/ft showall` | clear the hide-list |
| `/ft reset` | positions back to center |

Right-click a bar to hide that spell forever (`/ft showall` brings it back).

## Install

Copy the `ForeverTimers` folder into `Interface\AddOns\`. Works on WoW Forever
(1.60.1) and Camelot; it does not load on Classic Era or Modern.

## Notes on the Forever client

- While the in-combat aura lockdown (`C_Secrets`) is active, reading a secret
  aura throws — including your own buffs. Scans stop cleanly during combat
  and the last known set keeps ticking; own casts are timed from the cast
  event instead.
- If your position, scale and hide-list reset after a full game restart, that
  is the SavedVariables client bug, not the addon.
