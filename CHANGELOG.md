# Changelog

## 0.1.0-alpha

First release.

- Timer bars for your buffs and your target's debuffs, soonest expiry first,
  permanent buffs last with no countdown.
- Dispel-type coloring on debuffs (Curse, Poison, Disease, Magic).
- Right-click any bar to hide that spell; `/ft showall` restores everything.
- `/ft` configures on/off, buffs/debuffs, lock, scale, width, height and
  maxbars. Position, scale and the blacklist persist between sessions.
- Single OnUpdate that only runs while a timed bar is on screen.
