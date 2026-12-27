/*
Nexa Macro - Virtual Desktop helpers (move Roblox + Nexa to a new Windows virtual desktop)

This file is part of Nexa Macro. Our source code will always be open and available.

Nexa Macro is free software: you can redistribute it and/or modify it under the terms of the GNU General Public License as published by the Free Software Foundation,
either version 3 of the License, or (at your option) any later version.

Nexa Macro is distributed in the hope that it will be useful, but WITHOUT ANY WARRANTY; without even the implied warranty of MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See the GNU General Public License for more details.

You should have received a copy of the GNU General Public License along with Nexa Macro (see LICENSE.md). If not, see <https://www.gnu.org/licenses/>.
*/

; Returns the IVirtualDesktopManager COM object (0 when not available).
nm_DesktopInit() {
	static vdm := ""
	if (vdm = "") {
		try
			vdm := ComObject("{AA509086-5CA9-4C25-8F95-589D3C07B48A}", "{A5CD92FF-29BE-454C-8D04-D82879FB3F1B}")
		catch
			vdm := 0
	}
	return vdm
}

; GUID (32 hex characters) of the current virtual desktop, read from the registry.
nm_DesktopCurrent() {
	try
		return RegRead("HKCU\Software\Microsoft\Windows\CurrentVersion\Explorer\VirtualDesktops", "CurrentVirtualDesktop")
	catch
		return ""
}

; GUID of the virtual desktop that a window is on.
nm_DesktopGuidOf(hwnd) {
	vdm := nm_DesktopInit()
	if !vdm || !hwnd
		return ""
	buf := Buffer(16, 0)
	if (ComCall(4, vdm, "ptr", hwnd, "ptr", buf.Ptr) != 0)
		return ""
	s := ""
	loop 16
		s .= Format("{:02X}", NumGet(buf, A_Index - 1, "uchar"))
	return s
}

nm_DesktopHexToBuf(h) {
	b := Buffer(16, 0)
	loop 16
		NumPut("uchar", Integer("0x" SubStr(h, 2*A_Index - 1, 2)), b, A_Index - 1)
	return b
}

; Moves the given windows to the desktop with the given GUID. Returns the number of windows moved.
nm_DesktopMoveWindows(hwnds, guid) {
	vdm := nm_DesktopInit()
	if !vdm || (StrLen(guid) != 32)
		return 0
	buf := nm_DesktopHexToBuf(guid)
	moved := 0
	for hwnd in hwnds {
		; note: WinExist() cannot see windows on other virtual desktops (they are cloaked), so use IsWindow
		if !hwnd || !DllCall("IsWindow", "ptr", hwnd)
			continue
		loop 3 {
			if (ComCall(5, vdm, "ptr", hwnd, "ptr", buf.Ptr) = 0) {
				moved += 1
				break
			}
			Sleep 200
		}
	}
	return moved
}

; Creates a new virtual desktop (Win+Ctrl+D), moves the windows to it, then switches back to the previous desktop.
nm_DesktopMoveToNew(hwnds) {
	if !nm_DesktopInit()
		return {ok: 0, error: "Virtual desktops are not available on this version of Windows."}
	orig := nm_DesktopGuidOf(hwnds[1])
	if (orig = "")
		return {ok: 0, error: "Could not read the current desktop."}
	prev := nm_DesktopCurrent()
	Send "#^d"
	newGuid := ""
	loop 40 {
		Sleep 150
		cur := nm_DesktopCurrent()
		if (cur != prev && StrLen(cur) = 32) {
			newGuid := cur
			break
		}
	}
	if (newGuid = "")
		return {ok: 0, error: "Windows did not create a new desktop. Press Win+Ctrl+D and try again."}
	moved := nm_DesktopMoveWindows(hwnds, newGuid)
	Sleep 300
	if (nm_DesktopCurrent() != prev)
		Send "#^{Left}"
	Sleep 400
	return {ok: moved > 0, moved: moved, origin: orig}
}

; Moves the windows back to the saved original desktop.
nm_DesktopBringBack(hwnds, origin) {
	if (StrLen(origin) != 32)
		return {ok: 0, moved: 0, error: "No saved desktop found. Use 'Move Roblox + Nexa to New Desktop' first."}
	moved := nm_DesktopMoveWindows(hwnds, origin)
	if (moved = 0)
		return {ok: 0, moved: 0, error: "Could not move the windows back. Switch desktop with Win+Ctrl+Left and try again."}
	Sleep 300
	if (nm_DesktopCurrent() != origin)
		Send "#^{Left}"
	return {ok: 1, moved: moved}
}
