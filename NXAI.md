# NxAI - Nexa Macro's Bee Swarm AI

NxAI is the local AI layer of **Nexa Macro v3.0.0**. It is built only for
**Bee Swarm Simulator** on Roblox and runs inside Nexa Macro on any Windows 10/11
computer. It needs **no GPU, no account and no extra download**. Auto research
uses an internet connection by default every 7 days to refresh the Bee Swarm
knowledge file (`lib\nxai_knowledge.ini`); with `[research] auto=0` or a saved
knowledge file, NxAI runs without the internet.

## What NxAI is

- A compact **rule/feature model** in `lib/nxai_model.ini` (about 4 KB, far under
  the 1 GB limit). It stores token colour rules, a field size table for 17
  fields, scoring weights and sweep settings.
- A small **learned token brain v2** in `lib/nxai_learned.ini` (about 2 KB): one
  quadratic plus interaction logistic-regression classifier for Honey Tokens and
  one for Treats. `tools/nxai_train.ahk` trains it in about 5.8 seconds on the
  test PC on generated Bee Swarm-like samples (positives and look-alike
  negatives). Background training mixes real screenshot rows into that training
  set and keeps only models that pass the holdout gate (see below). It is a
  trained classifier, **not a deep neural network**. Test accuracy on the
  generated data alone: **97.5% honey, 99.0% treat**; hard holdout:
  **96.0% honey, 99.3% treat** (all generated data, not real game screenshots).
- A **tokenized sweep brain v3** in `lib\nxai_sweep_learn.ahk` and
  `lib\nxai_sweep_learned.ini` (about 6 KB, v2.0.0): a tokenizer turns each look
  into 12 tokens from a 47-token vocabulary, each token id has a learned
  3-number embedding, and the 36 embedding values plus 7 dense look features go
  through a 10-unit tanh hidden layer to one P(edge) output (592 weights).
  `tools\nxai_sweep_train.ahk` trains it with backpropagation on simulated legs
  shaped like the researched wiki fields (v3.0.0: 21 web fields) and real look
  rows, then keeps training itself with self-play and your log rows. Shipped
  model: **99.0%** test accuracy (TPR 99.4%, FPR 1.3%), **98.3%** hard holdout,
  0 missed / 1 early of 120 self-play legs (simulated data on web field shapes,
  not live game accuracy).
- A **Bee Swarm knowledge file** (`lib\nxai_knowledge.ini`, made by
  `lib\nxai_research.ahk`, knowledge v3 in v3.0.0): the hidden worker researches
  the community wiki by itself every 7 days and saves 41 tokens, 23 fields (with
  color, size, flower count, bee requirement and nectar from each field page),
  53 bees, 174 items, 43 mobs and the latest game update (`latestUpdate`,
  `latestUpdateDate`, recent list in `[updates]`; in December 2026: **Beesmas
  2026 soft launch, 2026-12-25**). NxAI uses the researched field table for
  Field View, sweep plans, AI Gather and the sweep brain's training shapes.
  Auto research uses the internet by default; the saved file is read offline.
- A **vision layer** that reads the Roblox screen with GDI+ bitmap capture and
  colour/shape analysis:
  - **Token AI** finds Honey Tokens and Treats, checks every candidate with the
    learned brain, keeps a short token memory and scores every token.
  - **Field View** reads flower colours to see whether you are on the field,
    how much of the view is field, and how many flowers are in a small core
    window around the player.
- A **background learning layer** (`lib/nxai_bgtrain.ahk`, hidden worker
  `tools/nxai_bgtrain.ahk`): a hidden second process looks at Roblox
  screenshots while you work on other things, saves visual feature rows from
  every rule-passing token candidate, trains new models by itself, saves them
  as numbered versions and deploys only models that pass a gate. It never
  activates Roblox and never sends input.
- A **decision layer** that adapts the gather pattern to the whole field, keeps
  the NxAI-Sweep pattern on the field with a closed-loop boundary watch,
  auto-collects tokens, and picks the best field for your hive - or the field
  you pick in the **Farm field** dropdown (AI Gather).
- The Windows OCR engine (Nexa Vision, `lib/OCR.ahk` by Myurius, GPL-3.0) is
  available for screen reading and the GUI offset fallback.

## What is new in v3.0.0 (web-trained sweep brain, research v3, publish-ready)

Nexa Macro v3.0.0 makes NxAI **train on web-researched data**, keeps that data fresh, and
adds the tools and files a public release needs. It is still the same AutoHotkey v2 code,
Windows only, CPU only, free and GPL-3.0; no third-party code was added.

### 1. Web-trained sweep brain (`tools\nxai_sweep_train.ahk`, `lib\nxai_sweep_learn.ahk`)

- The trainer now reads the researched wiki field table (`lib\nxai_knowledge.ini`
  `[fieldinfo]`) through `nxSwLoadWebFields()`: every usable researched field (21 fields with
  width and height 2..60 tiles; Stump and Hub have no dimensions) becomes a training field
  shape. Long axis = stripe direction, short axis = side-step direction; `nxSwWebDims()` adds
  +-1.6 tiles of random jitter so the brain is robust to live measurement error.
- The shapes are used in the generated training set (`nxSwGenSamples`: 90 normal + 28 sparse
  legs), the hard holdout (40 hard + 25 sparse legs) and every self-play scenario
  (`nxSwMakeScenarios`). Density, noise, bad frames, labels and self-play stay simulated.
  When no knowledge file or too few fields are present, the old random shapes are used.
- The model `[meta]` now records `webFields`, `webSource`, `webStamp` and `trainedOn`
  (`web+simulation` or `simulation`); `NxSw_Meta`, `NxSw_InfoShort` and `NxSw_InfoText` show
  them. `NxSw_TrainNow` reports "field shapes from N web fields".
- **Shipped model** (trained 2026-12-28, 16 s, generated data only): 1,553 simulated looks
  (840 edge) on 21 web fields, 837 hard rows, test accuracy **99.04%** (TPR 99.37%, FPR
  1.32%), hard holdout **98.33%**, hard cruise miss 0.0%, `minProb=0.37`, `cruiseMax=0.10`,
  self-play holdout 120 legs: 0 missed, 1 early; targets met (`mastery=1`, 0 mining rounds).
  The old v2.2.0 model scored 99.3% / 98.5% on randomly sized simulated fields; the small
  drop comes from the more realistic, fixed wiki field shapes. These are still simulated
  numbers, not live game accuracy. `lib\nxai_sweep_versions\v001.ini` and `index.ini` were
  reset to the new model (score 0.7888).

### 2. Research v3 and game-update tracking (`lib\nxai_research.ahk`)

- Research now also fetches `/wiki/updates/` (optional: a failed request keeps the rest of
  the research). `NxR_ParseUpdates` reads the newest `<h3>YYYY-MM-DD</h3>` blocks and their
  first list item / paragraph as the update title; `NxR_UpdateTitle` keeps printable ASCII
  and at most 60 characters. `NxR_BuildKnowledge` writes knowledge **version 3** with
  `[meta] latestUpdate=`, `latestUpdateDate=`, `latestUpdateUrl=` and a `[updates]` section
  (newest 8 dates, newest first).
- New helpers: `NxAI_KnowledgeUpdateLabel()` ("Beesmas 2026 soft launch (2026-12-25)") and
  `NxAI_ResearchInfoShort()` now includes the game update. The live run in the sandbox read
  709 wiki pages and wrote `version=3`, `latestUpdate=Beesmas 2026 soft launch`,
  `latestUpdateDate=2026-12-25`, eight `[updates]` rows, 41 tokens, 23 fields, 53 bees, 174
  items and 43 mobs. Old version-2 files still load (the new fields are simply empty).
- `NxAI_ResearchRun` returns `update` and `updateDate`, and its report adds
  "Game update: <title> (<date>)."

### 3. Automatic web retraining in the hidden worker (`lib\nxai_sweep_bgtrain.ahk`, `lib\nxai_bgtrain.ahk`)

- `NxSw_WebTrainDue()` is true when the knowledge file has at least 5 usable fields and its
  `updated` stamp differs from the deployed model `webStamp`. The worker's sweep block now
  trains when `swNewRows || swDue || swWebDue`; while the current brain already meets its
  targets, a failed web-training try waits 300 s (`NxSw_SelfDue(swLastTry, 300)`) instead of
  repeating every loop. So every 7-day research refresh ends with a sweep brain trained on
  the fresh field shapes, with no user action.
- The worker state keeps `researchLastTry` / `researchResult` and now reports the web
  training in `sweepLastResult`.

### 4. NxAI tab: Research now, Train on web, AI check (`lib\nxai_ui.ahk`)

- New layout: the Result box is 86 px high, the model info has two lines and the Training
  group (`x250 y157 w245 h77`) holds the existing background switch, Train Now and Use best
  plus a new row: **Research now** (`nm_NxAIResearch`), **Train on web**
  (`nm_NxAITrainWeb`: research, then `NxSw_TrainNow`) and **AI check** (`nm_NxAICheck`).
- `NxAI_SelfCheck()` returns a short health report: model data file, token brain kinds and
  thresholds, sweep brain weight count and thresholds, mastery, web fields, knowledge counts
  and game update, research age, tool files, settings, and a note when the knowledge file is
  newer than the sweep brain (`NxSw_WebTrainDue`). Example: "NxAI check: 6 OK, 0 warnings."
- The AI Gather report adds a "Wiki facts" line for the picked field (flower count, tile
  size, nectar) from `NxAI_KnowledgeFieldInfo`, e.g. "Wiki facts: 630 flowers, 21 x 30 tile
  field, Refreshing Nectar." for Coconut.
- `NxAI_BgTrainInfo` was shortened to three lines (background, sweep with web fields,
  knowledge with game update and auto research) so it fits the smaller box; the Result box
  shows the full text after each button.

### 5. Version, docs and release packaging

- App version 3.0.0 (`VersionID` in `submacros\nexa_macro.ahk`), model data version 12
  (`lib\nxai_model.ini`), knowledge file version 3, UI/pattern/header comments updated.
- New `CHANGELOG.md` (release notes), new `docs\COMPARE.md` (dated, sourced comparison with
  Revolution Macro and the Macro of the Year case), README and NOTICE updated.
- New `tools\build_release.ps1`: reads `VersionID`, lists tracked + not-ignored files
  (user `settings\*` and `.git` stay out), writes `dist\NexaMacro-v<version>.zip` with a
  `NexaMacro/` prefix, checks that START.bat, the AutoHotkey runtimes, the main script, the
  NxAI model files, the NxAI-Sweep pattern and the docs are inside, and writes
  `dist\NexaMacro-v<version>.zip.sha256`. `dist/` is in `.gitignore`.
- No public MOTY award could be verified (see `docs\COMPARE.md`); the release does not claim
  a win.

### 6. Offline checks (temp sandbox, no live Roblox input)

- `/validate` returned 0 for `submacros\nexa_macro.ahk`, `tools\nxai_bgtrain.ahk`,
  `tools\nxai_research.ahk`, `tools\nxai_sweep_train.ahk` and `tools\nxai_train.ahk`.
- Research (live network, sandbox copy): 14/14 checks. Parser cases (latest, date, list,
  second item, empty input), knowledge `version=3`, latest update + date, 8 update rows,
  counts (23 fields / 41 tokens / 53+ bees), 21 usable fields, update label, info line.
- Trainer (sandbox, refreshed knowledge): 16 s, `web fields=21`, 1,553 generated rows, 837
  hard rows, test 99.04%, hard 98.33%, `mastery=1`, missed 0 / early 1, `webFields=21`,
  `trainedOn=web+simulation`; model loader reads it (592 weights, `minProb=0.37`).
- UI harness (fake Gui/Tab): 18 controls built, the three new buttons and the old buttons are
  present, all handlers resolve, `NxAI_RefreshUI` shows "21 web fields" and the game update,
  `nm_NxAICheck` writes the check text into the Result box.
- `NxAI_SelfCheck`: 6 OK, 0 warnings; mentions the sweep brain (592 weights, targets met,
  21 web fields) and the game update. AI Gather report shows the wiki facts line.
- `NxSw_WebTrainDue`: 0 with matching stamps, 1 after the knowledge stamp changes, 0 again
  after restore. `NxSw_TrainNow` in the sandbox: 15.7 s, saved `v002`, report has "targets
  met" and "field shapes from 21 researched wiki fields", `webStamp` matches, due 0.
- Hidden worker in the sandbox with an old knowledge stamp and `BackgroundTrain=1`: it ran
  research by itself (709 pages, game update line in `researchResult`), retrained the sweep
  brain and deployed `v003` ("field shapes from 21 researched wiki fields"), then stopped
  cleanly on the stop flag and removed its pid/stop files.
