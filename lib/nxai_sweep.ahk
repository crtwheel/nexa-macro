/*
Nexa Macro - NxAI sweep watch (the AI inside the NxAI-Sweep pattern)

This file is part of Nexa Macro. Our source code will always be open and available.

Nexa Macro is free software: you can redistribute it and/or modify it under the terms of the GNU General Public License as published by the Free Software Foundation,
either version 3 of the License, or (at your option) any later version.

Nexa Macro is distributed in the hope that it will be useful, but WITHOUT ANY WARRANTY; without even the implied warranty of MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See the GNU General Public License for more details.

You should have received a copy of the GNU General Public License along with Nexa Macro (see LICENSE.md). If not, see <https://www.gnu.org/licenses/>.

Closed-loop full-field sweep (v1.7.0)
-------------------------------------
The sweep must cover the selected field from corner to corner, even when the flower sensor
reads low values on a sparse field. The old watch used fixed coverage thresholds
(near <= 0.10 or 0.30 was "on field"). On a sparse field the near reading stayed low, so
calibration saw an "edge" on the first tile and the sweep bounced in a small area near the
sprinkler (same-spot farming).

The new watch:
  1. Relative edge signal. It keeps a rolling average of the near-player coverage from the
     last 12 probes on the current leg and calls an edge when near coverage falls below
     32 % of that average (or whole-frame coverage falls below 18 % of the best coverage on
     this leg). Every edge is confirmed with a second screen capture at the same spot before
     it counts, so one bad frame never turns the sweep.
  2. Adaptive back-off: on an edge it steps back one tile at a time (up to 4 tiles, model key
     [sweep] backoff) until the near reading recovers to a fixed share of the best field
     reading seen (at most 85 % of the lane average and 42 % of the best near reading, never
     below 0.035). This hugs the real field edge.
  3. The feeler compares both sides (1 tile each way) and walks to the real edge on both axes.
     The LONGER measured axis becomes the stripe direction (fewest turns to cover the field);
     the shorter axis becomes the side-step direction. The sweep starts at the corner where
     calibration ends.
  4. Every stripe tile and every side-step tile is guarded. A side edge flips the side-step
     direction. Side-steps are clamped by the measured lateral span (dead reckoning: 0 at
     the corner where calibration ended, latSpan at the far edge), so the sweep cannot walk
     away from the field sideways even if the sensor misses a side edge. Stripes are limited
     by the measured span. The calibrated spans never shrink, so a few bad reads cannot trap
     the sweep in a small area.
  5. Off-field safety: if a leg starts where no field colour is visible at all, the watch
     stops that leg, tries a short safe search (1 tile back along the likely way, then 1 and
     2 tiles in each direction) for the field, and calibrates again. It never walks blind
     in one direction. If the feeler reads too little flower colour (< 0.085) or calibration
     fails its sanity check, it undoes the calibration moves and stops the cycle.
  6. Token runs: after a token the edges are measured again from the new spot, then the
     remaining stripes continue (at most 4 interruptions per cycle). The token chase has a
     field leash (lib\nxai_collect.ahk): if the field colour leaves the screen, the chase stops
     and the spot becomes a dud. If calibration after a token fails, the watch searches for
     the field colour again with short moves (1-2 tiles each way), calibrates once more, and
     only stops when that also fails; when it stops it tries to be on the field, not off it.
  7. No blind table sweep (v2.0.0): the old table fallback walked across the field without
     flower feedback and could push into fences. Calibration failure now undoes the
     calibration moves and stops the cycle; the macro's normal walk-back and restart handles
     the next try.
  8. Fail-safe: if screen capture fails 3 tries in a row or a move key fails, all keys are
     released and the sweep stops (no blind walking, no open-loop fallback from an unknown
     spot).

The pure controller (nxS_Run) takes probe / move / token callbacks, so it can be tested
offline with a simulated field world. Screen capture and Send / Walk are only in the real
wrappers at the bottom of this file.

v1.7.0 speed and reaction changes
---------------------------------
  9. Fast sensor: the watch no longer runs the full report scan (4800 samples) on every look.
     It grabs the client with one BitBlt into a reusable DIB buffer (lib\nxai_core.ahk,
     NxAI_ClientDib) and reads it with NxAI_SweepSenseMem (lib\nxai_field.ahk): the same near
     band (10 x 7 cells, 5 samples, 2+ matches = 350 samples) plus a coarse 20 x 12 whole-view
     grid (1,200 samples): 1,550 samples instead of 4,800. NxAI_ScanFieldBitmap stays for the
     GUI, tests and gather facts.
 10. Adaptive cruise (model key [sweep] cruiseTiles, default 2): deep inside the field, with a
     strong steady near signal and more than 4 tiles left before the measured far edge, the
     watch moves 2 tiles per look. Near the expected edge and whenever the signal weakens it
     moves 1 tile per look again, so edge detection and back-off keep 1-tile precision. This
     cuts looks, key presses and Walk speed checks by about 40 % on long stripes.
 11. A reading taken at the current spot (end of a leg, side-step end, calibration spot) is
     reused as the next leg-start reading instead of capturing the same spot again. The cache
     is cleared on every move; edge confirmation always takes a fresh second capture.
 12. Token checks (model key [sweep] tokenMinMs, default 1000 ms, was 1400): a token check
     runs at most every tokenMinMs (not on every look), and none runs while a token is pending.
     Each check starts with a cheap colour prescan on the DIB (NxAI_TokenMaybeMem,
     lib\nxai_tokens.ahk, about 15-25 ms). The full token scan (~100-150 ms) runs only when the
     prescan finds token-coloured pixels. Pending tokens are also collected right after a
     leg-start reading and after an edge back-off (not only after the next move). Token memory
     and dud rules are unchanged.
 13. Sweep log: the walk script has no status log, so the watch writes short lines to
     settings\nxai_sweep.log (start, first look, result, stop reason, probe/move errors) and
     one labelled look row per decision (format "<time> row<TAB>label<TAB>tok1..tok12<TAB>d1..d7",
     label 1 = edge, 0 = not edge). The rows train the sweep brain. The file is restarted
     when it passes 300 KB (the main script / hidden worker harvests the rows into
     settings\nxai_sweep_samples.tsv before that). Logging never throws and never stops the sweep.

v1.8.0 learned sweep brain
--------------------------
 14. Edge and look decisions use the learned sweep brain (lib\nxai_sweep_learn.ahk,
     lib\nxai_sweep_learned.ini, versions in lib\nxai_sweep_versions) when it is loaded and
     [sweep] useModel=1 (default). The model gives P(edge) for the current look:
       - edge candidate when P(edge) >= minProb (from the trainer); a second capture at the
         same spot must also reach minProb before the edge counts;
       - cruise look (cruiseTiles tiles) when P(edge) <= cruiseMax (from the trainer) and at
         least 5 tiles remain on the leg.
     The second-capture check, adaptive back-off, lateral clamp, short recovery and
     fail-safe stay in place (the v2.0.0 table fallback is gone). When no model file is
     loaded or useModel=0, the fixed edge rule and the fixed cruise rule run as before.

v1.9.0 self-trained sweep brain
-------------------------------
 15. The sweep brain is trained by self-play (tools\nxai_sweep_train.ahk): the trainer plays
     simulated legs with the candidate brain and measures missed edges, early turns and looks
     on a fixed 120-leg self-play holdout. If its measured mastery targets are not met, it
     mines the looks where the brain missed or turned early, retrains and keeps the best
     round until the targets are met (meta mastery=1) or the round budget ends. The hidden
     worker starts another self-training run with a new seed every [sweep] selfTrainSec
     seconds while mastery=0 ([sweep] selfTrain=1, selfRounds=4).

v2.0.0 tokenized sweep brain
---------------------------
 16. The sweep brain is a tokenized neural network (schema 3, lib\nxai_sweep_learn.ahk): the
     tokenizer turns the view into 12 tokens (9 patch tokens, near, cov, trend), the model
     maps each of the 47 token ids to a learned 3-number embedding and runs the embeddings
     plus 7 dense look features through a 10-unit tanh hidden layer to P(edge) (592
     weights). tools\nxai_sweep_train.ahk trains it with backpropagation on generated
     field-simulation looks plus real look rows from settings\nxai_sweep.log, then runs the
     self-play mining loop above. The watch uses the same sample for its edge and cruise
     decisions (or the fixed rules when useModel=0 or no schema-3 model is loaded).
 17. Safer walking (v2.0.0): the calibration feeler and the lost-field search use short
     1-tile moves instead of 2/4/6-tile blind walks, and the table fallback is gone. When
     the sensor cannot see the field edges, the watch stops the cycle instead of walking
     blind into walls. The macro's NxAI gather flow walks back to the hive with the bag full;
     the next gather cycle always resets by menu so field paths start at the correct spawn
     position and camera direction. Two failed sweep starts in a row write
     settings\xai_sweep_stop.flag, and the main gather loop stops that gather cycle at once
     instead of retrying the sweep every few seconds.

v2.1.0 active sweep
------------------
 18. The watch moves more and gives up less (v2.1.0):
     - cruise (model key [sweep] cruiseTiles, default now 3) also runs when the fixed rule
       says the player is clearly inside the field (near >= 0.05, cov >= 0.03, near >= 72 %
       of the lane average, cov >= 55 % of the leg's best coverage) and the sweep brain only
       blocks it on a strong edge suspicion (P(edge) >= 0.50). Edge back-off covers at least
       cruiseTiles + 1 tiles, so a cruise step that lands past an edge still steps back onto
       the field;
     - calibration needs less flower colour (0.06 instead of 0.085) and the field-size
       sanity gate is wider (40 %..125 % + 3 tiles instead of 45 %..+ 2 tiles), so noisy
       live readings do not fail calibration at the arrival spot;
     - if calibration still fails, the watch undoes the calibration moves and tries nearby
       spots (3 tiles forward, back, left, right) before it stops with "field edges not
       visible";
     - a token chase in the sweep is capped at 3.5 s (was 6 s) before the edges are measured
       again. (v2.2.0 replaces this single short chase with the token-to-token chain below.)

v2.2.0 token-to-token priority
------------------------------
 19. Tokens come first (v2.2.0):
     - token checks run more often (model key [sweep] tokenMinMs, default now 500 ms, was
       1000 ms); the cheap colour prescan still runs first and the full scan only when
       token-coloured pixels are seen;
     - a pending token starts a token-to-token chain (lib\nxai_collect.ahk,
       NxAI_CollectTokenChain): the watch walks to the token, then at once looks for the
       next visible token and walks to it, until no token is visible, the field leash
       stops it, or [sweep] tokenChainMax tokens (default 6) / [sweep] tokenChainMs total
       budget (default 9000 ms) is reached. The spot of the token just reached is ignored
       for the next look, so a token that is still fading out is not counted twice;
     - the chain counts its reached tokens (st.tokens, sweep log line), a token-interrupted
       leg is not counted as a finished stripe, and the sweep goes on after one
       re-calibration. Token interruptions no longer end the sweep after 4 runs: up to 10
       re-calibrations are allowed per sweep (lost-field recoveries stay capped at 4);
     - the gather loop token interrupt (submacros\nexa_macro.ahk, non-sweep patterns) also
       uses the chain: it collects visible tokens back to back before the walk pattern
       resumes.

v3.0.0 web-trained sweep brain
-----------------------------
 20. The sweep brain (schema 3, same 592-weight token MLP in the watch) is now trained on
     the real tile shapes of the fields researched from the community wiki (lib\nxai_knowledge.ini
     [fieldinfo] -> tools\nxai_sweep_train.ahk, +-1.6 tile jitter for measurement error).
     The watch code and the fixed-rule fallback are unchanged. The hidden worker retrains
     the brain after each research refresh (NxSw_WebTrainDue), so new or resized game
     fields end up in its training shapes. This is web-shaped simulation training, not
     real game screenshots; see NXAI.md v3.0.0.

Pattern API:
  NxAI_SweepStart(fieldName, fwdKey, backKey, leftKey, rightKey, lenBase, step, startLoc := "") -> 1 watching, 0 off
  NxAI_SweepRun(reps, lenBase, step)  -> 1 handled, 0 stopped by fail-safe, -1 watch not active
  NxAI_SweepWatchOn()  -> 1 when NxAI Enabled + SweepWatch setting are on
*/

