/*
Nexa Macro - NxAI auto research tool (updates lib\nxai_knowledge.ini)

This file is part of Nexa Macro. Our source code will always be open and available.

Nexa Macro is free software: you can redistribute it and/or modify it under the terms of the GNU General Public License as published by the Free Software Foundation,
either version 3 of the License, or (at your option) any later version.

Nexa Macro is distributed in the hope that it will be useful, but WITHOUT ANY WARRANTY; without even the implied warranty of MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See the GNU General Public License for more details.

You should have received a copy of the GNU General Public License along with Nexa Macro (see LICENSE.md). If not, see <https://www.gnu.org/licenses/>.

Runs one Bee Swarm knowledge research pass (same code the hidden background worker calls
by itself every [research] everyDays days). Usage:

  AutoHotkey32.exe tools\nxai_research.ahk [source]

source is optional; the default is [research] source in lib\nxai_model.ini
(https://beeswarmsimulatorwiki.com). The report is appended to settings\nxai_research.log.
Exit code 0 = knowledge file updated, 2 = failed (the old knowledge file is kept).
*/

#Requires AutoHotkey v2.0
#SingleInstance Force
#Warn VarUnset, Off

#Include "%A_ScriptDir%\..\lib"
#Include "nxai_research.ahk"

SetWorkingDir A_ScriptDir "\.."

src := (A_Args.Length >= 1) ? A_Args[1] : ""
res := NxAI_ResearchRun(src)
try {
	if !DirExist("settings")
		DirCreate("settings")
	FileAppend(FormatTime(A_Now, "yyyy-MM-dd HH:mm:ss") " " res.report "`n", "settings\nxai_research.log", "UTF-8")
} catch {
}
ExitApp (res.ok ? 0 : 2)
