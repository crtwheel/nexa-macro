/***********************************************************
* @description: Functions for automating the Roblox window
* @author SP
***********************************************************/

#Include "%A_LineFile%\..\nm_OCRCore.ahk"

; Updates global variables windowX, windowY, windowWidth, windowHeight
; Optionally takes a known window handle to skip GetRobloxHWND call
; Returns: 1 = successful; 0 = TargetError
GetRobloxClientPos(hwnd?)
{
    global windowX, windowY, windowWidth, windowHeight
    if !IsSet(hwnd)
        hwnd := GetRobloxHWND()

    try
        WinGetClientPos &windowX, &windowY, &windowWidth, &windowHeight, "ahk_id " hwnd
    catch TargetError
        return windowX := windowY := windowWidth := windowHeight := 0
    else
        return 1
}

; Returns: hWnd = successful; 0 = window not found
GetRobloxHWND()
{
	if (hwnd := WinExist("Roblox ahk_exe RobloxPlayerBeta.exe"))
		return hwnd
	else if (WinExist("Roblox ahk_exe ApplicationFrameHost.exe"))
    {
        try
            hwnd := ControlGetHwnd("ApplicationFrameInputSinkWindow1")
        catch TargetError
		    hwnd := 0
        return hwnd
    }
	else
		return 0
}

; Finds the y-offset of GUI elements in the current Roblox window
; Image is specific to BSS but can be altered for use in other games
; Optionally takes a known window handle to skip GetRobloxHWND call
; Returns: offset (integer), defaults to 0 on fail (ByRef param fail is then set to 1, else 0)
GetYOffset(hwnd?, &fail?)
{
	static hRoblox := 0, offset := 0
    if !IsSet(hwnd)
        hwnd := GetRobloxHWND()

	if (hwnd = hRoblox)
	{
		fail := 0
		return offset
	}
	else if WinExist("ahk_id " hwnd)
	{
		try WinActivate "Roblox"
		GetRobloxClientPos(hwnd)
		pBMScreen := Gdip_BitmapFromScreen(windowX+windowWidth//2 "|" windowY "|60|100")

		Loop 20 ; for red vignette effect
		{ 
			if ((Gdip_ImageSearch(pBMScreen, bitmaps["toppollen"], &pos, , , , , 20) = 1)
				&& (Gdip_ImageSearch(pBMScreen, bitmaps["toppollenfill"], , x := SubStr(pos, 1, (comma := InStr(pos, ",")) - 1), y := SubStr(pos, comma + 1), x + 41, y + 10, 20) = 0))
			{
				Gdip_DisposeImage(pBMScreen)
				hRoblox := hwnd, fail := 0
				return offset := y - 14
			}
			else
			{
				if (A_Index = 20)
				{
					Gdip_DisposeImage(pBMScreen)
					break
				}
				else
				{
					Sleep 50
					Gdip_DisposeImage(pBMScreen)
					pBMScreen := Gdip_BitmapFromScreen(windowX+windowWidth//2 "|" windowY "|60|100")
				}				
			}
		}
		; Nexa addition: OCR fallback when the top bar bitmap does not match (new Roblox font or layout)
		if ((ocrOffset := nm_GetYOffsetByOCR()) >= 0)
		{
			hRoblox := hwnd, fail := 0
			return offset := ocrOffset
		}
		fail := 1
		return 0 ; default offset, change this if needed
	}
	else
		return 0
}

; Returns: 1 = successful; 0 = TargetError
ActivateRoblox()
{
	try
		WinActivate "Roblox"
	catch
		return 0
	else
		return 1
}

; Nexa addition: returns 1 only when a real touch screen is present.
; Windows also sets SM_DIGITIZER (GetSystemMetrics 94) for precision touchpads, which caused false "touchscreen enabled" warnings (Natro issues #1689, #1677).
; GetPointerDevices reports the type of each pointer device: 2 = touch screen, 3 = pen, 4 = mouse, 5 = touchpad.
nm_HasTouchScreen()
{
	static result := ""
	if (result !== "")
		return result
	try
	{
		count := 0
		if !DllCall("GetPointerDevices", "uint*", &count, "ptr", 0) || (count = 0)
			return result := 0
		size := (A_PtrSize = 8) ? 1080 : 1064 ; sizeof(POINTER_DEVICE_INFO): productString is 520 WCHARs
		typeOffset := (A_PtrSize = 8) ? 16 : 8
		buf := Buffer(count * size, 0)
		if !DllCall("GetPointerDevices", "uint*", &count, "ptr", buf.Ptr)
			return result := 0
		Loop count
		{
			if (NumGet(buf, (A_Index - 1) * size + typeOffset, "int") = 2)
				return result := 1
		}
		return result := 0
	}
	catch
	{
		; older Windows without GetPointerDevices: fall back to the old digitizer check
		return result := ((DllCall("GetSystemMetrics", "int", 94) & 0x40) && DllCall("GetSystemMetrics", "int", 95) >= 2) ? 1 : 0
	}
}
