/*
Nexa Macro - NxAI sweep brain trainer (builds lib\xai_sweep_learned.ini, schema 3)

v3.0.0 web-trained field shapes
------------------------------
The field shapes used by the simulation are read from the researched Bee Swarm wiki
knowledge file (lib\nxai_knowledge.ini [fieldinfo], made by lib\nxai_research.ahk): every
usable researched field (width and height >= 2 tiles) gives its real tile dimensions
(long axis = stripe direction, short axis = side-step direction), with a small random
jitter of +-1.6 tiles so the brain is robust to live measurement error. Density, noise,
bad frames, labels and self-play are still simulated (no real game screenshots). If the
knowledge file has no usable fields, the trainer falls back to the old random shapes.
The model [meta] records webFields, webSource, webStamp and trainedOn.

This file is part of Nexa Macro. Our source code will always be open and available.

Nexa Macro is free software: you can redistribute it and/or modify it under the terms of the GNU General Public License as published by the Free Software Foundation,
either version 3 of the License, or (at your option) any later version.

Nexa Macro is distributed in the hope that it will be useful, but WITHOUT ANY WARRANTY; without even the implied warranty of MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See the GNU General Public License for more details.

You should have received a copy of the GNU General Public License along with Nexa Macro (see LICENSE.md). If not, see <https://www.gnu.org/licenses/>.

How it works (v2.0.0 tokenized sweep brain)
-------------------------------------------
1. Makes labelled look samples from a simulated field, NOT from real game screenshots.
   Each leg walks toward the field edge on a field of random size (12..46 tiles long) and
   random flower density (dense 0.45..1.0, hard 0.22..0.95), with a near band of 10 x 7 cells
   and a whole-view window of 24 x 14 tiles, reading noise and occasional bad frames.
   Each reading also simulates the 3 x 3 view patches (far/ahead, middle, near/behind x
   left, centre, right) from the same field rectangle and noise.
   Each leg starts at least 4 tiles inside and walks to the edge and up to 6 tiles past it:
   label 1 = edge zone (distance to the boundary <= 2 tiles, including past it), label 0 =
   clearly inside (distance >= 4 tiles). The ambiguous band 2..4 tiles is not saved.
   Every look is turned into a model input sample with the same NxSw_Sample() as the sweep
   watch: 12 token ids (9 patch tokens, near, cov, trend) and 7 dense features
   (near, cov, nearRel, covRel, rollFill, lowNear, lowCov). No leg length, walked distance
   or session-peak input is used.
2. Trains a small tokenized neural network with backpropagation (CPU only): 47 token ids,
   3-number embeddings, a 10-unit tanh hidden layer over the 12 embeddings + 7 dense
   features (43 inputs), one edge output (592 weights). Dense inputs are standardized and
   clamped to -3..3; plain SGD with edge rows weighted double and L2 0.00005; weights are
   averaged over the last two thirds of the epochs.
3. Picks the edge threshold (minProb) on the 20% test split (FPR <= 5%, best Youden J) and
   cruiseMax (P(edge) limit for a 2-tile look, at most 2% true edge looks in the test split).
4. Self-play policy tuning: simulates decision episodes with the candidate brain - edge
   threshold, second-capture confirmation and cruise decision on a tuning set of simulated
   legs - and adjusts minProb around the row pick (fewest missed edges, then fewest early
   edges, then fewest looks, then lower threshold).
5. Self-training until the mastery target is met (or the round budget ends):
   - evaluating the brain on a fixed holdout set of 120 simulated legs (normal, hard, sparse
     and noisy "storm" fields) gives missed edges, early edges and looks;
   - if not mastered, the trainer plays a fresh set of 90 simulated legs with a new seed,
     collects the looks where the brain was wrong or borderline (missed/early legs, uncertain
     edge-zone looks, interior looks with a high edge score), adds each mined look twice to
     the training set and retrains from scratch (generated test split stays untouched);
   - the best round (mastery first, then fewest missed/early edges, fewest looks, best hard
     holdout) is kept, and the loop stops early when mastery is reached.
   Mastery target: test accuracy >= 98.5%, test TPR >= 98.5%, test FPR <= 2%, hard holdout
   accuracy >= 95.5%, hard holdout cruise edge misses <= 1%, 0 missed edges on the holdout
   legs, early turns on at most 5% of the holdout legs, and (when at least 8 held-out real
   rows exist) real agreement >= 95%. "Perfect" means these measured targets, not a
   guarantee for the live game.
6. Optional real sweep look rows (settings\xai_sweep_samples.tsv, harvested from
   settings\xai_sweep.log by lib\xai_sweep_bgtrain.ahk; auto-labelled by the sweep watch)
   are mixed into training (same 12 tokens + 7 dense values). Every 4th row is held out as
   a real validation set and never trained on. Generated test and hard holdout stay
   generated-only.
7. Writes the tokenizer shape, embeddings, hidden-layer weights, dense standardization,
   edge threshold, cruise threshold and self-play scores to lib\xai_sweep_learned.ini.
   Generated-data accuracy is not real-game accuracy; auto labels can be wrong, so
   lib\xai_sweep_bgtrain.ahk only keeps a model that passes the holdout gate.

Run:  submacros\AutoHotkey32.exe /script tools\xai_sweep_train.ahk
Optional args: [1] output path, [2] debug log path, [3] epochs (default 16),
[4] real samples TSV, [5] attempt seed (default 0; changes mining and self-play seeds),
[6] max self-training rounds (default 4).
No console output: the macro starts this script with RunWait / Hide.
*/

#Requires AutoHotkey v2.0
#SingleInstance Off
#NoTrayIcon
#Warn VarUnset, Off

#Include "%A_ScriptDir%\..\lib"
#Include "nxai_core.ahk"
#Include "nxai_research.ahk"
#Include "nxai_sweep_learn.ahk"

nxSwSeed := 20261227
nxSwWSeed := 20261227
nxSwDbgPath := ""
; Researched wiki field shapes for the simulation (v3.0.0): Array of {name, L, Wd, flowers}
; plus the knowledge source and updated stamp written into the model [meta].
nxSwWebFields := []
nxSwWebSource := ""
nxSwWebStamp := ""

; Optional debug trace (only when a second command-line argument gives a log path).
nxSwDbg(msg) {
	global nxSwDbgPath
	if (nxSwDbgPath = "")
		return
	try FileAppend msg "`r`n", nxSwDbgPath
}

; Small deterministic random generator (0..1) so training is repeatable.
nxSwRnd() {
	global nxSwSeed
	nxSwSeed := (nxSwSeed * 1103515245 + 12345) & 0x7FFFFFFF
	return nxSwSeed / 2147483648
}

; Uniform random number in lo..hi.
nxSwR(lo, hi) {
	return lo + nxSwRnd() * (hi - lo)
}

; Rough normal noise with standard deviation sigma (sum of 3 uniforms).
nxSwGauss(sigma) {
	return (nxSwRnd() + nxSwRnd() + nxSwRnd() - 1.5) * 2 * sigma
}

; Separate deterministic generator for the network weight initialization (keeps the field
; simulation random stream independent of the training code).
nxSwWRnd() {
	global nxSwWSeed
	nxSwWSeed := (nxSwWSeed * 1103515245 + 12345) & 0x7FFFFFFF
	return nxSwWSeed / 2147483648
}

; Fisher-Yates with a local seed (for real rows, so the generated samples never change).
nxSwShuffleLocal(arr, &seed) {
	i := arr.Length
	while (i > 1) {
		seed := (seed * 1103515245 + 12345) & 0x7FFFFFFF
		j := 1 + Floor(seed / 2147483648 * i)
		tmp := arr[i], arr[i] := arr[j], arr[j] := tmp
		i -= 1
	}
}

; Fisher-Yates shuffle of two parallel arrays with a local seed.
nxSwShuffleXY(xs, ys, &seed) {
	i := xs.Length
	while (i > 1) {
		seed := (seed * 1103515245 + 12345) & 0x7FFFFFFF
		j := 1 + Floor(seed / 2147483648 * i)
		tmp := xs[i], xs[i] := xs[j], xs[j] := tmp
		tmp := ys[i], ys[i] := ys[j], ys[j] := tmp
		i -= 1
	}
}

