/*
Nexa Macro - NxAI background training (hidden worker helpers, real screenshot samples, versions)

This file is part of Nexa Macro. Our source code will always be open and available.

Nexa Macro is free software: you can redistribute it and/or modify it under the terms of the GNU General Public License as published by the Free Software Foundation,
either version 3 of the License, or (at your option) any later version.

Nexa Macro is distributed in the hope that it will be useful, but WITHOUT ANY WARRANTY; without even the implied warranty of MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See the GNU General Public License for more details.

You should have received a copy of the GNU General Public License along with Nexa Macro (see LICENSE.md). If not, see <https://www.gnu.org/licenses/>.

Background training (NxAI v1.6.0)
---------------------------------
The hidden worker tools\nxai_bgtrain.ahk runs in its own process (no window, no input, never
activates Roblox). It belongs to the main macro process and exits when that process exits.

Every [BgIntervalSec] seconds the worker:
  1. Captures the Roblox client picture without bringing Roblox to the front (PrintWindow,
     client area only). If that fails, it captures the screen only while Roblox is the front
     window, so it never learns from another app's pixels.
  2. Looks at the picture with the normal NxAI token scan. Every rule-passing candidate is
     saved as one feature row (kind, label, 8 visual features) in settings\nxai_real_samples.tsv.
     Auto labels are strict: label 1 when the current learned brain is very sure (>= 0.90)
     and the rule confidence is >= 0.50; label 0 when the brain is very sure it is not a token
     (<= 0.08). Unsure candidates are dropped. Rows are de-duplicated, and the file is capped.
  3. When at least [BgTrainEvery] new rows arrived, it starts tools\nxai_train.ahk hidden.
     The trainer mixes the real rows with the generated training rows. Every 4th real row per
     kind is held out as a real validation set and never trained on.
  4. Gate: a new model is kept only when (a) its generated hard-holdout accuracy is not more
     than 2 points below the current model, and (b) its agreement with the auto labels on the
     held-out real rows is at least 85% (per kind, when at least 8 rows exist). A rejected
     model is not saved; the current model stays.
  5. Every kept model is saved as a version in lib\nxai_versions\vNNN.ini with a score in
     lib\nxai_versions\index.ini (up to 12 versions), then copied to lib\nxai_learned.ini.
     The main script reloads lib\nxai_learned.ini by itself when the file changes.
     "Use best" restores the version with the highest score.

Real sample rows are auto-labelled, so they can be wrong. The gate protects the current model.

Auto research (NxAI v2.0.0): the same worker refreshes lib\nxai_knowledge.ini from the
community wiki every [research] everyDays days (lib\nxai_research.ahk). It runs at most
once per period and failures are logged without stopping the worker.

Web training (NxAI v3.0.0): when the researched knowledge file has usable field data and
its updated stamp differs from the deployed sweep model webStamp (NxSw_WebTrainDue), the
same worker retrains the sweep brain so its field shapes come from the fresh wiki data.
A failed attempt waits 300 s before it is tried again while the current brain already
meets its targets. The knowledge source and game update are also shown on the NxAI tab.
*/

NxAI_BgVersionsDir() => A_WorkingDir "\lib\nxai_versions"
NxAI_BgSamplesPath() => A_WorkingDir "\settings\nxai_real_samples.tsv"
NxAI_BgStatePath() => A_WorkingDir "\settings\nxai_bgtrain.ini"
NxAI_BgLockPath() => A_WorkingDir "\settings\nxai_bgtrain.lock"
NxAI_BgStopPath() => A_WorkingDir "\settings\nxai_bgtrain.stop"
NxAI_BgPidPath() => A_WorkingDir "\settings\nxai_bgtrain.pid"
NxAI_BgWorkerPath() => A_WorkingDir "\tools\nxai_bgtrain.ahk"
NxAI_BgIndexPath() => NxAI_BgVersionsDir() "\index.ini"
NxAI_BgMaxVersions() => 12

; Settings from settings\nxai_config.ini with defaults from lib\nxai_model.ini [config_defaults].
NxAI_BgCfg() {
	enabled := (NxAI_Get("BackgroundTrain", NxAI_Model("config_defaults", "BackgroundTrain", "1")) != 0) ? 1 : 0
	interval := NxAI_BgNum(NxAI_Get("BgIntervalSec", NxAI_Model("config_defaults", "BgIntervalSec", "20")), 20, 5, 600)
	trainEvery := NxAI_BgNum(NxAI_Get("BgTrainEvery", NxAI_Model("config_defaults", "BgTrainEvery", "24")), 24, 8, 500)
	maxSamples := NxAI_BgNum(NxAI_Get("BgMaxSamples", NxAI_Model("config_defaults", "BgMaxSamples", "4000")), 4000, 200, 50000)
	return {enabled: enabled, interval: Integer(interval), trainEvery: Integer(trainEvery), maxSamples: Integer(maxSamples)}
}

