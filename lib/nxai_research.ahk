/*
Nexa Macro - NxAI auto research (Bee Swarm knowledge file)

This file is part of Nexa Macro. Our source code will always be open and available.

Nexa Macro is free software: you can redistribute it and/or modify it under the terms of the GNU General Public License as published by the Free Software Foundation,
either version 3 of the License, or (at your option) any later version.

Nexa Macro is distributed in the hope that it will be useful, but WITHOUT ANY WARRANTY; without even the implied warranty of MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See the GNU General Public License for more details.

You should have received a copy of the GNU General Public License along with Nexa Macro (see LICENSE.md). If not, see <https://www.gnu.org/licenses/>.

NxAI auto research (v2.0.0, knowledge v3 in Nexa Macro v3.0.0)
----------------------------------------------------------------
The hidden background worker looks at the public Bee Swarm Simulator community wiki
(beeswarmsimulatorwiki.com by default, [research] source in lib\nxai_model.ini) every
[research] everyDays days and saves what it finds in lib\nxai_knowledge.ini:

  [meta]      version, source, updated (yyyy-MM-dd HH:mm), page count, latestUpdate,
              latestUpdateDate, latestUpdateUrl (from the Updates page, v3.0.0)
  [counts]    tokens, fields, bees, items, mobs
  [updates]   date=update title                (newest first, from the Updates page, v3.0.0)
  [tokens]    name=ability-token section       (from the Ability Tokens page)
  [fields]    name=1                           (from the Fields page)
  [fieldinfo] name=color,w,h,flowers,bees,nectar (from each field page)
  [bees]      name=1                           (bee pages listed in the wiki sitemap)
  [items]     name=item category               (from the Items page tables)
  [mobs]      name=mob category                (from the Mobs page tables)

v3.0.0 web training: the researched [fieldinfo] table (field dimensions) is also the source
of the field shapes that tools\nxai_sweep_train.ahk uses to train the sweep brain, and the
latest game update is shown on the NxAI tab. When a research run changes the knowledge
file, the hidden worker retrains the sweep brain with the new web field shapes.

Auto research uses the internet by default (every 7 days) unless [research] auto=0; the
rest of NxAI works offline with the saved knowledge file. NxAI uses [fields] and
[fieldinfo] for Field View, sweep plans and AI Gather (extra researched fields and full
wiki field names). Only plain HTTPS GET requests are sent (sitemap.xml, the Fields page,
the field pages and the Ability Tokens, Items and Mobs pages); nothing about the user or
the game is uploaded. The knowledge file ships with the macro so the first run works
offline; the worker refreshes it automatically when it gets old.
*/

; Folder of this library file (lib).
NxR_LibDir() {
	static dir := ""
	if (dir = "") {
		SplitPath(A_LineFile, , &dir)
	}
	return dir
}

NxR_ModelPath() => NxR_LibDir() "\nxai_model.ini"
NxR_KnowledgePath() => NxR_LibDir() "\nxai_knowledge.ini"

; Research settings from lib\nxai_model.ini [research].
NxAI_ResearchCfg() {
	auto := 1
	days := 7
	src := "https://beeswarmsimulatorwiki.com"
	try {
		v := Trim(IniRead(NxR_ModelPath(), "research", "auto", ""))
		if (v != "")
			auto := (v = "0") ? 0 : 1
		v := Trim(IniRead(NxR_ModelPath(), "research", "everyDays", ""))
		if IsNumber(v) {
			n := Integer(v + 0)
			if (n >= 1 && n <= 90)
				days := n
		}
		v := Trim(IniRead(NxR_ModelPath(), "research", "source", ""))
		if (RegExMatch(v, "i)^https://[a-z0-9.-]+/?$"))
			src := RTrim(v, "/")
	} catch {
	}
	return {auto: auto, everyDays: days, source: src}
}

