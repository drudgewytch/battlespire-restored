extends CanvasLayer
## Network play only.
## - CHATBAR.BSI at (320 - w / 2, 317) in the 640 x 480 layout with the HUD's placement, the editor at (x0 + 20, 330),
##   64 characters, font 1, the "_" caret blinking.
## - Enter: the line is trimmed and, if not empty, sent (BroadcastChatMessage 0x6653E): "name: text" in the top-
##   message queue here and at the others (after the team filter); the bar closes.
## - Esc: the original only sets a flag ([0x16FFC8]) the bar never reads, so it can't be cancelled. The port's default
##   closes it without sending; ORIGINAL CHAT BAR (Settings.original_chat_bar) keeps the original.
## - Team games: Tab cycles the audience all / blue / red with an outline (x0 - 5, 312)-(x0 + w + 5, 322 + h) in the
##   team's colour.

const MenuScreen := preload("res://scripts/menu_screen.gd")
const BsFont := preload("res://scripts/bs_font.gd")
const NetRules := preload("res://scripts/net_rules.gd")
const TextField := preload("res://scripts/text_field.gd")
const Settings := preload("res://scripts/settings.gd")
const Hud := preload("res://scripts/hud.gd")
const ChatHistory := preload("res://scripts/chat_history.gd")

const LAYOUT := Vector2(640, 480)
const BAR_Y := 317.0
const TEXT_DX := 20.0
const TEXT_Y := 330.0
const TEAM_COLOURS := [Color8(0, 0, 248), Color8(248, 0, 0)]

var net: Node = null
var field := TextField.new(NetRules.CHAT_MAX)
var audience := 0
var root := Node2D.new()
var _clock := 0.0
var _vp_override := Vector2.ZERO
var history: RefCounted = ChatHistory.new()   # PgUp / PgDn and the wheel while the bar is open (modern)


func _init() -> void:
	layer = 9
	process_mode = Node.PROCESS_MODE_ALWAYS
	visible = false


func _ready() -> void:
	if net == null:
		net = get_node_or_null("/root/Net")
	root.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	root.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF   # it slid in from the corner on first open
	root.draw.connect(_draw_bar)
	add_child(root)
	_layout()
	get_viewport().size_changed.connect(_layout)


func is_open() -> bool:
	return visible


## Open (0x3683C): the buffer cleared, the editor at once.
func open() -> void:
	field.start(true)
	visible = true
	root.queue_redraw()


func close() -> void:
	field.stop()
	history.reset()
	visible = false


static func bar_origin() -> Vector2:
	var w := float(MenuScreen.size_of("CHATBAR").x)
	return Vector2(roundf(320.0 - w / 2.0), BAR_Y)


func layout_for(vp: Vector2) -> void:
	_vp_override = vp
	_layout()


## The HUD's placement: whole-number scale, centred, bottom-aligned (as menu_screen's Place.HUD).
func _layout() -> void:
	var vp := _vp_override if _vp_override != Vector2.ZERO else get_viewport().get_visible_rect().size
	var k := float(Hud.scale_for(vp))
	root.scale = Vector2(k, k)
	root.position = Vector2(roundf((vp.x - LAYOUT.x * k) / 2.0), vp.y - LAYOUT.y * k)


func _process(delta: float) -> void:
	if visible:
		_clock += delta * 1000.0
		root.queue_redraw()


func team_game() -> bool:
	return net != null and int(net.settings.get("type", NetRules.Type.COOP)) == NetRules.Type.TEAM


func _input(e: InputEvent) -> void:
	if visible and e is InputEventMouseButton and (e as InputEventMouseButton).pressed and ChatHistory.enabled() \
			and (e as InputEventMouseButton).button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN]:
		history.scroll(-1 if (e as InputEventMouseButton).button_index == MOUSE_BUTTON_WHEEL_UP else 1, _log_size())
		get_viewport().set_input_as_handled()
		root.queue_redraw()
		return
	if not visible or not (e is InputEventKey):
		return
	get_viewport().set_input_as_handled()   # the player's keys go to the editor
	handle_key(e as InputEventKey)


func handle_key(e: InputEventKey) -> void:
	if not e.pressed:
		return
	if history.key(e, _log_size()):
		root.queue_redraw()
		return
	match field.key(e):
		"enter":
			var t := field.text.strip_edges()
			if t != "" and net != null:
				net.send_chat(t, audience)
			close()
		"esc":
			if not Settings.original_chat_bar():
				close()   # the port lets Esc cancel; the original's flag is never read
		"tab":
			if team_game():
				audience = NetRules.next_audience(audience)
	root.queue_redraw()


func _log_size() -> int:
	return (net.chat_log as Array).size() if net != null and "chat_log" in net else 0


func _draw_bar() -> void:
	var o := bar_origin()
	var bar := MenuScreen.texture("CHATBAR")
	if bar != null:
		root.draw_texture(bar, o)
		if audience > 0 and team_game():
			var w := Vector2(bar.get_size())
			root.draw_rect(Rect2(o + Vector2(-5, -5), Vector2(w.x + 10, w.y + 10)), TEAM_COLOURS[audience - 1], false, 1.0)
	var f1: RefCounted = BsFont.load_font(1)
	if f1 != null:
		f1.draw(root, Vector2(o.x + TEXT_DX, TEXT_Y), field.shown(_clock))
	if net != null and "chat_log" in net:
		history.draw(root, net.chat_log, 20.0, 620.0, o.y - 8.0)   # above the bar