; Maximum size of settings\nxai_sweep.log before it restarts. Look rows are harvested into
; settings\nxai_sweep_samples.tsv by the main script / hidden worker well before that.
nxS_LogMaxBytes() => 300000

; Appends one line to settings\nxai_sweep.log. The walk script that runs the pattern has no
; status log (NxAI_Log is a no-op there), so the watch keeps a small text log for live
; diagnosis. Never throws.
NxAI_SweepLog(msg) {
	try {
		path := A_WorkingDir "\settings\nxai_sweep.log"
		try {
			if (FileExist(path) && FileGetSize(path) > nxS_LogMaxBytes())
				FileDelete path
		} catch {
		}
		FileAppend FormatTime(, "MM-dd HH:mm:ss") " " msg "`r`n", path, "UTF-8"
	} catch {
	}
}

; Appends one labelled sweep look row to settings\nxai_sweep.log (schema 3). The rows are the
; training data for the sweep brain (harvested by lib\nxai_sweep_bgtrain.ahk).
; Format: "<MM-dd HH:mm:ss> row<TAB>label<TAB>tok1..tok12<TAB>d1..d7"
; (label 1 = edge, 0 = not edge; tokens and dense values = the model input sample).
; Returns 1 when written. Never throws.
NxAI_SweepLogRow(sample, y) {
	if !IsObject(sample) || !HasProp(sample, "tok") || !HasProp(sample, "dense")
		return 0
	if sample.tok.Length < NxSw_SeqLen() || sample.dense.Length < NxSw_DenseCount()
		return 0
	label := (y = 1) ? 1 : 0
	try {
		path := A_WorkingDir "\settings\nxai_sweep.log"
		try {
			if (FileExist(path) && FileGetSize(path) > nxS_LogMaxBytes())
				FileDelete path
		} catch {
		}
		line := FormatTime(, "MM-dd HH:mm:ss") " row`t" label
		i := 1
		while (i <= NxSw_SeqLen()) {
			line .= "`t" Integer(sample.tok[i])
			i += 1
		}
		i := 1
		while (i <= NxSw_DenseCount()) {
			line .= "`t" Format("{:.4f}", sample.dense[i] + 0)
			i += 1
		}
		FileAppend line "`r`n", path, "UTF-8"
		return 1
	} catch {
		return 0
	}
}

; Current Roblox client rectangle as text for the sweep log ("?" when unknown).
nxS_RectText() {
	global windowX, windowY, windowWidth, windowHeight
	try {
		if IsSet(windowWidth) && IsSet(windowHeight) && IsSet(windowX) && IsSet(windowY)
			return windowX "," windowY " " windowWidth "x" windowHeight
	} catch {
	}
	return "?"
}

