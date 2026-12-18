extends Node2D
## MAX_LINES is a assumed.

const MessageLine := preload("res://scripts/message_line.gd")
const BsFont := preload("res://scripts/bs_font.gd")
const LIFE_MS := 10000.0
const MAX_LINES := 4          # assumed
const TOP := 6.0
const LINE_H := 20.0

var _lines: Array = []        # {text, left_ms}
## Port screens (MORE OPTIONS): one line, the latest replacing the one before, centred in `area` (squeezed to fit)
## instead of the top stack, which on a full-height panel lands on its title.
var single := false
var area := Rect2()


## code (0x1D211, the message queue menus use too): a line already shown isn't added again.
func add(text: String, name_len := 0) -> void:   # name_len: a chat line's "name:" (gold, the words white)
	if single:
		_lines.clear()
	for l: Dictionary in _lines:
		if l["text"] == text:
			return
	_lines.append({"text": text, "left_ms": LIFE_MS, "name_len": name_len})
	while _lines.size() > MAX_LINES:
		_lines.pop_front()
	queue_redraw()


## Every line goes (the character sheet's opening empties the message slots, 0x1D57F).
func clear() -> void:
	_lines.clear()
	queue_redraw()


func messages() -> Array:
	return _lines.map(func(l: Dictionary) -> String: return l["text"])


func tick(ms: float) -> void:
	var before := _lines.size()
	for l: Dictionary in _lines:
		l["left_ms"] -= ms
	_lines = _lines.filter(func(l: Dictionary) -> bool: return l["left_ms"] > 0.0)
	if _lines.size() != before:
		queue_redraw()


## Line i's text position and width (the width squeezed to fit `area`, when set).
func _place(i: int) -> Array:
	var f1: RefCounted = BsFont.load_font(1)
	var t: String = _lines[i]["text"]
	var w: float = f1.measure(t) if f1 else t.length() * 8.0
	if area.size.x <= 0.0:
		return [Vector2(roundf((640.0 - w) / 2.0), TOP + LINE_H * i), w, 0.0]
	var max_w := area.size.x - 12.0   # the box and its shadow inside the area
	w = minf(w, max_w)
	return [Vector2(roundf(area.get_center().x - w / 2.0 + 2.0), roundf(area.get_center().y - 10.0)), w, max_w]


## Line i's box with its shadow, in layout pixels (empty when there is no line i).
func line_rect(i: int) -> Rect2:
	if i < 0 or i >= _lines.size():
		return Rect2()
	var p: Array = _place(i)
	var at: Vector2 = p[0]
	return Rect2(at.x - 8.0, at.y - 1.0, float(p[1]) + 12.0, 22.0)


func _draw() -> void:
	for i in _lines.size():
		var p: Array = _place(i)
		if preload("res://scripts/settings.gd").original_text_panel():
			MessageLine.draw_boxed(self, p[0], _lines[i]["text"], p[2])
		else:   # the menus' messages match the play view's modern panel and colours
			MessageLine.draw_modern(self, p[0], _lines[i]["text"], p[2], MessageLine.NOTICE_GREY, int(_lines[i].get("name_len", 0)))
