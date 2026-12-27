/*
Nexa Macro - NxAI token auto-collect (visual servoing with screen and movement keys)

This file is part of Nexa Macro. Our source code will always be open and available.

Nexa Macro is free software: you can redistribute it and/or modify it under the terms of the GNU General Public License as published by the Free Software Foundation,
either version 3 of the License, or (at your option) any later version.

Nexa Macro is distributed in the hope that it will be useful, but WITHOUT ANY WARRANTY; without even the implied warranty of MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See the GNU General Public License for more details.

You should have received a copy of the GNU General Public License along with Nexa Macro (see LICENSE.md). If not, see <https://www.gnu.org/licenses/>.
*/

; NxAI token auto-collect
; ------------------------
; While the gather pattern is paused (main script sends F16 to the walk script), the macro
; reads the screen, asks NxAI_BestToken() for the best wild token, presses the movement keys
; toward it for a short burst, and repeats until the token is reached or the time budget ends.
; No memory reading: only screen capture + keyboard.

; Returns the movement key from the main script globals, or a default when it is not set (tests).
NxAI_Key(name, default) {
	global LeftKey, RightKey, FwdKey, BackKey
	switch name, false {
		case "LeftKey":
			return (IsSet(LeftKey) && LeftKey != "") ? LeftKey : default
		case "RightKey":
			return (IsSet(RightKey) && RightKey != "") ? RightKey : default
		case "FwdKey":
			return (IsSet(FwdKey) && FwdKey != "") ? FwdKey : default
		case "BackKey":
			return (IsSet(BackKey) && BackKey != "") ? BackKey : default
	}
	return default
}

; Turns the pixel delta from the player to the token into movement keys.
; dx = token.x - playerX, dy = token.y - playerY (client pixels, y grows downward).
; The camera faces the field (like Nexa patterns), so screen up = forward, down = back, left/right = strafe.
; Returns Map("h", key or "", "v", key or "", "moving", 1/0).
NxAI_KeysForDelta(dx, dy, eyePx) {
	k := Map("h", "", "v", "", "moving", 0)
	if (Abs(dx) > eyePx)
		k["h"] := (dx < 0) ? NxAI_Key("LeftKey", "a") : NxAI_Key("RightKey", "d")
	if (Abs(dy) > eyePx)
		k["v"] := (dy < 0) ? NxAI_Key("FwdKey", "w") : NxAI_Key("BackKey", "s")
	k["moving"] := (k["h"] != "" || k["v"] != "") ? 1 : 0
	return k
}

; Key hold time for one step toward a token: bigger distance = longer step, clamped to 70..320 ms.
NxAI_BurstMs(dx, dy, W) {
	if (W <= 0)
		W := 1920
	v := Round(Max(Abs(dx), Abs(dy)) / W * 900)
	return (v < 70) ? 70 : (v > 320) ? 320 : v
}

; Holds the given keys for ms milliseconds, then releases them.
NxAI_MoveBurst(hKey, vKey, ms) {
	if (hKey = "" && vKey = "")
		return 0
	if (hKey != "")
		Send "{" hKey " down}"
	if (vKey != "")
		Send "{" vKey " down}"
	Sleep ms
	if (hKey != "")
		Send "{" hKey " up}"
	if (vKey != "")
		Send "{" vKey " up}"
	Sleep 50
	return 1
}

