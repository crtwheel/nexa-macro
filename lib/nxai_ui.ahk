/*
Nexa Macro - NxAI tab UI (NxAI field view, sweep watch, token collection, AI Gather, training)

This file is part of Nexa Macro. Our source code will always be open and available.

Nexa Macro is free software: you can redistribute it and/or modify it under the terms of the GNU General Public License as published by the Free Software Foundation,
either version 3 of the License, or (at your option) any later version.

Nexa Macro is distributed in the hope that it will be useful, but WITHOUT ANY WARRANTY; without even the implied warranty of MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See the GNU General Public License for more details.

You should have received a copy of the GNU General Public License along with Nexa Macro (see LICENSE.md). If not, see <https://www.gnu.org/licenses/>.
*/

; Adds the NxAI controls to the NxAI tab. The tab itself is created by the main script (TabArr).
NxAI_BuildTab(TabCtrl, GuiObj) {
	TabCtrl.UseTab("NxAI")
	GuiObj.SetFont("w700")
	GuiObj.Add("GroupBox", "x5 y24 w240 h106", "NxAI - built for Bee Swarm")
	GuiObj.Add("GroupBox", "x5 y134 w240 h100", "AI Gather - auto farm honey")
	GuiObj.Add("GroupBox", "x250 y24 w245 h110", "NxAI Result")
	GuiObj.Add("GroupBox", "x250 y157 w245 h77", "NxAI Training - background, web, checks")
	GuiObj.SetFont("s9 cDefault Norm", "Tahoma")
	GuiObj.Add("CheckBox", "x12 y40 w226 vNxAIFieldView", "See whole field + adapt pattern").OnEvent("Click", nm_NxAIToggle)
	GuiObj.Add("CheckBox", "x12 y58 w104 vNxAICollect", "Auto-collect").OnEvent("Click", nm_NxAIToggle)
	GuiObj.Add("CheckBox", "x120 y58 w118 vNxAISweepWatch", "Watch sweep screen").OnEvent("Click", nm_NxAIToggle)
	GuiObj.Add("CheckBox", "x26 y76 w100 vNxAIKindHoney", "Honey tokens").OnEvent("Click", nm_NxAIToggle)
	GuiObj.Add("CheckBox", "x130 y76 w110 vNxAIKindTreat", "Treats").OnEvent("Click", nm_NxAIToggle)
	GuiObj.Add("Button", "x12 y96 w110 h24 vNxAIScanButton", "Scan Field Now").OnEvent("Click", nm_NxAIScan)
	GuiObj.Add("Button", "x128 y96 w110 h24 vNxAIAdaptButton", "Adapt Settings").OnEvent("Click", nm_NxAIAdapt)
	; AI Gather group: farm field choice (Auto or one field), AI Gather button
	GuiObj.SetFont("s8 cDefault Norm", "Tahoma")
	GuiObj.Add("Text", "x12 y152 w66 +BackgroundTrans", "Farm field:")
	fieldChoices := ["Auto (best field)"]
	seenChoice := Map(), seenChoice.CaseSense := "Off"
	for name, raw in NxAI_IniSection(NxAI_ModelPath(), "fields") {
		fieldChoices.Push(name)
		seenChoice[StrLower(name)] := 1
	}
	; Researched wiki fields that are not in the model table (lib\nxai_knowledge.ini).
	try {
		for kb in NxAI_KnowledgeFieldInfos(1) {
			if !IsObject(kb) || kb["w"] < 2 || kb["h"] < 2
				continue
			nm := kb["name"]
			if (nm = "" || seenChoice.Has(StrLower(nm)))
				continue
			seenChoice[StrLower(nm)] := 1
			fieldChoices.Push(nm)
		}
	} catch {
	}
	GuiObj.Add("DropDownList", "x80 y149 w158 vNxAIGatherField", fieldChoices).OnEvent("Change", nm_NxAIGatherFieldChanged)
	GuiObj.SetFont("w700")
	GuiObj.Add("Button", "x12 y172 w226 h24 vNxAIGatherButton", "AI Gather").OnEvent("Click", nm_NxAIGather)
	GuiObj.SetFont("s8 cDefault Norm", "Tahoma")
	GuiObj.Add("Text", "x12 y200 w226 r2 +BackgroundTrans", "Pick a field or Auto. Your Gather slot 1 is saved and restored.")
	; Result box and model info
	GuiObj.Add("Edit", "x258 y42 w229 h86 ReadOnly vNxAIResult", "")
	GuiObj.Add("Text", "x255 y134 w235 r2 +BackgroundTrans vNxAIModelInfo", "")
	; Training group: background training row, then web research / web training / check row
	GuiObj.Add("CheckBox", "x258 y170 w104 vNxAIBgTrain", "Train in background").OnEvent("Click", nm_NxAIBgToggle)
	GuiObj.Add("Button", "x364 y167 w62 h20 vNxAITrainButton", "Train Now").OnEvent("Click", nm_NxAITrain)
	GuiObj.Add("Button", "x428 y167 w60 h20 vNxAIUseBestButton", "Use best").OnEvent("Click", nm_NxAIUseBest)
	GuiObj.Add("Button", "x258 y190 w72 h18 vNxAIResearchButton", "Research now").OnEvent("Click", nm_NxAIResearch)
	GuiObj.Add("Button", "x333 y190 w86 h18 vNxAITrainWebButton", "Train on web").OnEvent("Click", nm_NxAITrainWeb)
	GuiObj.Add("Button", "x422 y190 w66 h18 vNxAICheckButton", "AI check").OnEvent("Click", nm_NxAICheck)
	GuiObj.Add("Text", "x258 y210 w231 r2 +BackgroundTrans vNxAITrainInfo", "")
	NxAI_RefreshUI()
}

