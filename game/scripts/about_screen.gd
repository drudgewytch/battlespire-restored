extends "res://scripts/port_panel.gd"
## INFO (R10-10; port screen, not original): the OPTIONS hub's fifth pill. The version, the legal line, the data folder
## with its manifest, and the ways on: CREDITS the CREDITS screen over this one (its DONE comes back here) LICENCES
## this screen's licence page: Godot's licence, its third-party list and their licence texts
##                  (Engine.get_license_text / get_copyright_info / get_license_info) and the converter's notices
##                  (<exe dir>/THIRD-PARTY-NOTICES.txt in a package); its DONE comes back to INFO
##   DONE (Esc)     the hub
## The game never converts the data itself (the installer does, or SETUP on macOS), so INFO only shows where it is.

signal closed

const CreditsScreen := preload("res://scripts/credits_screen.gd")

const TITLE := "INFO"
const LICENCE_TITLE := "LICENCES"
const NAME := "Battlespire Restored"
const BODY := Rect2(44, 50, 552, 270)
const PILL_Y := 404.0              # one row of pills at the panel's foot, on every page
const PAGE := Rect2(44, 50, 552, 340)
const PAGE_LINES := 21
const NOTICES := "THIRD-PARTY-NOTICES.txt"
const LABELS := {"credits": "CREDITS", "licences": "LICENCES", "done": "DONE"}
const TIPS := {"credits": "Who made the game and Battlespire Restored.",
	"licences": "The licences of the engine and the converter's parts.",
	"done": "Back to OPTIONS.", "page_done": "Back to INFO."}
const MAIN_PILLS := ["credits", "licences", "done"]

var page := ""                 # "" (INFO) or "licences"
var pills: Array = []
var licence_lines: Array = []  # wrapped once, on the first visit
var top := 0
var credits: CanvasLayer = null


func _init() -> void:
	super._init()
	place = Place.OVERLAY


func _ready() -> void:
	super._ready()
	pressed.connect(_on_pressed)
	wheel.connect(func(step: int) -> void: scroll(step))
	other_key.connect(_on_key)


static func version() -> String:
	return str(ProjectSettings.get_setting("application/config/version", ""))


func open_about() -> void:
	open(false)
	preload("res://scripts/mouse_mode.gd").set_mode(Input.MOUSE_MODE_VISIBLE)
	show_page("")


func show_page(p: String) -> void:
	page = p
	pills = MAIN_PILLS if p == "" else ["done"]
	buttons = []
	for k in pills.size():
		var id: String = pills[k]
		var r: Rect2
		if p == "":
			r = pill_rect(BODY.position.x + BODY.size.x * (k + 0.5) / pills.size(), PILL_Y, LABELS[id])
		else:
			r = pill_rect(PANEL.get_center().x, PILL_Y, LABELS[id])
		var tip: String = TIPS["page_done"] if p != "" and id == "done" else TIPS[id]
		buttons.append({"rect": r, "key": esc_key if id == "done" else null, "flags": 0x23, "tooltip": tip})
	if p == "licences" and licence_lines.is_empty():
		licence_lines = wrap_lines(licence_text(), PAGE.size.x)
	top = 0
	redraw()


func _sub_open() -> bool:
	return credits != null and credits.is_open


func _on_pressed(i: int) -> void:
	if i >= 0 and i < pills.size() and not _sub_open():
		press(str(pills[i]))


func press(id: String) -> void:
	match id:
		"done":
			if page != "":
				show_page("")
			else:
				close()
				closed.emit()
		"licences":
			show_page("licences")
		"credits":
			open_credits()


func open_credits() -> void:
	if credits == null:
		credits = CreditsScreen.new()
		add_child(credits)
		credits.layer = layer + 1
		credits.buttons[CreditsScreen.B.DONE]["tooltip"] = TIPS["page_done"]
	credits.open_credits()


func scroll(step: int) -> void:
	if page == "licences":
		top = clampi(top + step, 0, maxi(licence_lines.size() - PAGE_LINES, 0))
		redraw()


func _on_key(e: InputEventKey) -> void:
	if page != "licences":
		return
	match e.keycode:
		KEY_UP:
			scroll(-1)
		KEY_DOWN:
			scroll(1)
		KEY_PAGEUP:
			scroll(-PAGE_LINES)
		KEY_PAGEDOWN:
			scroll(PAGE_LINES)


