/*
Nexa Macro - fast NxAI trainer v2 (builds lib\nxai_learned.ini)

This file is part of Nexa Macro. Our source code will always be open and available.

Nexa Macro is free software: you can redistribute it and/or modify it under the terms of the GNU General Public License as published by the Free Software Foundation,
either version 3 of the License, or (at your option) any later version.

Nexa Macro is distributed in the hope that it will be useful, but WITHOUT ANY WARRANTY; without even the implied warranty of MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See the GNU General Public License for more details.

You should have received a copy of the GNU General Public License along with Nexa Macro (see LICENSE.md). If not, see <https://www.gnu.org/licenses/>.

How it works
------------
1. Makes labelled samples from generated Bee Swarm-like blobs, NOT from real game screenshots:
   - positives with noise, small rim gaps and partial occlusion, all inside a clear positive box;
   - easy negatives and hard look-alike negatives outside that box (coin without drop,
     gold block with a tiny spot, off-centre or clipped drop, two drops, hollow shapes,
     cyan on one side, cyan patch behind the biscuit, cyan ring only, double biscuit,
     wrong shape/size, speckled fill).
   Raw feature order (same as lib\nxai_learn.ahk, 8 inputs per kind):
     honey: goldShare, dropShare, fill, aspect, areaNorm, dropOff, dropFill, cornerFill
     treat: cyanFrac, fill, aspect, areaNorm, rimCover, rimMin, cyanOff, rimDist
2. Trains one quadratic logistic-regression classifier per kind with plain SGD (CPU only).
   Every standardized input z is used as [z, z*z] plus 8 cross terms (8 + 8 + 8 = 24 weights).
3. Picks the accept threshold (minProb) on the 20% test split: the threshold in 0.50..0.92
   with false-positive rate <= 5% that maximizes Youden J (TPR - FPR). Reports test accuracy,
   TPR and FPR at that threshold, plus accuracy on a separate 600-sample hard holdout that is
   not used for training or threshold choice.
4. Optional real screenshot samples (settings\xai_real_samples.tsv, auto-labelled by the
   hidden background worker tools\nxai_bgtrain.ahk) are mixed into training (same 8 features).
   Every 4th row of each kind is held out as a real validation set and never trained on.
   The generated test split and hard holdout stay generated-only, so the old scores remain
   comparable.
5. Writes weights, means, standard deviations, pair list, threshold and scores to
   lib\nxai_learned.ini. Generated-data accuracy is not real-game accuracy; auto labels can
   be wrong, so lib\nxai_bgtrain.ahk only keeps a new model that passes the holdout gate.

Run:  submacros\AutoHotkey32.exe /script tools\nxai_train.ahk
Optional args: [1] output path, [2] debug log path, [3] epochs (default 20), [4] real samples TSV.
No console output: the macro starts this script with RunWait / Hide.
*/

#Requires AutoHotkey v2.0
#SingleInstance Off
#NoTrayIcon

nxTrSeed := 20261226
nxTrDbgPath := ""

; Optional debug trace (only when a second command-line argument gives a log path).
nxTrDbg(msg) {
	global nxTrDbgPath
	if (nxTrDbgPath = "")
		return
	try FileAppend msg "`r`n", nxTrDbgPath
}

; Small deterministic random generator (0..1) so training is repeatable.
nxTrRnd() {
	global nxTrSeed
	nxTrSeed := (nxTrSeed * 1103515245 + 12345) & 0x7FFFFFFF
	return nxTrSeed / 2147483648
}

; Uniform random number in lo..hi.
nxTrR(lo, hi) {
	return lo + nxTrRnd() * (hi - lo)
}

; Fisher-Yates shuffle of two parallel arrays.
nxTrShuffle(xs, ys) {
	i := xs.Length
	while (i > 1) {
		j := 1 + Floor(nxTrRnd() * i)
		tmp := xs[i], xs[i] := xs[j], xs[j] := tmp
		tmp := ys[i], ys[i] := ys[j], ys[j] := tmp
		i -= 1
	}
}

; ---------------------------------------------------------------------------
; Generated samples. Every row is 8 raw features in the order used by nxai_learn.ahk.
; Positive box (both easy and hard):
;   honey: goldShare 0.36..0.86, dropShare 0.08..0.50, fill >= 0.48, aspect >= 0.60,
;          areaNorm 0.4..19, dropOff <= 0.18, dropFill 0.45..0.92, cornerFill <= 0.15
;   treat: cyanFrac 0.18..0.66, fill >= 0.48, aspect >= 0.60, areaNorm 0.4..19,
;          rimCover >= 0.875, rimMin >= 0.02, cyanOff <= 0.15, rimDist 0.90..1.55
; Hard negatives stay outside that box, so the labels do not contradict each other.
; ---------------------------------------------------------------------------

; Honey Token positive: gold coin with a centred orange-brown drop.
nxTrHoneyPos(hard := 0) {
	gs := nxTrR(0.40, 0.86)
	ds := nxTrR(0.09, 0.50)
	lim := 1 - gs - 0.02
	if (ds > lim)
		ds := Max(0.08, lim)
	fl := nxTrR(0.52, 0.90)
	asp := nxTrR(0.66, 1.0)
	an := 0.7 + (nxTrRnd() ** 2) * 14
	dOff := nxTrR(0, 0.16)
	dFill := nxTrR(0.50, 0.90)
	cFill := nxTrR(0, 0.14)
	if hard {
		; noisy / partly occluded positive, still inside the positive box
		gs := nxTrR(0.36, 0.86)
		ds := nxTrR(0.08, 0.50)
		lim := 1 - gs - 0.02
		if (ds > lim)
			ds := Max(0.08, lim)
		fl := nxTrR(0.48, 0.90)
		asp := nxTrR(0.60, 1.0)
		an := nxTrR(0.4, 19)
		dOff := nxTrR(0, 0.18)
		dFill := nxTrR(0.45, 0.92)
		cFill := nxTrR(0, 0.15)
	}
	return [gs, ds, fl, asp, an, dOff, dFill, cFill]
}