; Reads lib\nxai_knowledge.ini. Returns an object with the lists (Maps), counts and meta.
NxAI_KnowledgeRead() {
	out := {exists: 0, updated: "", source: "", pages: 0
		, latestUpdate: "", latestUpdateDate: "", latestUpdateUrl: ""
		, tokens: Map(), fields: Map(), fieldinfo: Map(), bees: Map(), items: Map(), mobs: Map(), updates: Map(), counts: Map()}
	path := NxR_KnowledgePath()
	if !FileExist(path)
		return out
	txt := ""
	try txt := FileRead(path, "UTF-8")
	catch
		return out
	txt := StrReplace(txt, Chr(0xFEFF), "")
	sec := ""
	for line in StrSplit(txt, "`n", "`r") {
		line := Trim(line)
		if (line = "" || SubStr(line, 1, 1) = ";")
			continue
		if (SubStr(line, 1, 1) = "[" && SubStr(line, -1) = "]") {
			sec := StrLower(Trim(SubStr(line, 2, StrLen(line) - 2)))
			continue
		}
		eq := InStr(line, "=")
		if (eq < 2)
			continue
		key := Trim(SubStr(line, 1, eq - 1))
		val := Trim(SubStr(line, eq + 1))
		if (key = "")
			continue
		switch sec {
			case "meta":
				if (key = "updated")
					out.updated := val
				else if (key = "source")
					out.source := val
				else if (key = "pages")
					out.pages := IsNumber(val) ? Integer(val + 0) : 0
				else if (key = "latestUpdate")
					out.latestUpdate := val
				else if (key = "latestUpdateDate")
					out.latestUpdateDate := val
				else if (key = "latestUpdateUrl")
					out.latestUpdateUrl := val
			case "updates":
				out.updates[key] := val
			case "counts":
				if IsNumber(val)
					out.counts[key] := Integer(val + 0)
			case "tokens":
				out.tokens[key] := val
			case "fields":
				out.fields[key] := val
			case "fieldinfo":
				out.fieldinfo[key] := val
			case "bees":
				out.bees[key] := val
			case "items":
				out.items[key] := val
			case "mobs":
				out.mobs[key] := val
		}
	}
	out.exists := (out.tokens.Count + out.fields.Count + out.bees.Count > 0) ? 1 : 0
	; Fill counts from the lists when [counts] is missing or stale.
	if (out.tokens.Count > 0)
		out.counts["tokens"] := out.tokens.Count
	if (out.fields.Count > 0)
		out.counts["fields"] := out.fields.Count
	if (out.bees.Count > 0)
		out.counts["bees"] := out.bees.Count
	if (out.items.Count > 0)
		out.counts["items"] := out.items.Count
	if (out.mobs.Count > 0)
		out.counts["mobs"] := out.mobs.Count
	return out
}

; Parses one [fieldinfo] value: color,w,h,flowers,bees,nectar. Returns a field info Map
; like NxAI_FieldInfo (name, w, h, color, zone, arriveX, arriveY) plus flowers, nectar,
; wikiOnly and source. Returns "" for a bad value.
NxR_FieldInfoFromRaw(key, raw) {
	parts := StrSplit(raw, ",")
	if (parts.Length < 2)
		return ""
	color := StrLower(Trim(parts[1]))
	if (color != "white" && color != "red" && color != "blue" && color != "mixed")
		color := "mixed"
	w := (parts.Length >= 3 && IsNumber(Trim(parts[2]))) ? Integer(Trim(parts[2]) + 0) : 0
	h := (parts.Length >= 4 && IsNumber(Trim(parts[3]))) ? Integer(Trim(parts[3]) + 0) : 0
	flowers := (parts.Length >= 5 && IsNumber(Trim(parts[4]))) ? Integer(Trim(parts[4]) + 0) : 0
	bees := (parts.Length >= 6 && IsNumber(Trim(parts[5]))) ? Integer(Trim(parts[5]) + 0) : 0
	nectar := (parts.Length >= 6) ? Trim(parts[6]) : ""
	return Map("name", Trim(key), "w", w, "h", h, "color", color, "zone", bees
		, "arriveX", 0, "arriveY", 0, "flowers", flowers, "nectar", nectar
		, "wikiOnly", 1, "source", "wiki")
}

; Researched field lookup (lib\nxai_knowledge.ini [fieldinfo]). Accepts short model names
; ("Blue Flower") and full wiki names ("Blue Flower Field", "Pineapple Patch"). Returns ""
; when the knowledge file is missing or the field is not in it.
NxAI_KnowledgeFieldInfo(name) {
	name := Trim(name)
	if (name = "")
		return ""
	k := NxAI_KnowledgeRead()
	if !k.exists || !IsObject(k.fieldinfo) || k.fieldinfo.Count = 0
		return ""
	base := StrLower(NxR_FieldBaseName(name))
	lname := StrLower(name)
	for key, raw in k.fieldinfo {
		if (StrLower(key) = lname || StrLower(NxR_FieldBaseName(key)) = base)
			return NxR_FieldInfoFromRaw(key, raw)
	}
	return ""
}