- Release script: zip built, required files verified, SHA256 written.
- Real user files (`settings\nxai_config.ini`, `settings\nxai_bgtrain.ini`,
  `lib\nxai_learned.ini`) were not changed by these checks. **Not checked live**: no real Bee
  Swarm session or real screenshots. "Web-trained" means simulated looks on researched wiki
  field shapes, not real game data or images.

## What is new in v2.1.0 (active sweep and AI Gather)

- **Faster sweep (`lib\nxai_sweep.ahk`, `lib\nxai_model.ini`)**: `[sweep] cruiseTiles`
  default is now `3` (was 2). The fixed-rule cruise also runs on a clearly inside look
  (`near >= 0.05`, `cov >= 0.03`, `near >= 72 %` of the lane average, `cov >= 55 %` of
  the leg's best coverage), and when the sweep brain is loaded it only blocks cruise on
  a strong edge suspicion (`P(edge) >= 0.50`). Edge back-off covers at least
  `cruiseTiles + 1` tiles, so a cruise step that lands past an edge steps back onto the
  field. In the offline Blue Flower simulation the sweep stays within 1.5 tiles of the
  field edge (same as before) with a 3-tile cruise step.
- **Calibration that keeps going**: calibration accepts weaker flower colour (`0.06`
  instead of `0.085`) and the field-size sanity gate is wider (`40 %..125 % + 3 tiles`
  instead of `45 %..+ 2 tiles`). If calibration still fails, the watch undoes its moves
  and tries nearby spots (3 tiles forward, back, left, right) before it stops with
  "field edges not visible" (`nxS_CalibrateNearby`). A token chase inside the sweep is
  capped at 3.5 s (was 6 s) before the edges are measured again.
- **AI Gather (`lib\nxai_gather.ahk`, `submacros\nexa_macro.ahk`)**: `NxAI_GatherFacts`
  captures the top-bar buff strip once and passes it to `nm_fieldBoostCheck(field,
  variant, pBMPre)` for all 17 fields (one screen grab instead of one per field). After
  two gather cycles in a row fail with "NxAI Sweep Failed" on the same field,
  `NxAI_NoteSweepFail` blocks that field for 10 minutes (`NxAI_AvoidFields`,
  `NxAI_AvoidActive`); `NxAI_PickWithChoice` / `NxAI_PickFromData` skip avoided fields
  when another unlocked field exists (also when the avoided field is the chosen Farm
  field), and fall back to a normal pick when every field is blocked. The result text
  adds "`<field>` skipped for a while after repeated sweep failures".
- **Model and version**: `[sweep] cruiseTiles=3` in `lib\nxai_model.ini` (model data
  version stays 10); app version 2.1.0 (`VersionID`); `patterns\NxAI-Sweep.ahk` header
  comment updated. No third-party code was added.
- **Offline checks (temp sandbox, no live Roblox input)**: main script and sweep trainer
  `/validate` returned 0; simulation 24/24 pass (default cruise 3, 4 stripes / 180 tiles
  / 4 edges / max 1.5 tiles outside the field, a 3-tile cruise move inside the field,
  arrival 2 tiles outside the field recovered by a nearby spot and swept 3 stripes, no
  field colour stops with "no field colour in view" and returns to the start, far outside
  stops and returns to the start, chosen/auto/all-avoided picker cases, sweep-fail
  counter blocks a field after 2 in a row). Not tested in a live Bee Swarm session.

## What is new in v2.2.0 (token-to-token priority)

- **Tokens come first (`lib\nxai_collect.ahk`, `lib\nxai_sweep.ahk`, `lib\nxai_tokens.ahk`)**:
  token checks run every `[sweep] tokenMinMs` (default now `500` ms, was 1000 ms). When a
  token is seen, the sweep calls `NxAI_CollectTokenChain`: it walks to the token, then at
  once to the next visible token, until no token is visible, the field leash stops it, or
  `[sweep] tokenChainMax` tokens (default 6) / `tokenChainMs` total budget (default
  9000 ms) is reached. `NxAI_BestTokenMem(..., ignore)` skips the screen spot of the token
  just reached for the next look, so a token that is still fading out is not counted twice.
  `NxAI_CollectTokens` keeps its old job (one chase) and wraps the shared chase helper
  `nxC_Chase`.
- **The sweep keeps going after tokens**: the chain counts its reached tokens (status text
  `Collected N token(s)`, sweep log `tokens=`), and a token-interrupted leg is not counted
  as a finished stripe. Token interruptions no longer end the sweep after 4 runs: up to
  10 re-calibrations are allowed per sweep (lost-field recoveries stay capped at 4).
- **Gather loop**: the token interrupt of non-sweep walk patterns (F16 pause) uses the
  chain too (`NxAI_CollectTokenChain(10000, 0, FieldName, 5)`), so it collects visible
  tokens back to back before the pattern resumes.
- **Model and version**: `[sweep] tokenMinMs=500`, `tokenChainMs=9000`, `tokenChainMax=6`
  in `lib\nxai_model.ini` (model data version 11); app version 2.2.0 (`VersionID`);
  `patterns\NxAI-Sweep.ahk` header comment updated. No third-party code was added.
- **Offline checks (temp sandbox, no live Roblox input)**: main script `/validate` returned
  0; sandbox simulation 16/16 pass (real chain and single chase on a screen-space token
  simulation: 2 tokens picked in one run, `tokenChainMax` 1 and 2, fading reached token
  not counted twice, no token, left-field stop, dud after 8 moves; real sweep controller
  on a tile field simulation: 4 stripes with 6 token chains and 12 counted tokens, 70
  tiles, token legs not counted as stripes, 4 clean stripes without tokens). Not tested
  in a live Bee Swarm session.

## What is new in v2.0.0

The sweep brain is now a tokenized neural network, the sweep stops instead of walking
blind, and the gather loop walks back to the hive instead of resetting when the bag is
full.

### 1. Tokenizer, embeddings and weights (`lib\nxai_sweep_learn.ahk`, schema 3)

- Tokenizer: one look becomes 12 tokens. The HUD-safe view is split into 9 patches
  (3 rows far/middle/near x 3 columns left/centre/right); each patch's flower density
  is binned into 4 levels (0: < 0.06, 1: < 0.22, 2: < 0.50, 3: >= 0.50) and gets a
  position-specific id (1..36). Two more tokens bin the near reading (37..40) and
  whole-view coverage (41..44), and one trend token is 45 (steady) or 46 (near dropped
  below 60 % of the leg average). Id 0 is padding. Vocabulary 47.
- Model: learned 3-number embedding per token id (47 x 3); the 12 embeddings (36
  numbers) plus 7 dense features (`near`, `cov`, `nearRel`, `covRel`, `rollFill`,
  `lowNear`, `lowCov`; standardized and clamped to -3..3) feed a 10-unit tanh hidden
  layer and one output unit gives P(edge). 592 weights in total (141 embedding + 430
  first layer + 10 + 10 + 1), stored in `lib\nxai_sweep_learned.ini` (`[net]`
  mean/std/embed/w1/b1/w2/b2, `[edge]` thresholds), schema version 3,
  `algo=token-mlp`.
- Trainer (`tools\nxai_sweep_train.ahk`): plain SGD backpropagation (edge rows count
  double in the loss, L2 0.00005, averaged weights over the last two thirds of the
  epochs) on 90 normal + 28 sparse simulated legs, 8 epochs (about 15 s on the test
  PC) plus real harvested look rows, then the v1.9 self-play mining loop and mastery
  targets. Policy tuning keeps the row targets (TPR, FPR, hard holdout) intact while
  it picks `minProb`.
- Shipped model (generated data only, 0 mining rounds): 1,366 generated rows, 755 hard
  holdout rows, test accuracy 99.3 % (TPR 98.8 %, FPR 0.0 %), hard holdout 98.5 %,
  hard cruise miss 0.5 %, `minProb=0.94`, `cruiseMax=0.10`; self-play holdout 120
  legs: 0 missed, 1 early; targets met (`mastery=1`). These are simulated-data
  numbers, not live game accuracy.
- Look rows in `settings\nxai_sweep.log` now store the model inputs:
  `<time> row<TAB>label<TAB>tok1..tok12<TAB>d1..d7`. Harvest de-duplicates on
  label + tokens + dense values. Old 8-feature log and TSV rows are ignored.

### 2. Stop instead of walking blind (`lib\nxai_sweep.ahk`)

- The table fallback (`nxS_BlindSweep`) is removed. The calibration feeler is 1 tile
  each way and the lost-field search tries short 1-2 tile moves and walks back; no
  2/4/6-tile blind legs. If no field colour is in view (after the short search) or the
  edges are not visible, all calibration moves are undone and the cycle stops with
  "no field colour in view" or "field edges not visible".
- After two failed sweep starts in a row (most often: the character never reached the
  field), the watch writes `settings\xai_sweep_stop.flag`. The main gather loop
  deletes the flag at gather start, checks it once per second, and stops that gather
  cycle with "NxAI Sweep Failed" instead of retrying the sweep every few seconds.

### 3. Walk back to the hive, reset before travel (`lib\nxai_gather.ahk`, `submacros\nexa_macro.ahk`)

- With NxAI gather / NxAI-Sweep active, the gather slot is set to
  `FieldReturnType=Walk`, so a full bag walks back to the hive.
- At the start of every gather cycle, `nm_GoGather` calls `nm_Reset(1)` before
  travel. A live session showed that skipping the reset when the character stands
  at the hive can start the field path with the wrong camera direction, so the
  character clips into the hive wall and never reaches the field. The reset gives
  the spawn position and camera direction the field paths expect.
  `NxAI_WalkReturnOn()` and `NxAI_AtHive()` remain as helpers for checks.

### 4. Auto research: local Bee Swarm knowledge (`lib\nxai_research.ahk`, `lib\nxai_knowledge.ini`)

- The hidden background worker refreshes a local Bee Swarm knowledge file from
  the community wiki (`[research] source`, default
  `https://beeswarmsimulatorwiki.com`) every `[research] everyDays` days (default
  7) when `[research] auto=1` (default). **Auto research uses the internet by
  default every 7 days**; set `[research] auto=0` to turn it off. It reads
  `sitemap.xml` (page list), the Fields page, each field page, the Ability
  Tokens page, the Items page and the Mobs page with plain HTTPS GET requests
  (`WinHttpRequest`, built in) and writes `lib\nxai_knowledge.ini` (version 2):
  41 tokens (with their ability-token sections), 23 fields with `[fieldinfo]`
  (color, width, height, flower count, bee requirement and nectar), 53 bees, 174
  items (with categories) and 43 mobs (with categories); 708 wiki pages seen.
  One run takes about 2.4 s. Only plain page requests are sent; nothing about
  the user or the game leaves the PC, and NxAI reads the saved file offline.
- **What NxAI uses from the knowledge file**: `NxAI_FieldInfo` keeps the model
  table first and falls back to researched `[fieldinfo]` for fields the model
  does not have (for example `Ant`, `Hub` and the four brick fields). Field View
  uses the researched flower color, sweep plans use the researched dimensions,
  and AI Gather / the Farm field list accept researched fields and full wiki
  names (`Blue Flower Field` -> `Blue Flower`, `Ant Field` -> `Ant`). The model
  width/height now matches the researched wiki orientation for Mushroom, Spider,
  Pineapple, Cactus, Pumpkin, Mountain Top, Pepper and Coconut; Ant (12 x 32 from
  the wiki page) and the four 19 x 19 brick fields keep their researched sizes.
  The sweep measures both real field axes at gather start, so the table
  orientation is only a starting hint. Researched-
  only fields are opt-in: Auto still picks from the model table. Tokens, bees,
  items and mobs are lookup data; token detection and scoring are unchanged.
- `tools\nxai_research.ahk` runs the same research by hand and appends the
  report to `settings\nxai_research.log`. A failed run (no network, changed site)
  keeps the old knowledge file and records the error; one attempt is made per
  period.
- `NxAI_KnowledgeRead()`, `NxAI_KnowledgeFieldInfo()`,
  `NxAI_KnowledgeFieldInfos()`, `NxAI_ResearchInfoShort()`,
  `NxAI_ResearchDue()` and `NxAI_ResearchRun()` are in `lib\nxai_research.ahk`.
  The NxAI tab training label shows the knowledge counts and the auto research
  state; the worker writes `researchLastTry` and `researchResult` to
  `settings\nxai_bgtrain.ini`.
- This is a knowledge list for the macro, not a chatbot: the researched fields
  drive Field View, sweep plans and AI Gather, not a text chat.

### 5. Offline checks (temp sandbox, no live Roblox input)

- Main script, hidden worker, sweep trainer, background trainer and research tool
  `/validate` returned 0.
- Trainer: 1,366 generated rows, 755 hard rows, 17 s wall (15 s training), targets
  met (`mastery=1`, rounds 0).
- Model loader: schema-3 model ready, 592 weights (embed 141, w1 430, b1 10, w2 10),
  InfoShort/InfoText OK, tokenizer check (12 token ids in 1..46).
- Watch simulation (40 x 24 field, deterministic probe/move callbacks): 4 stripes,
  160 tiles, 4 edges, 149 rows logged, max 2 tiles off the field, no escape; no field
  colour -> stops ("no field colour in view"), 24 tiles of short search, returns to
  start; unreadable field -> stops ("field edges not visible"), 6 tiles, returns to
  start.
- Log rows: 149 parsed, 0 bad; harvest added 103 unique rows, second harvest added 0;
  old 8-feature log/TSV rows ignored.
- Gate cases (generated-only accepted, hard-holdout drop rejected, low real agreement
  rejected, good candidate passed); cooldown (`NxSw_SelfDue`: empty due, current wait,
  200 s old due, bad due).
- Sandbox Train Now: 103 real rows, deployed `v002` in 12 s, report "hard 98.4 % /
  test 99.3 % (targets met, self-play holdout: missed 0, early 3 of 120 legs), 103
  real look rows, held-out agreement 100.0 % (25 rows)", gate passed; versions count
  2; Use best restored `v002`.
- Hidden worker in the sandbox: started, wrote pid/state (`sweepSamples` 103,
  `sweepMastery` 1), capture attempts failed gracefully without Roblox, the stop flag
  ended it with exit code 0 and removed the pid/stop files.
- Auto research (sandbox copy, live network): 41 tokens, 23 fields, 53 bees, 174
  items and 43 mobs from 708 wiki pages in 2.4 s; `[fieldinfo]` has color, size,
  flower count, bee requirement and nectar for each field (for example Blue
  Flower=blue,17,43,731,0,Refreshing Nectar; Ant=mixed,12,32,384,20,Invigorating
  Nectar); knowledge read-back counts and sample entries correct (`Bomb`, `Honey
  Gift`, `Blue Flower Field`, `Basic Bee`, `Scooper`, `Ladybug`);
  `NxAI_ResearchDue` fresh = 0, old stamp = 1, bad stamp uses the file date,
  `everyDays` clamped; a bad host failed cleanly and kept the old file; the
  hidden worker with old knowledge refreshed it by itself to version 2 with 23
  fields and `[fieldinfo]` (`researchLastTry` and `researchResult` in the worker
  state; the process exited when the stop flag was set).
- Researched knowledge use check: 44 of 44 passed. `NxAI_FieldInfo` keeps model
  fields and falls back to wiki fields (Ant, Blue Brick, Red Brick, White Brick,
  Mixed Brick); `NxAI_FieldPlan("Ant")` returns an NxAI-Sweep plan; `nxF_Mode`
  uses the researched colors; a field scan on a synthetic bitmap reports
  `Ant (mixed flowers)`; the Farm field choice accepts `Ant Field`, `Blue Brick
  Field` and `Blue Flower Field` (maps to model `Blue Flower`), rejects `Hub
  Field` without dimensions, Auto stays on model fields, and an old knowledge
  file without `[fieldinfo]` still works with the model table.
- Gather helpers: `NxAI_WalkReturnOn()` true for NxAI-Sweep with FieldView on or AI
  Gather on, false for other patterns / NxAI off; `NxAI_AtHive()` follows the hive
  prompt check and returns 0 without Roblox.
- Real user files (`settings\nxai_config.ini`, `settings\nxai_bgtrain.ini`,
  `lib\nxai_learned.ini`) were not changed by these checks.
- Not checked live: no real Bee Swarm session or real screenshots. The walk-return /
  no-reset branch in `nm_GoGather` was validated and reviewed, not run in a live
  gather cycle. "Targets met" means the measured checks pass on generated and
  self-play data, not perfect live play.

## What is new in v1.9.0 (history: model schema 2 is replaced by the v2.0.0 token MLP)

The sweep brain now trains itself with self-play until it meets its measured
targets. All of this is offline simulation and self-play data, not live game
accuracy.

### 1. Mastery targets (`nxSwMastery` in `tools\nxai_sweep_train.ahk`)

A sweep model meets the targets (`mastery=1` in `[meta]`) only when all of
these hold on fixed checks:

- generated test split (last 20 % of 5,504 rows): accuracy >= 0.985, TPR >=
  0.985, FPR <= 0.02;
- hard holdout (40 hard + 25 sparse field legs = 837 rows): accuracy >=
  0.955, cruise miss <= 0.01 (a look with P(edge) <= `cruiseMax` that is truly
  in the edge zone);
- self-play holdout (120 simulated legs): 0 missed edges, early confirmed edges
  on at most 5 % of legs (6 of 120);
- real look rows from `settings\nxai_sweep_samples.tsv`: held-out agreement >=
  0.95 when at least 8 validation rows exist (auto-labelled rows, not
  hand-labelled).

### 2. Self-play training loop (`tools\nxai_sweep_train.ahk`)

- Training data is now 360 normal + 90 sparse generated legs (5,504 rows); the
  hard holdout is 40 hard + 25 sparse legs (837 rows).
- The trainer plays simulated legs with the candidate brain. Each set of legs
  is about 34 % normal, 33 % hard, 18 % sparse and 15 % storm (extra noise and
  random dips). A leg follows the same rules as the watch: cruise 2 tiles only
  when P(edge) <= `cruiseMax` with at least 5 tiles left, edge candidate at P >=
  `minProb` confirmed by a second capture, back-off after a confirmed edge.
  Missed = walked 2+ tiles past the true edge without confirmation; early =
  confirmed edge more than 4.5 tiles before the true edge.
- If the model does not meet the targets, the trainer runs up to `selfRounds`
  mining rounds (default 4): mine 90 fresh scenario legs (new seed each round),
  keep the looks from bad episodes and borderline looks (edge-zone looks below
  `minProb`, interior looks above 0.65 x `minProb`), de-duplicate them, add each
  twice to the training set, retrain from scratch, tune the policy again and
  keep the best snapshot (mastery first, then missed, early, looks, hard
  accuracy, accuracy). It stops as soon as the targets are met.
- Policy tuning (`nxSwApply`) picks `minProb` and `cruiseMax` on generated rows,
  then adjusts `minProb` on the tuning legs (fewest missed edges, then fewest
  early edges, then fewest looks, then lower threshold).
- Model schema 2 adds `[meta]` fields `mastery`, `missed`, `early`, `episodes`,
  `rounds` and `mined` (plus the existing accuracy and real-row metrics). The
  edge and cruise thresholds stay in `[edge]`; the watch uses two decisions
  only (edge and cruise).
- Shipped model (generated data only, base training, 0 mining rounds needed):
  test accuracy 98.7 % (TPR 98.9 %, FPR 1.5 %), hard holdout 95.9 %, hard
  cruise miss 0.4 %, `minProb=0.84`, `cruiseMax=0.10`; self-play holdout 120
  legs: missed 0, early 6 (limit 6); targets met (`mastery=1`).

### 3. Self-training in the hidden worker (`lib\nxai_bgtrain.ahk`, `lib\nxai_sweep_bgtrain.ahk`)

- New `[sweep]` keys in `lib\nxai_model.ini`: `selfTrain=1`, `selfTrainSec=120`
  (30..3600 s), `selfRounds=4` (0..8).
- The hidden worker checks the deployed sweep brain every loop. While it has not
  met its targets (`mastery=0`) and `selfTrain=1`, it starts another training
  run with a new self-play seed every `selfTrainSec` seconds. When the targets
  are met it resets the retry count and waits; new look rows still trigger a
  retrain after `BgTrainEvery` new rows. `selfTrain=0` turns the self-retry off.
- A candidate that does not meet the targets is saved only when it passes the
  gate and scores at least 0.0001 above the current model; otherwise the current
  sweep version stays (no version piling from non-improving retries).
- The status line and the Train Now report show targets met / not met, the
  self-play holdout misses and early turns, and the mining rounds when any ran.

### 4. Offline checks (temp sandbox, no live Roblox input)

- Main script, worker script and both trainers `/validate` returned 0.
- Trainer base run: 5,504 generated rows, 837 hard rows, 2.1 s, targets met
  (`mastery=1`, rounds 0), `minProb=0.84`, `cruiseMax=0.10`.
- Watch simulation (Blue Flower field, 24 tiles, probe/move callbacks, no real
  input): the model leg confirmed the edge after 22 tiles walked with 12 rows
  logged; with a strong signal change at 23 tiles it confirmed at 24 tiles and
  backed off; the fixed rules with `useModel=0` behaved as before.
- Hidden worker in a fresh sandbox (`lib\nxai_sweep_learned.ini` missing): it
  started by itself, harvested nothing, trained the sweep brain with a new
  seed, saved `v001`, deployed it, reported "targets met" and set
  `sweepMastery=1`, `sweepTries=0` in `settings\nxai_bgtrain.ini`.
- Sandbox Train Now with 80 real rows (8 conflicting): mastery stayed 0, the
  first run deployed `v001` after 1 mining round (160 mined rows, held-out real
  agreement 85.0 % on 20 rows), the next two retries were not saved ("no
  improvement over the current sweep brain"), the version count stayed 1 and
  Use best restored `v001`.
- Sandbox Train Now with 80 real rows (24 conflicting): the gate rejected the
  model (held-out real agreement below 85 %), nothing was saved and no version
  was created.
- Fresh-eyes review cleanup: removed the think re-look band (`recheckLo`),
  which the shipped model never enabled, and the unused `[policy]` section,
  meta reads `selfTrained`/`epLooks`/`hardCruiseMiss`, the `forceDeploy`
  parameter and the trainer `withStorm` switch. The trainer result map is now
  `{ok, deployed, report, version}`, the watch `nxS_Leg` is back to the v1.8.0
  edge/cruise decision, and the shipped model was retrained with the same
  scores.
- Self-training cooldown check (`NxSw_SelfDue`): current stamp -> wait,
  60 s old -> wait, 121 s old -> due, invalid or empty stamp -> due.
- A bug found in these checks was fixed: the worker wrote `sweepLastTry` with
  an invalid `FormatTime` pattern; it now stores `A_Now`, and `NxSw_SelfDue`
  treats a malformed stamp as due.
- Real user files (`settings\nxai_config.ini`, `settings\nxai_bgtrain.ini`,
  `lib\nxai_learned.ini`) were not changed by these checks.
- Not checked live: no real Bee Swarm session, real screenshots or real sweep
  log rows exist yet. "Targets met" means the measured checks above pass on
  generated and self-play data; it is not a promise of perfect live play.

## What is new in v1.8.0 (history: the 8-feature schema 1 and old log format are replaced in v2.0.0)

NxAI-Sweep now uses its own learned brain for edge and look decisions instead of
only the fixed rules, and it saves its look data for training.

### 1. Sweep look rows in `settings\nxai_sweep.log`

- Every edge decision of the sweep watch saves one labelled row:
  `<time> row<TAB>label<TAB>f1<TAB>...<TAB>f8`. Label 1 = confirmed edge (the
  second capture reached the edge threshold too). Label 0 = false alarm, or a
  look that is clearly inside the field (`nxS_InteriorLabel`: near >= 60 % of
  the rolling average, at least 0.10, and coverage >= 50 % of the leg's best
  coverage, at least 0.06). Unsure looks are not saved.
- The log restarts at 300 KB (was 24 KB). The main script and the hidden worker
  harvest new rows into `settings\nxai_sweep_samples.tsv` (de-duplicated,
  newest 4,000 rows kept) before that, so training data is not lost.

### 2. Learned sweep brain (`lib\nxai_sweep_learn.ahk`, `lib\nxai_sweep_learned.ini`)

- One quadratic plus interaction logistic-regression classifier (schema version
  1, `algo=quadratic-logistic`): 8 look features and 20 weights. Features:
  `near`, `cov`, `nearRel` (near / rolling average), `covRel` (cov / best
  coverage on this leg), `rollFill` (readings in the rolling average),
  `avgNear`, `lowNear`, `lowCov`. All inputs are bounded and standardized
  inputs are clamped to -3..3. No leg length, walked distance or session-peak
  input is used, so the model cannot learn position/bookkeeping shortcuts that
  differ live.
- Output: P(edge) = probability that the look is in the edge zone (last 2 tiles
  inside the field or past it).
- The watch uses it (`[sweep] useModel=1`, default) when a model is loaded:
  - edge candidate when P(edge) >= `minProb` (from the model file); a second
    capture at the same spot must also reach `minProb` before the edge counts;
  - cruise look (`cruiseTiles` tiles) when P(edge) <= `cruiseMax` and at least
    5 tiles remain on the leg.
- `[sweep] useModel=0` or a missing model file -> the fixed v1.7 rules run
  unchanged. Second-capture confirmation, back-off, recovery and the table
  fallback are unchanged.
- Shipped model `lib\nxai_sweep_learned.ini` (generated data only: 4,841
  simulated look rows, 25 epochs, about 1.8 s on CPU): generated test accuracy
  99.6 % (TPR 99.5 %, FPR 0.3 % at `minProb=0.75`), hard holdout 96.4 %, edge
  misses 0.0 % with 98.0 % of looks allowed to cruise at `cruiseMax=0.10`.
  These are simulated-data numbers, not live game accuracy.

### 3. Trainer, versions and gate like the token brain (`tools\nxai_sweep_train.ahk`, `lib\nxai_sweep_bgtrain.ahk`)

- The trainer makes labelled rows from a simulated flower field (dense and
  sparse, noise, bad frames; legs start inside and walk to the edge and up to
  6 tiles past it; label 1 = edge zone d <= 2 tiles, label 0 = clearly inside
  d >= 4 tiles, the band in between is not saved; the leg limit is randomized
  like live legs) and mixes optional real rows from
  `settings\nxai_sweep_samples.tsv` (3:1 train/validation split, every 4th row
  held out and never trained on). Real rows are auto-labelled by the watch,
  not hand-labelled.
- Thresholds are picked on the 20 % generated test split: `minProb` maximizes
  Youden J with test FPR <= 5 %, `cruiseMax` is the highest limit (0.01..0.10)
  where at most 2 % of looks allowed to cruise are true edge looks.
- Every kept model is saved as `lib\nxai_sweep_versions\vNNN.ini` with a score
  in `lib\nxai_sweep_versions\index.ini` (up to 12 versions, score = 0.5 x hard
  holdout + 0.3 x generated test + 0.2 x real validation) and copied to
  `lib\nxai_sweep_learned.ini`; the watch reloads it by itself when the file
  changes. **Use best** restores the highest-scored sweep version too.
- Gate: a new sweep model is kept only when (a) its generated hard-holdout
  accuracy is not more than 2 points below the current model, and (b) its
  agreement with the auto labels on the held-out real rows is at least 85 %
  (when at least 8 validation rows exist). Generated-only candidates are
  accepted. A rejected model is not saved; the current model stays.
- The hidden worker harvests new sweep log rows every loop and retrains hidden
  when at least `BgTrainEvery` new rows arrived. **Train Now** trains the token
  brain and then the sweep brain with the same gate and versions.
- Not checked live: no real Bee Swarm session or real sweep log rows were
  available. The model was trained on generated simulation rows only.

### 4. Offline checks (temp sandbox, no live Roblox input)

- Main script, worker and trainer `/validate` returned 0.
- Blue Flower world simulation (17 x 43 field, 14 stripes, 8 scenarios):
  - learned model (`useModel=1`): normal, token (token collected), edge start,
    corner start, half density and sparse 0.28 density runs all finished with
    14 stripes and 100 % coverage; looks 399-464, move calls 384-426, max
    0-1.5 tiles off the field (fixed rules on the same scenarios: 453-556
    looks, 439-541 move calls, max 2.5-3.5 tiles off). Blind start still falls
    back to the table sweep and returns to the start; move-key failure still
    stops safely with "move key failed".
  - the row log wrote 375-400 rows per run; harvest, versioning, gate, Use best
    and Train Now with harvested rows (1,531 rows, 382 held out, agreement
    100 %) were checked in a sandbox copy.
- Real user files (`settings\nxai_config.ini`, `settings\nxai_bgtrain.ini`,
  `lib\nxai_learned.ini`) were not changed by these checks.

## What is new in v1.7.0

NxAI-Sweep spent much of its time not walking: every look allocated a new 8 MB
bitmap, ran the 4,800-sample report scan, and every 1.4 s ran the full token
scan even when no token was in view; it also pressed and released the move key
for every single tile. v1.7.0 keeps the same AutoHotkey v2 code base (no new
compiler, DLL or runtime) and cuts that wasted work instead.

### 1. Fast sweep sensor on a reusable screen buffer

- `lib\nxai_core.ahk`: new `NxAI_DibCreate`, `NxAI_DibFree`, `NxAI_ScreenDib`
  and `NxAI_ClientDib`. One reusable top-down 32-bit DIB per window; each look
  is one `BitBlt` of the Roblox client area into that buffer. No per-look
  bitmap allocation or 8 MB copy. `NxAI_ClientCapture` stays for Field View,
  AI Gather and the worker.
- `lib\nxai_field.ahk`: new `NxAI_SweepSenseMem(scan0, W, H, stride, fieldName)`
  and `NxAI_SweepSenseBitmap`. Same near-player band as the report scan
  (cols 15-24, rows 10-16: 10 x 7 cells, 5 spread samples, a cell matches at 2
  or more samples = 350 samples) plus a coarse 20 x 12 whole-view grid with the
  same 5-sample rule over every second report cell (1,200 samples). Total 1,550
  samples instead of 4,800, and no dominant colour or visible-size statistics.
  Offline on synthetic 1920 x 1080 frames: near within 0.03 and coverage within
  0.05 of the full report scan (dense, sparse, half field, white, red, empty).
  `NxAI_ScanFieldBitmap` stays for the GUI, tests and gather facts.
  `lib\nxai_collect.ahk` uses the fast sensor for its field leash.

### 2. Adaptive cruise: fewer looks and fewer key presses per field

- `nxS_Leg` moves 1 tile per look by default. When it is already inside the
  leg (`walked >= 1`), the near reading is strong (`near >= 0.20`), at least
  65 % of the rolling average, and more than 4 tiles remain before the measured
  far edge, it moves `[sweep] cruiseTiles` tiles (default 2, range 1-4) per
  look. Near the expected edge and whenever the signal weakens it moves 1 tile
  per look again, so edge detection, confirmation and back-off keep 1-tile
  precision. `cruiseTiles=1` turns the cruise off.
- A reading taken at the current spot (end of the previous leg or side-step,
  calibration spot) is reused as the next leg-start reading instead of
  capturing the same spot again. The cache is cleared by every move; the
  second capture for an edge confirmation is always fresh.
- Pending tokens are now also collected right after a leg-start reading and
  after an edge back-off, not only after the next move.

### 3. Token checks: prescan every tokenMinMs, full scan only when needed

- `lib\nxai_tokens.ahk`: new `nxT_Table` and `NxAI_TokenMaybeMem`. A token
  check starts with a prescan of the DIB buffer: every 8th pixel, a 4 KB RGB
  bucket table (12 bits per pixel) drops normal field colours with one byte
  lookup, and the exact gold/drop/biscuit/cyan HSV rules are checked on each
  hit. It returns on the first real token-coloured sample. Offline: plain
  synthetic field ~16 ms and returns 0; token frame ~3 ms and returns 1. Only
  then does the full token finder run (~75-145 ms on the test PC; timing varies
  with CPU load).
- `nxaiT_FindTokensMem` and `NxAI_BestTokenMem` are the same token finder and
  token memory on raw pixels; `NxAI_FindTokens(pBitmap)` and
  `NxAI_BestToken(pBitmap)` keep their old signatures and wrap them. The sweep
  watch, `NxAI_TokenTick` and `NxAI_CollectTokens` read the DIB buffer directly
  (no bitmap copy per look).
- `[sweep] tokenMinMs` default is now `1000` (was `1400`): a token check runs at
  most once per second, so a token is noticed sooner than before.
- `lib\nxai_collect.ahk`: DIB grab per look, one settle wait (50 ms in
  `NxAI_MoveBurst`) instead of 60 + 80 ms, miss and still waits 120 ms (were
  150 / 180 ms). Burst timing, eye radius, move cap, field leash and dud rules
  are unchanged.

### 4. Offline measurements (not live-tested in Bee Swarm)

| Check (synthetic 1920 x 1080 frames, 64-bit AutoHotkey) | Result |
| --- | --- |
| Full report scan (`NxAI_ScanFieldBitmap`) | 15-26 ms |
| Fast sensor (`NxAI_SweepSenseMem` / bitmap) | 4-8 ms |
| Token prescan, plain field | ~16 ms, result 0 |
| Token prescan, token frame | ~3 ms, result 1 |
| Full token scan (`NxAI_FindTokens`, bitmap or DIB memory) | 75-145 ms |
| Sensor and DIB checks (near/cov vs full scan, prescan, DIB path) | 38/38 pass |
| Sweep simulation (normal, sparse, 3 token cases, 2 fallbacks, move failure) | 26/26 pass |

- Sweep simulation, Blue Flower 17 x 43, 14 stripes, 634 tiles in both runs:
  `cruiseTiles=1`: 760 looks, 746 move calls (key down + `Walk` + key up).
  `cruiseTiles=2`: 448 looks (-41 %), 434 move calls (-42 %); stripes, tiles,
  end position and the max 1.5 tiles off the field are identical.
- What this means in play: walk speed per tile is the same (`Walk` is not
  changed). The gain comes from less standing still (a look costs a few ms to
  tens of ms instead of a full capture + full scan) and fewer key down/up and
  speed checks. There is **no "100x" claim**: the measured gains are about 3-4x
  cheaper field looks, about 40 % fewer looks and move calls, and a token check
  that usually costs ~16 ms instead of ~75-145 ms. Actual honey per hour and
  live frame accuracy were not measured.
- Settings and model: new `[sweep] cruiseTiles=2`; `tokenMinMs=1000`; model
  data version 6; app version 1.7.0. Files changed: `lib\nxai_core.ahk`,
  `lib\nxai_field.ahk`, `lib\nxai_tokens.ahk`, `lib\nxai_sweep.ahk`,
  `lib\nxai_collect.ahk`, `lib\nxai_model.ini`, `patterns\NxAI-Sweep.ahk`
  (comments), `submacros\nexa_macro.ahk` (version), docs.

### 5. Fresh-eyes review fixes

- `lib\nxai_model.ini`: the `[sweep] tokenMinMs` comment now says what the code
  does: a token check runs at most once every `tokenMinMs` (not on every look);
  each check runs the cheap colour prescan first and the full token scan only
  when the prescan finds token-coloured pixels; no check runs while a token is
  pending. The same wording is used in `patterns\NxAI-Sweep.ahk`,
  `lib\nxai_sweep.ahk` and `lib\nxai_tokens.ahk`.
- Comment errors corrected: the fast sensor reads 1,550 samples (350 near +
  1,200 view), not 590; the token prescan samples every 8th pixel, not every
  12th; adaptive cruise cut looks and move calls by about 40 % in the offline
  run.
- The walk script has no status log, so a stopped watch or a pattern error used
  to be silent. The watch now writes short lines to `settings\nxai_sweep.log`:
  sweep start (field, field size, keys, length, step, start location, client
  rectangle), first look (near, coverage, client size, ms), the result (stripes,
  span, tiles, looks, tokens, edges) or the stop reason (with the last probe or
  capture error and the client rectangle), move/`Walk` errors (first 3 per run),
  pattern errors, and a note when logging itself fails (logging never throws and
  never stops the sweep). `NxAI_ClientDib` records why a grab failed
  (`NxAI_LastCaptureErr`: no Roblox window, client too small, DIB create failed,
  GetDC failed, BitBlt failed at x,y w x h).
- The fresh-eyes pass found no other v1.7 change that touches walk speed per tile
  or the v1.6 controller decisions; the pattern still falls back to the open-loop
  stripes when the watch is off or `NxAI_SweepStart` throws.

## What is new in v1.6.0

### 1. AI Gather: choose the field to farm

- New **Farm field** dropdown on the NxAI tab under the AI Gather button. It
  lists **Auto (best field)** and all 17 fields from the model table. The choice
  is saved as `GatherField` in `settings\nxai_config.ini`.
- With a field chosen, every AI Gather cycle farms that field instead of running
  the automatic field scoring. The result text says "your chosen field".
- A chosen field is allowed even when its zone is above your HiveBees value; the
  report then adds "needs N bees; check HiveBees in Settings > Hive".
- The match ignores upper/lower case and uses the model's spelling (typing
  `blue flower` gives `Blue Flower`). An empty or unknown saved value falls back
  to **Auto**, so the dropdown and AI Gather always agree.
- Auto mode is unchanged: hive data plus screen checks, scoring, the +6% stay
  bonus, and the Gather slot 1 snapshot/restore when AI Gather mode ends.

### 2. Background training: hidden screenshots, auto labels and self-updating versions

- **Hidden worker**: `tools\nxai_bgtrain.ahk` runs in its own AutoHotkey process
  with no window and no tray icon. The main macro starts it at startup when
  `BackgroundTrain` is on, passing its own process ID. The worker exits by
  itself when the main macro exits (or when the **Train in background**
  checkbox is switched off). It never calls `WinActivate` and never sends keys
  or mouse input.
- **Hidden screenshots**: every `BgIntervalSec` seconds (default 20) the worker
  grabs the Roblox client area with `PrintWindow` (`PW_CLIENTONLY |
  PW_RENDERFULLCONTENT`, falling back to `PW_CLIENTONLY`), so it works while
  Roblox is behind other windows. An almost-black bitmap is treated as a failed
  grab. If `PrintWindow` fails, the worker captures the screen only while the
  Roblox window is the foreground window, so it never learns from another app's
  pixels. Window lookup: `Roblox ahk_exe RobloxPlayerBeta.exe` (or the
  ApplicationFrameHost client for the Store version).
- **Visual samples**: each frame is scanned with the normal NxAI token finder.
  Every rule-passing candidate (before the learned threshold) is saved as one
  row in `settings\nxai_real_samples.tsv`:
  `kind<TAB>label<TAB>f1<TAB>...<TAB>f8` - the same 8 colour/shape features the
  learned brain uses (drop/gold shares, fill, aspect, ring sectors, ...). Only
  numbers are stored, never images.
- **Strict auto labels**: the current learned brain labels a candidate positive
  only when its probability is >= 0.90 **and** the rule confidence is >= 0.50;
  negative only when its probability is <= 0.08. Unsure candidates are dropped.
  At most 4 positive and 2 negative rows are kept per kind per frame. Rows are
  de-duplicated by kind, label and rounded features. The file is capped at
  `BgMaxSamples` rows (default 4000); trimming keeps the newest rows.
- **Training with real samples**: when at least `BgTrainEvery` new rows arrived
  (default 24), the worker starts `tools\nxai_train.ahk` hidden. The trainer
  mixes the real rows with the 6,000 generated rows. Per kind, the real rows are
  shuffled with a local seed and split 3:1 into training and validation rows;
  the generated test split and the 600-sample hard holdout stay generated-only,
  so the old checks stay comparable. The model metadata records `realSamples`,
  `realValNHoney`, `realValNTreat`, `realValHoney` and `realValTreat`.
- **Gate**: a candidate trained on generated samples only is always accepted. A
  candidate that used real rows is rejected when its generated hard-holdout
  accuracy is more than 2 points below the current model, or when its agreement
  with the auto labels on the held-out real rows is below 85% for a kind with at
  least 8 validation rows. A rejected model is not saved; the current model
  stays.
- **Versions**: every accepted model is saved as `lib\nxai_versions\vNNN.ini`
  and listed in `lib\nxai_versions\index.ini` (`score|file|realSamples|trained`),
  up to 12 versions (the oldest are pruned). Score =
  `0.5 * min(hardHoney, hardTreat) + 0.3 * min(accHoney, accTreat) +
  0.2 * min(realValHoney, realValTreat)` (the real term is 0 for generated-only
  models). The accepted model is copied to `lib\nxai_learned.ini`; the main
  script picks the new file up within 5 seconds (`NxAI_LearnReload` cache stamp
  plus the 5 s UI timer). **Use best** copies the highest-scored saved version
  back to `lib\nxai_learned.ini`.
- **NxAI tab**: the tab now has an AI Gather group (Farm field dropdown, AI
  Gather button) and an NxAI Training group with **Train in background**, **Train
  Now**, **Use best**, a status line (worker state, sample counts, version count,
  last version) and a model info line. **Train Now** uses the same pipeline:
  real + generated samples, gate, version save, deploy; a rejected model shows
  "not saved" and keeps the current model. The worker writes its state to
  `settings\nxai_bgtrain.ini` (`[state]`: pid, heartbeat, frames, samples,
  lastTrainSamples, lastResult, lastVersion); `settings\nxai_bgtrain.pid`,
  `.stop` and `.lock` are runtime markers.
- **Honest limit**: the "visual model" is still the small local 8-feature
  classifier described above, trained on features computed from screenshots.
  It does not look at raw pixels like a deep neural network. Auto labels come
  from the previous model, so some are wrong; the gate protects the current
  model, and "Use best" can always restore an earlier version.

### 3. Fewer walk-offs and less random walking

- **Token field leash** (`lib\nxai_collect.ahk`): during a token run NxAI now
  checks the flower colour of the field being farmed. If the field colour leaves
  the screen for 2 looks (4 looks when the run did not start on the field), the
  run stops at once instead of chasing a token far away, and the token spot
  becomes a dud for a while. The gather loop and the sweep pass the field name
  to `NxAI_CollectTokens(maxMs, moveFn, fieldName)`.
- **Post-token recovery** (`lib\nxai_sweep.ahk`): after a token run, if the
  second calibration fails (a token can sit just over the edge), the watch now
  searches for the field colour again (2, 4 and 6 tiles in each direction, first
  2 tiles along the likely way back) and calibrates once more. Only if that also
  fails does the sweep stop, with `lost field after token`, after undoing the
  failed calibration moves so it does not stay off the field.
- **Recovery needs flowers around the player**: the recovery search and the
  calibration blind check now require field colour in the near-player band. A
  spot just outside the field that only sees flowers far ahead is no longer
  accepted (before, calibration from such a spot walked a full blind leg outside
  the field, which made the sweep roam around and then lose the field). Spots
  with no near flowers stop the leg at once and use recovery or the table
  fallback.
- **Offline simulation** (new overlap-window world sensor, 6 scenarios): normal
  sweep (14 stripes, span 42, max 1.5 tiles off the field, ends 0.5 tile inside);
  token inside the field; token 2.5 tiles past the long edge; token 5 tiles past
  the side edge (recovered, sweep continues and ends on the field); token 38.5
  tiles away (aborted with `lost field after token`, at most 100 extra tiles
  spent on the search, keys released); move-key failure (aborted, keys
  released). All 6 pass.

## What was new in v1.5.0

### 1. NxAI-Sweep: whole-field sweep with a relative edge sensor

The v1.4 watch used fixed near-player cut-offs (`near <= 0.10/0.18/0.30` = "off
field"). On a sparse field the near reading stayed low in the middle of the
field too, so calibration saw an edge on the first tile, the span collapsed and
the sweep bounced in a small area near the sprinkler (same-spot farming). The
v1.5 watch measures the field relative to its own readings and covers it fully:

1. **Faster, cleaner field scan** (`lib/nxai_field.ahk`): 40 x 24 cells over the
   HUD-safe view, 5 spread samples per cell (centre + 4 diagonals,
   `d = min(cellW, cellH) / 6`); a cell counts as flower when at least 2 samples
   match the selected field colour. The near-player band is 10 x 7 cells (cols
   15-24, rows 10-16; x 38-61 %, y 45-70 % of the view). Thresholds: `onField`
   coverage >= 0.10, `centerOnField` >= 0.20, `nearOnField` >= 0.08. On the test
   PC one scan of a 1920 x 1080 bitmap takes 15-31 ms.
2. **Relative edge rule** (`lib/nxai_sweep.ahk`): a rolling average of the last
   12 near probes is kept for the current leg. An edge candidate is near
   coverage at or below `max(0.010, average * 0.32)` (or, when the local
   baseline is under 0.02, near <= 0.03 and whole-frame coverage <= 0.03), or
   whole-frame coverage at or below `max(0.018, legPeak * 0.18)`. Every
   candidate is confirmed with a second screen capture at the same spot before
   it counts, so one bad frame never turns the sweep.
3. **Adaptive back-off**: on a confirmed edge the watch steps back one tile at a
   time (up to `[sweep] backoff = 4` tiles) until near coverage recovers to
   `max(0.035, min(laneAverage * 0.85, bestNear * 0.42))`, or coverage recovers
   to `max(0.035, legPeak * 0.50)`. This hugs the real field edge.
4. **Calibration**: a 2-tile feeler compares both sides on the forward/back axis
   and on the left/right axis (near weighted higher than whole-frame coverage),
   then leg 1 walks inward to the real edge and leg 2 walks across to the
   opposite edge. The **longer** measured axis becomes the stripe direction
   (fewest turns to cover the field); the shorter axis becomes the side-step
   direction. The sweep starts at the corner where calibration ends. Measured
   spans never shrink.
5. **Guarded sweep with lateral clamp**: every stripe tile and side-step tile is
   guarded by the relative edge rule. Side-steps are clamped by the measured
   lateral span (dead reckoning: 0 at the start corner, `latSpan` at the far
   edge), so the sweep cannot walk away sideways even if the sensor misses a side
   edge. A side edge flips the side-step direction; if a side-step made no
   progress, the next one goes inward at once. Stripes are limited by the
   measured span.
6. **Off-field recovery**: if a leg starts where no field colour is visible
   (`max(near, cov) < 0.012`), the watch stops that leg without moving, first
   tries 2 tiles back along the likely way, then searches 2, 4 and 6 tiles in
   each direction, and calibrates again. (v1.6 requires flowers around the
   player for this, see above.)
7. **Token runs**: the same captured frame is checked for the best wild token
   about every 1.4 s. After a token run the edges are measured again from the
   new spot, then the remaining stripes continue (at most 4 interruptions per
   cycle). (v1.6 adds the token field leash and the second recovery try.)
8. **Table fallback with return to start**: if the start precheck sees no field
   colour, or the feeler reads too little flower signal (`< 0.085`), or
   calibration fails its sanity check (both measured axes must be 0.45-1.0 x the
   table sides, under either camera orientation), the watch undoes its
   calibration moves, then uses the field size table and the sprinkler location
   setting (`FieldSprinklerLoc`: Center, Upper Left, Upper Right, Lower Left,
   Lower Right, Left, Right) to walk a full-field lawnmower path. Edge starts
   begin 0.5 tile inside the real edge tiles, Center starts in the middle and
   walks half a field first; side-steps are clamped to the field bounds; every
   move is logged and walked back in reverse, so each gather cycle starts at the
   same spot.
9. **Fail-safe**: screen capture is retried up to 3 times; if it still fails, or
   a move key fails, all keys are released and the sweep stops (no blind
   walking, no open-loop fallback from an unknown spot).

If `SweepWatch` is off (or the NxAI files are missing), the pattern falls back
to the old open-loop stripes. Turn the watch on or off with the **Watch sweep
screen** checkbox on the NxAI tab.

Settings in `lib/nxai_model.ini` section `[sweep]`: `step=4`, `margin=2`,
`maxReps=9`, `backoff=4`, `probeTiles=1`, `tokenMinMs=1400`. Model data version
4 and app version 1.5.0 at that release; v1.6 uses model data version 5 and app
version 1.6.0.

`NxAI_FieldPlan` uses `len = fh - 2 * margin` as the planned stripe length and
open-loop fallback length (field depth); the watch widens its calibration limit
to the larger field side through the stripe budget
(`min(60, stripes * step + 4 * backoff)`). `reps` comes from the larger field
side plus 2 stripes (5-7 per field, at most 9). If NxAI Field View is off, no
plan is applied and old plan lengths are cleared.

### 2. Learned token brain v2 (from v1.4.0; real screenshot rows added in v1.6.0)

- **Raw features** (same order in `tools/nxai_train.ahk`, `lib/nxai_learn.ahk`
  and `lib/nxai_tokens.ahk`), all computed from the existing blob grid with no
  extra pixel pass:
  - Honey: `goldShare`, `dropShare`, `fill`, `aspect`, `areaNorm`, `dropOff`
    (drop centroid offset from the blob centre / max(w,h)), `dropFill` (drop
    area / drop bbox area), `cornerFill` (mean occupancy of the 4 bbox corner
    grid cells - round coin vs square block).
  - Treat: `cyanFrac`, `fill`, `aspect`, `areaNorm`, `rimCover` (share of 8
    angular sectors around the biscuit that hold cyan), `rimMin` (weakest sector
    share of the cyan), `cyanOff` (cyan centroid offset from the biscuit centre),
    `rimDist` (mean cyan radius / half the biscuit size).
- **Training**: 6,000 generated samples (1,500 positives + 1,500 negatives per
  kind): noisy positives, hard look-alikes (off-centre or two drops, gold block
  with a tiny drop, hollow shapes, wrong shape/size, one-sided cyan, weak rim,
  cyan patch behind, huge cyan backdrop around a biscuit) plus a separate
  600-sample hard holdout that is never used for training or threshold choice.
  Background training adds auto-labelled screenshot rows (3:1 train/validation
  per kind). 20 epochs of quadratic logistic regression with 8 squared terms and
  8 interaction terms (24 weights per kind), fixed seed, plain CPU arithmetic.
  It takes about **5.8 seconds** on the test PC (about 6.5 s or less; may vary by
  PC).
- **Threshold**: chosen on the 20% test split with false-positive rate <= 5% by
  best Youden J, clamped to 0.50..0.92: **honey 0.60, treat 0.50**.
- **Results on generated data** (no real rows mixed in):

  | Kind | Test accuracy | TPR | FPR | Hard-holdout accuracy |
  | --- | --- | --- | --- | --- |
  | Honey Token | 97.5% | 97.65% | 2.65% | 96.0% |
  | Treat | 99.0% | 98.64% | 0.66% | 99.33% |

  These numbers are from generated samples, **not real Bee Swarm screenshots**.
  Real-validation numbers depend on the auto labels and are reported in the
  model info text and metadata; on synthetic test rows they were 40/40 rows per
  kind, but those rows were easy generated shapes, so this says nothing about
  real game accuracy yet.
- **Accept rule** in the token finder: reject a candidate when the learned
  probability is below `minProb`; otherwise confidence becomes
  `0.45 * rule confidence + 0.55 * learned probability`.
- The **Train Now** button runs the trainer, applies the gate, saves a version,
  reloads the model and shows test accuracy, hard-holdout accuracy, TPR/FPR,
  threshold, sample count, training time, real samples and the generated-data
  note.

### 3. AI Gather hardening (from v1.4.0)

- **Roblox first**: the AI Gather button brings Roblox to the front (with a
  short repaint wait) before the at-hive and boost checks, so the macro window
  is not captured by mistake.
- **At-hive check**: uses the same large crop as the main convert check.
- **Mondo**: danger minutes use UTC minute < 15.
- **Scoring fixes**: the x1.25 "your active boost" bonus no longer double-counts
  a field that already has the x1.6 boost icon. The last AI Gather pick gets a
  +6% stay bonus, so it does not flip fields for tiny score changes.
- **NxAI enabled**: AI Gather turns NxAI on if it was switched off.
- **Your slot 1 is safe**: before the first AI override, Gather slot 1 is
  snapshotted. When AI Gather mode ends - normal Start button, Start hotkey,
  manual field choice in slot 1, 2 or 3, or Stop - the snapshot is restored
  (globals, `settings\nm_config.ini`, and the Gather tab labels, including the
  correct Current Field name for slot 2/3). AI Gather's own auto-start keeps the
  mode on with a keep flag.

### 4. NxAI tab updates

- New checkbox **Watch sweep screen** (`SweepWatch`), saved with the other NxAI
  switches.
- "Auto-collect tokens" is now labelled **Auto-collect** to fit beside it.

## How it works

### NxAI Field View (whole field + settings)

When **FieldView** is on and you start gathering, NxAI:

1. Looks up the field in the field size table (width x height in flowers; 1
   flower = 1 Walk tile = 4 studs).
2. Builds a **Field Plan**: the full-field pattern **NxAI-Sweep** (lawnmower /
   boustrophedon sweep), the number of stripes (`reps`, 1-9), the search limit
   for the stripe span and the sideways step, plus the field's own start
   position, sprinkler location, camera rotation and invert settings.
3. Applies the plan to the current Gather slot and saves it, so the macro walks
   stripes across the whole field instead of a small square. The sweep watch
   measures the real edges at gather start.

**Scan Field Now** captures the screen and shows: the field colour found
(white, red or blue), whether you are on the field, how much of the view is
flower colour, the dominant colour, a rough visible field size, the share of
flowers around the player, plus the planned sweep. Flower colour rules come from
BSSMACRO `fieldmap.py` (GPL-3.0).

**Adapt Settings** applies the plan to the selected Gather slot immediately.

### AI Gather (Auto or a chosen field)

`lib/nxai_gather.ahk` checks hive data (bees, unlocked zones) and the screen
(current field, boosted fields, planters, Mondo time), scores every unlocked
field and starts auto farming; before each gather cycle it picks again.

- **Farm field = Auto (best field)**: `NxAI_GatherFieldChoice()` returns `Auto`;
  `NxAI_PickWithChoice` runs the normal scoring.
- **Farm field = a field name**: `NxAI_GatherFieldChoice()` returns the canonical
  field name; `NxAI_PickWithChoice` returns that field at once with the reason
  "your chosen field". If the field's zone is above your HiveBees value the
  reason adds a warning, but the field is still used. If the saved value is not
  in the field table, it falls back to Auto.
- Choose the field on the NxAI tab before pressing **AI Gather**. AI Gather
  still needs Roblox open on Bee Swarm (it brings Roblox to the front for the
  hive check).
- **Walk back, reset before travel** (v2.0.0): while NxAI walk-return is on
  (`NxAI_WalkReturnOn()`: NxAI enabled, AI Gather or FieldView on, pattern is
  NxAI-Sweep) the gather slot gets `FieldReturnType=Walk`, so a full bag walks
  back to the hive. At the start of every next cycle `nm_GoGather` calls
  `nm_Reset(1)` before travel. A live session showed that skipping the reset
  when the character stands at the hive can start the field path with the wrong
  camera direction, so the character clips into the hive wall. The reset gives
  the spawn position and camera direction the field paths expect.

### Token AI (auto-collect)

- **Detection** (`lib/nxai_tokens.ahk`): scans the game view (HUD areas skipped)
  and classifies pixels by HSV colour rules from BSSMACRO `core/tokens.py`
  (GPL-3.0):
  - **Honey Token**: gold coin (H 44-64, S >= 65, V >= 59) with an orange-brown
    drop (H 28-44, S >= 59, V 31-80); drop share 0.08-0.55, gold share >= 0.35,
    fill >= 0.45.
  - **Treat**: brown biscuit (H 32-56, S >= 65, V 31-71) inside a cyan rim
    (H 168-200, S 39-71, V >= 59); cyan fraction >= 0.15, fill >= 0.40.
  - Nearby pixels are clustered into blobs; size, aspect ratio and fill checks
    reject noise and huge shapes. Shape features are computed from the blob
    grid (drop centroid/fill, corner occupancy, cyan ring sectors/offset/radius).
  - The learned brain then confirms or rejects each candidate: below `minProb`
    it is rejected, otherwise confidence is blended (45% rule, 55% learned).
  - For background training, `NxAI_FindTokens(pBitmap, collectRaw := 0,
    scanAllKinds := 0)` can also return every rule-passing candidate with its
    type, features, rule confidence and learned probability before the learned
    threshold (`collectRaw := 1`, `scanAllKinds := 1`), even when a token kind
    or auto-collect is switched off.
- **Dud memory**: if a token run fails to reach a token (too far, blocked or
  left the field), that screen spot is skipped for 45 seconds so it is not
  chased again.
- **Memory and scoring**: each token gets a confidence and a score:
  `score = confidence * 100 * (priority/100) * kindWeight / (1 + distance in cells)`.
  Token memory adds a small bonus for tokens seen more than once, lowers very
  old tokens and forgets tokens that are gone.
- **Collection** (`lib/nxai_collect.ahk`): during gathering (or inside the
  NxAI-Sweep watch) NxAI looks for a token. If one scores at least **MinScore**,
  it pauses the walk pattern (F16), holds movement keys toward the token in
  short bursts (re-checking the screen after each burst), then resumes. When a
  field name is passed in, each look also scans the field colour; if the field
  colour leaves the screen (near coverage and whole-frame coverage both under
  0.02) for 2 looks in a row (4 if the run did not start on the field), the run
  stops with "Stopped: left the field while chasing a token" and marks the token
  spot as a dud. This is the token field leash.
- Use the **Honey tokens** and **Treats** checkboxes to pick which kinds count.

### Background training loop

1. The main macro includes `lib\nxai_bgtrain.ahk`. At startup it calls
   `NxAI_BgAutoStart()` (starts the hidden worker when `BackgroundTrain` is on)
   and sets a 5 s timer `NxAI_BgUiTick` (reloads the learned brain, keeps the
   worker alive, refreshes the NxAI tab labels). On exit `getout` calls
   `NxAI_BgStopWorker()`.
2. The worker (`tools\nxai_bgtrain.ahk`) loads the NxAI libraries, runs
   `NxAI_BgWorkerMain()` and loops: check parent process / stop flag / setting,
   capture Roblox hidden, sample the frame, check whether at least
   `BgTrainEvery` new rows arrived, train hidden, write state, sleep
   `BgIntervalSec` in 1 s steps (so stop and parent exit are seen quickly).
3. `NxAI_BgSampleFrame(bmp)` reads the frame with raw candidates, applies the
   strict auto labels, caps rows per kind/frame, skips duplicates and appends to
   `settings\nxai_real_samples.tsv`. When the file reaches `BgMaxSamples`, new
   rows are not added until the worker trims the file to the newest rows after a
   successful deploy (`NxAI_BgTrimSamples`).
4. `NxAI_BgTrainNow(exePath, forceDeploy)` takes a lock
   (`settings\nxai_bgtrain.lock`, stale after 90 s), runs
   `tools\nxai_train.ahk <tmp.ini> <tmp.log> 20 <samples.tsv>` hidden, reads the
   candidate metadata, compares it with the current `lib\nxai_learned.ini`
   through `NxAI_BgGate(old, cand)`, and on approval saves a version and copies
   the candidate to `lib\nxai_learned.ini`.
5. `NxAI_BgUseBest()` restores the highest-scored version from
   `lib\nxai_versions\index.ini`. Versions are checked for an existing file; the
   score is recomputed from the stored metadata when listed.

### NxAI-Sweep watch

`patterns/NxAI-Sweep.ahk` calls `NxAI_SweepStart(fieldName, TCFBKey, AFCFBKey,
TCLRKey, AFCLRKey, lenBase, step, FieldSprinklerLoc)` and then
`NxAI_SweepRun(reps, lenBase, step)`. The watch runs inside the generated walk
script. Its logic is split into a pure controller (`nxS_Run` with
probe/move/token callbacks, used by the offline simulation tests) and thin
wrappers for screen capture and `Send`/`Walk`. Startup and small internal
functions (`NxAI_SweepStart` with 8 parameters, `NxAI_SweepRun`,
`NxAI_SweepWatchOn`) are stubbed in the pattern validator of
`submacros/nexa_macro.ahk`. A sweep cycle logs one line to the Status log under
"NxAI" (screen watch, stripes, span, tokens, edge turns, tiles) or the fail-safe
reason if it stopped. Since v2.0.0 the sweep has **no blind table sweep**: the
calibration feeler is 1 tile each way, the lost-field search tries short 1-2
tile moves and walks back, and every calibration move is undone before the
cycle stops with "no field colour in view" or "field edges not visible".
Every edge decision saves one look row in the token format (see v2.0.0 above).

### Settings

Stored in `settings/nxai_config.ini`, section `[NxAI]` (created with defaults on
first start):

| Key | Default | Meaning |
| --- | --- | --- |
| `Enabled` | `1` | Master switch for NxAI. |
| `FieldView` | `1` | Adapt gather pattern and settings to the whole field. |
| `SweepWatch` | `1` | NxAI-Sweep watches the screen (field edges + tokens) while walking. |
| `CollectTokens` | `1` | Auto-collect tokens while gathering. |
| `KindHoney` | `1` | Count Honey Tokens as targets. |
| `KindTreat` | `1` | Count Treats as targets. |
| `MinScore` | `12` | Lowest token score that starts a collection run. |
| `ShowStatus` | `1` | Write NxAI messages to the Status log (section "NxAI"). |
| `GatherField` | `Auto` | Field AI Gather farms: `Auto` (best field) or a field name. |
| `BackgroundTrain` | `1` | Run the hidden background training worker. |
| `BgIntervalSec` | `20` | Seconds between background screenshots (clamped 5-600). |
| `BgTrainEvery` | `24` | New sample rows needed before the worker trains (clamped 8-500). |
| `BgMaxSamples` | `4000` | Maximum rows kept in `settings\nxai_real_samples.tsv` (clamped 200-50000). |

Defaults for these keys are also stored in `lib/nxai_model.ini`, section
`[config_defaults]`. Background training only fills a key in
`settings\nxai_config.ini` when you change it in the tab; missing keys use the
defaults above.

Sweep watch settings in `lib/nxai_model.ini`, section `[sweep]`:

| Key | Default | Meaning |
| --- | --- | --- |
| `step` | `4` | Sideways step in tiles between stripes. |
| `margin` | `2` | Margin per side used when the plan computes the stripe length (`len = fh - 2 * margin`). |
| `maxReps` | `9` | Highest stripe-pair count (`reps`); 2 stripes per rep. |
| `backoff` | `4` | Maximum tiles to back off inside an edge (2-6); stops early when the flower signal returns. |
| `probeTiles` | `1` | Old fixed look interval (kept for old configs; v1.7 uses `cruiseTiles`). |
| `cruiseTiles` | `3` | Tiles moved per look while inside the field with a strong steady signal (1-4; 1 = look after every tile). v2.1.0 default is 3. The fixed rule cruises when `near >= 0.05`, `cov >= 0.03`, `near >= 72 %` of the lane average and `cov >= 55 %` of the leg's best coverage; the sweep brain only blocks cruise on `P(edge) >= 0.50`. Near an edge or when the signal weakens the watch uses 1-tile steps. Edge back-off covers at least `cruiseTiles + 1` tiles. |
| `tokenMinMs` | `1000` | Minimum time between token checks during a sweep. Each check runs the cheap colour prescan; the full token scan runs only when the prescan finds token-coloured pixels. |
| `useModel` | `1` | 1 = edge and cruise decisions use the learned sweep brain when a model is loaded; 0 = fixed v1.7 rules. |
| `selfTrain` | `1` | While the deployed sweep brain has not met its targets, the hidden worker runs another self-play training round every `selfTrainSec` seconds. |
| `selfTrainSec` | `120` | Seconds between self-training rounds (clamped 30-3600). |
| `selfRounds` | `4` | Highest number of self-play mining rounds per training run (clamped 0-8). |

Research settings in `lib\nxai_model.ini`, section `[research]`:

| Key | Default | Meaning |
| --- | --- | --- |
| `auto` | `1` | 1 = the hidden worker refreshes the Bee Swarm knowledge file when it gets old. |
| `everyDays` | `7` | Days between research runs (1-90). |
| `source` | `https://beeswarmsimulatorwiki.com` | Wiki base URL; pages used: `/sitemap.xml`, `/wiki/fields/` and the field pages, `/wiki/ability-tokens/`, `/wiki/items/`, `/wiki/mobs/`. |

Use the **NxAI** tab to change the main switches. Status messages appear in the
Status log under **NxAI**.

### Files

| File | Purpose |
| --- | --- |
| `lib/nxai_model.ini` | Model data: token rules, field table, scoring, sweep settings (including self-training keys and the v2.2.0 `tokenChainMs` / `tokenChainMax`), `[research]` settings, config defaults (~4 KB, model data version 11). |
| `lib/nxai_learned.ini` | Learned brain v2 weights (~2 KB, made by the trainer; background training updates it). |
| `lib/nxai_core.ahk` | Init, settings, model reading (field lookup falls back to the researched wiki field table), screen capture, reusable DIB screen buffer (`NxAI_ClientDib`, v1.7), bitmap locking, HSV. |
| `lib/nxai_learn.ahk` | Loads the learned brain (auto-reloads when the file changes), runs the token classifier (8 features, squares, pairs), model info text. |
| `lib/nxai_tokens.ahk` | Token detection (bitmap and raw-pixel `nxaiT_FindTokensMem`), cheap token prescan (`NxAI_TokenMaybeMem`, v1.7), blob shape features, raw candidate capture, learned check, dud memory, token memory, scoring, gather-loop token check; `NxAI_BestTokenMem(..., ignore)` skips just-reached token spots (v2.2.0). |
| `lib/nxai_field.ahk` | Field scan (40 x 24 cells, 5 spread samples per cell), fast sweep sensor (`NxAI_SweepSenseMem`, v1.7: near band + coarse 20 x 12 grid), flower colour rules, near-player band 10 x 7 (`nearCoverage`/`nearOnField`), field report, field plan. |
| `lib/nxai_collect.ahk` | Visual-servo token collection (key bursts toward the best token) with the field leash (fast sensor, DIB grab, v1.7); shared chase helper `nxC_Chase`, token-to-token chain `NxAI_CollectTokenChain` (v2.2.0). |
| `lib/nxai_sweep.ahk` | Whole-field sweep controller (relative edge sensor, adaptive back-off, long-axis stripes, lateral clamp, tokens, post-token recovery, adaptive cruise with `cruiseTiles`, reading reuse, fast sensor, token prescan, learned edge and cruise decisions when the sweep brain is loaded, labelled look rows in `settings\nxai_sweep.log`; v2.0.0: no table fallback, 1-tile feeler, short 1-2 tile recovery with undo, stop with a reason when the field colour or edges are not visible, token-format look rows; v2.1.0: cruise default 3, softer calibration gates 0.06 and 40 %..125 % + 3, nearby-spot calibration retry `nxS_CalibrateNearby`, back-off covers `cruiseTiles + 1`, token chase 3.5 s; v2.2.0: token-to-token chain via `NxAI_CollectTokenChain`, `tokenMinMs` 500, token runs count all reached tokens, token-interrupted legs are not counted as stripes, token re-calibration cap 10) + the real screen/token wrapper for NxAI-Sweep. |
| `lib/nxai_sweep_learn.ahk` | Loads the learned sweep brain (`lib\nxai_sweep_learned.ini`, schema 3, auto-reloads when the file changes), tokenizer (9 patch tokens + near + cov + trend = 12 tokens, vocabulary 47), dense look features, token embeddings and the 10-unit tanh MLP forward pass, P(edge), thresholds, model info text (v2.0.0). |
| `lib/nxai_sweep_bgtrain.ahk` | Sweep brain background work: harvests `row` lines (token + dense format; old 8-feature rows are ignored) from `settings\nxai_sweep.log` into `settings\nxai_sweep_samples.tsv`, meta/score/gate, versions in `lib\nxai_sweep_versions`, Train Now (8 epochs), Use best (v2.0.0). |
| `lib/nxai_research.ahk` | NxAI auto research (v2.0.0): reads the community wiki sitemap, Fields page, field pages, Ability Tokens, Items and Mobs pages; parses tokens, fields (color, size, flowers, bees, nectar), bees, items and mobs; writes `lib\nxai_knowledge.ini` (version 2); knowledge field lookup, due check and status text (`NxAI_ResearchRun`, `NxAI_ResearchDue`, `NxAI_KnowledgeRead`, `NxAI_KnowledgeFieldInfo`, `NxAI_KnowledgeFieldInfos`, `NxAI_ResearchInfoShort`). |
| `lib/nxai_knowledge.ini` | Saved Bee Swarm knowledge (version 2, v2.0.0): `[meta]`, `[counts]`, `[tokens]`, `[fields]`, `[fieldinfo]`, `[bees]`, `[items]`, `[mobs]`; refreshed by the hidden worker; read offline and used by Field View, sweep plans and AI Gather. |
| `tools/nxai_research.ahk` | Manual research run (same code as the worker); report in `settings/nxai_research.log`; exit code 0 = updated, 2 = failed. |
| `lib/nxai_gather.ahk` | AI Gather: hive checks, field scoring and the Farm field choice (model fields, researched wiki fields and full wiki names; researched-only fields are opt-in and Auto stays on model fields), slot 1 setup, slot snapshot/restore, start/report; `NxAI_WalkReturnOn()` and `NxAI_AtHive()` helpers (v2.0.0); v2.1.0: `NxAI_BoostBarCapture` (one top-bar grab for all boost checks), `NxAI_NoteSweepFail` / `NxAI_AvoidActive` (block a field for 10 minutes after two failed sweep cycles in a row), `NxAI_PickFromDataCore` (avoid list). |
| `lib/nxai_bgtrain.ahk` | Background training: worker start/stop, hidden capture, sampling, auto labels, gate, versions, Use best, UI labels. |
| `lib/nxai_ui.ahk` | NxAI tab controls and button handlers (Farm field, AI Gather, Train in background, Train Now, Use best, Watch sweep screen, ...). |
| `tools/nxai_train.ahk` | Offline trainer for `lib/nxai_learned.ini` (6,000 generated samples + 600 hard holdout; optional real sample file mixed in with a 3:1 train/validation split). |
| `tools/nxai_sweep_train.ahk` | Offline trainer for `lib\nxai_sweep_learned.ini` (schema 3 token MLP: 12 tokens + 7 dense features, embeddings, 10-unit tanh hidden layer, 592 weights; SGD backpropagation, 8 epochs; 90 normal + 28 sparse generated legs + real rows from `settings\nxai_sweep_samples.tsv` with a 3:1 train/validation split; self-play mining, mastery targets and policy tuning; v2.0.0). |
| `tools/nxai_bgtrain.ahk` | Hidden background worker script (started by the main macro; no window, no input); also refreshes the Bee Swarm knowledge file when it is old (v2.0.0). |
| `lib/nxai_versions/` | Saved model versions `vNNN.ini` and `index.ini` (created by training; up to 12 versions). |
| `lib/nxai_sweep_learned.ini` | Learned sweep brain (schema 3 `token-mlp`: `[net]` mean/std/embed/w1/b1/w2/b2, 592 weights, `[edge]` thresholds, `[meta]` mastery and scores). Shipped model is trained on generated simulation looks only. |
| `lib/nxai_sweep_versions/` | Saved sweep brain versions `vNNN.ini` and `index.ini` (created by training; up to 12 versions; v1.8). |
| `patterns/NxAI-Sweep.ahk` | Full-field sweep pattern that calls the watched sweep (v2.0.0: the pattern only starts the watch; if the watch stops, the pattern stops too). |
| `lib/nm_FieldRepair.ahk` | Detects old untouched first-run defaults and repairs them. |
| `settings/nxai_config.ini` | User settings (created on first start). |
| `settings/nxai_real_samples.tsv` | Auto-labelled screenshot feature rows (created by background training; numbers only). |
| `settings/nxai_sweep_samples.tsv` | Auto-labelled sweep look rows harvested from `settings\nxai_sweep.log` (created by the worker / Train Now; numbers only; v1.8). |
| `settings/nxai_bgtrain.ini` | Worker state (heartbeat, frames, samples, last result, last version). |
| `settings/nxai_sweep.log` | Text log of the NxAI-Sweep watch from the walk script: start, first look, result or stop reason, errors, and one labelled look row per edge decision (`row<TAB>label<TAB>tok1..tok12<TAB>d1..d7`, v2.0.0; restarts at 300 KB). Rows from older versions (`f1..f8`) are ignored by the parser and can be deleted. |
| `settings/nxai_bgtrain.pid`, `.stop`, `.lock` | Runtime markers for the worker (removed on stop/exit). |

`submacros/nexa_macro.ahk` includes these files, adds the **NxAI** tab, calls
Field View at gather start, runs AI Gather when its button is used, checks for
tokens during gathering (passing the field name for the leash), starts and stops
the background worker, and fixes the first-run Gather defaults. The walk script
built for the NxAI-Sweep pattern also includes the NxAI vision files so the
pattern can watch the screen. Normal Start (button or hotkey), a manual field
choice and Stop restore the user's Gather slot 1 and turn AI Gather mode off; AI
Gather's own auto-start keeps the mode on. Since v2.0.0 the NxAI gather plan
sets `FieldReturnType=Walk` for the walk back to the hive, and every gather cycle
resets by menu (`nm_Reset(1)`) before travel.

### Fixed "tiny square pattern" default

First-run Gather settings used to give slot 1 (Sunflower) the values
`Squares`, size `M`, 3 reps, sprinkler `Center 10`. That walked a small square
in the middle of the field. Now:

- New defaults for slot 1 use the Sunflower field defaults (`CornerXSnake`,
  `M`, 4 reps, sprinkler `Upper Left` at distance 8).
- `lib/nm_FieldRepair.ahk` checks saved settings at startup: if slot 1-3 still
  holds exactly the old untouched defaults, it is repaired to that field's own
  defaults from `settings/field_config.ini`.

### From v1.1.1 and v1.3.0

The GUI offset fallback (Nexa Vision OCR reading "Honey" / "Pollen"), the
new-Roblox-font hive prompt check, the NxAI tab, the AI Gather button, the
fast-trained token brain and the NxAI-Sweep plan stay in place.

## NxAI vs Revolution Macro

| Topic | NxAI (Nexa Macro) | Revolution Macro |
| --- | --- | --- |
| Open source | Yes, GPL-3.0, AutoHotkey v2 source included. | App is closed source; public repo holds release assets only. |
| AI model | Small local rule/feature model (~4 KB), a trained token classifier v2 (~2 KB, 8 features per kind, 24 weights) and, since v2.0.0, a tokenized sweep neural network (tokenizer -> 12 tokens -> learned embeddings -> 10-unit tanh hidden layer -> P(edge), 592 weights, about 6 KB, trained by backpropagation). Small models, not a large vision model. | Trained neural token-detection models, one per hive colour (blue, red, mixed). |
| Learning from play | Yes: a hidden worker takes Roblox screenshots without focus, saves strict auto-labelled feature rows, retrains locally and keeps only gated versions (up to 12, "Use best"). Local only; no images or data leave the PC. | Closed training pipeline and downloaded models; internals not documented for reuse. |
| Token kinds | Honey Token and Treat (colour rules from BSSMACRO, GPL-3.0). | More kinds (boost tokens, star jelly and others) per its docs. |
| Token memory / scoring | Yes: hit/miss memory, age decay, dud memory, confidence x priority / distance, learned confidence check. | Yes: memory of seen tokens, age, confidence, utility-style score, clusters, sprinkler return. |
| Field view | Yes: flower-colour read of the screen, relative near-player sensor, 17-field size table, and a closed-loop sweep that measures the real edges, sweeps the longer axis, backs off adaptively, has a token leash and post-token recovery; it stops with a reason instead of walking blind (v2.0.0 removed the table fallback). | Field Zones and profile-driven tuning; docs describe token/sprinkler overlays. |
| Auto farm | Yes: **AI Gather** checks hive data/screen, scores all unlocked fields - or farms the field chosen in the Farm field dropdown - and starts auto farming; re-picks before each gather cycle; restores your slot 1 when AI mode ends. | Profile-driven farming with its own auto features (closed source). |
| Settings adaptation | Yes: auto-selects NxAI-Sweep, reps, search limit/step and field start/sprinkler settings. | User-controlled tuning profiles in AI Studio (docs do not claim self-tuning). |
| Size / cost | About 12 KB of models (4 KB model data + 2 KB token brain + 6 KB sweep brain) plus version files and small sample files, CPU only, no GPU, free. Auto research uses the internet by default every 7 days to refresh the knowledge file; the rest works offline with the saved file (`[research] auto=0` turns automatic research off). | Paid app with downloaded models; hardware needs not covered here. |

### What cannot be copied from Revolution Macro

Revolution Macro is **closed source**. Its public repository
(https://github.com/nosyliam/revolution-macro) contains only release assets,
appcast, datasets, dependencies, images, models and scripts; the application
itself is a compiled `.exe` with no source license, and its terms forbid reverse
engineering. Therefore these **cannot** be copied or redistributed in Nexa Macro:

- its application code and UI;
- its trained token-detection models per hive colour and any weights;
- its datasets, images, encrypted model files and tuning internals (AI Studio).

What NxAI takes from Revolution is only **public documented behaviour ideas**
(token detection, token memory with age and confidence, utility-style scoring
with distance/priority, walking to the best token, returning to the sprinkler,
per-field behaviour). All NxAI code was written independently with GPL-safe
techniques.

## Credits and licenses

- **AndrewStrong615/BSSMACRO** (https://github.com/AndrewStrong615/BSSMACRO),
  GPL-3.0: token colour rules (`bssmacro/core/tokens.py`, `CoinTokenDetector`)
  and field size table plus flower colour rules (`bssmacro/constants.py`,
  `bssmacro/core/fieldmap.py`). Rewritten for AutoHotkey v2.
- **OfficialHivemind/Project-Hivemind** (GPL-3.0) and
  **mfligt12/silly-macro** (GPL-3.0): ideas and concepts only (token memory,
  screen-derived field sensing); no code copied.
- **Fuzzy-Team/Fuzzy-Macro** is not used: it contains BSD-4-Clause portions
  that are not GPL-compatible.
- **Nexa Vision OCR**: `lib/OCR.ahk` by Myurius (Natro Macro), GPL-3.0.
- NxAI code, `lib/nxai_model.ini`, `lib/nxai_bgtrain.ahk`,
  `tools/nxai_bgtrain.ahk`, `tools/nxai_train.ahk` and `lib/nxai_learned.ini`
  are part of Nexa Macro, licensed under GNU GPL v3.0 or later. The learned
  weights are made by the included trainer from generated samples and, if
  background training ran, from auto-labelled feature rows of your own local
  Roblox screenshots. No third-party data, images or weights are included and
  nothing is uploaded. The model numbers from BSSMACRO are converted thresholds
  and sizes.

## Limits

- NxAI uses **small local models**, not a large vision model. The token brain
  is a quadratic plus interaction logistic classifier (8 raw features, 24
  weights per token kind). The sweep brain (v2.0.0) is a small tokenized neural
  network: a hand-written tokenizer (12 tokens from a 47-token vocabulary, laid
  out by position on the screen), learned embeddings, one 10-unit tanh hidden
  layer trained by backpropagation, 592 weights, about 6 KB. It reads the same
  flower sensor numbers as the rules; it does not see raw pixels or the whole
  scene. All accuracy numbers above come from generated data and simulator
  self-play (and, for the synthetic real-sample check, from generated rows),
  not real game screenshots. Only Honey Tokens and Treats are detected; other
  token kinds need colour data that is not in the GPL-3.0 sources used.
- **Auto research** (v2.0.0) depends on the community wiki
  `beeswarmsimulatorwiki.com` being reachable and keeping its page layout. It
  saves names, categories and field data (color, size, flower count, bee
  requirement and nectar; no prices or strategies). NxAI uses the researched
  fields for Field View, sweep plans and AI Gather; tokens, bees, items and mobs
  are lookup data and token detection and scoring are unchanged. Counts and
  field data can change when the wiki changes. It needs the background worker
  (`BackgroundTrain=1`) and the internet once per research run (default every
  7 days, `[research] auto=1`); with `auto=0` or between runs, NxAI runs offline
  with the last saved file.
- **Background training** depends on the screenshot grab working on your
  system. `PrintWindow` usually works for the Roblox client, but some GPUs or
  overlays can return a black or stale picture; the worker then discards the
  frame and falls back to a screen grab only while Roblox is in front. On a
  black-frame system, background training simply collects nothing while Roblox
  is behind other windows. Auto labels come from the previous model and can be
  wrong (a confident mistake becomes a wrong training row); the gate (hard
  holdout drop <= 2 points, real validation agreement >= 85%) keeps such a model
  from replacing the current one, and "Use best" restores the best-scored saved
  version. Real-validation agreement is measured against those same auto labels,
  so it is a consistency check, not ground truth. Versions are stored as full
  model ini files in `lib\nxai_versions` (up to 12).
- Real sample rows are only collected from candidates that pass the colour
  rules of the token finder, so the model cannot learn token shapes that the
  rules reject completely.
- The sweep edge check depends on the flower colour in the 10 x 7 cell band
  around the player. Very dark or unusual screens, heavy effects or a turned
  camera can make coverage noisy. When that happens the sweep backs off up to 4
  tiles, or flips at the side; since v2.0.0 a failed calibration undoes its
  moves and stops with "field edges not visible" or "no field colour in view"
  (the old table fallback is removed), and if screen capture fails it stops and
  releases the keys. The sweep brain was trained on simulated looks only, so
  live flower frames may need more real look rows before its accuracy matches
  the simulated numbers. The relative thresholds (0.32, 0.18,
  0.42, 0.85, 0.085 gate) were tuned in an offline simulator and on synthetic
  bitmaps, not yet on live Blue Flower / Sunflower frames. In v1.6 the recovery
  search and the blind gate also require near-player flowers (`near >= 0.020`,
  or `near >= 0.010` with `cov >= 0.05`), so a spot that only sees the field in
  the distance is not used for calibration.
- The table fallback was removed in v2.0.0. When the watch cannot see the field
  colour or the field edges after its short 1-2 tile check, the cycle stops and
  the Status log says why, instead of walking a blind pattern. The field size
  table is still used for the Field Plan (stripe count, search limits) and field
  scoring.
- Auto-collect assumes the camera faces the field (the same way Nexa patterns
  walk). A turned camera makes it steer the wrong way. The field leash stops a
  token chase when the field colour leaves the screen, so a token far outside
  the field is now left alone (and marked as a dud for 45 s).
- Field View coverage and visible-size estimates are coarse. If a field's sweep
  direction is wrong, adjust Invert LR / Invert FB in the Gather tab.
- AI Gather cannot read your bee species, bee levels or exact pollen-per-second.
  It uses the macro's hive data and live screen checks, so its field pick is a
  best-effort estimate. A chosen field bypasses the scoring and the zone check
  (with a warning), so make sure your bees can reach it.
- Two tokens that touch each other can merge into one blob and be skipped.
- **v1.7 speed changes** are offline-only so far. The fast sensor is a coarser sample of the same regions (near band 350 samples, whole view 1,200 samples); offline its near/coverage readings stayed within 0.03 / 0.05 of the full scan on synthetic frames, but live Blue Flower / Sunflower frames were not compared. The token prescan samples every 8th pixel, so a gold coin narrower than about 12 px could be missed on a given check (it does not skip larger tokens; a warm field or a golden bee triggers the full scan as before). The screen `BitBlt` path into the reusable DIB was checked read-only on the live Roblox client window (no input sent); real field readings of the fast sensor on a live Blue Flower field were not compared. `tokenMinMs=1000` runs a token check at most once per second (~16 ms prescan on the test PC); on sunflower fields, or when a golden pet/bee is on screen, the full token scan runs about every second as before (every 1.4 s in v1.6). Speed was measured on synthetic frames and in the sweep simulator, not in a live session, and walk speed per tile is unchanged. On the first live v1.7.0 run the log shows `Gathering: Blue Flower ... NxAI-Sweep` for 51 s, then the user stopped the macro; `settings\nxai_sweep.log` (added in the fresh-eyes review) will show what the watch did on the next live run.
- Offline checks passed for v1.7.0 (all in a temp sandbox, no live Roblox input): main script, hidden worker and trainer `/validate` returned 0; sensor/DIB/prescan test 38/38 (dense, sparse, half field, white, red, empty; near within 0.03 and coverage within 0.05 of the full scan; prescan 0 on five plain fields and 1 on honey+treat and small-token frames; token scan on a DIB buffer and on a normal bitmap; DIB create, BitBlt from a memory source, reuse, free); sweep simulation 26/26 with `cruiseTiles=2` (normal, sparse, token inside, edge token, far token aborts with "lost field after token", start outside and blind fallbacks return to start, move failure aborts) and the same 26/26 with `cruiseTiles=1` used as the comparison run; timings: full report scan 15-26 ms vs fast sensor 4-8 ms, token prescan ~16 ms (plain field) / ~3 ms (token frame) vs full token scan 75-145 ms. Not checked live: real Roblox `BitBlt` grabs, real field readings of the fast sensor, token chase timing, honey per hour, and the sweep by eye. After the fresh-eyes edits (sweep log, capture error reasons, pattern catch, comment fixes): main script (32-bit), hidden worker, trainer and a full generated walk-script replica `/validate` returned 0; the NxAI-Sweep pattern with the main script's import stubs `/validate` returned 0; sandbox sensor check 9/9 (dense, sparse, empty, gold-token prescan, bitmap path); sweep simulation 12/12 (normal cruise=2 sweep: 14 stripes, 662 tiles, max 1.5 tiles off the field; token chase and recalibration; blind table fallback returning to start; move failure abort; edge and corner starts); a walk-script replica with Roblox closed wrote the expected `look failed: no Roblox window` and `stopped: screen capture failed` lines to the sandbox `settings\nxai_sweep.log`. The real Blue Flower field was not re-tested in a live session (Roblox was closed during the review).
- Offline checks passed for v1.6.0 (all in a temp sandbox, no live Roblox):
  - AHK `/validate` and sandbox test scripts for the main script, hidden worker,
    trainer and libraries returned 0.
  - Sweep simulation 6/6 with an overlap-window world sensor: normal sweep
    (14 stripes, span 42, max 1.5 tiles off the field, ends 0.5 inside); token
    inside the field; token 2.5 tiles past the long edge; token 5 tiles past the
    side edge (recovered, sweep continues, 14 stripes, ends on the field); token
    38.5 tiles away (aborted with "lost field after token", at most 100 extra
    tiles, keys released); move-key failure (aborted, keys released).
  - Synthetic 1920 x 1080 token frame: 2 rule candidates captured, sampler
    stored 2 positive rows with a fake high-bias model, a repeated frame added 0
    (dedupe), 2 negative rows with a fake low-bias model, trim to 2 kept 2; a
    PrintWindow grab of a 480 x 320 test window returned a non-blank image.
  - Trainer with generated samples only: unchanged 97.5% / 99.0% test and
    96.0% / 99.33% hard holdout, `realSamples=0`. With 320 synthetic real rows:
    `realSamples=320`, 40/40 validation rows per kind, gate rejected a candidate
    when the current hard-holdout was set higher ("not saved"), accepted a
    candidate as v002 after restoring v001; index and "Use best" restored the
    best-scored version.
  - Worker lifecycle: start (writes its PID file), heartbeat, trained v001 from
    320 sample rows, stop (process gone, PID/stop files removed); off switch;
    worker exits by itself and removes its PID file after the parent process
    ends.
  - NxAI tab builder (hidden test GUI): 18 dropdown choices (Auto + 17 fields),
    choosing Blue Flower was saved and survived a refresh, an unknown saved
    value fell back to Auto, `NxAI_BgAutoStart` started one worker, the
    **Train in background** checkbox stopped/started it, **Train Now** saved
    v001, **Use best** restored it.
  - Not yet checked live: `PrintWindow` on the real Roblox client in Bee Swarm,
    real screenshot sample quality, training on real game frames, the walk-off
    fixes in a live gathering session, and the NxAI tab by eye.
- Offline checks passed for v1.5.0 (history): main script validation, pattern +
  walk library compile check (8-argument `NxAI_SweepStart`), the model trainer
  (~5.8 s), the sweep world simulation (18/18 cases including table fallbacks,
  token teleports, capture and move-key failures, sensor going blind), and a
  synthetic 1920 x 1080 bitmap sensor test (5/5). Not tested live in a Bee Swarm
  session either.

## What was new in v1.4.0

Closed-loop watch with fixed thresholds (replaced by the v1.5 relative sensor
above), learned token brain v2, AI Gather hardening and the **Watch sweep
screen** checkbox.
