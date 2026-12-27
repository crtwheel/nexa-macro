/*
Nexa Macro - NxAI learned brain v2 (small trained classifier for token checks)

This file is part of Nexa Macro. Our source code will always be open and available.

Nexa Macro is free software: you can redistribute it and/or modify it under the terms of the GNU General Public License as published by the Free Software Foundation,
either version 3 of the License, or (at your option) any later version.

Nexa Macro is distributed in the hope that it will be useful, but WITHOUT ANY WARRANTY; without even the implied warranty of MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See the GNU General Public License for more details.

You should have received a copy of the GNU General Public License along with Nexa Macro (see LICENSE.md). If not, see <https://www.gnu.org/licenses/>.

The learned brain is a tiny quadratic logistic-regression classifier per token kind (honey, treat).
Every standardized input z is used as [z, z*z] plus 8 cross terms (z_i*z_j), so the model can
learn ranges and feature combinations (for example: drop share that is too small OR too large,
or a drop that is shifted
off the coin centre, or cyan that only touches one side of a biscuit). It is trained on
generated Bee Swarm-like samples by tools\nxai_train.ahk (NOT on real game screenshots) and saved
in lib\nxai_learned.ini (about 2 KB). It runs on the CPU with plain arithmetic.
Raw features (8 per kind, same order as the trainer):
  honey: goldShare, dropShare, fill, aspect, areaNorm, dropOff, dropFill, cornerFill
  treat: cyanFrac, fill, aspect, areaNorm, rimCover, rimMin, cyanOff, rimDist
  aspect   = min(w,h) / max(w,h)
  areaNorm = area / areaScale / 1000
  honey: dropOff   = distance(drop centroid, blob centre) / max(bw,bh), 0..2
         dropFill  = drop area / (drop bbox width * height), 0..1
         cornerFill= mean occupancy (0..1) of the 4 bbox corner grid cells
  treat: rimCover  = share of the 8 sectors around the biscuit centre that hold cyan, 0..1
         rimMin    = smallest sector's cyan share of total cyan
         cyanOff   = distance(cyan centroid, biscuit centre) / max(bw,bh), 0..2
         rimDist   = mean radial cyan distance / (0.5 * max(bw,bh)), 0..3
*/

NxAI_LearnPath() => A_WorkingDir "\lib\nxai_learned.ini"

; Parsed model cache ("" until loaded). NxAI_LearnReload() clears it after training.
; The cache also reloads by itself when lib\nxai_learned.ini changes on disk (background trainer).
NxAI_LearnCache := ""
NxAI_LearnStamp := ""

; Reads lib\nxai_learned.ini into a Map: kind -> {n, names[], mean[], std[], w[], bias, minProb,
; tpr, fpr, hardAcc} plus "__meta". Returns "" when the file is missing or not valid.
NxAI_LearnLoadFile(path) {
	m := Map(), m.CaseSense := "Off"
	if !FileExist(path)
		return ""
	try {
		meta := NxAI_IniSection(path, "meta")
		if !meta.Has("version")
			return ""
		for kind in ["honey", "treat"] {
			sec := NxAI_IniSection(path, kind)
			if !sec.Has("n") || !sec.Has("weights") || !sec.Has("mean") || !sec.Has("std")
				continue
			k := {n: Integer(sec["n"]), names: [], pairs: [], mean: [], std: [], w: [], bias: 0.0, minProb: 0.4
				, tpr: 0.0, fpr: 0.0, hardAcc: 0.0}
			for s in StrSplit(sec["mean"], ",")
				k.mean.Push(s + 0)
			for s in StrSplit(sec["std"], ",")
				k.std.Push(s + 0)
			for s in StrSplit(sec["weights"], ",")
				k.w.Push(s + 0)
			if sec.Has("names") {
				for s in StrSplit(sec["names"], ",")
					k.names.Push(Trim(s))
			}
			if sec.Has("pairs") {
				for s in StrSplit(sec["pairs"], ",") {
					pr := StrSplit(Trim(s), ":")
					if (pr.Length >= 2)
						k.pairs.Push([Integer(pr[1]), Integer(pr[2])])
				}
			}
			; weights hold the linear part (n), the quadratic part (n) and one weight per pair
			needW := 2 * k.n + k.pairs.Length
			if (k.mean.Length < k.n || k.std.Length < k.n || k.w.Length < needW)
				continue
			k.bias := sec.Has("bias") ? (sec["bias"] + 0) : 0.0
			k.minProb := sec.Has("minProb") ? (sec["minProb"] + 0) : 0.4
			k.tpr := sec.Has("tpr") ? (sec["tpr"] + 0) : 0.0
			k.fpr := sec.Has("fpr") ? (sec["fpr"] + 0) : 0.0
			k.hardAcc := sec.Has("hardAcc") ? (sec["hardAcc"] + 0) : 0.0
			m[kind] := k
		}
		if !m.Has("honey") && !m.Has("treat")
			return ""
		m["__meta"] := meta
		return m
	} catch {
		return ""
	}
}

