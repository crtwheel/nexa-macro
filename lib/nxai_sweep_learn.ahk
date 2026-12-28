/*
Nexa Macro - NxAI sweep brain v3 (tokenized neural network for the edge/look decisions)

This file is part of Nexa Macro. Our source code will always be open and available.

Nexa Macro is free software: you can redistribute it and/or modify it under the terms of the GNU General Public License as published by the Free Software Foundation,
either version 3 of the License, or (at your option) any later version.

Nexa Macro is distributed in the hope that it will be useful, but WITHOUT ANY WARRANTY; without even the implied warranty of MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See the GNU General Public License for more details.

You should have received a copy of the GNU General Public License along with Nexa Macro (see LICENSE.md). If not, see <https://www.gnu.org/licenses/>.

The sweep brain is a small tokenized neural network (schema version 3, "token-mlp"):
  tokenizer  the HUD-safe screen view is split into 9 patches (3 rows x 3 columns:
             far/ahead, middle, near/behind x left, centre, right). Each patch's flower
             density becomes one of 4 tokens (0: < 0.06, 1: < 0.22, 2: < 0.50, 3: >= 0.50),
             so 9 position-specific patch tokens (ids 1..36). Two more tokens bin the near
             reading (37..40) and the whole-view coverage (41..44), and one trend token
             tells if the near reading dropped below 60 % of the leg average (45 = steady,
             46 = drop). 12 tokens per look, vocabulary 47 (id 0 = padding).
  embedding  every token id has a learned 3-number embedding (47 x 3 weights).
  hidden     the 12 embeddings (36 numbers) plus 7 dense look features (near, cov,
             nearRel, covRel, rollFill, lowNear, lowCov; standardized and clamped to
             -3..3) go into a 10-unit tanh hidden layer, then one output unit gives
             P(edge). 592 weights in total.
The sweep watch uses P(edge) for two decisions (lib\nxai_sweep.ahk):
  - edge decision: P(edge) >= minProb -> edge candidate (a second capture must confirm it);
  - look decision: P(edge) <= cruiseMax -> safe to move cruiseTiles tiles per look.
When lib\nxai_sweep_learned.ini is missing, is an older schema, or [sweep] useModel=0,
the fixed rules run.

Training data (v3.0.0 web training): simulated looks on the field shapes researched from
the community wiki (lib\nxai_knowledge.ini [fieldinfo]: real tile dimensions of the
researched fields with +-1.6 tile jitter; density, noise, bad frames and labels stay
simulated), plus real labelled look rows from settings\nxai_sweep.log (auto-labelled by
the sweep watch: confirmed edges = 1, clear interior looks = 0; unsure looks are not
saved). tools\nxai_sweep_train.ahk trains
the network with backpropagation, plays simulated legs with the candidate brain, mines its
own missed or early edge looks and retrains until its measured mastery targets are met
(meta mastery=1) or the round budget ends. Versions live in lib\nxai_sweep_versions
(vNNN.ini + index.ini), like the token brain.
*/

NxSw_ModelPath() => A_WorkingDir "\lib\nxai_sweep_learned.ini"
NxSw_VersionsDir() => A_WorkingDir "\lib\nxai_sweep_versions"
NxSw_IndexPath() => NxSw_VersionsDir() "\index.ini"
NxSw_MaxVersions() => 12

; Tokenizer / network shape (shared by the watch, the trainer and the log harvest).
NxSw_Vocab() => 47            ; token ids 1..46 (0 = padding)
NxSw_SeqLen() => 12           ; 9 patches + near + cov + trend
NxSw_EmbedDim() => 3          ; numbers per token embedding
NxSw_Hidden() => 10           ; hidden units (tanh)
NxSw_DenseCount() => 7        ; dense look features
NxSw_DenseNames() => "near,cov,nearRel,covRel,rollFill,lowNear,lowCov"
NxSw_PatchCount() => 9
NxSw_SampleCount() => 19      ; 12 tokens + 7 dense values (one log row / TSV row)
NxSw_InputDim() => NxSw_SeqLen() * NxSw_EmbedDim() + NxSw_DenseCount()
NxSw_ParamCount() => NxSw_Vocab() * NxSw_EmbedDim() + NxSw_Hidden() * NxSw_InputDim() + NxSw_Hidden() * 2 + 1

