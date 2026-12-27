/*
Nexa Macro - NxAI core: model access, settings, screen capture and pixel helpers

NxAI is Nexa Macro's local Bee Swarm Simulator vision engine. It runs on the CPU with
the Windows OCR engine and a small INI model file (lib\nxai_model.ini, a few KB).
It needs no GPU, no download and no external program. The core works offline; auto
research (lib\nxai_research.ahk) uses the internet by default every 7 days.

This file is part of Nexa Macro. Our source code will always be open and available.

Nexa Macro is free software: you can redistribute it and/or modify it under the terms of the GNU General Public License as published by the Free Software Foundation,
either version 3 of the License, or (at your option) any later version.

Nexa Macro is distributed in the hope that it will be useful, but WITHOUT ANY WARRANTY; without even the implied warranty of MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See the GNU General Public License for more details.

You should have received a copy of the GNU General Public License along with Nexa Macro (see LICENSE.md). If not, see <https://www.gnu.org/licenses/>.
*/

NxAI_ConfigPath() => A_WorkingDir "\settings\nxai_config.ini"
NxAI_ModelPath() => A_WorkingDir "\lib\nxai_model.ini"

; Parses one section of an INI file into a Map (keys keep their case, lookups are case-insensitive).
; Lines starting with ; or # are comments. Returns an empty Map when the file or section is missing.
NxAI_IniSection(path, section) {
	m := Map()
	m.CaseSense := "Off"
	try {
		if !FileExist(path)
			return m
		txt := FileRead(path, "UTF-8")
	} catch {
		return m
	}
	inSection := 0, want := Trim(section)
	for rawLine in StrSplit(txt, "`n", "`r") {
		line := Trim(rawLine)
		if (line = "") || (SubStr(line, 1, 1) = ";") || (SubStr(line, 1, 1) = "#")
			continue
		if (SubStr(line, 1, 1) = "[") {
			close := InStr(line, "]")
			name := (close > 2) ? Trim(SubStr(line, 2, close - 2)) : ""
			inSection := (name = want) ? 1 : 0
			continue
		}
		if !inSection
			continue
		if (p := InStr(line, "=")) {
			k := Trim(SubStr(line, 1, p - 1))
			v := Trim(SubStr(line, p + 1))
			if (k != "")
				m[k] := v
		}
	}
	return m
}

; Initialises NxAI (once). Creates settings\nxai_config.ini with default values when it is missing.
; Returns 1 when NxAI is ready, 0 otherwise.
NxAI_Init() {
	static ready := ""
	if (ready !== "")
		return ready
	ready := 0
	try {
		if !DirExist(A_WorkingDir "\settings")
			DirCreate(A_WorkingDir "\settings")
		cfg := NxAI_ConfigPath()
		if !FileExist(cfg) {
			defaults := Map("Enabled", "1"
				, "FieldView", "1"
				, "SweepWatch", "1"
				, "CollectTokens", "1"
				, "KindHoney", "1"
				, "KindTreat", "1"
				, "MinScore", "20"
				, "TokenScanMs", "1500"
				, "CollectMs", "12000")
			modelDefaults := NxAI_IniSection(NxAI_ModelPath(), "config_defaults")
			for k, v in modelDefaults
				defaults[k] := v
			for k, v in defaults {
				try IniWrite v, cfg, "NxAI", k
			}
		}
		ready := 1
	} catch {
		ready := 1 ; still usable: NxAI_Get falls back to defaults
	}
	return ready
}

; Reads a NxAI setting from settings\nxai_config.ini [NxAI]. Returns default when missing.
NxAI_Get(key, default := "") {
	if !NxAI_Init()
		return default
	cfg := NxAI_ConfigPath()
	if !FileExist(cfg)
		return default
	try {
		v := IniRead(cfg, "NxAI", key, default)
		return (v = "") ? default : v
	} catch {
		return default
	}
}

; Writes a NxAI setting into settings\nxai_config.ini [NxAI]. Returns 1 on success.
NxAI_Set(key, value) {
	try {
		if !DirExist(A_WorkingDir "\settings")
			DirCreate(A_WorkingDir "\settings")
		IniWrite value, NxAI_ConfigPath(), "NxAI", key
		return 1
	} catch {
		return 0
	}
}

; Reads a value from the NxAI model file lib\nxai_model.ini.
NxAI_Model(section, key, default := "") {
	path := NxAI_ModelPath()
	if !FileExist(path)
		return default
	try {
		v := IniRead(path, section, key, default)
		return (v = "") ? default : v
	} catch {
		return default
	}
}

