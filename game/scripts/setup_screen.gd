extends "res://scripts/port_panel.gd"
## SETUP (port screen, not original): the notice shown at launch when the player's Battlespire is not set up for this
## version (Data.data_status() not "ok": "missing", "no_manifest" or "outdated"; app.gd launch). The game never
## converts the data itself (decision): the Windows installer finds the install and converts it
## (tools/package/installer.iss), so this screen only says to run the installer again, and its one way out is QUIT
## (Esc). The legal line (port_panel.gd LEGAL) is on it whatever it says. Its panel is sized to the text and centred
## (layout()); before any data exists the title is drawn in the plain face.

signal quit_requested

const TITLE := "SETUP"
const PANEL_W := 600.0
const PAD := 24.0
const HEAD_ART := 38.0            # the lettered title over the body (the player's menu art is there)

## What the notice says for each data status (player's words: the installer "sets up" Battlespire).
const RUN_INSTALLER := "Please run the Battlespire Restored installer again: it finds your copy of Battlespire (GOG or Steam) and sets it up."
const NOTICE := {
	"missing": ["Your copy of Battlespire is not set up for Battlespire Restored yet.", RUN_INSTALLER],
	"no_manifest": ["Setting up your copy of Battlespire did not finish.", RUN_INSTALLER],
	"outdated": ["This version of Battlespire Restored needs your copy of Battlespire set up again.",
		"Please run this version's installer: it finds your copy of Battlespire and sets it up."],
}
const QUIT_LABEL := "QUIT"
const QUIT_TIP := "Quit Battlespire Restored."

var status := ""               # the data's status the notice is for
var panel := Rect2()           # layout(): the panel, the body, the pill's row and the legal line
var body := Rect2()
var pill_y := 0.0
var legal_y := 0.0


func _ready() -> void:
	super._ready()
	pressed.connect(func(_i: int) -> void: press_quit())


## Opens the notice for `for_status` (Data.data_status() when empty).
func open_setup(for_status := "") -> void:
	status = for_status if for_status != "" else Data.data_status()
	print("SETUP: ", status)   # the package check reads this line
	open(false)
	preload("res://scripts/mouse_mode.gd").set_mode(Input.MOUSE_MODE_VISIBLE)
	layout()


func press_quit() -> void:
	quit_requested.emit()


## Sizes and centres the panel around the notice's lines, the QUIT pill and the legal line.
func layout() -> void:
	var w := PANEL_W - 2.0 * PAD
	var head := HEAD_ART   # the title over the body, plain or lettered (no logo art)
	var h := 0.0
	for l: Array in body_lines():
		h += wrap_lines(str(l[0]), w).size() * LINE_H + 4.0
	var total := head + h + 10.0 + PILL_H + 14.0 + wrap_lines(LEGAL, w).size() * LINE_H + 14.0
	var top := maxf(4.0, roundf((480.0 - total) / 2.0))
	panel = Rect2((640.0 - PANEL_W) / 2.0, top, PANEL_W, total)
	body = Rect2(panel.position.x + PAD, top + head, w, h)
	pill_y = body.end.y + 10.0
	legal_y = pill_y + PILL_H + 14.0
	buttons = [{"rect": pill_rect(body.get_center().x, pill_y, QUIT_LABEL), "key": esc_key, "flags": 0x23,
		"tooltip": QUIT_TIP}]
	redraw()


## The notice's lines: [[text, colour], ...] (tests read them too).
func body_lines() -> Array:
	var out := []
	for line: String in NOTICE.get(status, NOTICE["missing"]):
		out.append([line, TEXT])
	return out


func _draw_layer() -> void:
	draw_panel(panel)
	draw_title(panel.get_center().x, panel.position.y + TITLE_Y - 12.0, TITLE)   # no logo art
	var y := body.position.y
	for l: Array in body_lines():
		y = draw_text(Vector2(body.position.x, y), str(l[0]), body.size.x, l[1]) + 4.0
	draw_pill(buttons[0]["rect"], QUIT_LABEL)
	draw_text(Vector2(body.position.x, legal_y), LEGAL, body.size.x, DIM_TEXT)



## Every word the screen shows (tests: the legal line is always on it).
func screen_text() -> String:
	var parts := [TITLE]
	for l: Array in body_lines():
		parts.append(str(l[0]))
	parts.append(QUIT_LABEL)
	parts.append(LEGAL)
	return "\n".join(parts)