nxS_Cfg() {
	static cfg := ""
	if IsObject(cfg)
		return cfg
	c := {}
	c.backoff := nxS_ModelNum("backoff", 4)
	c.tokenMs := nxS_ModelNum("tokenMinMs", 500)
	c.cruise := nxS_ModelNum("cruiseTiles", 3)
	c.chainMs := nxS_ModelNum("tokenChainMs", 9000)
	c.chainMax := nxS_ModelNum("tokenChainMax", 6)
	c.useModel := (nxS_ModelNum("useModel", 1) != 0) ? 1 : 0
	c.backoff := Max(2, Min(6, Round(c.backoff)))
	c.cruise := Max(1, Min(4, Round(c.cruise)))
	c.tokenMs := Max(300, Round(c.tokenMs))
	c.chainMs := Max(1500, Min(20000, Round(c.chainMs)))
	c.chainMax := Max(1, Min(12, Round(c.chainMax)))
	return cfg := c
}

nxS_ModelNum(key, def) {
	try {
		v := NxAI_Model("sweep", key, def)
		return IsNumber(v) ? v + 0 : def
	} catch {
		return def
	}
}

; Session state shared by start and run (one pattern cycle).
nxS_Session() {
	static st := ""
	if IsObject(st)
		return st
	return st := {active: 0, field: "", keys: Map(), baseLen: 0, step: 0
		, fieldW: 0, fieldH: 0, startLoc: "", limitLong: 12, limitLat: 12
		, roll: [], sensePeak: 0, nearPeak: 0, fails: 0, probes: 0, tokenAt: 0, pendingToken: 0
		, tokens: 0, edges: 0, reason: "", maxStripes: 0, lastSense: "", cruise: 1
		, useModel: 0, rowsLogged: 0, failStreak: 0
		, probeErr: "", loggedProbe: 0, loggedErr: 0}
}

; Returns 1 when the sweep screen watch is switched on (NxAI enabled and SweepWatch setting on).
NxAI_SweepWatchOn() {
	try {
		if !NxAI_Enabled()
			return 0
		return (NxAI_Get("SweepWatch", "1") != 0) ? 1 : 0
	} catch {
		return 0
	}
}

; Starts a sweep watch session for one pattern cycle. Returns 1 when watching is active.
; keys: movement keys for forward/back/left/right as the pattern uses them (TCFBKey, AFCFBKey, TCLRKey, AFCLRKey).
; startLoc: FieldSprinklerLoc setting ("Center", "Upper Left", ...) for the table fallback.
NxAI_SweepStart(fieldName, fwdKey, backKey, leftKey, rightKey, lenBase, step, startLoc := "") {
	st := nxS_Session()
	if (st.field != fieldName)
		st.failStreak := 0
	st.active := 0, st.field := fieldName, st.baseLen := lenBase + 0, st.step := step + 0
	st.startLoc := startLoc
	st.fieldW := 0, st.fieldH := 0
	try {
		info := NxAI_FieldInfo(fieldName)
		if IsObject(info) {
			st.fieldW := info["w"] + 0, st.fieldH := info["h"] + 0
		}
	}
	st.roll := [], st.sensePeak := 0, st.nearPeak := 0, st.fails := 0, st.probes := 0, st.rowsLogged := 0
	st.tokenAt := A_TickCount - 5000, st.pendingToken := 0, st.tokens := 0, st.edges := 0, st.reason := ""
	st.maxStripes := 0, st.lastSense := ""
	st.useModel := (nxS_Cfg().useModel != 0 && NxSw_Ready()) ? 1 : 0
	st.keys := Map()
	st.keys["fwd"] := fwdKey, st.keys["back"] := backKey, st.keys["left"] := leftKey, st.keys["right"] := rightKey
	if !NxAI_SweepWatchOn() {
		NxAI_SweepLog("start: field=" fieldName " watch=off (NxAI disabled or SweepWatch off)")
		return 0
	}
	if (fwdKey = "" || backKey = "" || leftKey = "" || rightKey = "") {
		NxAI_SweepLog("start: field=" fieldName " watch=off (move keys missing)")
		return 0
	}
	st.active := 1
	NxAI_SweepLog("start: field=" fieldName " dims=" st.fieldW "x" st.fieldH " keys=" fwdKey "/" backKey "/" leftKey "/" rightKey " len=" st.baseLen " step=" st.step " startLoc=" st.startLoc " model=" (st.useModel ? "learned" : "rules") " rect=" nxS_RectText())
	return 1
}

; ---------------------------------------------------------------------------
; Pure controller helpers (no screen, no Send)
; ---------------------------------------------------------------------------

nxS_Opposite(st, key) {
	if (key = st.keys["fwd"])
		return st.keys["back"]
	if (key = st.keys["back"])
		return st.keys["fwd"]
	if (key = st.keys["left"])
		return st.keys["right"]
	if (key = st.keys["right"])
		return st.keys["left"]
	return ""
}

; Takes one sense reading from probeFn with up to 3 capture tries. Returns a sense object
; {near, cov, centerOnField, onField} or 0 when capture failed 3 times.
nxS_Sense(st, probeFn) {
	loop 3 {
		raw := ""
		try raw := probeFn.Call()
		catch
			raw := ""
		if IsObject(raw) && HasProp(raw, "near") {
			st.fails := 0
			st.probes += 1
			s := {near: raw.near + 0, cov: HasProp(raw, "cov") ? raw.cov + 0 : 0
				, patches: (HasProp(raw, "patches") && IsObject(raw.patches)) ? raw.patches : []
				, centerOnField: (HasProp(raw, "centerOnField") && raw.centerOnField) ? 1 : 0
				, onField: (HasProp(raw, "onField") && raw.onField) ? 1 : 0}
			st.lastSense := s
			return s
		}
		st.fails += 1
	}
	return 0
}

; Averages n valid readings at the same spot. Returns 0 when no reading worked.
nxS_ProbeAvg(st, probeFn, n := 1) {
	sumN := 0, sumC := 0, got := 0, last := ""
	loop n {
		s := nxS_Sense(st, probeFn)
		if !IsObject(s)
			break
		sumN += s.near, sumC += s.cov, got += 1, last := s
	}
	if (got = 0)
		return 0
	return {near: sumN / got, cov: sumC / got, centerOnField: last.centerOnField, onField: last.onField}
}

nxS_UpdateSense(st, s) {
	p := Max(s.near, s.cov)
	if (p > st.sensePeak)
		st.sensePeak := p
	if (s.near > st.nearPeak)
		st.nearPeak := s.near + 0
}

nxS_PushRoll(st, near) {
	st.roll.Push(near + 0)
	if (st.roll.Length > 12)
		st.roll.RemoveAt(1)
}

nxS_RollAvg(st) {
	if (st.roll.Length = 0)
		return 0
	sum := 0
	for v in st.roll
		sum += v
	return sum / st.roll.Length
}

nxS_Move(key, tiles, moveFn) {
	if (key = "" || tiles <= 0)
		return 1
	ok := 0
	try ok := moveFn.Call(key, tiles)
	catch
		ok := 0
	return ok ? 1 : 0
}

; Collects the token that the last probe marked as pending. Returns 1 when a token run ran.
nxS_TakePendingToken(st, tokenFn, res) {
	global NxAI_LastChainTokens
	if !st.pendingToken
		return 0
	st.pendingToken := 0
	collected := 0
	if IsObject(tokenFn) {
		try collected := tokenFn.Call()
		catch
			collected := 0
	}
	if !collected
		return 0
	; v2.2.0: token-to-token chain. Count the tokens the chain reached in this run, not only one.
	st.tokens += 1
	if (IsSet(NxAI_LastChainTokens) && IsNumber(NxAI_LastChainTokens) && NxAI_LastChainTokens > 1)
		st.tokens += Integer(NxAI_LastChainTokens) - 1
	st.tokenAt := A_TickCount
	res.token := 1
	return 1
}

