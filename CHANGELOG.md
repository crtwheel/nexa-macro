# Changelog

Nexa Macro is a modified fork of Natro Macro v1.1.2 (GPL-3.0). This file lists the Nexa
releases. Older NxAI history is in [NXAI.md](NXAI.md); the full modification notice is in
[NOTICE.md](NOTICE.md).

## v3.0.0 - 2026-12-28 - web-trained sweep brain, research v3, publish-ready

**Highlights**

- **Web-trained sweep brain**: `tools\xai_sweep_train.ahk` now builds its simulated fields
  from the researched wiki field table (`lib\nxai_knowledge.ini` `[fieldinfo]`): 21 usable
  fields with their real tile dimensions (long axis first) and a +-1.6 tile jitter. The
  shapes feed the generated rows, the hard holdout and every self-play scenario. Model
  `[meta]` now records `webFields`, `webSource`, `webStamp` and `trainedOn`.
  Shipped model: 1,553 simulated looks, test accuracy 99.0 %, hard holdout 98.3 %,
  self-play holdout 0 missed / 1 early of 120 legs, targets met, `minProb=0.37`,
  `cruiseMax=0.10`.
- **Research v3**: auto research (default every 7 days) also reads the wiki Updates page and
  saves the latest game update in `[meta]` (`latestUpdate`, `latestUpdateDate`,
  `latestUpdateUrl`) and the newest 8 entries in `[updates]`. Current knowledge: **Beesmas
  2026 soft launch (2026-12-25)**; 41 tokens, 23 fields, 53 bees, 174 items, 43 mobs from 709
  wiki pages. Knowledge file version 3; version-2 files still load.
- **Train on the web by itself**: `NxSw_WebTrainDue()` compares the knowledge stamp with the
  sweep model `webStamp`. The hidden worker retrains the sweep brain after a fresh research
  (about 16 s, CPU only; a failed try waits 300 s while the brain meets its targets).
- **NxAI tab tools**: new **Research now**, **Train on web** and **AI check** buttons
  (`nm_NxAIResearch`, `nm_NxAITrainWeb`, `nm_NxAICheck`, `NxAI_SelfCheck`). The training
  group was re-laid out to fit them; the info label is more compact and now shows the game
  update and the web field count.
- **AI Gather report**: shows researched wiki facts for the picked field (flower count, tile
  size, nectar).
- **Publish-ready**: new `CHANGELOG.md`, `docs\COMPARE.md` (dated, sourced comparison with
  Revolution Macro and the MOTY case; no public MOTY award could be verified) and
  `tools\build_release.ps1` (tracked-file zip + SHA256; `dist/` is ignored by git).

**Versions**: app 3.0.0 (`VersionID`), model data 12 (`lib\nxai_model.ini`), knowledge 3
(`lib\nxai_knowledge.ini`), sweep model schema 3 with web-training metadata.

**Checks** (offline, temp sandbox, no live Roblox input): all scripts `/validate` 0; live
research 14/14; trainer 16 s, mastery=1; UI build (18 controls), labels and AI check pass;
Train Now deployed `v002`; hidden worker refreshed old knowledge and retrained to `v003` by
itself; release zip verified with required files and SHA256.

**Not checked**: no live Bee Swarm session or real screenshots. "Web-trained" means simulated
looks on researched wiki field shapes, not real game data or images.

## Earlier releases (Nexa / NxAI)

| Version | Date | Main changes |
| --- | --- | --- |
| 2.2.0 | 2026-12-27 | Token-to-token auto-collect priority (`NxAI_CollectTokenChain`), token checks every 0.5 s, chain settings (`tokenChainMs`, `tokenChainMax`), gather-loop chain; model data 11. |
| 2.1.0 | 2026-12-27 | Active sweep: 3-tile cruise, softer calibration with nearby spots, one boost-bar capture for all fields, skip fields after repeated sweep failures; model data 10. |
| 2.0.0 | 2026-12-27 | Tokenized neural sweep brain (592 weights), self-play mastery, no blind table walking, walk back to the hive, reset before travel, auto research + Bee Swarm knowledge file; model data 10. |
| 1.9.0 | 2026-12-27 | Self-training sweep brain with mastery targets and background retries; model data 8. |
| 1.8.0 | 2026-12-26 | Learned sweep edge/cruise brain with log rows, trainer, versions and gate; model data 7. |
| 1.7.0 | 2026-12-26 | Fast sweep sensor on a reusable screen buffer, adaptive cruise, reading reuse, token prescan, sweep log; model data 6. |
| 1.6.0 | 2026-12-26 | Farm field picker, background training with versions, token field leash, post-token recovery; model data 5. |
| 1.5.0 | 2026-12-26 | Whole-field NxAI-Sweep with relative edge sensor, long-axis stripes, guarded side-steps; model data 4. |
| 1.4.0 | 2026-12-26 | Closed-loop boundary sweep, learned token brain v2, AI Gather hardening; model data 3. |
| 1.3.0 | 2026-12-25 | AI Gather, NxAI-Sweep screen watch, learned token classifier, token dud memory. |
| 1.2.0 | 2026-12-25 | NxAI tab and local NxAI model (Field View, Token AI). |
| 1.1.0 | 2026-12-25 | Nexa Macro fork: new name, Nexa theme, Nexa Vision (Windows OCR), Setup Check, Virtual Desktop mode, no forced auto-updates, community bug fixes. |

Details for each NxAI version are in [NXAI.md](NXAI.md); file-level changes are in
[NOTICE.md](NOTICE.md).
