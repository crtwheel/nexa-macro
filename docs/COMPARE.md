# Nexa Macro 3.0.0 - the Macro of the Year case

This page gives the case for **Nexa Macro v3.0.0** as a Bee Swarm Simulator macro of the
year. It uses public facts only, checked on **2026-12-28**, with sources at the end. It does
not claim a live side-by-side benchmark, because none exists.

## 1. About "MOTY"

As of 2026-12-28, no public **Macro of the Year (MOTY)** award for Bee Swarm Simulator macros
could be verified. Searches of the web, GitHub, Reddit and YouTube found no rules page, voting
page, organizer announcement, nominee list or past winner list. "MOTY" may be an informal
Discord label, or not exist yet. Nexa Macro does not claim to have won it. If the community
runs a vote, the points below are the pitch.

## 2. What Nexa Macro 3.0.0 brings

- **Free and open source (GPL-3.0)**. Every feature is in the open repository; no paid tiers,
  no keys, no locked modes, no subscription.
- **Local and private AI**. NxAI runs on the CPU with small local models (rule/feature model,
  token brain, 592-weight tokenized sweep brain). No account, no cloud relay, no telemetry.
  The only network use is the optional wiki research (plain GET requests to
  `beeswarmsimulatorwiki.com`; `[research] auto=0` turns it off and the macro works offline).
- **Web-trained sweep brain (v3.0.0)**. The trainer builds its simulated fields from the
  researched wiki field table (21 usable fields, real tile dimensions, +-1.6 tile jitter).
  Shipped model: 1,553 simulated looks, test accuracy 99.0 %, hard holdout 98.3 %, self-play
  holdout 0 missed / 1 early of 120 legs, targets met. The hidden worker retrains the brain
  after each research refresh, so new or resized fields reach the training shapes without
  user action. This is simulated training on web field shapes, not real screenshots.
- **Fresh game knowledge**. Research v3 reads the wiki Updates page every 7 days and saves the
  latest game update (December 2026: **Beesmas 2026 soft launch, 2026-12-25**); the NxAI tab
  shows it. New buttons: **Research now**, **Train on web**, **AI check**.
- **Token-to-token priority (v2.2.0)**. Token checks every 0.5 s; a seen token starts a chain
  that walks to it and then straight to the next visible token (up to 6 tokens / 9 s), then
  the sweep continues. The reached spot is ignored for the next look so a fading token is not
  counted twice.
- **Active, safe field sweep**. 3-tile cruise look, relative edge sensor with second-capture
  confirmation, long-axis stripes, guarded side-steps, token interruptions that no longer end
  the sweep, nearby-spot calibration, short safe recovery and a safe stop instead of blind
  table walking. Two failed starts end the gather cycle, and AI Gather skips that field for
  10 minutes.
- **Background training with a holdout gate and versions**. Token, sweep and knowledge data
  stay on the PC; the hidden worker looks at Roblox screenshots without focus (PrintWindow),
  auto-labels feature rows, retrains, and only keeps models that pass the gate. **Train Now**
  and **Use best** work for both brains.
- **AI Gather**. Picks the best field for your hive (or your chosen Farm field), shows wiki
  facts for the pick (flowers, size, nectar), adapts the NxAI-Sweep whole-field plan, walks
  back to the hive with a full bag and restores your Gather slot 1 when AI Gather ends.
- **Full Natro Macro 1.1.2 base**: 3 gather field slots and patterns, Collect/Kill (incl.
  dispensers, bosses, mobs), Boost, Quests, Planters, Status with Discord, Misc tools,
  Nexa Vision (Windows OCR), Virtual Desktop mode, Setup Check.
- **Clean packaging**: bundled AutoHotkey v2 runtimes (no install), no forced auto-updates,
  `tools\build_release.ps1` builds `dist\NexaMacro-v3.0.0.zip` from tracked files with a
  SHA256 and checks the files a user needs.

## 3. Nexa Macro 3.0.0 vs Revolution Macro (public facts, 2026-12-28)

Revolution Macro's latest verified release is **v0.9d-hotfix6 (2026-12-27)**. Facts below
come from its public release page, site and docs; Nexa facts come from this repository.

