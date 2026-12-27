/*
Nexa Macro - NxAI Field View (field sensing and whole-field sweep planning)

This file is part of Nexa Macro. Our source code will always be open and available.

Nexa Macro is free software: you can redistribute it and/or modify it under the terms of the GNU General Public License as published by the Free Software Foundation,
either version 3 of the License, or (at your option) any later version.

Nexa Macro is distributed in the hope that it will be useful, but WITHOUT ANY WARRANTY; without even the implied warranty of MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See the GNU General Public License for more details.

You should have received a copy of the GNU General Public License along with Nexa Macro (see LICENSE.md). If not, see <https://www.gnu.org/licenses/>.

Field size table and flower colour rules are adapted from BSSMACRO (GPL-3.0, AndrewStrong615/BSSMACRO:
bssmacro/constants.py FIELDS and bssmacro/core/fieldmap.py tint rules). See NOTICE.md.
*/

; Classifies one pixel (r,g,b 0..255) as the flower colour shown on the field:
;   "red", "blue", "white" or "other".
; Rules from BSSMACRO fieldmap.py (GPL-3.0), with a small light>=60 guard against dark noise.
NxAI_FieldPixelClass(r, g, b) {
	light := (r + g + b) / 3
	least := Min(r, g, b), most := Max(r, g, b)
	if (light >= 60 && r > 1.8 * g && r > 1.8 * b && r > 0.7 * light)
		return "red"
	if (light >= 60 && b > 1.35 * g && b > 1.6 * r && b > 0.7 * light)
		return "blue"
	if (least > 0.7 * most && most > Min(140, 1.1 * light))
		return "white"
	return "other"
}

