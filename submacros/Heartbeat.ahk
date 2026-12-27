/*
Nexa Macro - a modified fork of Natro Macro (https://github.com/NatroTeam/NatroMacro)
Original work Copyright © Natro Team (https://github.com/NatroTeam)
Modifications Copyright © Nexa Macro contributors

This file is part of Nexa Macro. Our source code will always be open and available.

Nexa Macro is free software: you can redistribute it and/or modify it under the terms of the GNU General Public License as published by the Free Software Foundation,
either version 3 of the License, or (at your option) any later version.

Nexa Macro is distributed in the hope that it will be useful, but WITHOUT ANY WARRANTY; without even the implied warranty of MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See the GNU General Public License for more details.

You should have received a copy of the GNU General Public License along with Nexa Macro (see LICENSE.md). If not, see <https://www.gnu.org/licenses/>.
*/

#NoTrayIcon
#SingleInstance Force
#MaxThreads 255

#Include "%A_ScriptDir%\..\lib\nowUnix.ahk"

SetWorkingDir A_ScriptDir
OnMessage(0x5552, nm_SetGlobalInt)
OnMessage(0x5556, nm_SetHeartbeat)

LastRobloxWindow := LastStatusHeartbeat := LastMainHeartbeat := LastBackgroundHeartbeat := nowUnix()
MacroState := 0
path := '"' A_AhkPath '" "' A_ScriptDir '\nexa_macro.ahk"'

Loop
{
	time := nowUnix()
	DetectHiddenWindows 0
	if (WinExist("Roblox ahk_exe RobloxPlayerBeta.exe") || WinExist("Roblox ahk_exe ApplicationFrameHost.exe"))
		LastRobloxWindow := time
	DetectHiddenWindows 1
	; request heartbeat
	if WinExist("nexa_macro ahk_class AutoHotkey")
		PostMessage 0x5556
	if WinExist("Status.ahk ahk_class AutoHotkey")
		PostMessage 0x5556
	if WinExist("background.ahk ahk_class AutoHotkey")
		PostMessage 0x5556
	; check for timeouts
	if (((MacroState = 2) && (((time - LastMainHeartbeat > 120) && (reason := "Macro Unresponsive Timeout!"))
		|| ((time - LastBackgroundHeartbeat > 120) && (reason := "Background Script Timeout!"))
		|| ((time - LastStatusHeartbeat > 120) && (reason := "Status Script Timeout!"))
		|| ((time - LastRobloxWindow > 600) && (reason := "No Roblox Window Timeout!"))))

		|| ((MacroState = 1) && (((time - LastMainHeartbeat > 120) && (reason := "Macro Unresponsive Timeout!"))
		|| ((time - LastStatusHeartbeat > 120) && (reason := "Status Script Timeout!"))))) {
		Prev_MacroState := MacroState, MacroState := 0
		Loop
		{
			while WinExist("nexa_macro ahk_class AutoHotkey")
				ProcessClose WinGetPID()
			for p in ComObjGet("winmgmts:").ExecQuery("SELECT * FROM Win32_Process WHERE Name LIKE '%Roblox%' OR CommandLine LIKE '%ROBLOXCORPORATION%'")
				ProcessClose p.ProcessID

			ForceStart := (Prev_MacroState = 2)

			run path ' "' ForceStart '" "' A_ScriptHwnd '"'

			if (WinWait("Nexa ahk_class AutoHotkeyGUI", , 300) != 0)
			{
				Sleep 2000
				Send_WM_COPYDATA("Error: " reason "`nSuccessfully restarted macro!", "nexa_macro ahk_class AutoHotkey")
				Sleep 1000
				LastRobloxWindow := LastStatusHeartbeat := LastMainHeartbeat := LastBackgroundHeartbeat := nowUnix()
				break
			}
		}
	}
	else
	{
		if MacroState != 2 {
			LastBackgroundHeartbeat := LastRobloxWindow := time ; not checked in this state, adding 5 falls behind the clock (e.g. PC sleep)
		}
	}
	Sleep 5000
}

Send_WM_COPYDATA(StringToSend, TargetScriptTitle, wParam:=0)
{
    CopyDataStruct := Buffer(3*A_PtrSize)
    SizeInBytes := (StrLen(StringToSend) + 1) * 2
    NumPut("Ptr", SizeInBytes
		, "Ptr", StrPtr(StringToSend)
		, CopyDataStruct, A_PtrSize)

	try
		s := SendMessage(0x004A, wParam, CopyDataStruct,, TargetScriptTitle)
	catch
		return -1
	else
		return s
}

nm_SetHeartbeat(wParam, *)
{
	global
	Critical
	static arr := ["Main", "Background", "Status"]
	script := arr[wParam], Last%script%Heartbeat := nowUnix()
}

nm_SetGlobalInt(wParam, lParam, *)
{
	global
	Critical
	local var
	; enumeration
	static arr := Map(23, "MacroState")

	var := arr[wParam], %var% := lParam
	return 0
}
