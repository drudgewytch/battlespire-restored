extends RefCounted
## The conversation engine (GAME.EXE 0x584C6-0x59D62). It interprets the
## scripts exported by bsre.talk exactly as the original does, quirks included:
## - opening line: the first true `talkcheck` row, else the `talktable` row picked by a per-creature-type counter
##   (First, Second, Third, Fourth +; non-monsters always First); `GotoRandom` rolls the `random` ranges
## - replies: the rows from the line on whose replycode characters 4-5 match the saycode's, shown when all three checks
##   are true (an empty check is true)
## - expressions: `&flag`, `true`, `and`, `or`, `not`, left to right without precedence; other words are
##   ignored; a cell of only ignored words is false; operands without an operator overwrite the result.
## Pure logic: the screen shows what it returns and the action dispatcher runs the actions.

const TalkFlags := preload("res://scripts/talk_flags.gd")
const Settings := preload("res://scripts/settings.gd")
const RANGE := "(\\d\\d)-(\\d\\d):\\s*(\\S+)"

var scripts: Dictionary          # code -> {"name", "tables", "lines"} (build/talk/scripts.json)
var flags: TalkFlags
var counters := {}               # creature type -> conversations so far (code 0x401D44)
var reset_flags: Array = []      # flag names forced to 0 at every start (GAME.EXE 0xD6C30; build/talk/codes.json)
var code := ""
var talker := 0
var rng := RandomNumberGenerator.new()
var _range := RegEx.create_from_string(RANGE)
## The Scamps' bare `ScampMad` / `SKNoTalk` (code 0x58D4E ignores a word without '&') read as flags made one angry
## Scamp's opening every Scamp's; the original's openings are the counter's lines and its roll.
const OPENINGS_AS_WRITTEN := ["SK1"]
var _as_written := false   # true while such a talkcheck block is read


func _init(all_scripts: Dictionary, flag_store: TalkFlags) -> void:
	scripts = all_scripts
	flags = flag_store
	counters = flag_store.counters
	rng.randomize()


func eval(expr: String, who: int) -> bool:
	var result := false
	var op := ""
	var negate := false
	for tok in expr.split(" ", false):
		var t := tok.strip_edges().to_lower()
		if t == "and" or t == "or":
			op = t
		elif t == "not":
			negate = not negate
		else:
			var f := flag_of(tok)
			if t != "true" and f == "":
				continue   # code: other words are ignored
			var v := t == "true" or flags.get_flag(f, who) != 0
			if negate:
				v = not v
				negate = false
			if op == "and":
				result = result and v
			elif op == "or":
				result = result or v
			else:
				result = v      # quirk: no operator, the operand overwrites
			op = ""
	return result


## The flag a check word reads ("" = a word the engine ignores). code (0x58D4E): only `&` words are flags. data
## fixes (TALK DATA; Settings.original_talk_data keeps the original): a word written without its `&` that names a
## flag the scripts know is that flag, and a flag nothing sets that is one letter from exactly one flag something
## sets is read as that flag (the scripts' typos).
func flag_of(tok: String) -> String:
	var t := tok.strip_edges()
	var low := t.to_lower()
	if low == "" or low in ["and", "or", "not", "true"]:
		return ""
	if Settings.original_talk_data() or _as_written:
		return t if t.begins_with("&") else ""
	_build_fixes()
	var h := TalkFlags.hash_name(t)
	if _typos.has(h):
		return str(_typos[h])
	if t.begins_with("&") or _known.has(h):
		return t
	return ""


func _check(cell: String, who: int) -> bool:
	return cell.strip_edges() == "" or eval(cell, who)


## Start a conversation; {} if the code has no script for this sex (code: needs a table and a lines file).
func open(talk_code: String, sex: String, who: int, creature_type: int, is_monster: bool, with_rng: RandomNumberGenerator = null) -> Dictionary:
	if with_rng != null:
		rng = with_rng
	var s: Dictionary = scripts.get(talk_code.to_upper(), {})
	var tables: Dictionary = s.get("tables", {})
	var table: Dictionary = tables.get(sex, tables.get("B", {}))
	if table.is_empty() or s.get("lines", []).is_empty():
		return {}
	code = talk_code.to_upper()
	talker = who
	_as_written = code in OPENINGS_AS_WRITTEN
	for row: Array in table.get("talkcheck", []):
		for tok in str(row[0]).split(" ", false):
			if tok.begins_with("&"):
				flags.register_local(tok, who)
			elif flag_of(tok) != "" and _private(flag_of(tok), talk_code.to_upper()):
				flags.register_local(flag_of(tok), who)   # a word missing its '&' only this script uses
	var opening := ""
	for row: Array in table.get("talkcheck", []):
		if eval(str(row[0]), who):
			opening = str(row[1])
			break
	_as_written = false
	if opening == "":
		var tt: Array = table.get("talktable", [])
		var n := 0
		if is_monster:
			n = mini(flags.count_talk(creature_type), 3)
		opening = str(tt[mini(n, tt.size() - 1)]) if not tt.is_empty() else ""
		if opening.to_lower() == "gotorandom":
			opening = _random(table.get("random", []))
	return say(opening)


