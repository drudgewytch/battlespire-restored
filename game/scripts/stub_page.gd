extends CanvasLayer
## Port placeholder (labelled, not original) for the character sheet (F9). The automap (F11) is automap_screen.gd. The
## original pauses for it (counter 0x16FFB2), so this does too, through the same path as the inventory. Any key or
## click closes it.

const Backdrop := preload("res://scripts/backdrop.gd")
const TEXT := {"sheet": "The character sheet is not available here."}

var kind := ""
var _label := Label.new()


func _ready() -> void:
	layer = 13
	process_mode = Node.PROCESS_MODE_ALWAYS
	visible = false
	Backdrop.add_to(self).color = Color(0, 0, 0, 0.75)
	_label.set_anchors_preset(Control.PRESET_FULL_RECT)
	_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_label.add_theme_font_size_override("font_size", 22)
	add_child(_label)


func open(k: String) -> void:
	kind = k
	_label.text = str(TEXT.get(k, "")) + "\n\n(any key)"
	visible = true
	get_tree().paused = true


func is_open() -> bool:
	return visible


func close() -> void:
	if not visible:
		return
	visible = false
	get_tree().paused = false


func _input(e: InputEvent) -> void:
	if not visible:
		return
	if (e is InputEventKey and e.pressed and not e.echo) or (e is InputEventMouseButton and e.pressed):
		get_viewport().set_input_as_handled()
		close()