; Honey Token negative: look-alikes without a valid coin + centred drop.
nxTrHoneyNeg(dummy := 0, hard := 0) {
	gs := 0.5, ds := 0.1, fl := 0.6, asp := 0.8, an := 3.0
	dOff := 0.0, dFill := 0.0, cFill := 0.0
	if hard {
		t := nxTrRnd()
		if (t < 0.26) {
			; drop clearly off-centre (dropOff >= 0.30)
			gs := nxTrR(0.42, 0.84)
			ds := nxTrR(0.10, 0.38)
			fl := nxTrR(0.55, 0.90)
			asp := nxTrR(0.65, 1.0)
			an := nxTrR(0.5, 16)
			dOff := nxTrR(0.30, 0.65)
			dFill := nxTrR(0.15, 0.50)
			cFill := nxTrR(0, 0.12)
		} else if (t < 0.46) {
			; gold block with a tiny drop spot (dropShare <= 0.065) or square corners
			gs := nxTrR(0.50, 0.90)
			ds := nxTrR(0.02, 0.065)
			fl := nxTrR(0.62, 0.95)
			asp := nxTrR(0.75, 1.0)
			an := nxTrR(0.6, 16)
			dOff := nxTrR(0, 0.22)
			dFill := nxTrR(0.10, 0.35)
			cFill := (nxTrRnd() < 0.5) ? nxTrR(0.30, 0.95) : nxTrR(0, 0.12)
		} else if (t < 0.60) {
			; hollow shape, fill <= 0.42
			gs := nxTrR(0.40, 0.70)
			ds := nxTrR(0.09, 0.40)
			fl := nxTrR(0.30, 0.42)
			asp := nxTrR(0.66, 1.0)
			an := nxTrR(0.5, 16)
			dOff := nxTrR(0, 0.15)
			dFill := nxTrR(0.30, 0.80)
			cFill := nxTrR(0, 0.12)
		} else if (t < 0.74) {
			; stretched shape (aspect <= 0.48) or size far out of range
			gs := nxTrR(0.45, 0.85)
			ds := nxTrR(0.09, 0.45)
			fl := nxTrR(0.48, 0.80)
			asp := nxTrR(0.66, 1.0)
			an := nxTrR(0.5, 16)
			if (nxTrRnd() < 0.6)
				asp := nxTrR(0.32, 0.48)
			else
				an := (nxTrRnd() < 0.5) ? nxTrR(0.10, 0.34) : nxTrR(22, 34)
			dOff := nxTrR(0, 0.15)
			dFill := nxTrR(0.40, 0.90)
			cFill := nxTrR(0, 0.12)
		} else if (t < 0.88) {
			; drop share just outside the rule range
			gs := nxTrR(0.32, 0.55)
			ds := (nxTrRnd() < 0.5) ? nxTrR(0.02, 0.065) : nxTrR(0.57, 0.80)
			fl := nxTrR(0.48, 0.85)
			asp := nxTrR(0.66, 1.0)
			an := nxTrR(0.5, 16)
			dOff := nxTrR(0, 0.12)
			dFill := nxTrR(0.35, 0.90)
			cFill := nxTrR(0, 0.10)
		} else {
			; two drops / speckled blob (dropOff >= 0.30, low dropFill)
			gs := nxTrR(0.42, 0.80)
			ds := nxTrR(0.14, 0.42)
			fl := nxTrR(0.55, 0.88)
			asp := nxTrR(0.62, 1.0)
			an := nxTrR(0.5, 16)
			dOff := nxTrR(0.30, 0.60)
			dFill := nxTrR(0.10, 0.30)
			cFill := nxTrR(0.05, 0.28)
		}
		return [gs, ds, fl, asp, an, dOff, dFill, cFill]
	}
	t := nxTrRnd()
	if (t < 0.14) {
		; gold block or coin without a drop
		gs := nxTrR(0.62, 0.97)
		ds := nxTrR(0, 0.05)
		fl := nxTrR(0.50, 0.95)
		asp := nxTrR(0.75, 1.0)
		an := 0.7 + (nxTrRnd() ** 2) * 14
		dOff := nxTrR(0, 0.08)
		dFill := 0
		cFill := (nxTrRnd() < 0.6) ? nxTrR(0.35, 0.95) : nxTrR(0, 0.12)
	} else if (t < 0.28) {
		; gold block with a tiny spot
		gs := nxTrR(0.55, 0.95)
		ds := nxTrR(0.01, 0.07)
		fl := nxTrR(0.65, 0.96)
		asp := nxTrR(0.78, 1.0)
		an := 0.7 + (nxTrRnd() ** 2) * 14
		dOff := nxTrR(0, 0.55)
		dFill := nxTrR(0.10, 0.55)
		cFill := nxTrR(0.25, 0.98)
	} else if (t < 0.40) {
		; mostly drop colour, not enough gold (goldShare <= 0.30)
		gs := nxTrR(0.04, 0.30)
		ds := nxTrR(0.55, 0.90)
		fl := nxTrR(0.45, 0.90)
		asp := nxTrR(0.65, 1.0)
		an := 0.7 + (nxTrRnd() ** 2) * 14
		dOff := nxTrR(0, 0.25)
		dFill := nxTrR(0.40, 0.90)
		cFill := nxTrR(0, 0.15)
	} else if (t < 0.54) {
		; hollow ring, low fill (fill <= 0.42)
		gs := nxTrR(0.42, 0.70)
		ds := nxTrR(0.10, 0.40)
		fl := nxTrR(0.12, 0.42)
		asp := nxTrR(0.68, 1.0)
		an := 0.7 + (nxTrRnd() ** 2) * 14
		dOff := nxTrR(0, 0.20)
		dFill := nxTrR(0.35, 0.80)
		cFill := nxTrR(0, 0.08)
	} else if (t < 0.66) {
		; wrong shape (stretched) or square-ish block (high cornerFill)
		gs := nxTrR(0.50, 0.90)
		ds := nxTrR(0.05, 0.30)
		fl := nxTrR(0.75, 0.99)
		asp := nxTrR(0.78, 1.0)
		an := 0.7 + (nxTrRnd() ** 2) * 14
		if (nxTrRnd() < 0.6)
			asp := nxTrR(0.12, 0.48)
		dOff := nxTrR(0, 0.15)
		dFill := nxTrR(0.30, 0.70)
		cFill := nxTrR(0.45, 1.0)
	} else if (t < 0.78) {
		; drop share out of range (too small or too big)
		gs := nxTrR(0.30, 0.55)
		ds := (nxTrRnd() < 0.5) ? nxTrR(0, 0.065) : nxTrR(0.56, 0.85)
		fl := nxTrR(0.50, 0.90)
		asp := nxTrR(0.70, 1.0)
		an := 0.7 + (nxTrRnd() ** 2) * 14
		dOff := nxTrR(0, 0.20)
		dFill := nxTrR(0.40, 0.90)
		cFill := nxTrR(0, 0.12)
	} else if (t < 0.88) {
		; offset or clipped drop (dropOff >= 0.32)
		gs := nxTrR(0.45, 0.85)
		ds := nxTrR(0.10, 0.40)
		fl := nxTrR(0.55, 0.90)
		asp := nxTrR(0.70, 1.0)
		an := 0.7 + (nxTrRnd() ** 2) * 14
		dOff := nxTrR(0.32, 0.85)
		dFill := nxTrR(0.15, 0.55)
		cFill := nxTrR(0, 0.15)
	} else if (t < 0.94) {
		; two drops or noisy blob (dropOff >= 0.25)
		gs := nxTrR(0.45, 0.80)
		ds := nxTrR(0.15, 0.42)
		fl := nxTrR(0.60, 0.90)
		asp := nxTrR(0.70, 1.0)
		an := 0.7 + (nxTrRnd() ** 2) * 14
		dOff := nxTrR(0.25, 0.55)
		dFill := nxTrR(0.12, 0.32)
		cFill := nxTrR(0, 0.32)
	} else {
		; wrong size or speckled fill
		gs := nxTrR(0.42, 0.85)
		ds := nxTrR(0.09, 0.45)
		fl := nxTrR(0.36, 0.44)
		asp := nxTrR(0.68, 1.0)
		an := 0.7 + (nxTrRnd() ** 2) * 14
		if (nxTrRnd() < 0.5)
			an := (nxTrRnd() < 0.5) ? nxTrR(0.03, 0.32) : nxTrR(21, 38)
		dOff := nxTrR(0, 0.25)
		dFill := nxTrR(0.30, 0.80)
		cFill := nxTrR(0, 0.12)
	}
	return [gs, ds, fl, asp, an, dOff, dFill, cFill]
}