; Syncs the NxAI tab controls with the saved settings (settings\xai_config.ini).
NxAI_RefreshUI() {
	global MainGui
	try NxAI_Init()
	try {
		if !IsSet(MainGui) || !IsObject(MainGui)
			return
		GuiObj := MainGui
		GuiObj["NxAIFieldView"].Value := (NxAI_Get("FieldView", "1") != 0) ? 1 : 0
		GuiObj["NxAICollect"].Value := (NxAI_Get("CollectTokens", "1") != 0) ? 1 : 0
		GuiObj["NxAISweepWatch"].Value := (NxAI_Get("SweepWatch", "1") != 0) ? 1 : 0
		GuiObj["NxAIKindHoney"].Value := (NxAI_Get("KindHoney", "1") != 0) ? 1 : 0
		GuiObj["NxAIKindTreat"].Value := (NxAI_Get("KindTreat", "1") != 0) ? 1 : 0
		choice := NxAI_GatherFieldChoice()
		GuiObj["NxAIGatherField"].Text := (choice = "Auto") ? "Auto (best field)" : choice
		try GuiObj["NxAIBgTrain"].Value := NxAI_BgCfg().enabled ? 1 : 0
		try GuiObj["NxAIModelInfo"].Value := "Local model: " NxAI_ModelSizeKB() " KB. " NxAI_LearnInfoShort() "`n" NxSw_InfoShort()
		try GuiObj["NxAITrainInfo"].Value := NxAI_BgTrainInfo()
	} catch {
	}
}

; Saves the NxAI checkboxes when the user clicks one.
nm_NxAIToggle(GuiCtrl, *) {
	global MainGui
	try {
		GuiObj := IsObject(GuiCtrl) ? GuiCtrl.Gui : MainGui
		if !IsObject(GuiObj)
			return
		try NxAI_Set("FieldView", GuiObj["NxAIFieldView"].Value ? "1" : "0")
		try NxAI_Set("CollectTokens", GuiObj["NxAICollect"].Value ? "1" : "0")
		try NxAI_Set("SweepWatch", GuiObj["NxAISweepWatch"].Value ? "1" : "0")
		try NxAI_Set("KindHoney", GuiObj["NxAIKindHoney"].Value ? "1" : "0")
		try NxAI_Set("KindTreat", GuiObj["NxAIKindTreat"].Value ? "1" : "0")
	} catch {
	}
}

