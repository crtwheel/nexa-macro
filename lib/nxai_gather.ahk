/*
Nexa Macro - NxAI AI Gather (hive checks, best field picker, auto farm honey)

This file is part of Nexa Macro. Our source code will always be open and available.

Nexa Macro is free software: you can redistribute it and/or modify it under the terms of the GNU General Public License as published by the Free Software Foundation,
either version 3 of the License, or (at your option) any later version.

Nexa Macro is distributed in the hope that it will be useful, but WITHOUT ANY WARRANTY; without even the implied warranty of MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See the GNU General Public License for more details.

You should have received a copy of the GNU General Public License along with Nexa Macro (see LICENSE.md). If not, see <https://www.gnu.org/licenses/>.

The "AI Gather" button calls nm_NxAIStartAutoGather():
  1. Reads the hive settings the macro knows (bee count HiveBees, HiveSlot, bag %).
  2. Looks at the screen when Roblox is open (Roblox is brought to the front first):
     at the hive (Make Honey / E prompt), field boost icons in the top bar, and the
     current view with NxAI Field View.
  3. Scores all 17 fields: only fields unlocked by the hive bee count; bigger fields and
     higher-tier fields score higher; a field boost, a planter or an active boost on the
     current field add bonus points; the last AI Gather pick gets a small stay bonus;
     Mountain Top is avoided in the Mondo danger minutes (UTC minute < 15).
  4. Picks the field: if the NxAI tab "Farm field" choice is a field name, that field is used
     every cycle (no random swaps). With "Auto (best field)" it picks the best field for your
     hive. It saves a snapshot of Gather slot 1 (so the user's own slot can be restored when
     AI Gather mode ends), sets Gather slot 1 to the field, applies the NxAI-Sweep whole-field
     plan and starts the macro (gathers, walks to the hive, makes honey, repeats).
  5. While AI Gather is on, the macro picks the field again before every gather cycle
     (for example when a new field boost starts). With a chosen field it stays on that field.

What the hive check can and cannot see: it uses the macro's own hive data (bee count and
hive slot from Settings, planter and boost data from settings/screen). It does not read
your bee species or bee levels; that is not shown on the normal game screen.
*/

; Last field picked by AI Gather (for the +6% stay bonus) and slot-1 backup (Map) for restore.
global NxAI_LastPick := ""
global NxAISlotBackup := ""
; AI Gather sweep-failure memory: a field that failed two sweep cycles in a row is skipped
; for 10 minutes (lower field name -> A_TickCount limit) so the next cycle tries another field.
global NxAI_AvoidFields := Map(), NxAI_FailField := "", NxAI_FailCount := 0

; True while AI Gather mode is on (set by the AI Gather button, cleared by the normal Start button/Stop).
NxAI_AIGatherOn() {
	global NxAIGatherMode
	return (IsSet(NxAIGatherMode) && NxAIGatherMode) ? 1 : 0
}

; True when NxAI gather is active with the NxAI-Sweep plan: the character walks back to the
; hive when the bag is full. The next gather cycle still resets by menu, because field travel
; paths need the reset spawn position and camera direction.
NxAI_WalkReturnOn() {
	global FieldPattern
	try {
		if !NxAI_Enabled()
			return 0
		if !(NxAI_AIGatherOn() || NxAI_Get("FieldView", "1") != 0)
			return 0
		return (IsSet(FieldPattern) && StrLower(FieldPattern) = "nxai-sweep") ? 1 : 0
	} catch {
		return 0
	}
}

; True when the Make Honey / collect pollen prompt is on screen now (Roblox open).
NxAI_AtHive() {
	try {
		hwnd := GetRobloxHWND()
		if !hwnd
			return 0
		GetRobloxClientPos(hwnd)
		return nm_ConfirmAtHive() ? 1 : 0
	} catch {
		return 0
	}
}

