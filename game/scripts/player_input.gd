extends Node

const Combat := preload("res://scripts/combat.gd")
const Bindings := preload("res://scripts/bindings.gd")
const Settings := preload("res://scripts/settings.gd")
const MouseMode := preload("res://scripts/mouse_mode.gd")
const CursorMove := preload("res://scripts/cursor_move.gd")
## Local keyboard/mouse input -> intents for a player body (player.gd). Every action goes through the binding table
## (bindings.gd, the CONTROLS screen; InputMap actions "bs_<name>"), as in GAME.EXE (0x1F33B / 0x1F3C0). Only Esc and
## F1-F8 are hard-wired: the original reserves them (0xE8291). F1-F8 = the spell hot keys (code): ready a spell, the
## same key releases it. Mouselook is on whenever no screen is up; holding CURSOR (Enter by default) frees the pointer
## and holds the view still (manual pg 33), so the Command Bar can be clicked. The original's help page (HELP11): with
## the "+" cursor up you touch, take, manipulate or examine objects in the world, and cannot move or look around:
## SELECT then picks through the pointer (the same use path and reach as the crosshair; assumed: the original's pick
## code isn't decoded) and the movement, turn, look and jump keys do nothing. Port (requested modern option): CURSOR
## TOGGLE (bindings.gd PORT_ACTIONS; E in the WASD preset, unbound with the original keys) turns the same mode on and
## off with a tap; tapping it again or Esc ends it. Mouse sensitivity (0.01-3.01) and reverse come from the controls
## settings (port: 0.0025 rad per pixel x the original's factor). The game sums mouse movement over the last 8 polls
## while the swing button is held (code); a sum past the threshold starts a swing in that direction. Mouse units are
## taken as pixels (assumed). SPECIAL MOVES (action 8; special_moves.gd): while the key is held the mouse drag (summed
## over the last 8 polls) goes to intent "special" instead of the view, and the turn and look keys aren't read (code
## 0x3F1EA skips 0x3F2A7-0x3F45D); walking and strafing still are (0x3F654). The swing button takes priority (0x41240),
## and the CURSOR key turns special moves off ([0xDA606], 0x4132B). Turn rate (player stats "turn_rate", default 128,
## code player +0x2E0) scales the turn keys: rate / 128 x the port's turn speed (assumed at the scale; the original's
## turn step isn't decoded).

var player: Node = null
var captured := false
## When mouselook captures the cursor, its jump to the window centre arrives as several big motion events over the
## first frames (more after a slow level load); they're ignored for a short while.
const CAPTURE_SETTLE_MS := 200
const CAPTURE_SETTLE_FRAMES := 5
const BASE_SENSITIVITY := 0.0025
var _settle_until_ms := 0
var _settle_until_frame := 0
var _yaw_delta := 0.0
var _pitch_delta := 0.0
var _use_pressed := false
var _swing_held := false
var _swing_click := false
var _drag := []              # mouse movement per poll while the swing button is held (last 8)
var _drag_now := Vector2.ZERO
var _special_drag := []      # mouse movement per poll while SPECIAL MOVES is held (last 8)
var _special_now := Vector2.ZERO
var _switch := false
var _lantern := false
var _sneak := false          # SNEAK MODE pressed (a toggle: 0x4109E)
var _sneak_down_ms := -1     # in water: when SNEAK MODE went down (a tap under SNEAK_TAP_MS flips sneak mode)
const SNEAK_TAP_MS := 250
var _exit := false           # EXIT VEHICLE pressed (edge-triggered: 0x1F33B(6), 0x41151)
var _holster := false        # HOLSTER pressed (a tap; player.gd toggle_holster)
var _hot_key := -1
var last := {}               # the intents of the last poll (tests)
var cursor_held := false     # the "+" cursor mode is up (CURSOR held or toggled): pointer free, view still
var cursor_toggled := false  # port: CURSOR TOGGLE tapped on
var _toggle_ms := -1         # when a key that is both CURSOR and CURSOR TOGGLE switched it on (-1: none, or let go)
const TOGGLE_TAP_MS := 300   # held longer than this, it was a hold: the cursor goes as the key does
var _use_at: Variant = null  # SELECT in the cursor mode: the pointer's window position
var _mode_before_cursor := Input.MOUSE_MODE_CAPTURED
## The cursor-based interface (cursor_move.gd) when the character's MOVEMENT is CURSOR.
var cursor_region := -1             # the DIREC frame under the pointer this frame (-1: not in the mode)
var pointer_override: Variant = null   # tests: the pointer's window position
var left_held_override: Variant = null # tests: the left button
var _shape := SHAPE_NONE            # the mouse cursor shown: SHAPE_MENU / SHAPE_PLAY the game's "+", 0-8 a DIREC arrow
const SHAPE_NONE := -3
const SHAPE_MENU := -1
const SHAPE_PLAY := -2              # the "+" in play (CURSOR held, the bar in cursor mode): no shadow (0x124BB)