; Saves the "Farm field" choice for AI Gather (Auto or a field name).
nm_NxAIGatherFieldChanged(GuiCtrl, *) {
	global MainGui
	try {
		choice := MainGui["NxAIGatherField"].Text
		if (choice = "" || StrLower(SubStr(choice, 1, 4)) = "auto")
			choice := "Auto"
		try NxAI_Set("GatherField", choice)
		if (choice = "Auto") {
			try NxAI_SetResult("AI Gather will farm the best field for your hive (Auto).")
		} else {
			try NxAI_SetResult("AI Gather will farm " choice " every cycle (your chosen field).")
		}
	} catch {
	}
}

; Writes text into the NxAI Result box (or the status log when no GUI exists).
NxAI_SetResult(text) {
	global MainGui
	try {
		if IsSet(MainGui) && IsObject(MainGui) {
			MainGui["NxAIResult"].Value := text
			return
		}
	} catch {
	}
	try NxAI_Log(text)
}

; "Scan Field Now": captures the Roblox client, scans the field and shows the report and plan.
nm_NxAIScan(*) {
	try {
		field := ""
		try field := nm_NxAICurrentField()
		bmp := NxAI_ClientCapture()
		if !bmp {
			NxAI_SetResult("Roblox window not found. Start Roblox and join Bee Swarm, then scan again.")
			return
		}
		rep := NxAI_ScanFieldBitmap(bmp, field)
		Gdip_DisposeImage(bmp)
		text := NxAI_FieldReportText(rep)
		plan := NxAI_FieldPlan(field)
		if IsObject(plan)
			text .= "`n" NxAI_FieldPlanText(plan)
		NxAI_SetResult(text)
		try NxAI_Log("Field scan: " ((IsObject(rep) && rep.Has("note")) ? rep["note"] : "done"))
	} catch as e {
		NxAI_SetResult("Scan failed: " e.Message)
	}
}

; "Adapt Settings": main script adapts the current field slot to the NxAI whole-field plan.
nm_NxAIAdapt(*) {
	text := ""
	try text := nm_NxAIAdaptCurrent()
	catch as e {
		text := "Adapt failed: " e.Message
	}
	if !(text is String)
		text := ""
	if (text = "")
		text := "No field selected, or this field is not in the NxAI model."
	NxAI_SetResult(text)
	try NxAI_Log("NxAI settings adapted to field")
}

; "AI Gather": main script checks the hive and screen, picks the chosen (or best) field and starts auto farming.
nm_NxAIGather(*) {
	text := ""
	try text := nm_NxAIStartAutoGather()
	catch as e {
		text := "AI Gather failed: " e.Message
	}
	if !(text is String)
		text := ""
	if (text = "")
		text := "AI Gather could not choose a field."
	NxAI_SetResult(text)
}

; "Train in background": saves the switch and starts or stops the hidden training worker.
nm_NxAIBgToggle(GuiCtrl, *) {
	global MainGui
	try {
		on := MainGui["NxAIBgTrain"].Value ? 1 : 0
		try NxAI_Set("BackgroundTrain", on ? "1" : "0")
		if on {
			ok := NxAI_BgStartWorker()
			if ok
				NxAI_SetResult("Background training is on.`nIt looks at Roblox screenshots without bringing Roblox to the front, saves visual samples, trains hidden models by itself and keeps only models that pass the holdout check. New versions show up here; use Use best to go back to the best one.")
			else
				NxAI_SetResult("Background training could not start. Check that tools\nxai_bgtrain.ahk exists.")
			try NxAI_Log("Background training switched on")
		} else {
			NxAI_BgStopWorker()
			NxAI_SetResult("Background training is off.`nSaved versions stay in lib\nxai_versions; press Use best to restore the best one.")
			try NxAI_Log("Background training switched off")
		}
		try NxAI_BgRefreshLabels()
	} catch as e {
		try NxAI_SetResult("Background training: " e.Message)
	}
}