## True when every opening `talk_code` can give (the talkcheck rows' lines, the talk table's, its random ranges') that
## the lines file has is a narration line ("[[": the message line, no conversation), i.e. the creature only ever
## refuses. False for a script with no such opening.
func narration_only(talk_code: String, sex: String) -> bool:
	var s: Dictionary = scripts.get(talk_code.to_upper(), {})
	var tables: Dictionary = s.get("tables", {})
	var table: Dictionary = tables.get(sex, tables.get("B", {}))
	var opens := []
	for row: Array in table.get("talkcheck", []):
		opens.append(str(row[1]))
	for o: Variant in table.get("talktable", []):
		if str(o).to_lower() == "gotorandom":
			for r: Array in table.get("random", []):
				opens.append(str(r[2]))
		else:
			opens.append(str(o))
	var found := 0
	for o: String in opens:
		for l: Dictionary in s.get("lines", []):
			if o != "" and str(l["say"]).to_upper().begins_with(o.to_upper()):
				if not str(l["text"]).strip_edges().begins_with("[["):
					return false
				found += 1
				break
	return found > 0


func _random(ranges: Array) -> String:
	var roll := rng.randi_range(1, 100)
	for r: Array in ranges:
		if roll >= int(r[0]) and roll <= int(r[1]):
			return str(r[2])
	return ""


func _lines() -> Array:
	return scripts.get(code, {}).get("lines", [])


func _find(saycode: String) -> int:
	if saycode == "":
		return -1
	var want := saycode.to_upper()
	var lines := _lines()
	for i in lines.size():
		if str(lines[i]["say"]).to_upper().begins_with(want):
			return i
	return -1


## A line and its visible replies: {"say", "text", "name", "replies": [line index], "narration", "end"}; with the data
## fixes, "line_actions": the actions a reply-less line names in its own row (the screen runs them as it is shown).
func say(saycode: String) -> Dictionary:
	var lines := _lines()
	var i := _find(saycode)
	var out := {"say": saycode, "text": "", "name": str(scripts.get(code, {}).get("name", "")), "replies": [],
		"narration": false, "end": i < 0 or saycode.to_upper() == "END"}
	if i < 0:
		return out
	var row: Dictionary = lines[i]
	out["text"] = str(row["text"])
	out["narration"] = out["text"].begins_with("[[")
	for j: int in line_rows(code, i):
		var r: Dictionary = lines[j]
		var ok := true
		for c in r["checks"]:
			ok = ok and _check(str(c), talker)
		if ok:
			out["replies"].append(j)
	# code (0x583D1 -> 0x59BFD): only a clicked reply notes its SET1 and runs its actions, so a line with no replies
	# that names them in its own row never does (scripts' error); noted and run as the line is shown
	if str(row["reply"]) == "" and not out["end"] and not Settings.original_talk_data():
		for n: String in set_names(str(row["set1"])):
			flags.set_flag(n, talker)
		var acts := split_actions(str(row["action"]))
		if not acts.is_empty():
			out["line_actions"] = acts
	return out


## Byte compare. data fixes (TALK DATA): case ignored; a line whose own reply's key names no line uses that key; a
## reply row missing its code continues the list; a row no line lists, whose key names exactly one line, is listed
## there (unless that line already lists the same reply).
func line_rows(talk_code: String, i: int) -> Array:
	var lines: Array = scripts.get(talk_code, {}).get("lines", [])
	if i < 0 or i >= lines.size():
		return []
	var fix := not Settings.original_talk_data()
	var out := _run_rows(lines, i, fix)
	if fix:
		_build_fixes()
		for j: int in _orphans.get(talk_code, {}).get(i, []):
			if not out.has(j):
				out.append(j)
	return out