; ---------------------------------------------------------------------------
; Field simulation. One look for a player at pos (0..L along the move axis), lat (0..Wd)
; across, moving toward the boundary at L.
;   halfA / halfL = half extents of the near band along / across the move axis
;   (near band is 10 x 7 cells: half 5 across the view, 3.5 along it).
;   viewA / viewL = half extents of the whole-view window (24 wide x 14 tall tiles).
; Fills near, cov and patches (9 densities: 3 rows far/ahead, middle, near/behind x 3
; columns left, centre, right) with the same noise and bad-frame dips as a live look.
; ---------------------------------------------------------------------------
nxSwSimReading(sc, pos, lat, &near, &cov, &patches) {
	dens := sc.dens, L := sc.L, Wd := sc.Wd
	halfA := sc.halfA, halfL := sc.halfL, viewA := sc.viewA, viewL := sc.viewL
	noise := sc.noise, dip := sc.dip
	d := L - pos
	dl := Min(lat, Wd - lat)
	axisFrac := (d + halfA) / (2 * halfA)
	if (axisFrac < 0)
		axisFrac := 0
	else if (axisFrac > 1)
		axisFrac := 1
	latFrac := (dl + halfL) / (2 * halfL)
	if (latFrac < 0)
		latFrac := 0
	else if (latFrac > 1)
		latFrac := 1
	near := dens * axisFrac * latFrac
	loA := Max(0, pos - viewA), hiA := Min(L, pos + viewA)
	oA := Max(0, hiA - loA) / (2 * viewA)
	loL := Max(0, lat - viewL), hiL := Min(Wd, lat + viewL)
	oL := Max(0, hiL - loL) / (2 * viewL)
	cov := dens * oA * oL
	near += nxSwGauss(noise)
	cov += nxSwGauss(noise * 0.6)
	dipF := 1.0
	if (nxSwRnd() < dip)
		dipF := nxSwR(0.45, 0.75)
	near *= dipF
	near := Min(1, Max(0, Round(near, 3)))
	cov := Min(1, Max(0, Round(cov, 3)))
	patches := []
	patchDip := 0.5 + 0.5 * dipF
	r := 0
	while (r < 3) {
		if (r = 0) {
			a0 := 0.15 * viewA, a1 := 1.05 * viewA
		} else if (r = 1) {
			a0 := -0.35 * viewA, a1 := 0.35 * viewA
		} else {
			a0 := -1.05 * viewA, a1 := -0.15 * viewA
		}
		c := 0
		while (c < 3) {
			if (c = 0) {
				l0 := -1.05 * viewL, l1 := -0.15 * viewL
			} else if (c = 1) {
				l0 := -0.35 * viewL, l1 := 0.35 * viewL
			} else {
				l0 := 0.15 * viewL, l1 := 1.05 * viewL
			}
			ovA := Min(pos + a1, L) - Max(pos + a0, 0)
			if (ovA < 0)
				ovA := 0
			ovA /= (a1 - a0)
			ovL := Min(lat + l1, Wd) - Max(lat + l0, 0)
			if (ovL < 0)
				ovL := 0
			ovL /= (l1 - l0)
			v := dens * ovA * ovL + nxSwGauss(noise * 0.8)
			v *= patchDip
			patches.Push(Min(1, Max(0, Round(v, 3))))
			c += 1
		}
		r += 1
	}
}