; "Train Now": trains with generated samples plus real screenshot samples, checks the gate, saves a version.
nm_NxAITrain(*) {
	global exe_path32
	try {
		NxAI_SetResult("Training NxAI... this takes a few seconds.")
		exe := (IsSet(exe_path32) && exe_path32 != "") ? exe_path32 : A_AhkPath
		r := NxAI_BgTrainNow(exe, 0)
		NxAI_LearnReload()
		text := r["report"]
		try {
			sr := NxSw_TrainNow(exe)
			text .= "`n`n" (sr["ok"] ? sr["report"] : "Sweep brain: " sr["report"])
		} catch as e2 {
			text .= "`n`nSweep brain training failed: " e2.Message
		}
		NxAI_RefreshUI()
		NxAI_SetResult(text)
		if (r["ok"])
			try NxAI_Log("NxAI trained: " NxAI_LearnInfoShort())
	} catch as e {
		NxAI_SetResult("Training failed: " e.Message)
	}
}

; "Use best": restores the saved NxAI version with the highest score.
nm_NxAIUseBest(*) {
	try {
		text := NxAI_BgUseBest()
		try text .= "`n" NxSw_UseBest()
		NxAI_LearnReload()
		NxSw_Reload()
		NxAI_RefreshUI()
		NxAI_SetResult(text)
		try NxAI_Log("NxAI best version restored")
	} catch as e {
		NxAI_SetResult("Use best failed: " e.Message)
	}
}

; "Research now" (v3.0.0): refreshes lib\nxai_knowledge.ini from the community wiki now
; (fields, tokens, bees, items, mobs and the latest game update).
nm_NxAIResearch(*) {
	try {
		NxAI_SetResult("Researching the Bee Swarm wiki... this takes a few seconds.")
		r := NxAI_ResearchRun()
		NxAI_RefreshUI()
		txt := r["report"]
		if (r["ok"]) {
			txt .= "`n" NxAI_ResearchInfoShort() "."
			txt .= "`nThe sweep brain uses the new field shapes on the next Train Now / Train on web (background training also retrains by itself)."
		}
		NxAI_SetResult(txt)
		try NxAI_Log(r["report"])
	} catch as e {
		NxAI_SetResult("Research failed: " e.Message)
	}
}

; "Train on web" (v3.0.0): research now, then retrain the sweep brain on the researched
; wiki field shapes (tools\nxai_sweep_train.ahk), with the normal gate and versions.
nm_NxAITrainWeb(*) {
	global exe_path32
	try {
		NxAI_SetResult("Researching the wiki and training the sweep brain on the researched fields...")
		rr := NxAI_ResearchRun()
		exe := (IsSet(exe_path32) && exe_path32 != "") ? exe_path32 : A_AhkPath
		sr := NxSw_TrainNow(exe, 0)
		NxSw_Reload()
		txt := rr["report"]
		txt .= "`n`n" (sr["ok"] ? sr["report"] : "Sweep brain: " sr["report"])
		NxAI_RefreshUI()
		NxAI_SetResult(txt)
		try NxAI_Log("Train on web: " (sr["ok"] ? sr["report"] : rr["report"]))
	} catch as e {
		NxAI_SetResult("Train on web failed: " e.Message)
	}
}

; "AI check" (v3.0.0): quick health report for the NxAI files, models, knowledge and tools.
nm_NxAICheck(*) {
	try NxAI_SetResult(NxAI_SelfCheck())
	catch as e
		NxAI_SetResult("AI check failed: " e.Message)
}

