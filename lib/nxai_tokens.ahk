/*
Nexa Macro - NxAI token vision (wild token finder, token memory and token scoring)

This file is part of Nexa Macro. Our source code will always be open and available.

Nexa Macro is free software: you can redistribute it and/or modify it under the terms of the GNU General Public License as published by the Free Software Foundation,
either version 3 of the License, or (at your option) any later version.

Nexa Macro is distributed in the hope that it will be useful, but WITHOUT ANY WARRANTY; without even the implied warranty of MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See the GNU General Public License for more details.

You should have received a copy of the GNU General Public License along with Nexa Macro (see LICENSE.md). If not, see <https://www.gnu.org/licenses/>.

Token colour rules for Honey Token and Treat are adapted from BSSMACRO (https://github.com/AndrewStrong615/BSSMACRO, GPL-3.0),
bssmacro/core/tokens.py (CoinTokenDetector). Hue is converted to 0-360 degrees, S and V to 0-100 percent.
Model values are read from lib/nxai_model.ini through NxAI_Model(); the defaults below are used when a key is missing.

Speed: the frame is scanned once, every 4th pixel in x and y (one sample per 4x4 px, weighted 16 so areas stay in
full-resolution pixels), using an integer RGB pre-filter before the HSV test. Every pixel that can match the honey,
treat or cyan colour ranges passes the filter (checked by random colour sampling), so no token is skipped.
All thresholds, area scale (modelArea * (H / refHeight)^2) and share/fill rules are unchanged.
If the view is mostly gold/drop coloured (for example a sunflower field), honey blobs would merge with the
background and always fail the area check; a sparse probe detects that and the frame is scanned for treats only.

v1.7.0: NxAI_TokenMaybeMem() is a cheap prescan on the reusable DIB screen buffer (every 8th pixel, same
pre-filter and colour rules, stops at the first token-coloured sample). The sweep watch runs it at most
every [sweep] tokenMinMs, and NxAI_TokenTick() at most every tokenTickMinMs; both call the full scan only
when the prescan finds token-coloured pixels, so looks at a plain field cost a few ms.
*/

; Reads a numeric model value, cached per key (the model file does not change while the macro runs).
nxaiT_ModelNum(section, key, default) {
	static cache := Map()
	ck := section "|" key
	if cache.Has(ck)
		return cache[ck]
	v := NxAI_Model(section, key, default)
	return cache[ck] := (IsNumber(v) ? v + 0 : default)
}

; All numeric model values used by the token finder, loaded once.
nxaiT_Model() {
	static m := ""
	if IsObject(m)
		return m
	o := {}
	o.goldHMin := nxaiT_ModelNum("token_honey", "goldHMin", 44), o.goldHMax := nxaiT_ModelNum("token_honey", "goldHMax", 64)
	o.goldSMin := nxaiT_ModelNum("token_honey", "goldSMin", 65), o.goldVMin := nxaiT_ModelNum("token_honey", "goldVMin", 59)
	o.dropHMin := nxaiT_ModelNum("token_honey", "dropHMin", 28), o.dropHMax := nxaiT_ModelNum("token_honey", "dropHMax", 44)
	o.dropSMin := nxaiT_ModelNum("token_honey", "dropSMin", 59), o.dropVMin := nxaiT_ModelNum("token_honey", "dropVMin", 31), o.dropVMax := nxaiT_ModelNum("token_honey", "dropVMax", 80)
	o.dropShareMin := nxaiT_ModelNum("token_honey", "dropShareMin", 0.08), o.dropShareMax := nxaiT_ModelNum("token_honey", "dropShareMax", 0.55)
	o.goldShareMin := nxaiT_ModelNum("token_honey", "goldShareMin", 0.35), o.fillMinH := nxaiT_ModelNum("token_honey", "fillMin", 0.45)
	o.areaMinH := nxaiT_ModelNum("token_honey", "areaMin", 500), o.areaMaxH := nxaiT_ModelNum("token_honey", "areaMax", 20000)
	o.refH := nxaiT_ModelNum("token_honey", "refHeight", 1529)
	o.prioHoney := nxaiT_ModelNum("token_honey", "priority", 80), o.dispHoney := NxAI_Model("token_honey", "display", "Honey Token")
	o.bisHMin := nxaiT_ModelNum("token_treat", "biscuitHMin", 32), o.bisHMax := nxaiT_ModelNum("token_treat", "biscuitHMax", 56)
	o.bisSMin := nxaiT_ModelNum("token_treat", "biscuitSMin", 65), o.bisVMin := nxaiT_ModelNum("token_treat", "biscuitVMin", 31), o.bisVMax := nxaiT_ModelNum("token_treat", "biscuitVMax", 71)
	o.cyHMin := nxaiT_ModelNum("token_treat", "cyanHMin", 168), o.cyHMax := nxaiT_ModelNum("token_treat", "cyanHMax", 200)
	o.cySMin := nxaiT_ModelNum("token_treat", "cyanSMin", 39), o.cySMax := nxaiT_ModelNum("token_treat", "cyanSMax", 71), o.cyVMin := nxaiT_ModelNum("token_treat", "cyanVMin", 59)
	o.cyFracMin := nxaiT_ModelNum("token_treat", "cyanFracMin", 0.15), o.fillMinT := nxaiT_ModelNum("token_treat", "fillMin", 0.4)
	o.areaMinT := nxaiT_ModelNum("token_treat", "areaMin", 400), o.areaMaxT := nxaiT_ModelNum("token_treat", "areaMax", 20000)
	o.prioTreat := nxaiT_ModelNum("token_treat", "priority", 60), o.dispTreat := NxAI_Model("token_treat", "display", "Treat")
	o.playerYFrac := nxaiT_ModelNum("scoring", "playerYFrac", 0.56)
	return m := o
}