; Parses one section of an INI file into a Map (keys keep their case, lookups are case-insensitive).
; FileRead without an explicit encoding honours a UTF-16 or UTF-8 BOM.
NxSw_IniSection(path, section) {
	m := Map(), m.CaseSense := "Off"
	try {
		if !FileExist(path)
			return m
		txt := FileRead(path)
	} catch {
		return m
	}
	inSection := 0, want := Trim(section)
	for rawLine in StrSplit(txt, "`n", "`r") {
		line := Trim(rawLine)
		if (line = "") || (SubStr(line, 1, 1) = ";") || (SubStr(line, 1, 1) = "#")
			continue
		if (SubStr(line, 1, 1) = "[") {
			close := InStr(line, "]")
			name := (close > 2) ? Trim(SubStr(line, 2, close - 2)) : ""
			inSection := (name = want) ? 1 : 0
			continue
		}
		if !inSection
			continue
		if (p := InStr(line, "=")) {
			k := Trim(SubStr(line, 1, p - 1))
			v := Trim(SubStr(line, p + 1))
			if (k != "")
				m[k] := v
		}
	}
	return m
}

; ---------------------------------------------------------------------------
; Tokenizer and dense features
; ---------------------------------------------------------------------------

; Density (0..1) -> token level 0..3.
NxSw_Quant(v) {
	v += 0
	if (v < 0.06)
		return 0
	if (v < 0.22)
		return 1
	if (v < 0.50)
		return 2
	return 3
}

; Tokenizes one look: 9 patch tokens + near + cov + trend = 12 token ids (1..46).
; patches = array of 9 densities (row-major: top/far row first, left to right).
; avgNear = rolling average of near on the current leg.
NxSw_Tokenize(near, cov, patches, avgNear := 0) {
	tok := []
	i := 1
	while (i <= NxSw_PatchCount()) {
		p := (IsObject(patches) && patches.Length >= i) ? patches[i] + 0 : 0
		tok.Push(1 + (i - 1) * 4 + NxSw_Quant(p))
		i += 1
	}
	tok.Push(37 + NxSw_Quant(near))
	tok.Push(41 + NxSw_Quant(cov))
	avg := avgNear + 0
	tok.Push((avg >= 0.02 && (near + 0) < avg * 0.6) ? 46 : 45)
	return tok
}

; Dense look features (7): same ratios as the old sweep brain, without the tokenized
; absolute near/cov duplicates.
NxSw_Dense(near, cov, avgNear, covPeak, rollN) {
	near += 0, cov += 0, avg := avgNear + 0, cp := covPeak + 0
	return [near, cov
		, Min(2, Max(0, near / Max(0.06, avg)))
		, Min(2, Max(0, cov / Max(0.04, cp)))
		, Min(1, Max(0, (rollN + 0) / 12))
		, Min(1, Max(0, (0.06 - near) / 0.06))
		, Min(1, Max(0, (0.08 - cov) / 0.08))]
}

; One model input sample {tok: [12 token ids], dense: [7 numbers]} from a look.
NxSw_Sample(near, cov, patches, avgNear, covPeak, rollN) {
	return {tok: NxSw_Tokenize(near, cov, patches, avgNear), dense: NxSw_Dense(near, cov, avgNear, covPeak, rollN)}
}

; ---------------------------------------------------------------------------
; Model file
; ---------------------------------------------------------------------------

; Parsed model cache ("" until loaded). NxSw_Reload() clears it after training.
; The cache also reloads by itself when lib\nxai_sweep_learned.ini changes on disk.
NxSw_LearnCache := ""
NxSw_LearnStamp := ""