; Private: scans the bitmap and returns a field report Map.
; Grid: 40 x 24 cells over the HUD-safe view (x 4-96 %, y 14-88 %).
; Every cell takes 5 spread samples (centre + 4 diagonals) instead of one 3x3 majority.
; A cell counts as flower when at least 2 of its 5 samples match the field colour.
; That is faster (5 samples per cell instead of 9) and works for sparse fields.
; Regions:
;   whole view, centre (cols 12-27, rows 8-18), near player (cols 15-24, rows 10-16, 10 x 7 cells).
; Report keys:
;   field, onField (0/1), coverage (0..1), dominant ("red"/"blue"/"white"/"mixed"/"none"),
;   colors (Map white/red/blue -> fraction), cellsW, cellsH, visibleW, visibleH (tiles, coarse),
;   centerOnField (0/1), nearCoverage (0..1), nearOnField (0/1), note.
NxAI_ScanFieldBitmap(pBitmap, fieldName := "") {
	info := (fieldName != "") ? NxAI_FieldInfo(fieldName) : ""
	expected := IsObject(info) ? StrLower(info["color"]) : ""
	mode := 4 ; 1 white, 2 red, 3 blue, 4 any flower colour
	if (expected = "white")
		mode := 1
	else if (expected = "red")
		mode := 2
	else if (expected = "blue")
		mode := 3
	rep := Map("field", IsObject(info) ? info["name"] : "", "onField", 0, "coverage", 0
		, "dominant", "none", "colors", Map("white", 0, "red", 0, "blue", 0)
		, "cellsW", 0, "cellsH", 0, "visibleW", 0, "visibleH", 0, "centerOnField", 0
		, "nearCoverage", 0, "nearOnField", 0, "note", "")
	if !pBitmap
		return rep

	cols := 40, rows := 24
	W := 0, H := 0, stride := 0, pScan0 := 0, bmpData := 0
	Gdip_GetImageDimensions(pBitmap, &W, &H)
	if (W < 80 || H < 80) {
		rep["note"] := "Screen capture too small for a field scan."
		return rep
	}
	if (Gdip_LockBits(pBitmap, 0, 0, W, H, &stride, &pScan0, &bmpData, 1, 0x26200a) != 0) {
		rep["note"] := "Could not read the screen capture."
		return rep
	}

	; HUD-safe sample area: skip the top bar and the hotbar at the bottom.
	x0 := Round(W * 0.04), x1 := Round(W * 0.96)
	y0 := Round(H * 0.14), y1 := Round(H * 0.88)
	cellW := (x1 - x0) / cols, cellH := (y1 - y0) / rows
	d := Max(2, Round(Min(cellW, cellH) / 6))
	yR0 := y0 + 10 * cellH, yR1 := y0 + 16 * cellH

	; Region bounds (inclusive cell indexes).
	CEN_C0 := 12, CEN_C1 := 27, CEN_R0 := 8, CEN_R1 := 18
	NEAR_C0 := 15, NEAR_C1 := 24, NEAR_R0 := 10, NEAR_R1 := 16
	centerN := (CEN_C1 - CEN_C0 + 1) * (CEN_R1 - CEN_R0 + 1)
	nearN := (NEAR_C1 - NEAR_C0 + 1) * (NEAR_R1 - NEAR_R0 + 1)

	matchCount := 0, centerMatch := 0, nearMatch := 0
	minC := cols, maxC := -1, minR := rows, maxR := -1
	nWhite := 0, nRed := 0, nBlue := 0
	totalSamples := cols * rows * 5
	dxi := [-d, d, -d, d], dyi := [-d, -d, d, d]

	Loop rows {
		rIdx := A_Index - 1
		py := Round(y0 + (rIdx + 0.5) * cellH)
		inNearR := (rIdx >= NEAR_R0 && rIdx <= NEAR_R1)
		inCenR := (rIdx >= CEN_R0 && rIdx <= CEN_R1)
		Loop cols {
			cIdx := A_Index - 1
			px := Round(x0 + (cIdx + 0.5) * cellW)
			cnt := 0
			; sample 0: centre
			Loop 5 {
				si := A_Index
				if (si = 1) {
					x := px, y := py
				} else {
					x := px + dxi[si - 1], y := py + dyi[si - 1]
				}
				if (x < 0)
					x := 0
				else if (x >= W)
					x := W - 1
				if (y < 0)
					y := 0
				else if (y >= H)
					y := H - 1
				p := pScan0 + y * stride + x * 4
				b := NumGet(p, "uchar"), g := NumGet(p + 1, "uchar"), r := NumGet(p + 2, "uchar")
				light := (r + g + b) / 3
				most := Max(r, g, b), least := Min(r, g, b)
				cid := 0
				if (least > 0.7 * most && most > Min(140, 1.1 * light))
					cid := 1
				else if (light >= 60 && r > 1.8 * g && r > 1.8 * b && r > 0.7 * light)
					cid := 2
				else if (light >= 60 && b > 1.35 * g && b > 1.6 * r && b > 0.7 * light)
					cid := 3
				if (cid = 1)
					nWhite += 1
				else if (cid = 2)
					nRed += 1
				else if (cid = 3)
					nBlue += 1
				if ((mode = 4 && cid > 0) || (mode = cid))
					cnt += 1
			}
			if (cnt >= 2) {
				matchCount += 1
				if (cIdx < minC)
					minC := cIdx
				if (cIdx > maxC)
					maxC := cIdx
				if (rIdx < minR)
					minR := rIdx
				if (rIdx > maxR)
					maxR := rIdx
				if (inCenR && cIdx >= CEN_C0 && cIdx <= CEN_C1)
					centerMatch += 1
				if (inNearR && cIdx >= NEAR_C0 && cIdx <= NEAR_C1)
					nearMatch += 1
			}
		}
	}
	Gdip_UnlockBits(pBitmap, &bmpData)

	total := cols * rows
	coverage := Round(matchCount / total, 3)
	nearCov := (nearN > 0) ? Round(nearMatch / nearN, 3) : 0
	centerCov := (centerN > 0) ? centerMatch / centerN : 0

	; dominant colour among the samples
	best := "none", bestN := 0, second := 0
	for pair in [["white", nWhite], ["red", nRed], ["blue", nBlue]] {
		n := pair[2]
		if (n > bestN) {
			second := bestN, bestN := n, best := pair[1]
		} else if (n > second) {
			second := n
		}
	}
	dominant := (bestN = 0) ? "none" : ((bestN >= 1.3 * Max(1, second)) ? best : "mixed")

	rep["coverage"] := coverage
	rep["onField"] := (coverage >= 0.10) ? 1 : 0
	rep["dominant"] := dominant
	rep["centerOnField"] := (centerCov >= 0.20) ? 1 : 0
	rep["nearCoverage"] := nearCov
	rep["nearOnField"] := (nearCov >= 0.08) ? 1 : 0
	rep["cellsW"] := cols, rep["cellsH"] := rows
	rep["colors"]["white"] := Round(nWhite / totalSamples, 3)
	rep["colors"]["red"] := Round(nRed / totalSamples, 3)
	rep["colors"]["blue"] := Round(nBlue / totalSamples, 3)

	; Coarse estimate of the visible flower area in tiles (4 studs per tile).
	if (matchCount > 0) {
		bboxWpx := (maxC - minC + 1) * cellW
		bboxHpx := (maxR - minR + 1) * cellH
		if IsObject(info) {
			fw := NxAI_FieldNum(info["w"], 30), fh := NxAI_FieldNum(info["h"], 24)
			visW := Round(bboxWpx / W * fw * 1.35)
			visH := Round(bboxHpx / H * fh * 1.6)
			visW := NxAI_FieldClamp(visW, 4, Round(fw * 1.6)), visH := NxAI_FieldClamp(visH, 4, Round(fh * 1.6))
		} else {
			visW := NxAI_FieldClamp(Round(bboxWpx / W * 40), 4, 70)
			visH := NxAI_FieldClamp(Round(bboxHpx / H * 26), 4, 50)
		}
		rep["visibleW"] := visW, rep["visibleH"] := visH
	}

	; Short note for the GUI / status log.
	if IsObject(info)
		head := "Field: " info["name"] " (" expected " flowers). "
	else if (fieldName != "")
		head := "Field: " fieldName " (not in the NxAI field model). "
	else
		head := "Field: unknown. "
	rep["note"] := head "On field: " (rep["onField"] ? "yes" : "no") ". Flower colour covers " Round(coverage * 100) "% of the view."
		. ((matchCount > 0) ? " Visible field ~" rep["visibleW"] " x " rep["visibleH"] " tiles." : "")
	return rep
}

