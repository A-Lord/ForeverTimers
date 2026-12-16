# Changelog

## 0.3.0-alpha

- **Two independent blocks instead of one:** your buffs in one, your dots and
  other debuffs on the target in the other. Each block moves, saves its own
  position, and hides on its own — park the debuff row next to your target
  frame and the buff block wherever you like.
- `/ft maxbars` now caps each block's list; `/ft reset` clears both positions;
  old single-block positions carry over to the buff block.

## 0.2.0-alpha

- **Own casts now show in combat.** Each timed spell's duration is learned
  from real aura reads; `UNIT_SPELLCAST_SUCCEEDED` then starts a bar at cast
  time, even under the in-combat aura lockdown — the same approach the
  built-in Cooldown Manager uses. A recast resets the timer instead of
  hiding behind a stale bar, and the synthetic bar yields to the real aura
  as soon as a scan can read it.
- Procs and other players' buffs still cannot appear mid-combat: the client
  forbids reading them, for every addon.

## 0.1.7-alpha

- Combat behavior now matches the client's actual rules: while the in-combat
  aura lockdown (`C_Secrets`) is active, scans stop cleanly and the last
  known set keeps ticking, instead of every scan failing silently through
  the pcall path. Bars resume updating the moment the lockdown lifts.
- README documents the measured Forever client quirks that shaped the design.

## 0.1.6-alpha

- Fixed combat updates: this client does not reliably run queued C_Timer
  callbacks in combat, and every aura update went through one. The debounce
  is now a GetTime cooldown applied on the event itself, with any deferred
  scan caught up in the existing OnUpdate tick. No timers in the hot path.

## 0.1.5-alpha

- Dragging now works anywhere on the block, not only in the gaps between
  bars: an invisible overlay frame takes the drag while unlocked, because
  this client swallows mouse events over child bars.

## 0.1.4-alpha

- Fixed dragging for real: the frame was never marked `SetMovable`, so
  `StartMoving` errored with "Frame is not movable". Unlock with `/ft lock`
  and drag the yellow pad.

## 0.1.3-alpha

- Fixed dragging: on clients without `RegisterForClicks` the bars themselves
  took the mouse while unlocked, so the container never saw the drag. Bars no
  longer take the mouse on those clients; `/ft lock` then `/ft` drag always
  works.
- Right-click blacklisting is replaced by `/ft hide <name>` on clients without
  `RegisterForClicks`.
- Dark shadow under the spell name and time text, so white text stays readable
  over a bright fill.
- A thin separator line between your buffs and your target's debuffs.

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