static func _key(s: String, fix: bool) -> String:
	var k := s.substr(3, 2)
	return k.to_upper() if fix else k


static func _run_rows(lines: Array, i: int, fix: bool) -> Array:
	var key := _group_key(lines, i, fix)
	var out := []
	if key.length() < 2:
		return out
	var top := i
	while top > 0 and str(lines[top - 1]["reply"]) != "" and _key(str(lines[top - 1]["reply"]), fix) == key:
		top -= 1
	for j in range(top, lines.size()):
		var r: Dictionary = lines[j]
		if str(r["reply"]) != "" and _key(str(r["reply"]), fix) == key:
			out.append(j)
		elif fix and j > i and _missing_code(r):
			out.append(j)   # a reply row whose reply code was left out
		else:
			break
	return out


## A row with a reply's text and no say or reply code (scripts' error: code 0x584C6 stops the line's list there).
static func _missing_code(r: Dictionary) -> bool:
	return str(r["say"]) == "" and str(r["reply"]) == "" and str(r["pc"]).strip_edges() != ""


static func _group_key(lines: Array, i: int, fix: bool) -> String:
	var row: Dictionary = lines[i]
	var key := _key(str(row["say"]), fix)
	var own := str(row["reply"]).to_upper().substr(3, 2)
	if fix and own != "" and own != key and _lines_with_key(lines, own).is_empty():
		return own
	return key


static func _lines_with_key(lines: Array, key: String) -> Array:
	var out := []
	for i in lines.size():
		if str(lines[i]["say"]) != "" and str(lines[i]["say"]).to_upper().substr(3, 2) == key:
			out.append(i)
	return out


## SET1 names: the whole cell (code) or, by default (Settings.original_talk_flags), each flag joined by AND.
static func set_names(cell: String) -> PackedStringArray:
	cell = cell.strip_edges()
	if cell == "":
		return PackedStringArray()
	if Settings.original_talk_flags():
		return PackedStringArray([cell])
	var out := PackedStringArray()
	for n in RegEx.create_from_string("(?i)\\s+AND\\s+").sub(cell, "\n", true).split("\n", false):
		if n.strip_edges() != "":
			out.append(n.strip_edges())
	return out


## An ACTION cell's actions (joined by AND).
static func split_actions(cell: String) -> Array:
	var out: Array = []
	for a in RegEx.create_from_string("(?i)\\s+AND\\s+").sub(cell, "\n", true).split("\n", false):
		if a.strip_edges() != "":
			out.append(a.strip_edges())
	return out


# --- the data fixes' tables, built once from the scripts (TALK DATA) ------------------------------------------------
var _fixes_built := false
var _known := {}     # flag hash -> true: every flag a script sets (SET1 names) or names with '&', the rules' and the engine's
var _typos := {}     # flag hash -> name: a flag something reads but nothing sets, one letter from exactly one set flag
var _orphans := {}   # code -> {line index: [row indices]} (line_rows)
var _users := {}     # flag hash -> {code: true}: the scripts that set or read it (words with or without '&')
var rule_names: Array = []   # the item rules' flag names (conversation_screen.load_data; they count as set)
var book_flags: Array = []   # the level's script flags (books and STRU 119 objects, code 0x53BA7 / 0x59755; they count as set)


