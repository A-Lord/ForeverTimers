# ForeverTimers (WoW Forever) v0.1.6-alpha

Lightweight timer bars for your buffs and your target's debuffs. Zero config,
near-zero cost: one frame, one bar pool, and an OnUpdate that runs only while a
timed bar is on screen.

## What it does

- **Your buffs** as bars, soonest expiry first, with icon, name and a countdown
  (`9.0` under a minute, `1:23` above).
- **Your target's debuffs** in the same list, red by default, colored by
  dispel type when the game provides one (Curse purple, Poison green, Disease
  brown, Magic blue).
- **Permanent buffs** (Mark of the Wild, auras) show as full bars at the end of
  the list with no countdown.
- **No spell tables to maintain.** Every aura is tracked; right-click a bar to
  hide that spell forever (`/ft showall` brings them all back).
- Bars are keyed by aura instanceID, so a refreshed or re-applied spell is
  never a stale timer.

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
- `UNIT_AURA` bursts are collapsed by a 0.05s debounce with a generation
  counter, so a stale queued callback can never double-scan.
- A scan that fails (loading screen, instance transition) keeps the previous
  aura set and the next event retries; nothing can error into a broken frame.

## Development

```
lua5.1 tests/load.lua     # regression suite, runs the addon against fakes
```

The suite drives the real event handler, scan, sort, render and tick end to
end: login, expiry, target changes, right-click blacklisting and every slash
command. CI (GitHub Actions) runs the same suite plus a syntax pass on every
push.