; Reads lib\nxai_sweep_learned.ini (schema 3) into a Map: "net" -> {vocab, seq, E, H, IDIM,
; embed[], w1[], b1[], w2[], b2, mean[], std[], minProb, cruiseMax, tpr, fpr, hardAcc}
; plus "__meta". Returns "" when missing, an older schema, or not valid.
NxSw_LoadFile(path) {
	if !FileExist(path)
		return ""
	try {
		meta := NxSw_IniSection(path, "meta")
		if !meta.Has("version") || (meta["version"] + 0) != 3
			return ""
		sec := NxSw_IniSection(path, "net")
		edge := NxSw_IniSection(path, "edge")
		if !sec.Has("embed") || !sec.Has("w1") || !sec.Has("b1") || !sec.Has("w2") || !sec.Has("b2")
			return ""
		if !sec.Has("mean") || !sec.Has("std") || !edge.Has("minProb")
			return ""
		k := {vocab: NxSw_Vocab(), seq: NxSw_SeqLen(), E: NxSw_EmbedDim(), H: NxSw_Hidden()
			, IDIM: NxSw_InputDim(), embed: [], w1: [], b1: [], w2: [], b2: 0.0
			, mean: [], std: [], minProb: 0.6, cruiseMax: 0.0, tpr: 0.0, fpr: 0.0, hardAcc: 0.0}
		for s in StrSplit(sec["mean"], ",")
			k.mean.Push(Trim(s) + 0)
		for s in StrSplit(sec["std"], ",")
			k.std.Push(Trim(s) + 0)
		; embeddings are stored as vocab rows of E numbers (row 0 is the padding row)
		for s in StrSplit(sec["embed"], ",")
			k.embed.Push(Trim(s) + 0)
		for s in StrSplit(sec["w1"], ",")
			k.w1.Push(Trim(s) + 0)
		for s in StrSplit(sec["b1"], ",")
			k.b1.Push(Trim(s) + 0)
		for s in StrSplit(sec["w2"], ",")
			k.w2.Push(Trim(s) + 0)
		k.b2 := sec["b2"] + 0
		if (k.mean.Length < k.IDIM - k.seq * k.E || k.std.Length < k.IDIM - k.seq * k.E)
			return ""
		if (k.embed.Length < k.vocab * k.E || k.w1.Length < k.H * k.IDIM || k.b1.Length < k.H || k.w2.Length < k.H)
			return ""
		k.minProb := edge["minProb"] + 0
		k.cruiseMax := edge.Has("cruiseMax") ? (edge["cruiseMax"] + 0) : 0.0
		k.tpr := edge.Has("tpr") ? (edge["tpr"] + 0) : 0.0
		k.fpr := edge.Has("fpr") ? (edge["fpr"] + 0) : 0.0
		k.hardAcc := edge.Has("hardAcc") ? (edge["hardAcc"] + 0) : 0.0
		return Map("net", k, "__meta", meta)
	} catch {
		return ""
	}
}

; Clears the cached model so the next call reads lib\nxai_sweep_learned.ini again.
NxSw_Reload() {
	global NxSw_LearnCache, NxSw_LearnStamp
	NxSw_LearnCache := "", NxSw_LearnStamp := ""
	return 1
}

; Returns the loaded sweep model Map, or "" when no sweep model exists.
; Reloads when the model file was replaced (for example by the background worker).
NxSw_Models() {
	global NxSw_LearnCache, NxSw_LearnStamp
	path := NxSw_ModelPath()
	stamp := ""
	try stamp := FileGetTime(path, "M") "|" FileGetSize(path)
	if (stamp = "") {
		NxSw_LearnCache := "", NxSw_LearnStamp := ""
		return ""
	}
	if IsObject(NxSw_LearnCache) && (stamp = NxSw_LearnStamp)
		return NxSw_LearnCache
	NxSw_LearnCache := NxSw_LoadFile(path)
	NxSw_LearnStamp := stamp
	return NxSw_LearnCache
}

; True when a learned sweep model is loaded.
NxSw_Ready() {
	return IsObject(NxSw_Models()) ? 1 : 0
}

; ---------------------------------------------------------------------------
; Forward pass
; ---------------------------------------------------------------------------

