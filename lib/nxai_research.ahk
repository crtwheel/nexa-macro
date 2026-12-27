/*
Nexa Macro - NxAI auto research (Bee Swarm knowledge file)

This file is part of Nexa Macro. Our source code will always be open and available.

Nexa Macro is free software: you can redistribute it and/or modify it under the terms of the GNU General Public License as published by the Free Software Foundation,
either version 3 of the License, or (at your option) any later version.

Nexa Macro is distributed in the hope that it will be useful, but WITHOUT ANY WARRANTY; without even the implied warranty of MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See the GNU General Public License for more details.

You should have received a copy of the GNU General Public License along with Nexa Macro (see LICENSE.md). If not, see <https://www.gnu.org/licenses/>.

NxAI auto research (v2.0.0)
---------------------------
The hidden background worker looks at the public Bee Swarm Simulator community wiki
(beeswarmsimulatorwiki.com by default, [research] source in lib\nxai_model.ini) every
[research] everyDays days and saves what it finds in lib\nxai_knowledge.ini:

  [meta]    version, source, updated (yyyy-MM-dd HH:mm), page count
  [counts]  tokens, fields, bees, items, mobs
  [tokens]  name=ability-token section     (from the Ability Tokens page)
  [fields]  name=1                           (field pages listed in the wiki sitemap)
  [bees]    name=1                           (bee pages listed in the wiki sitemap)
  [items]   name=item category               (from the Items page tables)
  [mobs]    name=mob category                (from the Mobs page tables)

The rest of NxAI never needs the internet: it reads the saved knowledge file offline.
Only plain HTTPS GET requests are sent (sitemap.xml and three wiki pages); nothing about
the user or the game is uploaded. The knowledge file ships with the macro so the first
run works offline; the worker refreshes it automatically when it gets old.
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
		, tokens: Map(), fields: Map(), bees: Map(), items: Map(), mobs: Map(), counts: Map()}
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
			case "counts":
				if IsNumber(val)
					out.counts[key] := Integer(val + 0)
			case "tokens":
				out.tokens[key] := val
			case "fields":
				out.fields[key] := val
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

; One-line status for the NxAI tab and logs.
NxAI_ResearchInfoShort() {
	k := NxAI_KnowledgeRead()
	if !k.exists
		return "Bee Swarm knowledge: none yet"
	Get := (name) => k.counts.Has(name) ? k.counts[name] : 0
	s := "Bee Swarm knowledge: " Get("tokens") " tokens, " Get("fields") " fields, " Get("bees") " bees, " Get("items") " items, " Get("mobs") " mobs"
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
	wr.SetRequestHeader("User-Agent", "NexaMacro/2.0 NxAI research (local Bee Swarm knowledge)")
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

; Builds the knowledge INI text from the downloaded pages.
NxR_BuildKnowledge(source, xml, tokenHtml, itemHtml, mobHtml) {
	sm := NxR_ParseSitemap(xml)
	if (sm.pages < 50)
		throw Error("sitemap has too few pages (" sm.pages ")")
	if (sm.fields.Length < 10)
		throw Error("sitemap lists too few fields (" sm.fields.Length ")")
	if (sm.bees.Length < 20)
		throw Error("sitemap lists too few bees (" sm.bees.Length ")")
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
	txt := "[meta]`r`nversion=1`r`nsource=" source "`r`nupdated=" now "`r`npages=" sm.pages "`r`n"
	txt .= "`r`n[counts]`r`ntokens=" tokens.Length "`r`nfields=" sm.fields.Length "`r`nbees=" sm.bees.Length "`r`nitems=" items.Length "`r`nmobs=" mobs.Length "`r`n"
	txt .= "`r`n[tokens]`r`n"
	for t in tokens
		txt .= t[1] "=" t[2] "`r`n"
	txt .= "`r`n[fields]`r`n"
	for n in sm.fields
		txt .= n "=1`r`n"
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
		, fields: sm.fields.Length, bees: sm.bees.Length, items: items.Length, mobs: mobs.Length}
}

; Runs one research pass and saves lib\nxai_knowledge.ini. Never throws.
; Returns {ok, error, report, updated, pages, tokens, fields, bees, items, mobs}.
NxAI_ResearchRun(source := "") {
	res := {ok: 0, error: "", report: "", updated: "", pages: 0, tokens: 0, fields: 0, bees: 0, items: 0, mobs: 0}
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
		b := NxR_BuildKnowledge(source, xml, tokenHtml, itemHtml, mobHtml)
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
		res.report := "Bee Swarm research done: " res.tokens " tokens, " res.fields " fields, " res.bees " bees, " res.items " items, " res.mobs " mobs (" res.pages " wiki pages, " res.updated ")."
	} catch as e {
		res.error := e.Message
		res.report := "Bee Swarm research failed: " e.Message
		try FileDelete(tmp)
	}
	return res
}