; Treat positive: brown biscuit inside a cyan rim that covers most of the ring.
nxTrTreatPos(hard := 0) {
	cy := nxTrR(0.18, 0.66)
	fl := nxTrR(0.52, 0.90)
	asp := nxTrR(0.66, 1.0)
	an := 0.6 + (nxTrRnd() ** 2) * 14
	rimCover := nxTrR(0.875, 1.0)
	rimMin := nxTrR(0.02, 0.11)
	cyOff := nxTrR(0, 0.10)
	rimDist := nxTrR(0.95, 1.50)
	if hard {
		; noisy / slightly occluded positive, still inside the positive box
		cy := nxTrR(0.18, 0.66)
		fl := nxTrR(0.48, 0.90)
		asp := nxTrR(0.60, 1.0)
		an := nxTrR(0.4, 19)
		rimCover := (nxTrRnd() < 0.5) ? 1.0 : 0.875
		rimMin := nxTrR(0.02, 0.11)
		cyOff := nxTrR(0, 0.15)
		rimDist := nxTrR(0.90, 1.55)
	}
	return [cy, fl, asp, an, rimCover, rimMin, cyOff, rimDist]
}

; Treat negative: look-alikes without a centred cyan rim around a full biscuit.
nxTrTreatNeg(dummy := 0, hard := 0) {
	cy := 0.2, fl := 0.6, asp := 0.8, an := 3.0
	rimCover := 0.5, rimMin := 0.03, cyOff := 0.0, rimDist := 1.2
	if hard {
		t := nxTrRnd()
		if (t < 0.24) {
			; weak rim near the rule edge (rimMin <= 0.015, partial cover)
			cy := nxTrR(0.10, 0.175)
			fl := nxTrR(0.48, 0.90)
			asp := nxTrR(0.62, 1.0)
			an := nxTrR(0.4, 17)
			rimCover := nxTrR(0.375, 0.75)
			rimMin := nxTrR(0, 0.015)
			cyOff := nxTrR(0, 0.20)
			rimDist := nxTrR(0.75, 1.75)
		} else if (t < 0.46) {
			; cyan mostly on one side (rimCover <= 0.50, cyOff >= 0.25)
			cy := nxTrR(0.22, 0.50)
			fl := nxTrR(0.48, 0.90)
			asp := nxTrR(0.64, 1.0)
			an := nxTrR(0.4, 17)
			rimCover := nxTrR(0.125, 0.50)
			rimMin := 0
			cyOff := nxTrR(0.25, 0.55)
			rimDist := nxTrR(0.70, 1.70)
		} else if (t < 0.64) {
			; cyan patch behind the biscuit (rimDist >= 1.60 or cyOff >= 0.26)
			cy := nxTrR(0.22, 0.48)
			fl := nxTrR(0.48, 0.90)
			asp := nxTrR(0.64, 1.0)
			an := nxTrR(0.4, 17)
			rimCover := nxTrR(0.375, 0.75)
			rimMin := nxTrR(0.005, 0.015)
			cyOff := nxTrR(0.26, 0.55)
			rimDist := nxTrR(1.60, 2.40)
		} else if (t < 0.80) {
			; hollow biscuit / low fill (fill <= 0.40) with ring
			cy := nxTrR(0.25, 0.60)
			fl := nxTrR(0.30, 0.40)
			asp := nxTrR(0.62, 1.0)
			an := nxTrR(0.4, 17)
			rimCover := nxTrR(0.75, 1.0)
			rimMin := nxTrR(0, 0.06)
			cyOff := nxTrR(0, 0.16)
			rimDist := nxTrR(0.85, 1.80)
		} else if (t < 0.90) {
			; double biscuit / speckled noise (rimCover <= 0.75, cyOff >= 0.26)
			cy := nxTrR(0.16, 0.44)
			fl := nxTrR(0.45, 0.85)
			asp := nxTrR(0.60, 1.0)
			an := nxTrR(0.4, 17)
			rimCover := nxTrR(0.375, 0.75)
			rimMin := nxTrR(0, 0.015)
			cyOff := nxTrR(0.26, 0.45)
			rimDist := nxTrR(0.55, 2.20)
		} else {
			; wrong shape (aspect <= 0.48) or size far out of range
			cy := nxTrR(0.18, 0.55)
			fl := nxTrR(0.45, 0.90)
			asp := nxTrR(0.64, 1.0)
			an := nxTrR(0.4, 17)
			if (nxTrRnd() < 0.5)
				asp := nxTrR(0.30, 0.48)
			else
				an := (nxTrRnd() < 0.5) ? nxTrR(0.08, 0.34) : nxTrR(22, 36)
			rimCover := nxTrR(0.625, 1.0)
			rimMin := nxTrR(0.01, 0.08)
			cyOff := nxTrR(0, 0.15)
			rimDist := nxTrR(0.80, 1.80)
		}
		return [cy, fl, asp, an, rimCover, rimMin, cyOff, rimDist]
	}
	t := nxTrRnd()
	if (t < 0.16) {
		; brown blob without a cyan rim
		cy := nxTrR(0, 0.11)
		fl := nxTrR(0.42, 0.90)
		asp := nxTrR(0.65, 1.0)
		an := 0.5 + (nxTrRnd() ** 2) * 14
		rimCover := 0
		rimMin := 0
		cyOff := 0
		rimDist := 0
	} else if (t < 0.30) {
		; very weak cyan rim
		cy := nxTrR(0.06, 0.14)
		fl := nxTrR(0.42, 0.90)
		asp := nxTrR(0.65, 1.0)
		an := 0.5 + (nxTrRnd() ** 2) * 14
		rimCover := nxTrR(0.375, 0.75)
		rimMin := nxTrR(0, 0.025)
		cyOff := nxTrR(0, 0.15)
		rimDist := nxTrR(0.70, 1.70)
	} else if (t < 0.44) {
		; hollow shape, low fill
		cy := nxTrR(0.15, 0.55)
		fl := nxTrR(0.12, 0.38)
		asp := nxTrR(0.65, 1.0)
		an := 0.5 + (nxTrRnd() ** 2) * 14
		rimCover := nxTrR(0.50, 1.0)
		rimMin := nxTrR(0, 0.07)
		cyOff := nxTrR(0, 0.15)
		rimDist := nxTrR(0.80, 1.90)
	} else if (t < 0.58) {
		; cyan patch on one side only
		cy := nxTrR(0.20, 0.60)
		fl := nxTrR(0.45, 0.90)
		asp := nxTrR(0.65, 1.0)
		an := 0.5 + (nxTrRnd() ** 2) * 14
		rimCover := nxTrR(0.125, 0.375)
		rimMin := 0
		cyOff := nxTrR(0.28, 0.85)
		rimDist := nxTrR(0.60, 1.70)
	} else if (t < 0.70) {
		; cyan square or patch behind the brown blob
		cy := nxTrR(0.20, 0.50)
		fl := nxTrR(0.45, 0.90)
		asp := nxTrR(0.65, 1.0)
		an := 0.5 + (nxTrRnd() ** 2) * 14
		rimCover := nxTrR(0.125, 0.625)
		rimMin := nxTrR(0.005, 0.025)
		cyOff := nxTrR(0.24, 0.65)
		rimDist := nxTrR(1.60, 2.50)
	} else if (t < 0.80) {
		; cyan far outside the rim
		cy := nxTrR(0.15, 0.40)
		fl := nxTrR(0.45, 0.90)
		asp := nxTrR(0.65, 1.0)
		an := 0.5 + (nxTrRnd() ** 2) * 14
		rimCover := nxTrR(0.25, 0.75)
		rimMin := nxTrR(0, 0.04)
		cyOff := nxTrR(0.30, 0.90)
		rimDist := nxTrR(1.75, 3.0)
	} else if (t < 0.88) {
		; cyan ring only (hollow, almost no biscuit)
		cy := nxTrR(0.60, 0.95)
		fl := nxTrR(0.10, 0.32)
		asp := nxTrR(0.65, 1.0)
		an := 0.5 + (nxTrRnd() ** 2) * 14
		rimCover := nxTrR(0.75, 1.0)
		rimMin := nxTrR(0.02, 0.10)
		cyOff := nxTrR(0, 0.15)
		rimDist := nxTrR(0.80, 1.80)
	} else if (t < 0.94) {
		; wrong shape or size
		cy := nxTrR(0.16, 0.50)
		fl := nxTrR(0.45, 0.90)
		asp := nxTrR(0.65, 1.0)
		an := 0.5 + (nxTrRnd() ** 2) * 14
		if (nxTrRnd() < 0.5)
			asp := nxTrR(0.12, 0.48)
		else
			an := (nxTrRnd() < 0.5) ? nxTrR(0.02, 0.32) : nxTrR(21, 38)
		rimCover := nxTrR(0.625, 1.0)
		rimMin := nxTrR(0.01, 0.08)
		cyOff := nxTrR(0, 0.15)
		rimDist := nxTrR(0.80, 1.80)
	} else if (t < 0.94) {
		; double biscuit or speckled noise
		cy := nxTrR(0.15, 0.45)
		fl := nxTrR(0.45, 0.85)
		asp := nxTrR(0.65, 1.0)
		an := 0.5 + (nxTrRnd() ** 2) * 14
		rimCover := nxTrR(0.375, 0.75)
		rimMin := nxTrR(0, 0.03)
		cyOff := nxTrR(0.12, 0.45)
		rimDist := nxTrR(0.50, 2.30)
	} else {
		; huge cyan backdrop around the biscuit (ring-like sectors but cyanFrac > 1: a blue field
		; or a cyan block behind the treat, not a treat rim)
		cy := nxTrR(0.95, 3.0)
		fl := nxTrR(0.65, 0.95)
		asp := nxTrR(0.75, 1.0)
		an := nxTrR(2, 14)
		rimCover := nxTrR(0.875, 1.0)
		rimMin := nxTrR(0.03, 0.10)
		cyOff := nxTrR(0, 0.15)
		rimDist := nxTrR(0.90, 1.60)
	}
	return [cy, fl, asp, an, rimCover, rimMin, cyOff, rimDist]
}