func _ready() -> void:
	if not InputMap.has_action("bs_forwards"):
		Bindings.register_input_map(Settings.controls()["keys"], Settings.controls().get("port_keys", []))


func set_captured(on: bool) -> void:
	if on and not captured:
		_settle_until_ms = Time.get_ticks_msec() + CAPTURE_SETTLE_MS
		_settle_until_frame = Engine.get_process_frames() + CAPTURE_SETTLE_FRAMES
	captured = on
	if not cursor_held:
		MouseMode.set_mode(Input.MOUSE_MODE_CAPTURED if on and not cursor_mode() else Input.MOUSE_MODE_VISIBLE)


## The character's MOVEMENT is CURSOR (CONTROLS; player stats "movement_mode", +0x226 bit 0x80).
func cursor_mode() -> bool:
	return player != null and player.get("stats") is Dictionary and str(player.stats.get("movement_mode", "view")) == "cursor"


func _pointer() -> Vector2:
	return pointer_override if pointer_override is Vector2 else get_viewport().get_mouse_position()


func _left_held() -> bool:
	return bool(left_held_override) if left_held_override != null else Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT)


## The Command Bar's height in window pixels (0 in the Full Screen View or without a HUD).
func _bar_height() -> float:
	var lv := get_parent()
	var hud: Variant = lv.get("hud_layer") if lv != null else null
	if hud == null or not is_instance_valid(hud) or bool(hud.get("fullscreen")):
		return 0.0
	var vp := get_viewport().get_visible_rect().size
	return 100.0 * float(preload("res://scripts/hud.gd").scale_for(vp))   # PANEL.BSI's 100 rows from y 380


func _region_now() -> int:
	return CursorMove.region(_pointer(), get_viewport().get_visible_rect().size, _bar_height())


## A screen that set its own cursor meanwhile (MenuScreen opens with the shadowed one) is put right on the way back.
func _set_shape(s: int) -> void:
	var ms := preload("res://scripts/menu_screen.gd")
	if s == _shape and (s >= 0 or (ms.cursor_set and ms.cursor_shadow == (s == SHAPE_MENU))):
		return
	_shape = s
	var t: Texture2D = CursorMove.arrow(s) if s >= 0 else null
	if t != null:
		Input.set_custom_mouse_cursor(t, Input.CURSOR_ARROW, CursorMove.HOT_SPOT)
	else:
		ms.use_game_cursor(true, s != SHAPE_PLAY)


func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_FOCUS_OUT or what == NOTIFICATION_WM_WINDOW_FOCUS_OUT:
		release_held()
	if what == NOTIFICATION_PAUSED and _shape != SHAPE_NONE:
		_set_shape(SHAPE_MENU)


func _exit_tree() -> void:
	if _shape >= 0:
		preload("res://scripts/menu_screen.gd").use_game_cursor(true)


func _window_open() -> bool:
	return player != null and player.has_method("window_open") and player.window_open()


## Modern swim keys in water: JUMP held swims up, SNEAK MODE held swims down (a tap still flips sneak mode).
func _swim_keys_on() -> bool:
	return player != null and bool(player.get("in_water")) and not Settings.original_swim_keys()


func _act(e: InputEvent, nm: String) -> bool:
	return InputMap.has_action("bs_" + nm) and e.is_action_pressed("bs_" + nm)


