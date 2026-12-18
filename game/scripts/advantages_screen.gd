extends Node
## ADVANTAGES / DISADVANTAGES (GAME.EXE 0x390C5; CHAR08, the 26-button table 0xEEA0D; handlers 0x39BCC-0x3A929; the
## rules are CharacterMaker.set_advantage). A full-screen page with the sparkle fade (S30); Exit returns to the sheet.
## The element rows take the click's column: (x - row x0) / 48, inside the 32 px icon (0x39BE3). Port tooltip line 2
## (hidden by Settings.port_tooltips()): what each option does in play, the gear a limit blocks (inventory.can_use's
## rules, 0x54984), the shield row's no-effect, the element rows' original mode.

signal closed

const CharacterMaker := preload("res://scripts/character_maker.gd")
const MenuScreen := preload("res://scripts/menu_screen.gd")
const SparkleFade := preload("res://scripts/sparkle_fade.gd")
const Settings := preload("res://scripts/settings.gd")
const BsFont := preload("res://scripts/bs_font.gd")

const COL_W := 48            # code (0x39BEC): the element column pitch
const ICON_W := 32           # code (0x39BFB): remainder <= 32 is on an icon
const FLAG_ROLES := ["acute_hearing", "absorb", "rapid", "regen_health", "regen_sp", "athleticism", "adrenaline",
	"no_sp_regen", "no_shield"]
const ELEMENT_ROLES := ["resist", "immune", "low_tol", "crit_weak"]
const FORBID_ROLES := ["forbid_sb", "forbid_lb", "forbid_blunt", "forbid_axe", "forbid_missile"]
const POINTS_AT := Vector2(174, 62)
const MAGERY_CENTER := Vector2(246, 242)
const ON_ART := "CHAR09"                  # code (0x390FD)
const GREY_ART := "CHAR10"                # code (0x39111)
const PORT := {
	"acute_hearing": "port: creatures are heard from further away",
	"absorb": "port: enemy spells that hit you can give you spell points",
	"rapid": "port: healing spells and potions heal twice as much",
	"regen_health": "port: health slowly comes back by itself",
	"regen_sp": "port: spell points slowly come back by itself",
	"athleticism": "port: faster on foot and higher jumps",
	"adrenaline": "port: fights better when badly wounded",
	"magery_down": "port: spell points = INT x this multiplier",
	"magery_up": "port: spell points = INT x this multiplier",
	"no_sp_regen": "port: spell-point potions and items don't work for you",
	"no_shield": "port: no effect in the game (there are no shields)",
	"resist": "port: better saves against %s",
	"immune": "port: no damage from %s",
	"low_tol": "port: worse saves against %s",
	"crit_weak": "port: full damage from %s, no save",
}
const ORIGINAL_ELEMENTS := "original mode: no effect in play"

var sheet: Node = null
var screen: CanvasLayer = null
var _over := Node2D.new()


func cls() -> Dictionary:
	return sheet.cls


func adv() -> Dictionary:
	return sheet.cls["advantages"]


func table() -> Array:
	return CharacterMaker.tables().get("tables", {}).get("ADVANTAGES", {}).get("buttons", [])


func role_index(role: String) -> int:
	var t := table()
	for i in t.size():
		if t[i]["role"] == role:
			return i
	return -1


func _ready() -> void:
	screen = MenuScreen.new()
	screen.place = MenuScreen.Place.FULL
	add_child(screen)
	screen.layer = 15
	screen.pressed.connect(_on_pressed)
	screen.other_key.connect(func(e: InputEventKey) -> void:
		if e.keycode == KEY_ESCAPE:
			exit())
	_over.draw.connect(_draw_over)
	screen.root.add_child(_over)
	screen.root.move_child(_over, screen.root.get_child_count() - 3)


func open(_which := "advantages") -> void:
	screen.setup(CharacterMaker.tables().get("pictures", {}).get("ADVANTAGES", "CHAR08"), table())
	_port_tooltips()
	screen.open(true)
	_over.queue_redraw()
	var h: Array = CharacterMaker.tables().get("help", {}).get("ADVANTAGES", [])
	if not h.is_empty():
		sheet.help.queue_auto(int(h[0][0]), int(h[0][1]), null)   # port: the page's help, the first time