; Makes nPos positive and nNeg negative generated samples for one kind: [xs, ys].
; hard=1 uses the near-boundary (but still clearly labelled) boxes.
nxTrSamples(kind, nPos, nNeg, hard := 0) {
	xs := [], ys := []
	Loop nPos {
		if (kind = "honey")
			xs.Push(nxTrHoneyPos(hard))
		else
			xs.Push(nxTrTreatPos(hard))
		ys.Push(1)
	}
	Loop nNeg {
		if (kind = "honey")
			xs.Push(nxTrHoneyNeg(0, hard))
		else
			xs.Push(nxTrTreatNeg(0, hard))
		ys.Push(0)
	}
	nxTrShuffle(xs, ys)
	return [xs, ys]
}

; Training samples with a share of near-boundary samples mixed in.
nxTrMixedSamples(kind, nPos, nNeg, posHardPct, negHardPct) {
	xs := [], ys := []
	nPosHard := Round(nPos * posHardPct / 100), nPosEasy := nPos - nPosHard
	nNegHard := Round(nNeg * negHardPct / 100), nNegEasy := nNeg - nNegHard
	Loop nPosEasy {
		if (kind = "honey")
			xs.Push(nxTrHoneyPos(0))
		else
			xs.Push(nxTrTreatPos(0))
		ys.Push(1)
	}
	Loop nPosHard {
		if (kind = "honey")
			xs.Push(nxTrHoneyPos(1))
		else
			xs.Push(nxTrTreatPos(1))
		ys.Push(1)
	}
	Loop nNegEasy {
		if (kind = "honey")
			xs.Push(nxTrHoneyNeg(0, 0))
		else
			xs.Push(nxTrTreatNeg(0, 0))
		ys.Push(0)
	}
	Loop nNegHard {
		if (kind = "honey")
			xs.Push(nxTrHoneyNeg(0, 1))
		else
			xs.Push(nxTrTreatNeg(0, 1))
		ys.Push(0)
	}
	nxTrShuffle(xs, ys)
	return [xs, ys]
}