; Returns 1 when the Make Honey / hive prompt is on screen (Roblox open), else 0. Never throws.
NxAI_GatherAtHive() {
	global bitmaps
	try {
		hwnd := GetRobloxHWND()
		if !hwnd
			return 0
		offsetY := GetYOffset(hwnd)
		GetRobloxClientPos(hwnd)
		if (windowWidth < 200 || windowHeight < 120)
			return 0
		; Same large crop as the main convert check: the Make Honey button and the E prompt
		; can be well left/right of the screen centre.
		pBM := Gdip_BitmapFromScreen((windowX + windowWidth // 2 - 200) "|" (windowY + offsetY + 36) "|" (windowWidth // 2 + 400) "|" (windowHeight - offsetY - 36))
		if !pBM
			return 0
		ok := 0
		try {
			if (Gdip_ImageSearch(pBM, bitmaps["makehoney"], , , , , , 2, , 2) = 1)
				ok := 1
		}
		if !ok {
			try {
				if (Gdip_ImageSearch(pBM, bitmaps["e_button"], , , , , , 2, , 6) = 1)
					ok := 1
			}
		}
		Gdip_DisposeImage(pBM)
		return ok
	} catch {
		return 0
	}
}

; Captures the top-bar buff strip once for the field boost checks in NxAI_GatherFacts.
; The caller disposes the bitmap. Returns 0 when Roblox is not open or the capture failed.
NxAI_BoostBarCapture() {
	global windowX, windowY, windowWidth, windowHeight
	try {
		hwnd := GetRobloxHWND()
		if !hwnd
			return 0
		GetRobloxClientPos(hwnd)
		pBM := Gdip_BitmapFromScreen(windowX "|" windowY + GetYOffset(hwnd) + 36 "|" windowWidth "|" 38)
		if !pBM || (pBM = -1) || (pBM = -2)
			return 0
		return pBM
	} catch {
		return 0
	}
}

; Records a gather cycle that ended with "NxAI Sweep Failed" (called by the main gather loop).
; Two failed sweep cycles in a row on the same field block that field in AI Gather for
; 10 minutes, so the next cycle tries another field instead of repeating the same trip.
; Returns 1 when the field was blocked.
NxAI_NoteSweepFail(field) {
	global NxAI_AvoidFields, NxAI_FailField, NxAI_FailCount
	f := StrLower(Trim(field))
	if (f = "")
		return 0
	if (f != NxAI_FailField)
		NxAI_FailField := f, NxAI_FailCount := 0
	NxAI_FailCount += 1
	if (NxAI_FailCount < 2)
		return 0
	NxAI_AvoidFields[f] := A_TickCount + 600000
	NxAI_FailField := "", NxAI_FailCount := 0
	return 1
}

; Drops expired avoid entries and returns the avoid Map (lower field name -> tick limit).
NxAI_AvoidActive() {
	global NxAI_AvoidFields
	now := A_TickCount
	del := []
	for k, exp in NxAI_AvoidFields {
		if (now >= exp)
			del.Push(k)
	}
	for k in del
		NxAI_AvoidFields.Delete(k)
	return NxAI_AvoidFields
}

; Collects the hive/account facts for AI Gather. scanScreen=0 skips Roblox screen checks (tests).
;
; Returns a Map: bees, slot, bag, current, currentBoosted, mondoHour, atHive, hasRoblox,
;   planters (Array of field names), boosted (Map lower field name -> display name), scan (short text).
NxAI_GatherFacts(scanScreen := 1) {
	facts := Map()
	bees := 50
	try bees := Integer(IniRead("settings\nm_config.ini", "Settings", "HiveBees", 50))
	if (bees < 1 || bees > 50)
		bees := 50
	facts["bees"] := bees
	slot := 6
	try slot := IniRead("settings\nm_config.ini", "Settings", "HiveSlot", 6)
	facts["slot"] := slot
	bag := 0
	try bag := BackpackPercentFiltered
	facts["bag"] := bag
	current := ""
	try current := CurrentField
	facts["current"] := current
	curBoost := 0
	try curBoost := GatherFieldBoosted ? 1 : 0
	facts["currentBoosted"] := curBoost
	facts["mondoHour"] := (Integer(FormatTime(A_NowUTC, "m")) < 15) ? 1 : 0
	planters := []
	Loop 3 {
		pf := "None"
		try pf := IniRead("settings\nm_config.ini", "Planters", "PlanterField" A_Index, "None")
		if (pf != "" && pf != "None")
			planters.Push(pf)
	}
	facts["planters"] := planters
	boosted := Map(), boosted.CaseSense := "Off"
	facts["boosted"] := boosted
	facts["atHive"] := 0, facts["hasRoblox"] := 0, facts["scan"] := ""
	if !scanScreen
		return facts
	hasRbx := 0
	try hasRbx := GetRobloxHWND() ? 1 : 0
	if hasRbx {
		; Bring Roblox to the front: the AI Gather button is clicked in the Nexa window, so a
		; screen capture without activation could read the macro window instead of the game.
		try {
			ActivateRoblox()
			Sleep 150 ; let the game window repaint before the captures
		}
	}
	facts["hasRoblox"] := hasRbx
	if !hasRbx
		return facts
	facts["atHive"] := NxAI_GatherAtHive()
	; Field boosts shown in the top bar (image search on the HUD strip). One screen grab for
	; all fields instead of one grab per field (v2.1.0).
	pBMBar := NxAI_BoostBarCapture()
	for name, raw in NxAI_IniSection(NxAI_ModelPath(), "fields") {
		isBoosted := 0
		try isBoosted := nm_fieldBoostCheck(name, 1, pBMBar)
		if isBoosted
			boosted[StrLower(name)] := name
	}
	try {
		if pBMBar
			Gdip_DisposeImage(pBMBar)
	} catch {
	}
	; Quick look at the current view with NxAI Field View.
	try {
		bmp := NxAI_ClientCapture()
		if bmp {
			rep := NxAI_ScanFieldBitmap(bmp, current)
			Gdip_DisposeImage(bmp)
			if IsObject(rep) {
				cov := rep.Has("coverage") ? Round((rep["coverage"] + 0) * 100) : 0
				onF := (rep.Has("onField") && rep["onField"]) ? "yes" : "no"
				facts["scan"] := "on field: " onF ", flowers " cov "%"
			}
		}
	}
	return facts
}

; "Farm field" choice from the NxAI tab: "Auto" or a known field name (canonical spelling).
; Accepts model fields, researched wiki fields (lib\nxai_knowledge.ini) and full wiki names
; ("Blue Flower Field" -> "Blue Flower"). An empty or unknown value falls back to "Auto".
NxAI_GatherFieldChoice() {
	choice := ""
	try choice := Trim(NxAI_Get("GatherField", "Auto"))
	if (choice = "" || StrLower(choice) = "auto" || StrLower(choice) = "auto (best field)")
		return "Auto"
	for name, raw in NxAI_IniSection(NxAI_ModelPath(), "fields") {
		if (StrLower(name) = StrLower(choice))
			return name
	}
	try {
		kb := NxAI_KnowledgeFieldInfo(choice)
		if IsObject(kb) && kb["w"] >= 2 && kb["h"] >= 2
			return kb["name"]
	} catch {
	}
	return "Auto"
}

; Pure field picker with the user's choice (no screen access) so it can be tested.
; chosen = "Auto" (or "") for the best field, or a field name to farm that field instead.
; avoidMap (optional) = Map of lower field names that AI Gather skips for a while (after
; repeated sweep failures) when another unlocked field is available.
NxAI_PickWithChoice(fieldList, chosen, bees, boosted, planters, currentField, currentBoosted, mondoHour, lastPick := "", avoidMap := "") {
	ch := Trim(chosen)
	if (ch != "" && StrLower(ch) != "auto" && StrLower(ch) != "auto (best field)") {
		if !(IsObject(avoidMap) && avoidMap.Has(StrLower(ch))) {
			for f in fieldList {
				if (StrLower(f["name"]) = StrLower(ch)) {
					why := "your chosen field"
					if (f.Has("wikiOnly") && f["wikiOnly"])
						why .= " (from researched wiki knowledge)"
					zone := f["zone"] + 0
					if (zone > bees)
						why .= " (needs " zone " bees; check HiveBees in Settings > Hive)"
					return {field: f["name"], score: 0, rows: [], whyText: why, chosen: 1}
				}
			}
		}
	}
	return NxAI_PickFromData(fieldList, bees, boosted, planters, currentField, currentBoosted, mondoHour, lastPick, avoidMap)
}

; Pure field picker (no screen access) so it can be tested.
; fieldList = Array of Maps with name, w, h, zone. boosted/planters = Map (lower field name -> value).
; lastPick (optional) = the previous AI Gather pick; it gets a small stay bonus (+6%).
; avoidMap (optional) = Map of lower field names to skip when another unlocked field exists.
; Returns {field, score, rows (sorted best first)}.
NxAI_PickFromData(fieldList, bees, boosted, planters, currentField, currentBoosted, mondoHour, lastPick := "", avoidMap := "") {
	res := NxAI_PickFromDataCore(fieldList, bees, boosted, planters, currentField, currentBoosted, mondoHour, lastPick, avoidMap)
	if (res.field = "" && IsObject(avoidMap) && avoidMap.Count > 0)
		return NxAI_PickFromDataCore(fieldList, bees, boosted, planters, currentField, currentBoosted, mondoHour, lastPick, "")
	return res
}

NxAI_PickFromDataCore(fieldList, bees, boosted, planters, currentField, currentBoosted, mondoHour, lastPick, avoidMap) {
	best := "", bestScore := -1, rows := []
	cur := StrLower(currentField)
	last := (lastPick = "") ? "" : StrLower(lastPick)
	for f in fieldList {
		; Researched-only fields (for example Ant or brick fields) are opt-in: they are
		; available as a chosen Farm field, but Auto still picks from the model table.
		if (f.Has("wikiOnly") && f["wikiOnly"])
			continue
		zone := f["zone"] + 0
		if (zone > bees)
			continue
		low := StrLower(f["name"])
		; A field that failed repeated sweep cycles is skipped while another field exists.
		if IsObject(avoidMap) && avoidMap.Has(low)
			continue
		area := f["w"] * f["h"]
		score := area * (1 + zone * 0.04)
		why := []
		if boosted.Has(low) {
			score *= 1.6
			why.Push("field boost")
		}
		if planters.Has(low) {
			score *= 1.18
			why.Push("planter")
		}
		; Active boost on the current field: only when the boost icon did not already count it
		; (otherwise the same boost would count twice: x1.6 and x1.25).
		if (currentBoosted && low = cur && !boosted.Has(low)) {
			score *= 1.25
			why.Push("your active boost")
		}
		if (last != "" && low = last) {
			score *= 1.06
			why.Push("stay bonus")
		}
		if (low = "mountain top" && mondoHour) {
			score *= 0.05
			why.Push("Mondo danger time")
		}
		plan := NxAI_FieldPlan(f["name"])
		if IsObject(plan) {
			cover := 2 * plan["reps"] * plan["sweepStep"] * plan["sweepLen"]
			eff := Min(1.0, cover / Max(1, area))
			score *= 0.85 + 0.15 * eff
		}
		rows.Push({name: f["name"], score: score, why: why, zone: zone, area: area})
		if (score > bestScore)
			bestScore := score, best := f["name"]
	}
	; insertion sort, highest score first
	sorted := []
	for r in rows {
		i := sorted.Length
		sorted.Push(r)
		while (i >= 1 && sorted[i].score < r.score) {
			sorted[i + 1] := sorted[i]
			i -= 1
		}
		sorted[i + 1] := r
	}
	return {field: best, score: bestScore, rows: sorted}
}

; Checks hive + screen and picks the field. Returns an object: field, score, rows, facts, whyText,
; and chosen=1 when the user chose this field on the NxAI tab.
; chosenOverride (optional) is used instead of the saved GatherField setting (tests).
; field is "" when no field is unlocked for the hive bee count (Auto mode only).
NxAI_GatherPickField(scanScreen := 1, chosenOverride := "") {
	global NxAI_LastPick
	facts := NxAI_GatherFacts(scanScreen)
	fieldList := []
	knownModel := Map(), knownModel.CaseSense := "Off"
	for name, raw in NxAI_IniSection(NxAI_ModelPath(), "fields") {
		info := NxAI_FieldInfo(name)
		if IsObject(info) {
			fieldList.Push(info)
			knownModel[StrLower(info["name"])] := 1
		}
	}
	; Add researched wiki fields that are not in the model table (chosen Farm field only).
	try {
		for kb in NxAI_KnowledgeFieldInfos(1) {
			if !IsObject(kb) || kb["w"] < 2 || kb["h"] < 2
				continue
			nm := kb["name"]
			if (nm = "" || knownModel.Has(StrLower(nm)))
				continue
			kb["wikiOnly"] := 1
			knownModel[StrLower(nm)] := 1
			fieldList.Push(kb)
		}
	} catch {
	}
	planterMap := Map(), planterMap.CaseSense := "Off"
	for pf in facts["planters"]
		planterMap[StrLower(pf)] := 1
	lastPick := IsSet(NxAI_LastPick) ? NxAI_LastPick : ""
	chosen := Trim(chosenOverride)
	if (chosen = "")
		chosen := NxAI_GatherFieldChoice()
	res := NxAI_PickWithChoice(fieldList, chosen, facts["bees"], facts["boosted"], planterMap, facts["current"], facts["currentBoosted"], facts["mondoHour"], lastPick, NxAI_AvoidActive())
	res.facts := facts
	whyText := ""
	if (res.HasProp("chosen") && res.chosen) {
		whyText := res.whyText
	} else {
		for r in res.rows {
			if (r.name = res.field) {
				for w in r.why
					whyText .= (whyText != "" ? ", " : "") w
			}
		}
		if (whyText = "")
			whyText := "biggest high-tier field unlocked by your hive"
		if (res.rows.Length > 1)
			whyText .= ". Next best: " res.rows[2].name
		; The chosen field was skipped for a while after repeated sweep failures.
		if (chosen != "" && StrLower(chosen) != "auto" && StrLower(chosen) != "auto (best field)" && StrLower(res.field) != StrLower(chosen))
			whyText .= ". " chosen " skipped for a while after repeated sweep failures"
	}
	res.whyText := whyText
	if (res.field != "")
		NxAI_LastPick := res.field
	return res
}

; Short multi-line report for the NxAI Result box.
NxAI_GatherReport(res) {
	facts := res.facts
	lines := []
	chosen := (res.HasProp("chosen") && res.chosen) ? 1 : 0
	lines.Push("AI Gather: " res.field " (" (chosen ? "your chosen field" : "best field for your hive") ")")
	lines.Push("Why: " res.whyText)
	; v3.0.0: researched wiki facts about the picked field (flower count, size, nectar).
	try {
		kb := NxAI_KnowledgeFieldInfo(res.field)
		if IsObject(kb) && (kb["flowers"] + 0) > 0 {
			ft := "Wiki facts: " kb["flowers"] " flowers"
			if (kb["w"] >= 2 && kb["h"] >= 2)
				ft .= ", " kb["w"] " x " kb["h"] " tile field"
			if (kb["nectar"] != "")
				ft .= ", " kb["nectar"]
			lines.Push(ft ".")
		}
	} catch {
	}
	if facts["hasRoblox"]
		lines.Push("Hive: " facts["bees"] " bees, slot " facts["slot"] ", bag " facts["bag"] "%. At hive: " (facts["atHive"] ? "yes" : "no") ".")
	else
		lines.Push("Hive: " facts["bees"] " bees, slot " facts["slot"] ", bag " facts["bag"] "%. Roblox window not open.")
	bl := ""
	for k, v in facts["boosted"]
		bl .= (bl != "" ? ", " : "") v
	pl := ""
	for p in facts["planters"]
		pl .= (pl != "" ? ", " : "") p
	lines.Push("Boosted fields: " (bl != "" ? bl : "none") ". Planters: " (pl != "" ? pl : "none") ".")
	if (facts["scan"] != "")
		lines.Push("Screen now: " facts["scan"] ".")
	text := ""
	for i, l in lines
		text .= (i > 1 ? "`n" : "") l
	return text
}

; ---------------------------------------------------------------------------
; Gather slot 1 protection: AI Gather uses slot 1 (and updates it every cycle while its
; mode is on). A snapshot of the user's slot 1 is saved before the first AI override and
; restored by NxAI_AIRestoreSlot() when AI Gather mode ends (normal Start / manual field).
; ---------------------------------------------------------------------------

; Saves slot 1 + runtime sweep globals into NxAISlotBackup. Returns 0 when a backup exists.
NxAI_AISnapshotSlot() {
	global NxAISlotBackup
	global FieldName1, FieldPattern1, FieldPatternSize1, FieldPatternReps1, FieldPatternShift1, FieldPatternInvertFB1, FieldPatternInvertLR1, FieldUntilMins1, FieldUntilPack1, FieldReturnType1, FieldSprinklerLoc1, FieldSprinklerDist1, FieldRotateDirection1, FieldRotateTimes1, FieldDriftCheck1, CurrentFieldNum, NxSweepLen, NxSweepStep
	if IsObject(NxAISlotBackup)
		return 0
	bk := Map()
	if IsSet(FieldName1)
		bk["FieldName1"] := FieldName1
	if IsSet(FieldPattern1)
		bk["FieldPattern1"] := FieldPattern1
	if IsSet(FieldPatternSize1)
		bk["FieldPatternSize1"] := FieldPatternSize1
	if IsSet(FieldPatternReps1)
		bk["FieldPatternReps1"] := FieldPatternReps1
	if IsSet(FieldPatternShift1)
		bk["FieldPatternShift1"] := FieldPatternShift1
	if IsSet(FieldPatternInvertFB1)
		bk["FieldPatternInvertFB1"] := FieldPatternInvertFB1
	if IsSet(FieldPatternInvertLR1)
		bk["FieldPatternInvertLR1"] := FieldPatternInvertLR1
	if IsSet(FieldUntilMins1)
		bk["FieldUntilMins1"] := FieldUntilMins1
	if IsSet(FieldUntilPack1)
		bk["FieldUntilPack1"] := FieldUntilPack1
	if IsSet(FieldReturnType1)
		bk["FieldReturnType1"] := FieldReturnType1
	if IsSet(FieldSprinklerLoc1)
		bk["FieldSprinklerLoc1"] := FieldSprinklerLoc1
	if IsSet(FieldSprinklerDist1)
		bk["FieldSprinklerDist1"] := FieldSprinklerDist1
	if IsSet(FieldRotateDirection1)
		bk["FieldRotateDirection1"] := FieldRotateDirection1
	if IsSet(FieldRotateTimes1)
		bk["FieldRotateTimes1"] := FieldRotateTimes1
	if IsSet(FieldDriftCheck1)
		bk["FieldDriftCheck1"] := FieldDriftCheck1
	if IsSet(CurrentFieldNum)
		bk["CurrentFieldNum"] := CurrentFieldNum
	if IsSet(NxSweepLen)
		bk["NxSweepLen"] := NxSweepLen
	if IsSet(NxSweepStep)
		bk["NxSweepStep"] := NxSweepStep
	NxAISlotBackup := bk
	return 1
}

; Updates the Gather tab labels for the restored slot 1 (best effort, never throws).
NxAI_AIGuiRestoreSlot() {
	global MainGui, FieldName1, FieldPattern1, FieldPatternSize1, FieldPatternReps1, FieldPatternShift1, FieldPatternInvertFB1, FieldPatternInvertLR1, FieldUntilMins1, FieldUntilPack1, FieldReturnType1, FieldSprinklerLoc1, FieldSprinklerDist1, FieldRotateDirection1, FieldRotateTimes1, FieldDriftCheck1, FieldPatternSizeArr, CurrentField
	try {
		if !IsSet(MainGui) || !IsObject(MainGui)
			return
	} catch {
		return
	}
	try MainGui["FieldName1"].Text := FieldName1
	try MainGui["CurrentField"].Text := CurrentField
	try MainGui["FieldPattern1"].Text := FieldPattern1
	try MainGui["FieldPatternSize1"].Text := FieldPatternSize1
	try MainGui["FieldPatternSize1UpDown"].Value := FieldPatternSizeArr[FieldPatternSize1]
	try MainGui["FieldPatternReps1"].Value := FieldPatternReps1
	try MainGui["FieldPatternShift1"].Value := FieldPatternShift1
	try MainGui["FieldPatternInvertFB1"].Value := FieldPatternInvertFB1
	try MainGui["FieldPatternInvertLR1"].Value := FieldPatternInvertLR1
	try MainGui["FieldUntilMins1"].Value := FieldUntilMins1
	try MainGui["FieldUntilPack1"].Value := FieldUntilPack1
	try MainGui["FieldReturnType1"].Text := FieldReturnType1
	try MainGui["FieldSprinklerLoc1"].Text := FieldSprinklerLoc1
	try MainGui["FieldSprinklerDist1"].Value := FieldSprinklerDist1
	try MainGui["FieldRotateDirection1"].Text := FieldRotateDirection1
	try MainGui["FieldRotateTimes1"].Value := FieldRotateTimes1
	try MainGui["FieldDriftCheck1"].Value := FieldDriftCheck1
}

; Restores the user's Gather slot 1 after AI Gather mode ends, writes it to settings\nm_config.ini,
; clears AI Gather mode / last pick / backup. Returns 1 when something was restored, else 0.
NxAI_AIRestoreSlot() {
	global NxAISlotBackup, NxAIGatherMode, NxAI_LastPick
	global FieldName1, FieldName2, FieldName3, FieldPattern1, FieldPatternSize1, FieldPatternReps1, FieldPatternShift1, FieldPatternInvertFB1, FieldPatternInvertLR1, FieldUntilMins1, FieldUntilPack1, FieldReturnType1, FieldSprinklerLoc1, FieldSprinklerDist1, FieldRotateDirection1, FieldRotateTimes1, FieldDriftCheck1, CurrentFieldNum, CurrentField, NxSweepLen, NxSweepStep
	if !IsObject(NxAISlotBackup)
		return 0
	bk := NxAISlotBackup
	try {
		if bk.Has("FieldName1") {
			FieldName1 := bk["FieldName1"]
			try IniWrite FieldName1, "settings\nm_config.ini", "Gather", "FieldName1"
		}
		if bk.Has("FieldPattern1") {
			FieldPattern1 := bk["FieldPattern1"]
			try IniWrite FieldPattern1, "settings\nm_config.ini", "Gather", "FieldPattern1"
		}
		if bk.Has("FieldPatternSize1") {
			FieldPatternSize1 := bk["FieldPatternSize1"]
			try IniWrite FieldPatternSize1, "settings\nm_config.ini", "Gather", "FieldPatternSize1"
		}
		if bk.Has("FieldPatternReps1") {
			FieldPatternReps1 := bk["FieldPatternReps1"]
			try IniWrite FieldPatternReps1, "settings\nm_config.ini", "Gather", "FieldPatternReps1"
		}
		if bk.Has("FieldPatternShift1") {
			FieldPatternShift1 := bk["FieldPatternShift1"]
			try IniWrite FieldPatternShift1, "settings\nm_config.ini", "Gather", "FieldPatternShift1"
		}
		if bk.Has("FieldPatternInvertFB1") {
			FieldPatternInvertFB1 := bk["FieldPatternInvertFB1"]
			try IniWrite FieldPatternInvertFB1, "settings\nm_config.ini", "Gather", "FieldPatternInvertFB1"
		}
		if bk.Has("FieldPatternInvertLR1") {
			FieldPatternInvertLR1 := bk["FieldPatternInvertLR1"]
			try IniWrite FieldPatternInvertLR1, "settings\nm_config.ini", "Gather", "FieldPatternInvertLR1"
		}
		if bk.Has("FieldUntilMins1") {
			FieldUntilMins1 := bk["FieldUntilMins1"]
			try IniWrite FieldUntilMins1, "settings\nm_config.ini", "Gather", "FieldUntilMins1"
		}
		if bk.Has("FieldUntilPack1") {
			FieldUntilPack1 := bk["FieldUntilPack1"]
			try IniWrite FieldUntilPack1, "settings\nm_config.ini", "Gather", "FieldUntilPack1"
		}
		if bk.Has("FieldReturnType1") {
			FieldReturnType1 := bk["FieldReturnType1"]
			try IniWrite FieldReturnType1, "settings\nm_config.ini", "Gather", "FieldReturnType1"
		}
		if bk.Has("FieldSprinklerLoc1") {
			FieldSprinklerLoc1 := bk["FieldSprinklerLoc1"]
			try IniWrite FieldSprinklerLoc1, "settings\nm_config.ini", "Gather", "FieldSprinklerLoc1"
		}
		if bk.Has("FieldSprinklerDist1") {
			FieldSprinklerDist1 := bk["FieldSprinklerDist1"]
			try IniWrite FieldSprinklerDist1, "settings\nm_config.ini", "Gather", "FieldSprinklerDist1"
		}
		if bk.Has("FieldRotateDirection1") {
			FieldRotateDirection1 := bk["FieldRotateDirection1"]
			try IniWrite FieldRotateDirection1, "settings\nm_config.ini", "Gather", "FieldRotateDirection1"
		}
		if bk.Has("FieldRotateTimes1") {
			FieldRotateTimes1 := bk["FieldRotateTimes1"]
			try IniWrite FieldRotateTimes1, "settings\nm_config.ini", "Gather", "FieldRotateTimes1"
		}
		if bk.Has("FieldDriftCheck1") {
			FieldDriftCheck1 := bk["FieldDriftCheck1"]
			try IniWrite FieldDriftCheck1, "settings\nm_config.ini", "Gather", "FieldDriftCheck1"
		}
		if bk.Has("CurrentFieldNum") {
			CurrentFieldNum := bk["CurrentFieldNum"]
			try IniWrite CurrentFieldNum, "settings\nm_config.ini", "Gather", "CurrentFieldNum"
		}
		; "Current Field" label must name the restored slot (slot 2 or 3 when the user's slot was not 1)
		CurrentField := (CurrentFieldNum = 2) ? FieldName2 : (CurrentFieldNum = 3) ? FieldName3 : FieldName1
		if bk.Has("NxSweepLen")
			NxSweepLen := bk["NxSweepLen"]
		if bk.Has("NxSweepStep")
			NxSweepStep := bk["NxSweepStep"]
	} catch {
	}
	try NxAI_AIGuiRestoreSlot()
	NxAIGatherMode := 0
	NxAI_LastPick := ""
	NxAISlotBackup := ""
	return 1
}

; ---------------------------------------------------------------------------

; Sets Gather slot 1 to field and saves it (globals, INI and GUI labels).
; Saves a snapshot of the user's slot 1 first if none exists yet.
NxAI_AISetField(field) {
	global FieldName1, CurrentFieldNum, CurrentField, MainGui
	try {
		if !IsObject(NxAISlotBackup)
			NxAI_AISnapshotSlot()
	}
	CurrentFieldNum := 1
	FieldName1 := field
	CurrentField := field
	try IniWrite field, "settings\nm_config.ini", "Gather", "FieldName1"
	try IniWrite 1, "settings\nm_config.ini", "Gather", "CurrentFieldNum"
	try MainGui["FieldName1"].Text := field
	try MainGui["CurrentField"].Text := field
}

; "AI Gather" button: checks the hive/screen, picks the best field, adapts settings and starts the macro.
; Returns the report text for the NxAI Result box. Never throws (caller wraps in try too).
nm_NxAIStartAutoGather() {
	global NxAIGatherMode, MacroState, NxAIKeepMode
	; AI Gather needs NxAI on (field plan + re-pick each cycle are skipped when NxAI is off).
	try NxAI_Set("Enabled", "1")
	res := NxAI_GatherPickField(1)
	if !IsObject(res) || !res.HasOwnProp("field") || res.field = ""
		return "AI Gather could not find an unlocked field for your hive.`nCheck HiveBees in Settings > Hive and press AI Gather again."
	field := res.field
	chosen := (res.HasProp("chosen") && res.chosen) ? 1 : 0
	try NxAI_AISnapshotSlot()
	NxAI_AISetField(field)
	plan := NxAI_FieldPlan(field)
	if IsObject(plan)
		try nm_NxAIApplyPlan(plan, field)
	NxAIGatherMode := 1
	text := NxAI_GatherReport(res)
	if (MacroState = 0) {
		text .= "`nStarting Nexa Macro: it gathers, goes to the hive, makes honey, then repeats."
		; start() keeps AI Gather mode on only when this flag is set (normal Start clears it).
		NxAIKeepMode := 1
		SetTimer start, -300
	} else if (MacroState = 1) {
		text .= "`nThe macro is paused. Press Pause to resume: it will use this field."
	} else {
		text .= "`nThe macro is running. The new field starts on the next gather cycle."
	}
	try NxAI_Log("AI Gather: " field (chosen ? " (chosen field)" : " (auto pick)") " - " res.whyText)
	return text
}