func _build_fixes() -> void:
	if _fixes_built:
		return
	_fixes_built = true
	var sets := {}
	for n: Variant in rule_names + reset_flags + book_flags + ["PCMale", "PCFemale"]:
		sets[TalkFlags.hash_name(str(n))] = str(n).replace("&", "").to_upper()
	var read := {}
	for c: String in scripts:
		for l: Dictionary in scripts[c].get("lines", []):
			for n in RegEx.create_from_string("(?i)\\s+AND\\s+").sub(str(l["set1"]).strip_edges(), "\n", true).split("\n", false):
				if n.strip_edges() != "":
					sets[TalkFlags.hash_name(n)] = n.strip_edges().replace("&", "").to_upper()
			for cell: Variant in l["checks"]:
				for tok in str(cell).split(" ", false):
					if tok.begins_with("&"):
						read[TalkFlags.hash_name(tok)] = tok.replace("&", "").to_upper()
		for t: Variant in (scripts[c].get("tables", {}) as Dictionary).values():
			for row: Array in (t as Dictionary).get("talkcheck", []):
				for tok in str(row[0]).split(" ", false):
					if tok.begins_with("&"):
						read[TalkFlags.hash_name(tok)] = tok.replace("&", "").to_upper()
	_known = sets.duplicate()
	_known.merge(read)
	# a bare word may be a typo too: words of talkchecks and checks that aren't flags yet
	for c: String in scripts:
		var cells := []
		for l: Dictionary in scripts[c].get("lines", []):
			cells.append_array(l["checks"])
		for t: Variant in (scripts[c].get("tables", {}) as Dictionary).values():
			for row: Array in (t as Dictionary).get("talkcheck", []):
				cells.append(row[0])
		for cell: Variant in cells:
			for tok in str(cell).split(" ", false):
				var w := tok.replace("&", "").to_upper()
				if w in ["AND", "OR", "NOT", "TRUE", ""] or sets.has(TalkFlags.hash_name(w)):
					continue
				var near := []
				for h: int in sets:
					if _one_edit(w, str(sets[h])):
						near.append(str(sets[h]))
				if near.size() == 1:
					_typos[TalkFlags.hash_name(w)] = near[0]
	for c: String in scripts:
		var words := []
		for l: Dictionary in scripts[c].get("lines", []):
			words.append_array(RegEx.create_from_string("(?i)\\s+AND\\s+").sub(str(l["set1"]).strip_edges(), "\n", true).split("\n", false))
			for cell: Variant in l["checks"]:
				words.append_array(str(cell).split(" ", false))
		for t: Variant in (scripts[c].get("tables", {}) as Dictionary).values():
			for row: Array in (t as Dictionary).get("talkcheck", []):
				words.append_array(str(row[0]).split(" ", false))
		for w: String in words:
			var n := w.strip_edges()
			if n.to_lower() in ["and", "or", "not", "true", ""]:
				continue
			var h := TalkFlags.hash_name(n)
			if _typos.has(h):
				h = TalkFlags.hash_name(str(_typos[h]))
			(_users.get_or_add(h, {}) as Dictionary)[c.to_upper()] = true
	for c: String in scripts:
		var lines: Array = scripts[c].get("lines", [])
		var listed := {}
		for i in lines.size():
			if str(lines[i]["say"]) == "":
				continue
			for j: int in _run_rows(lines, i, true):
				if not listed.has(j):
					listed[j] = i
		for j in lines.size():
			var rc := str(lines[j]["reply"])
			if rc == "" or listed.has(j):
				continue
			var cands := _lines_with_key(lines, rc.to_upper().substr(3, 2))
			if cands.size() != 1:
				continue
			var dup := false
			for k: int in _run_rows(lines, int(cands[0]), true):
				dup = dup or _same_reply(lines[k], lines[j])
			if not dup:
				(_orphans.get_or_add(c, {}) as Dictionary).get_or_add(int(cands[0]), []).append(j)


## True when only script `talk_code` sets or reads flag `name` (a bare talkcheck word read as a flag becomes the
## talker's own, as an '&' word would; one other scripts share stays global so they still see it).
func _private(name: String, talk_code: String) -> bool:
	_build_fixes()
	var users: Dictionary = _users.get(TalkFlags.hash_name(name), {})
	return users.size() == 1 and users.has(talk_code)


static func _same_reply(a: Dictionary, b: Dictionary) -> bool:
	return str(a["pc"]) == str(b["pc"]) and str(a["goto"]).to_upper() == str(b["goto"]).to_upper() \
		and str(a["action"]) == str(b["action"]) and str(a["set1"]) == str(b["set1"]) and str(a["checks"]) == str(b["checks"])


## True when `a` and `b` differ by exactly one inserted, deleted or changed letter.
static func _one_edit(a: String, b: String) -> bool:
	if a == b or absi(a.length() - b.length()) > 1:
		return false
	var i := 0
	while i < mini(a.length(), b.length()) and a[i] == b[i]:
		i += 1
	if a.length() == b.length():
		return a.substr(i + 1) == b.substr(i + 1)
	if a.length() > b.length():
		return a.substr(i + 1) == b.substr(i)
	return a.substr(i) == b.substr(i + 1)