; ---------------------------------------------------------------------------
; Fast sweep sensor (v1.7.0)
; The sweep watch looks at the screen a lot (every step or every second step), so it uses
; this small sensor instead of the full report scan above. It reads exactly the same regions:
;   near band:  cols 15-24, rows 10-16 of the 40 x 24 report grid (10 x 7 cells, 5 spread samples
;               per cell, a cell matches at 2 or more samples)  -> 350 samples
;   whole view: a coarse 20 x 12 grid over the HUD-safe area (5 samples per cell, 2+ matches)
;               -> 1200 samples
; That is 1550 pixel reads instead of 4800 (about 3x fewer), and no per-colour statistics.
; NxAI_ScanFieldBitmap stays the full report scan for the GUI, the tests and gather facts.
; Returns {near, cov, centerOnField, onField, patches} or "" on bad input.
;   near    = share of near-band cells that match the field colour (same scale as nearCoverage)
;   cov     = share of coarse whole-view cells that match (same scale as coverage, +/- 1 cell)
;   patches = 9 flower densities (0..1) of the coarse view split into 3 x 3 patches
;             (row-major: far/top row first, then middle, then near/bottom), used by the
;             sweep brain tokenizer (NxSw_Tokenize)
; ---------------------------------------------------------------------------

; Field colour mode for the sensor: 1 white, 2 red, 3 blue, 4 any flower colour.
; Cached per field name (the model file does not change while the macro runs).
nxF_Mode(fieldName) {
	static cache := Map()
	key := "k:" StrLower(Trim(fieldName))
	if cache.Has(key)
		return cache[key]
	mode := 4
	try {
		if (Trim(fieldName) != "") {
			info := NxAI_FieldInfo(fieldName)
			if IsObject(info) {
				col := StrLower(info["color"])
				if (col = "white")
					mode := 1
				else if (col = "red")
					mode := 2
				else if (col = "blue")
					mode := 3
			}
		}
	} catch {
		mode := 4
	}
	return cache[key] := mode
}