; Returns "near", "cov" or "" for the kind of edge this reading looks like.
; near rule (local baseline): near flowers below 32 % of the rolling average on this leg.
; cov rule: whole-frame flowers below 18 % of the best coverage seen on this leg
;           (for very sparse fields and corners).
nxS_EdgeKind(st, s, walked, covPeak, avgNear) {
	if (walked >= 2) {
		if (avgNear >= 0.02 && st.roll.Length >= 1 && s.near <= Max(0.010, avgNear * 0.32))
			return "near"
		; No local near baseline and both signals are almost zero: sensor is off the field.
		if (avgNear < 0.02 && s.near <= 0.030 && s.cov <= 0.030)
			return "nearAbs"
	}
	if (walked >= 3 && covPeak >= 0.04) {
		if (s.cov <= Max(0.018, covPeak * 0.18))
			return "cov"
	}
	return ""
}

; Confirms an edge suspicion with a second capture at the same spot.
; Returns 1 (confirmed), 0 (noise, use s2), -1 (capture failed).
nxS_ConfirmEdge(st, kind, avgNear, covPeak, probeFn, &s2) {
	s2 := nxS_Sense(st, probeFn)
	if !IsObject(s2)
		return -1
	nxS_UpdateSense(st, s2)
	if (kind = "near")
		return (s2.near <= Max(0.016, avgNear * 0.42)) ? 1 : 0
	if (kind = "nearAbs")
		return (s2.near <= 0.035 && s2.cov <= 0.035) ? 1 : 0
	return (s2.cov <= Max(0.024, covPeak * 0.24)) ? 1 : 0
}

; Builds the model input sample {tok, dense} for one look (NxSw_Sample, lib\nxai_sweep_learn.ahk).
nxS_Look(st, s, walked, limit, step, avgNear, covPeak) {
	return NxSw_Sample(s.near, s.cov, HasProp(s, "patches") ? s.patches : [], avgNear, covPeak, st.roll.Length)
}

; Saves one labelled look row into the sweep log (1 = edge, 0 = not edge) for the sweep brain.
nxS_EmitRow(st, feat, y) {
	if !IsObject(feat)
		return 0
	if NxAI_SweepLogRow(feat, y) {
		st.rowsLogged += 1
		return 1
	}
	return 0
}

; Confident "not an edge" auto label for a non-candidate look: the flower signal must be
; clearly above the edge levels. Unsure looks are not saved.
nxS_InteriorLabel(s, avgNear, covPeak) {
	nearHigh := (avgNear >= 0.02) ? (s.near >= Max(0.10, avgNear * 0.60)) : (s.near >= 0.10)
	if !nearHigh
		return 0
	if (covPeak >= 0.04 && s.cov < Max(0.06, covPeak * 0.50))
		return 0
	return 1
}

; Walks up to limit tiles in dirKey while watching.
; Seeds the local baseline at the start spot, reusing the last reading when it was taken at
; this exact spot (no capture). If no field colour is visible at the seed spot, returns
; outside=1 without moving (the controller searches for the field).
; Adaptive cruise (v1.7.0, v1.8.0 learned look decision): moves [sweep] cruiseTiles tiles per
; look only while the sweep brain says the spot is safely inside the field (P(edge) <=
; cruiseMax) with at least 5 tiles left on the leg; without a model the fixed near/rolling-
; average rule decides. Near the expected edge it moves 1 tile per look, so edges keep 1-tile
; precision. Every edge candidate is confirmed with a second capture, then it backs off one
; tile at a time (up to [sweep] backoff tiles, default 4) until the flower signal recovers.
; Edge decision (v1.8.0): with the sweep brain loaded the edge candidate is P(edge) >=
; minProb; without a model the fixed relative rule (nxS_EdgeKind) runs.
; Returns {walked, edge, token, aborted, limitHit, outside}.
nxS_Leg(st, dirKey, limit, probeFn, moveFn, tokenFn, allowToken := 1) {
	res := {walked: 0, edge: 0, token: 0, aborted: 0, limitHit: 0, outside: 0}
	opp := nxS_Opposite(st, dirKey)
	walked := 0
	st.roll := []
	s0 := IsObject(st.lastSense) ? st.lastSense : nxS_Sense(st, probeFn)
	if !IsObject(s0) {
		res.aborted := 1, st.reason := "screen capture failed"
		return res
	}
	if (allowToken && nxS_TakePendingToken(st, tokenFn, res))
		return res
	nxS_UpdateSense(st, s0)
	if (Max(s0.near, s0.cov) < 0.012) {
		res.outside := 1
		return res
	}
	nxS_PushRoll(st, s0.near)
	covPeak := s0.cov
	sCur := s0
	lastStep := 0
	loop {
		if (walked >= limit) {
			res.limitHit := 1
			break
		}
		; Step choice: 1 tile by default; cruiseTiles while the look model (or the fixed rule
		; when no sweep model is loaded / useModel=0) says the spot is safely inside the field.
		step := 1
		remain := limit - walked
		if (st.cruise >= 2 && walked >= 1) {
			avgNow := nxS_RollAvg(st)
			; clearly inside the field: flowers around the player, a steady lane signal and
			; nearly the best coverage of this leg (so the step slows to 1 tile near an edge)
			strongIn := (sCur.near >= 0.05 && sCur.cov >= 0.03 && sCur.near >= avgNow * 0.72 && sCur.cov >= covPeak * 0.55) ? 1 : 0
			cruiseOK := 0
			if (st.useModel) {
				pC := -1
				try pC := NxSw_Prob(nxS_Look(st, sCur, walked, limit, lastStep, avgNow, covPeak))
				if (pC >= 0)
					cruiseOK := (pC <= NxSw_CruiseMax() || (strongIn && pC < 0.50)) ? 1 : 0
				else
					cruiseOK := strongIn
			} else
				cruiseOK := strongIn
			if (cruiseOK && remain >= 5)
				step := Min(st.cruise, remain - 3)
		}
		if (step > remain)
			step := remain
		st.lastSense := ""
		if !nxS_Move(dirKey, step, moveFn) {
			res.aborted := 1, st.reason := "move key failed"
			break
		}
		walked += step
		lastStep := step
		s := nxS_Sense(st, probeFn)
		if !IsObject(s) {
			res.aborted := 1, st.reason := "screen capture failed"
			break
		}
		nxS_UpdateSense(st, s)
		if (allowToken && nxS_TakePendingToken(st, tokenFn, res))
			break
		covPeak := Max(covPeak, s.cov)
		avgNear := nxS_RollAvg(st)
		feat := ""
		try feat := nxS_Look(st, s, walked, limit, lastStep, avgNear, covPeak)
		; v1.8.0: with the learned sweep brain loaded, the model makes the edge decision; the
		; fixed rule is the fallback when no model is loaded or useModel=0.
		kind := ""
		pEdge := -1
		if (st.useModel && IsObject(feat)) {
			try pEdge := NxSw_Prob(feat)
			if (pEdge >= 0) {
				if (walked >= 1 && pEdge >= NxSw_EdgeMin())
					kind := "model"
			} else
				kind := nxS_EdgeKind(st, s, walked, covPeak, avgNear)
		} else
			kind := nxS_EdgeKind(st, s, walked, covPeak, avgNear)
		if (kind != "") {
			s2 := ""
			conf := -1
			if (kind = "model") {
				; second capture at the same spot must also reach the edge threshold
				s2 := nxS_Sense(st, probeFn)
				if IsObject(s2) {
					nxS_UpdateSense(st, s2)
					p2 := -1
					try p2 := NxSw_Prob(nxS_Look(st, s2, walked, limit, lastStep, avgNear, Max(covPeak, s2.cov)))
					conf := (p2 >= NxSw_EdgeMin()) ? 1 : 0
				}
			} else
				conf := nxS_ConfirmEdge(st, kind, avgNear, covPeak, probeFn, &s2)
			if (conf < 0) {
				res.aborted := 1, st.reason := "screen capture failed"
				break
			}
			; training row for the sweep brain: confirmed edge = 1, false alarm = 0
			nxS_EmitRow(st, feat, (conf = 1) ? 1 : 0)
			if (conf = 1) {
				res.edge := 1, st.edges += 1
				; Adaptive back-off: step inside up to 4 tiles until the flower signal recovers
				; to a fixed share of the best field reading (not just the local lane average).
				maxBo := Max(Max(2, Integer(nxS_Cfg().backoff)), st.cruise + 1)
				loop maxBo {
					if (walked <= 0 || opp = "")
						break
					st.lastSense := ""
					if !nxS_Move(opp, 1, moveFn) {
						res.aborted := 1, st.reason := "move key failed"
						break
					}
					walked -= 1
					sb := nxS_Sense(st, probeFn)
					if !IsObject(sb) {
						res.aborted := 1, st.reason := "screen capture failed"
						break
					}
					nxS_UpdateSense(st, sb)
					if (allowToken && nxS_TakePendingToken(st, tokenFn, res))
						break
					recov := 0
					if (kind = "near" || kind = "nearAbs" || kind = "model") {
						tgt := Max(0.035, Min(avgNear * 0.85, st.nearPeak * 0.42))
						recov := (sb.near >= tgt)
					} else {
						recov := (sb.cov >= Max(0.035, covPeak * 0.50))
					}
					if recov
						break
				}
				break
			}
			; false alarm: use the second reading and keep walking
			covPeak := Max(covPeak, s2.cov)
			nxS_PushRoll(st, s2.near)
			sCur := s2
			continue
		}
		; No edge candidate: save a training row when the look is clearly inside the field.
		if nxS_InteriorLabel(s, avgNear, covPeak)
			nxS_EmitRow(st, feat, 0)
		nxS_PushRoll(st, s.near)
		sCur := s
	}
	res.walked := walked
	return res
}