NxAI_BgNum(v, def, lo, hi) {
	if !IsNumber(v)
		return def
	n := v + 0
	if (n < lo)
		return lo
	if (n > hi)
		return hi
	return n
}

; ---------------------------------------------------------------------------
; Real screenshot samples (settings\nxai_real_samples.tsv)
; Row: kind<TAB>label<TAB>f1<TAB>...<TAB>f8
; ---------------------------------------------------------------------------

NxAI_BgSampleKey(kind, feat, y) {
	s := kind "|" y "|"
	for v in feat
		s .= Format("{:.2f}", v + 0) ","
	return s
}

; Reads the sample file: {total, pos, neg, honey, treat, keys: Map}.
NxAI_BgReadSamples(path := "") {
	if (path = "")
		path := NxAI_BgSamplesPath()
	out := {total: 0, pos: 0, neg: 0, honey: 0, treat: 0, keys: Map()}
	if !FileExist(path)
		return out
	try txt := FileRead(path, "UTF-8")
	catch
		return out
	for line in StrSplit(txt, "`n", "`r") {
		line := Trim(line)
		if (line = "" || SubStr(line, 1, 1) = ";")
			continue
		parts := StrSplit(line, "`t")
		if (parts.Length < 10)
			continue
		kind := StrLower(Trim(parts[1]))
		if (kind != "honey" && kind != "treat")
			continue
		y := (Trim(parts[2]) = "1") ? 1 : 0
		feat := []
		ok := 1
		Loop 8 {
			v := Trim(parts[2 + A_Index])
			if !IsNumber(v) {
				ok := 0
				break
			}
			feat.Push(v + 0)
		}
		if !ok
			continue
		out.total += 1
		if y
			out.pos += 1
		else
			out.neg += 1
		if (kind = "honey")
			out.honey += 1
		else
			out.treat += 1
		out.keys[NxAI_BgSampleKey(kind, feat, y)] := 1
	}
	return out
}

; Appends rows (Array of [kind, label, f1..f8]) to the sample file. Returns rows added.
NxAI_BgAppendSamples(rows) {
	if !IsObject(rows) || rows.Length = 0
		return 0
	path := NxAI_BgSamplesPath()
	try {
		if !DirExist(A_WorkingDir "\settings")
			DirCreate(A_WorkingDir "\settings")
		needHead := !FileExist(path)
		f := FileOpen(path, "a", "UTF-8")
		if !IsObject(f)
			return 0
		if needHead
			f.Write("; NxAI real screenshot samples: kind<TAB>label<TAB>f1..f8 (auto-labelled by the previous model)`r`n")
		for row in rows {
			line := ""
			for i, v in row {
				if (i <= 2)
					line .= (i > 1 ? "`t" : "") v
				else
					line .= "`t" Format("{:.5f}", v + 0)
			}
			f.Write(line "`r`n")
		}
		f.Close()
		return rows.Length
	} catch {
		return 0
	}
}

; Keeps only the newest maxRows sample rows (and the header). Returns rows kept.
NxAI_BgTrimSamples(maxRows) {
	path := NxAI_BgSamplesPath()
	if !FileExist(path)
		return 0
	try txt := FileRead(path, "UTF-8")
	catch
		return 0
	head := [], data := []
	for line in StrSplit(txt, "`n", "`r") {
		t := Trim(line)
		if (t = "")
			continue
		if (SubStr(t, 1, 1) = ";") {
			if !data.Length
				head.Push(line)
		} else {
			data.Push(line)
		}
	}
	if (data.Length <= maxRows)
		return data.Length
	tmp := path ".tmp"
	try {
		f := FileOpen(tmp, "w", "UTF-8")
		for l in head
			f.Write(l "`r`n")
		i := data.Length - maxRows + 1
		while (i <= data.Length) {
			f.Write(data[i] "`r`n")
			i += 1
		}
		f.Close()
		FileMove tmp, path, 1
	} catch {
		try FileDelete tmp
		return data.Length
	}
	return maxRows
}