func exit() -> void:
	screen.close()
	closed.emit()


func _process(_delta: float) -> void:
	if screen.is_open and screen.tooltip == "":
		_element_tooltips()


## The element rows' tooltips carry "%s": filled with the element under the cursor.
func _element_tooltips() -> void:
	var names: Array = CharacterMaker.tables().get("strings", {}).get("element_names", {}).get("texts", [])
	var t := table()
	for role: String in ELEMENT_ROLES:
		var i := role_index(role)
		var r: Rect2 = screen.buttons[i]["rect"]
		var col := clampi(int((screen._mouse.x - r.position.x) / COL_W), 0, 4)
		var base := str(t[i].get("tooltip", ""))
		var nm: String = str(names[col]) if col < names.size() else ""
		var line := base % nm if base.contains("%s") else base
		if Settings.port_tooltips():
			line += "  " + (ORIGINAL_ELEMENTS if Settings.original_creation_elements() else str(PORT[role]) % nm)
		screen.buttons[i]["tooltip"] = line


func _port_tooltips() -> void:
	if not Settings.port_tooltips():
		return
	var t := table()
	for i in t.size():
		var role := str(t[i]["role"])
		var extra := ""
		if PORT.has(role) and not ELEMENT_ROLES.has(role):
			extra = PORT[role]
		elif role.begins_with("armour"):
			extra = "port: " + blocked_armour()
		elif role.begins_with("material"):
			extra = "port: " + blocked_material()
		elif FORBID_ROLES.has(role):
			extra = "port: those weapons can't be readied"
		if extra != "":
			screen.buttons[i]["tooltip"] = str(t[i].get("tooltip", "")) + "  " + extra


## inventory.can_use (0x54984): armour heavier than the limit, or none at all at 0.
func blocked_armour() -> String:
	var names: Array = CharacterMaker.tables().get("strings", {}).get("armour_names", {}).get("texts", [])
	var lim := int(adv()["armour_limit"])
	if lim >= 3:
		return "blocks no armour"
	if lim == 0:
		return "blocks all armour"
	var out := []
	for k in range(lim + 1, 4):
		out.append(str(names[k]) if k < names.size() else "")
	return "blocks: " + ", ".join(out)


func blocked_material() -> String:
	var names: Array = CharacterMaker.tables().get("strings", {}).get("material_names", {}).get("texts", [])
	var lim := int(adv()["material_limit"])   # 1-10: materials 0 .. lim - 1 allowed
	if lim >= 10:
		return "blocks no material"
	return "blocks %s and better weapons and armour" % (str(names[lim]) if lim < names.size() else "")


func _on_pressed(i: int) -> void:
	if sheet.help.is_open():
		return
	var role := str(table()[i]["role"])
	var r: Rect2 = screen.buttons[i]["rect"]
	var p: Vector2 = screen.last_click
	var res := ""
	if role == "exit":
		exit()
		return
	if role == "help":
		var h: Array = CharacterMaker.tables().get("help", {}).get("ADVANTAGES", [])
		if not h.is_empty():
			sheet.help.show_topic(int(h[0][0]), int(h[0][1]), null)
		return
	if FLAG_ROLES.has(role):
		res = CharacterMaker.set_advantage(cls(), role, not bool(adv()[role]))
	elif ELEMENT_ROLES.has(role):
		var off := int(p.x - r.position.x)
		if off % COL_W > ICON_W:
			return
		var e := clampi(off / COL_W, 0, 4)
		res = CharacterMaker.set_advantage(cls(), role, int(adv()[role]) & (1 << e) == 0, e)
	elif FORBID_ROLES.has(role):
		var b := FORBID_ROLES.find(role)
		res = CharacterMaker.set_advantage(cls(), "forbidden", int(adv()["forbidden"]) & (1 << b) == 0, b)
	elif role == "magery_down" or role == "magery_up":
		var cur: int = CharacterMaker.MAGERY.find(int(adv()["sp_mult"]))
		var to := cur + (1 if role == "magery_up" else -1)
		if to >= 0 and to < CharacterMaker.MAGERY.size():
			res = CharacterMaker.set_advantage(cls(), "magery", to)
	elif role.begins_with("armour") or role.begins_with("material"):
		var f := "armour_limit" if role.begins_with("armour") else "material_limit"
		var to := int(adv()[f]) + (1 if role.ends_with("_up") else -1)
		var lo := 0 if f == "armour_limit" else 1
		var hi := 3 if f == "armour_limit" else 10
		if to >= lo and to <= hi:
			res = CharacterMaker.set_advantage(cls(), f, to)
	if res != "" and CharacterMaker.tables().get("strings", {}).has(res):
		screen.message(CharacterMaker.message(res))
	_port_tooltips()
	_over.queue_redraw()


