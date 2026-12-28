/*
Nexa Macro - NxAI sweep brain background training (log harvest, gate, versions)

This file is part of Nexa Macro. Our source code will always be open and available.

Nexa Macro is free software: you can redistribute it and/or modify it under the terms of the GNU General Public License as published by the Free Software Foundation,
either version 3 of the License, or (at your option) any later version.

Nexa Macro is distributed in the hope that it will be useful, but WITHOUT ANY WARRANTY; without even the implied warranty of MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See the GNU General Public License for more details.

You should have received a copy of the GNU General Public License along with Nexa Macro (see LICENSE.md). If not, see <https://www.gnu.org/licenses/>.

Sweep brain training works like the token brain (lib\nxai_bgtrain.ahk):
  1. The sweep watch writes one labelled look row per decision into settings\nxai_sweep.log
     ("<time> row<TAB>label<TAB>tok1..tok12<TAB>d1..d7"; label 1 = edge, 0 = not edge;
     the 12 token ids and 7 dense values are the model input sample).
  2. NxSw_HarvestLog() copies new rows into settings\nxai_sweep_samples.tsv (deduplicated,
     capped at NxSw_MaxSamples, newest kept). The hidden worker calls it every loop.
  3. When at least BgTrainEvery new rows arrived, the worker starts tools\nxai_sweep_train.ahk
     hidden. The trainer mixes the real rows with generated field-simulation looks. Every 4th
     real row is held out for validation and never trained on.
  4. Gate: a new sweep model is kept only when (a) its generated hard-holdout accuracy is not
     more than 2 points below the current model, and (b) its agreement with the auto labels on
     the held-out real rows is at least 85% (when at least 8 rows exist). A rejected model is
     not saved; the current model stays. A candidate that does not meet its mastery targets
     also must score better than the current model to be saved.
  5. Every kept model is saved as lib\nxai_sweep_versions\vNNN.ini with a score in
     lib\nxai_sweep_versions\index.ini (up to 12 versions), then copied to
     lib\nxai_sweep_learned.ini. The sweep watch reloads it by itself when the file changes.
     NxSw_UseBest() restores the version with the highest score.
  6. Self-training until the measured targets are met (v1.9.0, token MLP in v2.0.0): the trainer itself mines its
     own failed self-play legs and tunes minProb on a tuning set. When the deployed model
     still has mastery=0, the hidden worker starts
     another trainer run with a new seed every [sweep] selfTrainSec seconds. Once mastery=1
     it waits and starts again when new look rows arrive. [sweep] selfTrain=0 turns the
     automatic retries off. Mastery is a set of measured targets, not a live-game guarantee.
  7. Web training (v3.0.0): the trainer reads field shapes from lib\nxai_knowledge.ini
     [fieldinfo] and writes webFields / webSource / webStamp into the model [meta].
     NxSw_WebTrainDue() is true when the knowledge file has usable fields and its updated
     stamp differs from the deployed model webStamp, so the hidden worker retrains the
     sweep brain after every research refresh (new game fields or sizes).

Real sweep look rows are auto-labelled by the watch, so they can be wrong. The gate protects
the current model.
*/

NxSw_SamplesPath() => A_WorkingDir "\settings\nxai_sweep_samples.tsv"
NxSw_LockPath() => A_WorkingDir "\settings\nxai_sweep_train.lock"
NxSw_TrainerPath() => A_WorkingDir "\tools\nxai_sweep_train.ahk"
NxSw_MaxSamples() => 4000