; Clears the cached model so the next call reads lib\nxai_learned.ini again.
NxAI_LearnReload() {
	global NxAI_LearnCache, NxAI_LearnStamp
	NxAI_LearnCache := "", NxAI_LearnStamp := ""
	return 1
}

; Returns the loaded model Map, or "" when no learned model exists.
; Reloads when the model file was replaced (for example by the background trainer).
NxAI_LearnModels() {
	global NxAI_LearnCache, NxAI_LearnStamp
	path := NxAI_LearnPath()
	stamp := ""
	try stamp := FileGetTime(path, "M") "|" FileGetSize(path)
	if (stamp = "") {
		NxAI_LearnCache := "", NxAI_LearnStamp := ""
		return ""
	}
	if IsObject(NxAI_LearnCache) && (stamp = NxAI_LearnStamp)
		return NxAI_LearnCache
	NxAI_LearnCache := NxAI_LearnLoadFile(path)
	NxAI_LearnStamp := stamp
	return NxAI_LearnCache
}

; Default feature names when no trained model is loaded (same order as the trainer).
NxAI_LearnNames(kind) {
	models := NxAI_LearnModels()
	if IsObject(models) && models.Has(kind) && models[kind].names.Length >= models[kind].n
		return models[kind].names
	if (kind = "honey")
		return ["goldShare", "dropShare", "fill", "aspect", "areaNorm", "dropOff", "dropFill", "cornerFill"]
	return ["cyanFrac", "fill", "aspect", "areaNorm", "rimCover", "rimMin", "cyanOff", "rimDist"]
}

; Builds the 8-feature array for one token (same order as tools\nxai_train.ahk).
; Missing new blob fields default to 0 so old callers still work.
NxAI_LearnFeatures(kind, tok) {
	aspect := Min(tok.w, tok.h) / Max(1, Max(tok.w, tok.h))
	if (kind = "honey") {
		dOff := tok.HasProp("dropOff") ? (tok.dropOff + 0) : 0
		dFill := tok.HasProp("dropFill") ? (tok.dropFill + 0) : 0
		cFill := tok.HasProp("cornerFill") ? (tok.cornerFill + 0) : 0
		return [tok.goldShare + 0, tok.dropShare + 0, tok.fill + 0, aspect, tok.areaNorm + 0, dOff, dFill, cFill]
	}
	rCover := tok.HasProp("rimCover") ? (tok.rimCover + 0) : 0
	rMin := tok.HasProp("rimMin") ? (tok.rimMin + 0) : 0
	cOff := tok.HasProp("cyanOff") ? (tok.cyanOff + 0) : 0
	rDist := tok.HasProp("rimDist") ? (tok.rimDist + 0) : 0
	return [tok.cyanFrac + 0, tok.fill + 0, aspect, tok.areaNorm + 0, rCover, rMin, cOff, rDist]
}

; Runs the learned classifier for one kind. Returns probability 0..1, or -1 when no model is loaded.
NxAI_LearnProb(kind, feat) {
	models := NxAI_LearnModels()
	if !IsObject(models) || !models.Has(kind)
		return -1
	k := models[kind]
	if (feat.Length < k.n)
		return -1
	zf := []
	i := 1
	while (i <= k.n) {
		zf.Push((feat[i] - k.mean[i]) / k.std[i])
		i += 1
	}
	z := k.bias
	i := 1
	while (i <= k.n) {
		z += k.w[i] * zf[i] + k.w[i + k.n] * (zf[i] * zf[i])
		i += 1
	}
	p := 1
	while (p <= k.pairs.Length) {
		pr := k.pairs[p]
		z += k.w[2 * k.n + p] * (zf[pr[1] + 1] * zf[pr[2] + 1])
		p += 1
	}
	return 1 / (1 + Exp(-z))
}