; ---------------------------------------------------------------------------
; Real screenshot samples (optional)
; File format: kind<TAB>label<TAB>f1<TAB>...<TAB>f8 per row, ';' comment lines allowed.
; Every 4th row of each kind goes to the validation set and is never trained on.
; Returns Map("honey" -> slot, "treat" -> slot); slot = {trainX, trainY, valX, valY, total}.
; ---------------------------------------------------------------------------
nxTrNewRealSlot() {
	return {trainX: [], trainY: [], valX: [], valY: [], total: 0}
}

; Fisher-Yates with a local seed, so loading real samples never changes the generated samples.
nxTrShuffleLocal(arr, &seed) {
	i := arr.Length
	while (i > 1) {
		seed := (seed * 1103515245 + 12345) & 0x7FFFFFFF
		j := 1 + Floor(seed / 2147483648 * i)
		tmp := arr[i], arr[i] := arr[j], arr[j] := tmp
		i -= 1
	}
}

nxTrLoadReal(path) {
	res := Map("honey", nxTrNewRealSlot(), "treat", nxTrNewRealSlot())
	if (path = "" || !FileExist(path))
		return res
	try txt := FileRead(path, "UTF-8")
	catch
		return res
	rows := Map("honey", [], "treat", [])
	for line in StrSplit(txt, "`n", "`r") {
		line := Trim(line)
		if (line = "" || SubStr(line, 1, 1) = ";")
			continue
		parts := StrSplit(line, "`t")
		if (parts.Length < 10)
			continue
		kind := StrLower(Trim(parts[1]))
		if !rows.Has(kind)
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
		rows[kind].Push({x: feat, y: y})
	}
	; Shuffle per kind (fixed seed) before the 3:1 train/val split, so the row order in the
	; sample file (positives and negatives arrive in batches) cannot bias the validation set.
	seed := 20261227
	for kind in ["honey", "treat"] {
		list := rows[kind]
		nxTrShuffleLocal(list, &seed)
		slot := res[kind]
		slot.total := list.Length
		i := 1
		while (i <= list.Length) {
			if (Mod(i, 4) = 0) {
				slot.valX.Push(list[i].x)
				slot.valY.Push(list[i].y)
			} else {
				slot.trainX.Push(list[i].x)
				slot.trainY.Push(list[i].y)
			}
			i += 1
		}
	}
	return res
}