; All researched fields with usable dimensions (w and h >= 2). Used by the Farm field list
; and AI Gather for fields that are not in the model table. Returns an Array of Maps.
NxAI_KnowledgeFieldInfos(usableOnly := 1) {
	out := []
	k := NxAI_KnowledgeRead()
	for key, raw in k.fieldinfo {
		info := NxR_FieldInfoFromRaw(key, raw)
		if !IsObject(info)
			continue
		if (usableOnly && (info["w"] < 2 || info["h"] < 2))
			continue
		out.Push(info)
	}
	return out
}

; Latest game update from the researched Updates page, for example "Beesmas 2026 soft launch
; (2026-12-25)". Returns "" when the knowledge file has no update data (v2 file).
NxAI_KnowledgeUpdateLabel() {
	k := NxAI_KnowledgeRead()
	if (!k.exists || k.latestUpdate = "")
		return ""
	if (k.latestUpdateDate != "")
		return k.latestUpdate " (" k.latestUpdateDate ")"
	return k.latestUpdate
}

; One-line status for the NxAI tab and logs.
NxAI_ResearchInfoShort() {
	k := NxAI_KnowledgeRead()
	if !k.exists
		return "Bee Swarm knowledge: none yet"
	Get := (name) => k.counts.Has(name) ? k.counts[name] : 0
	s := "Bee Swarm knowledge: " Get("tokens") " tokens, " Get("fields") " fields, " Get("bees") " bees, " Get("items") " items, " Get("mobs") " mobs"
	if (k.latestUpdate != "")
		s .= "; game update: " k.latestUpdate (k.latestUpdateDate != "" ? " (" k.latestUpdateDate ")" : "")
	if (k.updated != "")
		s .= " (researched " SubStr(k.updated, 1, 10) ")"
	return s
}

; Returns 1 when the knowledge is old enough for a new research run.
; lastTry: A_Now stamp (yyyyMMddHHmmss) of the last attempt; empty uses the knowledge date.
NxAI_ResearchDue(lastTry, everyDays := 7) {
	if !IsNumber(everyDays)
		everyDays := 7
	everyDays := Integer(everyDays + 0)
	if (everyDays < 1)
		everyDays := 7
	st := ""
	if (lastTry != "" && RegExMatch("" lastTry, "^\d{12,14}$"))
		st := "" lastTry
	else {
		k := NxAI_KnowledgeRead()
		if (k.exists && k.updated != "") {
			d := RegExReplace(k.updated, "[^0-9]", "")
			if (StrLen(d) >= 8)
				st := d
		}
	}
	if (st = "")
		return 1
	if (StrLen(st) = 12)
		st .= "00"
	if (StrLen(st) = 8)
		st .= "000000"
	try {
		return (DateDiff(A_Now, st, "Days") >= everyDays) ? 1 : 0
	} catch {
		return 1
	}
}

; Plain HTTPS GET with timeouts. Throws on a non-200 reply.
NxR_HttpGet(url) {
	wr := ComObject("WinHttp.WinHttpRequest.5.1")
	wr.SetTimeouts(5000, 5000, 10000, 20000)
	wr.Open("GET", url, false)
	wr.SetRequestHeader("User-Agent", "NexaMacro/3.0 NxAI research (local Bee Swarm knowledge)")
	wr.SetRequestHeader("Accept", "text/html,application/xml,text/plain,*/*")
	wr.Send()
	code := wr.Status
	if (code != 200)
		throw Error("HTTP " code " for " url)
	body := wr.ResponseText
	if (StrLen(body) < 20)
		throw Error("empty reply from " url)
	return body
}

; HTML fragment to plain text.
NxR_HtmlText(s) {
	s := RegExReplace(s, "i)<script[\s\S]*?</script>", " ")
	s := RegExReplace(s, "<[^>]+>", " ")
	s := StrReplace(s, "&nbsp;", " ")
	s := StrReplace(s, "&#34;", '"')
	s := StrReplace(s, "&#39;", "'")
	s := StrReplace(s, "&#x27;", "'")
	s := StrReplace(s, "&quot;", '"')
	s := StrReplace(s, "&amp;", "&")
	s := StrReplace(s, "&lt;", "<")
	s := StrReplace(s, "&gt;", ">")
	s := RegExReplace(s, "\s+", " ")
	return Trim(s)
}

