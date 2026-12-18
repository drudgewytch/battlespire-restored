extends RefCounted
## Esc only sets a flag ([0x16FFC8]) the callers mostly ignore: each screen decides what Esc does (`key` reports it).
## Used by the multiplayer screens: names, passwords, limits, addresses, chat.

const TICK_MS := 54.925
const BLINK_TICKS := 14
const BLINK_ON := 7

var text := ""
var max_len := 31
var digits := false
var active := false


func _init(limit := 31, numbers := false) -> void:
	max_len = limit
	digits = numbers


func start(clear := false) -> void:
	active = true
	if clear:
		text = ""


func stop() -> void:
	active = false


## A key press while editing: "enter", "esc", "tab", "edit" (the text changed) or "" (ignored).
func key(e: InputEventKey) -> String:
	if not active or not e.pressed:
		return ""
	match e.keycode:
		KEY_ENTER, KEY_KP_ENTER:
			return "enter"
		KEY_ESCAPE:
			return "esc"
		KEY_TAB:
			return "tab"
		KEY_BACKSPACE:
			if text != "":
				text = text.left(-1)
				return "edit"
			return ""
	var u := e.unicode
	if u < 0x20 or u >= 0x7F or text.length() >= max_len:
		return ""
	if digits and (u < 0x30 or u > 0x39):
		return ""
	text += char(u)
	return "edit"


func caret_on(clock_ms: float) -> bool:
	return int(clock_ms / TICK_MS) % BLINK_TICKS < BLINK_ON


## The text as drawn: with the caret while editing and the blink is on.
func shown(clock_ms: float) -> String:
	return text + ("_" if active and caret_on(clock_ms) else "")
