extends CanvasLayer
## A riddle (STRU 113; GAME.EXE 0x3CC72 start, 0x3CCD9 draw, 0x3CDCA check). The question record in mode 3, centred on
## x 320 from y 10 (16 px lines, font 1: assumed); the answer line at x 280 below it with a blinking `_`, at most 31
## characters (0x20-0x7F). Enter checks: one of the answer record's comma-separated alternatives, any case, leading
## spaces skipped. Wrong: closes silently. Right: the riddle is gone for good and the object's links fire. The player's
## controls are off meanwhile; the world keeps running (code: only player control is skipped; assumed). The original
## draws the question bare over the view (0x3CCD9 through 0x1D5BB, no box; the answer field 0x16659 has none either):
## original mode. Modern default: the message area's soft panel behind the question and the answer line
## (Settings.original_text_panel).

const BsText := preload("res://scripts/bs_text.gd")
const BsFont := preload("res://scripts/bs_font.gd")
const MessageLine := preload("res://scripts/message_line.gd")
const Settings := preload("res://scripts/settings.gd")
const LAYOUT := Vector2(640, 480)
const MAX_CHARS := 31
const BLINK_S := 0.47          # assumed: 7 of every 14 ticks at the game's 30 fps
const RIDDLE_TWINS := {"L4": {58: 77}}   # level -> riddle object -> the plain bars at its spot (submit)

var level_text: Node = null
var font_number := 1
var machinery: Node = null
var typed := ""
var _cursor := 0
var _id := -1
var _who: Node = null
var _question: Array = []
var _blink := 0.0
var _view := Control.new()


func _ready() -> void:
	layer = 7
	visible = false
	_view.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_view.draw.connect(_draw_riddle)
	add_child(_view)


## Start asking object `id`'s riddle; false if it has no riddle, no links or no question record.
func ask(id: int, who: Node) -> bool:
	if level_text == null or not level_text.riddles.has(id) or visible:
		return false
	var m: Dictionary = machinery.machines.get(id, {}) if machinery else {}
	if m.get("links", []).is_empty() and m.get("ctrls", []).is_empty():
		return false   # code (0x4ABA1): an object with neither links nor actions asks nothing
	if BsFont.load_font(font_number) == null:
		return false   # never lock the player behind a question that can't be drawn
	var q: String = level_text.record(int(level_text.riddles[id][0]))
	if q == "":
		return false
	_question = BsText.mode3(q)
	_id = id
	_who = who
	typed = ""
	_cursor = 0
	visible = true
	if who:
		who.set("controls_locked", true)
	_view.size = _view.get_viewport_rect().size
	_view.queue_redraw()
	return true


func question_lines() -> Array:
	return _question


func _close() -> void:
	visible = false
	if _who and is_instance_valid(_who):
		_who.set("controls_locked", false)


func submit() -> void:
	if not visible:
		return
	var answers: String = level_text.record(int(level_text.riddles[_id][1]))
	var right := answers != "" and BsText.answer_ok(typed, answers)
	var id := _id
	_close()
	if right:
		level_text.riddles.erase(id)   # code: solved riddles leave the table
		if machinery:
			machinery.trigger(id, 16, _who)
			# L4's passphrase bars 58 share their spot with plain bars 77 (same model, no riddle), so the right answer
			# raised 58 and left 77 shutting the way until a second Select sank it. The answer opens both.
			var twin := int((RIDDLE_TWINS.get(str(machinery.get("level_name")), {}) as Dictionary).get(id, -1))
			if twin >= 0 and not Settings.original_riddle_twin() and not machinery.is_open(twin):
				machinery.trigger(twin, 16, _who)


func _input(e: InputEvent) -> void:
	if not visible or not (e is InputEventKey) or not e.pressed:
		return
	var k := e as InputEventKey
	if is_inside_tree():
		get_viewport().set_input_as_handled()   # typing never reaches the player's controls
	match k.keycode:
		KEY_ENTER, KEY_KP_ENTER:
			submit()
		KEY_BACKSPACE:
			if _cursor > 0:
				typed = typed.substr(0, _cursor - 1) + typed.substr(_cursor)
				_cursor -= 1
		KEY_DELETE:
			typed = typed.substr(0, _cursor) + typed.substr(_cursor + 1)
		KEY_LEFT:
			_cursor = maxi(_cursor - 1, 0)
		KEY_RIGHT:
			_cursor = mini(_cursor + 1, typed.length())
		KEY_HOME:
			_cursor = 0
		KEY_END:
			_cursor = typed.length()
		_:
			var u := k.unicode
			if u >= 0x20 and u <= 0x7F and typed.length() < MAX_CHARS:
				typed = typed.substr(0, _cursor) + char(u) + typed.substr(_cursor)
				_cursor += 1
	_view.queue_redraw()


func _process(delta: float) -> void:
	if visible:
		_blink += delta
		_view.queue_redraw()


## The modern panel round the question and the answer line, in 640x480 units; Rect2() in original mode.
func panel() -> Rect2:
	var f: RefCounted = BsFont.load_font(font_number)
	if f == null or Settings.original_text_panel():
		return Rect2()
	var rects := []
	var y := 10.0
	for line: String in _question:
		var w: int = f.measure(line)
		rects.append(Rect2(320 - w / 2.0, y, w, 16))
		y += 16.0
	rects.append(Rect2(280, y + 8.0, f.measure(typed + "_"), 16))
	return MessageLine.panel_around(rects)


func _draw_riddle() -> void:
	var f: RefCounted = BsFont.load_font(font_number)
	if f == null:
		return
	var vp := _view.get_viewport_rect().size
	var k := minf(vp.x / LAYOUT.x, vp.y / LAYOUT.y)
	_view.draw_set_transform(Vector2((vp.x - LAYOUT.x * k) / 2.0, 0), 0.0, Vector2(k, k))
	MessageLine.draw_panel(_view, panel())
	var y := 10.0
	for line: String in _question:
		f.draw(_view, Vector2(320 - f.measure(line) / 2.0, y), line)
		y += 16.0
	y += 8.0
	var shown := typed
	if fmod(_blink, BLINK_S * 2.0) < BLINK_S:
		shown = typed.substr(0, _cursor) + "_" + typed.substr(_cursor + 1) if _cursor < typed.length() else typed + "_"
	f.draw(_view, Vector2(280, y), shown)