; Returns a Map: lowercase field name -> raw "w,h,color,zone,arriveX,arriveY" string. Cached.
NxAI_Fields() {
	static cache := ""
	if IsObject(cache)
		return cache
	m := Map(), m.CaseSense := "Off"
	sec := NxAI_IniSection(NxAI_ModelPath(), "fields")
	for k, v in sec
		m[StrLower(k)] := v
	return cache := m
}

; Case-insensitive lookup of a field in the model. Returns a Map or "" when unknown.
; Falls back to the researched wiki field table (lib\nxai_knowledge.ini [fieldinfo]) for
; fields that are not in the model table (for example Ant or the brick fields).
; Map keys: name, w, h, color, zone, arriveX, arriveY (wiki fallback adds flowers, nectar,
; wikiOnly, source).
NxAI_FieldInfo(fieldName) {
	name := Trim(fieldName)
	if (name = "")
		return ""
	sec := NxAI_IniSection(NxAI_ModelPath(), "fields")
	canonical := "", raw := ""
	for k, v in sec {
		if (StrLower(k) = StrLower(name)) {
			canonical := k, raw := v
			break
		}
	}
	if (raw = "") {
		try {
			kb := NxAI_KnowledgeFieldInfo(name)
			if IsObject(kb)
				return kb
		} catch {
		}
		return ""
	}
	parts := StrSplit(raw, ",")
	if (parts.Length < 4)
		return ""
	info := Map("name", canonical
		, "w", Integer(Trim(parts[1]))
		, "h", Integer(Trim(parts[2]))
		, "color", Trim(parts[3])
		, "zone", (parts.Length >= 4 ? Integer(Trim(parts[4])) : 0)
		, "arriveX", (parts.Length >= 5 ? Integer(Trim(parts[5])) : 0)
		, "arriveY", (parts.Length >= 6 ? Integer(Trim(parts[6])) : 0))
	return info
}

; Converts RGB (0..255) to HSV: h 0..360, s 0..100, v 0..100.
NxAI_RGBToHSV(r, g, b, &h, &s, &v) {
	rf := r / 255, gf := g / 255, bf := b / 255
	mx := Max(rf, gf, bf), mn := Min(rf, gf, bf), d := mx - mn
	v := mx * 100
	s := (mx = 0) ? 0 : (d / mx) * 100
	if (d = 0)
		h := 0
	else if (mx = rf)
		h := 60 * Mod((gf - bf) / d, 6)
	else if (mx = gf)
		h := 60 * ((bf - rf) / d + 2)
	else
		h := 60 * ((rf - gf) / d + 4)
	if (h < 0)
		h += 360
}

; Captures the full Roblox client area into a GDI+ bitmap (caller disposes it).
; Returns 0 when Roblox is not open or the window is too small.
; On success sets NxAI_LastX / NxAI_LastY / NxAI_LastW / NxAI_LastH (client rectangle).
NxAI_ClientCapture() {
	global windowX, windowY, windowWidth, windowHeight
	global NxAI_LastX, NxAI_LastY, NxAI_LastW, NxAI_LastH
	try {
		hwnd := GetRobloxHWND()
		if !hwnd
			return 0
		GetRobloxClientPos(hwnd)
		if (windowWidth < 50 || windowHeight < 50)
			return 0
		bm := Gdip_BitmapFromScreen(windowX "|" windowY "|" windowWidth "|" windowHeight)
		if !bm || (bm = -1) || (bm = -2)
			return 0
		NxAI_LastX := windowX, NxAI_LastY := windowY, NxAI_LastW := windowWidth, NxAI_LastH := windowHeight
		return bm
	} catch {
		return 0
	}
}

; ---------------------------------------------------------------------------
; Fast client screen buffer (v1.7.0)
; A reusable top-down 32-bit DIB that the screen is copied into with one BitBlt. Unlike
; NxAI_ClientCapture it does not allocate a new 8 MB bitmap every look, so the sweep watch and
; the token prescan can read pixels straight from memory. The pixel layout is the same as a
; locked GDI+ bitmap (B, G, R, A bytes; stride in bytes), so the same scanners work on both.
; ---------------------------------------------------------------------------