## The player picks the reply on line `index`: {"history", "actions": [String], "next": saycode or "END"}.
func choose(index: int) -> Dictionary:
	var row: Dictionary = _lines()[index]
	# code (0x59C1F -> 0x595AC): the whole SET1 cell is hashed as one name, so a cell of several flags joined by AND
	# sets none of them (original data bug); modern default: each named flag (Settings.original_talk_flags)
	var patch: Dictionary = {} if Settings.original_talk_data() else REPLY_FIXES.get(str(row["reply"]).strip_edges().to_upper(), {})
	for n: String in set_names(str(patch.get("set1", row["set1"]))):
		flags.set_flag(n, talker)
	var action := str(patch.get("action", row["action"]))
	if action.strip_edges() == "" and not Settings.original_talk_data():
		for pc: String in ATTACK_REPLIES.get(code, []):
			if str(row["pc"]).strip_edges().begins_with(pc):
				action = "MonsterAttack"   # data fix (TALK DATA): an insult ends the talk in a fight
	return {"history": str(row["pc"]), "actions": split_actions(action), "next": _goto(str(patch.get("goto", row["goto"])))}


## - WR1A2D: a banishing reply (it needs the same book as the others) with no goto and no action: it ended the talk
##   and the wraith stayed; now as its twin WR1A1E.
## - XM1A4C: the neonymic reply went straight to XM1A81, so line XM1A61 (no row leads to it) and its banishing reply
##   were never seen; it goes by XM1A61, whose deal reply leads on (XM1A71 -> XM1A81) as before.
## - JM1B3C: leaving early ended the talk without &JacielScram, which the other speaker's follow-up checks; it is set
##   as by JM1B41, the other way out.
const REPLY_FIXES := {
	"WR1A2D": {"goto": "END", "action": "Kill AND WraithMeltSFX"},
	"XM1A4C": {"goto": "XM1A61"},
	"JM1B3C": {"set1": "&JacielScram"},
}


## data fix (TALK DATA; Settings.original_talk_data keeps the data): replies that insult the speaker and end the
## conversation with no action, so it went back to waiting and never fought; the same conversation's other hostile
## endings attack (MonsterAttack). Talk code -> the replies' openings.
const ATTACK_REPLIES := {"FT1": ["Who you calling brittle", "I'll shatter you"]}


func _goto(g: String) -> String:
	g = g.strip_edges()
	if g == "" or g.to_upper() == "END":
		return "END"
	var found := _range.search_all(g)
	if found.is_empty():
		return g
	# code (0x59CB6-0x59D31): one roll of 1-100, then each `NN-MM: code` in turn, the first range holding it wins; the
	# walk skips any white space, line breaks too, so a cell written over several file lines is read whole
	var roll := rng.randi_range(1, 100)
	for m in found:
		var lo := int(m.get_string(1))
		var hi := int(m.get_string(2))
		if hi == 0:
			hi = 100
		if roll >= lo and roll <= hi:
			return m.get_string(3)
	return "END"


## Flags rebuilt at every start (code 0x59935): the item rules and the player's sex.
func rebuild_flags(rules: Array, items: Array, sex: String) -> void:
	var was_quiet := flags.quiet
	flags.quiet = true   # this player's own flags, never shared
	_rebuild(rules, items, sex)
	flags.quiet = was_quiet


func _rebuild(rules: Array, items: Array, sex: String) -> void:
	var acc := true
	for r: Dictionary in rules:
		var c: Array = r["checks"]
		var v: bool = acc and has_item(items, int(c[0][0]), int(c[0][1])) and (int(c[1][0]) == -1 or has_item(items, int(c[1][0]), int(c[1][1])))
		if str(r["name"]) == "":
			acc = v          # an unnamed rule chains into the next one
			continue
		if r["negate"]:
			v = not v
		flags.set_flag(str(r["name"]), -1, 1 if v else 0)
		acc = true
	flags.set_flag("PCMale", -1, 1 if sex == "M" else 0)
	flags.set_flag("PCFemale", -1, 1 if sex == "F" else 0)
	if preload("res://scripts/settings.gd").original_talk_reset():
		for n: Variant in reset_flags:
			flags.set_flag(str(n), -1, 0)


## Carried at all: worn or not, and in what the player carries too (code 0x2292D / 0x22782: 0x223C9 goes through every
## item's own contents).
static func has_item(items: Array, type: int, id: int) -> bool:
	for it: Variant in items:
		if not (it is Dictionary):
			continue
		if int(it.get("type", -99)) == type and (id == -1 or int(it.get("id", -1)) == id):
			return true
		if it.get("contents") is Array and has_item(it["contents"], type, id):
			return true
	return false