; ---------------------------------------------------------------------------
; Model
; ---------------------------------------------------------------------------

; Probability for one already-expanded row.
nxTrProb(w, b, row, n2) {
	z := b
	j := 1
	while (j <= n2) {
		z += w[j] * row[j]
		j += 1
	}
	return 1 / (1 + Exp(-z))
}

; Expands raw rows with the training mean/std into [z1..zn, z1*z1..zn*zn, pairs...].
nxTrExpand(xs, mean, sd, n, pairs := "") {
	out := []
	for x in xs {
		row := []
		j := 1
		while (j <= n) {
			row.Push((x[j] - mean[j]) / sd[j])
			j += 1
		}
		j := 1
		while (j <= n) {
			row.Push(row[j] * row[j])
			j += 1
		}
		if IsObject(pairs) {
			for pr in pairs
				row.Push(row[pr[1] + 1] * row[pr[2] + 1])
		}
		out.Push(row)
	}
	return out
}

; Interaction terms per kind (0-based raw feature indices).
nxTrPairs(kind) {
	if (kind = "honey")
		return [[5, 6], [2, 7], [0, 1], [1, 6], [3, 4], [3, 7], [0, 7], [2, 5]]
	return [[4, 5], [4, 6], [5, 7], [4, 7], [1, 4], [1, 2], [3, 2], [6, 7]]
}

nxTrPairsStr(pairs) {
	s := ""
	for i, pr in pairs
		s .= (i > 1 ? "," : "") pr[1] ":" pr[2]
	return s
}