; Walks to the best token on the screen and stops when close or when the time budget ends.
; maxMs   = time budget in ms (default 12000)
; moveFn  = optional function object to use instead of NxAI_MoveBurst (for tests)
; fieldName = field being farmed (optional); when the field colour disappears from the screen
;             for 2 looks (4 when the run did not start on the field) the run stops instead of
;             chasing a token far off the field. The sweep then walks back and recalibrates.
; Returns 1 when at least one move was made, else 0. Never throws.
NxAI_CollectTokens(maxMs := 12000, moveFn := 0, fieldName := "") {
	global NxAI_LastCollectText, NxAI_LastW, NxAI_LastH, NxAI_LastError
	NxAI_LastError := ""
	NxAI_LastCollectText := ""
	try {
		if !NxAI_Enabled()
			return 0
		deadline := A_TickCount + maxMs
		moves := 0, misses := 0, still := 0, lastType := "", lastTok := ""
		startedOnField := -1, offStreak := 0, leftField := 0
		playerYFrac := Number(NxAI_Model("scoring", "playerYFrac", 0.56))
		if (playerYFrac <= 0 || playerYFrac >= 1)
			playerYFrac := 0.56
		Loop {
			if (moves >= 8 || A_TickCount >= deadline)
				break
			; v1.7.0: one fast grab into the reusable DIB buffer feeds both the token scan and the
			; field leash (no 8 MB bitmap allocation per look).
			dib := 0
			try dib := NxAI_ClientDib()
			if !IsObject(dib) {
				NxAI_LastCollectText := "No Roblox screen to scan"
				break
			}
			W := dib["w"], H := dib["h"]
			tok := NxAI_BestTokenMem(dib["bits"], W, H, dib["stride"])
			; Field leash: never chase a token far off the field. Fast sensor instead of the full
			; report scan (same near/coverage regions, about 8x fewer pixel reads).
			try {
				fsen := NxAI_SweepSenseMem(dib["bits"], W, H, dib["stride"], fieldName)
				fOn := (IsObject(fsen) && Max(fsen.near + 0, fsen.cov + 0) >= 0.02) ? 1 : 0
				if (startedOnField < 0)
					startedOnField := fOn
				if (fOn = 0)
					offStreak += 1
				else
					offStreak := 0
				limit := (startedOnField = 1) ? 2 : 4
				if (offStreak >= limit && moves >= 1) {
					leftField := 1
					if IsObject(tok) {
						try NxAI_TokenDudAdd(tok)
					} else if IsObject(lastTok) {
						try NxAI_TokenDudAdd(lastTok)
					}
				}
			} catch {
			}
			if leftField {
				NxAI_LastCollectText := "Stopped: left the field while chasing a token"
				break
			}
			if !IsObject(tok) {
				misses += 1
				if (misses >= 3)
					break
				Sleep 120
				continue
			}
			lastType := (tok.HasProp("type") && tok.type != "") ? tok.type : "token"
			lastTok := tok
			playerX := W / 2, playerY := H * playerYFrac
			eyePx := Max(14, W * 0.045)
			dx := tok.x - playerX, dy := tok.y - playerY
			k := NxAI_KeysForDelta(dx, dy, eyePx)
			if !k["moving"] {
				still += 1
				NxAI_LastCollectText := "On top of " (tok.HasProp("type") ? tok.type : "token") " token"
				if (still >= 2)
					break
				Sleep 120
				continue
			}
			still := 0
			ms := NxAI_BurstMs(dx, dy, W)
			if IsObject(moveFn) {
				moveFn.Call(k["h"], k["v"], ms)
			} else if !NxAI_MoveBurst(k["h"], k["v"], ms) {
				break
			}
			moves += 1
			misses := 0
			; NxAI_MoveBurst already waits 50 ms after releasing the keys for the next frame.
		}
		if (leftField) {
			try NxAI_Log("NxAI token run stopped: left the field")
			return (moves > 0) ? 1 : 0
		}
		if (IsObject(lastTok) && moves >= 4 && (A_TickCount >= deadline || moves >= 8))
			try NxAI_TokenDudAdd(lastTok) ; could not reach it: do not chase this spot again for a while
		if (moves > 0) {
			NxAI_LastCollectText := "Moved to " (lastType != "" ? lastType : "token") " (" moves " moves)"
			try NxAI_Log("NxAI token run: " moves " moves")
			return 1
		}
		if (NxAI_LastCollectText = "")
			NxAI_LastCollectText := "No token on screen"
		return 0
	} catch as e {
		NxAI_LastError := e.Message " (" e.What " line " e.Line ")"
		return 0
	}
}

; Short text for the GUI / status log about the last NxAI_CollectTokens() run.
NxAI_CollectStatus() {
	global NxAI_LastCollectText
	return IsSet(NxAI_LastCollectText) ? NxAI_LastCollectText : ""
}