## SPRINT stuck on after letting go of Shift. Godot on Windows takes Shift's key-up from the raw input queue, which it
## reads before the frame's other key messages (display_server_windows.cpp process_events): a key repeat, or the press
## of a quick tap, from the same frame then comes after the key-up and holds the action again, with nothing left to end
## it. Both are told apart here as they arrive. Any other event that carries the system's own Shift state (a mouse
## move, a click, another key) lets go a Shift action it says is up.
var _shift_down := false        # as its key events say
var _shift_stray_up := -1       # the frame of a key-up that had no press before it: that press is still to come


func _input(e: InputEvent) -> void:
	var k := e as InputEventKey
	if k != null and (k.physical_keycode == KEY_SHIFT or k.keycode == KEY_SHIFT):
		_shift_event(k)
	elif e is InputEventWithModifiers and not (e as InputEventWithModifiers).shift_pressed:
		_release_shift_actions()
		_shift_down = false


func _shift_event(k: InputEventKey) -> void:
	var frame := Engine.get_process_frames()
	if not k.pressed:
		if not _shift_down:
			_shift_stray_up = frame
		_shift_down = false
	elif k.echo:
		if not Input.is_physical_key_pressed(KEY_SHIFT):
			_release_shift_actions()   # a repeat from before the key-up
	elif _shift_stray_up == frame:
		_shift_stray_up = -1
		_release_shift_actions()   # a tap, its key-up read first
	else:
		_shift_down = true


## Let go of the held game actions that are on Shift and nothing else.
func _release_shift_actions() -> void:
	for a: StringName in InputMap.get_actions():
		if not str(a).begins_with("bs_") or not Input.is_action_pressed(a):
			continue
		var only_shift := not InputMap.action_get_events(a).is_empty()
		for ev: InputEvent in InputMap.action_get_events(a):
			var k := ev as InputEventKey
			if k == null or (k.physical_keycode if k.physical_keycode != KEY_NONE else k.keycode) != KEY_SHIFT:
				only_shift = false
		if only_shift:
			Input.action_release(a)


## Losing the window lets go of every game key: their key-ups go to whatever has the focus.
func release_held() -> void:
	for a: StringName in InputMap.get_actions():
		if str(a).begins_with("bs_") and Input.is_action_pressed(a):
			Input.action_release(a)


