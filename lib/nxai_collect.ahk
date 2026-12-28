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
;
; v2.2.0 token-to-token priority:
;   - nxC_Chase() runs one chase toward the best visible token (used by both collectors).
;   - NxAI_CollectTokens() keeps its old job: one chase, one token.
;   - NxAI_CollectTokenChain() walks from token to token: after a token is reached it looks
;     for the next visible token at once (the reached spot is ignored for that look) and
;     walks to it, until no token is visible, the field leash stops it, or the token limit /
;     total time budget is reached. The NxAI-Sweep watch and the gather loop use the chain
;     so tokens are collected back to back before the sweep or the walk pattern goes on.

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

; One chase toward the best visible wild token. Stops when on top of the token (reached),
; when no token is visible for 3 looks, when the field leash stops it, or when the time /
; move budget ends (8 moves). ignore (optional) = Array of {x, y} screen spots to skip for
; this chase (the chain passes the token it just reached).
; Returns {moves, reached, leftField, gaveUp, noScreen, tokX, tokY, type, text}.
nxC_Chase(maxMs, moveFn, fieldName, ignore := "") {
	r := {moves: 0, reached: 0, leftField: 0, gaveUp: 0, noScreen: 0, tokX: 0, tokY: 0, type: "", text: ""}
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
			r.noScreen := 1, r.text := "No Roblox screen to scan"
			break
		}
		W := dib["w"], H := dib["h"]
		tok := NxAI_BestTokenMem(dib["bits"], W, H, dib["stride"], ignore)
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
			r.text := "Stopped: left the field while chasing a token"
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
			if (still >= 2) {
				r.reached := 1
				r.text := "On top of " (tok.HasProp("type") ? tok.type : "token") " token"
				break
			}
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
	r.moves := moves, r.type := lastType, r.leftField := leftField ? 1 : 0
	if IsObject(lastTok)
		r.tokX := lastTok.x, r.tokY := lastTok.y
	if (leftField)
		return r
	if (r.reached)
		return r
	; Could not reach the token: do not chase this screen spot again for a while. (A short
	; chain slice can end on the deadline for a token that is still reachable, so only
	; chases with at least 1.5 s mark a dud.)
	if (IsObject(lastTok) && moves >= 4 && (A_TickCount >= deadline || moves >= 8)) {
		r.gaveUp := 1
		if (maxMs >= 1500)
			try NxAI_TokenDudAdd(lastTok)
	}
	; The token was seen and made closer, then vanished: most often it was collected by touch.
	if (IsObject(lastTok) && moves > 0 && !r.gaveUp)
		r.reached := 1
	if (moves > 0)
		r.text := "Moved to " (lastType != "" ? lastType : "token") " (" moves " moves)"
	return r
}

; Walks to the best token on the screen and stops when close or when the time budget ends.
; maxMs   = time budget in ms (default 12000)
; moveFn  = optional function object to use instead of NxAI_MoveBurst (for tests)
; fieldName = field being farmed (optional); when the field colour disappears from the screen
;             for 2 looks (4 when the run did not start on the field) the run stops instead of
;             chasing a token far off the field. The sweep then walks back and recalibrates.
; Returns 1 when at least one move was made, else 0. Never throws.
NxAI_CollectTokens(maxMs := 12000, moveFn := 0, fieldName := "") {
	global NxAI_LastCollectText, NxAI_LastError
	NxAI_LastError := ""
	NxAI_LastCollectText := ""
	try {
		if !NxAI_Enabled()
			return 0
		r := nxC_Chase(maxMs, moveFn, fieldName)
		NxAI_LastCollectText := r.text
		if (r.leftField) {
			try NxAI_Log("NxAI token run stopped: left the field")
			return (r.moves > 0) ? 1 : 0
		}
		if (r.moves > 0) {
			try NxAI_Log("NxAI token run: " r.moves " moves")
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

; Token-to-token auto-collect (v2.2.0): walks to a token, then at once looks for the next
; visible token and walks to it, until no token is visible, the field leash stops it, or the
; token limit (maxTokens) / total time budget (maxMs) is reached. The screen spot of the
; token just reached is ignored for the next look, so a token that is still fading out is
; not counted twice. Each chase that reaches a token is counted in NxAI_LastChainTokens (one
; chase can also pick up more tokens on the way while they stay on screen).
; Returns 1 when at least one token was reached or moved to, else 0. Never throws.
NxAI_CollectTokenChain(maxMs := 9000, moveFn := 0, fieldName := "", maxTokens := 6) {
	global NxAI_LastCollectText, NxAI_LastError, NxAI_LastChainTokens
	NxAI_LastError := ""
	NxAI_LastCollectText := ""
	NxAI_LastChainTokens := 0
	try {
		if !NxAI_Enabled()
			return 0
		deadline := A_TickCount + maxMs
		nMax := Max(1, Integer(maxTokens))
		totalMoves := 0, tokens := 0, lastType := "", leftField := 0, noScreen := 0
		ignore := []
		Loop nMax {
			remain := deadline - A_TickCount
			if (remain < 500)
				break
			r := nxC_Chase(remain, moveFn, fieldName, ignore)
			totalMoves += r.moves
			if (r.type != "")
				lastType := r.type
			if (r.noScreen) {
				noScreen := 1
				NxAI_LastCollectText := r.text
				break
			}
			if (r.leftField) {
				leftField := 1
				break
			}
			if (r.reached) {
				tokens += 1
				; Ignore the reached spot for the next look: the token can stay on screen
				; for a few frames while the game removes it.
				ignore.Push({x: r.tokX, y: r.tokY})
				if (ignore.Length > 8)
					ignore.RemoveAt(1)
				Sleep 80
				continue
			}
			; Gave up on a token that is still visible, or there was no token to start with.
			if (r.gaveUp || r.moves = 0)
				break
			; Token vanished mid-chase without a "reached" count: look for the next token.
		}
		NxAI_LastChainTokens := tokens
		if leftField {
			NxAI_LastCollectText := "Stopped: left the field while chasing a token"
			try NxAI_Log("NxAI token chain stopped: left the field")
			return (tokens > 0 || totalMoves > 0) ? 1 : 0
		}
		if (tokens > 0) {
			NxAI_LastCollectText := "Collected " tokens " token" (tokens > 1 ? "s" : "") " (" totalMoves " moves)"
			try NxAI_Log("NxAI token chain: " tokens " tokens, " totalMoves " moves")
			return 1
		}
		if (totalMoves > 0) {
			NxAI_LastCollectText := "Moved to " (lastType != "" ? lastType : "token") " (" totalMoves " moves)"
			try NxAI_Log("NxAI token chain: " totalMoves " moves")
			return 1
		}
		if (!noScreen && NxAI_LastCollectText = "")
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