; Samples one captured bitmap. Auto labels come from the current learned brain:
;   positive: learned probability >= 0.90 and rule confidence >= 0.50
;   negative: learned probability <= 0.08
; Returns the number of rows added to the sample file.
NxAI_BgSampleFrame(bmp, maxPosPerKind := 4, maxNegPerKind := 2) {
	if !bmp
		return 0
	cfg := NxAI_BgCfg()
	raw := []
	try NxAI_FindTokens(bmp, raw, 1)
	catch
		return 0
	if !IsObject(raw) || raw.Length = 0
		return 0
	info := NxAI_BgReadSamples()
	if (info.total >= cfg.maxSamples)
		return 0
	added := []
	posH := 0, negH := 0, posT := 0, negT := 0
	for c in raw {
		if !IsObject(c) || !c.HasProp("feat") || !c.HasProp("lp") || !c.HasProp("type")
			continue
		lp := c.lp + 0
		if (lp < 0)
			continue
		rc := c.HasProp("ruleConf") ? c.ruleConf + 0 : 0
		y := -1
		if (lp >= 0.90 && rc >= 0.50)
			y := 1
		else if (lp <= 0.08)
			y := 0
		if (y < 0)
			continue
		kind := (c.type = "treat") ? "treat" : "honey"
		if (y = 1) {
			if (kind = "honey") {
				if (posH >= maxPosPerKind)
					continue
			} else {
				if (posT >= maxPosPerKind)
					continue
			}
		} else {
			if (kind = "honey") {
				if (negH >= maxNegPerKind)
					continue
			} else {
				if (negT >= maxNegPerKind)
					continue
			}
		}
		key := NxAI_BgSampleKey(kind, c.feat, y)
		if info.keys.Has(key)
			continue
		row := [kind, y]
		for v in c.feat
			row.Push(v + 0)
		added.Push(row)
		info.keys[key] := 1
		if (y = 1) {
			if (kind = "honey")
				posH += 1
			else
				posT += 1
		} else {
			if (kind = "honey")
				negH += 1
			else
				negT += 1
		}
		if (info.total + added.Length >= cfg.maxSamples)
			break
	}
	if (added.Length = 0)
		return 0
	return NxAI_BgAppendSamples(added)
}

; ---------------------------------------------------------------------------
; Hidden capture of the Roblox client (no activation, no input)
; ---------------------------------------------------------------------------

NxAI_BgRobloxHwnd() {
	hwnd := 0
	try hwnd := WinExist("Roblox ahk_exe RobloxPlayerBeta.exe")
	if hwnd
		return hwnd
	try {
		if WinExist("Roblox ahk_exe ApplicationFrameHost.exe")
			hwnd := ControlGetHwnd("ApplicationFrameInputSinkWindow1")
	} catch {
		hwnd := 0
	}
	return hwnd ? hwnd : 0
}

; Returns 1 when a captured bitmap is almost fully black (failed PrintWindow grab).
NxAI_BgBitmapBlank(pBitmap) {
	W := 0, H := 0, Stride := 0, Scan0 := 0, BitmapData := ""
	if !NxAI_LockBitmap(pBitmap, &W, &H, &Stride, &Scan0, &BitmapData)
		return 1
	lit := 0
	yi := 0
	while (yi < 9) {
		fy := 0.08 + 0.10 * yi
		xi := 0
		while (xi < 9) {
			fx := 0.08 + 0.10 * xi
			x := Min(W - 1, Max(0, Round(W * fx)))
			y := Min(H - 1, Max(0, Round(H * fy)))
			p := NumGet(Scan0 + y * Stride + x * 4, "uint")
			r := (p >> 16) & 0xFF, g := (p >> 8) & 0xFF, b := p & 0xFF
			if (r + g + b > 45)
				lit += 1
			xi += 1
		}
		yi += 1
	}
	NxAI_UnlockBitmap(pBitmap, &BitmapData)
	return (lit < 4) ? 1 : 0
}

; Grabs the Roblox client area with PrintWindow (works while Roblox is behind other windows).
; Returns a GDI+ bitmap or 0. PW_CLIENTONLY (1) + PW_RENDERFULLCONTENT (2).
NxAI_BgCaptureWindow(hwnd) {
	try {
		if !hwnd || !DllCall("IsWindow", "Ptr", hwnd)
			return 0
		rc := Buffer(16, 0)
		if !DllCall("GetClientRect", "Ptr", hwnd, "Ptr", rc)
			return 0
		w := NumGet(rc, 8, "Int"), h := NumGet(rc, 12, "Int")
		if (w < 80 || h < 80)
			return 0
		hdc := CreateCompatibleDC()
		if !hdc
			return 0
		hbm := CreateDIBSection(w, h, hdc)
		if !hbm {
			DeleteDC(hdc)
			return 0
		}
		obm := SelectObject(hdc, hbm)
		ok := 0
		try ok := PrintWindow(hwnd, hdc, 3)
		if !ok
			try ok := PrintWindow(hwnd, hdc, 1)
		pBitmap := 0
		if ok
			pBitmap := Gdip_CreateBitmapFromHBITMAP(hbm)
		SelectObject(hdc, obm)
		DeleteObject(hbm)
		DeleteDC(hdc)
		if !pBitmap || pBitmap <= 0
			return 0
		if NxAI_BgBitmapBlank(pBitmap) {
			Gdip_DisposeImage(pBitmap)
			return 0
		}
		return pBitmap
	} catch {
		return 0
	}
}

; Screen capture of the Roblox client rect (only used when Roblox is the front window).
NxAI_BgScreenCapture(hwnd) {
	try {
		WinGetClientPos(&x, &y, &w, &h, "ahk_id " hwnd)
		if (w < 80 || h < 80)
			return 0
		bm := Gdip_BitmapFromScreen(x "|" y "|" w "|" h)
		if !bm || bm <= 0
			return 0
		if NxAI_BgBitmapBlank(bm) {
			Gdip_DisposeImage(bm)
			return 0
		}
		return bm
	} catch {
		return 0
	}
}

