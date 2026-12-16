# Changelog

## 0.1.2-alpha

- Fixed `ForeverTimers.lua:158: attempt to call a nil value` on first bar:
  this client's frames have no `RegisterForClicks`. Where it exists the bar
  takes right-clicks only; where it does not, bars take the mouse only while
  unlocked, so left clicks are never eaten in normal play.

## 0.1.1-alpha

- Fixed a load-time error on live Forever clients: the aura table names its id
  `auraInstanceID`, not `instanceID`. Both spellings are now accepted.

## 0.1.0-alpha

First release.

- Timer bars for your buffs and your target's debuffs, soonest expiry first,
  permanent buffs last with no countdown.
- Dispel-type coloring on debuffs (Curse, Poison, Disease, Magic).
- Right-click any bar to hide that spell; `/ft showall` restores everything.
- `/ft` configures on/off, buffs/debuffs, lock, scale, width, height and
  maxbars. Position, scale and the blacklist persist between sessions.
- Single OnUpdate that only runs while a timed bar is on screen.
