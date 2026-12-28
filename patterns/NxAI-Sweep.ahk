; Nexa Macro - NxAI-Sweep pattern (closed-loop full-field sweep with NxAI screen watch)
; This file is part of Nexa Macro, licensed under GPL-3.0 (see LICENSE.md).
;
; The AI watch (lib\nxai_sweep.ahk) runs inside the walk script. It watches the flowers
; around the player and covers the whole field:
;   - at gather start it measures both real field axes (relative edge detection with a
;     second-capture check and adaptive back-off), then uses the longer axis for stripes;
;   - every stripe tile and every side-step tile is guarded, side edges flip the side-step
;     direction, and the corner is covered lane by lane;
;   - every look it checks the screen with a fast sensor (reusable screen buffer, 1,550 samples
;     instead of the 4,800-sample report scan) and moves 3 tiles per look (cruiseTiles) inside
;     the field (1 tile near the measured edge or when the flower signal weakens);
;   - at most every tokenMinMs (default 0.5 s, not on every look) it runs a token check for
;     wild tokens: first a cheap colour prescan, then the full token scan only when the prescan
;     finds token-coloured pixels. A found token starts a token-to-token chain: the watch
;     walks to it, then to the next visible token, and so on (up to tokenChainMax tokens /
;     tokenChainMs budget), then the edges are measured again from the new spot and the sweep
;     goes on;
;   - if the colour sensor cannot see the field edges, it undoes its short calibration
;     moves and tries nearby spots (3 tiles forward, back, left, right) before it stops the
;     cycle (no blind table walk into walls). After two failed starts in a row it writes
;     settings\xai_sweep_stop.flag; the main gather loop then stops that gather cycle and
;     resets for a fresh travel to the field. When the bag is full it walks back to the
;     hive, then resets before the next gather cycle.
; v3.0.0: the sweep brain is trained on the real field shapes researched from the community
; wiki (lib\nxai_knowledge.ini); the watch and its fixed-rule fallback are unchanged.
; If the watch is off (or the NxAI files are missing), the old open-loop sweep below runs.
;
; nxSweepLen  = planned stripe length in tiles (search limit for the edge calibration)
; nxSweepStep = sideways step in tiles between stripes (set by NxAI Field View)
; When not set: length = 8 * size, step = 2 * size (size: XS 0.25, S 0.5, M 1, L 1.5, XL 2).
lenBase := (IsSet(nxSweepLen) && nxSweepLen > 0) ? nxSweepLen : 8 * size
step := (IsSet(nxSweepStep) && nxSweepStep > 0) ? nxSweepStep : 2 * size
handled := -1
	try {
		if NxAI_SweepStart(IsSet(FieldName) ? FieldName : "", TCFBKey, AFCFBKey, TCLRKey, AFCLRKey, lenBase, step, IsSet(FieldSprinklerLoc) ? FieldSprinklerLoc : "") {
			handled := 0 ; watch is active: an error must stop, not run the open-loop fallback
			handled := NxAI_SweepRun(reps, lenBase, step)
		}
	} catch as e {
		; never stay silent: the walk script has no status log, so record the error in the sweep log
		try FileAppend FormatTime(, "MM-dd HH:mm:ss") " pattern error: " e.Message " (line " e.Line ")`r`n", A_WorkingDir "\settings\nxai_sweep.log", "UTF-8"
	}
if (handled = -1) {
	loop reps {
		send "{" TCFBKey " down}"
		Walk(lenBase)
		send "{" TCFBKey " up}"
		send "{" TCLRKey " down}"
		Walk(step)
		send "{" TCLRKey " up}"
		send "{" AFCFBKey " down}"
		Walk(lenBase)
		send "{" AFCFBKey " up}"
		send "{" TCLRKey " down}"
		Walk(step)
		send "{" TCLRKey " up}"
	}
}
