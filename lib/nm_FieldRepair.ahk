/*
Nexa Macro - field default repair helpers

This file is part of Nexa Macro. Our source code will always be open and available.

Nexa Macro is free software: you can redistribute it and/or modify it under the terms of the GNU General Public License as published by the Free Software Foundation,
either version 3 of the License, or (at your option) any later version.

Nexa Macro is distributed in the hope that it will be useful, but WITHOUT ANY WARRANTY; without even the implied warranty of MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See the GNU General Public License for more details.

You should have received a copy of the GNU General Public License along with Nexa Macro (see LICENSE.md). If not, see <https://www.gnu.org/licenses/>.
*/

; The old first-run Gather defaults (hardcoded in nexa_macro.ahk before v1.2.0) that produced a small
; "Squares" pattern at the field center. Used to detect untouched settings and repair them to FieldDefault.
nm_FieldLegacyDefaults() {
	return Map(
		"pattern", "Squares"
		, "size", "M"
		, "reps", 3
		, "shift", 0
		, "invertFB", 0
		, "invertLR", 0
		, "sprinklerLoc", "Center"
		, "sprinklerDist", 10
		, "rotateDir", "None"
		, "rotateTimes", 1
		, "drift", 1
		, "untilMins", 20
		, "untilPack", 95
		, "returnType", "Walk"
	)
}

; Returns 1 when cur is a Map with the 14 gather keys and every value matches the legacy defaults.
nm_FieldIsLegacyDefault(cur) {
	if !IsObject(cur) || !HasMethod(cur, "Has")
		return 0
	legacy := nm_FieldLegacyDefaults()
	for k, v in legacy {
		if !cur.Has(k)
			return 0
		c := cur[k]
		if IsNumber(v) {
			if !IsNumber(c) || (c != v)
				return 0
		} else if (k = "pattern") {
			; "NxAI-Sweep" with the other legacy values still means an untouched default config
			pf := StrLower(String(c))
			if (pf != "squares" && pf != "nxai-sweep")
				return 0
		} else {
			if (StrLower(String(c)) != StrLower(String(v)))
				return 0
		}
	}
	return 1
}

; Builds the same 14-key Map for fieldName from the FieldDefault map (built from field_config.ini in nexa_macro.ahk).
; Returns "" when the field is unknown or None.
nm_FieldDefaultMap(FieldDefault, fieldName) {
	if (fieldName = "") || (fieldName = "None") || !IsObject(FieldDefault)
		return ""
	if !HasMethod(FieldDefault, "Has") || !FieldDefault.Has(fieldName)
		return ""
	d := FieldDefault[fieldName]
	if !IsObject(d)
		return ""
	return Map(
		"pattern", d["pattern"]
		, "size", d["size"]
		, "reps", d["width"]
		, "shift", d["shiftlock"]
		, "invertFB", d["invertFB"]
		, "invertLR", d["invertLR"]
		, "sprinklerLoc", d["sprinkler"]
		, "sprinklerDist", d["distance"]
		, "rotateDir", d["camera"]
		, "rotateTimes", d["turns"]
		, "drift", d["drift"]
		, "untilMins", d["gathertime"]
		, "untilPack", d["percent"]
		, "returnType", d["convert"]
	)
}