func _unhandled_input(e: InputEvent) -> void:
	if get_tree().paused:
		return   # a network level runs under menus; its keys still wait, as a paused level's do
	if e is InputEventMouseMotion:
		var mm := e as InputEventMouseMotion
		var ctl := Settings.controls()
		if _swing_held:
			_drag_now += mm.relative
		elif cursor_held:
			pass   # the pointer moves; the view holds still
		elif cursor_mode():
			pass
		elif captured and (Time.get_ticks_msec() < _settle_until_ms or Engine.get_process_frames() < _settle_until_frame):
			pass
		elif _special_on():
			_special_now += mm.relative   # code (0x3F1EA): no mouse look while SPECIAL MOVES is held
		elif captured:
			_yaw_delta -= mm.relative.x * BASE_SENSITIVITY * float(ctl["sens_x"])
			_pitch_delta -= mm.relative.y * BASE_SENSITIVITY * float(ctl["sens_y"]) * (-1.0 if ctl["mouse_reverse"] else 1.0)
		return
	if e is InputEventKey and (e as InputEventKey).pressed and not e.echo:
		var key := (e as InputEventKey).keycode
		if (e as InputEventKey).ctrl_pressed and key in [KEY_F6, KEY_F7, KEY_F9]:
			return   # the port's display toggles (level_viewer.gd), before the F6 / F7 spells
		var n := Bindings.hot_key_index(e as InputEventKey)   # F1-F8 (and 1-8 with HOT KEYS modern)
		if n >= 0 and player != null and player.get("caster") != null:
			# code (0x422E9): never while a window is open (the bar and the inventory bind keys instead)
			if int(player.caster.hot_keys[n]) > 0 and not _window_open():
				_hot_key = n
				get_viewport().set_input_as_handled()
			return
	if InputMap.has_action("bs_swing_weapon") and e.is_action("bs_swing_weapon"):
		var down := e.is_pressed()
		if down and e.is_echo():
			return
		_swing_held = down
		_drag.clear()
		_drag_now = Vector2.ZERO
		if down:
			_swing_click = true
		return
	if cursor_toggled and e is InputEventKey and (e as InputEventKey).pressed and not e.echo and (e as InputEventKey).keycode == KEY_ESCAPE:
		get_viewport().set_input_as_handled()   # Esc ends the toggled cursor mode (not the options bar)
		set_cursor_toggle(false)
		return
	if _act(e, "cursor_toggle"):
		get_viewport().set_input_as_handled()
		if not _window_open():
			set_cursor_toggle(not cursor_toggled)
			_toggle_ms = Time.get_ticks_msec() if cursor_toggled and _held("cursor") else -1
		return
	if InputMap.has_action("bs_cursor") and e.is_action("bs_cursor") and not e.is_echo():
		_set_cursor(e.is_pressed() or cursor_toggled)
		return
	if _act(e, "select") and cursor_mode() and not cursor_held:
		if _region_now() == 4:
			_use_pressed = true
			_use_at = (e as InputEventMouse).position if e is InputEventMouse else _pointer()
	elif _act(e, "select"):
		_use_pressed = true
		if cursor_held:
			_use_at = (e as InputEventMouse).position if e is InputEventMouse else get_viewport().get_mouse_position()
	elif _act(e, "switch_weapon"):
		_switch = true
	elif _act(e, "lantern"):
		_lantern = true
	elif _act(e, "holster"):
		_holster = true
	elif _act(e, "exit_vehicle"):
		_exit = true
	elif _act(e, "sneak"):
		if _swim_keys_on():
			_sneak_down_ms = Time.get_ticks_msec()   # in water: a tap flips sneak mode, a hold swims down (on release)
		else:
			_sneak = true   # a press flips sneak mode (code 0x4109E); key repeats are not presses
	elif InputMap.has_action("bs_sneak") and e.is_action_released("bs_sneak") and _sneak_down_ms >= 0:
		# Sneaking into water left sneak mode on with no way off there (the key only swam down)
		if _swim_keys_on() and Time.get_ticks_msec() - _sneak_down_ms < SNEAK_TAP_MS:
			_sneak = true
		_sneak_down_ms = -1
	elif _act(e, "spellbook"):
		if player != null and player.get("spellbook_bar") != null:
			get_viewport().set_input_as_handled()
			if not _window_open():
				player.spellbook_bar.open(player)
	elif _act(e, "inventory"):
		var inv: Variant = player.get("inventory_screen") if player != null else null
		if inv != null and not _window_open():
			get_viewport().set_input_as_handled()
			inv.open(player)
	elif _act(e, "char_sheet"):
		_screen("sheet")
	elif _act(e, "chat_bar"):
		_screen("chat_bar")   # network play only (0x41051); the level says no otherwise
	elif _act(e, "chat_room"):
		_screen("chat_room")   # network play only (0x41077)
	elif _act(e, "automap"):
		_screen("automap")
	elif _act(e, "quick_save") or _act(e, "quick_load"):
		# The opt-in quick keys; never with a window open or while dead
		get_viewport().set_input_as_handled()
		var lv := get_parent()
		if lv != null and not _window_open() and not bool(player.get("dead")):
			var QuickSaves: GDScript = preload("res://scripts/quick_saves.gd")
			if _act(e, "quick_save"):
				QuickSaves.quick_save(lv)
			else:
				QuickSaves.quick_load(lv)
	elif _act(e, "fullscreen"):
		if player != null and player.has_method("toggle_fullscreen") and not _window_open():
			player.toggle_fullscreen()


## The in-game chat room is up (the world runs under it; the player stands still).
func _room_open() -> bool:
	var room: Variant = get_parent().get("chat_room") if get_parent() != null else null
	return room != null and is_instance_valid(room) and room.is_open()


## The character sheet and the automap, through the level.
func _screen(kind: String) -> void:
	if _window_open():
		return
	var lv := get_parent()
	var fn: String = {"sheet": "open_sheet", "automap": "open_automap", "chat_bar": "open_chat_bar", "chat_room": "open_chat_room"}[kind]
	if lv != null and lv.has_method(fn):
		get_viewport().set_input_as_handled()
		lv.call(fn)