; Creates a DIB buffer Map {hwnd, w, h, stride, bits, hdc, hbm, obm} or "" on failure.
NxAI_DibCreate(w, h, hwnd := 0) {
	hdc := DllCall("CreateCompatibleDC", "Ptr", 0, "Ptr")
	if !hdc
		return ""
	bi := Buffer(40, 0)
	NumPut("UInt", 40, bi, 0)     ; biSize
	NumPut("Int", w, bi, 4)       ; biWidth
	NumPut("Int", -h, bi, 8)      ; biHeight (negative = top-down rows)
	NumPut("UShort", 1, bi, 12)   ; biPlanes
	NumPut("UShort", 32, bi, 14)  ; biBitCount
	NumPut("UInt", 0, bi, 16)     ; biCompression = BI_RGB
	bits := 0
	hbm := DllCall("CreateDIBSection", "Ptr", hdc, "Ptr", bi, "UInt", 0, "Ptr*", &bits := 0, "Ptr", 0, "UInt", 0, "Ptr")
	if !hbm || !bits {
		if hbm
			DllCall("DeleteObject", "Ptr", hbm)
		DllCall("DeleteDC", "Ptr", hdc)
		return ""
	}
	obm := DllCall("SelectObject", "Ptr", hdc, "Ptr", hbm, "Ptr")
	return Map("hwnd", hwnd, "w", w, "h", h, "stride", w * 4, "bits", bits, "hdc", hdc, "hbm", hbm, "obm", obm)
}

; Frees a DIB buffer from NxAI_DibCreate. Never throws.
NxAI_DibFree(dib) {
	try {
		if IsObject(dib) && (dib is Map) && dib.Has("hdc") {
			if dib["obm"]
				DllCall("SelectObject", "Ptr", dib["hdc"], "Ptr", dib["obm"])
			if dib["hbm"]
				DllCall("DeleteObject", "Ptr", dib["hbm"])
			if dib["hdc"]
				DllCall("DeleteDC", "Ptr", dib["hdc"])
			dib["hdc"] := 0, dib["hbm"] := 0, dib["obm"] := 0, dib["bits"] := 0
		}
	} catch {
	}
}

; Last reason a reusable-buffer grab failed ("" after a good grab). Read by the sweep log.
NxAI_LastCaptureErr := ""

; Copies the screen rectangle (x, y, w, h) into one reusable DIB per window handle.
; The buffer is recreated when the size changes. Returns the buffer Map or "" on failure.
NxAI_ScreenDib(hwnd, x, y, w, h) {
	static cur := ""
	global NxAI_LastCaptureErr
	if (w < 50 || h < 50)
		return NxAI_LastCaptureErr := "client too small " w "x" h
	if !(IsObject(cur) && cur["hwnd"] = hwnd && cur["w"] = w && cur["h"] = h) {
		if IsObject(cur)
			NxAI_DibFree(cur)
		cur := NxAI_DibCreate(w, h, hwnd)
		if !IsObject(cur)
			return NxAI_LastCaptureErr := "DIB create failed"
	}
	hdcScreen := DllCall("GetDC", "Ptr", 0, "Ptr")
	if !hdcScreen
		return NxAI_LastCaptureErr := "GetDC failed"
	ok := DllCall("gdi32\BitBlt", "Ptr", cur["hdc"], "Int", 0, "Int", 0, "Int", w, "Int", h, "Ptr", hdcScreen, "Int", x, "Int", y, "UInt", 0x00CC0020, "Int")
	DllCall("ReleaseDC", "Ptr", 0, "Ptr", hdcScreen)
	if !ok
		return NxAI_LastCaptureErr := "BitBlt failed at " x "," y " " w "x" h
	NxAI_LastCaptureErr := ""
	return cur
}

; Fast Roblox client grab into the reusable DIB (same screen source as NxAI_ClientCapture).
; Returns the DIB Map or "" when Roblox is not open or the window is too small.
; On success sets NxAI_LastX / NxAI_LastY / NxAI_LastW / NxAI_LastH (client rectangle).
NxAI_ClientDib() {
	global windowX, windowY, windowWidth, windowHeight
	global NxAI_LastX, NxAI_LastY, NxAI_LastW, NxAI_LastH
	global NxAI_LastCaptureErr
	try {
		NxAI_LastCaptureErr := ""
		hwnd := GetRobloxHWND()
		if !hwnd
			return NxAI_LastCaptureErr := "no Roblox window"
		GetRobloxClientPos(hwnd)
		if (windowWidth < 50 || windowHeight < 50)
			return NxAI_LastCaptureErr := "client too small " windowWidth "x" windowHeight
		dib := NxAI_ScreenDib(hwnd, windowX, windowY, windowWidth, windowHeight)
		if !IsObject(dib) {
			if (NxAI_LastCaptureErr = "")
				NxAI_LastCaptureErr := "no client buffer"
			return ""
		}
		NxAI_LastX := windowX, NxAI_LastY := windowY, NxAI_LastW := windowWidth, NxAI_LastH := windowHeight
		return dib
	} catch as e {
		NxAI_LastCaptureErr := e.Message " (line " e.Line ")"
		return ""
	}
}