; Token memory: key -> {hits, misses, first, last}. Shared by NxAI_BestToken and NxAI_TokenMemoryReset.
nxaiT_Mem() {
	static mem := Map()
	return mem
}

; Clears the token memory (used by tests and when the field changes).
NxAI_TokenMemoryReset() {
	nxaiT_Mem().Clear()
}

; Dud memory: screen spots where a token run failed (token too far or blocked).
; Entries expire after scoring.dudSeconds (default 45 s). Shared by the collector and BestToken.
nxaiT_Duds() {
	static duds := []
	return duds
}

NxAI_TokenDudReset() {
	duds := nxaiT_Duds()
	duds.Length := 0
}

NxAI_TokenDudAdd(tok) {
	if !IsObject(tok) || !tok.HasProp("x") || !tok.HasProp("y")
		return
	nxaiT_Duds().Push({x: tok.x, y: tok.y, until: A_TickCount + 1000 * nxaiT_ModelNum("scoring", "dudSeconds", 45)})
}

nxaiT_IsDud(tok, H) {
	now := A_TickCount
	duds := nxaiT_Duds()
	r := Max(24, H * nxaiT_ModelNum("scoring", "nearPxFrac", 0.05))
	i := duds.Length
	while (i >= 1) {
		d := duds[i]
		if (d.until <= now) {
			duds.RemoveAt(i)
		} else if (Abs(d.x - tok.x) <= r && Abs(d.y - tok.y) <= r) {
			return 1
		}
		i -= 1
	}
	return 0
}

; Adds one flagged sample pixel (weight 16 = 4x4 full-resolution pixels for step-4 sampling) to a grid cell.
; Grid cell layout (24 bytes at ptr + idx*24): a (0), b (4), x1 (8), y1 (12), x2 (16), y2 (20).
; isB = 1 adds to sub-mask b, else to sub-mask a. Returns 1 when the cell is new, else 0.
nxaiT_AddPtr(ptr, idx, isB, x, y) {
	p := ptr + idx * 24
	a := NumGet(p, 0, "int"), b := NumGet(p, 4, "int")
	if (a = 0 && b = 0) {
		if isB
			NumPut("int", 0, p, 0), NumPut("int", 16, p, 4)
		else
			NumPut("int", 16, p, 0), NumPut("int", 0, p, 4)
		NumPut("int", x, p, 8), NumPut("int", y, p, 12)
		NumPut("int", x, p, 16), NumPut("int", y, p, 20)
		return 1
	}
	if isB
		NumPut("int", b + 16, p, 4)
	else
		NumPut("int", a + 16, p, 0)
	if (x < NumGet(p, 8, "int"))
		NumPut("int", x, p, 8)
	if (y < NumGet(p, 12, "int"))
		NumPut("int", y, p, 12)
	if (x > NumGet(p, 16, "int"))
		NumPut("int", x, p, 16)
	if (y > NumGet(p, 20, "int"))
		NumPut("int", y, p, 20)
	return 0
}

; Returns the angle of (dx, dy) in radians, 0..2*pi (AHK v2 has no Atan2).
nxaiT_Atan2(dy, dx) {
	static PI := 3.141592653589793
	if (dx > 0) {
		a := ATan(dy / dx)
		return (a < 0) ? a + 2 * PI : a
	}
	if (dx < 0)
		return ATan(dy / dx) + PI
	return (dy >= 0) ? PI / 2 : 3 * PI / 2
}