| Area | Nexa Macro 3.0.0 | Revolution Macro 0.9d-hotfix6 |
| --- | --- | --- |
| Price | Free, all features | Free base; Pro tiers $5 / $10 / $25 per month (revolutionmacro.com/pro) |
| Source | GPL-3.0, AutoHotkey v2 | Closed source; release assets only |
| Platforms | Windows 10/11 | Windows, macOS, Linux; Revolution Mobile (Android) |
| Cloud / multi-account | None (local only) | Relays, groups, remote control, dashboard (Pro) |
| AI gathering | AI Gather: field scoring, chosen field, wiki facts, NxAI-Sweep plan, slot 1 restore | AI Gather with hive models (blue on Free; red, mixed, Ultra on Pro), AI Studio profiles |
| Field sweep | NxAI-Sweep: tokenized neural edge brain, 3-tile cruise, relative sensor, safe stop, no blind walking | AI Gather / fixed patterns, drift recovery |
| AI training | Local, transparent: generated data + wiki field shapes + auto-labelled rows; gate; versions; self-training; **Train on web** | AI models / AI Studio; training details are not public |
| Tokens | Token-to-token chain, 0.5 s checks, field leash, dud memory, Honey/Treat learned brain | Token priorities, AI token collection, Blue AI duped-token collection |
| Pathfinding | Natro field paths; reset before each gather cycle | AI Pathfinding, portals and cannons, server hop, Vic/Mondo hop |
| Planters | Natro planters and timers | Planter Studio timelines, nectar maintenance (Pro for loot schedules) |
| Quests | Natro quest helpers (Polar, Black, Robo Bear, etc.) | 5 repeatable givers on Free; mainline quests on Pro |
| Other | Collect/Kill, boosts, dispensers, bug runs? (Natro base: mobs/bosses, Memory Match), Discord status, OCR, virtual desktop | Dispensers, AI bug runs, Memory Match, Wind Shrine, spotlight search, RBC gather, groups, statistics |

(Game features change; check the current public pages before quoting. "Bug runs" and exact
quest lists depend on the Natro base version and settings; this table lists the main areas.)

## 4. What BSS macro users say matters in late 2026, and Nexa's answer

From community threads and issue trackers (links below):

| What users value or complain about | Nexa's answer |
| --- | --- |
| Reliability: reset loops, stuck between hives, pathing into walls, walking out of fields | NxAI-Sweep stops safely when edges are not visible, undoes calibration moves, skips a failing field for 10 minutes, resets before travel; AI check shows the health of models and files |
| Weak token collection / missed tokens | Token-to-token chain with 0.5 s checks; the chain is counted in the sweep result and the gather loop |
| AI drifting out of fields | Relative edge sensor (32 % of rolling average / 18 % of leg best), second-capture confirmation, back-off of `cruiseTiles + 1`, token field leash, lateral span clamp |
| New game updates breaking macros | Research v3 reads the wiki Updates page, shows the current update, and retrains the sweep brain on researched field shapes; the knowledge file is refreshed automatically every 7 days |
| Cost and privacy | Free, open source, local AI, no account, no telemetry, no paid tiers |
| Planter/quest features | Kept from the Natro 1.1.2 base; see the Tabs table in README for what is included |
| Mac / Linux / Android, multi-account, hops | Not covered by Nexa today (see section 5) |

## 5. Where Revolution is ahead (honest list)

- **Platforms**: Revolution has macOS, Linux and Android builds; Nexa is Windows only
  (AutoHotkey v2).
- **Multi-account and remote tools**: cloud relays, groups, dashboards, remote control and
  analytics are Revolution features; Nexa has none.
- **Paid Pro features**: Revolution Pro adds red/mixed AI, Ultra mode, mainline quests and
  more. Nexa has no Pro tier, so there is nothing to buy, but some specialized AI modes that
  Revolution sells do not exist in Nexa.
- **Breadth of special tools**: Revolution lists Planter Studio, AI Pathfinding, AI Stinger
  Hop, RBC gather and more. Nexa relies on the Natro 1.1.2 base plus NxAI.