## The licence page's text: Godot's licence, each third-party part with its copyright and licence name, the licence
## texts, then the package's notices file when there is one.
static func licence_text() -> String:
	var parts := PackedStringArray()
	parts.append("%s is free software under the GNU General Public License, version 3 or later (LICENSE.txt beside the game). It comes with no warranty. It contains no game data: it reads the copy of Battlespire you own." % NAME)
	parts.append("%s %s uses the Godot Engine:" % [NAME, version()])
	parts.append(reflow(Engine.get_license_text()))
	parts.append("THIRD-PARTY PARTS OF THE GODOT ENGINE")
	for c: Dictionary in Engine.get_copyright_info():
		for part: Dictionary in c.get("parts", []):
			parts.append("%s: %s (%s)" % [str(c.get("name", "")), "; ".join(PackedStringArray(part.get("copyright", []))),
				str(part.get("license", ""))])
	var info := Engine.get_license_info()
	for k: String in info:
		parts.append("LICENCE: " + k)
		parts.append(reflow(str(info[k])))
	var notices := preload("res://scripts/mac_app.gd").resources_dir().path_join(NOTICES)
	if FileAccess.file_exists(notices):
		parts.append("THE CONVERTER (" + NOTICES + ")")
		parts.append(reflow(FileAccess.get_file_as_string(notices)))
	return "\n".join(parts)


## ("text is wonky"): licence texts come hard-wrapped at about 80 columns, and the page wraps again at its own
## width, leaving lone words ("copy", "rights") on lines of their own. A paragraph's lines are joined into one, so the
## page wraps it once. Kept apart: blank lines, indented or bulleted lines, a line after one ending in ":", and
## "Copyright" lines.
static func reflow(text: String) -> String:
	var out := PackedStringArray()
	for line: String in text.replace("\r\n", "\n").split("\n"):
		var s := line.strip_edges(false, true)
		var starts_new := s == "" or s.begins_with(" ") or s.begins_with("\t") or s.begins_with("-") \
			or s.begins_with("*") or s.begins_with("Copyright")
		if out.size() > 0 and not starts_new:
			var prev := out[out.size() - 1]
			if prev != "" and not prev.ends_with(":"):
				out[out.size() - 1] = prev + " " + s.strip_edges()
				continue
		out.append(s)
	return "\n".join(out)


## The manifest in a line: when and by which converter, and whether the videos and voices are there.
static func manifest_summary(m: Dictionary) -> String:
	if m.is_empty():
		return "No manifest (a developer build, or a conversion that did not finish)."
	var when := str(m.get("converted_at", "?")).left(10)
	var media := "videos and voices included"
	if (m.get("sections", {}) as Dictionary).values().has("no_cd_image") or m.get("cd_image") == false:
		media = "no CD image, so no videos or voices"
	return "Converted %s by converter %s; %s." % [when, str(m.get("converter", "?")), media]


func body_lines() -> Array:
	return [["%s %s" % [NAME, version()], OptionsArt.GOLD], [LEGAL, TEXT],
		["Data folder: %s" % Data.build_dir, TEXT], [manifest_summary(Data.manifest()), DIM_TEXT],
		["Install: %s" % (Data.location_install() if Data.location_install() != "" else "not recorded"), DIM_TEXT]]


func _draw_layer() -> void:
	draw_panel(PANEL)
	draw_title(PANEL.get_center().x, PANEL.position.y + TITLE_Y - 12.0, TITLE if page == "" else LICENCE_TITLE)
	if page == "":
		var y := BODY.position.y
		for l: Array in body_lines():
			y = draw_text(Vector2(BODY.position.x, y), str(l[0]), BODY.size.x, l[1]) + 6.0
	else:
		for k in range(top, mini(top + PAGE_LINES, licence_lines.size())):
			draw_line_text(Vector2(PAGE.position.x, PAGE.position.y + (k - top) * LINE_H), str(licence_lines[k]), TEXT)
	for k in pills.size():
		draw_pill(buttons[k]["rect"], LABELS[pills[k]])


func screen_text() -> String:
	var parts := [TITLE]
	for l: Array in body_lines():
		parts.append(str(l[0]))
	for p: String in pills:
		parts.append(LABELS[p])
	return "\n".join(parts)