; Confusion counts at one threshold.
nxTrAt(probs, ys, thr) {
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

; Trains quadratic + interaction logistic regression with standardized inputs (80% train, 20% test).
; Threshold minProb: threshold in 0.50..0.92 with test FPR <= 0.05 that maximizes Youden J (TPR - FPR).
; Optional hard holdout is only for scoring, never for training or threshold choice.
; Optional realXs/realYs (already auto-labelled screenshot samples) join training only;
; realValXs/realValYs are only scored. Generated test and hard holdout stay generated-only.
; Returns a Map with acc, tpr, fpr, hardAcc, realValAcc, realValN, realN, minProb, bias, weights, mean, std, n.
nxTrTrain(xs, ys, epochs := 20, hardXs := "", hardYs := "", pairs := "", realXs := "", realYs := "", realValXs := "", realValYs := "") {
	m := xs.Length, n := xs[1].Length
	trainN := Floor(m * 0.8)
	realN := (IsObject(realXs) && IsObject(realYs) && realXs.Length > 0) ? realXs.Length : 0
	mean := [], sd := []
	j := 1
	while (j <= n) {
		sum := 0.0
		i := 1
		while (i <= trainN) {
			sum += xs[i][j]
			i += 1
		}
		if (realN > 0) {
			i := 1
			while (i <= realN) {
				sum += realXs[i][j]
				i += 1
			}
		}
		cnt := trainN + realN
		mu := sum / cnt
		v := 0.0
		i := 1
		while (i <= trainN) {
			d := xs[i][j] - mu
			v += d * d
			i += 1
		}
		if (realN > 0) {
			i := 1
			while (i <= realN) {
				d := realXs[i][j] - mu
				v += d * d
				i += 1
			}
		}
		s := Sqrt(v / cnt)
		mean.Push(mu)
		sd.Push(s < 0.000001 ? 1.0 : s)
		j += 1
	}
	nW := 2 * n + (IsObject(pairs) ? pairs.Length : 0)
	zs := nxTrExpand(xs, mean, sd, n, pairs)
	rzs := []
	if (realN > 0)
		rzs := nxTrExpand(realXs, mean, sd, n, pairs)
	w := [], wa := []
	b := 0.0, ba := 0.0
	j := 1
	while (j <= nW) {
		w.Push(0.0)
		wa.Push(0.0)
		j += 1
	}
	e := 1
	while (e <= epochs) {
		if (e <= epochs * 0.375)
			lr := 0.35
		else if (e <= epochs * 0.71)
			lr := 0.15
		else
			lr := 0.06
					i := 1
			while (i <= trainN) {
				row := zs[i]
				p := nxTrProb(w, b, row, nW)
				err := ys[i] - p
				j := 1
				while (j <= nW) {
					w[j] += lr * (err * row[j] - 0.0001 * w[j])
					j += 1
				}
				b += lr * err
				i += 1
			}
			; real screenshot samples: training rows only
			i := 1
			while (i <= realN) {
				row := rzs[i]
				p := nxTrProb(w, b, row, nW)
				err := realYs[i] - p
				j := 1
				while (j <= nW) {
					w[j] += lr * (err * row[j] - 0.0001 * w[j])
					j += 1
				}
				b += lr * err
				i += 1
			}
			if (e >= Max(1, epochs // 3)) {
			j := 1
			while (j <= nW) {
				wa[j] += w[j]
				j += 1
			}
			ba += b
		}
		e += 1
	}
	avgStart := Max(1, epochs // 3)
	avgN := epochs - avgStart + 1
	j := 1
	while (j <= nW) {
		w[j] := wa[j] / avgN
		j += 1
	}
	b := ba / avgN

	; test split probabilities (last 20%)
	testP := [], testY := []
	i := trainN + 1
	while (i <= m) {
		testP.Push(nxTrProb(w, b, zs[i], nW))
		testY.Push(ys[i])
		i += 1
	}
	nxTrDbg("n=" n " w=" nW " epochs=" epochs " trainN=" trainN " testN=" (m - trainN) " realTrain=" realN)
	trAcc := 0.0
	i := 1
	while (i <= trainN) {
		if ((nxTrProb(w, b, zs[i], nW) >= 0.5 ? 1 : 0) = ys[i])
			trAcc += 1
		i += 1
	}
	nxTrDbg("  train acc@0.5=" Format("{:.4f}", trAcc / Max(1, trainN)))

	; Threshold: grid 0.50..0.92 (step 0.01), test FPR <= 0.05, maximize Youden J.
	bestThr := 0.60, bestJ := -2.0, bestRes := ""
	tv := 0.50
	while (tv <= 0.9201) {
		th := Round(tv, 2)
		r := nxTrAt(testP, testY, th)
		if (r.fpr <= 0.05) {
			jv := r.tpr - r.fpr
			if (jv > bestJ + 0.00001) {
				bestJ := jv
				bestThr := th
				bestRes := r
			}
		}
		tv += 0.01
	}
	if !IsObject(bestRes) {
		bestThr := 0.60
		bestRes := nxTrAt(testP, testY, bestThr)
	}
	nxTrDbg("  chosen thr=" bestThr " acc=" Format("{:.4f}", bestRes.acc) " tpr=" Format("{:.4f}", bestRes.tpr) " fpr=" Format("{:.4f}", bestRes.fpr))

	; hard holdout scoring (not used for training or threshold choice)
	hardAcc := 0.0, hardTpr := 0.0, hardFpr := 0.0
	if IsObject(hardXs) && hardXs.Length > 0 && IsObject(hardYs) {
		hz := nxTrExpand(hardXs, mean, sd, n, pairs)
		hp := []
		for row in hz
			hp.Push(nxTrProb(w, b, row, nW))
		hr := nxTrAt(hp, hardYs, bestThr)
		hardAcc := hr.acc, hardTpr := hr.tpr, hardFpr := hr.fpr
		nxTrDbg("  hard acc=" Format("{:.4f}", hardAcc) " tpr=" Format("{:.4f}", hardTpr) " fpr=" Format("{:.4f}", hardFpr))
	}
	; real screenshot validation (auto labels, never trained on)
	realValAcc := 0.0, realValTpr := 0.0, realValFpr := 0.0, realValN := 0
	if IsObject(realValXs) && IsObject(realValYs) && realValXs.Length > 0 {
		vz := nxTrExpand(realValXs, mean, sd, n, pairs)
		vp := []
		for row in vz
			vp.Push(nxTrProb(w, b, row, nW))
		vr := nxTrAt(vp, realValYs, bestThr)
		realValAcc := vr.acc, realValTpr := vr.tpr, realValFpr := vr.fpr, realValN := realValXs.Length
		nxTrDbg("  real val n=" realValN " acc=" Format("{:.4f}", realValAcc) " tpr=" Format("{:.4f}", realValTpr) " fpr=" Format("{:.4f}", realValFpr))
	}
	return Map("n", n, "mean", mean, "std", sd, "weights", w, "bias", b
		, "minProb", bestThr, "acc", bestRes.acc, "tpr", bestRes.tpr, "fpr", bestRes.fpr
		, "hardAcc", hardAcc, "hardTpr", hardTpr, "hardFpr", hardFpr
		, "realValAcc", realValAcc, "realValTpr", realValTpr, "realValFpr", realValFpr, "realValN", realValN, "realN", realN)
}

nxTrJoin(arr) {
	s := ""
	for i, v in arr
		s .= (i > 1 ? "," : "") Format("{:.5f}", v)
	return s
}

nxTrNames(kind) {
	if (kind = "honey")
		return "goldShare,dropShare,fill,aspect,areaNorm,dropOff,dropFill,cornerFill"
	return "cyanFrac,fill,aspect,areaNorm,rimCover,rimMin,cyanOff,rimDist"
}

; ---------------------------------------------------------------------------
; Run
; ---------------------------------------------------------------------------
outPath := (A_Args.Length >= 1) ? A_Args[1] : A_ScriptDir "\..\lib\nxai_learned.ini"
if (A_Args.Length >= 2) {
	nxTrDbgPath := A_Args[2]
	try FileDelete nxTrDbgPath
}
t0 := A_TickCount

h := nxTrMixedSamples("honey", 1500, 1500, 45, 35)
hh := nxTrSamples("honey", 150, 150, 1)
t := nxTrMixedSamples("treat", 1500, 1500, 45, 35)
th := nxTrSamples("treat", 150, 150, 1)

; Optional 3rd argument: epochs (for quick experiments; default 20).
; Optional 4th argument: real screenshot samples TSV (default settings\xai_real_samples.tsv).
epochs := (A_Args.Length >= 3) ? Integer(A_Args[3]) : 20
if (epochs < 5)
	epochs := 20
realPath := (A_Args.Length >= 4 && A_Args[4] != "") ? A_Args[4] : A_ScriptDir "\..\settings\nxai_real_samples.tsv"
real := nxTrLoadReal(realPath)
rh := real["honey"], rt := real["treat"]
honey := nxTrTrain(h[1], h[2], epochs, hh[1], hh[2], nxTrPairs("honey"), rh.trainX, rh.trainY, rh.valX, rh.valY)
treat := nxTrTrain(t[1], t[2], epochs, th[1], th[2], nxTrPairs("treat"), rt.trainX, rt.trainY, rt.valX, rt.valY)
trainMs := A_TickCount - t0
samples := h[1].Length + t[1].Length
hardN := hh[1].Length + th[1].Length
realTotal := rh.total + rt.total

ini := "[meta]`r`n"
ini .= "version=2`r`n"
ini .= "algo=quadratic-logistic`r`n"
ini .= "trained=" FormatTime(A_Now, "yyyy-MM-dd HH:mm") "`r`n"
ini .= "samples=" samples "`r`n"
ini .= "hardHoldout=" hardN "`r`n"
ini .= "trainMs=" trainMs "`r`n"
ini .= "accHoney=" Format("{:.4f}", honey["acc"]) "`r`n"
ini .= "accTreat=" Format("{:.4f}", treat["acc"]) "`r`n"
ini .= "hardHoney=" Format("{:.4f}", honey["hardAcc"]) "`r`n"
ini .= "hardTreat=" Format("{:.4f}", treat["hardAcc"]) "`r`n"
ini .= "tprHoney=" Format("{:.4f}", honey["tpr"]) "`r`n"
ini .= "fprHoney=" Format("{:.4f}", honey["fpr"]) "`r`n"
ini .= "tprTreat=" Format("{:.4f}", treat["tpr"]) "`r`n"
ini .= "fprTreat=" Format("{:.4f}", treat["fpr"]) "`r`n"
ini .= "realSamples=" realTotal "`r`n"
ini .= "realValNHoney=" honey["realValN"] "`r`n"
ini .= "realValNTreat=" treat["realValN"] "`r`n"
ini .= "realValHoney=" Format("{:.4f}", honey["realValAcc"]) "`r`n"
ini .= "realValTreat=" Format("{:.4f}", treat["realValAcc"]) "`r`n"
ini .= "namesHoney=" nxTrNames("honey") "`r`n"
ini .= "namesTreat=" nxTrNames("treat") "`r`n"
if (realTotal > 0)
	ini .= "notes=Trained on generated Honey Token and Treat samples plus " realTotal " real screenshot samples (auto-labelled by the previous model; not hand-labelled).`r`n`r`n"
else
	ini .= "notes=Trained on generated Honey Token and Treat samples and look-alike negatives. Not real game screenshots.`r`n`r`n"

for kind in ["honey", "treat"] {
	k := (kind = "honey") ? honey : treat
	ini .= "[" kind "]`r`n"
	ini .= "n=" k["n"] "`r`n"
	ini .= "names=" nxTrNames(kind) "`r`n"
	ini .= "pairs=" nxTrPairsStr(nxTrPairs(kind)) "`r`n"
	ini .= "mean=" nxTrJoin(k["mean"]) "`r`n"
	ini .= "std=" nxTrJoin(k["std"]) "`r`n"
	ini .= "weights=" nxTrJoin(k["weights"]) "`r`n"
	ini .= "bias=" Format("{:.5f}", k["bias"]) "`r`n"
	ini .= "minProb=" Format("{:.3f}", k["minProb"]) "`r`n"
	ini .= "tpr=" Format("{:.4f}", k["tpr"]) "`r`n"
	ini .= "fpr=" Format("{:.4f}", k["fpr"]) "`r`n"
	ini .= "hardAcc=" Format("{:.4f}", k["hardAcc"]) "`r`n`r`n"
}

try {
	if !DirExist(A_ScriptDir "\..\lib")
		DirCreate(A_ScriptDir "\..\lib")
	f := FileOpen(outPath, "w", "UTF-8")
	f.Write(ini)
	f.Close()
} catch as e {
	; no console output: the macro starts this script with RunWait / Hide
	ExitApp 1
}
ExitApp 0
