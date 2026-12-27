/*
Nexa Macro - NxAI background trainer worker (hidden; no window, no input)

This file is part of Nexa Macro. Our source code will always be open and available.

Nexa Macro is free software: you can redistribute it and/or modify it under the terms of the GNU General Public License as published by the Free Software Foundation,
either version 3 of the License, or (at your option) any later version.

Nexa Macro is distributed in the hope that it will be useful, but WITHOUT ANY WARRANTY; without even the implied warranty of MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See the GNU General Public License for more details.

You should have received a copy of the GNU General Public License along with Nexa Macro (see LICENSE.md). If not, see <https://www.gnu.org/licenses/>.

Started hidden by lib\nxai_bgtrain.ahk (NxAI_BgStartWorker) with the parent macro PID as the
first argument. It captures Roblox screenshots in the background, saves auto-labelled visual
samples, trains tools\nxai_train.ahk when enough new samples arrived, and keeps only models
that pass the holdout gate (saved as versions in lib\nxai_versions). All logic is in
lib\nxai_bgtrain.ahk; this file only loads the libraries and runs the worker loop.
*/

#Requires AutoHotkey v2.0
#SingleInstance Force
#NoTrayIcon
#Warn VarUnset, Off

#Include "%A_ScriptDir%\..\lib"
#Include "Gdip_All.ahk"
#Include "nxai_core.ahk"
#Include "nxai_learn.ahk"
#Include "nxai_tokens.ahk"
#Include "nxai_field.ahk"
#Include "nxai_sweep_learn.ahk"
#Include "nxai_research.ahk"
#Include "nxai_bgtrain.ahk"
#Include "nxai_sweep_bgtrain.ahk"

SetWorkingDir A_ScriptDir "\.."

pToken := Gdip_Startup()
NxAI_BgWorkerMain()
try Gdip_Shutdown(pToken)
ExitApp 0