; Tests one sensor cell: centre sample plus 4 diagonal samples at distance d. Returns 1 when
; 2 or more of the 5 samples match the field colour (same rule and order as NxAI_ScanFieldBitmap).
nxF_CellMatch(scan0, stride, sx, sy, d, W, H, mode) {
	cnt := 0
	si := 0
	while (si < 5) {
		if (si = 0)
			px := sx, py := sy
		else if (si = 1)
			px := sx - d, py := sy - d
		else if (si = 2)
			px := sx + d, py := sy - d
		else if (si = 3)
			px := sx - d, py := sy + d
		else
			px := sx + d, py := sy + d
		if (px < 0)
			px := 0
		else if (px >= W)
			px := W - 1
		if (py < 0)
			py := 0
		else if (py >= H)
			py := H - 1
		p := scan0 + py * stride + px * 4
		bb := NumGet(p, "uchar"), gg := NumGet(p + 1, "uchar"), rr := NumGet(p + 2, "uchar")
		light := (rr + gg + bb) / 3
		most := rr
		if (gg > most)
			most := gg
		if (bb > most)
			most := bb
		least := rr
		if (gg < least)
			least := gg
		if (bb < least)
			least := bb
		if (least > 0.7 * most && most > Min(140, 1.1 * light)) {
			if (mode = 1 || mode = 4)
				cnt += 1
		} else if (light >= 60 && rr > 1.8 * gg && rr > 1.8 * bb && rr > 0.7 * light) {
			if (mode = 2 || mode = 4)
				cnt += 1
		} else if (light >= 60 && bb > 1.35 * gg && bb > 1.6 * rr && bb > 0.7 * light) {
			if (mode = 3 || mode = 4)
				cnt += 1
		}
		si += 1
	}
	return (cnt >= 2) ? 1 : 0
}

; Fast sensor on raw top-down 32-bit pixels (DIB buffer or locked bitmap). See the block comment above.
NxAI_SweepSenseMem(scan0, W, H, stride, fieldName := "") {
	if !IsInteger(scan0) || (scan0 = 0) || (W < 80) || (H < 80) || (stride < W * 4) || (stride > W * 8)
		return ""
	mode := nxF_Mode(fieldName)
	; ---- near band: same area as cols 15-24 / rows 10-16 of the report grid ----
	nx0 := W * 0.04 + 15 * (W * 0.92 / 40), nx1 := W * 0.04 + 25 * (W * 0.92 / 40)
	ny0 := H * 0.14 + 10 * (H * 0.74 / 24), ny1 := H * 0.14 + 17 * (H * 0.74 / 24)
	nCols := 10, nRows := 7
	cw := (nx1 - nx0) / nCols, ch := (ny1 - ny0) / nRows
	d := Max(2, Round(Min(cw, ch) / 6))
	nearMatch := 0
	ri := 0
	while (ri < nRows) {
		py := Round(ny0 + (ri + 0.5) * ch)
		ci := 0
		while (ci < nCols) {
			px := Round(nx0 + (ci + 0.5) * cw)
			nearMatch += nxF_CellMatch(scan0, stride, px, py, d, W, H, mode)
			ci += 1
		}
		ri += 1
	}
	; ---- whole view: coarse 20 x 12 grid over the HUD-safe area (every second report cell),
	; same 5 spread samples and 2+ matches rule as the report scan so the cov scale matches ----
	x0 := Round(W * 0.04), x1 := Round(W * 0.96), y0 := Round(H * 0.14), y1 := Round(H * 0.88)
	cCols := 20, cRows := 12
	xStep := (x1 - x0) / cCols, yStep := (y1 - y0) / cRows
	cd := Max(2, Round(Min(xStep, yStep) / 6))
	covMatch := 0
	pCount := [0, 0, 0, 0, 0, 0, 0, 0, 0]
	pCells := [0, 0, 0, 0, 0, 0, 0, 0, 0]
	ci2 := 0
	while (ci2 < cCols) {
		sx := Round(x0 + (ci2 + 0.5) * xStep)
		cg := (ci2 <= 6) ? 0 : (ci2 <= 13) ? 1 : 2
		rj := 0
		while (rj < cRows) {
			sy := Round(y0 + (rj + 0.5) * yStep)
			m := nxF_CellMatch(scan0, stride, sx, sy, cd, W, H, mode)
			covMatch += m
			rg := (rj <= 3) ? 0 : (rj <= 7) ? 1 : 2
			pi := rg * 3 + cg + 1
			pCount[pi] += m, pCells[pi] += 1
			rj += 1
		}
		ci2 += 1
	}
	patches := []
	pi := 1
	while (pi <= 9) {
		patches.Push(Round(pCount[pi] / pCells[pi], 3))
		pi += 1
	}
	near := Round(nearMatch / 70, 3)
	cov := Round(covMatch / 240, 3)
	return {near: near, cov: cov, centerOnField: (cov >= 0.20 ? 1 : 0), onField: (cov >= 0.10 ? 1 : 0), patches: patches}
}