; Short field name used by NxAI: "Blue Flower Field" -> "Blue Flower", "Pineapple Patch" ->
; "Pineapple", "Pine Tree Forest" -> "Pine Tree".
NxR_FieldBaseName(s) {
	s := Trim(RegExReplace(s, "\s+", " "))
	s := RegExReplace(s, "i)\s+(field|patch|forest)$", "")
	return Trim(s)
}

; Clean one wiki entry name. Returns "" when the name is not usable as an INI key.
NxR_CleanName(s) {
	s := Trim(RegExReplace(s, "\s+", " "))
	if (StrLen(s) < 2 || StrLen(s) > 60)
		return ""
	if RegExMatch(s, "[=\[\]\r\n\t]")
		return ""
	if !RegExMatch(s, "[A-Za-z]")
		return ""
	return s
}

; "blue-flower-field" -> "Blue Flower Field"
NxR_SlugTitle(slug) {
	out := ""
	for w in StrSplit(slug, "-") {
		if (w = "")
			continue
		out .= (out = "" ? "" : " ") StrUpper(SubStr(w, 1, 1)) SubStr(w, 2)
	}
	return out
}

; Sitemap: page count, field names and bee names (from the wiki page slugs).
NxR_ParseSitemap(xml) {
	pages := 0
	fields := []
	bees := []
	pos := 1
	while RegExMatch(xml, "<loc>([^<]+)</loc>", &m, pos) {
		pos := m.Pos + m.Len
		pages += 1
		if !RegExMatch(m[1], "i)^https?://[^/]+/wiki/([a-z0-9-]+)/?$", &u)
			continue
		slug := u[1]
		if (SubStr(slug, -6) = "-field")
			fields.Push(NxR_SlugTitle(slug))
		else if (SubStr(slug, -4) = "-bee")
			bees.Push(NxR_SlugTitle(slug))
	}
	return {pages: pages, fields: fields, bees: bees}
}

; Fields page: links to field pages (/wiki/<slug>/, slug ends in -field, -patch or -forest).
NxR_ParseFieldsIndex(html) {
	list := [], seen := Map()
	pos := 1
	while RegExMatch(html, 'i)<a[^>]+href="/wiki/([a-z0-9-]+)/?"[^>]*>', &m, pos) {
		pos := m.Pos + m.Len
		slug := StrLower(m[1])
		if !RegExMatch(slug, "i)-(field|patch|forest)$")
			continue
		if seen.Has(slug)
			continue
		seen[slug] := 1
		list.Push({slug: slug, path: "/wiki/" slug "/"})
		if (list.Length >= 40)
			break
	}
	return list
}

; Text of the infobox row that follows a header label (FIELD COLOR, FIELD DIMENSIONS, ...).
NxR_InfoboxVal(html, label) {
	low := StrLower(html)
	key := StrLower(label)
	pos := 1
	while (p := InStr(low, key, 1, pos)) {
		after := SubStr(html, p + StrLen(key), 500)
		if RegExMatch(after, "i)^\s*</div>\s*<div[^>]*infobox-template-row[^>]*>([\s\S]*?)</div>", &m)
			return NxR_HtmlText(m[1])
		pos := p + StrLen(key)
	}
	return ""
}