; Self-training settings from lib\nxai_model.ini [sweep]: enabled (selfTrain), everySec
; (selfTrainSec) and rounds (selfRounds, max self-play mining rounds per trainer run).
NxSw_SelfCfg() {
	enabled := 1, everySec := 120, rounds := 4
	try {
		v := NxAI_Model("sweep", "selfTrain", "1")
		enabled := (IsNumber(v) && (v + 0) = 0) ? 0 : 1
	} catch {
	}
	try {
		v := NxAI_Model("sweep", "selfTrainSec", "120")
		if IsNumber(v)
			everySec := Integer(v + 0)
	} catch {
	}
	try {
		v := NxAI_Model("sweep", "selfRounds", "4")
		if IsNumber(v)
			rounds := Integer(v + 0)
	} catch {
	}
	if (everySec < 30)
		everySec := 30
	if (everySec > 3600)
		everySec := 3600
	if (rounds < 0)
		rounds := 0
	if (rounds > 8)
		rounds := 8
	return {enabled: enabled, everySec: everySec, rounds: rounds}
}

; True when a self-training retry is due: no previous attempt, or at least cooldownSec
; seconds since the last attempt stamp (A_Now format, YYYYMMDDHH24MISS).
NxSw_SelfDue(lastTry, cooldownSec) {
	lastTry := Trim(lastTry "")
	if (StrLen(lastTry) < 14 || !IsNumber(lastTry))
		return 1
	elapsed := 0
	try elapsed := DateDiff(A_Now, lastTry, "Seconds")
	catch
		return 1
	return (elapsed >= cooldownSec) ? 1 : 0
}

; Parses "<label><TAB>tok1..tok12<TAB>d1..d7" starting at parts[start].
; Returns {y: 0/1, x: {tok, dense}} or "" when it is not a valid sample.
NxSw_ParseSampleParts(parts, start) {
	if !IsObject(parts) || parts.Length < start + NxSw_SampleCount()
		return ""
	ys := Trim(parts[start])
	if (ys != "0" && ys != "1")
		return ""
	tok := []
	i := 1
	while (i <= NxSw_SeqLen()) {
		v := Trim(parts[start + i])
		if !IsNumber(v)
			return ""
		t := Integer(v + 0)
		if (t < 1 || t >= NxSw_Vocab())
			return ""
		tok.Push(t)
		i += 1
	}
	dense := []
	i := 1
	while (i <= NxSw_DenseCount()) {
		v := Trim(parts[start + NxSw_SeqLen() + i])
		if !IsNumber(v)
			return ""
		dense.Push(v + 0)
		i += 1
	}
	return {y: ys + 0, x: {tok: tok, dense: dense}}
}

; Parses one sweep log line. Returns {y: 0/1, x: {tok, dense}} or "" when it is not a
; valid look row. Row format: "<MM-dd HH:mm:ss> row<TAB>label<TAB>tok1..tok12<TAB>d1..d7".
NxSw_ParseLogLine(line) {
	if (StrLen(line) < 24 || SubStr(line, 16, 4) != "row`t")
		return ""
	parts := StrSplit(SubStr(line, 20), "`t")
	return NxSw_ParseSampleParts(parts, 1)
}

; Parses one harvested TSV row. Returns {y, x: {tok, dense}} or "".
; TSV format: "edge<TAB>label<TAB>tok1..tok12<TAB>d1..d7".
NxSw_ParseTsvLine(t) {
	parts := StrSplit(t, "`t")
	if (parts.Length < 2 + NxSw_SampleCount() || Trim(parts[1]) != "edge")
		return ""
	return NxSw_ParseSampleParts(parts, 2)
}

; De-dupe key: label + tokens + rounded dense values.
NxSw_SampleKey(y, sample) {
	k := "edge|" y "|"
	for t in sample.tok
		k .= t ","
	for v in sample.dense
		k .= Format("{:.2f}", v + 0) ","
	return k
}