; Numeric tanh (AutoHotkey v2 has no built-in Tanh).
NxSw_Tanh(v) {
	v += 0
	if (v > 20)
		return 1.0
	if (v < -20)
		return -1.0
	e2 := Exp(2 * v)
	return (e2 - 1) / (e2 + 1)
}

; Runs the network on one sample {tok, dense} with net weights k. Returns P(edge) 0..1,
; or -1 when the model or sample is invalid. Same maths as the trainer's forward pass.
NxSw_NetProb(k, sample) {
	if !IsObject(k) || !IsObject(sample)
		return -1
	if !HasProp(sample, "tok") || !HasProp(sample, "dense")
		return -1
	tok := sample.tok, dense := sample.dense
	E := k.E + 0, H := k.H + 0, IDIM := k.IDIM + 0, seq := k.seq + 0, vocab := k.vocab + 0
	dn := IDIM - seq * E
	if !IsObject(tok) || !IsObject(dense) || tok.Length != seq || dense.Length != dn
		return -1
	x := []
	for idv in tok {
		if !IsInteger(idv) || idv < 0 || idv >= vocab
			return -1
		base := idv * E
		i := 1
		while (i <= E) {
			x.Push(k.embed[base + i])
			i += 1
		}
	}
	i := 1
	while (i <= dn) {
		x.Push(Min(3.0, Max(-3.0, (dense[i] + 0 - k.mean[i]) / k.std[i])))
		i += 1
	}
	if (x.Length != IDIM)
		return -1
	z := k.b2 + 0.0
	j := 1
	while (j <= H) {
		off := (j - 1) * IDIM
		s := k.b1[j] + 0.0
		i := 1
		while (i <= IDIM) {
			s += k.w1[off + i] * x[i]
			i += 1
		}
		z += k.w2[j] * NxSw_Tanh(s)
		j += 1
	}
	try return 1 / (1 + Exp(-z))
	catch
		return -1
}

; Runs the loaded sweep model on one sample. Returns P(edge) 0..1, or -1 when no model is
; loaded or the sample is invalid.
NxSw_Prob(sample) {
	models := NxSw_Models()
	if !IsObject(models) || !models.Has("net")
		return -1
	return NxSw_NetProb(models["net"], sample)
}

; Lowest P(edge) that counts as an edge candidate (from the trainer).
NxSw_EdgeMin() {
	models := NxSw_Models()
	if IsObject(models) && models.Has("net")
		return models["net"].minProb
	return 0.6
}

; Highest P(edge) at which the watch may move cruiseTiles tiles per look (from the trainer).
NxSw_CruiseMax() {
	models := NxSw_Models()
	if IsObject(models) && models.Has("net")
		return models["net"].cruiseMax
	return 0.0
}

; Short tag for the sweep log: trained time and real row count, or "none".
NxSw_ModelTag() {
	models := NxSw_Models()
	if !IsObject(models) || !models.Has("__meta")
		return "none"
	meta := models["__meta"]
	rs := meta.Has("realSamples") ? Integer(meta["realSamples"]) : 0
	return (meta.Has("trained") ? meta["trained"] : "?") " real=" rs
}

; One-line description of the sweep brain for the NxAI tab.
NxSw_InfoShort() {
	models := NxSw_Models()
	if !IsObject(models) || !models.Has("__meta")
		return "Sweep brain: not trained (fixed rules)"
	meta := models["__meta"]
	hard := meta.Has("hardAcc") ? Round((meta["hardAcc"] + 0) * 100) : 0
	acc := meta.Has("acc") ? Round((meta["acc"] + 0) * 100) : 0
	rs := meta.Has("realSamples") ? Integer(meta["realSamples"]) : 0
	txt := "Sweep brain v3 (token MLP, " NxSw_Vocab() " vocab, " NxSw_Hidden() " hidden): hard " hard "% / test " acc "%"
	if meta.Has("mastery")
		txt .= ((Integer(meta["mastery"]) >= 1) ? ", targets met" : ", self-training")
	wf := meta.Has("webFields") ? Integer(meta["webFields"]) : 0
	if (wf > 0)
		txt .= ", " wf " web fields"
	if (rs > 0)
		txt .= ", " rs " real look rows"
	return txt
}