; One background capture: PrintWindow first, screen only when Roblox is in front.
NxAI_BgCapture() {
	hwnd := NxAI_BgRobloxHwnd()
	if !hwnd
		return 0
	bmp := 0
	try bmp := NxAI_BgCaptureWindow(hwnd)
	if bmp
		return bmp
	try {
		if WinActive("ahk_id " hwnd)
			return NxAI_BgScreenCapture(hwnd)
	} catch {
	}
	return 0
}

; ---------------------------------------------------------------------------
; Model metadata, gate and versions
; ---------------------------------------------------------------------------

NxAI_BgMeta(path) {
	m := Map("hasModel", 0, "version", 0, "trained", "", "samples", 0, "realSamples", 0
		, "accHoney", 0.0, "accTreat", 0.0, "hardHoney", 0.0, "hardTreat", 0.0
		, "realValHoney", 0.0, "realValTreat", 0.0, "realValNHoney", 0, "realValNTreat", 0)
	if !FileExist(path)
		return m
	sec := NxAI_IniSection(path, "meta")
	if !sec.Has("version")
		return m
	m["hasModel"] := 1
	for k in ["accHoney", "accTreat", "hardHoney", "hardTreat", "realValHoney", "realValTreat"] {
		if sec.Has(k) && IsNumber(sec[k])
			m[k] := sec[k] + 0
	}
	for k in ["version", "samples", "realSamples", "realValNHoney", "realValNTreat"] {
		if sec.Has(k) && IsNumber(sec[k])
			m[k] := Integer(sec[k])
	}
	if sec.Has("trained")
		m["trained"] := sec["trained"]
	return m
}

; Quality score used to pick the "best" version: hard-holdout accuracy first, then the
; generated test accuracy, then agreement with the held-out auto-labelled real rows.
NxAI_BgScore(meta) {
	minHard := Min(meta["hardHoney"], meta["hardTreat"])
	minAcc := Min(meta["accHoney"], meta["accTreat"])
	realPart := 0.0
	if (meta["realSamples"] > 0)
		realPart := Min(meta["realValHoney"], meta["realValTreat"])
	return 0.5 * minHard + 0.3 * minAcc + 0.2 * realPart
}

; Gate for a newly trained candidate against the current model. Returns [approve, reason].
NxAI_BgGate(old, cand) {
	if (cand["realSamples"] <= 0)
		return [1, "generated samples only"]
	if (old["hasModel"]) {
		if (Min(cand["hardHoney"], cand["hardTreat"]) + 0.02 < Min(old["hardHoney"], old["hardTreat"]))
			return [0, "hard-holdout accuracy dropped by more than 2 points"]
	}
	if (cand["realValNHoney"] >= 8 && cand["realValHoney"] < 0.85)
		return [0, "honey agreement with held-out real screen samples is below 85%"]
	if (cand["realValNTreat"] >= 8 && cand["realValTreat"] < 0.85)
		return [0, "treat agreement with held-out real screen samples is below 85%"]
	return [1, "passed"]
}

