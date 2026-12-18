extends CanvasLayer
## Reading a book or scroll (GAME.EXE 0x54078): TEXTBK.BSI fills the 640x480 screen, the text in font 3 from (80, 53),
## 16 px lines, 22 lines a page, wrapped at 480 px (book rules in bs_text.gd, macros expanded when drawn). Previous
## page (598,79)-(620,119) or PgUp, next page (598,362)-(620,401) or PgDn, close (582,424)-(630,474) or Esc (the table
## 0xEFB17, copied at the open with its tooltips 0xE860D: text/book.json, shown by the menus' rule, tip_box.gd). The
## mouse wheel turns the pages too (port). The game is paused while it's open; closing returns to what was open.

const Settings := preload("res://scripts/settings.gd")
const Backdrop := preload("res://scripts/backdrop.gd")
const BsText := preload("res://scripts/bs_text.gd")
const BsFont := preload("res://scripts/bs_font.gd")
const TipBox := preload("res://scripts/tip_box.gd")
const LAYOUT := Vector2(640, 480)
const PREV := Rect2(598, 79, 23, 41)
const NEXT := Rect2(598, 362, 23, 40)
const CLOSE := Rect2(582, 424, 49, 51)

var books_dir := ""             # default: build/text/books
var mod_books := {}             # a modkit map's own books: "id" -> text (R11-30; looked up before books_dir)
var page := 0
var names := {}                 # macro values for the reader
var _pages: Array = []
var _paused_before := false
var _mouse_before := Input.MOUSE_MODE_VISIBLE
var _bg := TextureRect.new()
var _view := Control.new()
var tips := TipBox.new()


func _ready() -> void:
	layer = 10
	process_mode = Node.PROCESS_MODE_ALWAYS
	visible = false
	Backdrop.add_to(self)   # black bars around the 640x480 screen
	if books_dir == "":
		books_dir = Data.build_dir.path_join("text/books")
	var art := Data.build_dir.path_join("text/TEXTBK_0_0.png")
	if FileAccess.file_exists(art):
		_bg.texture = Data.load_png(art)
	_bg.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	add_child(_bg)
	_view.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_view.draw.connect(_draw_page)
	add_child(_view)
	var bj: Variant = Data.read_json(Data.build_dir.path_join("text/book.json"))
	tips.spots = TipBox.spots_from((bj as Dictionary).get("hotspots", [])) if bj is Dictionary else []
	add_child(tips)
	tips.set_visible(false)


func page_count() -> int:
	return _pages.size()


## Open book `id` (bk??<id>.txt); false (nothing opens) if there's no such file.
func open_book(id: int, who: Node) -> bool:
	var path := books_dir.path_join("%d.txt" % id)
	var raw := ""
	if mod_books.has(str(id)):
		raw = str(mod_books[str(id)])
	elif FileAccess.file_exists(path):
		raw = FileAccess.get_file_as_bytes(path).get_string_from_ascii()
	else:
		return false
	var f: RefCounted = BsFont.load_font(3)
	var measure := func(s: String) -> int: return f.measure(s) if f else s.length() * 7
	_pages = BsText.pages(BsText.book_lines(raw, measure))
	names = who.get_parent().get("level_text").macros(who) if who and who.get_parent() and who.get_parent().get("level_text") else {}
	page = 0
	_paused_before = get_tree().paused
	_mouse_before = preload("res://scripts/mouse_mode.gd").get_mode()
	get_tree().paused = true
	preload("res://scripts/mouse_mode.gd").set_mode(Input.MOUSE_MODE_VISIBLE)
	visible = true
	tips.reset()
	tips.set_visible(true)
	_layout()
	Sound.play(218)   # code (0x5410D): the page sound on opening
	return true


func close() -> void:
	if not visible:
		return
	visible = false
	tips.reset()
	tips.set_visible(false)
	if not Settings.original_sound():
		Sound.play(218)   # port: modern plays the page sound on closing instead of on every page turned
	get_tree().paused = _paused_before
	preload("res://scripts/mouse_mode.gd").set_mode(_mouse_before)


func _exit_tree() -> void:
	if visible:
		get_tree().paused = _paused_before


func _turn(step: int) -> void:
	var was := page
	page = clampi(page + step, 0, maxi(_pages.size() - 1, 0))
	if page != was and Settings.original_sound():
		Sound.play(218)   # code (0x541AC / 0x541EA): only a page actually turned (original; modern is quiet)
	_view.queue_redraw()


func _layout() -> void:
	var vp := get_viewport().get_visible_rect().size
	var k := minf(vp.x / LAYOUT.x, vp.y / LAYOUT.y)
	var at := (vp - LAYOUT * k) / 2.0
	_bg.position = at
	_bg.scale = Vector2(k, k)
	tips.place(at, k)
	_view.size = vp
	_view.queue_redraw()


## Where the 640 x 480 layout sits on the screen, and its scale (tests drive the mouse through these).
func layout_origin() -> Vector2:
	var vp := get_viewport().get_visible_rect().size
	return (vp - LAYOUT * layout_scale()) / 2.0


func layout_scale() -> float:
	var vp := get_viewport().get_visible_rect().size
	return minf(vp.x / LAYOUT.x, vp.y / LAYOUT.y)


func _process(delta: float) -> void:
	if visible:
		tips.advance(delta * 1000.0)


func _input(e: InputEvent) -> void:
	if not visible:
		return
	if e is InputEventMouseMotion:
		tips.mouse_at(((e as InputEventMouseMotion).position - layout_origin()) / layout_scale())
		return
	if e is InputEventMouseButton and (e as InputEventMouseButton).pressed or e is InputEventKey and e.pressed:
		tips.hide_tooltip()   # code (0x125BD): a click hides it (a hot key too, as on the menus)
	if e is InputEventKey and e.pressed:
		match (e as InputEventKey).keycode:
			KEY_PAGEUP:
				_turn(-1)
			KEY_PAGEDOWN:
				_turn(1)
			KEY_ESCAPE:
				close()
		if is_inside_tree():
			get_viewport().set_input_as_handled()
	elif e is InputEventMouseButton and (e as InputEventMouseButton).pressed and (e as InputEventMouseButton).button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN]:
		_turn(-1 if (e as InputEventMouseButton).button_index == MOUSE_BUTTON_WHEEL_UP else 1)   # Port: the wheel turns pages
		get_viewport().set_input_as_handled()
	elif e is InputEventMouseButton and not ((e as InputEventMouseButton).pressed and (e as InputEventMouseButton).button_index == MOUSE_BUTTON_LEFT):
		get_viewport().set_input_as_handled()   # every other button stops here too
	elif e is InputEventMouseButton:
		var vp := get_viewport().get_visible_rect().size
		var k := minf(vp.x / LAYOUT.x, vp.y / LAYOUT.y)
		var at := ((e as InputEventMouseButton).position - (vp - LAYOUT * k) / 2.0) / k
		if PREV.has_point(at):
			_turn(-1)
		elif NEXT.has_point(at):
			_turn(1)
		elif CLOSE.has_point(at):
			close()
		get_viewport().set_input_as_handled()


func _draw_page() -> void:
	var f: RefCounted = BsFont.load_font(3)
	if f == null or _pages.is_empty():
		return
	var vp := _view.get_viewport_rect().size
	var k := minf(vp.x / LAYOUT.x, vp.y / LAYOUT.y)
	_view.draw_set_transform((vp - LAYOUT * k) / 2.0, 0.0, Vector2(k, k))
	var y := 53.0
	for line: String in _pages[page]:
		f.draw(_view, Vector2(80, y), BsText.expand(line, names))
		y += 16.0