; Copies new labelled look rows from settings\nxai_sweep.log into settings\nxai_sweep_samples.tsv.
; Rows are de-duplicated by label, tokens and rounded dense values; the newest
; NxSw_MaxSamples() rows are kept. Returns the number of rows added. Never throws.
NxSw_HarvestLog() {
	try {
		logPath := A_WorkingDir "\settings\nxai_sweep.log"
		if !FileExist(logPath)
			return 0
		txt := ""
		try txt := FileRead(logPath, "UTF-8")
		catch
			return 0
		samplesPath := NxSw_SamplesPath()
		keys := Map(), existing := []
		if FileExist(samplesPath) {
			etxt := ""
			try etxt := FileRead(samplesPath, "UTF-8")
			for line in StrSplit(etxt, "`n", "`r") {
				t := Trim(line)
				if (t = "" || SubStr(t, 1, 1) = ";")
					continue
				row := NxSw_ParseTsvLine(t)
				if !IsObject(row)
					continue
				kp := NxSw_SampleKey(row.y, row.x)
				if !keys.Has(kp) {
					keys[kp] := 1
					existing.Push(t)
				}
			}
		}
		rows := []
		for line in StrSplit(txt, "`n", "`r") {
			row := NxSw_ParseLogLine(line)
			if !IsObject(row)
				continue
			kp := NxSw_SampleKey(row.y, row.x)
			if keys.Has(kp)
				continue
			keys[kp] := 1
			s := "edge`t" row.y
			for t in row.x.tok
				s .= "`t" t
			for v in row.x.dense
				s .= "`t" Format("{:.5f}", v + 0)
			rows.Push(s)
		}
		if (rows.Length = 0)
			return 0
		all := existing
		for s in rows
			all.Push(s)
		maxRows := NxSw_MaxSamples()
		startIdx := Max(1, all.Length - maxRows + 1)
		try {
			if !DirExist(A_WorkingDir "\settings")
				DirCreate(A_WorkingDir "\settings")
			tmp := samplesPath ".tmp"
			f := FileOpen(tmp, "w", "UTF-8")
			if !IsObject(f)
				return 0
			f.Write("; NxAI sweep look rows harvested from settings\nxai_sweep.log: edge<TAB>label<TAB>tokens t1..t12<TAB>dense d1..d7 (auto-labelled by the sweep watch)`r`n")
			i := startIdx
			while (i <= all.Length) {
				f.Write(all[i] "`r`n")
				i += 1
			}
			f.Close()
			FileMove tmp, samplesPath, 1
		} catch {
			return 0
		}
		return rows.Length
	} catch {
		return 0
	}
}

; Counts the harvested sweep look rows: {total, pos, neg}.
NxSw_SampleInfo() {
	out := {total: 0, pos: 0, neg: 0}
	path := NxSw_SamplesPath()
	if !FileExist(path)
		return out
	try txt := FileRead(path, "UTF-8")
	catch
		return out
	for line in StrSplit(txt, "`n", "`r") {
		t := Trim(line)
		if (t = "" || SubStr(t, 1, 1) = ";")
			continue
		parts := StrSplit(t, "`t")
		if (parts.Length < 2 + NxSw_SampleCount() || Trim(parts[1]) != "edge")
			continue
		out.total += 1
		if (Trim(parts[2]) = "1")
			out.pos += 1
		else
			out.neg += 1
	}
	return out
}

; True when the researched knowledge file has usable field data and its updated stamp
; differs from the deployed sweep model webStamp (v3.0.0). The hidden worker then retrains
; the sweep brain with the new web field shapes. Never throws.
NxSw_WebTrainDue() {
	try {
		k := NxAI_KnowledgeRead()
		if (!k.exists || k.updated = "")
			return 0
		usable := 0
		for f in NxAI_KnowledgeFieldInfos(1) {
			if IsObject(f) && f["w"] >= 2 && f["h"] >= 2
				usable += 1
		}
		if (usable < 5)
			return 0
		m := NxSw_Meta(NxSw_ModelPath())
		if !m["hasModel"]
			return 1
		return (Trim(m["webStamp"] "") = Trim(k.updated)) ? 0 : 1
	} catch {
		return 0
	}
}

