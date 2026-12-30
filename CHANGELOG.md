# Changelog

## 0.4.3-alpha

- **Icon-matched settings.** Navy, cyan and cream colors, custom buttons, and
  clear active-tab highlighting.
- **Minimap button.** Left-click opens settings; disable it from Tracking →
  Minimap button if you do not want the icon.
- **Reliability fixes.** `/ft off` pauses tracking and learning, both drag
  paths save positions, legacy settings migrate safely, and channel updates
  affect only the active target.
- **Expanded rank tables.** Added missing Drain Life, Drain Mana, Drain Soul,
  and Hex of Weakness ranks.

## 0.4.2-alpha

- Correct active timers on real reads, expire hidden effects, resolve casts at
  send time, clean up interrupted casts and adjust tick counts by duration.
- Select the shortest timers globally and show overflow, raid markers, duplicate
  names, stack counts and an optional compact layout.
- Add `/ft config` with themes, refresh warnings, spell overrides, class
  presets and character-specific settings with text import/export.
- Track additional player effects and friendly buffs on readable units.
  Missing checks pause when aura data is restricted. Preview ends on combat.

- **`/ft demo` — preview bars.** With nothing tracked both blocks hide, so a
  fresh install had nothing to see or drag. Demo mode pins fake bars in both
  blocks (timed, permanent, DoT groups with tick marks) so they can be
  positioned, scaled and sized before a pull. Scans and verification are
  gated while it is on, and the fake spell IDs can never reach the blacklist
  (right-clicks and `/ft hide` are ignored until it is off).
- **First-run hint.** A fresh install now prints a two-line welcome on first
  login — what the two blocks are, and that `/ft demo`, `/ft unlock` and `/ft`
  exist. Shown once, ever.
- **Blacklist management.** `/ft list` shows every hidden spell with its ID,
  and `/ft unhide <name>` brings one back (case-insensitive, same
  partial-name matching as `/ft hide`) instead of the all-or-nothing
  `/ft showall`.
- **Command polish.** `/ft unlock` exists alongside `/ft lock`, and
  `/ft status` prints every current setting in one line.
- **Reliability fixes.** `/ft off` now pauses tracking and learning, both drag
  paths save positions, legacy settings migrate without shared tables, and
  channel updates affect only the active target.

## 0.4.0-alpha

- **The debuff block is now a DoTimer-style DoT tracker.** Instead of reading
  every debuff on your current target (which the in-combat aura lockdown
  makes impossible), your DoTs are timed from your own casts plus a per-class
  spell table (`ClassSpells.lua`), so the timers are exact from the moment
  you cast — in combat, on every enemy at once.
- **Multi-target tracking:** every enemy you DoT gets its own name line and
  bar group in the debuff block, tracked simultaneously. Enemies are keyed by
  GUID, falling back to nameplate keys inside instances where the engine
  hides identity.
- **All classes' cast-target DoTs, with verified rank IDs.** Every table was
  checked against the Forever databases (wow4ever.quest spellbook data
  cross-checked with Wowhead Forever): rank spell IDs, per-rank durations and
  tick counts. Forever mixes Classic, TBC and custom IDs per spell — Lacerate
  (1328617…), Frostfire Bolt, Black Arrow and the higher Serpent Sting ranks
  would never have matched Classic lists. Also covered: Moonfire rank 1 is
  9 s, Rend scales 9→12→15→18→21 s by rank, Rupture follows combo points,
  channels (Drain Life, Mind Flay, Starshards, …) are timed from the channel
  window with pushback. Traps, ground AoEs (Rain of Fire, Consecration,
  Flamestrike, Blizzard) and weapon procs (Deadly / Occult Poison, Ignite)
  have no cast to attribute the DoT to and are not tracked.
- **Out-of-combat verification:** whenever debuff reads work, each tracked
  enemy's real `HARMFUL|PLAYER` auras are checked — DoTs a reset mob lost are
  dropped (also on death), missed casts are added, and talent-modified
  durations are learned, overriding the table.
- The debuff block shows only your own debuffs now, with DoTimer-style tick
  marks on the bars. Blacklisting is per base spell ID.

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