; Mean occupancy (0..1) of the 4 bbox corner cells of a blob in a grid (a+b weight, 16 per sample).
; A round coin leaves its bbox corners almost empty; a square block fills them.
nxaiT_CornerFill(ptr, nX, nY, cellPx, x1, y1, x2, y2) {
	if (ptr = 0 || cellPx <= 0)
		return 0.0
	cxs := [x1 // cellPx, x2 // cellPx, x1 // cellPx, x2 // cellPx]
	cys := [y1 // cellPx, y1 // cellPx, y2 // cellPx, y2 // cellPx]
	sum := 0.0
	Loop 4 {
		cx := cxs[A_Index], cy := cys[A_Index]
		if (cx < 0)
			cx := 0
		if (cy < 0)
			cy := 0
		if (cx >= nX)
			cx := nX - 1
		if (cy >= nY)
			cy := nY - 1
		idx := cy * nX + cx
		w := NumGet(ptr + idx * 24, 0, "int") + NumGet(ptr + idx * 24 + 4, 0, "int")
		sum += Min(1.0, w / 16.0)
	}
	return sum / 4.0
}

; Merges connected grid cells (8 neighbours) into blobs.
; Array of {a, b, x1, y1, x2, y2, ax, ay, bx, by, bx1, by1, bx2, by2}:
;   a/b = pixel weight of mask a / b; x1..y2 = pixel bbox of the whole blob;
;   ax/ay = weighted centroid of mask a, bx/by = weighted centroid of mask b (cell centres);
;   bx1..by2 = pixel bbox of mask b only (2147483647 / -1 when there is no b pixel).
; list holds the cell indices that contain data; ptr is the grid Buffer pointer.
; cellPx = grid cell size in pixels (cell centre = cell index * cellPx + cellPx / 2).
nxaiT_GridBlobs(list, ptr, nX, nY, cellPx := 0) {
	if !list.Length
		return []
	vis := Buffer(nX * nY, 0)
	blobs := []
	for idx in list {
		if NumGet(vis, idx, "uchar")
			continue
		NumPut("uchar", 1, vis, idx)
		stack := [idx]
		ta := 0, tb := 0, tx1 := 2147483647, ty1 := 2147483647, tx2 := -1, ty2 := -1
		tbx1 := 2147483647, tby1 := 2147483647, tbx2 := -1, tby2 := -1
		asx := 0.0, asy := 0.0, bsx := 0.0, bsy := 0.0
		while (stack.Length > 0) {
			ci := stack.Pop()
			co := ptr + ci * 24
			ca := NumGet(co, 0, "int"), cb := NumGet(co, 4, "int")
			ta += ca, tb += cb
			if (cb > 0) {
				v := NumGet(co, 8, "int")
				if (v < tbx1)
					tbx1 := v
				v := NumGet(co, 12, "int")
				if (v < tby1)
					tby1 := v
				v := NumGet(co, 16, "int")
				if (v > tbx2)
					tbx2 := v
				v := NumGet(co, 20, "int")
				if (v > tby2)
					tby2 := v
			}
			v := NumGet(co, 8, "int")
			if (v < tx1)
				tx1 := v
			v := NumGet(co, 12, "int")
			if (v < ty1)
				ty1 := v
			v := NumGet(co, 16, "int")
			if (v > tx2)
				tx2 := v
			v := NumGet(co, 20, "int")
			if (v > ty2)
				ty2 := v
			ccy := ci // nX
			ccx := ci - ccy * nX
			pcx := (cellPx > 0) ? (ccx * cellPx + cellPx / 2) : ccx
			pcy := (cellPx > 0) ? (ccy * cellPx + cellPx / 2) : ccy
			if (ca > 0)
				asx += ca * pcx, asy += ca * pcy
			if (cb > 0)
				bsx += cb * pcx, bsy += cb * pcy
			dy := -1
			while (dy <= 1) {
				ry := ccy + dy
				if (ry >= 0 && ry < nY) {
					dx := -1
					while (dx <= 1) {
						rx := ccx + dx
						if (rx >= 0 && rx < nX && !(dx = 0 && dy = 0)) {
							ni := ry * nX + rx
							if !NumGet(vis, ni, "uchar") {
								no := ptr + ni * 24
								if (NumGet(no, 0, "int") > 0 || NumGet(no, 4, "int") > 0) {
									NumPut("uchar", 1, vis, ni)
									stack.Push(ni)
								}
							}
						}
						dx += 1
					}
				}
				dy += 1
			}
		}
		blobs.Push({a: ta, b: tb, x1: tx1, y1: ty1, x2: tx2, y2: ty2
			, ax: (ta > 0) ? (asx / ta) : 0.0, ay: (ta > 0) ? (asy / ta) : 0.0
			, bx: (tb > 0) ? (bsx / tb) : 0.0, by: (tb > 0) ? (bsy / tb) : 0.0
			, bx1: tbx1, by1: tby1, bx2: tbx2, by2: tby2})
	}
	return blobs
}

; Inserts a token into an Array so that the Array stays sorted by .score, highest first.
nxaiT_InsertSorted(arr, tok) {
	i := arr.Length
	arr.Push(tok)
	while (i >= 1 && arr[i].score < tok.score) {
		arr[i + 1] := arr[i]
		i -= 1
	}
	arr[i + 1] := tok
}

; Scores one token for a player at (centerX, centerY) on a screen of height screenH.
; score = confidence * 100 * (priority/100) * kindWeight / (1 + distance in cells)
; where 1 cell = screenH * cellPxFrac pixels. Farther and weaker tokens rank lower.
NxAI_ScoreToken(tok, centerX, centerY, screenH) {
	cellPxFrac := nxaiT_ModelNum("scoring", "cellPxFrac", 0.05)
	kw := (tok.type = "honey") ? nxaiT_ModelNum("scoring", "kindWeightHoney", 1.0) : nxaiT_ModelNum("scoring", "kindWeightTreat", 1.0)
	dx := tok.x - centerX, dy := tok.y - centerY
	distPx := Sqrt(dx * dx + dy * dy)
	distCells := distPx / (screenH * cellPxFrac)
	tok.kindWeight := kw
	tok.distPx := distPx
	tok.distCells := distCells
	tok.score := tok.conf * 100 * (tok.prio / 100) * kw / (1 + distCells)
	return tok.score
}

; Finds wild tokens (Honey Token, Treat) in a GDI+ bitmap.
; Returns an Array of token Maps sorted by score, highest first. Coordinates are bitmap pixels (client-relative for client captures).
; Token Map fields: type ("honey"/"treat"), display, x, y (centre), w, h, area, conf (0..1), fill, prio, kindWeight,
;                   goldShare / dropShare (honey), cyanFrac (treat), areaNorm, distPx, distCells, score.
; v2 learned-brain features: honey -> dropOff, dropFill, cornerFill; treat -> rimCover, rimMin, cyanOff, rimDist.
; collectRaw (optional Array): every rule-passing candidate is also pushed as {type, feat, ruleConf, lp}
; before the learned-brain threshold, for the background trainer. scanAllKinds=1 scans both kinds even
; when the Auto-collect checkboxes are off (used by the background trainer).
NxAI_FindTokens(pBitmap, collectRaw := 0, scanAllKinds := 0) {
	if !pBitmap || !IsInteger(pBitmap)
		return []
	W := 0, H := 0, Stride := 0, Scan0 := 0, BitmapData := ""
	rc := NxAI_LockBitmap(pBitmap, &W, &H, &Stride, &Scan0, &BitmapData)
	if (rc = 0 || !IsInteger(Scan0) || (Scan0 = 0))
		return []
	res := nxaiT_FindTokensMem(Scan0, W, H, Stride, collectRaw, scanAllKinds)
	NxAI_UnlockBitmap(pBitmap, &BitmapData)
	return res
}

; Same token finder on raw top-down 32-bit pixels (reusable DIB screen buffer or locked bitmap). v1.7.0
; Lets the sweep watch and NxAI_TokenTick scan the DIB buffer directly: no 8 MB bitmap copy per look.
nxaiT_FindTokensMem(Scan0, W, H, Stride, collectRaw := 0, scanAllKinds := 0) {
	if !IsInteger(Scan0) || (Scan0 = 0) || (W < 80) || (H < 80) || (Stride < W * 4)
		return []

	m := nxaiT_Model()
	goldHMin := m.goldHMin, goldHMax := m.goldHMax, goldSMin := m.goldSMin, goldVMin := m.goldVMin
	dropHMin := m.dropHMin, dropHMax := m.dropHMax, dropSMin := m.dropSMin, dropVMin := m.dropVMin, dropVMax := m.dropVMax
	dropShareMin := m.dropShareMin, dropShareMax := m.dropShareMax, goldShareMin := m.goldShareMin, fillMinH := m.fillMinH
	areaMinH := m.areaMinH, areaMaxH := m.areaMaxH, refH := m.refH, prioHoney := m.prioHoney, dispHoney := m.dispHoney
	bisHMin := m.bisHMin, bisHMax := m.bisHMax, bisSMin := m.bisSMin, bisVMin := m.bisVMin, bisVMax := m.bisVMax
	cyHMin := m.cyHMin, cyHMax := m.cyHMax, cySMin := m.cySMin, cySMax := m.cySMax, cyVMin := m.cyVMin
	cyFracMin := m.cyFracMin, fillMinT := m.fillMinT, areaMinT := m.areaMinT, areaMaxT := m.areaMaxT
	prioTreat := m.prioTreat, dispTreat := m.dispTreat

	; --- Read config toggles ---
	kindHoney := (NxAI_Get("KindHoney", "1") != 0)
	kindTreat := (NxAI_Get("KindTreat", "1") != 0)
	if scanAllKinds
		kindHoney := 1, kindTreat := 1
	if (!kindHoney && !kindTreat)
		return []
	collectRawOn := IsObject(collectRaw)

	; Full-resolution area scale: BSSMACRO areas are in a frame resized by captureScale and normalised to refHeight.
	; Full-res pixel area = modelArea * (captureScale*H/refHeight)^2 / captureScale^2 = modelArea * (H/refHeight)^2.
	areaK := (H / refH) ** 2
	aMinH := areaMinH * areaK, aMaxH := areaMaxH * areaK, aMinT := areaMinT * areaK, aMaxT := areaMaxT * areaK

	cellPx := Max(6, Round(H / 135))
	xStart := Round(W * 0.03), xEnd := Round(W * 0.97)
	yStart := Round(H * 0.12), yEnd := Round(H * 0.90)
	; ---------- Flood probe: when much of the view is gold/drop coloured (for example a sunflower field),
	; honey blobs would merge with the background into one giant blob that is always rejected. Detect that
	; with a sparse probe and then scan for treats only, with a tighter pre-filter. ----------
	floodHoney := 0
	if (kindHoney) {
		pCols := (xEnd - xStart) // 20 + 1
		pRows := (yEnd - yStart) // 20 + 1
		pWarm := 0, pTot := pCols * pRows
		py := yStart
		pRow := 0
		while (pRow < pRows) {
			pptr := Scan0 + py * Stride + xStart * 4
			pCol := 0
			while (pCol < pCols) {
				p := NumGet(pptr, "uint")
				rr := (p >> 16) & 0xFF, gg := (p >> 8) & 0xFF, bb := p & 0xFF
				if (rr >= 78 && gg * 100 >= rr * 43 && gg * 100 <= rr * 110 + 200 && bb * 100 <= rr * 45) {
					mx := (rr >= gg) ? ((rr >= bb) ? rr : bb) : ((gg >= bb) ? gg : bb)
					mn := (rr <= gg) ? ((rr <= bb) ? rr : bb) : ((gg <= bb) ? gg : bb)
					if (mx > 0 && mx > mn) {
						d := mx - mn
						s := d * 100.0 / mx
						v := mx * 100.0 / 255
						if (mx = rr)
							hh := 60.0 * Mod((gg - bb) / d, 6)
						else if (mx = gg)
							hh := 60.0 * ((bb - rr) / d + 2)
						else
							hh := 60.0 * ((rr - gg) / d + 4)
						if (hh < 0)
							hh += 360
						if ((hh >= goldHMin && hh <= goldHMax && s >= goldSMin && v >= goldVMin)
							|| (hh >= dropHMin && hh < dropHMax && s >= dropSMin && v >= dropVMin && v <= dropVMax))
							pWarm += 1
					}
				}
				pptr += 80
				pCol += 1
			}
			py += 20
			pRow += 1
		}
		if (pWarm * 100 >= pTot * 25)
			floodHoney := 1
	}
	if floodHoney
		kindHoney := 0

	nCols := (xEnd - xStart) // 4 + 1
	nRows := (yEnd - yStart) // 4 + 1
	nX := (W // cellPx) + 1
	nY := (H // cellPx) + 1
	nCells := nX * nY
	hGrid := kindHoney ? Buffer(nCells * 24, 0) : 0
	tGrid := kindTreat ? Buffer(nCells * 24, 0) : 0
	cGrid := kindTreat ? Buffer(nCells * 24, 0) : 0
	hPtr := kindHoney ? hGrid.Ptr : 0
	tPtr := kindTreat ? tGrid.Ptr : 0
	cPtr := kindTreat ? cGrid.Ptr : 0
	hList := [], tList := [], cList := []

	; Narrow the warm pre-filter when honey is skipped (treats need only biscuit colours).
	rMax := 255, gMinPct := 43, gHiPct := 110, gHiAdd := 200, bMaxPct := 45
	if floodHoney
		rMax := 184, gMinPct := 52, gHiPct := 100, bMaxPct := 37
	; ---------- Single pass: every 4th pixel in x and y (weight 16 per sample) ----------
	; RGB pre-filter (a superset of gold, drop, biscuit and cyan pixels; integer math, no HSV yet):
	;   warm (gold, drop, biscuit):  r >= 78, g between 0.43 r and 1.10 r + 2, b <= 0.45 r
	;   warm, treat only (flood mode):  r <= 184, g between 0.52 r and r + 2, b <= 0.37 r
	;   cyan:  g >= 150, b >= 0.75 g, r <= 0.67 g   (or the same with g and b swapped)
	ys := yStart
	row := 0
	while (row < nRows) {
		ptr := Scan0 + ys * Stride + xStart * 4
		cellRow := (ys // cellPx) * nX
		Loop nCols {
			p := NumGet(ptr, "uint")
			rr := (p >> 16) & 0xFF, gg := (p >> 8) & 0xFF, bb := p & 0xFF
			if ((rr >= 78 && rr <= rMax && gg * 100 >= rr * gMinPct && gg * 100 <= rr * gHiPct + gHiAdd && bb * 100 <= rr * bMaxPct)
				|| (gg >= 150 && bb * 100 >= gg * 75 && rr * 100 <= gg * 67)
				|| (bb >= 150 && gg * 100 >= bb * 59 && rr * 100 <= bb * 67)) {
				mx := (rr >= gg) ? ((rr >= bb) ? rr : bb) : ((gg >= bb) ? gg : bb)
				mn := (rr <= gg) ? ((rr <= bb) ? rr : bb) : ((gg <= bb) ? gg : bb)
				if (mx > 0 && mx > mn) {
					d := mx - mn
					s := d * 100.0 / mx
					v := mx * 100.0 / 255
					if (mx = rr)
						hh := 60.0 * Mod((gg - bb) / d, 6)
					else if (mx = gg)
						hh := 60.0 * ((bb - rr) / d + 2)
					else
						hh := 60.0 * ((rr - gg) / d + 4)
					if (hh < 0)
						hh += 360

					isGold := (hh >= goldHMin && hh <= goldHMax && s >= goldSMin && v >= goldVMin)
					isDrop := (hh >= dropHMin && hh < dropHMax && s >= dropSMin && v >= dropVMin && v <= dropVMax)
					isBis := (hh >= bisHMin && hh <= bisHMax && s >= bisSMin && v >= bisVMin && v <= bisVMax)
					isCyan := (hh >= cyHMin && hh <= cyHMax && s >= cySMin && s <= cySMax && v >= cyVMin)

					if (isGold || isDrop || isBis || isCyan) {
						xs := xStart + (A_Index - 1) * 4
						cidx := cellRow + (xs // cellPx)
						if (kindHoney && (isGold || isDrop)) {
							if nxaiT_AddPtr(hPtr, cidx, (isGold && !isDrop) ? 0 : 1, xs, ys)
								hList.Push(cidx)
						}
						if (kindTreat) {
							if isBis {
								if nxaiT_AddPtr(tPtr, cidx, 0, xs, ys)
									tList.Push(cidx)
							}
							if isCyan {
								if nxaiT_AddPtr(cPtr, cidx, 0, xs, ys)
									cList.Push(cidx)
							}
						}
					}
				}
			}
			ptr += 16
		}
		ys += 4
		row += 1
	}

	tokens := []

	; --- Honey tokens: blob on gold + drop pixels ---
	if (kindHoney) {
		for blob in nxaiT_GridBlobs(hList, hPtr, nX, nY, cellPx) {
			fullArea := blob.a + blob.b
			bw := blob.x2 - blob.x1 + 2, bh := blob.y2 - blob.y1 + 2
			if (fullArea < aMinH || fullArea > aMaxH || bw <= 0 || bh <= 0)
				continue
			ratio := bw / bh
			if (ratio < 0.25 || ratio > 4)
				continue
			shareGold := blob.a / fullArea, shareDrop := blob.b / fullArea
			if (shareDrop < dropShareMin || shareDrop > dropShareMax || shareGold < goldShareMin)
				continue
			fill := fullArea / (bw * bh)
			if (fill < fillMinH)
				continue
			; Confidence: stronger with more gold coverage and a fuller blob shape (0.3..1.0).
			conf := Min(1.0, 0.3 + 0.4 * shareGold + 0.3 * Min(1.0, fill / (fillMinH * 1.6)))
			; v2 learned-brain features from the same grid (no extra pixel pass).
			bcx := (blob.x1 + blob.x2 + 1) / 2, bcy := (blob.y1 + blob.y2 + 1) / 2
			maxDim := Max(1, Max(bw, bh))
			dropOff := 0.0, dropFill := 0.0
			if (blob.b > 0) {
				; dropOff: how far the drop centroid sits from the coin centre (round coin: drop is near the middle)
				dropOff := Min(2.0, Sqrt((blob.bx - bcx) ** 2 + (blob.by - bcy) ** 2) / maxDim)
				; dropFill: how solid the drop blob is inside its own bbox
				if (blob.bx2 >= blob.bx1 && blob.by2 >= blob.by1) {
					dropW := blob.bx2 - blob.bx1 + 2, dropH := blob.by2 - blob.by1 + 2
					dropFill := Min(1.0, blob.b / (dropW * dropH))
				}
			}
			cornerFill := nxaiT_CornerFill(hPtr, nX, nY, cellPx, blob.x1, blob.y1, blob.x2, blob.y2)
			tk := {type: "honey", display: dispHoney, x: Round((blob.x1 + blob.x2) / 2), y: Round((blob.y1 + blob.y2) / 2)
				, w: bw, h: bh, area: fullArea, conf: Round(conf, 3), fill: Round(fill, 3), prio: prioHoney
				, goldShare: Round(shareGold, 3), dropShare: Round(shareDrop, 3), cyanFrac: 0
				, areaNorm: Round(fullArea / areaK / 1000, 3)
				, dropOff: Round(dropOff, 3), dropFill: Round(dropFill, 3), cornerFill: Round(cornerFill, 3)}
			; NxAI learned brain (lib\nxai_learned.ini): confirm or reject this candidate
			lp := -1
			try lp := NxAI_TokenLearnProb(tk)
			if collectRawOn
				collectRaw.Push({type: "honey", feat: NxAI_LearnFeatures("honey", tk), ruleConf: conf, lp: lp})
			if (lp >= 0) {
				tk.learnProb := Round(lp, 3)
				if (lp < NxAI_TokenLearnMin(tk))
					continue
				tk.conf := Round(Min(1.0, 0.45 * conf + 0.55 * lp), 3)
			}
			tokens.Push(tk)
		}
	}

	; --- Treats: biscuit blob with a cyan rim around it ---
	if (kindTreat) {
		for blob in nxaiT_GridBlobs(tList, tPtr, nX, nY, cellPx) {
			fullArea := blob.a
			bw := blob.x2 - blob.x1 + 2, bh := blob.y2 - blob.y1 + 2
			if (fullArea < aMinT || fullArea > aMaxT || bw <= 0 || bh <= 0)
				continue
			ratio := bw / bh
			if (ratio < 0.25 || ratio > 4)
				continue
			fill := fullArea / (bw * bh)
			if (fill < fillMinT)
				continue
			pad := Max(3, Round(0.25 * Max(bw, bh)))
			ex1 := blob.x1 - pad, ex2 := blob.x2 + pad, ey1 := blob.y1 - pad, ey2 := blob.y2 + pad
			cyanPx := 0
			bcx := (blob.x1 + blob.x2 + 1) / 2, bcy := (blob.y1 + blob.y2 + 1) / 2
			maxDim := Max(1, Max(bw, bh))
			PI := 3.141592653589793
			; v2 rim features: cyan centroid, 8 angular sectors and radial distance around the biscuit.
			secW := [0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0]
			cyWx := 0.0, cyWy := 0.0, cyRad := 0.0
			for ci in cList {
				ccy := ci // nX, ccx := ci - ccy * nX
				px := ccx * cellPx + cellPx / 2
				if (px < ex1 || px > ex2)
					continue
				py := ccy * cellPx + cellPx / 2
				if (py >= ey1 && py <= ey2) {
					w := NumGet(cPtr + ci * 24, 0, "int")
					if (w > 0) {
						cyanPx += w
						cyWx += w * px, cyWy += w * py
						dx := px - bcx, dy := py - bcy
						cyRad += w * Sqrt(dx * dx + dy * dy)
						sec := Floor(nxaiT_Atan2(dy, dx) / (PI / 4))
						if (sec > 7)
							sec := 7
						if (sec < 0)
							sec := 0
						secW[sec + 1] += w
					}
				}
			}
			cyanFrac := cyanPx / fullArea
			if (cyanFrac < cyFracMin)
				continue
			rimCover := 0.0, rimMin := 0.0, cyanOff := 0.0, rimDist := 0.0
			if (cyanPx > 0) {
				cwx := cyWx / cyanPx, cwy := cyWy / cyanPx
				; cyanOff: cyan centroid offset from the biscuit centre (a real rim is centred)
				cyanOff := Min(2.0, Sqrt((cwx - bcx) ** 2 + (cwy - bcy) ** 2) / maxDim)
				; rimDist: mean cyan radius in half-max-dim units (a close ring is about 1.0-1.5)
				rimDist := Min(3.0, (cyRad / cyanPx) / Max(1, 0.5 * maxDim))
				secFloor := Max(1, 0.03 * cyanPx)
				rimMin := 1.0
				coverN := 0
				for sw in secW {
					if (sw >= secFloor)
						coverN += 1
					if (sw / cyanPx < rimMin)
						rimMin := sw / cyanPx
				}
				; rimCover: share of the 8 directions around the biscuit that have cyan (full ring = 1)
				rimCover := coverN / 8.0
			}
			tx := Round((blob.x1 + blob.x2) / 2), ty := Round((blob.y1 + blob.y2) / 2)
			; Skip a treat blob that sits on top of a honey token that was already found.
			nearHoney := false
			for htok in tokens {
				if (htok.type = "honey" && Abs(htok.x - tx) <= Max(8, 0.4 * bw) && Abs(htok.y - ty) <= Max(8, 0.4 * bh)) {
					nearHoney := true
					break
				}
			}
			if nearHoney
				continue
			; Confidence: stronger with a clearly visible cyan rim (0.3..1.0).
			conf := Min(1.0, 0.3 + 2.0 * cyanFrac)
			tk := {type: "treat", display: dispTreat, x: tx, y: ty, w: bw, h: bh, area: fullArea
				, conf: Round(conf, 3), fill: Round(fill, 3), prio: prioTreat, goldShare: 0, dropShare: 0, cyanFrac: Round(cyanFrac, 3)
				, areaNorm: Round(fullArea / areaK / 1000, 3)
				, rimCover: Round(rimCover, 3), rimMin: Round(rimMin, 3), cyanOff: Round(cyanOff, 3), rimDist: Round(rimDist, 3)}
			; NxAI learned brain (lib\nxai_learned.ini): confirm or reject this candidate
			lp := -1
			try lp := NxAI_TokenLearnProb(tk)
			if collectRawOn
				collectRaw.Push({type: "treat", feat: NxAI_LearnFeatures("treat", tk), ruleConf: conf, lp: lp})
			if (lp >= 0) {
				tk.learnProb := Round(lp, 3)
				if (lp < NxAI_TokenLearnMin(tk))
					continue
				tk.conf := Round(Min(1.0, 0.45 * conf + 0.55 * lp), 3)
			}
			tokens.Push(tk)
		}
	}

	; --- Score from the player position and sort (best first) ---
	centerX := W / 2, centerY := H * m.playerYFrac
	sorted := []
	for tok in tokens {
		NxAI_ScoreToken(tok, centerX, centerY, H)
		nxaiT_InsertSorted(sorted, tok)
	}
	return sorted
}

; Returns the best token for the current frame, with token memory applied, or "".
; Memory keeps how often a token was seen and its age; repeated sightings rank a little higher, old ones a little lower.

; Prescan lookup table (built once, 4 KB): 12-bit RGB buckets (4 bits per channel). A bucket is
; marked 1 when any colour in it can pass the NxAI_FindTokens RGB pre-filter: warm (gold, drop,
; biscuit: r >= 78, g between 0.43 r and 1.10 r + 2, b <= 0.45 r) or cyan rim (g >= 150,
; b >= 0.75 g, r <= 0.67 g, or g and b swapped). The table is a superset; the exact HSV rules
; are checked on every hit, so no token pixel is skipped.
nxT_Table() {
	static t := ""
	if IsObject(t)
		return t
	tbl := Buffer(4096, 0)
	ri := 0
	while (ri < 16) {
		rLo := ri * 16, rHi := rLo + 15
		gi := 0
		while (gi < 16) {
			gLo := gi * 16, gHi := gLo + 15
			bi := 0
			while (bi < 16) {
				bLo := bi * 16, bHi := bLo + 15
				warm := (rHi >= 78) && (bLo * 100 <= rHi * 45) && (gHi * 100 >= rLo * 43) && (gLo * 100 <= rHi * 110 + 200)
				cyan := (gHi >= 150 && bHi * 100 >= gLo * 75 && rLo * 100 <= gHi * 67)
					|| (bHi >= 150 && gHi * 100 >= bLo * 59 && rLo * 100 <= bHi * 67)
				if (warm || cyan)
					NumPut("uchar", 1, tbl, (ri << 8) | (gi << 4) | bi)
				bi += 1
			}
			gi += 1
		}
		ri += 1
	}
	return t := tbl
}

; Cheap token prescan on raw top-down 32-bit pixels (DIB buffer or locked bitmap). v1.7.0
; Samples every 8th pixel inside the token scan area (a grid that cannot miss a coin wider than
; 12 px) and drops 4095 of every 4096 colours with one byte-table lookup (no multiplication).
; On a hit the exact HSV rules of NxAI_FindTokens are checked. Returns 1 on the first real
; token-coloured sample (gold, drop, biscuit or cyan), else 0. A plain field frame returns 0, so
; the watch skips the full token scan (~100-150 ms). A warm field (for example sunflower) or a
; golden bee can return 1; then the full scan decides.
NxAI_TokenMaybeMem(scan0, W, H, stride) {
	if !IsInteger(scan0) || (scan0 = 0) || (W < 80) || (H < 80) || (stride < W * 4) || (stride > W * 8)
		return 0
	m := nxaiT_Model()
	tbl := nxT_Table()
	step := 8
	xStart := Round(W * 0.03), xEnd := Round(W * 0.97)
	yStart := Round(H * 0.12), yEnd := Round(H * 0.90)
	row := yStart
	while (row < yEnd) {
		ptr := scan0 + row * stride + xStart * 4
		col := xStart
		while (col < xEnd) {
			p := NumGet(ptr, "uint")
			if NumGet(tbl, ((p >> 12) & 0xF00) | ((p >> 8) & 0xF0) | ((p >> 4) & 0xF), "uchar") {
				rr := (p >> 16) & 0xFF, gg := (p >> 8) & 0xFF, bb := p & 0xFF
				mx := (rr >= gg) ? ((rr >= bb) ? rr : bb) : ((gg >= bb) ? gg : bb)
				mn := (rr <= gg) ? ((rr <= bb) ? rr : bb) : ((gg <= bb) ? gg : bb)
				if (mx > 0 && mx > mn) {
					d := mx - mn
					s := d * 100.0 / mx
					v := mx * 100.0 / 255
					if (mx = rr)
						hh := 60.0 * Mod((gg - bb) / d, 6)
					else if (mx = gg)
						hh := 60.0 * ((bb - rr) / d + 2)
					else
						hh := 60.0 * ((rr - gg) / d + 4)
					if (hh < 0)
						hh += 360
					if ((hh >= m.goldHMin && hh <= m.goldHMax && s >= m.goldSMin && v >= m.goldVMin)
						|| (hh >= m.dropHMin && hh < m.dropHMax && s >= m.dropSMin && v >= m.dropVMin && v <= m.dropVMax)
						|| (hh >= m.bisHMin && hh <= m.bisHMax && s >= m.bisSMin && v >= m.bisVMin && v <= m.bisVMax)
						|| (hh >= m.cyHMin && hh <= m.cyHMax && s >= m.cySMin && s <= m.cySMax && v >= m.cyVMin))
						return 1
				}
			}
			ptr += step * 4
			col += step
		}
		row += step
	}
	return 0
}
; Returns the best token for the current frame, with token memory applied, or "".
; Memory keeps how often a token was seen and its age; repeated sightings rank a little higher, old ones a little lower.
NxAI_BestToken(pBitmap) {
	if !pBitmap || !IsInteger(pBitmap)
		return ""
	W := 0, H := 0, Stride := 0, Scan0 := 0, BitmapData := ""
	rc := NxAI_LockBitmap(pBitmap, &W, &H, &Stride, &Scan0, &BitmapData)
	if (rc = 0 || !IsInteger(Scan0) || (Scan0 = 0))
		return ""
	best := NxAI_BestTokenMem(Scan0, W, H, Stride)
	NxAI_UnlockBitmap(pBitmap, &BitmapData)
	return best
}

; Same as NxAI_BestToken on raw top-down 32-bit pixels (reusable DIB screen buffer or locked bitmap). v1.7.0
; ignore (optional, v2.2.0) = Array of {x, y} screen spots to skip for this look: the
; token-to-token chain passes the token it just reached, so a token that is still fading
; out does not hide the next token.
NxAI_BestTokenMem(Scan0, W, H, Stride, ignore := "") {
	if !IsInteger(Scan0) || (Scan0 = 0) || (W < 80) || (H < 80) || (Stride < W * 4)
		return ""
	mem := nxaiT_Mem()
	now := A_TickCount
	forget := Round(nxaiT_ModelNum("scoring", "memoryForgetLooks", 2))
	maxAge := nxaiT_ModelNum("scoring", "memoryMaxAgeSec", 12)
	toks := nxaiT_FindTokensMem(Scan0, W, H, Stride)
	frame := Map()
	if (toks.Length > 0) {
		; skip screen spots where a recent token run failed (dud memory) and the spots
		; ignored for this look (just reached tokens)
		keep := []
		igOn := (IsObject(ignore) && ignore.Length > 0) ? 1 : 0
		igR := Max(24, H * nxaiT_ModelNum("scoring", "nearPxFrac", 0.05))
		for tk in toks {
			if nxaiT_IsDud(tk, H)
				continue
			if igOn {
				skip := 0
				for ig in ignore {
					if (Abs(ig.x - tk.x) <= igR && Abs(ig.y - tk.y) <= igR) {
						skip := 1
						break
					}
				}
				if skip
					continue
			}
			keep.Push(tk)
		}
		toks := keep
	}
	if (toks.Length > 0) {
		gx := Max(8, Round(W * 0.06)), gy := Max(8, Round(H * 0.06))
		for tok in toks {
			key := tok.type ":" (tok.x // gx) ":" (tok.y // gy)
			frame[key] := 1
			if mem.Has(key) {
				m := mem[key]
				m.hits += 1, m.misses := 0, m.last := now
			} else {
				m := {hits: 1, misses: 0, first: now, last: now}
				mem[key] := m
			}
			ageSec := (now - m.first) / 1000
			factor := 1 + 0.15 * Min(m.hits, 3)
			if (ageSec > maxAge)
				factor *= 0.8
			tok.hits := m.hits, tok.memAge := ageSec, tok.memFactor := factor
			tok.score *= factor
		}
	}
	; Age all tokens that were not seen in this frame and forget stale entries.
	del := []
	for key, m in mem {
		if !frame.Has(key) {
			m.misses += 1
			if (m.misses > forget)
				del.Push(key)
		}
	}
	for key in del
		mem.Delete(key)
	if (toks.Length = 0)
		return ""
	best := toks[1]
	for tok in toks {
		if (tok.score > best.score)
			best := tok
	}
	return best
}

; Called by the gather loop about every second. Returns a token Map when auto-collect should run now, else "".
; Checks the NxAI config (NxAI_Enabled, CollectTokens), the scan interval and the minimum score.
NxAI_TokenTick() {
	global NxAI_LastBestToken, FieldPattern
	static lastTick := 0
	NxAI_LastBestToken := ""
	if !NxAI_Enabled()
		return ""
	; With the NxAI-Sweep pattern the sweep watch (lib\nxai_sweep.ahk) checks tokens itself while walking.
	try {
		if (IsSet(FieldPattern) && StrLower(FieldPattern) = "nxai-sweep" && NxAI_SweepWatchOn())
			return ""
	} catch {
	}
	if (NxAI_Get("CollectTokens", "1") = 0)
		return ""
	minGap := nxaiT_ModelNum("scoring", "tokenTickMinMs", 1400)
	if (lastTick && (A_TickCount - lastTick < minGap))
		return ""
	lastTick := A_TickCount
	; v1.7.0: one fast grab into a reusable DIB buffer, then a cheap colour prescan; the full
	; token scan runs straight on the DIB pixels and only when the frame may hold a token.
	dib := 0
	try dib := NxAI_ClientDib()
	if !IsObject(dib)
		return ""
	if !NxAI_TokenMaybeMem(dib["bits"], dib["w"], dib["h"], dib["stride"])
		return ""
	tok := NxAI_BestTokenMem(dib["bits"], dib["w"], dib["h"], dib["stride"])
	if !IsObject(tok)
		return ""
	NxAI_LastBestToken := tok
	minScore := nxaiT_ModelNum("scoring", "minScore", 12)
	cfgMin := NxAI_Get("MinScore", "")
	if (cfgMin != "" && IsNumber(cfgMin))
		minScore := cfgMin + 0
	if (tok.score < minScore)
		return ""
	return tok
}