- **Live testing**: Revolution ships frequent hotfixes based on live use. Nexa v3.0.0 was
  checked offline only; no live Bee Swarm session was run for this release.

## 6. Latest game update and what Nexa knows about it

The wiki Updates page (updated 2026-12-26) lists the **Beesmas 2026** update on 2026-12-25:
204 Hive Combos, Slot-Swapper, Rune Shards, field Anomalies (Sunflower, Bamboo, Rose),
Escaped Ants, Stinger Seeker, Grid View and more. Nexa v3.0.0 does not claim to automate Hive
Combos or Anomalies. It does record the update in its researched knowledge file, shows it on
the NxAI tab, and trains its sweep brain on the researched field shapes (23 fields, 21 with
usable tile dimensions; Ant Field and the four 19 x 19 brick fields are now part of the
training shapes).

## 7. Checks and limits

- Offline checks (temp sandbox, no live Roblox input): every script `/validate` 0; live wiki
  research 14/14 (709 pages, knowledge v3); trainer 16 s on 21 web fields (mastery=1, test
  99.0 %, hard 98.3 %, 0 missed / 1 early of 120 legs); UI build (18 controls), labels and
  AI check pass; Train Now deployed `v002`; hidden worker refreshed old knowledge and
  retrained to `v003` by itself; release zip built and verified with SHA256.
- Not checked: no real Bee Swarm session, no real screenshots. Accuracies are simulated-data
  numbers, not live-game accuracy. "Web-trained" means simulated looks on researched wiki
  field shapes.
- Nexa Macro is an independent fork of Natro Macro (GPL-3.0). No Revolution code, models or
  assets are included; Revolution is closed source and only its public documented behaviour
  ideas were used as a reference.

## 8. Sources (checked 2026-12-28)

- Revolution Macro release v0.9d-hotfix6 (2026-12-27): https://github.com/nosyliam/revolution-macro/releases/tag/v0.9d-hotfix6
- Revolution Macro Pro / pricing: https://revolutionmacro.com/pro
- Revolution Macro docs: https://www.revolutionmacro.com/docs
- Revolution Macro README: https://github.com/nosyliam/revolution-macro
- Natro Macro v1.1.2 (2026-03-08): https://github.com/NatroTeam/NatroMacro/releases/tag/v1.1.2
- Natro Macro issue #1644 (reset/stuck reports): https://github.com/NatroTeam/NatroMacro/issues/1644
- Fuzzy Macro 1.5.0 (2026-12-25): https://github.com/Fuzzy-Team/Fuzzy-Macro/releases/tag/1.5.0
- Project Hivemind (UI preview): https://github.com/OfficialHivemind/Project-Hivemind
- HiveMind Macro v1.0.26: https://github.com/HiveMindMacro/HiveMindMacro/releases/tag/v1.0.26
- BSSMACRO / Honeywise: https://github.com/AndrewStrong615/BSSMACRO
- Silly Macro: https://github.com/mfligt12/silly-macro
- adorablewhale bss: https://github.com/adorablewhale/bss-public
- BSS community wiki fields: https://beeswarmsimulatorwiki.com/wiki/fields
- BSS community wiki updates: https://beeswarmsimulatorwiki.com/wiki/updates
- BSSMeta field sizes: https://bssmeta.org/guides/fields
- BSSMeta anomalies: https://bssmeta.org/guides/anomalies
- Community threads:
  - https://www.reddit.com/r/BeeSwarmSimulator/comments/1sbyw8q/what_is_the_best_macro/
  - https://www.reddit.com/r/BeeSwarmSimulator/comments/1yhcugv/
  - https://www.reddit.com/r/BeeSwarmSimulator/comments/1ydt9lp/
  - https://www.reddit.com/r/BeeSwarmSimulator/comments/1yty81t/
  - https://www.reddit.com/r/BeeSwarmSimulator/comments/1ypgq5c/about_choosing_my_macro/
  - https://www.reddit.com/r/BeeSwarmSimulator/comments/1yolfkn/
  - https://www.reddit.com/r/BeeSwarmSimulator/comments/1yc7uud/
  - https://www.reddit.com/r/BeeSwarmSimulator/comments/1yqva4w/revo_or_natro/
