/*
Nexa Macro - Nexa Vision helpers (AI screen reading with the Windows OCR engine)

This file is part of Nexa Macro. Our source code will always be open and available.

Nexa Macro is free software: you can redistribute it and/or modify it under the terms of the GNU General Public License as published by the Free Software Foundation,
either version 3 of the License, or (at your option) any later version.

Nexa Macro is distributed in the hope that it will be useful, but WITHOUT ANY WARRANTY; without even the implied warranty of MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See the GNU General Public License for more details.

You should have received a copy of the GNU General Public License along with Nexa Macro (see LICENSE.md). If not, see <https://www.gnu.org/licenses/>.
*/
; nm_VisionInit() and nm_OCRRead() are in nm_OCRCore.ahk (included through Roblox.ahk).

; Reads the text in a GDI+ bitmap. Returns an OCR result object (Text, Lines, Words) or 0.
nm_VisionRead(pBitmap) {
	return nm_OCRRead(pBitmap)
}

; Returns 1 when the bitmap shows the BSS "make honey / collect pollen" hive prompt (AI vision fallback for nm_ConfirmAtHive).
nm_VisionConfirmHive(pBitmap) {
	if !(res := nm_VisionRead(pBitmap))
		return 0
	return RegExMatch(res.Text, "i)\b(?:make\s+hone?y?|honey\W+collect|collect\s+pollen\s+from\s+flowers?)\b") ? 1 : 0
}

; Reads the Roblox screen and shows the text in the Nexa tab. If Roblox is not open, reads the whole screen.
nm_VisionScan(*) {
	global MainGui, windowX, windowY, windowWidth, windowHeight
	if !IsSet(MainGui) || !IsObject(MainGui)
		return 0
	MainGui["VisionResult"].Value := "Scanning the screen..."
	hwnd := GetRobloxHWND()
	note := ""
	if hwnd {
		try ActivateRoblox()
		GetRobloxClientPos(hwnd)
		if (windowWidth < 50 || windowHeight < 50) {
			MainGui["VisionResult"].Value := "The Roblox window is too small or not visible."
			return 0
		}
		x := windowX, y := windowY, w := windowWidth, h := windowHeight
	} else {
		x := 0, y := 0, w := A_ScreenWidth, h := A_ScreenHeight
		note := "(Roblox window not found - scanned the full screen.)`n`n"
	}
	if !nm_VisionInit() {
		MainGui["VisionResult"].Value := "Nexa Vision needs a Windows OCR language pack.`n`nInstall one in Windows Settings > Time & language > Language & region > Add a language, then try again."
		return 0
	}
	pBMScreen := Gdip_BitmapFromScreen(x "|" y "|" w "|" h)
	res := nm_VisionRead(pBMScreen)
	Gdip_DisposeImage(pBMScreen)
	text := res ? Trim(res.Text) : ""
	if (text = "")
		text := "(no text found on the screen)"
	if (StrLen(text) > 4000)
		text := SubStr(text, 1, 4000) "`n..."
	MainGui["VisionResult"].Value := note text
	try nm_setStatus("Vision", "Screen scanned (" StrLen(text) " characters)")
	return 1
}

; AI screen check used when the macro is stuck in a reset loop.
; Reads the Roblox screen, logs what is visible, and clicks a Reconnect/Rejoin/Retry button in the middle of the screen if one is shown.
nm_VisionStuckRecovery() {
	global windowX, windowY, windowWidth, windowHeight
	static lastTry := 0
	if (A_TickCount - lastTry < 20000)
		return 0
	lastTry := A_TickCount
	hwnd := GetRobloxHWND()
	if !hwnd || !nm_VisionInit()
		return 0
	GetRobloxClientPos(hwnd)
	if (windowWidth < 50 || windowHeight < 50)
		return 0
	pBMScreen := Gdip_BitmapFromScreen(windowX "|" windowY "|" windowWidth "|" windowHeight)
	res := nm_VisionRead(pBMScreen)
	Gdip_DisposeImage(pBMScreen)
	if !res
		return 0
	text := Trim(res.Text)
	target := ""
	for line in res.Lines {
		for word in line.Words {
			if RegExMatch(word.Text, "i)^(reconnect|rejoin|retry)$") {
				cx := word.X + word.Width / 2, cy := word.Y + word.Height / 2
				if (cx > windowWidth * 0.25 && cx < windowWidth * 0.75 && cy > windowHeight * 0.15 && cy < windowHeight * 0.9) {
					target := {x: cx, y: cy, text: word.Text}
					break 2
				}
			}
		}
	}
	excerpt := StrReplace(StrReplace(text, "`r", ""), "`n", " | ")
	if (StrLen(excerpt) > 140)
		excerpt := SubStr(excerpt, 1, 140) "..."
	if (excerpt != "")
		try nm_setStatus("Vision", "Screen shows: " excerpt)
	if IsObject(target) {
		ActivateRoblox()
		Click windowX + Round(target.x) " " windowY + Round(target.y)
		try nm_setStatus("Vision", "Clicked '" target.text "' on the game screen")
		return 1
	}
	return 0
}