; Health report for the NxAI tab "AI check" button. Each line starts with [OK], [WARN] or
; [INFO]. Checks only local files and loaded models; never changes anything and never throws.
NxAI_SelfCheck() {
	lines := [], okN := 0, warnN := 0
	kb := NxAI_ModelSizeKB()
	if (kb > 0) {
		lines.Push("[OK] Model data: lib\nxai_model.ini, " kb " KB.")
		okN += 1
	} else {
		lines.Push("[WARN] Model data lib\nxai_model.ini is missing.")
		warnN += 1
	}
	try {
		tm := NxAI_LearnModels()
	} catch {
		tm := ""
	}
	if IsObject(tm) {
		txt := "Token brain: "
		for kind in ["honey", "treat"] {
			if tm.Has(kind)
				txt .= kind " ready (accept >= " Format("{:.2f}", tm[kind].minProb) "), "
			else
				txt .= kind " missing, "
		}
		lines.Push("[OK] " RTrim(txt, ", ") ".")
		okN += 1
	} else {
		lines.Push("[WARN] Token brain not loaded (lib\nxai_learned.ini). Press Train Now.")
		warnN += 1
	}
	try {
		sm := NxSw_Models()
	} catch {
		sm := ""
	}
	if (IsObject(sm) && sm.Has("net") && sm.Has("__meta")) {
		net := sm["net"], meta := sm["__meta"]
		txt := "Sweep brain: token MLP ready, " NxSw_ParamCount() " weights, edge >= " Format("{:.2f}", net.minProb) ", cruise <= " Format("{:.2f}", net.cruiseMax)
		if meta.Has("mastery")
			txt .= ", targets " ((Integer(meta["mastery"]) >= 1) ? "met" : "not met")
		wf := meta.Has("webFields") ? Integer(meta["webFields"]) : 0
		if (wf > 0)
			txt .= ", trained on " wf " web fields"
		lines.Push("[OK] " txt ".")
		okN += 1
	} else {
		lines.Push("[WARN] Sweep brain not loaded (lib\nxai_sweep_learned.ini); the fixed rules will run.")
		warnN += 1
	}
	try {
		k := NxAI_KnowledgeRead()
	} catch {
		k := {exists: 0}
	}
	if (IsObject(k) && k.exists) {
		txt := "Knowledge: "
		for kk in ["tokens", "fields", "bees", "items", "mobs"]
			txt .= (k.counts.Has(kk) ? k.counts[kk] : 0) " " kk ", "
		txt := RTrim(txt, ", ")
		ul := NxAI_KnowledgeUpdateLabel()
		if (ul != "")
			txt .= "; game update " ul
		if (k.updated != "")
			txt .= "; researched " k.updated
		lines.Push("[OK] " txt ".")
		okN += 1
	} else {
		lines.Push("[WARN] Bee Swarm knowledge file missing. Press Research now.")
		warnN += 1
	}
	missing := ""
	try {
		for p in [NxSw_TrainerPath(), NxAI_BgWorkerPath(), A_WorkingDir "\tools\nxai_research.ahk", A_WorkingDir "\tools\nxai_train.ahk"] {
			if !FileExist(p)
				missing .= (missing != "" ? ", " : "") p
		}
	} catch {
		missing := "tool path check failed"
	}
	if (missing = "") {
		lines.Push("[OK] Trainer, worker and research tools are present.")
		okN += 1
	} else {
		lines.Push("[WARN] Missing tool file(s): " missing ".")
		warnN += 1
	}
	try {
		lines.Push("[OK] Settings: NxAI " (NxAI_Enabled() ? "on" : "off") ", field view " (NxAI_Get("FieldView", "1") != 0 ? "on" : "off") ", tokens " (NxAI_Get("CollectTokens", "1") != 0 ? "on" : "off") ", sweep watch " (NxAI_Get("SweepWatch", "1") != 0 ? "on" : "off") ", farm field " NxAI_GatherFieldChoice() ".")
		okN += 1
	} catch {
	}
	try {
		if NxSw_WebTrainDue()
			lines.Push("[INFO] The knowledge file is newer than the sweep brain: press Train on web (background training also retrains it).")
	} catch {
	}
	out := ""
	for l in lines
		out .= (out != "" ? "`n" : "") l
	out .= "`nNxAI check: " okN " OK, " warnN " warning" (warnN = 1 ? "" : "s") "."
	return out
}
