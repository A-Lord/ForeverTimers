# ForeverTimers

[![Buy me a mana potion](https://img.shields.io/badge/Support-Buy_me_a_mana_potion-2f7fd6?style=for-the-badge&logo=buymeacoffee&logoColor=white)](https://buymeacoffee.com/sildor) [![Leave feedback](https://img.shields.io/badge/Feedback-Comments-7fb93c?style=for-the-badge)](https://www.curseforge.com/wow/addons/forevertimers/comments) ![Built for WoW Forever](https://img.shields.io/badge/Built_for-WoW_Forever-c8a24a?style=for-the-badge)

**You spent the whole fight watching that Rip timer in your head. Now you're watching three of them.**

ForeverTimers shows your buffs and **your DoTs on every enemy you cast them on** as clean timer bars, sorted by what runs out first. Built for **WoW Forever**, with zero setup and almost zero cost.

_See the timers. Click nothing. Get back to pulling._

## What you get

*   **Your DoTs on every enemy at once.** DoTimer-style: every mob you cast a DoT on gets its own name line and bar group, tracked simultaneously. Dot the three adds, swap to the boss — every timer keeps running. Each bar carries tick marks where the damage lands.
*   **Timers that are right the moment the cast lands.** The Forever client hides enemy debuffs from addons mid-fight, so ForeverTimers doesn't read auras — it starts an exact timer the instant your spell connects, from a per-class spell table. First cast, mid-combat, no guessing. A recast resets the timer; a mob that dies or resets drops its DoTs; channels (Drain Life, Mind Flay, Starshards) are timed from the channel window itself, pushback included; Rupture follows your combo points.
*   **Every class is in the table.** Rank spell IDs and durations were checked against the Forever databases — Forever mixes Classic, TBC and custom IDs per spell, so a Classic-only list would silently miss most higher ranks. Rend scaling 9→12→15→18→21 s, Moonfire rank 1's odd 9 s, Lacerate, Black Arrow, Holy Fire, Frostfire Bolt burns — all captured. When a real aura read *is* possible (out of combat), the addon learns from it and the real value wins over the table.
*   **Your buffs, on bars.** Every aura on you becomes a bar with icon, name and countdown — `9.0` under a minute, `1:23` above. Own casts appear instantly even in combat. Permanent buffs like Mark of the Wild sit at the end as full bars, quietly.
*   **Sorted by what matters.** The aura that expires next is always the top bar. Nothing to configure, no spell lists to maintain.
*   **Reclaim your screen, one right-click.** See an aura you don't care about? Right-click its bar and it's gone forever. `/ft showall` brings everything back.
*   **Fit it anywhere.** Drag to move, and set scale, width, height and bar count with `/ft`. Everything persists between sessions.

## Getting started

1.  Install. It works immediately — bars appear the moment you cast something.
2.  `/ft lock` unlocks the frame so you can drag it where you want it.
3.  That's the whole setup. `/ft` lists every command if you ever want to tune.

## What it doesn't track

Traps, ground AoEs (Rain of Fire, Consecration, Flamestrike, Blizzard) and weapon procs (Deadly Poison, Ignite) never land on the cast target, so there is nothing to time — by design, not omission.

## About the cost

The one OnUpdate in the addon **only runs while a timed bar is on screen**. A permanent-buff-only list, an empty list, `/ft off` — zero per-frame cost. Aura updates are debounced and collapsed, so a debuff refreshed every GCD still costs almost nothing. If your frames-per-second is sacred, this addon agrees.

## Feedback

Found a bug or have an idea? Leave a comment with your addon version, your class and the spell that misbehaved — rank IDs come from the Forever databases, and a database can always lag a patch.

## Out of mana?

Enjoying ForeverTimers? Even druids need to refill sometimes.

[](https://buymeacoffee.com/sildor)