; Side-step: a leg with limit = tiles. On a side edge the leg backs off; the next side-step
; must go in the opposite direction, so the return value flips dir.
nxS_SideStep(st, latKey, tiles, probeFn, moveFn, tokenFn, allowToken := 1) {
	r := nxS_Leg(st, latKey, tiles, probeFn, moveFn, tokenFn, allowToken)
	return {moved: r.walked, edge: r.edge, token: r.token, aborted: r.aborted, limitHit: r.limitHit
		, outside: r.outside, flipped: r.edge ? 1 : 0, dir: r.edge ? nxS_Opposite(st, latKey) : latKey}
}

; True when a reading shows flowers around the player (near band), so the feeler can measure
; edges from this spot. A spot just outside the field that only sees flowers far ahead
; (cov > 0, near = 0) is not accepted: walking from there cannot find the edge.
nxS_NearFlowers(s) {
	if !IsObject(s)
		return 0
	return (s.near >= 0.020 || (s.near >= 0.010 && s.cov >= 0.05)) ? 1 : 0
}

; Short, safe search for the field when a leg starts with no field colour in view.
; First tries 1 tile along hintKey, then 1 and 2 tiles in each direction (and walks back
; after a miss). No blind 4/6-tile walks, so the character stays near the field.
; Returns 1 and stops on the first spot with flowers around the player again.
nxS_Recover(st, probeFn, moveFn, hintKey := "") {
	; First try the likely way back (opposite of the last movement direction).
	if (hintKey != "") {
		st.lastSense := ""
		if !nxS_Move(hintKey, 1, moveFn)
			return 0
		s := nxS_Sense(st, probeFn)
		if IsObject(s) {
			nxS_UpdateSense(st, s)
			if nxS_NearFlowers(s)
				return 1
		}
		st.lastSense := ""
		if !nxS_Move(nxS_Opposite(st, hintKey), 1, moveFn)
			return 0
	}
	keys := [st.keys["fwd"], st.keys["back"], st.keys["left"], st.keys["right"]]
	for dist in [1, 2] {
		for k in keys {
			st.lastSense := ""
			if !nxS_Move(k, dist, moveFn)
				return 0
			s := nxS_Sense(st, probeFn)
			if IsObject(s) {
				nxS_UpdateSense(st, s)
				if nxS_NearFlowers(s)
					return 1
			}
			st.lastSense := ""
			if !nxS_Move(nxS_Opposite(st, k), dist, moveFn)
				return 0
		}
	}
	return 0
}

; ---------------------------------------------------------------------------
; Calibration
; ---------------------------------------------------------------------------

; Movement logging (used during calibration so a fallback can undo every move).
nxS_LogMove(logArr, key, tiles, moveFn) {
	if (tiles <= 0)
		return 1
	ok := nxS_Move(key, tiles, moveFn)
	if ok && IsObject(logArr)
		logArr.Push([key, tiles])
	return ok
}

nxS_MakeLogMove(logArr, moveFn) {
	return (key, tiles) => nxS_LogMove(logArr, key, tiles, moveFn)
}

nxS_UndoMoves(st, logArr, moveFn) {
	st.lastSense := ""
	ok := 1
	loop logArr.Length {
		item := logArr[logArr.Length - A_Index + 1]
		if !nxS_Move(nxS_Opposite(st, item[1]), item[2], moveFn) {
			ok := 0
			break
		}
	}
	return ok
}

; Finds the field edges along one axis: a 1-tile feeler compares both sides, then leg 1
; walks to the inward edge, leg 2 walks across to the opposite edge. Ends at the outward
; edge (inside). Returns {ok, blind, aborted, inward, outward, span}.
nxS_CalibrateAxis(st, keyA, keyB, limit, probeFn, moveFn, logArr) {
	res := {ok: 0, blind: 0, aborted: 0, inward: keyA, outward: keyB, span: 0}
	mvLog := nxS_MakeLogMove(logArr, moveFn)
	st.roll := []
	s0 := nxS_ProbeAvg(st, probeFn, 2)
	if !IsObject(s0) {
		res.aborted := 1, st.reason := "screen capture failed"
		return res
	}
	nxS_UpdateSense(st, s0)
	if (Max(s0.near, s0.cov) < 0.02) {
		res.blind := 1
		return res
	}
	feel := 1
	st.lastSense := ""
	if !nxS_Move(keyA, feel, mvLog) {
		res.aborted := 1, st.reason := "move key failed"
		return res
	}
	sA := nxS_ProbeAvg(st, probeFn, 2)
	if !IsObject(sA) {
		res.aborted := 1, st.reason := "screen capture failed"
		return res
	}
	nxS_UpdateSense(st, sA)
	st.lastSense := ""
	if !nxS_Move(keyB, feel * 2, mvLog) {
		res.aborted := 1, st.reason := "move key failed"
		return res
	}
	sB := nxS_ProbeAvg(st, probeFn, 2)
	if !IsObject(sB) {
		res.aborted := 1, st.reason := "screen capture failed"
		return res
	}
	nxS_UpdateSense(st, sB)
	; No flowers around the player at any feeler spot (only a weak far view of the field):
	; this spot is outside the field. Do not walk a whole leg from here; the caller undoes
	; the feeler moves and stops the cycle.
	if (Max(s0.near, sA.near, sB.near) < 0.008) {
		res.blind := 1
		return res
	}
	; Too little flower signal to read edges reliably: stop calibration (calibration moves
	; are undone by the caller, so this only costs the small feeler moves). v2.1.0: 0.06
	; (was 0.085), so sparse or dim live views can still be calibrated.
	if (Max(s0.near, s0.cov, sA.near, sA.cov, sB.near, sB.cov) < 0.06) {
		res.blind := 1
		return res
	}
	; The side with more flowers (near weighted higher than whole-frame) is inward.
	scoreA := sA.near + 0.08 * sA.cov
	scoreB := sB.near + 0.08 * sB.cov
	if (scoreA >= scoreB)
		inward := keyA, outward := keyB
	else
		inward := keyB, outward := keyA
	res.inward := inward, res.outward := outward
	r1 := nxS_Leg(st, inward, limit, probeFn, mvLog, 0, 0)
	if (r1.aborted) {
		res.aborted := 1, st.reason := (st.reason != "" ? st.reason : "calibration stopped")
		return res
	}
	if (r1.outside || r1.limitHit) {
		res.blind := 1
		return res
	}
	r2 := nxS_Leg(st, outward, limit, probeFn, mvLog, 0, 0)
	if (r2.aborted) {
		res.aborted := 1, st.reason := (st.reason != "" ? st.reason : "calibration stopped")
		return res
	}
	if (r2.outside || r2.limitHit) {
		res.blind := 1
		return res
	}
	if (r2.walked < 5) {
		res.span := r2.walked
		res.blind := 1
		return res
	}
	res.span := r2.walked
	res.ok := 1
	return res
}