; One wiki field page: short name, color, dimensions, flower count, bee prerequisite, nectar.
; Wiki dimensions use "height x width" (for example Sunflower Field "20 x 33" matches the
; model table 33 wide x 20 high), so w is the second number and h is the first.
NxR_ParseFieldPage(html) {
	res := {ok: 0, name: "", color: "mixed", w: 0, h: 0, flowers: 0, bees: 0, nectar: ""}
	title := ""
	if RegExMatch(html, "i)<h1[^>]*>([\s\S]*?)</h1>", &m)
		title := NxR_HtmlText(m[1])
	if (title = "" && RegExMatch(html, "i)<title>([\s\S]*?)</title>", &m))
		title := NxR_HtmlText(RegExReplace(m[1], "i)\s*\|.*$", ""))
	name := NxR_CleanName(NxR_FieldBaseName(title))
	if (name = "")
		return res
	colorRaw := StrLower(NxR_InfoboxVal(html, "FIELD COLOR"))
	color := "mixed"
	if (colorRaw = "white")
		color := "white"
	else if (colorRaw = "red")
		color := "red"
	else if (colorRaw = "blue")
		color := "blue"
	w := 0, h := 0
	dims := NxR_InfoboxVal(html, "FIELD DIMENSIONS")
	; Accept any separator between the two numbers (the wiki uses a multiplication sign, which
	; WinHttp ResponseText may return as two ANSI-decoded bytes).
	if RegExMatch(dims, "(\d+)\D+(\d+)", &dm) {
		h := Integer(dm[1] + 0)
		w := Integer(dm[2] + 0)
	}
	flowers := 0
	fl := NxR_InfoboxVal(html, "FLOWER COUNT")
	if RegExMatch(fl, "(\d+)", &fm)
		flowers := Integer(fm[1] + 0)
	bees := 0
	pre := NxR_InfoboxVal(html, "BEE PREREQUISITES")
	if RegExMatch(pre, "(\d+)", &bm)
		bees := Integer(bm[1] + 0)
	nectar := NxR_InfoboxVal(html, "NECTAR TYPE")
	res.ok := 1, res.name := name, res.color := color, res.w := w, res.h := h
	res.flowers := flowers, res.bees := bees, res.nectar := nectar
	return res
}

; Downloads the Fields page and each field page. Returns an Array of parsed field Maps.
; Never throws; a failed page is skipped and an empty list falls back to the sitemap names.
NxR_FetchFieldPages(source) {
	out := []
	idx := ""
	try idx := NxR_HttpGet(source "/wiki/fields/")
	catch {
		return out
	}
	seen := Map()
	for p in NxR_ParseFieldsIndex(idx) {
		html := ""
		try html := NxR_HttpGet(source p.path)
		catch
			continue
		fp := ""
		try fp := NxR_ParseFieldPage(html)
		catch
			continue
		if !IsObject(fp) || !fp.ok
			continue
		key := StrLower(fp.name)
		if (key = "" || seen.Has(key))
			continue
		seen[key] := 1
		out.Push(fp)
	}
	return out
}

; Ability Tokens page: h3 names under the "Ability Tokens" h2 sections.
NxR_ParseTokens(html) {
	list := []
	seen := Map()
	inside := 0
	sec := ""
	pos := 1
	while RegExMatch(html, "i)<h([23])[^>]*>([\s\S]*?)</h[23]>", &m, pos) {
		pos := m.Pos + m.Len
		lv := m[1]
		name := NxR_HtmlText(m[2])
		if (lv = "2") {
			low := StrLower(name)
			if InStr(low, "ability tokens") {
				inside := 1
				sec := name
			} else if (inside && (InStr(low, "trivia") || InStr(low, "reference") || InStr(low, "related"))) {
				inside := 0
			}
			continue
		}
		if !inside
			continue
		nm := NxR_CleanName(name)
		if (nm = "" || seen.Has(nm))
			continue
		seen[nm] := 1
		list.Push([nm, sec])
		if (list.Length >= 150)
			break
	}
	return list
}

; Wiki pages with tables (Items, Mobs): first link of each table row, grouped by the
; nearest heading above the table.
NxR_ParseTables(html) {
	list := []
	seen := Map()
	sec := ""
	pos := 1
	while RegExMatch(html, "i)<h([23])[^>]*>[\s\S]*?</h[23]>|<table[^>]*>[\s\S]*?</table>", &m, pos) {
		pos := m.Pos + m.Len
		blk := m[0]
		if (StrLower(SubStr(blk, 1, 2)) = "<h") {
			sec := NxR_HtmlText(RegExReplace(blk, "i)^<h[23][^>]*>|</h[23]>$", ""))
			continue
		}
		rpos := 1
		while RegExMatch(blk, "i)<tr[^>]*>([\s\S]*?)</tr>", &r, rpos) {
			rpos := r.Pos + r.Len
			if !RegExMatch(r[1], 'i)<a[^>]+href="/wiki/[^"/]+/"[^>]*>([\s\S]*?)</a>', &a)
				continue
			nm := NxR_CleanName(NxR_HtmlText(a[1]))
			if (nm = "" || seen.Has(nm))
				continue
			seen[nm] := 1
			list.Push([nm, sec])
			if (list.Length >= 600)
				return list
		}
	}
	return list
}