; Saves tmpPath as the next version in lib\nxai_versions and records it in index.ini.
; Keeps the newest NxAI_BgMaxVersions() versions. Returns the version file name or "".
NxAI_BgSaveVersion(tmpPath, cand) {
	dir := NxAI_BgVersionsDir()
	try {
		if !DirExist(dir)
			DirCreate(dir)
	} catch {
		return ""
	}
	idx := NxAI_BgIndexPath()
	sec := NxAI_IniSection(idx, "versions")
	n := 0
	for k, v in sec {
		if RegExMatch(k, "^v(\d+)$", &m) {
			vn := Integer(m[1])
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
	score := NxAI_BgScore(cand)
	val := Format("{:.4f}", score) "|" file "|" cand["realSamples"] "|" cand["trained"]
	try IniWrite val, idx, "versions", "v" n
	; prune oldest versions beyond the limit
	keys := []
	for k, v in NxAI_IniSection(idx, "versions") {
		if RegExMatch(k, "^v(\d+)$", &m)
			keys.Push({k: k, n: Integer(m[1]), v: v})
	}
	; sort by version number, ascending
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
	limit := NxAI_BgMaxVersions()
	while (keys.Length > limit) {
		old := keys.RemoveAt(1)
		parts := StrSplit(old.v, "|")
		if (parts.Length >= 2)
			try FileDelete dir "\" Trim(parts[2])
		try IniDelete idx, "versions", old.k
	}
	return name
}

; Returns the highest version name in the index ("" when none).
NxAI_BgLatestVersionKey() {
	sec := NxAI_IniSection(NxAI_BgIndexPath(), "versions")
	bestN := 0, bestK := ""
	for k, v in sec {
		if RegExMatch(k, "^v(\d+)$", &m) {
			vn := Integer(m[1])
			if (vn > bestN)
				bestN := vn, bestK := k
		}
	}
	return bestK
}

NxAI_BgVersionCount() {
	dir := NxAI_BgVersionsDir()
	if !DirExist(dir)
		return 0
	c := 0
	loop files dir "\v*.ini"
		c += 1
	return c
}

; Returns the saved version with the highest score: {score, file, key, info} or "".
NxAI_BgBestVersion() {
	dir := NxAI_BgVersionsDir()
	idx := NxAI_BgIndexPath()
	bestScore := -1.0, bestFile := "", bestKey := "", bestInfo := ""
	for k, v in NxAI_IniSection(idx, "versions") {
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

; Restores the best saved version into lib\nxai_learned.ini. Returns report text.
NxAI_BgUseBest() {
	b := NxAI_BgBestVersion()
	if !IsObject(b)
		return "No saved NxAI versions yet.`nRun background training or press Train Now first."
	try FileCopy(b["file"], NxAI_LearnPath(), 1)
	catch as e
		return "Could not restore the best version: " e.Message
	NxAI_LearnReload()
	parts := StrSplit(b["info"], "|")
	rs := (parts.Length >= 3) ? parts[3] : "0"
	tr := (parts.Length >= 4) ? parts[4] : ""
	return "Restored NxAI version " b["key"] " (score " Format("{:.3f}", b["score"]) ", " rs " real screen samples, trained " tr ").`n" NxAI_LearnInfoText()
}

; ---------------------------------------------------------------------------
; Training run, state, worker control
; ---------------------------------------------------------------------------

; Runs tools\nxai_train.ahk hidden, applies the gate, saves a version and deploys it.
; Returns a Map: {ok, deployed, report, version, cand, old, gate}. Never throws.
NxAI_BgTrainNow(exePath := "", forceDeploy := 0) {
	global exe_path32
	if (exePath = "")
		exePath := (IsSet(exe_path32) && exe_path32 != "") ? exe_path32 : A_AhkPath
	res := Map("ok", 0, "deployed", 0, "report", "", "version", "", "cand", "", "old", "", "gate", "")
	lock := NxAI_BgLockPath()
	try {
		if FileExist(lock) {
			stamp := FileGetTime(lock, "M")
			if (stamp != "" && DateDiff(A_Now, stamp, "Seconds") < 90) {
				res["report"] := "Training is already running (background worker). Try again in a moment."
				return res
			}
		}
	} catch {
	}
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
	script := A_WorkingDir "\tools\nxai_train.ahk"
	if !FileExist(script) {
		try FileDelete lock
		res["report"] := "Trainer not found:`n" script
		return res
	}
	tmp := A_WorkingDir "\settings\nxai_train_tmp.ini"
	tmpLog := A_WorkingDir "\settings\nxai_train_tmp.log"
	try FileDelete tmp
	try FileDelete tmpLog
	cmd := '"' exePath '" /script "' script '" "' tmp '" "' tmpLog '" 20 "' NxAI_BgSamplesPath() '"'
	rc := 1
	try rc := RunWait(cmd, A_WorkingDir, "Hide")
	if (rc != 0 || !FileExist(tmp)) {
		res["report"] := "Training failed (exit code " rc ").`nPress Train Now again."
		try FileDelete tmp
		try FileDelete tmpLog
		try FileDelete lock
		return res
	}
	cand := NxAI_BgMeta(tmp)
	old := NxAI_BgMeta(NxAI_LearnPath())
	gate := NxAI_BgGate(old, cand)
	approve := (forceDeploy || gate[1]) ? 1 : 0
	res["ok"] := 1, res["cand"] := cand, res["old"] := old, res["gate"] := gate
	ver := ""
	if approve {
		ver := NxAI_BgSaveVersion(tmp, cand)
		deployed := 0
		try {
			FileCopy(tmp, NxAI_LearnPath(), 1)
			deployed := 1
		} catch as e {
			res["report"] := "Could not save the new model: " e.Message
		}
		if deployed {
			res["deployed"] := 1, res["version"] := ver
			NxAI_LearnReload()
			text := NxAI_LearnInfoText()
			if (ver != "")
				text := "Saved version " ver ".`n" text
			if (cand["realSamples"] > 0)
				text .= "`nGate: " gate[2] " (" cand["realSamples"] " real screen samples)."
			res["report"] := text
		}
	} else {
		res["report"] := "New model was not saved: " gate[2] ".`nThe current NxAI version is kept.`n" NxAI_LearnInfoText()
	}
	try FileDelete tmp
	try FileDelete tmpLog
	try FileDelete lock
	return res
}

; State file (settings\nxai_bgtrain.ini [state]) written by the worker.
NxAI_BgReadState() {
	m := Map("pid", 0, "heartbeat", 0, "frames", 0, "samples", 0, "lastTrainSamples", 0, "lastResult", "", "lastVersion", ""
		, "sweepSamples", 0, "sweepLastTrainSamples", 0, "sweepLastVersion", "", "sweepLastResult", ""
		, "sweepLastTry", "", "sweepTries", 0, "sweepMastery", 0, "researchLastTry", "", "researchResult", "")
	sec := NxAI_IniSection(NxAI_BgStatePath(), "state")
	for k in ["pid", "heartbeat", "frames", "samples", "lastTrainSamples", "sweepSamples", "sweepLastTrainSamples", "sweepTries", "sweepMastery"] {
		if sec.Has(k) && IsNumber(sec[k])
			m[k] := Integer(sec[k])
	}
	if sec.Has("lastResult")
		m["lastResult"] := sec["lastResult"]
	if sec.Has("lastVersion")
		m["lastVersion"] := sec["lastVersion"]
	if sec.Has("sweepLastResult")
		m["sweepLastResult"] := sec["sweepLastResult"]
	if sec.Has("sweepLastVersion")
		m["sweepLastVersion"] := sec["sweepLastVersion"]
	if sec.Has("sweepLastTry")
		m["sweepLastTry"] := sec["sweepLastTry"]
	if sec.Has("researchLastTry")
		m["researchLastTry"] := sec["researchLastTry"]
	if sec.Has("researchResult")
		m["researchResult"] := sec["researchResult"]
	return m
}

NxAI_BgWriteState(m) {
	; One write for the whole file so the main script never reads a half-written state
	; (UTF-16 so IniRead handles the text the same way as the other NxAI ini files).
	path := NxAI_BgStatePath()
	txt := "[state]`r`n"
	for k, v in m
		txt .= k "=" v "`r`n"
	try {
		f := FileOpen(path, "w", "UTF-16")
		if IsObject(f) {
			f.Write(txt)
			f.Close()
		}
	} catch {
	}
}

; Reads the worker PID file. Returns 0 when missing or not a number.
NxAI_BgReadPid() {
	txt := ""
	try {
		if FileExist(NxAI_BgPidPath())
			txt := FileRead(NxAI_BgPidPath(), "UTF-8")
	} catch {
		txt := ""
	}
	txt := RegExReplace(txt, "[^0-9]", "")
	return (txt != "") ? Integer(txt) : 0
}

; The worker writes its own PID (Run's return value can be empty on some systems).
NxAI_BgWritePid(pid) {
	try {
		f := FileOpen(NxAI_BgPidPath(), "w", "UTF-8-RAW")
		if IsObject(f) {
			f.Write(pid)
			f.Close()
		}
	} catch {
	}
}

NxAI_BgWorkerAlive() {
	pid := NxAI_BgReadPid()
	if (pid <= 0)
		return 0
	return ProcessExist(pid) ? 1 : 0
}

; Starts the hidden worker if background training is on and no worker is alive.
; The worker writes settings\nxai_bgtrain.pid itself, so this waits briefly for that file.
; Returns 1 when the worker is alive, else 0.
NxAI_BgStartWorker() {
	global exe_path32
	cfg := NxAI_BgCfg()
	if !cfg.enabled
		return 0
	if NxAI_BgWorkerAlive()
		return 1
	if !FileExist(NxAI_BgWorkerPath())
		return 0
	try FileDelete(NxAI_BgStopPath())
	try FileDelete(NxAI_BgPidPath())
	exe := (IsSet(exe_path32) && exe_path32 != "") ? exe_path32 : A_AhkPath
	try {
		if !DirExist(A_WorkingDir "\settings")
			DirCreate(A_WorkingDir "\settings")
	} catch {
	}
	parent := DllCall("GetCurrentProcessId", "UInt")
	cmd := '"' exe '" /script "' NxAI_BgWorkerPath() '" ' parent
	try Run(cmd, A_WorkingDir, "Hide")
	catch
		return 0
	Loop 15 {
		if NxAI_BgWorkerAlive()
			return 1
		Sleep 100
	}
	return 0
}

; Stops the hidden worker (stop flag, short wait, then ProcessClose as a last resort).
NxAI_BgStopWorker() {
	pid := NxAI_BgReadPid()
	try {
		f := FileOpen(NxAI_BgStopPath(), "w", "UTF-8-RAW")
		if IsObject(f) {
			f.Write("stop")
			f.Close()
		}
	} catch {
	}
	if (pid > 0) {
		Loop 15 {
			if !ProcessExist(pid)
				break
			Sleep 100
		}
		if ProcessExist(pid)
			try ProcessClose(pid)
	}
	try FileDelete(NxAI_BgPidPath())
	try FileDelete(NxAI_BgStopPath())
	return 1
}

; Hidden worker main loop. Exits when the parent macro exits or BackgroundTrain is off.
NxAI_BgWorkerMain() {
	parentPid := (A_Args.Length >= 1 && IsNumber(A_Args[1])) ? Integer(A_Args[1]) : 0
	myPid := DllCall("GetCurrentProcessId", "UInt")
	try FileDelete(NxAI_BgStopPath())
	NxAI_BgWritePid(myPid)
	state := NxAI_BgReadState()
	lastTrainSamples := state["lastTrainSamples"]
	lastResult := state["lastResult"]
	lastVersion := state["lastVersion"]
	frames := 0
	startRows := NxAI_BgReadSamples().total
	if (lastTrainSamples > startRows + 500)
		lastTrainSamples := 0
	if (lastTrainSamples < 0)
		lastTrainSamples := 0
	swTotal := NxSw_SampleInfo().total
	swLastTrain := state["sweepLastTrainSamples"]
	swLastVersion := state["sweepLastVersion"]
	swLastResult := state["sweepLastResult"]
	swLastTry := state["sweepLastTry"]
	swTries := state["sweepTries"]
	swMastery := state["sweepMastery"]
	researchLastTry := state["researchLastTry"]
	researchResult := state["researchResult"]
	if (swLastTrain > swTotal + 500)
		swLastTrain := 0
	if (swLastTrain < 0)
		swLastTrain := 0
	if (swTries < 0)
		swTries := 0
	loop {
		if (parentPid > 0 && !ProcessExist(parentPid))
			break
		if FileExist(NxAI_BgStopPath())
			break
		cfg := NxAI_BgCfg()
		if !cfg.enabled {
			NxAI_BgWriteState(Map("pid", myPid, "heartbeat", A_TickCount, "frames", frames
				, "lastTrainSamples", lastTrainSamples, "lastResult", lastResult, "lastVersion", lastVersion
				, "sweepSamples", swTotal, "sweepLastTrainSamples", swLastTrain
				, "sweepLastVersion", swLastVersion, "sweepLastResult", swLastResult
				, "sweepLastTry", swLastTry, "sweepTries", swTries, "sweepMastery", swMastery
				, "researchLastTry", researchLastTry, "researchResult", researchResult))
			Sleep 2000
			continue
		}
		; NxAI auto research (v2.0.0): refresh lib\nxai_knowledge.ini when the saved knowledge
		; is older than [research] everyDays days. One attempt per period; failures are kept.
		try {
			rCfg := NxAI_ResearchCfg()
			if (rCfg.auto && NxAI_ResearchDue(researchLastTry, rCfg.everyDays)) {
				researchLastTry := A_Now
				rr := NxAI_ResearchRun(rCfg.source)
				researchResult := StrReplace(StrReplace(rr.report, "`r`n", " | "), "`n", " | ")
				NxAI_Log(rr.report)
			}
		} catch as e {
			researchResult := "Research error: " e.Message
		}
		bmp := 0
		try bmp := NxAI_BgCapture()
		if bmp {
			frames += 1
			try NxAI_BgSampleFrame(bmp)
			try Gdip_DisposeImage(bmp)
		}
		info := NxAI_BgReadSamples()
		if (info.total - lastTrainSamples >= cfg.trainEvery) {
			r := NxAI_BgTrainNow(A_AhkPath, 0)
			lastResult := r["report"]
			if (r["ok"] && r["deployed"]) {
				if (r["version"] != "")
					lastVersion := r["version"]
				if (info.total > cfg.maxSamples)
					try NxAI_BgTrimSamples(cfg.maxSamples)
			}
			lastTrainSamples := NxAI_BgReadSamples().total
			lastResult := StrReplace(lastResult, "`r`n", " | ")
			lastResult := StrReplace(lastResult, "`n", " | ")
		}
		; NxAI sweep brain: harvest labelled look rows from settings\nxai_sweep.log and retrain
		; hidden when enough new rows arrived (same gate / version scheme as the token brain).
		; v2.0.0 self-training: while the deployed sweep brain has not met its measured
		; targets (mastery=0) and [sweep] selfTrain=1, start another run with a new self-play
		; seed every [sweep] selfTrainSec seconds. Once mastered it waits for new look rows.
		try NxSw_HarvestLog()
		swTotal := NxSw_SampleInfo().total
		swCfg := NxSw_SelfCfg()
		swMetaNow := NxSw_Meta()
		swMastery := (swMetaNow["hasModel"] && (swMetaNow["mastery"] + 0) >= 1) ? 1 : 0
		swNewRows := (swTotal - swLastTrain >= cfg.trainEvery) ? 1 : 0
		swDue := (swCfg.enabled && !swMastery && NxSw_SelfDue(swLastTry, swCfg.everySec)) ? 1 : 0
		; v3.0.0 web training: fresh knowledge (new wiki research) retrains the sweep brain.
		; While the current brain meets its targets, a failed attempt waits 300 s.
		swWebDue := NxSw_WebTrainDue()
		if (swWebDue && swMastery && !NxSw_SelfDue(swLastTry, 300))
			swWebDue := 0
		if (swNewRows || swDue || swWebDue) {
			sr := NxSw_TrainNow(A_AhkPath, swTries, swCfg.rounds)
			swTries += 1
			swLastTry := A_Now
			swLastResult := sr["report"]
			if (sr["ok"] && sr["deployed"] && sr["version"] != "")
				swLastVersion := sr["version"]
			swLastTrain := NxSw_SampleInfo().total
			swLastResult := StrReplace(StrReplace(swLastResult, "`r`n", " | "), "`n", " | ")
			swMetaNow := NxSw_Meta()
			swMastery := (swMetaNow["hasModel"] && (swMetaNow["mastery"] + 0) >= 1) ? 1 : 0
			if swMastery
				swTries := 0
		}
		NxAI_BgWriteState(Map("pid", myPid, "heartbeat", A_TickCount, "frames", frames, "samples", info.total
			, "lastTrainSamples", lastTrainSamples, "lastResult", lastResult, "lastVersion", lastVersion
			, "sweepSamples", swTotal, "sweepLastTrainSamples", swLastTrain
			, "sweepLastVersion", swLastVersion, "sweepLastResult", swLastResult
			, "sweepLastTry", swLastTry, "sweepTries", swTries, "sweepMastery", swMastery
			, "researchLastTry", researchLastTry, "researchResult", researchResult))
		nap := cfg.interval
		Loop nap {
			Sleep 1000
			if (parentPid > 0 && !ProcessExist(parentPid))
				break
			if FileExist(NxAI_BgStopPath())
				break
		}
	}
	if (NxAI_BgReadPid() = myPid)
		try FileDelete(NxAI_BgPidPath())
	try FileDelete(NxAI_BgStopPath())
	return 0
}

; Called once at macro startup: starts the worker when background training is on.
NxAI_BgAutoStart() {
	cfg := NxAI_BgCfg()
	if !cfg.enabled
		return 0
	if NxAI_BgStartWorker() {
		try NxAI_Log("Background training on: hidden worker looks at Roblox screenshots and trains by itself")
		return 1
	}
	return 0
}

; NxAI tab labels (called from NxAI_RefreshUI and the 5 s UI timer).
NxAI_BgTrainInfo() {
	cfg := NxAI_BgCfg()
	info := NxAI_BgReadSamples()
	st := NxAI_BgReadState()
	ver := NxAI_BgVersionCount()
	alive := NxAI_BgWorkerAlive()
	txt := "Background training: " (cfg.enabled ? (alive ? "on" : "starting") : "off")
	txt .= ". Samples " info.total " (" info.pos " pos, " info.neg " neg), versions " ver (st["lastVersion"] != "" ? " (last " st["lastVersion"] ")" : "") "."
	sw := NxSw_SampleInfo()
	swVer := 0
	try swVer := NxSw_VersionCount()
	swMeta := NxSw_Meta()
	swState := ""
	if (swMeta["hasModel"])
		swState := (swMeta["mastery"] >= 1) ? "targets met" : "self-training"
	else if (NxSw_SelfCfg().enabled)
		swState := "waiting to train"
	txt .= "`nSweep: " (NxSw_Ready() ? "brain on" : "fixed rules") ", " sw.total " look rows (" sw.pos " edge, " sw.neg " inside), versions " swVer (st["sweepLastVersion"] != "" ? " (last " st["sweepLastVersion"] ")" : "")
	if (swState != "")
		txt .= ", " swState
	if (swMeta["hasModel"] && (swMeta["webFields"] + 0) > 0)
		txt .= ", web fields " swMeta["webFields"]
	txt .= "."
	txt .= "`n" NxAI_ResearchInfoShort() "."
	rCfg := NxAI_ResearchCfg()
	txt .= " Auto research: " (rCfg.auto ? ("on (every " rCfg.everyDays " days)") : "off") "."
	return txt
}

NxAI_BgRefreshLabels() {
	global MainGui
	try {
		if !IsSet(MainGui) || !IsObject(MainGui)
			return
		MainGui["NxAIModelInfo"].Value := "Local model: " NxAI_ModelSizeKB() " KB. " NxAI_LearnInfoShort() "`n" NxSw_InfoShort()
		MainGui["NxAITrainInfo"].Value := NxAI_BgTrainInfo()
	} catch {
	}
}

; 5 s UI timer: picks up a new model file, keeps the worker alive, refreshes the labels.
NxAI_BgUiTick() {
	; reload the learned brain (small file) so a version deployed by the hidden worker is
	; used within 5 seconds even when the file time stamp did not change
	try NxAI_LearnReload()
	try NxAI_LearnModels()
	try {
		cfg := NxAI_BgCfg()
		if (cfg.enabled && !NxAI_BgWorkerAlive())
			NxAI_BgStartWorker()
	} catch {
	}
	try NxAI_BgRefreshLabels()
}