; Calibrates both axes and picks the longer axis for stripes.
; Returns {ok, blind, aborted, longKey, latKey, span, latSpan}.
nxS_CalibrateBoth(st, probeFn, moveFn, logArr) {
	res := {ok: 0, blind: 0, aborted: 0, longKey: "", latKey: "", span: 0, latSpan: 0}
	calF := nxS_CalibrateAxis(st, st.keys["fwd"], st.keys["back"], st.limitLong, probeFn, moveFn, logArr)
	if (calF.aborted) {
		res.aborted := 1
		return res
	}
	if (calF.blind) {
		res.blind := 1
		return res
	}
	calL := nxS_CalibrateAxis(st, st.keys["left"], st.keys["right"], st.limitLat, probeFn, moveFn, logArr)
	if (calL.aborted) {
		res.aborted := 1
		return res
	}
	if (calL.blind) {
		res.blind := 1
		return res
	}
	if (st.sensePeak < 0.085) {
		res.blind := 1
		return res
	}
	; Sanity gate with the field size table (either camera orientation). A collapsed or
	; clearly oversized measurement means the colour sensor cannot see the edges. v2.1.0:
	; wider limits (40 %..125 % + 3 tiles, was 45 %..+ 2 tiles) so noisy live spans do not
	; fail calibration; the sweep still stops every stripe at the real edge.
	if (st.fieldW >= 2 && st.fieldH >= 2) {
		fw := st.fieldW, fh := st.fieldH
		okDef := (calF.span >= 0.40 * fh && calF.span <= fh * 1.25 + 3 && calL.span >= 0.40 * fw && calL.span <= fw * 1.25 + 3)
		okSwp := (calF.span >= 0.40 * fw && calF.span <= fw * 1.25 + 3 && calL.span >= 0.40 * fh && calL.span <= fh * 1.25 + 3)
		if (!okDef && !okSwp) {
			res.blind := 1
			return res
		}
	}
	; Longer field side = stripe direction (fewest turns to cover the field).
	if (calL.span > calF.span + 1) {
		res.longKey := calL.inward
		res.latKey := calF.inward
		res.span := calL.span
		res.latSpan := calF.span
	} else {
		res.longKey := calF.inward
		res.latKey := calL.inward
		res.span := calF.span
		res.latSpan := calL.span
	}
	if (st.fieldW >= 2 && st.fieldH >= 2) {
		maxSide := Max(st.fieldW, st.fieldH)
		if (res.span > maxSide + 2)
			res.span := maxSide + 2
		if (res.latSpan > maxSide + 2)
			res.latSpan := maxSide + 2
	}
	res.ok := 1
	return res
}

; v2.1.0: tries nearby spots when calibration fails at the arrival spot (for example a
; corner or a spot just outside the field). Moves 3 tiles forward, back, left, right one at
; a time and calibrates from each spot that shows flowers around the player; walks back
; after a miss. Returns 1 when a spot calibrated (cal holds the result and the player stays
; where that calibration ended), -1 on a failed move or screen capture, 0 when no nearby
; spot worked (the player is back at the failed start spot).
nxS_CalibrateNearby(st, probeFn, moveFn, &cal) {
	dirs := [st.keys["fwd"], st.keys["back"], st.keys["left"], st.keys["right"]]
	dist := 3
	for k in dirs {
		if (k = "")
			continue
		st.lastSense := ""
		if !nxS_Move(k, dist, moveFn) {
			st.reason := "move key failed"
			return -1
		}
		pre := nxS_ProbeAvg(st, probeFn, 1)
		okSpot := 0
		if IsObject(pre) {
			nxS_UpdateSense(st, pre)
			okSpot := nxS_NearFlowers(pre)
		}
		if okSpot {
			trialLog := []
			cal := nxS_CalibrateBoth(st, probeFn, moveFn, trialLog)
			if cal.ok
				return 1
			if cal.aborted
				return -1
			st.lastSense := ""
			nxS_UndoMoves(st, trialLog, moveFn)
		}
		; back to the failed start spot, then try the next side
		st.lastSense := ""
		if !nxS_Move(nxS_Opposite(st, k), dist, moveFn) {
			st.reason := "move key failed"
			return -1
		}
	}
	return 0
}

; ---------------------------------------------------------------------------
; Main pure controller
; ---------------------------------------------------------------------------