; Title of one update block: the first list item (for example "Beesmas 2026 soft launch"),
; else the first paragraph. Keeps printable ASCII only, trimmed to 60 characters.
NxR_UpdateTitle(slice) {
	t := ""
	if RegExMatch(slice, "i)<li[^>]*>([\s\S]*?)(?:<ul|</li>)", &m)
		t := NxR_HtmlText(m[1])
	if (t = "" && RegExMatch(slice, "i)<p[^>]*>([\s\S]*?)</p>", &m))
		t := NxR_HtmlText(m[1])
	t := RegExReplace(t, "[^\x20-\x7E]", "")
	t := Trim(RegExReplace(t, "\s+", " "), " -:;,.")
	if (StrLen(t) < 3)
		return ""
	if (StrLen(t) > 60) {
		t := SubStr(t, 1, 60)
		t := RegExReplace(t, "\s+\S*$", "")
	}
	return Trim(t)
}

; Updates page: newest update date, title and up to 8 recent {date, title} items.
; The page lists updates as <h3>YYYY-MM-DD</h3> blocks. Never throws.
NxR_ParseUpdates(html) {
	out := {latest: "", date: "", items: []}
	try {
		if !IsObject(html) && html = ""
			return out
		if !RegExMatch(html, "i)<h([23])[^>]*>\s*(20\d{2}-\d{2}-\d{2})\s*</h\1>", &m)
			return out
		pos := 1, seen := Map()
		while RegExMatch(html, "i)<h([23])[^>]*>\s*(20\d{2}-\d{2}-\d{2})\s*</h\1>", &hm, pos) {
			pos := hm.Pos + hm.Len
			slice := SubStr(html, pos, 5000)
			if RegExMatch(slice, "i)<h[23][^>]*>\s*20\d{2}-\d{2}-\d{2}\s*</h[23]>", &nx)
				slice := SubStr(slice, 1, nx.Pos - 1)
			title := NxR_UpdateTitle(slice)
			if (title = "" || seen.Has(hm[2]))
				continue
			seen[hm[2]] := 1
			out.items.Push({date: hm[2], title: title})
			if (out.items.Length >= 8)
				break
		}
		if (out.items.Length > 0) {
			out.date := out.items[1].date
			out.latest := out.items[1].title
		}
	} catch {
	}
	return out
}

; Builds the knowledge INI text from the downloaded pages. fieldPages (optional) is the
; parsed field list from NxR_FetchFieldPages; when it is missing or too short the field
; names from the sitemap are used (no [fieldinfo] section). updateHtml (optional, v3.0.0)
; is the wiki Updates page: its newest entry is saved in [meta] and the recent list in
; [updates].
NxR_BuildKnowledge(source, xml, tokenHtml, itemHtml, mobHtml, fieldPages := "", updateHtml := "") {
	sm := NxR_ParseSitemap(xml)
	if (sm.pages < 50)
		throw Error("sitemap has too few pages (" sm.pages ")")
	if (sm.bees.Length < 20)
		throw Error("sitemap lists too few bees (" sm.bees.Length ")")
	fieldNames := [], seenF := Map(), infoLines := ""
	if (IsObject(fieldPages)) {
		for fp in fieldPages {
			nm := NxR_CleanName(fp.name)
			if (nm = "" || seenF.Has(nm))
				continue
			seenF[nm] := 1
			fieldNames.Push(nm)
			infoLines .= nm "=" fp.color "," fp.w "," fp.h "," fp.flowers "," fp.bees "," fp.nectar "`r`n"
		}
	}
	if (fieldNames.Length < 10) {
		fieldNames := [], seenF := Map(), infoLines := ""
		for n in sm.fields {
			nm := NxR_CleanName(NxR_FieldBaseName(n))
			if (nm = "" || seenF.Has(nm))
				continue
			seenF[nm] := 1
			fieldNames.Push(nm)
		}
	}
	if (fieldNames.Length < 10)
		throw Error("fields page has too few fields (" fieldNames.Length ")")
	tokens := NxR_ParseTokens(tokenHtml)
	if (tokens.Length < 20)
		throw Error("too few tokens found (" tokens.Length ")")
	items := NxR_ParseTables(itemHtml)
	if (items.Length < 40)
		throw Error("too few items found (" items.Length ")")
	mobs := NxR_ParseTables(mobHtml)
	if (mobs.Length < 10)
		throw Error("too few mobs found (" mobs.Length ")")
	now := FormatTime(A_Now, "yyyy-MM-dd HH:mm")
	upd := NxR_ParseUpdates(updateHtml)
	txt := "[meta]`r`nversion=3`r`nsource=" source "`r`nupdated=" now "`r`npages=" sm.pages "`r`n"
	txt .= "latestUpdate=" upd.latest "`r`nlatestUpdateDate=" upd.date "`r`nlatestUpdateUrl=" source "/wiki/updates/`r`n"
	txt .= "`r`n[counts]`r`ntokens=" tokens.Length "`r`nfields=" fieldNames.Length "`r`nbees=" sm.bees.Length "`r`nitems=" items.Length "`r`nmobs=" mobs.Length "`r`n"
	if (upd.items.Length > 0) {
		txt .= "`r`n[updates]`r`n"
		for u in upd.items
			txt .= u.date "=" u.title "`r`n"
	}
	txt .= "`r`n[tokens]`r`n"
	for t in tokens
		txt .= t[1] "=" t[2] "`r`n"
	txt .= "`r`n[fields]`r`n"
	for n in fieldNames
		txt .= n "=1`r`n"
	if (infoLines != "")
		txt .= "`r`n[fieldinfo]`r`n" infoLines
	txt .= "`r`n[bees]`r`n"
	for n in sm.bees
		txt .= n "=1`r`n"
	txt .= "`r`n[items]`r`n"
	for it in items
		txt .= it[1] "=" it[2] "`r`n"
	txt .= "`r`n[mobs]`r`n"
	for mb in mobs
		txt .= mb[1] "=" mb[2] "`r`n"
	return {text: txt, updated: now, pages: sm.pages, tokens: tokens.Length
		, fields: fieldNames.Length, bees: sm.bees.Length, items: items.Length, mobs: mobs.Length
		, update: upd.latest, updateDate: upd.date}
}