## Port: CURSOR TOGGLE (a tap turns the "+" cursor mode on or off; Enter-hold keeps working).
func set_cursor_toggle(on: bool) -> void:
	cursor_toggled = on
	_set_cursor(on or _held("cursor"))


func _set_cursor(on: bool) -> void:
	if on == cursor_held:
		return
	if on:
		_mode_before_cursor = MouseMode.get_mode()
		cursor_held = true
		MouseMode.set_mode(Input.MOUSE_MODE_VISIBLE)   # the game's cursor (CURS00, its "+") stays set in play
	else:
		cursor_held = false
		if not _window_open():
			MouseMode.set_mode(Input.MOUSE_MODE_CAPTURED if captured else Input.MOUSE_MODE_VISIBLE)
		if captured:   # the pointer's jump back to the centre isn't a look
			_settle_until_ms = Time.get_ticks_msec() + CAPTURE_SETTLE_MS
			_settle_until_frame = Engine.get_process_frames() + CAPTURE_SETTLE_FRAMES


## The cursor-based interface's frame (cursor_move.gd): the arrow under the pointer, and with the left button held its
## walk and turn on top of the keys' (code 0x41C04 runs beside the keys; CURSOR held doesn't stop it).
func _cursor_move(rate: float) -> void:
	if not cursor_mode() or _window_open() or not captured:
		cursor_region = -1
		_set_shape(SHAPE_MENU if _window_open() else SHAPE_PLAY)
		return
	if MouseMode.get_mode() == Input.MOUSE_MODE_CAPTURED:
		MouseMode.set_mode(Input.MOUSE_MODE_VISIBLE)   # the pointer stays free in this mode (a screen closing recaptures)
	cursor_region = _region_now()
	_set_shape(SHAPE_PLAY if cursor_held or cursor_region == CursorMove.OVER_BAR else cursor_region)
	if not _left_held() or cursor_region == CursorMove.OVER_BAR:
		return
	var it := CursorMove.intent(cursor_region, CursorMove.x640(_pointer(), get_viewport().get_visible_rect().size))
	var mv: Vector2 = player.intents["move"] + it["move"]
	player.intents["move"] = mv.clampf(-1.0, 1.0)   # the keys' move stacks with the cursor's (0x41C04 sets the speed UP uses)
	player.intents["turn"] = float(player.intents["turn"]) + float(it["turn"]) * rate


## SPECIAL MOVES held with neither the swing button (0x41278) nor the cursor (0x4132B) taking over; the cursor flag
## [0xDA606] is also up under menus, so a free pointer or an open window turns them off too. Port: the drag ring is
## cleared while the key is up (the original fills it every frame, so a press right after a mouse look could move at once).
func _special_on() -> bool:
	return _held("special_moves") > 0.0 and not _swing_held and not cursor_held and captured and not _window_open()


static func _held(nm: String) -> float:
	return 1.0 if InputMap.has_action("bs_" + nm) and Input.is_action_pressed("bs_" + nm) else 0.0