; Runs one full closed-loop sweep. Returns an object summary:
;   {ok, aborted, blind, reason, stripes, span, latSpan, tokens, edges, tiles}
nxS_Run(st, maxStripes, probeFn, moveFn, tokenFn) {
	cfg := nxS_Cfg()
	res := {ok: 0, aborted: 0, blind: 0, reason: "", stripes: 0, span: 0, latSpan: 0, tokens: 0, edges: 0, tiles: 0}
	st.roll := [], st.sensePeak := 0, st.nearPeak := 0, st.fails := 0, st.probes := 0
	st.pendingToken := 0, st.tokens := 0, st.edges := 0, st.reason := "", st.lastSense := ""
	st.rowsLogged := 0
	st.cruise := cfg.cruise
	st.useModel := (cfg.useModel != 0 && NxSw_Ready()) ? 1 : 0
	if (st.baseLen < 4)
		st.baseLen := 4
	if (st.step < 1)
		st.step := 1
	stripes := Max(1, Integer(maxStripes))
	; Calibration can walk either axis: allow the larger field side via the stripe budget.
	st.limitLong := Max(Max(6, Round(st.baseLen + 4 * cfg.backoff)), Min(60, stripes * st.step + 4 * cfg.backoff))
	st.limitLat := st.limitLong

	; Precheck at the start spot: no field colour in view at all -> short safe search first.
	pre := nxS_ProbeAvg(st, probeFn, 2)
	if !IsObject(pre) {
		res.aborted := 1, res.reason := "screen capture failed"
		return res
	}
	nxS_UpdateSense(st, pre)
	st.pendingToken := 0
	if (Max(pre.near, pre.cov) < 0.02) {
		if !nxS_Recover(st, probeFn, moveFn, "") {
			res.aborted := 1, res.reason := "no field colour in view"
			return res
		}
		pre := nxS_ProbeAvg(st, probeFn, 2)
		if !IsObject(pre) || (Max(pre.near, pre.cov) < 0.02) {
			res.aborted := 1, res.reason := "no field colour in view"
			return res
		}
		nxS_UpdateSense(st, pre)
	}

	; Calibrate both axes. All moves are logged so a failed calibration can undo them.
	calLog := []
	cal := nxS_CalibrateBoth(st, probeFn, moveFn, calLog)
	if (cal.aborted) {
		res.aborted := 1, res.reason := (st.reason != "" ? st.reason : "calibration stopped")
		return res
	}
	if (!cal.ok) {
		if !nxS_UndoMoves(st, calLog, moveFn) {
			res.aborted := 1, res.reason := "move key failed"
			return res
		}
		st.pendingToken := 0
		; v2.1.0: the arrival spot can be a corner or just outside the field. Try nearby
		; spots (3 tiles each way) before stopping, so one bad spot does not end the cycle.
		nearRes := nxS_CalibrateNearby(st, probeFn, moveFn, &cal)
		if (nearRes < 0) {
			res.aborted := 1, res.reason := (st.reason != "" ? st.reason : "calibration stopped")
			return res
		}
		if (!nearRes) {
			res.aborted := 1, res.reason := "field edges not visible"
			return res
		}
	}
	longKey := cal.longKey, latKey := cal.latKey, latKey0 := cal.latKey
	span := cal.span, latSpan := cal.latSpan
	; Dead-reckoned lateral position: 0 = lateral edge where calibration ended,
	; latSpan = the other edge. Side-steps are clamped to [0, latSpan], so the sweep
	; can never walk away from the field sideways even if the sensor misses a side edge.
	latPos := 0
	res.span := span, res.latSpan := latSpan
	recalCount := 0, lostCount := 0

	loop {
		needCal := 0, lostFlag := 0, lostHint := ""
		while (res.stripes < stripes && !res.aborted && !needCal && !lostFlag) {
			r := nxS_Leg(st, longKey, span, probeFn, moveFn, tokenFn, 1)
			if (r.aborted) {
				res.aborted := 1, res.reason := st.reason
				break
			}
			if (r.outside) {
				lostFlag := 1, lostHint := nxS_Opposite(st, latKey)
				break
			}
			res.tiles += r.walked
			if (r.token) {
				; v2.2.0: a token run interrupted this leg (also directly at the leg start), so it
				; is not a finished stripe; the sweep goes on after the token recalibration.
				needCal := 1
				break
			}
			res.stripes += 1
			if (res.stripes >= stripes)
				break
			; Side-step to the next lane within the measured lateral span.
			stepDone := 0, attempts := 0
			while (!stepDone && !res.aborted && !needCal && !lostFlag) {
				attempts += 1
				sign := (latKey = latKey0) ? 1 : -1
				room := (sign > 0) ? (latSpan - latPos) : latPos
				if (room < 1) {
					latKey := nxS_Opposite(st, latKey)
					sign := -sign
					room := (sign > 0) ? (latSpan - latPos) : latPos
				}
				if (room < 1) {
					res.aborted := 1, res.reason := "no lateral room"
					break
				}
				lim := Min(st.step, Floor(room))
				if (lim < 1) {
					latKey := nxS_Opposite(st, latKey)
					if (attempts >= 2) {
						res.aborted := 1, res.reason := "no lateral room"
						break
					}
					continue
				}
				ss := nxS_SideStep(st, latKey, lim, probeFn, moveFn, tokenFn, 1)
				if (ss.aborted) {
					res.aborted := 1, res.reason := st.reason
					break
				}
				if (ss.outside) {
					lostFlag := 1, lostHint := nxS_Opposite(st, longKey)
					break
				}
				res.tiles += ss.moved
				latPos += sign * ss.moved
				if (latPos < 0)
					latPos := 0
				if (latPos > latSpan)
					latPos := latSpan
				if (ss.token) {
					needCal := 1
					break
				}
				if (ss.flipped)
					latKey := ss.dir
				if (latPos <= 0 || latPos >= latSpan)
					latKey := nxS_Opposite(st, latKey)
				; No lateral progress: try once more so the next stripe is a new lane.
				if (ss.moved >= 1 || attempts >= 2) {
					stepDone := 1
				} else if !ss.flipped {
					latKey := nxS_Opposite(st, latKey)
				}
			}
			if (res.aborted || needCal || lostFlag)
				break
			longKey := nxS_Opposite(st, longKey)
		}
		if (res.aborted || (!needCal && !lostFlag) || res.stripes >= stripes)
			break
		; v2.2.0: token-to-token chains interrupt the sweep more often (up to 10
		; re-calibrations); lost-field recoveries stay capped at 4, and a 10th
		; interruption ends the sweep.
		if (lostFlag) {
			lostCount += 1
			if (lostCount > 4) {
				res.aborted := 1, res.reason := "lost field"
				break
			}
		} else if (recalCount >= 10) {
			break
		}
		recalCount += 1
		if (lostFlag) {
			if !nxS_Recover(st, probeFn, moveFn, lostHint) {
				res.aborted := 1, res.reason := "lost field"
				break
			}
			st.pendingToken := 0
		}
		; A token run moved the player, or the field was found again: measure the edges again.
		st.roll := []
		calLog2 := []
		cal2 := nxS_CalibrateBoth(st, probeFn, moveFn, calLog2)
		if (cal2.aborted) {
			res.aborted := 1, res.reason := (st.reason != "" ? st.reason : "calibration stopped")
			break
		}
		if (!cal2.ok) {
			; A token can sit just over the edge. Find the field colour again, calibrate once
			; more, and stop on the field (not off it) when that also fails.
			if nxS_Recover(st, probeFn, moveFn, nxS_Opposite(st, longKey)) {
				st.roll := []
				calLog3 := []
				cal2 := nxS_CalibrateBoth(st, probeFn, moveFn, calLog3)
				if (cal2.aborted) {
					res.aborted := 1, res.reason := (st.reason != "" ? st.reason : "calibration stopped")
					break
				}
				if (!cal2.ok)
					try nxS_UndoMoves(st, calLog3, moveFn)
			} else {
				; no field colour around the post-token spot: undo the failed calibration moves
				try nxS_UndoMoves(st, calLog2, moveFn)
			}
			if (!cal2.ok) {
				res.aborted := 1, res.reason := "lost field after token"
				break
			}
		}
		longKey := cal2.longKey, latKey := cal2.latKey, latKey0 := cal2.latKey
		span := cal2.span, latSpan := cal2.latSpan
		latPos := 0
		res.span := span, res.latSpan := latSpan
	}
	res.tokens := st.tokens, res.edges := st.edges
	res.probes := st.probes
	res.ok := res.aborted ? 0 : 1
	return res
}

; ---------------------------------------------------------------------------
; Real wrappers: screen capture, Send/Walk, token collection
; ---------------------------------------------------------------------------

nxS_TokenMinScore() {
	minScore := 12
	try minScore := Number(NxAI_Model("scoring", "minScore", 12))
	try {
		cfgMin := NxAI_Get("MinScore", "")
		if (cfgMin != "" && IsNumber(cfgMin))
			minScore := cfgMin + 0
	}
	return minScore
}