; Runs one research pass and saves lib\nxai_knowledge.ini. Never throws.
; Returns {ok, error, report, updated, pages, tokens, fields, bees, items, mobs, update, updateDate}.
NxAI_ResearchRun(source := "") {
	res := {ok: 0, error: "", report: "", updated: "", pages: 0, tokens: 0, fields: 0, bees: 0, items: 0, mobs: 0, update: "", updateDate: ""}
	path := NxR_KnowledgePath()
	tmp := path ".tmp"
	try {
		if (source = "" || !RegExMatch(source, "i)^https://[a-z0-9.-]+/?$"))
			source := NxAI_ResearchCfg().source
		source := RTrim(source, "/")
		xml := NxR_HttpGet(source "/sitemap.xml")
		tokenHtml := NxR_HttpGet(source "/wiki/ability-tokens/")
		itemHtml := NxR_HttpGet(source "/wiki/items/")
		mobHtml := NxR_HttpGet(source "/wiki/mobs/")
		fieldPages := NxR_FetchFieldPages(source)
		; The Updates page is optional: a failed request keeps the rest of the research.
		updateHtml := ""
		try updateHtml := NxR_HttpGet(source "/wiki/updates/")
		catch {
		}
		b := NxR_BuildKnowledge(source, xml, tokenHtml, itemHtml, mobHtml, fieldPages, updateHtml)
		f := FileOpen(tmp, "w", "UTF-8")
		if !IsObject(f)
			throw Error("cannot write " tmp)
		f.Write(b.text)
		f.Close()
		FileMove(tmp, path, 1)
		res.ok := 1
		res.updated := b.updated
		res.pages := b.pages
		res.tokens := b.tokens
		res.fields := b.fields
		res.bees := b.bees
		res.items := b.items
		res.mobs := b.mobs
		res.update := b.update
		res.updateDate := b.updateDate
		res.report := "Bee Swarm research done: " res.tokens " tokens, " res.fields " fields, " res.bees " bees, " res.items " items, " res.mobs " mobs (" res.pages " wiki pages, " res.updated ")."
		if (res.update != "")
			res.report .= " Game update: " res.update (res.updateDate != "" ? " (" res.updateDate ")" : "") "."
	} catch as e {
		res.error := e.Message
		res.report := "Bee Swarm research failed: " e.Message
		try FileDelete(tmp)
	}
	return res
}
