extends CanvasLayer
## The yes/no dialog (code 0x1FE2F): OVER00.BSI, "function key already assigned, do you wish to overwrite it" (0x1FDF8,
## asked by the spellbook bar 0x2A043 and the inventory 0x54F6D), or SURE00.BSI "ARE YOU SURE ?" (0x1FDC1: Exit on
## SELECT SCENARIO, END GAME, DROP TO DOS). Buttons (code) (209,217)-(278,243) yes and (342,217)-(410,243) no; keys Y
## (0x15) yes and N (0x31) no (code); Enter yes / Esc no are port extras. Scaled like the other 640x480 screens.
## `image` picks the picture (set before adding it to the tree).

signal answered(yes: bool)

const LAYOUT := Vector2(640, 480)
const YES := Rect2(209, 217, 69, 26)    # code: x0..x1 / y0..y1
const NO := Rect2(342, 217, 68, 26)

var image := "OVER00"
var _root := Node2D.new()
var _art := Sprite2D.new()


func _ready() -> void:
	layer = 12
	process_mode = Node.PROCESS_MODE_ALWAYS
	visible = false
	_root.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	add_child(_root)
	var dir := "menus/ui" if image != "OVER00" else "spells/ui"
	var meta: Variant = Data.read_json(Data.build_dir.path_join(dir).path_join("images.json"))
	var e: Array = meta.get(image, []) if meta is Dictionary else []
	if e.is_empty() and dir == "menus/ui":   # the EXIST0 (the class overwrite question) is in the creation art
		var cm: Variant = Data.read_json(Data.build_dir.path_join(dir).path_join("creation_images.json"))
		e = cm.get(image, []) if cm is Dictionary else []
	if not e.is_empty():
		_art.centered = false
		_art.position = Vector2(e[0]["offset"][0], e[0]["offset"][1])
		_art.texture = Data.load_png(Data.build_dir.path_join(dir).path_join(str(e[0]["frames"][0])))
	_root.add_child(_art)
	_layout()
	get_viewport().size_changed.connect(_layout)


func _layout() -> void:
	var vp := get_viewport().get_visible_rect().size
	var k := minf(vp.x / LAYOUT.x, vp.y / LAYOUT.y)
	_root.scale = Vector2(k, k)
	_root.position = (vp - LAYOUT * k) / 2.0


func ask() -> void:
	visible = true


func answer(yes: bool) -> void:
	if not visible:
		return
	visible = false
	answered.emit(yes)


## A click at a 640x480 layout point: true when it hit a button.
func click(at: Vector2) -> bool:
	if YES.grow(0.5).has_point(at):
		answer(true)
		return true
	if NO.grow(0.5).has_point(at):
		answer(false)
		return true
	return false


func _input(e: InputEvent) -> void:
	if not visible:
		return
	get_viewport().set_input_as_handled()   # modal: nothing behind it sees the input
	if e is InputEventKey and e.pressed and not e.echo:
		match (e as InputEventKey).keycode:
			KEY_ENTER, KEY_KP_ENTER, KEY_Y:
				answer(true)
			KEY_ESCAPE, KEY_N:
				answer(false)
	elif e is InputEventMouseButton and e.pressed and (e as InputEventMouseButton).button_index == MOUSE_BUTTON_LEFT:
		click(((e as InputEventMouseButton).position - _root.position) / _root.scale.x)