; Captures a screen rectangle into a GDI+ bitmap. Returns 0 on failure.
NxAI_CaptureRect(x, y, w, h) {
	try {
		bm := Gdip_BitmapFromScreen(x "|" y "|" w "|" h)
		if !bm || (bm = -1) || (bm = -2)
			return 0
		return bm
	} catch {
		return 0
	}
}

; Locks a GDI+ bitmap for read access (32-bit ARGB pixels).
; ByRef outputs: W, H (bitmap size), Stride, Scan0 (pointer), BitmapData (buffer for unlock).
; x, y, w, h limit the locked rectangle (w/h <= 0 means "to the right/bottom edge").
; Returns 1 on success; must be paired with NxAI_UnlockBitmap(pBitmap, &BitmapData).
NxAI_LockBitmap(pBitmap, &W, &H, &Stride, &Scan0, &BitmapData, rx := 0, ry := 0, rw := -1, rh := -1) {
	local st := 0, sc := 0, bd := "", bw := 0, bh := 0
	W := 0, H := 0, Stride := 0, Scan0 := 0, BitmapData := ""
	try {
		Gdip_GetImageDimensions(pBitmap, &bw, &bh)
		if (bw <= 0 || bh <= 0)
			return 0
		if (rx < 0) {
			rw += rx
			rx := 0
		}
		if (ry < 0) {
			rh += ry
			ry := 0
		}
		if (rw <= 0)
			rw := bw - rx
		if (rh <= 0)
			rh := bh - ry
		if (rx + rw > bw)
			rw := bw - rx
		if (ry + rh > bh)
			rh := bh - ry
		if (rw <= 0 || rh <= 0)
			return 0
		err := Gdip_LockBits(pBitmap, rx, ry, rw, rh, &st, &sc, &bd, 1, 0x26200A)
		if (err != 0) || !sc
			return 0
		W := bw, H := bh, Stride := st, Scan0 := sc, BitmapData := bd
		return 1
	} catch {
		return 0
	}
}

; Releases a lock from NxAI_LockBitmap. Returns 1 on success.
NxAI_UnlockBitmap(pBitmap, &BitmapData) {
	try {
		if IsObject(BitmapData) {
			bd := BitmapData
			return (Gdip_UnlockBits(pBitmap, &bd) = 0) ? 1 : 0
		}
	} catch {
	}
	return 0
}

; Reads one pixel from locked bits as a 32-bit ARGB integer.
NxAI_PixelARGB(Scan0, x, y, Stride) {
	try {
		return NumGet(Scan0 + y * Stride + x * 4, "UInt")
	} catch {
		return 0
	}
}

; Reads one pixel from locked bits as r, g, b (0..255). Pixels are 32-bit ARGB in memory (B, G, R, A).
NxAI_PixelRGB(Scan0, x, y, Stride, &r, &g, &b) {
	argb := NxAI_PixelARGB(Scan0, x, y, Stride)
	r := (argb >> 16) & 0xFF
	g := (argb >> 8) & 0xFF
	b := argb & 0xFF
}

; Writes a short line to the status log under the "NxAI" section. Never throws.
; Uses Func() so this file also loads in the walk script, which has no nm_setStatus.
NxAI_Log(msg) {
	try {
		fn := Func("nm_setStatus")
		fn.Call("NxAI", msg)
	} catch {
	}
}

; Returns 1 when NxAI is enabled in settings (default 1).
NxAI_Enabled() {
	return (NxAI_Get("Enabled", "1") != 0) ? 1 : 0
}

; Size of the NxAI model file in KB, rounded. Returns 0 when the file is missing.
NxAI_ModelSizeKB() {
	try {
		if !FileExist(NxAI_ModelPath())
			return 0
		return Round(FileGetSize(NxAI_ModelPath()) / 1024)
	} catch {
		return 0
	}
}