; Model metadata from a sweep model INI (or the current one when path is empty).
NxSw_Meta(path := "") {
	if (path = "")
		path := NxSw_ModelPath()
	m := Map("hasModel", 0, "version", 0, "trained", "", "samples", 0, "realSamples", 0
		, "acc", 0.0, "hardAcc", 0.0, "tpr", 0.0, "fpr", 0.0
		, "cruiseMax", 0.0, "cruiseMiss", 0.0, "cruiseShare", 0.0
		, "realValAcc", 0.0, "realValN", 0, "minProb", 0.0
		, "mastery", 0, "missed", 0, "early", 0, "episodes", 0, "rounds", 0, "mined", 0
		, "webFields", 0, "webSource", "", "webStamp", "", "trainedOn", "")
	if !FileExist(path)
		return m
	sec := NxSw_IniSection(path, "meta")
	if !sec.Has("version")
		return m
	m["hasModel"] := 1
	for k in ["acc", "hardAcc", "tpr", "fpr", "cruiseMax", "cruiseMiss", "cruiseShare", "realValAcc"] {
		if sec.Has(k) && IsNumber(sec[k])
			m[k] := sec[k] + 0
	}
	for k in ["version", "samples", "realSamples", "realValN", "mastery", "missed", "early", "episodes", "rounds", "mined", "webFields"] {
		if sec.Has(k) && IsNumber(sec[k])
			m[k] := Integer(sec[k])
	}
	for k in ["webSource", "webStamp", "trainedOn"] {
		if sec.Has(k)
			m[k] := sec[k]
	}
	ese := NxSw_IniSection(path, "edge")
	if ese.Has("minProb") && IsNumber(ese["minProb"])
		m["minProb"] := ese["minProb"] + 0
	if sec.Has("trained")
		m["trained"] := sec["trained"]
	return m
}

; Quality score used to pick the "best" sweep version: hard-holdout accuracy first, then
; generated test accuracy, then agreement with the held-out auto-labelled real rows.
NxSw_Score(meta) {
	realPart := 0.0
	if (meta["realSamples"] > 0)
		realPart := meta["realValAcc"] + 0
	return 0.5 * (meta["hardAcc"] + 0) + 0.3 * (meta["acc"] + 0) + 0.2 * realPart
}

; Gate for a newly trained sweep candidate against the current model. Returns [approve, reason].
NxSw_Gate(old, cand) {
	if (cand["realSamples"] <= 0)
		return [1, "generated samples only"]
	if (old["hasModel"]) {
		if ((cand["hardAcc"] + 0) + 0.02 < (old["hardAcc"] + 0))
			return [0, "edge hard-holdout accuracy dropped by more than 2 points"]
	}
	if (cand["realValN"] >= 8 && (cand["realValAcc"] + 0) < 0.85)
		return [0, "edge agreement with held-out real look rows is below 85%"]
	return [1, "passed"]
}

; Reads lib\nxai_sweep_versions\index.ini [versions] into a Map (version key -> value).
NxSw_ReadIndex() {
	m := Map()
	sec := NxSw_IniSection(NxSw_IndexPath(), "versions")
	for k, v in sec
		m[k] := v
	return m
}

; Writes the version index as UTF-8 (one "[versions]" section).
NxSw_WriteIndex(m) {
	try {
		dir := NxSw_VersionsDir()
		if !DirExist(dir)
			DirCreate(dir)
		txt := "[versions]`r`n"
		for k, v in m
			txt .= k "=" v "`r`n"
		f := FileOpen(NxSw_IndexPath(), "w", "UTF-8")
		if IsObject(f) {
			f.Write(txt)
			f.Close()
		}
	} catch {
	}
}