func _physics_process(_delta: float) -> void:
	if player == null:
		return
	var bar: Variant = player.get("options_bar")
	var chat: Variant = player.get("chat_bar")
	# Under a menu in a network game the world runs (the level is PROCESS_MODE_ALWAYS) but the player stands still
	if player.get("controls_locked") or (bar != null and is_instance_valid(bar) and bar.is_open) \
			or (chat != null and is_instance_valid(chat) and chat.is_open()) or get_tree().paused \
			or _room_open():
		player.intents = {}
		_use_pressed = false
		_use_at = null
		_swing_click = false
		_switch = false
		_lantern = false
		_sneak = false
		_exit = false
		_holster = false
		_hot_key = -1
		_yaw_delta = 0.0      # mouse moves while answering aren't kept for later
		_pitch_delta = 0.0
		_drag.clear()
		_drag_now = Vector2.ZERO
		_special_drag.clear()
		_special_now = Vector2.ZERO
		last = {}
		cursor_region = -1
		_set_shape(SHAPE_MENU)
		return
	if _toggle_ms >= 0 and not _held("cursor"):   # here, not at the key-up: a screen opened by the cursor may have had it
		if cursor_toggled and Time.get_ticks_msec() - _toggle_ms >= TOGGLE_TAP_MS:
			set_cursor_toggle(false)
		_toggle_ms = -1
	if cursor_held and not _held("cursor") and not cursor_toggled:
		_set_cursor(false)   # released while a screen had the keys
	if _swing_held and not _held("swing_weapon"):
		_swing_held = false   # released while a screen had the mouse (its release never reached us)
		_drag.clear()
		_drag_now = Vector2.ZERO
	var move := Vector2(_held("right") - _held("left"), _held("forwards") - _held("backwards"))
	var still := 0.0 if cursor_held else 1.0   # HELP11: no moving or looking around with the "+" cursor up
	move *= still
	var swing: Variant = null
	if _swing_held:
		_drag.append(_drag_now)
		_drag_now = Vector2.ZERO
		if _drag.size() > 8:
			_drag.pop_front()
		var sum := Vector2.ZERO
		for d: Vector2 in _drag:
			sum += d
		if Combat.swing_ready(sum):
			swing = sum
			_drag.clear()
	if swing == null and _swing_click:
		swing = Vector2.ZERO   # a click: punches at once when bare-handed; ignored when armed
	_swing_click = false
	var rate := float(player.stats.get("turn_rate", Settings.TURN_RATE_DEFAULT)) / 128.0 if player.get("stats") is Dictionary else 1.0
	var special: Variant = null
	if _special_on():
		_special_drag.append(_special_now)
		if _special_drag.size() > 8:
			_special_drag.pop_front()
		var ssum := Vector2.ZERO
		for d: Vector2 in _special_drag:
			ssum += d   # code (0x21440): the 8-poll sum is kept, not cleared after a move
		special = ssum
		rate = 0.0   # code (0x3F1EA): no turn or look keys
		_yaw_delta = 0.0
		_pitch_delta = 0.0
	else:
		_special_drag.clear()
	_special_now = Vector2.ZERO
	# port (modern keys): in water JUMP held swims up and SNEAK MODE held swims down, beside MOVE UP / DOWN; they
	# neither jump nor flip sneak mode there. Settings.original_swim_keys keeps the original's MOVE UP / DOWN only.
	var swim_keys: bool = _swim_keys_on()
	var vertical := (_held("move_up") - _held("move_down")) * still
	if swim_keys:
		vertical = clampf(vertical + (_held("jump") - _held("sneak")) * still, -1.0, 1.0)
	player.intents = {
		"move": move,
		"turn": (_held("turn_left") - _held("turn_right")) * rate * still,
		"look": (_held("look_up") - _held("look_down")) * rate * still,
		"yaw_delta": _yaw_delta,
		"pitch_delta": _pitch_delta,
		"jump": _held("jump") > 0.0 and not cursor_held and not swim_keys,
		"use": _use_pressed,
		"switch_weapon": _switch,
		"lantern": _lantern,
		"sneak": _sneak,   # one-shot: player.gd flips sneak mode
		"exit_vehicle": _exit,   # one-shot: player.gd gets off a vehicle
		"vertical": vertical,   # MOVE UP / DOWN (actions 21 / 22): swimming
		"holster": _holster,   # one-shot: player.gd puts the weapon or spell away, or draws it
		"sprint": _held("sprint") > 0.0 and not cursor_held,   # held: player.gd sprints
	}
	if swing != null:
		player.intents["swing"] = swing
	if special != null:
		player.intents["special"] = special
	if _swing_held:
		player.intents["swing_held"] = true   # the eye doesn't rise while the swing button is held (0x41278)
	if _use_pressed and _use_at != null:
		player.intents["use_at"] = _use_at
	if cursor_held:
		player.intents["aim_at"] = _pointer()   # the "+" cursor aims a bow (missile.gd)
	if _hot_key >= 0:
		player.intents["hot_key"] = _hot_key
	_cursor_move(rate)
	last = player.intents.duplicate()
	_hot_key = -1
	_switch = false
	_lantern = false
	_sneak = false
	_exit = false
	_holster = false
	_yaw_delta = 0.0
	_pitch_delta = 0.0
	_use_pressed = false
	_use_at = null