func label_white(role: String) -> bool:
	return bool(adv().get(role, false))


func greyed(role: String) -> bool:
	return CharacterMaker.EXCLUSIVE.has(role) and bool(adv()[CharacterMaker.EXCLUSIVE[role]])


func element_dimmed(row: String, e: int) -> bool:
	return CharacterMaker._excluded(adv(), row, e)


func _region(art: String, r: Rect2) -> void:
	var t := MenuScreen.texture(art)
	if t != null:
		_over.draw_texture_rect_region(t, r, r)


## Every rect whose state shows: [rect, art].
func state_regions() -> Array:
	var out := []
	var t := table()
	for role: String in FLAG_ROLES:
		var a: Array = t[role_index(role)]["rect"]
		var r := Rect2(a[0], a[1], a[2] - a[0] + 1, a[3] - a[1] + 1)
		if label_white(role):
			out.append([r, ON_ART])
		elif greyed(role):
			out.append([r, GREY_ART])
	for role: String in ELEMENT_ROLES:
		var a: Array = t[role_index(role)]["rect"]
		for e in 5:
			var icon := Rect2(float(a[0]) + e * COL_W, a[1], ICON_W + 1, a[3] - a[1] + 1)
			if int(adv()[role]) & (1 << e):
				out.append([icon, ON_ART])
			elif element_dimmed(role, e):
				out.append([icon, GREY_ART])
	for b in 5:
		if int(adv()["forbidden"]) & (1 << b):
			var a: Array = t[role_index(FORBID_ROLES[b])]["rect"]
			out.append([Rect2(a[0], a[1], a[2] - a[0] + 1, a[3] - a[1] + 1), ON_ART])
	return out


func _draw_over() -> void:
	var f2: RefCounted = BsFont.load_font(1)
	var t := table()
	for e: Array in state_regions():
		_region(e[1], e[0])
	if f2 == null:
		return
	var st: Dictionary = CharacterMaker.tables().get("strings", {})
	f2.draw(_over, POINTS_AT, str(int(cls()["points"])))
	var mg: Array = st.get("magery_labels", {}).get("texts", [])
	var mi: int = CharacterMaker.MAGERY.find(int(adv()["sp_mult"]))
	if mi >= 0 and mi < mg.size():
		f2.draw(_over, Vector2(MAGERY_CENTER.x - f2.measure(str(mg[mi])) / 2.0, MAGERY_CENTER.y), str(mg[mi]))
	var an: Array = st.get("armour_names", {}).get("texts", [])
	var mn: Array = st.get("material_names", {}).get("texts", [])
	var ar: Array = t[role_index("armour_down")]["rect"]
	var mr: Array = t[role_index("material_down")]["rect"]
	var a_text: String = str(an[int(adv()["armour_limit"])]) if int(adv()["armour_limit"]) < an.size() else ""
	var m_text: String = str(mn[int(adv()["material_limit"]) - 1]) if int(adv()["material_limit"]) - 1 < mn.size() else ""
	f2.draw(_over, Vector2(464 - f2.measure(a_text) / 2.0, float(ar[1])), a_text)
	f2.draw(_over, Vector2(464 - f2.measure(m_text) / 2.0, float(mr[1])), m_text)