; Fast sensor on a GDI+ bitmap (locks the pixels, calls NxAI_SweepSenseMem, unlocks).
NxAI_SweepSenseBitmap(pBitmap, fieldName := "") {
	W := 0, H := 0, stride := 0, scan0 := 0, bd := ""
	if !NxAI_LockBitmap(pBitmap, &W, &H, &stride, &scan0, &bd)
		return ""
	s := NxAI_SweepSenseMem(scan0, W, H, stride, fieldName)
	NxAI_UnlockBitmap(pBitmap, &bd)
	return s
}

; Multi-line text for the NxAI tab result box.
NxAI_FieldReportText(rep) {
	if !IsObject(rep) || !(rep is Map)
		return "No field scan yet."
	if (rep.Has("note") && rep["field"] = "" && rep["cellsW"] = 0)
		return rep["note"]
	fname := (rep["field"] != "") ? rep["field"] : "Unknown"
	extra := ""
	if IsObject(info := (rep["field"] != "") ? NxAI_FieldInfo(rep["field"]) : "")
		extra := " (" info["color"] " flowers)"
	colText := "white " Round(rep["colors"]["white"] * 100) "% / red " Round(rep["colors"]["red"] * 100) "% / blue " Round(rep["colors"]["blue"] * 100) "%"
	return "Field: " fname extra " - on field: " (rep["onField"] ? "yes" : "no")
		. "`nFlower colour covers " Round(rep["coverage"] * 100) "% of the view. Main colour: " rep["dominant"] " (" colText ")."
		. "`nVisible field: ~" rep["visibleW"] " x " rep["visibleH"] " tiles (estimated)."
		. ((rep.Has("nearCoverage") && rep.Has("nearOnField")) ? "`nArea around player: " Round(rep["nearCoverage"] * 100) "% flowers (on field: " (rep["nearOnField"] ? "yes" : "no") ")." : "")
}

; Plans the whole-field sweep for a field: returns a Map with pattern "NxAI-Sweep", size, reps, sweepLen, sweepStep, fieldW, fieldH, note. Returns "" for unknown fields.
NxAI_FieldPlan(fieldName) {
	info := NxAI_FieldInfo(fieldName)
	if !IsObject(info)
		return ""
	fw := NxAI_FieldNum(info["w"], 0), fh := NxAI_FieldNum(info["h"], 0)
	if (fw < 2 || fh < 2)
		return ""
	step := NxAI_FieldNum(NxAI_Model("sweep", "step", 4), 4)
	margin := NxAI_FieldNum(NxAI_Model("sweep", "margin", 2), 2)
	maxReps := NxAI_FieldNum(NxAI_Model("sweep", "maxReps", 9), 9)
	if (step < 2)
		step := 2
	if (margin < 0)
		margin := 0
	if (maxReps < 1)
		maxReps := 9
	; The sweep watch measures the real field edges at gather start. len is the planned stripe
	; length along the forward/back axis (also the open-loop fallback length when the watch is
	; off). The watch widens its calibration limit to the larger side by itself. Add 2 stripes
	; so a centre start can bounce at both side edges.
	len := Max(6, Round(fh - 2 * margin))
	stripes := Ceil(Max(fw, fh) / step) + 2
	reps := NxAI_FieldClamp(Ceil(stripes / 2), 1, maxReps)
	note := "NxAI sweep for " info["name"] " (field " fw " x " fh " tiles): up to " (2 * reps) " long-axis stripes, " step " tiles apart; the sweep watch measures the real field edges and turns back before each edge."
	return Map("field", info["name"], "pattern", "NxAI-Sweep", "size", "M", "reps", reps, "sweepLen", len, "sweepStep", step, "fieldW", fw, "fieldH", fh, "note", note)
}

; Short text for a field plan.
NxAI_FieldPlanText(plan) {
	if !IsObject(plan) || !(plan is Map)
		return "No field plan for this field."
	return "Pattern: " plan["pattern"] " (" plan["size"] ") - reps " plan["reps"] "`n" plan["note"]
}

; Private: limits v to the range lo..hi.
NxAI_FieldClamp(v, lo, hi) {
	return (v < lo) ? lo : ((v > hi) ? hi : v)
}

; Private: numeric value or default.
NxAI_FieldNum(v, def := 0) {
	if IsNumber(v)
		return v + 0
	return def
}