; Learned probability for a token object (from NxAI_FindTokens). Returns -1 when no model or bad token.
NxAI_TokenLearnProb(tok) {
	if !IsObject(tok) || !tok.HasProp("type")
		return -1
	try return NxAI_LearnProb(tok.type, NxAI_LearnFeatures(tok.type, tok))
	catch
		return -1
}

; Lowest learned probability for this token kind that is still accepted (from the trainer).
NxAI_TokenLearnMin(tok) {
	models := NxAI_LearnModels()
	if IsObject(models) && models.Has(tok.type)
		return models[tok.type].minProb
	return 0.4
}

; True when a learned model is loaded.
NxAI_LearnReady() {
	return IsObject(NxAI_LearnModels()) ? 1 : 0
}

; Formats a 0..1 value as a percentage with one decimal.
nxL_Pct(v) {
	return Format("{:.1f}", (v + 0) * 100)
}

; One-line description of the learned model for the NxAI tab.
NxAI_LearnInfoShort() {
	models := NxAI_LearnModels()
	if !IsObject(models) || !models.Has("__meta")
		return "Learned brain: not trained (press Train Now)"
	meta := models["__meta"]
	ah := meta.Has("accHoney") ? Round((meta["accHoney"] + 0) * 100) : 0
	at := meta.Has("accTreat") ? Round((meta["accTreat"] + 0) * 100) : 0
	rs := meta.Has("realSamples") ? Integer(meta["realSamples"]) : 0
	txt := "Learned: honey " ah "% / treat " at "% (generated test)"
	if (rs > 0)
		txt .= ", " rs " real screen samples"
	return txt
}

; Longer training report for the result box.
NxAI_LearnInfoText() {
	models := NxAI_LearnModels()
	if !IsObject(models) || !models.Has("__meta")
		return "No learned model yet. Press Train NxAI Now."
	meta := models["__meta"]
	ah := meta.Has("accHoney") ? meta["accHoney"] : 0
	at := meta.Has("accTreat") ? meta["accTreat"] : 0
	hH := meta.Has("hardHoney") ? meta["hardHoney"] : 0
	hT := meta.Has("hardTreat") ? meta["hardTreat"] : 0
	ns := meta.Has("samples") ? meta["samples"] : "?"
	tr := meta.Has("trained") ? meta["trained"] : ""
	thH := (models.Has("honey") ? models["honey"] : {minProb: 0.4, tpr: 0.0, fpr: 0.0})
	thT := (models.Has("treat") ? models["treat"] : {minProb: 0.4, tpr: 0.0, fpr: 0.0})
	rs := meta.Has("realSamples") ? Integer(meta["realSamples"]) : 0
	text := "Learned brain v2 ready.`n"
	text .= "Generated test accuracy: honey " nxL_Pct(ah) "%, treat " nxL_Pct(at) "%.`n"
	text .= "Hard-holdout accuracy: honey " nxL_Pct(hH) "%, treat " nxL_Pct(hT) "%.`n"
	if (rs > 0) {
		rvH := meta.Has("realValHoney") ? meta["realValHoney"] : 0
		rvT := meta.Has("realValTreat") ? meta["realValTreat"] : 0
		text .= "Real screenshot check (auto labels): honey " nxL_Pct(rvH) "%, treat " nxL_Pct(rvT) "%.`n"
	}
	text .= "Accept: honey >= " Format("{:.2f}", thH.minProb) " (TPR " nxL_Pct(thH.tpr) "%, FPR " nxL_Pct(thH.fpr) "%), treat >= " Format("{:.2f}", thT.minProb) " (TPR " nxL_Pct(thT.tpr) "%, FPR " nxL_Pct(thT.fpr) "%).`n"
	text .= "Samples: " ns " (generated)" (rs > 0 ? " + " rs " real screen samples" : "") ". Trained: " tr ".`n"
	if (rs > 0)
		text .= "Real screen samples are auto-labelled by the previous model (not hand-labelled)."
	else
		text .= "Trained on generated samples, not real game screenshots."
	return text
}