; Formats a 0..1 value as a percentage with one decimal (local helper, so this file works
; without lib\nxai_learn.ahk).
NxSw_Pct(v) {
	return Format("{:.1f}", (v + 0) * 100)
}

; Longer sweep brain report for the result box.
NxSw_InfoText() {
	models := NxSw_Models()
	if !IsObject(models) || !models.Has("__meta")
		return "No sweep brain yet. The sweep watch uses the fixed rules. Press Train Now."
	meta := models["__meta"]
	k := models.Has("net") ? models["net"] : {minProb: 0.6, cruiseMax: 0.0, tpr: 0.0, fpr: 0.0}
	hard := meta.Has("hardAcc") ? meta["hardAcc"] : 0
	acc := meta.Has("acc") ? meta["acc"] : 0
	ns := meta.Has("samples") ? meta["samples"] : "?"
	tr := meta.Has("trained") ? meta["trained"] : ""
	rs := meta.Has("realSamples") ? Integer(meta["realSamples"]) : 0
	text := "Sweep brain v3 ready (trained " tr ").`n"
	text .= "Model: tokenizer -> " NxSw_SeqLen() " tokens (9 view patches, near, cov, trend), " NxSw_Vocab() " token ids; embedding " NxSw_EmbedDim() " per token; " NxSw_Hidden() "-unit tanh hidden layer; " NxSw_ParamCount() " weights.`n"
	text .= "Generated test accuracy: " NxSw_Pct(acc) "%. Hard holdout: " NxSw_Pct(hard) "%.`n"
	text .= "Edge: P(edge) >= " Format("{:.2f}", k.minProb) " (TPR " NxSw_Pct(k.tpr) "%, FPR " NxSw_Pct(k.fpr) "%).`n"
	text .= "Cruise: P(edge) <= " Format("{:.2f}", k.cruiseMax) " (edge misses " NxSw_Pct(meta.Has("cruiseMiss") ? meta["cruiseMiss"] : 0) "%, looks allowed " NxSw_Pct(meta.Has("cruiseShare") ? meta["cruiseShare"] : 0) "%).`n"
	if meta.Has("episodes") {
		text .= "Self-play holdout: " meta["episodes"] " legs, missed edges " (meta.Has("missed") ? meta["missed"] : "?") ", early turns " (meta.Has("early") ? meta["early"] : "?") ".`n"
		if (meta.Has("rounds") && Integer(meta["rounds"]) > 0)
			text .= "Self-training rounds in the last run: " meta["rounds"] " (" (meta.Has("mined") ? meta["mined"] : 0) " mined look rows).`n"
	}
	if meta.Has("mastery") {
		if (Integer(meta["mastery"]) >= 1)
			text .= "Targets met: the brain trains again when new look rows arrive.`n"
		else
			text .= "Targets not met yet: background training retrains by itself with new seeds.`n"
	}
	wf := meta.Has("webFields") ? Integer(meta["webFields"]) : 0
	if (wf > 0) {
		text .= "Training fields: " wf " researched wiki fields" (meta.Has("webSource") && meta["webSource"] != "" ? " from " meta["webSource"] : "") (meta.Has("webStamp") && meta["webStamp"] != "" ? " (knowledge " meta["webStamp"] ")" : "") ".`n"
	}
	text .= "Samples: " ns " (simulated looks" (wf > 0 ? " on web field shapes" : "") ")" (rs > 0 ? " + " rs " real look rows" : "") ".`n"
	if (rs > 0) {
		rv := meta.Has("realValAcc") ? meta["realValAcc"] : 0
		rn := meta.Has("realValN") ? meta["realValN"] : 0
		text .= "Held-out real look agreement: " NxSw_Pct(rv) "% (" rn " rows).`n"
		text .= "Real look rows are auto-labelled by the sweep watch, not hand-labelled."
	} else {
		text .= "Trained on simulated looks, not real game screenshots; field shapes come from the web research."
	}
	return text
}
