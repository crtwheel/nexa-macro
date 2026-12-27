/*
Nexa Macro - shared OCR core (Windows OCR): Nexa Vision init/read and GUI offset fallback

This file is part of Nexa Macro. Our source code will always be open and available.

Nexa Macro is free software: you can redistribute it and/or modify it under the terms of the GNU General Public License as published by the Free Software Foundation,
either version 3 of the License, or (at your option) any later version.

Nexa Macro is distributed in the hope that it will be useful, but WITHOUT ANY WARRANTY; without even the implied warranty of MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See the GNU General Public License for more details.

You should have received a copy of the GNU General Public License along with Nexa Macro (see LICENSE.md). If not, see <https://www.gnu.org/licenses/>.
*/
#Include "%A_LineFile%\..\OCR.ahk"

; Initialises the Windows OCR engine (once). Returns the engine object, or 0 when OCR is not available.
nm_VisionInit() {
	static engine := "", tried := 0
	if (engine !== "")
		return engine
	if tried
		return 0
	tried := 1
	try {
		if !OCR.HasOwnProp("Factory")
			OCR.Init()
		ptr := 0
		ComCall(OCR.VTable.get_AvailableRecognizerLanguages, OCR.Factory.Ptr, "ptr*", &ptr)
		langs := OCR.IVectorView(ptr)
		tag := ""
		static nonLatin := ["ar-SA","bg-BG","el-GR","ja-JP","ko-KR","ru-RU","sr-Cyrl-RS","zh-CN","zh-HK","zh-TW","he-IL","fa-IR","th-TH","hi-IN","uk-UA"]
		loop langs.Length {
			lptr := langs[A_Index - 1]
			lang := OCR.ILanguage.FromPtr(lptr)
			t := ""
			try t := lang.TagLanguage
			if (t = "")
				continue
			if (InStr(t, "en-") = 1) {
				tag := t
				break
			}
			latin := 1
			for nl in nonLatin {
				if (t = nl)
					latin := 0
			}
			if (latin && tag = "")
				tag := t
		}
		eng := (tag != "") ? OCR(tag) : OCR()
		if IsObject(eng)
			engine := eng
		else
			engine := 0
	} catch {
		engine := 0
	}
	return engine
}

; Reads the text in a GDI+ bitmap. Returns an OCR result object (Text, Lines, Words) or 0.
nm_OCRRead(pBitmap) {
	engine := nm_VisionInit()
	if !engine
		return 0
	try {
		return engine.ReadFromGpBitmap(pBitmap)
	} catch {
		return 0
	}
}

; Finds the "Pollen" or "Honey" label in the OCR result of the top strip and returns its top Y minus 14 (scaled back by divisor).
; Returns -1 when no label is found.
nm_OCRTopBarOffset(res, scale := 1) {
	honey := -1
	for line in res.Lines {
		for word in line.Words {
			if RegExMatch(word.Text, "i)^pollen\W*$") {
				y := Round(word.Y / scale) - 14
				return (y < 0) ? 0 : y
			}
			if (honey < 0 && RegExMatch(word.Text, "i)^honey\W*$")) {
				honey := Round(word.Y / scale) - 14
				if (honey < 0)
					honey := 0
			}
		}
	}
	return honey
}

; Finds the in-game GUI y-offset from the top bar ("Honey" / "Pollen") with Windows OCR.
; Used by GetYOffset when the "toppollen" bitmap does not match (new Roblox font or layout).
; Returns the offset, or -1 when it cannot be detected.
nm_GetYOffsetByOCR() {
	global windowX, windowY, windowWidth
	if !nm_VisionInit() || (windowWidth < 200)
		return -1
	half := Min(300, windowWidth // 2)
	pBM := Gdip_BitmapFromScreen(windowX + windowWidth // 2 - half "|" windowY "|" half * 2 "|150")
	if !pBM
		return -1
	off := -1
	res := nm_OCRRead(pBM)
	if IsObject(res)
		off := nm_OCRTopBarOffset(res)
	if (off < 0) {
		; small text can be hard for OCR: try again with the strip enlarged 2x
		pBM2 := Gdip_ResizeBitmap(pBM, half * 4, 300, 7)
		if pBM2 {
			res2 := nm_OCRRead(pBM2)
			if IsObject(res2)
				off := nm_OCRTopBarOffset(res2, 2)
			Gdip_DisposeImage(pBM2)
		}
	}
	Gdip_DisposeImage(pBM)
	return off
}
