# ForeverTimers (WoW Forever) v0.4.3-alpha

Track buffs and multi-target effects with pooled bars. Type `/ft config` to
open settings. Use **Move anchors** to preview and drag both blocks. Closing
the panel exits preview and restores the previous lock after moving.

## Reading the bars

- The gold header marks your target. Duplicate names get numbers in tracking
  order. The shortest timers get slots first across all enemies. Pinning
  moves the selected target group to the top after that selection.
- Amber means the warning window has started. Red pulses during the estimated
  last tick (last second without tick data). A zero warning disables both.
  The default warning is 3 seconds plus readable cast time. This is a visual
  cue, not a guarantee of safe refresh timing. Channels follow their own window.
- Turn on source symbols for **+** verified, **\*** learned duration and **~**
  estimated. Cast success does not prove a hit. A readable aura corrects
  both the active timer and its stack count. A name-only cast with multiple
  matching destinations waits for a readable aura.
- Tick marks assume the base tick interval, adjusted for duration. Fractional
  counts are omitted. No tick schedule is inferred for spells without tick data.
- **Missing** requires a successful read on your current hostile target.
  Unreadable effects stay unknown. Optional missing rows follow timed bars.

## Settings

- **Tracking** controls warnings, sounds, compact secondary targets, and
  additional aura reads. Other player debuffs includes your timed effects
  like poisons, Ignite, Deep Wounds and Judgements when visible. It defaults
  on for Paladins. Friendly target buffs includes your timed helpful effects
  such as HoTs. These options require readable player-filtered auras.
- **Minimap button** opens the settings panel. Disable **Minimap button** in
  Tracking to hide the icon; it remains available while timers are off.
- **Appearance** cycles Forever, Classic, Minimal and Class themes. Buff
  dimensions inherit target dimensions until adjusted independently.
- **Spells** lets you select a spell or enter its ID, hide it, check for
  absence on enemies, or override color, warning seconds and gold stack count.
  Use six hexadecimal digits for color. Blank fields restore defaults.
- **Profiles** offers a class preset (Balance or Feral for Druids). It
  replaces missing checks and enables additional debuffs. Review the list
  for spells you know. Export/import shares display and spell preferences,
  excluding anchors, preview and learned durations. Reset restores defaults
  and positions while keeping learned durations.
- Settings migrate once per character from the old account settings.
  Each character learns durations afresh. Preview ends at combat or reload.

## Install

Copy the `ForeverTimers` folder into `Interface\AddOns\`. Works on WoW Forever
(1.60.1) and Camelot; it does not load on Classic Era or Modern.

## Commands

| Command | Effect |
| --- | --- |
| `/ft` | list commands |
| `/ft config` | open or close settings |
| `/ft on` / `/ft off` | master switch |
| `/ft status` | every current setting in one line |
| `/ft buffs` | toggle your buffs |
| `/ft debuffs` | toggle target debuffs |
| `/ft demo` | fake bars in both blocks, for positioning — `/ft demo` again goes back to real data |
| `/ft lock` / `/ft unlock` | locked = bars ignore the mouse; unlocked = drag the yellow pad to move |
| `/ft hide <name>` | hide every visible spell matching that name (right-click a bar on clients that support it) |
| `/ft unhide <name>` | bring one hidden spell back |
| `/ft list` | show the hidden-spell list |
| `/ft scale 0.5-3` | UI scale of the block |
| `/ft width 200` | bar row width |
| `/ft height 15` | bar row height |
| `/ft maxbars 10` | most urgent auras first, the rest are cut |
| `/ft showall` | clear the right-click blacklist |
| `/ft reset` | position back to center |

## First run

With nothing tracked both blocks hide, so a fresh install looks empty until
you have a buff or DoT. On first login the addon prints a short welcome; `/ft
demo` shows fake bars in both blocks at any time so you can drag, scale and
size them before a pull.

## Design notes

- Visible timed blocks animate per frame. A separate throttled task expires
  hidden effects and pending casts, then sleeps when no work remains.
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