; Simulates one leg toward the boundary and appends the look samples. Label 1 = edge zone
; (d <= 2, including past the edge), label 0 = clearly inside (d >= 4). The ambiguous band
; 2 < d < 4 is not saved. Used for the generated training samples and the hard holdout.
nxSwSimLeg(dens, L, Wd, startS, startLat, noise, dip, halfA, halfL, viewA, viewL, &xs, &ys) {
	sc := {dens: dens, L: L, Wd: Wd, halfA: halfA, halfL: halfL, viewA: viewA, viewL: viewL, noise: noise, dip: dip}
	roll := [], covPeak := 0.0
	pos := startS, walked := 0
	d0 := L - startS
	limit := Max(3, Round(d0 + nxSwR(-6, 30)))
	; Start look seeds the rolling average (same as nxS_Leg's s0, not saved as a row).
	nxSwSimReading(sc, pos, startLat, &near, &cov, &patches)
	covPeak := cov
	roll.Push(near)
	loop 160 {
		dNow := L - pos
		if (dNow < -6.0 || walked >= limit)
			break
		; Step: 1 tile by default, 2 while well inside the field (like cruise looks).
		step := 1
		if (walked >= 1 && dNow > 5 && nxSwRnd() < 0.65)
			step := 2
		if (walked + step > limit)
			step := limit - walked
		pos += step
		walked += step
		nxSwSimReading(sc, pos, startLat, &near, &cov, &patches)
		if (cov > covPeak)
			covPeak := cov
		avgNear := 0.0
		for v in roll
			avgNear += v
		if (roll.Length > 0)
			avgNear /= roll.Length
		dRow := L - pos
		if (dRow <= 2.0 || dRow >= 4.0) {
			xs.Push(NxSw_Sample(near, cov, patches, avgNear, covPeak, roll.Length))
			ys.Push((dRow <= 2.0) ? 1 : 0)
		}
		roll.Push(near)
		if (roll.Length > 12)
			roll.RemoveAt(1)
	}
}

; Reads the researched wiki field shapes from lib\nxai_knowledge.ini [fieldinfo]. Keeps
; fields with usable dimensions (2..60 tiles), long axis first. Returns the field count.
nxSwLoadWebFields() {
	global nxSwWebFields, nxSwWebSource, nxSwWebStamp
	nxSwWebFields := [], nxSwWebSource := "", nxSwWebStamp := ""
	try {
		k := NxAI_KnowledgeRead()
		if IsObject(k) {
			nxSwWebSource := k.source
			nxSwWebStamp := k.updated
		}
	} catch {
	}
	try {
		for f in NxAI_KnowledgeFieldInfos(1) {
			if !IsObject(f)
				continue
			w := f["w"] + 0, h := f["h"] + 0
			if (w < 2 || h < 2 || w > 60 || h > 60)
				continue
			nxSwWebFields.Push({name: f["name"], L: Max(w, h), Wd: Min(w, h), flowers: f.Has("flowers") ? f["flowers"] + 0 : 0})
		}
	} catch {
	}
	return nxSwWebFields.Length
}

; Picks one researched wiki field shape (+-1.6 tiles jitter for live measurement error).
; Returns 1 and sets L / Wd when a web field was used, else 0 (caller uses random shapes).
nxSwWebDims(&L, &Wd) {
	global nxSwWebFields
	n := nxSwWebFields.Length
	if (n <= 0)
		return 0
	f := nxSwWebFields[1 + Floor(nxSwRnd() * n)]
	L := Round(f.L + nxSwR(-1.6, 1.6))
	Wd := Round(f.Wd + nxSwR(-1.6, 1.6))
	if (L < 8)
		L := 8
	else if (L > 50)
		L := 50
	if (Wd < 8)
		Wd := 8
	else if (Wd > 40)
		Wd := 40
	if (Wd > L) {
		tmp := L, L := Wd, Wd := tmp
	}
	return 1
}

; Generates nLegs simulated legs: [xs, ys]. mode 0 = normal field, 1 = hard field (sparse /
; noisy, more bad frames; hard holdout), 2 = sparse field (low flower density, like the
; thinnest fields). Field dimensions come from the researched wiki fields (v3.0.0) when
; available, else from the old random ranges.
nxSwGenSamples(nLegs, mode := 0) {
	xs := [], ys := []
	Loop nLegs {
		if (mode = 1) {
			dens := nxSwR(0.22, 0.95)
			if !nxSwWebDims(&L, &Wd)
				L := nxSwR(10, 46), Wd := nxSwR(10, 34)
			nearProb := 0.25
			noise := nxSwR(0.025, 0.060), dip := 0.06
		} else if (mode = 2) {
			dens := nxSwR(0.16, 0.32)
			if !nxSwWebDims(&L, &Wd)
				L := nxSwR(10, 38), Wd := nxSwR(10, 30)
			nearProb := 0.30
			noise := nxSwR(0.020, 0.050), dip := 0.04
		} else {
			dens := nxSwR(0.45, 1.0)
			if !nxSwWebDims(&L, &Wd)
				L := nxSwR(12, 46), Wd := nxSwR(12, 34)
			nearProb := 0.40
			noise := nxSwR(0.010, 0.030), dip := 0.02
		}
		; Legs start at least 4 tiles inside (live legs start mid-field or at the last edge and
		; walk inward / across the field), so the first looks of a leg are never edge looks.
		if (nxSwRnd() < nearProb)
			short := nxSwR(4.2, 8)
		else
			short := nxSwR(8, Max(9, L - 2))
		d0 := Min(L - 1, short)
		startS := L - d0
		startLat := nxSwR(0.5, Wd - 0.5)
		if (nxSwRnd() < 0.5)
			halfA := 3.5, halfL := 5.0, viewA := 7.0, viewL := 12.0
		else
			halfA := 5.0, halfL := 3.5, viewA := 12.0, viewL := 7.0
		nxSwSimLeg(dens, L, Wd, startS, startLat, noise, dip, halfA, halfL, viewA, viewL, &xs, &ys)
	}
	return [xs, ys]
}

; ---------------------------------------------------------------------------
; Real sweep look rows (optional)
; File format: edge<TAB>label<TAB>tok1..tok12<TAB>d1..d7 per row, ';' comment lines allowed.
; Every 4th row after a fixed shuffle goes to validation and is never trained on.
; ---------------------------------------------------------------------------
nxSwLoadReal(path) {
	slot := {trainX: [], trainY: [], valX: [], valY: [], total: 0}
	if (path = "" || !FileExist(path))
		return slot
	try txt := FileRead(path, "UTF-8")
	catch
		return slot
	rows := []
	for line in StrSplit(txt, "`n", "`r") {
		line := Trim(line)
		if (line = "" || SubStr(line, 1, 1) = ";")
			continue
		parts := StrSplit(line, "`t")
		if (parts.Length < 2 + NxSw_SampleCount() || StrLower(Trim(parts[1])) != "edge")
			continue
		ys := Trim(parts[2])
		if (ys != "0" && ys != "1")
			continue
		tok := [], dense := [], ok := 1
		Loop NxSw_SeqLen() {
			v := Trim(parts[2 + A_Index])
			if !IsNumber(v) {
				ok := 0
				break
			}
			t := Integer(v + 0)
			if (t < 1 || t >= NxSw_Vocab()) {
				ok := 0
				break
			}
			tok.Push(t)
		}
		Loop NxSw_DenseCount() {
			v := Trim(parts[2 + NxSw_SeqLen() + A_Index])
			if !IsNumber(v) {
				ok := 0
				break
			}
			dense.Push(v + 0)
		}
		if !ok
			continue
		rows.Push({x: {tok: tok, dense: dense}, y: ys + 0})
	}
	seed := 20261228
	nxSwShuffleLocal(rows, &seed)
	slot.total := rows.Length
	i := 1
	while (i <= rows.Length) {
		if (Mod(i, 4) = 0) {
			slot.valX.Push(rows[i].x)
			slot.valY.Push(rows[i].y)
		} else {
			slot.trainX.Push(rows[i].x)
			slot.trainY.Push(rows[i].y)
		}
		i += 1
	}
	return slot
}

; ---------------------------------------------------------------------------
; Model helpers
; ---------------------------------------------------------------------------

; Probability of one sample {tok, dense} under a trained model Map (same maths as the watch).
; nxSwProbCache (a Map, reset for each new network) keeps repeated simulator lookups
; cheap while thresholds are tuned on the same weights.
nxSwProbX(mdl, sample) {
	global nxSwProbCache
	if IsObject(nxSwProbCache) && IsObject(sample) && HasProp(sample, "tok") && HasProp(sample, "dense") {
		key := ""
		for t in sample.tok
			key .= t ","
		key .= "|"
		for v in sample.dense
			key .= Round(v + 0, 3) ","
		if nxSwProbCache.Has(key)
			return nxSwProbCache[key]
		p := NxSw_NetProb(mdl["net"], sample)
		nxSwProbCache[key] := p
		return p
	}
	return NxSw_NetProb(mdl["net"], sample)
}

nxSwClearProbCache() {
	global nxSwProbCache
	nxSwProbCache := Map()
}

nxSwProbs(mdl, xs) {
	out := []
	for x in xs
		out.Push(nxSwProbX(mdl, x))
	return out
}

; Confusion counts at one threshold.
nxSwAt(probs, ys, thr) {
	tp := 0, fp := 0, tn := 0, fn := 0
	i := 1
	while (i <= ys.Length) {
		p := probs[i]
		if (ys[i] = 1) {
			if (p >= thr)
				tp += 1
			else
				fn += 1
		} else {
			if (p >= thr)
				fp += 1
			else
				tn += 1
		}
		i += 1
	}
	tpr := tp / Max(1, tp + fn)
	fpr := fp / Max(1, fp + tn)
	acc := (tp + tn) / Max(1, tp + tn + fp + fn)
	return {acc: acc, tpr: tpr, fpr: fpr, tp: tp, fp: fp, tn: tn, fn: fn}
}

; Cruise shares at one threshold: missShare = edge looks with P(edge) <= thr,
; allowShare = non-edge looks with P(edge) <= thr.
nxSwCruiseStats(probs, ys, thr) {
	nPos := 0, nNeg := 0, miss := 0, allow := 0
	i := 1
	while (i <= ys.Length) {
		if (ys[i] = 1) {
			nPos += 1
			if (probs[i] <= thr)
				miss += 1
		} else {
			nNeg += 1
			if (probs[i] <= thr)
				allow += 1
		}
		i += 1
	}
	return {missShare: miss / Max(1, nPos), allowShare: allow / Max(1, nNeg)}
}

; ---------------------------------------------------------------------------
; Training: tokenized neural network with backpropagation (plain SGD).
; ---------------------------------------------------------------------------

; Numeric tanh (AutoHotkey v2 has no built-in Tanh).
nxSwTanh(v) {
	if (v > 20)
		return 1.0
	if (v < -20)
		return -1.0
	e2 := Exp(2 * v)
	return (e2 - 1) / (e2 + 1)
}

; One SGD step on one sample. net = {vocab, seq, E, H, IDIM, embed[], w1[], b1[], w2[], b2}.
; zd = standardized dense input (7 numbers clamped to -3..3). Modifies net in place.
nxSwTrainStep(net, sample, zd, y, lr, l2) {
	static x := [], dx := [], hid := []
	E := net.E, H := net.H, IDIM := net.IDIM, dn := NxSw_DenseCount()
	if (x.Length = 0) {
		x.Length := IDIM
		dx.Length := IDIM
		hid.Length := H
	}
	embed := net.embed, w1 := net.w1, b1 := net.b1, w2 := net.w2
	; ---- input vector: embeddings of the 12 tokens, then the 7 dense values ----
	pos := 0
	for idv in sample.tok {
		base := idv * E
		k := 1
		while (k <= E) {
			x[++pos] := embed[base + k]
			k += 1
		}
	}
	k := 1
	while (k <= dn) {
		x[++pos] := zd[k]
		k += 1
	}
	; ---- hidden layer (tanh) and output ----
	j := 1
	z := net.b2
	while (j <= H) {
		off := (j - 1) * IDIM
		s := b1[j]
		i := 1
		while (i <= IDIM) {
			s += w1[off + i] * x[i]
			i += 1
		}
		hj := nxSwTanh(s)
		hid[j] := hj
		z += w2[j] * hj
		j += 1
	}
	p := 1 / (1 + Exp(-z))
	; Edge rows count double in the loss (a missed edge costs more than a false alarm).
	g := (p - y) * ((y = 1) ? 2.0 : 1.0)
	; ---- backward: output layer, hidden layer, token embeddings ----
	i := 1
	while (i <= IDIM) {
		dx[i] := 0.0
		i += 1
	}
	j := 1
	while (j <= H) {
		hj := hid[j]
		dh := g * w2[j] * (1 - hj * hj)
		w2[j] -= lr * (g * hj + l2 * w2[j])
		b1[j] -= lr * dh
		off := (j - 1) * IDIM
		i := 1
		while (i <= IDIM) {
			wo := w1[off + i]
			dx[i] += wo * dh
			w1[off + i] := wo - lr * (dh * x[i] + l2 * wo)
			i += 1
		}
		j += 1
	}
	net.b2 := net.b2 - lr * g
	pos := 0
	for idv in sample.tok {
		base := idv * E
		k := 1
		while (k <= E) {
			pos += 1
			idx := base + k
			ew := embed[idx]
			embed[idx] := ew - lr * (dx[pos] + l2 * ew)
			k += 1
		}
	}
}

; Trains the token MLP on samples xs (80% train / 20% test split of the first genN rows;
; mined rows after genN are extra training rows only) plus optional real rows.
; Returns a model Map {net, allN, trainN, realN}; thresholds and scores are filled in by
; nxSwApply().
nxSwTrain(xs, ys, epochs := 16, realXs := "", realYs := "", genN := 0) {
	m := xs.Length
	gN := (genN > 0) ? genN : m
	trainN := Floor(gN * 0.8)
	extraStart := gN + 1
	extraN := m - gN
	realN := (IsObject(realXs) && IsObject(realYs) && realXs.Length > 0) ? realXs.Length : 0
	E := NxSw_EmbedDim(), H := NxSw_Hidden(), IDIM := NxSw_InputDim(), seq := NxSw_SeqLen()
	dn := NxSw_DenseCount(), vocab := NxSw_Vocab()
	; ---- dense standardization over the training rows ----
	mean := [], sd := []
	j := 1
	while (j <= dn) {
		sum := 0.0, cnt := 0
		i := 1
		while (i <= trainN) {
			sum += xs[i].dense[j], cnt += 1, i += 1
		}
		i := extraStart
		while (i <= m) {
			sum += xs[i].dense[j], cnt += 1, i += 1
		}
		if (realN > 0) {
			i := 1
			while (i <= realN) {
				sum += realXs[i].dense[j], cnt += 1, i += 1
			}
		}
		mu := sum / Max(1, cnt), v := 0.0
		i := 1
		while (i <= trainN) {
			d := xs[i].dense[j] - mu
			v += d * d
			i += 1
		}
		i := extraStart
		while (i <= m) {
			d := xs[i].dense[j] - mu
			v += d * d
			i += 1
		}
		if (realN > 0) {
			i := 1
			while (i <= realN) {
				d := realXs[i].dense[j] - mu
				v += d * d
				i += 1
			}
		}
		s := Sqrt(v / Max(1, cnt))
		mean.Push(mu)
		sd.Push(s < 0.000001 ? 1.0 : s)
		j += 1
	}
	; ---- precompute standardized dense rows ----
	zdX := []
	i := 1
	while (i <= m) {
		zdX.Push(nxSwStdDense(xs[i].dense, mean, sd))
		i += 1
	}
	zdR := []
	i := 1
	while (i <= realN) {
		zdR.Push(nxSwStdDense(realXs[i].dense, mean, sd))
		i += 1
	}
	; ---- weight initialization (deterministic) ----
	embed := []
	i := 1
	while (i <= vocab * E) {
		if (i <= E)
			embed.Push(0.0)
		else
			embed.Push((nxSwWRnd() * 2 - 1) * 0.25)
		i += 1
	}
	scale := 0.8 / Sqrt(IDIM)
	w1 := [], b1 := [], w2 := []
	i := 1
	while (i <= H * IDIM) {
		w1.Push((nxSwWRnd() * 2 - 1) * scale)
		i += 1
	}
	j := 1
	while (j <= H) {
		b1.Push(0.0)
		w2.Push((nxSwWRnd() * 2 - 1) * 0.25)
		j += 1
	}
	net := {vocab: vocab, seq: seq, E: E, H: H, IDIM: IDIM, embed: embed, w1: w1, b1: b1, w2: w2, b2: 0.0}
	; averaged weights over the last two thirds of the epochs
	avgStart := Max(1, epochs // 3)
	avgN := epochs - avgStart + 1
	aEmbed := [], aW1 := [], aB1 := [], aW2 := []
	i := 1
	while (i <= vocab * E) {
		aEmbed.Push(0.0)
		i += 1
	}
	i := 1
	while (i <= H * IDIM) {
		aW1.Push(0.0)
		i += 1
	}
	j := 1
	while (j <= H) {
		aB1.Push(0.0)
		aW2.Push(0.0)
		j += 1
	}
	aB2 := 0.0
	l2 := 0.00005
	ep := 1
	while (ep <= epochs) {
		if (ep <= epochs * 0.4)
			lr := 0.05
		else if (ep <= epochs * 0.7)
			lr := 0.025
		else
			lr := 0.01
		; generated train split
		i := 1
		while (i <= trainN) {
			nxSwTrainStep(net, xs[i], zdX[i], ys[i], lr, l2)
			i += 1
		}
		; mined self-play rows (training only)
		i := extraStart
		while (i <= m) {
			nxSwTrainStep(net, xs[i], zdX[i], ys[i], lr, l2)
			i += 1
		}
		; real sweep look rows (training only)
		i := 1
		while (i <= realN) {
			nxSwTrainStep(net, realXs[i], zdR[i], realYs[i], lr, l2)
			i += 1
		}
		if (ep >= avgStart) {
			i := 1
			while (i <= vocab * E) {
				aEmbed[i] += net.embed[i]
				i += 1
			}
			i := 1
			while (i <= H * IDIM) {
				aW1[i] += net.w1[i]
				i += 1
			}
			j := 1
			while (j <= H) {
				aB1[j] += net.b1[j]
				aW2[j] += net.w2[j]
				j += 1
			}
			aB2 += net.b2
		}
		ep += 1
	}
	i := 1
	while (i <= vocab * E) {
		aEmbed[i] /= avgN
		i += 1
	}
	i := 1
	while (i <= H * IDIM) {
		aW1[i] /= avgN
		i += 1
	}
	j := 1
	while (j <= H) {
		aB1[j] /= avgN
		aW2[j] /= avgN
		j += 1
	}
	net.embed := aEmbed, net.w1 := aW1, net.b1 := aB1, net.w2 := aW2, net.b2 := aB2 / avgN
	net.mean := mean, net.std := sd
	net.minProb := 0.6, net.cruiseMax := 0.0, net.tpr := 0.0, net.fpr := 0.0, net.hardAcc := 0.0
	nxSwDbg("train H=" H " E=" E " IDIM=" IDIM " params=" NxSw_ParamCount() " epochs=" epochs " trainN=" trainN " testN=" (gN - trainN) " extraTrain=" extraN " realTrain=" realN)
	return Map("net", net, "allN", gN, "trainN", trainN, "realN", realN)
}

; Standardizes the 7 dense features and clamps them to -3..3.
nxSwStdDense(dense, mean, sd) {
	out := []
	i := 1
	while (i <= NxSw_DenseCount()) {
		out.Push(Min(3.0, Max(-3.0, (dense[i] + 0 - mean[i]) / sd[i])))
		i += 1
	}
	return out
}

; Picks edge threshold minProb on the generated test split (grid 0.30..0.92, FPR <= 5%,
; best Youden J), cruiseMax (0.01..min(0.10, minProb-0.05), at most 2% true edge looks among
; cruise-allowed test looks), then scores hard holdout and held-out real rows.
nxSwSelectThresholds(mdl, xs, ys, hardXs, hardYs, realValXs, realValYs) {
	trainN := mdl["trainN"] + 0, allN := mdl["allN"] + 0
	testX := [], testY := []
	i := trainN + 1
	while (i <= allN) {
		testX.Push(xs[i])
		testY.Push(ys[i])
		i += 1
	}
	testP := nxSwProbs(mdl, testX)
	nTestPos := 0, nTestNeg := 0
	for yv in testY {
		if yv
			nTestPos += 1
		else
			nTestNeg += 1
	}
	for thDbg in [0.01, 0.02, 0.05, 0.10, 0.20, 0.32, 0.50] {
		csDbg := nxSwCruiseStats(testP, testY, thDbg)
		nxSwDbg("  test thr=" Format("{:.2f}", thDbg) " miss=" Format("{:.4f}", csDbg.missShare) " allow=" Format("{:.4f}", csDbg.allowShare))
	}
	bestThr := 0.60, bestJ := -2.0, bestRes := "", found := 0
	ti := 30
	while (ti <= 92) {
		th := ti / 100
		r := nxSwAt(testP, testY, th)
		if (r.fpr <= 0.05) {
			jv := r.tpr - r.fpr
			if (jv > bestJ + 0.00001) {
				bestJ := jv
				bestThr := th
				bestRes := r
				found := 1
			}
		}
		ti += 1
	}
	if !found {
		; no threshold met the 5% limit: relax to 10%
		ti := 30
		while (ti <= 92) {
			th := ti / 100
			r := nxSwAt(testP, testY, th)
			if (r.fpr <= 0.10) {
				jv := r.tpr - r.fpr
				if (jv > bestJ + 0.00001) {
					bestJ := jv
					bestThr := th
					bestRes := r
					found := 1
				}
			}
			ti += 1
		}
	}
	if !IsObject(bestRes) {
		bestThr := 0.60
		bestRes := nxSwAt(testP, testY, bestThr)
	}
	nxSwDbg("  edge thr=" bestThr " acc=" Format("{:.4f}", bestRes.acc) " tpr=" Format("{:.4f}", bestRes.tpr) " fpr=" Format("{:.4f}", bestRes.fpr))

	; Cruise threshold: highest limit where at most 2% of the test looks allowed to cruise
	; are true edge looks.
	cruiseMax := 0.0, cruiseMiss := 1.0, cruiseShare := 0.0
	ci := Floor(Min(10, Round((bestThr - 0.05) * 100)))
	while (ci >= 1) {
		th := ci / 100
		cs := nxSwCruiseStats(testP, testY, th)
		missN := cs.missShare * nTestPos, allowN := cs.allowShare * nTestNeg
		bad := missN / Max(1, missN + allowN)
		if (bad <= 0.02 && allowN >= 1) {
			cruiseMax := th, cruiseMiss := cs.missShare, cruiseShare := cs.allowShare
			break
		}
		ci -= 1
	}
	nxSwDbg("  cruiseMax=" Format("{:.2f}", cruiseMax) " miss=" Format("{:.4f}", cruiseMiss) " allow=" Format("{:.4f}", cruiseShare))

	m := nxSwRowMetrics(mdl, xs, ys, hardXs, hardYs, realValXs, realValYs, bestThr, cruiseMax)
	m["minProb"] := bestThr
	m["cruiseMax"] := cruiseMax
	return m
}

; Scores the row sets at one edge threshold (thr) and cruise limit (cruiseMax): generated
; test split, hard holdout and held-out real rows. Returns acc/tpr/fpr, cruise shares, hard
; and real metrics.
nxSwRowMetrics(mdl, xs, ys, hardXs, hardYs, realValXs, realValYs, thr, cruiseMax, quiet := 0) {
	trainN := mdl["trainN"] + 0, allN := mdl["allN"] + 0
	testX := [], testY := []
	i := trainN + 1
	while (i <= allN) {
		testX.Push(xs[i])
		testY.Push(ys[i])
		i += 1
	}
	testP := nxSwProbs(mdl, testX)
	tr := nxSwAt(testP, testY, thr)
	cs := nxSwCruiseStats(testP, testY, cruiseMax)
	hardAcc := 0.0, hardCruiseMiss := 0.0
	if IsObject(hardXs) && hardXs.Length > 0 && IsObject(hardYs) {
		hp := nxSwProbs(mdl, hardXs)
		hr := nxSwAt(hp, hardYs, thr)
		hardAcc := hr.acc
		hc := nxSwCruiseStats(hp, hardYs, cruiseMax)
		hardCruiseMiss := hc.missShare
	}
	realValAcc := 0.0, realValN := 0
	if IsObject(realValXs) && IsObject(realValYs) && realValXs.Length > 0 {
		vp := nxSwProbs(mdl, realValXs)
		vr := nxSwAt(vp, realValYs, thr)
		realValAcc := vr.acc, realValN := realValXs.Length
	}
	if !quiet
		nxSwDbg("  rows thr=" Format("{:.2f}", thr) " cruiseMax=" Format("{:.2f}", cruiseMax) " acc=" Format("{:.4f}", tr.acc) " tpr=" Format("{:.4f}", tr.tpr) " fpr=" Format("{:.4f}", tr.fpr) " hardAcc=" Format("{:.4f}", hardAcc) " hardMiss=" Format("{:.4f}", hardCruiseMiss) " realN=" realValN " realAcc=" Format("{:.4f}", realValAcc))
	return Map("acc", tr.acc, "tpr", tr.tpr, "fpr", tr.fpr
		, "cruiseMiss", cs.missShare, "cruiseShare", cs.allowShare
		, "hardAcc", hardAcc, "hardCruiseMiss", hardCruiseMiss
		, "realValAcc", realValAcc, "realValN", realValN)
}

; ---------------------------------------------------------------------------
; Self-play: simulated decision episodes (same rules as nxS_Leg with the learned model)
; ---------------------------------------------------------------------------

; Builds simulated leg scenarios with fixed per-episode seeds: {seed, dens, L, Wd, startS,
; startLat, noise, dip, limit, halfA, halfL, viewA, viewL}. Mix: normal, hard, sparse, storm.
nxSwMakeScenarios(count, seed) {
	global nxSwSeed
	oldSeed := nxSwSeed
	scens := []
	nxSwSeed := seed
	Loop count {
		r := nxSwRnd()
		kind := "normal"
		if (r < 0.34) {
			; normal field (researched wiki field shape, else random)
			if !nxSwWebDims(&L, &Wd)
				L := nxSwR(12, 46), Wd := nxSwR(12, 34)
			dens := nxSwR(0.45, 1.0)
			noise := nxSwR(0.010, 0.030), dip := 0.02, nearProb := 0.40
		} else if (r < 0.67) {
			; hard field (same distribution as the hard holdout rows)
			kind := "hard"
			if !nxSwWebDims(&L, &Wd)
				L := nxSwR(10, 46), Wd := nxSwR(10, 34)
			dens := nxSwR(0.22, 0.95)
			noise := nxSwR(0.025, 0.060), dip := 0.06, nearProb := 0.25
		} else if (r < 0.85) {
			; sparse field
			kind := "sparse"
			if !nxSwWebDims(&L, &Wd)
				L := nxSwR(10, 36), Wd := nxSwR(10, 28)
			dens := nxSwR(0.16, 0.30)
			noise := nxSwR(0.020, 0.050), dip := 0.04, nearProb := 0.30
		} else {
			; storm: noisy frames, many bad frames
			kind := "storm"
			if !nxSwWebDims(&L, &Wd)
				L := nxSwR(10, 46), Wd := nxSwR(10, 34)
			dens := nxSwR(0.25, 1.0)
			noise := nxSwR(0.035, 0.075), dip := nxSwR(0.08, 0.13), nearProb := 0.30
		}
		if (nxSwRnd() < 0.5)
			halfA := 3.5, halfL := 5.0, viewA := 7.0, viewL := 12.0
		else
			halfA := 5.0, halfL := 3.5, viewA := 12.0, viewL := 7.0
		if (nxSwRnd() < nearProb)
			short := nxSwR(4.2, 8)
		else
			short := nxSwR(8, Max(9, L - 2))
		d0 := Min(L - 1, short)
		startS := L - d0
		startLat := nxSwR(0.5, Wd - 0.5)
		limit := Max(3, Round(d0 + nxSwR(-6, 30)))
		scens.Push({seed: seed + A_Index * 7919 + 13, dens: dens, L: L, Wd: Wd, startS: startS
			, startLat: startLat, noise: noise, dip: dip, limit: limit
			, halfA: halfA, halfL: halfL, viewA: viewA, viewL: viewL, kind: kind})
	}
	nxSwSeed := oldSeed
	return scens
}

nxSwRollPush(roll, v) {
	roll.Push(v + 0)
	if (roll.Length > 12)
		roll.RemoveAt(1)
}

nxSwRollAvg(roll) {
	s := 0.0
	for v in roll
		s += v
	return (roll.Length > 0) ? s / roll.Length : 0.0
}

; One simulated leg with the brain's decision rules:
;   step 1 / cruise step 2 when P(edge) <= cruiseMax and at least 5 tiles remain on the leg;
;   edge candidate when P(edge) >= minProb, confirmed by a second capture.
; True label follows the distance d = L - pos: d <= 2 edge zone, d >= 4 inside.
; Returns {missed, early, looks}. missed = walked past the edge zone (d < -2) or hit the leg
; limit past the edge without a confirmed edge. early = confirmed edge more than 4.5 tiles
; before the true edge (clearly inside; turns 3.5..4.5 tiles before the edge are inside the
; label gap and back-off covers them). Optional trace array gets {x, y, p, d} rows where x is
; the input sample.
nxSwSimEpisode(mdl, sc, trace := "") {
	global nxSwSeed
	nxSwSeed := sc.seed
	minP := mdl["minProb"] + 0.0, cMax := mdl["cruiseMax"] + 0.0
	L := sc.L, Wd := sc.Wd
	nxSwSimReading(sc, sc.startS, sc.startLat, &near, &cov, &patches)
	roll := [near], covPeak := cov
	pos := sc.startS, walked := 0, looks := 1
	sCurN := near, sCurC := cov, sCurP := patches
	out := {missed: 0, early: 0, looks: 0}
	limit := sc.limit
	loop 220 {
		if (walked >= limit) {
			if ((L - pos) < 0.0)
				out.missed := 1
			break
		}
		avgNow := nxSwRollAvg(roll)
		step := 1
		remain := limit - walked
		if (walked >= 1 && remain >= 5) {
			pC := nxSwProbX(mdl, NxSw_Sample(sCurN, sCurC, sCurP, avgNow, covPeak, roll.Length))
			if (pC <= cMax)
				step := Min(2, remain - 3)
		}
		if (step > remain)
			step := remain
		pos += step, walked += step
		nxSwSimReading(sc, pos, sc.startLat, &near, &cov, &patches)
		looks += 1
		if (cov > covPeak)
			covPeak := cov
		avgNear := nxSwRollAvg(roll)
		sample := NxSw_Sample(near, cov, patches, avgNear, covPeak, roll.Length)
		p := nxSwProbX(mdl, sample)
		dRow := L - pos
		yRow := (dRow <= 2.0) ? 1 : ((dRow >= 4.0) ? 0 : -1)
		if (IsObject(trace) && yRow >= 0)
			trace.Push({x: sample, y: yRow, p: p, d: dRow})
		pushed := 0, confirmed := 0, lastP2 := 0.0
		if (walked >= 1 && p >= minP) {
			; second capture must also reach the edge threshold
			nxSwSimReading(sc, pos, sc.startLat, &n2, &c2, &patches2)
			looks += 1
			cp := Max(covPeak, c2)
			sample2 := NxSw_Sample(n2, c2, patches2, avgNear, cp, roll.Length)
			p2 := nxSwProbX(mdl, sample2)
			lastP2 := p2
			if (IsObject(trace) && yRow >= 0)
				trace.Push({x: sample2, y: yRow, p: p2, d: dRow})
			if (p2 >= minP)
				confirmed := 1
			else {
				covPeak := cp
				nxSwRollPush(roll, n2)
				sCurN := n2, sCurC := c2, sCurP := patches2
				pushed := 1
			}
		}
		if confirmed {
			turnD := L - pos
			if (turnD > 4.5) {
				out.early := 1
				nxSwDbg("  early k=" sc.kind " dens=" Format("{:.2f}", sc.dens) " d0=" Format("{:.1f}", L - sc.startS) " d=" Format("{:+.2f}", turnD) " p=" Format("{:.3f}", p) " p2=" Format("{:.3f}", lastP2) " near=" near " cov=" cov " rollN=" roll.Length " rollAvg=" Format("{:.3f}", avgNear) " covPeak=" covPeak " walked=" walked " limit=" limit)
			}
			break
		}
		if !pushed {
			nxSwRollPush(roll, near)
			sCurN := near, sCurC := cov, sCurP := patches
		}
		if (L - pos < -2.0) {
			out.missed := 1
			nxSwDbg("  missed k=" sc.kind " dens=" Format("{:.2f}", sc.dens) " d0=" Format("{:.1f}", L - sc.startS) " d=" Format("{:+.2f}", L - pos) " near=" near " cov=" cov " rollN=" roll.Length " rollAvg=" Format("{:.3f}", avgNear) " covPeak=" covPeak " walked=" walked " limit=" limit)
			break
		}
	}
	out.looks := looks
	return out
}

nxSwEvalScenarios(mdl, scens) {
	out := {missed: 0, early: 0, looks: 0, episodes: scens.Length, byKind: Map()}
	for sc in scens {
		st := nxSwSimEpisode(mdl, sc)
		out.missed += st.missed
		out.early += st.early
		out.looks += st.looks
		kind := HasProp(sc, "kind") ? sc.kind : "?"
		if !out.byKind.Has(kind)
			out.byKind[kind] := {n: 0, missed: 0, early: 0, looks: 0}
		bk := out.byKind[kind]
		bk.n += 1, bk.missed += st.missed, bk.early += st.early, bk.looks += st.looks
	}
	return out
}

; One-line breakdown of an episode evaluation by scenario kind (debug log only).
nxSwEvText(ev) {
	s := ""
	for kind, bk in ev.byKind
		s .= (s = "" ? "" : " ") kind ":n=" bk.n ",m=" bk.missed ",e=" bk.early ",l=" bk.looks
	return s
}

; ---------------------------------------------------------------------------
; Policy tuning and mastery
; ---------------------------------------------------------------------------

; Applies row thresholds to mdl, then tunes minProb on the tuning episodes: tries thresholds
; around the row pick and keeps the one with the fewest missed edges, then fewest early edges,
; then fewest looks on the tuning legs (ties prefer the lower threshold for higher sensitivity).
nxSwApply(mdl, xs, ys, hardXs, hardYs, realValXs, realValYs, tuneScens) {
	sel := nxSwSelectThresholds(mdl, xs, ys, hardXs, hardYs, realValXs, realValYs)
	for k, v in sel
		mdl[k] := v
	baseMin := sel["minProb"] + 0.0
	cMax := sel["cruiseMax"] + 0.0
	evp := nxSwEvalScenarios(mdl, tuneScens)
	bestMissed := evp.missed, bestEarly := evp.early, bestLooks := evp.looks, bestMin := baseMin
	bestMet := sel
	for d in [-0.06, -0.03, 0.03, 0.06, 0.09, 0.12, 0.15] {
		cand := Round(baseMin + d, 2)
		if (cand < 0.30 || cand > 0.95 || cand <= cMax + 0.05)
			continue
		mdl["minProb"] := cand
		ev := nxSwEvalScenarios(mdl, tuneScens)
		better := 0
		if (ev.missed < bestMissed)
			better := 1
		else if (ev.missed = bestMissed && ev.early < bestEarly)
			better := 1
		else if (ev.missed = bestMissed && ev.early = bestEarly && ev.looks < bestLooks)
			better := 1
		else if (ev.missed = bestMissed && ev.early = bestEarly && ev.looks = bestLooks && cand < bestMin)
			better := 1
		if !better
			continue
		; keep the row targets (TPR, FPR, hard holdout) intact when tuning the threshold
		m2 := nxSwRowMetrics(mdl, xs, ys, hardXs, hardYs, realValXs, realValYs, cand, cMax, 1)
		if ((m2["tpr"] + 0) < 0.985 || (m2["fpr"] + 0) > 0.02 || (m2["hardAcc"] + 0) < 0.955 || (m2["hardCruiseMiss"] + 0) > 0.01)
			continue
		bestMissed := ev.missed, bestEarly := ev.early, bestLooks := ev.looks, bestMin := cand, bestMet := m2
	}
	mdl["minProb"] := bestMin
	met := nxSwRowMetrics(mdl, xs, ys, hardXs, hardYs, realValXs, realValYs, bestMin, cMax)
	for k, v in met
		mdl[k] := v
	mdl["cruiseMax"] := cMax
	net := mdl["net"]
	net.minProb := bestMin, net.cruiseMax := cMax
	net.tpr := mdl["tpr"] + 0, net.fpr := mdl["fpr"] + 0, net.hardAcc := mdl["hardAcc"] + 0
	nxSwDbg("  policy minProb=" Format("{:.2f}", bestMin) " (row pick " Format("{:.2f}", baseMin) ") tune missed=" bestMissed " early=" bestEarly " looks=" bestLooks)
}

; Mastery target check. Returns 1 when all targets are met, else 0.
; Targets: test acc >= 98.5%, TPR >= 98.5%, FPR <= 2%, hard holdout acc >= 95.5%, hard
; cruise edge misses <= 1%, 0 missed edges on the holdout legs, early turns on at most 5% of
; the holdout legs, and real agreement >= 95% when at least 8 held-out real rows exist.
; "Perfect" means these measured targets, not a guarantee for the live game.
nxSwMastery(mdl, evHold) {
	acc := mdl["acc"] + 0.0, tpr := mdl["tpr"] + 0.0, fpr := mdl["fpr"] + 0.0
	hardAcc := mdl["hardAcc"] + 0.0, hardMiss := mdl["hardCruiseMiss"] + 0.0
	rN := mdl["realValN"] + 0, rAcc := mdl["realValAcc"] + 0.0
	if (acc < 0.985 || tpr < 0.985 || fpr > 0.02 || hardAcc < 0.955 || hardMiss > 0.01)
		return 0
	if (rN >= 8 && rAcc < 0.95)
		return 0
	if (evHold.missed > 0 || evHold.early > Floor(evHold.episodes * 0.05))
		return 0
	return 1
}

; Collects hard training samples from simulated episodes:
;   - all labelled looks of a missed or early-turn episode;
;   - borderline looks of good episodes (edge-zone look with P(edge) < minProb, interior look
;     with P(edge) >= 0.65 * minProb).
; Rows are de-duplicated by label, tokens and rounded dense values. Returns the number added.
nxSwMine(mdl, scens, outX, outY, keys, maxAdd := 160) {
	added := 0
	minP := mdl["minProb"] + 0.0
	for sc in scens {
		if (added >= maxAdd)
			break
		trace := []
		st := nxSwSimEpisode(mdl, sc, trace)
		bad := (st.missed || st.early) ? 1 : 0
		for row in trace {
			if (added >= maxAdd)
				break
			take := bad
			if (!take) {
				if (row.y = 1 && row.p < minP && row.p >= 0.25)
					take := 1
				else if (row.y = 0 && row.p >= minP * 0.65)
					take := 1
			}
			if (!take)
				continue
			key := row.y "|"
			for t in row.x.tok
				key .= t ","
			for v in row.x.dense
				key .= Format("{:.2f}", v + 0) ","
			if keys.Has(key)
				continue
			keys[key] := 1
			outX.Push(row.x)
			outY.Push(row.y)
			added += 1
		}
	}
	return added
}

; Deep-enough copy of a candidate model Map for the best-round snapshot.
nxSwCloneArr(a) {
	b := []
	for v in a
		b.Push(v)
	return b
}

nxSwCloneMdl(mdl) {
	out := Map()
	for k, v in mdl {
		if (k = "net") {
			n := {}
			for nk, nv in v.OwnProps() {
				if (Type(nv) = "Array")
					n.%nk% := nxSwCloneArr(nv)
				else
					n.%nk% := nv
			}
			out[k] := n
		} else if (Type(v) = "Array") {
			out[k] := nxSwCloneArr(v)
		} else {
			out[k] := v
		}
	}
	return out
}

; Ranking of two candidates: mastery first, then fewer missed edges, fewer early edges,
; fewer holdout looks, higher hard-holdout accuracy, higher test accuracy.
nxSwBetter(candMastered, candEv, bestMastered, bestEv, candM, bestM) {
	if (candMastered != bestMastered)
		return candMastered > bestMastered ? 1 : 0
	if (candEv.missed != bestEv.missed)
		return candEv.missed < bestEv.missed ? 1 : 0
	if (candEv.early != bestEv.early)
		return candEv.early < bestEv.early ? 1 : 0
	if (candEv.looks != bestEv.looks)
		return candEv.looks < bestEv.looks ? 1 : 0
	if ((candM["hardAcc"] + 0) != (bestM["hardAcc"] + 0))
		return (candM["hardAcc"] + 0) > (bestM["hardAcc"] + 0) ? 1 : 0
	if ((candM["acc"] + 0) != (bestM["acc"] + 0))
		return (candM["acc"] + 0) > (bestM["acc"] + 0) ? 1 : 0
	return 0
}

nxSwJoin(arr) {
	s := ""
	for i, v in arr
		s .= (i > 1 ? "," : "") Format("{:.5f}", v)
	return s
}

; ---------------------------------------------------------------------------
; Run
; ---------------------------------------------------------------------------
outPath := (A_Args.Length >= 1) ? A_Args[1] : A_ScriptDir "\..\lib\xai_sweep_learned.ini"
if (A_Args.Length >= 2) {
	nxSwDbgPath := A_Args[2]
	try FileDelete nxSwDbgPath
}
nxSwDbg("run start")
t0 := A_TickCount
; v3.0.0 web training: field shapes from the researched wiki knowledge file (if present).
webN := nxSwLoadWebFields()
nxSwDbg("web fields=" webN " source=" nxSwWebSource " stamp=" nxSwWebStamp)
; Fixed generated training set and hard holdout (same on every attempt): normal + sparse
; field legs for training, hard + sparse field legs for the holdout rows. Samples are
; shuffled with a fixed seed so the generated test split is a mix of both field types.
nxSwSeed := 20261227
genA := nxSwGenSamples(90, 0)
nxSwSeed := 20261226
genB := nxSwGenSamples(28, 2)
gx := genA[1].Clone(), gy := genA[2].Clone()
for i, x in genB[1] {
	gx.Push(x), gy.Push(genB[2][i])
}
shSeed := 20261227
nxSwShuffleXY(gx, gy, &shSeed)
gen := [gx, gy]
nxSwSeed := 20261228
hardA := nxSwGenSamples(40, 1)
nxSwSeed := 20261225
hardB := nxSwGenSamples(25, 2)
hx := hardA[1].Clone(), hy := hardA[2].Clone()
for i, x in hardB[1] {
	hx.Push(x), hy.Push(hardB[2][i])
}
hard := [hx, hy]
nxSwDbg("gen rows=" gen[1].Length " hard rows=" hard[1].Length)

; Optional 3rd argument: epochs (default 8).
; Optional 4th argument: real sweep look rows TSV (default settings\xai_sweep_samples.tsv).
; Optional 5th argument: attempt seed (changes mining and self-play seeds only).
; Optional 6th argument: maximum self-training rounds (default 4).
epochs := (A_Args.Length >= 3) ? Integer(A_Args[3]) : 8
if (epochs < 5)
	epochs := 8
realPath := (A_Args.Length >= 4 && A_Args[4] != "") ? A_Args[4] : A_ScriptDir "\..\settings\xai_sweep_samples.tsv"
seedArg := (A_Args.Length >= 5) ? Integer(A_Args[5]) : 0
maxRounds := (A_Args.Length >= 6) ? Integer(A_Args[6]) : 4
if (maxRounds < 0)
	maxRounds := 0
if (maxRounds > 8)
	maxRounds := 8
real := nxSwLoadReal(realPath)
nxSwDbg("real rows=" real.total)

tuneScens := nxSwMakeScenarios(60, 770001)
holdScens := nxSwMakeScenarios(120, 880001)
nxSwDbg("scenarios tune=" tuneScens.Length " hold=" holdScens.Length)

genRowN := gen[1].Length
try mdl := nxSwTrain(gen[1], gen[2], epochs, real.trainX, real.trainY, genRowN)
catch as ex {
	nxSwDbg("base train error: " ex.Message " line " ex.Line " extra " ex.Extra)
	ExitApp 1
}
nxSwDbg("base trained at " (A_TickCount - t0) " ms")
nxSwClearProbCache()
try nxSwApply(mdl, gen[1], gen[2], hard[1], hard[2], real.valX, real.valY, tuneScens)
catch as ex {
	nxSwDbg("apply error: " ex.Message " line " ex.Line " extra " ex.Extra)
	ExitApp 1
}
nxSwDbg("apply done at " (A_TickCount - t0) " ms")
evHold := nxSwEvalScenarios(mdl, holdScens)
mastered := nxSwMastery(mdl, evHold)
nxSwDbg("round 0: mastery=" mastered " missed=" evHold.missed " early=" evHold.early " holdLooks=" evHold.looks " hardAcc=" Format("{:.4f}", mdl["hardAcc"]) " at " (A_TickCount - t0) " ms")
nxSwDbg("  holdout " nxSwEvText(evHold))
try bestMdl := nxSwCloneMdl(mdl)
catch as ex {
	nxSwDbg("clone error: " ex.Message " line " ex.Line " extra " ex.Extra)
	ExitApp 1
}
bestEv := {missed: evHold.missed, early: evHold.early, looks: evHold.looks, episodes: evHold.episodes}
bestMastered := mastered
rounds := 0
minedX := [], minedY := [], mineKeys := Map()
totalMined := 0
while (rounds < maxRounds && !mastered) {
	rounds += 1
	try {
		mineSeed := 990001 + seedArg * 1009 + rounds * 37
		scens := nxSwMakeScenarios(90, mineSeed)
		added := nxSwMine(mdl, scens, minedX, minedY, mineKeys)
	} catch as ex {
		nxSwDbg("round " rounds " mine error: " ex.Message " line " ex.Line " extra " ex.Extra)
		break
	}
	totalMined += added
	nxSwDbg("round " rounds ": mined=" added " (total " minedX.Length ")")
	if (added = 0)
		break
	; Retrain from scratch on the generated rows plus all mined self-play rows (each mined
	; look is added twice, so it weighs double). The generated test split stays untouched.
	tx := gen[1].Clone(), ty := gen[2].Clone()
	for i, x in minedX {
		tx.Push(x), ty.Push(minedY[i])
		tx.Push(x), ty.Push(minedY[i])
	}
	try mdl := nxSwTrain(tx, ty, epochs, real.trainX, real.trainY, genRowN)
	catch as ex {
		nxSwDbg("round " rounds " train error: " ex.Message " line " ex.Line " extra " ex.Extra)
		break
	}
	nxSwApply(mdl, gen[1], gen[2], hard[1], hard[2], real.valX, real.valY, tuneScens)
	evHold := nxSwEvalScenarios(mdl, holdScens)
	mastered := nxSwMastery(mdl, evHold)
	nxSwDbg("round " rounds ": mastery=" mastered " missed=" evHold.missed " early=" evHold.early " holdLooks=" evHold.looks " hardAcc=" Format("{:.4f}", mdl["hardAcc"]))
	nxSwDbg("  holdout " nxSwEvText(evHold))
	if nxSwBetter(mastered, evHold, bestMastered, bestEv, mdl, bestMdl) {
		; keep a snapshot of the best candidate so far
		bestMdl := nxSwCloneMdl(mdl)
		bestEv := {missed: evHold.missed, early: evHold.early, looks: evHold.looks, episodes: evHold.episodes}
		bestMastered := mastered
	}
	if mastered
		break
}
try {
	mdl := bestMdl
	evHold := nxSwEvalScenarios(mdl, holdScens)
	; Use the holdout numbers from the chosen model for the report (recompute if the snapshot
	; was not the last evaluated candidate).
	mastered := nxSwMastery(mdl, evHold)
	mdl["mastery"] := mastered
	mdl["missed"] := evHold.missed
	mdl["early"] := evHold.early
	mdl["episodes"] := evHold.episodes
	mdl["rounds"] := rounds
	mdl["mined"] := totalMined
} catch as ex {
	nxSwDbg("final eval error: " ex.Message " line " ex.Line " extra " ex.Extra)
	ExitApp 1
}
trainMs := A_TickCount - t0
samples := gen[1].Length
hardN := hard[1].Length
realTotal := real.total
genPos := 0
for yv in gen[2] {
	if yv
		genPos += 1
}
nxSwDbg("samples=" samples " pos=" genPos " hard=" hardN " real=" realTotal " rounds=" rounds " mined=" totalMined " trainMs=" trainMs)
nxSwDbg("final: mastery=" mastered " acc=" Format("{:.4f}", mdl["acc"]) " tpr=" Format("{:.4f}", mdl["tpr"]) " fpr=" Format("{:.4f}", mdl["fpr"]) " hardAcc=" Format("{:.4f}", mdl["hardAcc"]) " missed=" evHold.missed " early=" evHold.early " epLooks=" evHold.looks)

net := mdl["net"]
ini := "[meta]`r`n"
ini .= "version=3`r`n"
ini .= "algo=token-mlp`r`n"
	ini .= "trained=" FormatTime(, "yyyy-MM-dd HH:mm") "`r`n"
ini .= "samples=" samples "`r`n"
ini .= "hardHoldout=" hardN "`r`n"
ini .= "trainMs=" trainMs "`r`n"
ini .= "vocab=" NxSw_Vocab() "`r`n"
ini .= "seq=" NxSw_SeqLen() "`r`n"
ini .= "embed=" NxSw_EmbedDim() "`r`n"
ini .= "hidden=" NxSw_Hidden() "`r`n"
ini .= "dense=" NxSw_DenseCount() "`r`n"
ini .= "params=" NxSw_ParamCount() "`r`n"
ini .= "acc=" Format("{:.4f}", mdl["acc"]) "`r`n"
ini .= "hardAcc=" Format("{:.4f}", mdl["hardAcc"]) "`r`n"
ini .= "tpr=" Format("{:.4f}", mdl["tpr"]) "`r`n"
ini .= "fpr=" Format("{:.4f}", mdl["fpr"]) "`r`n"
ini .= "cruiseMax=" Format("{:.2f}", mdl["cruiseMax"]) "`r`n"
ini .= "cruiseMiss=" Format("{:.4f}", mdl["cruiseMiss"]) "`r`n"
ini .= "cruiseShare=" Format("{:.4f}", mdl["cruiseShare"]) "`r`n"
ini .= "hardCruiseMiss=" Format("{:.4f}", mdl["hardCruiseMiss"]) "`r`n"
ini .= "realSamples=" realTotal "`r`n"
ini .= "realValN=" mdl["realValN"] "`r`n"
ini .= "realValAcc=" Format("{:.4f}", mdl["realValAcc"]) "`r`n"
ini .= "mastery=" mastered "`r`n"
ini .= "missed=" evHold.missed "`r`n"
ini .= "early=" evHold.early "`r`n"
ini .= "episodes=" evHold.episodes "`r`n"
ini .= "rounds=" rounds "`r`n"
ini .= "mined=" totalMined "`r`n"
ini .= "webFields=" webN "`r`n"
ini .= "webSource=" nxSwWebSource "`r`n"
ini .= "webStamp=" nxSwWebStamp "`r`n"
ini .= "trainedOn=" (webN > 0 ? "web+simulation" : "simulation") "`r`n"
ini .= "names=" NxSw_DenseNames() "`r`n"
webNote := (webN > 0) ? ("Field shapes from " webN " researched wiki fields (" nxSwWebSource ", knowledge " nxSwWebStamp ") with +-1.6 tile jitter. ") : ""
if (realTotal > 0)
	ini .= "notes=" webNote "Trained on simulated looks plus " realTotal " real sweep log rows (auto-labelled by the sweep watch: confirmed edges and clear interior looks; not hand-labelled). Tokenizer: 9 view patches + near + cov + trend = 12 tokens; 47-token vocabulary; embedding 3; hidden 10 tanh; 592 weights. Self-play: " rounds " round(s), " totalMined " mined looks, holdout episodes missed=" evHold.missed " early=" evHold.early ", mastery=" mastered ".`r`n`r`n"
else
	ini .= "notes=" webNote "Trained on simulated looks only. Not real game screenshots. Tokenizer: 9 view patches + near + cov + trend = 12 tokens; 47-token vocabulary; embedding 3; hidden 10 tanh; 592 weights. Self-play: " rounds " round(s), " totalMined " mined looks, holdout episodes missed=" evHold.missed " early=" evHold.early ", mastery=" mastered ".`r`n`r`n"

ini .= "[net]`r`n"
ini .= "mean=" nxSwJoin(net.mean) "`r`n"
ini .= "std=" nxSwJoin(net.std) "`r`n"
ini .= "embed=" nxSwJoin(net.embed) "`r`n"
ini .= "w1=" nxSwJoin(net.w1) "`r`n"
ini .= "b1=" nxSwJoin(net.b1) "`r`n"
ini .= "w2=" nxSwJoin(net.w2) "`r`n"
ini .= "b2=" Format("{:.5f}", net.b2) "`r`n`r`n"

ini .= "[edge]`r`n"
ini .= "minProb=" Format("{:.3f}", mdl["minProb"]) "`r`n"
ini .= "cruiseMax=" Format("{:.2f}", mdl["cruiseMax"]) "`r`n"
ini .= "tpr=" Format("{:.4f}", mdl["tpr"]) "`r`n"
ini .= "fpr=" Format("{:.4f}", mdl["fpr"]) "`r`n"
ini .= "hardAcc=" Format("{:.4f}", mdl["hardAcc"]) "`r`n"

try {
	SplitPath outPath, , &outDir
	if (outDir != "" && !DirExist(outDir))
		DirCreate(outDir)
	f := FileOpen(outPath, "w", "UTF-8")
	f.Write(ini)
	f.Close()
} catch as e {
	; no console output: the macro starts this script with RunWait / Hide
	ExitApp 1
}
ExitApp 0