; Real probe: one fast client grab (reusable DIB buffer, one BitBlt) feeds both the fast
; field sensor and the token prescan. When the prescan finds token-coloured pixels and the
; [sweep] tokenMinMs gap has passed, the full token scan runs straight on the DIB pixels
; (no bitmap copy, no extra capture). (v1.7.0)
nxS_ProbeScreen(st, minScore, tokMinMs) {
	dib := 0
	try dib := NxAI_ClientDib()
	if !IsObject(dib) {
		st.probeErr := (IsSet(NxAI_LastCaptureErr) && NxAI_LastCaptureErr != "") ? NxAI_LastCaptureErr : "no client buffer"
		if !st.loggedErr {
			st.loggedErr := 1
			NxAI_SweepLog("look failed: " st.probeErr " rect=" nxS_RectText())
		}
		return 0
	}
	sense := 0
	t0 := A_TickCount
	try {
		s := NxAI_SweepSenseMem(dib["bits"], dib["w"], dib["h"], dib["stride"], st.field)
		if IsObject(s)
			sense := {near: s.near, cov: s.cov, centerOnField: s.centerOnField, onField: s.onField, patches: s.patches}
		if IsObject(sense) {
			if !st.loggedProbe {
				st.loggedProbe := 1
				NxAI_SweepLog("look: near=" Round(sense.near, 3) " cov=" Round(sense.cov, 3) " client=" dib["w"] "x" dib["h"] " in " (A_TickCount - t0) " ms")
			}
			if st.pendingToken = 0 && (A_TickCount - st.tokenAt >= tokMinMs) {
				if (NxAI_Get("CollectTokens", "1") != 0) {
					; A token check runs at most every tokenMinMs (not on every look): first the cheap
					; colour prescan (~15-25 ms); the full token scan (~100-150 ms) runs only when
					; the prescan finds token-coloured pixels.
					st.tokenAt := A_TickCount
					if NxAI_TokenMaybeMem(dib["bits"], dib["w"], dib["h"], dib["stride"]) {
						tok := ""
						try tok := NxAI_BestTokenMem(dib["bits"], dib["w"], dib["h"], dib["stride"])
						if IsObject(tok) && tok.HasProp("score") && tok.score >= minScore && tok.score > 0
							st.pendingToken := 1
					}
				}
			}
		}
	} catch as e {
		st.probeErr := e.Message " (line " e.Line ")"
		sense := 0
	}
	if !IsObject(sense) && !st.loggedErr {
		st.loggedErr := 1
		NxAI_SweepLog("look failed: " (st.probeErr != "" ? st.probeErr : "field sensor returned nothing"))
	}
	return sense
}

nxS_SendMove(key, tiles) {
	static failLogs := 0
	if (key = "" || tiles <= 0)
		return 0
	ok := 0, err := ""
	try {
		Send "{" key " down}"
		Walk(tiles)
		ok := 1
	} catch as e {
		ok := 0, err := e.Message " (line " e.Line ")"
	}
	; always make sure the key is not left down
	try Send "{" key " up}"
	if !ok {
		if (failLogs < 3) {
			failLogs += 1
			NxAI_SweepLog("move failed: key=" key " tiles=" tiles " " err)
		}
	}
	return ok
}

nxS_CollectNow(st) {
	collected := 0
	; v2.2.0: token-to-token priority. The chain walks to the next visible token right after
	; a token is reached, until no token is visible, the field leash stops it, or the
	; [sweep] tokenChainMax tokens / tokenChainMs budget is reached.
	cfg := nxS_Cfg()
	try collected := NxAI_CollectTokenChain(cfg.chainMs, 0, st.field, cfg.chainMax)
	catch
		collected := 0
	st.tokenAt := A_TickCount
	return collected ? 1 : 0
}

NxAI_SweepMakeProbe(st, minScore, tokMinMs) {
	return () => nxS_ProbeScreen(st, minScore, tokMinMs)
}

; Cross-process stop request: the sweep watch writes settings\xai_sweep_stop.flag after
; two failed starts in a row. The main gather loop stops the current gather cycle within
; one second instead of retrying the sweep until the inactivity timeout. The main loop
; deletes the flag at gather start and when it reads it.
nxS_StopFlagPath() {
	return A_WorkingDir "\settings\xai_sweep_stop.flag"
}

nxS_StopFlagClear() {
	try FileDelete(nxS_StopFlagPath())
}

nxS_StopFlagSet(reason) {
	try {
		if FileExist(nxS_StopFlagPath())
			FileDelete(nxS_StopFlagPath())
	} catch {
	}
	try FileAppend((reason != "" ? reason : "sweep failed") "`r`n", nxS_StopFlagPath(), "UTF-8")
}

; Updates st.failStreak for one finished sweep run. A good run clears the streak. Two
; failed runs in a row write the stop flag once and return 1.
nxS_MarkRunResult(st, res) {
	if !IsObject(st)
		return 0
	if (IsObject(res) && res.ok) {
		st.failStreak := 0
		nxS_StopFlagClear()
		return 0
	}
	st.failStreak := (st.HasProp("failStreak") ? st.failStreak : 0) + 1
	if (st.failStreak < 2)
		return 0
	reason := (IsObject(res) && res.HasProp("reason") && res.reason != "") ? res.reason : "sweep failed"
	nxS_StopFlagSet(reason)
	NxAI_SweepLog("stop signal: " reason " after " st.failStreak " failed starts")
	st.failStreak := 0
	return 1
}

; Runs the real watched sweep: reps pattern pairs = up to reps*2 stripes.
; Returns 1 when handled, 0 when stopped by the fail-safe, -1 when the watch is not active.
NxAI_SweepRun(reps, lenBase, step) {
	st := nxS_Session()
	if !IsObject(st) || !st.active
		return -1
	try {
		cfg := nxS_Cfg()
		st.baseLen := lenBase + 0, st.step := step + 0
		st.probeErr := "", st.loggedProbe := 0, st.loggedErr := 0, st.rowsLogged := 0, st.useModel := 0
		minScore := nxS_TokenMinScore()
		probeFn := NxAI_SweepMakeProbe(st, minScore, cfg.tokenMs)
		moveFn := nxS_MoveFn
		tokenFn := nxS_TokenFn
		maxStripes := Max(2, Integer(reps) * 2)
		st.maxStripes := maxStripes
		modelTxt := (cfg.useModel && NxSw_Ready()) ? ("learned " NxSw_ModelTag() " edgeMin=" Format("{:.2f}", NxSw_EdgeMin()) " cruiseMax=" Format("{:.2f}", NxSw_CruiseMax())) : "off (fixed rules)"
		NxAI_SweepLog("run: field=" st.field " dims=" st.fieldW "x" st.fieldH " stripes=" maxStripes " lenBase=" st.baseLen " step=" st.step " cruise=" cfg.cruise " backoff=" cfg.backoff " tokenMs=" cfg.tokenMs " minScore=" minScore " model=" modelTxt " rect=" nxS_RectText())
		res := nxS_Run(st, maxStripes, probeFn, moveFn, tokenFn)
		nxS_MarkRunResult(st, res)
		res.probes := st.probes
		mode := "watch"
		if (res.ok) {
			NxAI_SweepLog("done (" mode "): stripes=" res.stripes " span=" res.span " tiles=" res.tiles " looks=" st.probes " rows=" st.rowsLogged " tokens=" res.tokens " edges=" res.edges)
			try NxAI_Log("Sweep " mode ": " res.stripes " stripes, span " res.span " tiles, " res.tokens " tokens, " res.edges " edge turns, " res.tiles " tiles, " res.probes " looks")
		} else {
			reason := (res.reason != "" ? res.reason : "fail-safe")
			NxAI_SweepLog("stopped: " reason " | stripes=" res.stripes " tiles=" res.tiles " looks=" st.probes " rows=" st.rowsLogged " blind=" res.blind " aborted=" res.aborted (st.probeErr != "" ? " probeErr=" st.probeErr : "") " rect=" nxS_RectText())
			try NxAI_Log("Sweep watch stopped: " reason)
		}
		return res.ok ? 1 : 0
	} catch as e {
		NxAI_SweepLog("run error: " e.Message " (line " e.Line " what " e.What ")")
		return 0
	}
}

nxS_MoveFn(key, tiles) {
	return nxS_SendMove(key, tiles)
}

nxS_TokenFn() {
	st := nxS_Session()
	return nxS_CollectNow(st)
}