; Saves tmpPath as the next version in lib\nxai_sweep_versions and records it in index.ini.
; Keeps the newest NxSw_MaxVersions() versions. Returns the version file name or "".
NxSw_SaveVersion(tmpPath, cand) {
	dir := NxSw_VersionsDir()
	try {
		if !DirExist(dir)
			DirCreate(dir)
	} catch {
		return ""
	}
	m := NxSw_ReadIndex()
	n := 0
	for k, v in m {
		if RegExMatch(k, "^v(\d+)$", &mt) {
			vn := Integer(mt[1])
			if (vn > n)
				n := vn
		}
	}
	n += 1
	name := "v" Format("{:03}", n)
	file := name ".ini"
	try FileCopy(tmpPath, dir "\" file, 1)
	catch
		return ""
	score := NxSw_Score(cand)
	m["v" n] := Format("{:.4f}", score) "|" file "|" cand["realSamples"] "|" cand["trained"]
	; prune oldest versions beyond the limit
	keys := []
	for k, v in m {
		if RegExMatch(k, "^v(\d+)$", &mt)
			keys.Push({k: k, n: Integer(mt[1]), v: v})
	}
	i := 2
	while (i <= keys.Length) {
		item := keys[i], j := i - 1
		while (j >= 1 && keys[j].n > item.n) {
			keys[j + 1] := keys[j]
			j -= 1
		}
		keys[j + 1] := item
		i += 1
	}
	limit := NxSw_MaxVersions()
	while (keys.Length > limit) {
		old := keys.RemoveAt(1)
		parts := StrSplit(old.v, "|")
		if (parts.Length >= 2)
			try FileDelete dir "\" Trim(parts[2])
		if m.Has(old.k)
			m.Delete(old.k)
	}
	NxSw_WriteIndex(m)
	return name
}

; Number of saved sweep versions (v*.ini files).
NxSw_VersionCount() {
	dir := NxSw_VersionsDir()
	if !DirExist(dir)
		return 0
	c := 0
	loop files dir "\v*.ini"
		c += 1
	return c
}

; Returns the saved sweep version with the highest score: {score, file, key, info} or "".
NxSw_BestVersion() {
	dir := NxSw_VersionsDir()
	bestScore := -1.0, bestFile := "", bestKey := "", bestInfo := ""
	m := NxSw_ReadIndex()
	for k, v in m {
		parts := StrSplit(v, "|")
		if (parts.Length < 2 || !IsNumber(parts[1]))
			continue
		file := dir "\" Trim(parts[2])
		if !FileExist(file)
			continue
		score := parts[1] + 0
		if (score > bestScore) {
			bestScore := score, bestFile := file, bestKey := k, bestInfo := v
		}
	}
	if (bestFile = "")
		return ""
	return Map("score", bestScore, "file", bestFile, "key", bestKey, "info", bestInfo)
}

; Restores the best saved sweep version into lib\nxai_sweep_learned.ini. Returns short text.
NxSw_UseBest() {
	b := NxSw_BestVersion()
	if !IsObject(b)
		return "No saved sweep versions yet."
	try FileCopy(b["file"], NxSw_ModelPath(), 1)
	catch as e
		return "Could not restore the best sweep version: " e.Message
	NxSw_Reload()
	return "Sweep brain: restored version " b["key"] " (score " Format("{:.3f}", b["score"]) ", " NxSw_InfoShort() ")."
}

; Runs tools\nxai_sweep_train.ahk hidden, applies the gate, saves a version and deploys it.
; Harvests new look rows from the sweep log first. seedArg changes the self-play mining seed
; (default 0); rounds < 0 uses [sweep] selfRounds. Returns a Map:
; {ok, deployed, report, version}. Never throws.
NxSw_TrainNow(exePath := "", seedArg := 0, rounds := -1) {
	global exe_path32
	if (exePath = "")
		exePath := (IsSet(exe_path32) && exe_path32 != "") ? exe_path32 : A_AhkPath
	if (rounds < 0)
		rounds := NxSw_SelfCfg().rounds
	if (rounds < 0)
		rounds := 0
	if (rounds > 8)
		rounds := 8
	res := Map("ok", 0, "deployed", 0, "report", "", "version", "")
	lock := NxSw_LockPath()
	try {
		if FileExist(lock) {
			stamp := FileGetTime(lock, "M")
			if (stamp != "" && DateDiff(A_Now, stamp, "Seconds") < 120) {
				res["report"] := "Sweep training is already running. Try again in a moment."
				return res
			}
		}
	} catch {
	}
	try NxSw_HarvestLog()
	try {
		if !DirExist(A_WorkingDir "\settings")
			DirCreate(A_WorkingDir "\settings")
		f := FileOpen(lock, "w", "UTF-8")
		if IsObject(f) {
			f.Write(FormatTime(A_Now, "yyyy-MM-dd HH:mm:ss"))
			f.Close()
		}
	} catch {
	}
	script := NxSw_TrainerPath()
	if !FileExist(script) {
		try FileDelete lock
		res["report"] := "Sweep trainer not found: " script
		return res
	}
	tmp := A_WorkingDir "\settings\nxai_sweep_train_tmp.ini"
	tmpLog := A_WorkingDir "\settings\nxai_sweep_train_tmp.log"
	try FileDelete tmp
	try FileDelete tmpLog
	cmd := '"' exePath '" /script "' script '" "' tmp '" "' tmpLog '" 8 "' NxSw_SamplesPath() '" ' seedArg ' ' rounds
	rc := 1
	try rc := RunWait(cmd, A_WorkingDir, "Hide")
	if (rc != 0 || !FileExist(tmp)) {
		res["report"] := "Sweep brain training failed (exit code " rc ")."
		try FileDelete tmp
		try FileDelete tmpLog
		try FileDelete lock
		return res
	}
	cand := NxSw_Meta(tmp)
	old := NxSw_Meta(NxSw_ModelPath())
	gate := NxSw_Gate(old, cand)
	approve := gate[1] ? 1 : 0
	; a candidate that does not meet the mastery targets must also score better than the
	; current model (stops non-improving self-training retries from piling up versions)
	if (approve && old["hasModel"] && (cand["mastery"] + 0) < 1) {
		oldScore := NxSw_Score(old), candScore := NxSw_Score(cand)
		if (candScore <= oldScore + 0.0001) {
			approve := 0
			gate[2] := "no improvement over the current sweep brain (score " Format("{:.4f}", candScore) " vs " Format("{:.4f}", oldScore) ")"
		}
	}
	res["ok"] := 1
	if approve {
		ver := NxSw_SaveVersion(tmp, cand)
		deployed := 0
		try {
			FileCopy(tmp, NxSw_ModelPath(), 1)
			deployed := 1
		} catch as e {
			res["report"] := "Could not save the sweep brain: " e.Message
		}
		if deployed {
			res["deployed"] := 1, res["version"] := ver
			NxSw_Reload()
			txt := "Sweep brain" (ver != "" ? " saved as " ver : "") ": hard " Round(cand["hardAcc"] * 100, 1) "% / test " Round(cand["acc"] * 100, 1) "%"
			if (cand["mastery"] >= 1)
				txt .= " (targets met"
			else
				txt .= " (targets not met yet"
			txt .= ", self-play holdout: missed " cand["missed"] ", early " cand["early"] " of " cand["episodes"] " legs"
			if (cand["rounds"] > 0)
				txt .= ", " cand["rounds"] " self-training round(s)"
			txt .= ")"
			if (cand["realSamples"] > 0)
				txt .= ", " cand["realSamples"] " real look rows, held-out agreement " Round(cand["realValAcc"] * 100, 1) "% (" cand["realValN"] " rows)"
			if (cand["webFields"] > 0)
				txt .= ", field shapes from " cand["webFields"] " researched wiki fields"
			txt .= ". Cruise safe when P(edge) <= " Format("{:.2f}", cand["cruiseMax"]) "."
			if (cand["realSamples"] > 0)
				txt .= " Gate: " gate[2] "."
			res["report"] := txt
		}
	} else {
		res["report"] := "Sweep brain not saved: " gate[2] ". The current sweep version is kept."
	}
	try FileDelete tmp
	try FileDelete tmpLog
	try FileDelete lock
	return res
}
