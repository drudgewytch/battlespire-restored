extends RefCounted
## Chat history. The original keeps no history: a chat line goes to the top-message queue and is gone after its 10 s
## there. CHAT HISTORY MODERN keeps the session's last LIMIT lines (NetSession.chat_log: chat and the session's
## notices) and lets the chat bar and the chat room scroll back through them: PgUp / PgDn a page, the mouse wheel a
## line. The first PgUp (or wheel up) shows the newest page; scrolling down past the newest hides the panel again.
## ORIGINAL: no panel, the keys do nothing. The panel is the port's own: a dark box with the white font (font 1) in the
## 640 x 480 layout, ROWS lines.

const BsFont := preload("res://scripts/bs_font.gd")
const Settings := preload("res://scripts/settings.gd")

const LIMIT := 100
const ROWS := 8
const LINE := 11.0
const PAD := 4.0
const BOX := Color(0, 0, 0, 0.72)
const EDGE := Color8(132, 132, 132)
const HINT := "PgUp / PgDn: chat history"   # port words, the panel's last line

var shown := false
var back := 0                     # lines scrolled up from the newest


static func enabled() -> bool:
	return not Settings.original_chat_history()


## A key (PgUp / PgDn) or wheel step (-1 up, +1 down); true when it was taken.
func key(e: InputEventKey, total := -1) -> bool:
	if not enabled() or not e.pressed:
		return false
	if e.keycode == KEY_PAGEUP:
		scroll(-(ROWS - 1), total)
		return true
	if e.keycode == KEY_PAGEDOWN:
		scroll(ROWS - 1, total)
		return true
	return false


func scroll(step: int, total := -1) -> void:
	if not enabled():
		return
	var n := total if total >= 0 else _log().size()
	if step < 0:
		if not shown:
			shown = n > 0
			back = 0
			return
		back = clampi(back - step, 0, maxi(n - ROWS, 0))
	elif step > 0:
		if back == 0:
			shown = false
		back = maxi(back - step, 0)


func reset() -> void:
	shown = false
	back = 0


static func _log() -> Array:
	var ml := Engine.get_main_loop() as SceneTree
	var net: Node = ml.root.get_node_or_null("Net") if ml != null else null
	return net.chat_log if net != null and "chat_log" in net else []


## The lines on view now (oldest first).
func visible_lines(lines: Array) -> Array:
	var end := maxi(lines.size() - back, 0)
	return lines.slice(maxi(end - ROWS, 0), end)


## The panel with its bottom edge at `bottom` (layout pixels), from x0 to x1.
func draw(ci: CanvasItem, lines: Array, x0: float, x1: float, bottom: float) -> void:
	if not shown or not enabled():
		return
	var rows := visible_lines(lines)
	var f: RefCounted = BsFont.load_font(1)
	var line: float = float(f.height) + 1.0 if f != null else LINE
	var h := (ROWS + 1) * line + PAD * 2.0
	var r := Rect2(x0, bottom - h, x1 - x0, h)
	ci.draw_rect(r, BOX)
	ci.draw_rect(r, EDGE, false, 1.0)
	if f == null:
		return
	var y := r.position.y + PAD
	for l: String in rows:
		f.draw(ci, Vector2(x0 + PAD, y), _fit(f, l, x1 - x0 - PAD * 2.0))
		y += line
	var more := lines.size() - back - rows.size()
	var tail := HINT if more <= 0 else "%s (%d more)" % [HINT, more]
	f.draw(ci, Vector2(x0 + PAD, r.end.y - PAD - line), tail)


static func _fit(f: RefCounted, t: String, w: float) -> String:
	while t.length() > 1 and f.measure(t) > w:
		t = t.left(-1)
	return t
