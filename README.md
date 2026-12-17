# ForeverTimers (WoW Forever) v0.4.0-alpha

Lightweight timer bars for your buffs and your DoTs on every enemy you cast
them on — DoTimer-style. Zero config, near-zero cost: one frame per block, one
bar pool, and an OnUpdate that runs only while a timed bar is on screen.

## What it does

- **Your buffs** as bars, soonest expiry first, with icon, name and a countdown
  (`9.0` under a minute, `1:23` above), colored by dispel type when the game
  provides one.
- **Your DoTs on every enemy at once**, DoTimer-style: each enemy you cast a
  DoT on gets a name line and its own bar group in the debuff block, tracked
  simultaneously (GUID keys, nameplate fallback inside instances). Bars carry
  tick marks at each damage tick.
- **DoTs are timed from your casts, not from aura reads.** The client hides
  enemy debuffs from addons during combat; ForeverTimers instead starts an
  exact timer at `UNIT_SPELLCAST_SUCCEEDED` using a per-class duration table
  (`ClassSpells.lua`), the same design as DoTimer Forever. A recast resets the
  timer; channels (Drain Life, Mind Flay, …) are timed from the channel
  window itself, pushback included; Rupture follows your combo points.
- **All classes' cast-target DoTs, with verified rank IDs.** Rank spell IDs,
  per-rank durations and tick counts were checked against the Forever
  databases (wow4ever.quest, cross-checked with Wowhead Forever) — Forever
  mixes Classic, TBC and custom IDs per spell, so a Classic-only list would
  silently miss most higher ranks. Traps, ground AoEs and weapon procs
  (Deadly Poison, Ignite) have no cast to time and are not tracked.
- **Out-of-combat verification:** when debuff reads work (out of combat), each
  tracked enemy's real auras are checked — DoTs a reset mob lost are dropped,
  missed casts are added, and talent-modified durations are learned.
- **Your own buffs cast in combat** show instantly, timed from durations
  learned out of combat — the same trick the built-in Cooldown Manager uses.
- **Permanent buffs** (Mark of the Wild, auras) show as full bars at the end of
  the list with no countdown.
- Right-click a bar to hide that spell forever (`/ft showall` brings them all
  back).

## Install

Copy the `ForeverTimers` folder into `Interface\AddOns\`. Works on WoW Forever
(1.60.1) and Camelot; it does not load on Classic Era or Modern.

## Commands

| Command | Effect |
| --- | --- |
| `/ft` | list commands |
| `/ft on` / `/ft off` | master switch |
| `/ft buffs` | toggle your buffs |
| `/ft debuffs` | toggle target debuffs |
| `/ft lock` | locked = bars ignore the mouse; unlocked = drag the yellow pad to move |
| `/ft hide <name>` | hide every visible spell matching that name (right-click a bar on clients that support it) |
| `/ft scale 0.5-3` | UI scale of the block |
| `/ft width 200` | bar row width |
| `/ft height 15` | bar row height |
| `/ft maxbars 10` | most urgent auras first, the rest are cut |
| `/ft showall` | clear the right-click blacklist |
| `/ft reset` | position back to center |

## Design notes

- The single OnUpdate is attached only while at least one timed bar is
  visible; an all-permanent or empty list has no per-frame cost at all.
- `UNIT_AURA` bursts are collapsed by a 0.05s `GetTime` cooldown with a
  deferred catch-up in the tick; the update path never depends on `C_Timer`,
  which some clients do not run in combat.
- A scan that fails (loading screen, instance transition) keeps the previous
  aura set and the next event retries; nothing can error into a broken frame.

## WoW Forever client notes

Measured quirks of the 1.60.1 client this addon is built against:

- **In-combat aura lockdown.** While `C_Secrets.ShouldAurasBeSecret()` is
  true, reading a secret aura throws — including your own buffs. The scan
  keeps the last known set during combat, so bars keep ticking from expiry
  times learned before the fight. Your own casts are timed from the cast
  event plus learned durations, so they appear instantly; everything else
  (procs, other players' buffs) appears when the lockdown lifts.
- **SavedVariables may never load** (Blizzard bug reported on the beta).
  If your position, scale and blacklist reset after a full game restart,
  that is the client, not the addon.
- Registering an unknown event throws, so event lists must be verified
  against this client, not against Classic-era documentation.
- Frame input differs from retail (no `RegisterForClicks` on frames), which
  is why dragging runs through a full-size overlay while unlocked.

## Development

```
lua5.1 tests/load.lua     # regression suite, runs the addon against fakes
```

The suite drives the real event handler, scan, sort, render and tick end to
end: login, expiry, target changes, right-click blacklisting and every slash
command. CI (GitHub Actions) runs the same suite plus a syntax pass on every
push.
