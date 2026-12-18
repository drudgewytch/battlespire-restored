extends Node
## The level's written things: plaques (STRU 114) and riddles (STRU 113), level-owned
## so any player can use them. A body of such an object carries meta "level_text"; the player's use goes here
## after the range check (code: use only, 192 units).

const BsText := preload("res://scripts/bs_text.gd")
const BsFont := preload("res://scripts/bs_font.gd")
const Settings := preload("res://scripts/settings.gd")
const PLAQUE_WIDTH := 600      # code: mode 2 wraps plaques at 600 px

var plaques := {}       # object id -> RSC id
var riddles := {}       # object id -> [question id, answer id] (removed once solved)
var rsc := {}           # "id" -> [variants]
var names := {}         # build/text/names.json
var messages: Node = null
var riddle_screen: Node = null
var _rng := RandomNumberGenerator.new()


func setup(objects: Array, bodies: Dictionary, records: Dictionary, name_table: Dictionary, message_line: Node) -> void:
	rsc = records
	names = name_table
	messages = message_line
	_rng.randomize()
	for o: Dictionary in objects:
		var id := int(o["id"])
		if o.get("plaque") != null:
			plaques[id] = int(o["plaque"])
		if o.get("riddle") is Array:
			riddles[id] = o["riddle"]
		if (plaques.has(id) or riddles.has(id)) and bodies.get(id) is Node:
			(bodies[id] as Node).set_meta("level_text", self)
			(bodies[id] as Node).set_meta("object_id", id)


## A record's text (a random variant: code 0x3C08A); "" if missing.
func record(id: int) -> String:
	var v: Variant = rsc.get(str(id))
	if not (v is Array) or v.is_empty():
		return ""
	var t := str(v[_rng.randi_range(0, v.size() - 1)])
	# The data marks a plaque's description with the conversation's narration brackets ([[ ... ]], The Soul Cairn's
	# window); the text routine prints them as written (Settings.original_text_marks keeps that)
	return t if Settings.original_text_marks() else t.replace("[[", "").replace("]]", "")


func macros(who: Node) -> Dictionary:
	var full := str(who.get("stats").get("name", "")) if who and who.get("stats") is Dictionary else ""
	var sex := str(who.sex()) if who and who.has_method("sex") else "M"
	var comp: Array = names.get("companion", {}).get(sex, ["", ""])
	return {"PCN": full, "PCF": full.split(" ")[0] if full != "" else "", "APF": comp[0], "APS": comp[1]}


## The plaque part of a use (after the object's links): its lines go up sticky. True if it showed something.
func read(id: int, who: Node) -> bool:
	if not plaques.has(id) or messages == null:
		return false
	var t := record(int(plaques[id]))
	if t == "":
		return false
	var f: RefCounted = BsFont.load_font(1)
	var measure := func(s: String) -> int: return f.measure(s) if f else s.length() * 8
	messages.show_sticky(BsText.mode2(t, measure, PLAQUE_WIDTH, macros(who)))
	return true


## True while the object still asks a riddle instead of firing its links (code 0x4ABA1 -> 0x3CC72).
func asks(id: int) -> bool:
	return riddles.has(id)


func ask(id: int, who: Node) -> bool:
	if riddle_screen == null or not riddles.has(id):
		return false
	return riddle_screen.ask(id, who)
