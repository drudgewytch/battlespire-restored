extends CanvasLayer
## The end-of-session screen (GAME.EXE 0x1ED0A plays chop2.smk with a TEXT.RSC record drawn over it, then waits
## for a key or click: death 0x135D2 with record 1058, a conversation's ENDFRAME n 0x5A386). The text is drawn
## over every frame from the first (0x1EF10 at y 470 - its height); the video plays once, and when it ends (or is
## skipped) nothing clears the screen, so its last frame stays under the text while 0x13641 / 0x5A39F wait for the
## key or click. With no video the record is drawn over black. Text: mode 2, wrapped at 600 px, font 1, centred.

signal finished

const BsText := preload("res://scripts/bs_text.gd")
const BsFont := preload("res://scripts/bs_font.gd")
const Backdrop := preload("res://scripts/backdrop.gd")
const VideoPlayer := preload("res://scripts/video_player.gd")
const LAYOUT := Vector2(640, 480)

var record := -1
var video: CanvasLayer = null   # the video under the text (CHOP2 / ANCHORS), if there is one
var _lines: Array = []
var _view := Control.new()
var _done := false


func _ready() -> void:
	layer = 11
	process_mode = Node.PROCESS_MODE_ALWAYS
	Backdrop.add_to(self)
	_view.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_view.set_anchors_preset(Control.PRESET_FULL_RECT)
	_view.draw.connect(_draw_text)
	add_child(_view)


## Show record `rec` (text already looked up; "" for none) with macro values `names`, over video `clip`.
func open(rec: int, text: String, names: Dictionary, clip := "") -> void:
	if clip != "":
		video = VideoPlayer.new()
		video.skippable = false        # this screen takes the keys
		video.restore_state = false    # this screen keeps the game paused until it's left
		video.hold_last = true         # code: the last frame stays under the text until the screen is left
		add_child(video)
		video.layer = layer - 1        # under the text (after add_child: the player's _ready sets its own layer)
		video.finished.connect(func() -> void:
			get_tree().paused = true
			preload("res://scripts/mouse_mode.gd").set_mode(Input.MOUSE_MODE_VISIBLE)
			# an ending without a record (the final video, the scripted failure) has nothing to read after its video:
			# the session ends with it (code 0x130F8: no wait for a key), not on its black last frame
			if rec < 0:
				_leave.call_deferred())
		_set_backdrop(not video.play(clip))   # the black backdrop would hide the video; kept when it's missing
	record = rec
	var f: RefCounted = BsFont.load_font(1)
	var measure := func(t: String) -> int: return f.measure(t) if f else t.length() * 8
	_lines = BsText.mode2(text, measure, 600, names) if text != "" else []
	visible = true
	_view.queue_redraw()


func _leave() -> void:
	if not _done:
		_done = true
		finished.emit()


func _set_backdrop(on: bool) -> void:
	var bd := get_node_or_null("backdrop")
	if bd:
		(bd as CanvasItem).visible = on


func _exit_tree() -> void:
	if visible and not _done:
		get_tree().paused = false   # the level went away under the screen: never leave the game paused


func _input(e: InputEvent) -> void:
	if not visible or _done:
		return
	var press := (e is InputEventMouseButton and (e as InputEventMouseButton).pressed and (e as InputEventMouseButton).button_index in [MOUSE_BUTTON_LEFT, MOUSE_BUTTON_RIGHT, MOUSE_BUTTON_MIDDLE]) or (e is InputEventKey and (e as InputEventKey).pressed and not (e as InputEventKey).echo)
	if video and video.playing and not (e is InputEventMouseButton and (e as InputEventMouseButton).button_index in [MOUSE_BUTTON_LEFT, MOUSE_BUTTON_RIGHT, MOUSE_BUTTON_MIDDLE]):
		return   # only a click ends the video; the original's key-or-click wait comes after
	if press:
		get_viewport().set_input_as_handled()
		if video and video.playing:
			video.stop()               # one click skips the video and leaves the screen at once
		_leave()


func _draw_text() -> void:
	var f: RefCounted = BsFont.load_font(1)
	if f == null:
		return
	var vp := _view.get_viewport_rect().size
	var k := minf(vp.x / LAYOUT.x, vp.y / LAYOUT.y)
	_view.draw_set_transform((vp - LAYOUT * k) / 2.0, 0.0, Vector2(k, k))
	var y := 470.0 - 18.0 * _lines.size()
	for l: String in _lines:
		f.draw(_view, Vector2(320 - f.measure(l) / 2.0, y), l)
		y += 18.0
