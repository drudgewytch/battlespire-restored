extends RefCounted
## The 26 bindable actions (the CONTROLS screen, code 0x1F481; live table 0x16C2B8, CONTROLS.DAT layout).
## Codes are the original's PC set-1 scancodes; mouse buttons are -1 (M1), -2 (M2), -4 (M3) (code 0x1F33B).
## The table, its rules (reserved keys, duplicates, DEFAULT) and the names shown are GAME.EXE's, read at
## conversion into build/menus/menus.json. Godot's InputMap actions "bs_<name>" are rebuilt from it, so play
## reads `Input.is_action_pressed("bs_forwards")` and so on.

## In the CONTROLS screen order = the index into the 0xE8229 table (code).
const ACTIONS := ["inventory", "automap", "char_sheet", "chat_bar", "chat_room", "fullscreen", "exit_vehicle",
	"switch_weapon", "special_moves", "swing_weapon", "sneak", "spellbook", "forwards", "backwards", "left",
	"right", "jump", "turn_right", "turn_left", "look_up", "look_down", "move_up", "move_down", "cursor",
	"select", "lantern"]

## Port constant (the CONTROLS.DAT, capture S39; key codes, not game data): I, M, C, T, Y, TAB, H, R, Q,
## M2, CTRL, B / W, S, A, D, SPCBAR, END, DEL, INS, HOME, PG UP, PG DN, ENTER / M1, O.
## FULLSCREEN (the Full Screen View) moved from Tab to V in this preset, Tab being SCORES (held) here.
const WASD_PRESET := [23, 50, 46, 20, 21, 47, 35, 19, 16, -2, 29, 48, 17, 31, 30, 32, 57, 79, 83, 82, 71, 73, 81,
	28, -1, 24]
const FULLSCREEN_I := 5
const TAB := 15
const V_KEY := 47

## Guess fallback when build/menus/menus.json is missing: the manual's printed table (pg 32), which matches 0xE8229.
const MANUAL_DEFAULTS := [68, 87, 67, 20, 46, 15, 32, 30, 57, -2, 31, 88, 72, 80, 75, 77, 56, 79, 83, 82, 71, 73,
	81, 28, -1, 38]

## Port actions (requested modern options; not in GAME.EXE's table, stored apart from its 26 codes as
## controls.port_keys, 0 = unbound). CURSOR TOGGLE: a tap turns the "+" cursor mode on and off (Enter-hold still
## works). Bound in the modern (WASD) preset only; DEFAULT, the original's keys, leaves it unbound. Bound in the WASD
## preset (X, left Shift), unbound with the original keys; both rebind on CONTROLS. SCORES (held: the scoreboard over
## the view in a network game, scoreboard.gd). The original has no score key (its scores are the chat room's faces and
## the level-end tally). WASD binds Tab, its FULLSCREEN moving to V; the original keys leave it unbound (Tab stays
## their FULLSCREEN). Older saved WASD keys move once (move_tab_to_scores).
const PORT_ACTIONS := ["cursor_toggle", "quick_save", "quick_load", "holster", "sprint", "scores"]
## CURSOR TOGGLE is on Enter, the CURSOR key itself (it was E, pressed by accident in play: the view
## stopped turning). One key does both: a tap switches the cursor, a hold shows it while held (player_input.gd).
const PORT_WASD := [28, 0, 0, 45, 42, 15]   # Enter, -, -, X, left Shift, Tab (WASD's FULLSCREEN is on V)
const ENTER := 28
const OLD_TOGGLE := 18   # E
const CURSOR_I := 23
const PORT_ORIGINAL := [0, 0, 0, 0, 0, 0]
const QUICK_KEYS := [1, 2]                  # the port slots set on MORE OPTIONS (kept by the presets)


## A preset's port keys with the player's quick-save / quick-load keys kept (they live on MORE OPTIONS).
static func keep_quick_keys(preset_keys: Array, current: Array) -> Array:
	var out := preset_keys.duplicate()
	for i: int in QUICK_KEYS:
		if i < out.size() and i < current.size():
			out[i] = int(current[i])
	return out


## Port keys stored before an action existed: the new slots get the preset's key (unbound with the original keys),
## unless that key is already used by another slot.
static func pad_port_keys(stored: Array, keys: Array) -> Array:
	var out := stored.duplicate()
	var chosen := port_preset("original" if keys == original_defaults() else "wasd")
	while out.size() < PORT_ACTIONS.size():
		var k := int(chosen[out.size()])
		out.append(0 if (keys.has(k) or out.has(k)) else k)
	return out


## keys saved before SCORES existed. A layout that isn't the original's, with FULLSCREEN still on Tab and
## SCORES unbound, moves FULLSCREEN to V (when V is free) and puts SCORES on Tab, once; any other layout is left alone.
## d: {keys, port_keys}; returns whether it moved.
static func move_tab_to_scores(d: Dictionary) -> bool:
	var keys: Array = d.get("keys", [])
	var port: Array = d.get("port_keys", [])
	var si := PORT_ACTIONS.find("scores")
	if keys.size() != ACTIONS.size() or si < 0 or si >= port.size() or keys == original_defaults():
		return false
	if int(keys[FULLSCREEN_I]) != TAB or int(port[si]) != 0 or keys.has(V_KEY) or port.has(V_KEY):
		return false
	keys[FULLSCREEN_I] = V_KEY
	port[si] = TAB
	return true


## Keys saved while CURSOR TOGGLE was on E: it moves to Enter, unless Enter does something else than CURSOR.
static func move_toggle_to_enter(d: Dictionary) -> bool:
	var keys: Array = d.get("keys", [])
	var port: Array = d.get("port_keys", [])
	if keys.size() != ACTIONS.size() or port.is_empty() or int(port[0]) != OLD_TOGGLE or port.has(ENTER):
		return false
	var at := keys.find(ENTER)
	if at >= 0 and at != CURSOR_I:
		return false
	port[0] = ENTER
	return true


static func port_preset(name: String) -> Array:
	return PORT_WASD.duplicate() if name == "wasd" else PORT_ORIGINAL.duplicate()


## code (0xE8291): Esc and F1-F8 can't be assigned ("That key is already used by the program.")
const RESERVED := [1, 59, 60, 61, 62, 63, 64, 65, 66]

## code (0x1F703 / 0x105BB): sensitivity 1.0 / 1.0, reverse off, double-click 8 ticks
const DEFAULT_SENS := 1.0
const DEFAULT_DCLICK := 8

## Set-1 scancode -> Godot physical keycode (the PC keyboard the original read).
const SCANCODE_TO_KEY := {
	1: KEY_ESCAPE, 2: KEY_1, 3: KEY_2, 4: KEY_3, 5: KEY_4, 6: KEY_5, 7: KEY_6, 8: KEY_7, 9: KEY_8, 10: KEY_9,
	11: KEY_0, 12: KEY_MINUS, 13: KEY_EQUAL, 14: KEY_BACKSPACE, 15: KEY_TAB, 16: KEY_Q, 17: KEY_W, 18: KEY_E,
	19: KEY_R, 20: KEY_T, 21: KEY_Y, 22: KEY_U, 23: KEY_I, 24: KEY_O, 25: KEY_P, 26: KEY_BRACKETLEFT,
	27: KEY_BRACKETRIGHT, 28: KEY_ENTER, 29: KEY_CTRL, 30: KEY_A, 31: KEY_S, 32: KEY_D, 33: KEY_F, 34: KEY_G,
	35: KEY_H, 36: KEY_J, 37: KEY_K, 38: KEY_L, 39: KEY_SEMICOLON, 40: KEY_APOSTROPHE, 41: KEY_QUOTELEFT,
	42: KEY_SHIFT, 43: KEY_BACKSLASH, 44: KEY_Z, 45: KEY_X, 46: KEY_C, 47: KEY_V, 48: KEY_B, 49: KEY_N, 50: KEY_M,
	51: KEY_COMMA, 52: KEY_PERIOD, 53: KEY_SLASH, 54: KEY_SHIFT, 55: KEY_KP_MULTIPLY, 56: KEY_ALT, 57: KEY_SPACE,
	58: KEY_CAPSLOCK, 59: KEY_F1, 60: KEY_F2, 61: KEY_F3, 62: KEY_F4, 63: KEY_F5, 64: KEY_F6, 65: KEY_F7,
	66: KEY_F8, 67: KEY_F9, 68: KEY_F10, 69: KEY_NUMLOCK, 70: KEY_SCROLLLOCK, 71: KEY_HOME, 72: KEY_UP,
	73: KEY_PAGEUP, 74: KEY_KP_SUBTRACT, 75: KEY_LEFT, 76: KEY_KP_5, 77: KEY_RIGHT, 78: KEY_KP_ADD, 79: KEY_END,
	80: KEY_DOWN, 81: KEY_PAGEDOWN, 82: KEY_INSERT, 83: KEY_DELETE, 87: KEY_F11, 88: KEY_F12,
}
## The original's keypad keys share the scancodes of the grey keys (the name table has one name each).
const KEYPAD_ALIASES := {KEY_KP_7: 71, KEY_KP_8: 72, KEY_KP_9: 73, KEY_KP_4: 75, KEY_KP_6: 77, KEY_KP_1: 79,
	KEY_KP_2: 80, KEY_KP_3: 81, KEY_KP_0: 82, KEY_KP_PERIOD: 83, KEY_KP_ENTER: 28}
const MOUSE_CODES := {-1: MOUSE_BUTTON_LEFT, -2: MOUSE_BUTTON_RIGHT, -4: MOUSE_BUTTON_MIDDLE}

static var _menus: Variant = null


static func menus() -> Dictionary:
	if _menus == null:
		var m: Variant = Data.read_json(Data.build_dir.path_join("menus/menus.json"))
		_menus = m if m is Dictionary else {}
	return _menus


static func original_defaults() -> Array:
	var codes: Array = menus().get("default_keys", {}).get("codes", [])
	if codes.size() != 26:
		return MANUAL_DEFAULTS.duplicate()
	return codes.map(func(c: Variant) -> int: return int(c))   # JSON numbers are floats


## What DEFAULT restores (code 0x1F703): the keys, both sensitivities, reverse and double-click; not the turn
## rate or the movement mode (those live in the player record).
static func default_controls() -> Dictionary:
	return {"keys": original_defaults(), "sens_x": DEFAULT_SENS, "sens_y": DEFAULT_SENS, "mouse_reverse": false,
		"double_click_ticks": DEFAULT_DCLICK, "port_keys": PORT_ORIGINAL.duplicate()}


static func preset(name: String) -> Array:
	return WASD_PRESET.duplicate() if name == "wasd" else original_defaults()


## Slots whose code equals another slot's (code 0x200AE, exact equality); drawn red. Port: CURSOR and CURSOR TOGGLE may
## share a key (a hold and a tap).
static func duplicates(table: Array) -> Array:
	var out := []
	for i in table.size():
		for j in table.size():
			if i != j and int(table[i]) == int(table[j]) and int(table[i]) != 0 \
					and not (mini(i, j) == CURSOR_I and maxi(i, j) == ACTIONS.size()):
				out.append(i)
				break
	return out


## "" when assigned, or the message id of strings in menus.json when refused (the table is unchanged).
static func assign(table: Array, i: int, code: int) -> String:
	if code in RESERVED:
		return "reserved_key"
	table[i] = code
	return ""


static func can_exit(table: Array) -> bool:
	return duplicates(table).is_empty()


static func scancode_to_key(code: int) -> int:
	return int(SCANCODE_TO_KEY.get(code, KEY_NONE))


## Delete or Backspace while a port slot (TOGGLE, HOLSTER, SPRINT, SCORES on CONTROLS; SAVE KEY, LOAD KEY on MORE
## OPTIONS) waits for its key leaves it unbound. The original's 26 actions have no unbind (the manual: Esc and F1-F8
## are reserved) and still take these keys.
static func is_clear_key(e: InputEvent) -> bool:
	if not (e is InputEventKey):
		return false
	var k := e as InputEventKey
	var kc := k.keycode if k.keycode != KEY_NONE else k.physical_keycode
	return kc == KEY_DELETE or kc == KEY_BACKSPACE


## The original's code for a key or mouse event, 0 when it has none.
static func code_for_event(e: InputEvent) -> int:
	if e is InputEventMouseButton:
		for c: int in MOUSE_CODES:
			if MOUSE_CODES[c] == (e as InputEventMouseButton).button_index:
				return c
		return 0
	if not (e is InputEventKey):
		return 0
	var k := e as InputEventKey
	var kc := int(k.physical_keycode) if k.physical_keycode != KEY_NONE else int(k.keycode)
	if KEYPAD_ALIASES.has(kc):
		return int(KEYPAD_ALIASES[kc])
	if kc == KEY_SHIFT and k.location == KEY_LOCATION_RIGHT:
		return 54
	for c: int in SCANCODE_TO_KEY:
		if int(SCANCODE_TO_KEY[c]) == kc:
			return c
	return 0


static func _events_for(code: int) -> Array:
	var out := []
	if MOUSE_CODES.has(code):
		var m := InputEventMouseButton.new()
		m.button_index = MOUSE_CODES[code]
		out.append(m)
		return out
	var key := scancode_to_key(code)
	if key == KEY_NONE:
		return out
	var e := InputEventKey.new()
	e.physical_keycode = key as Key
	out.append(e)
	for kp: int in KEYPAD_ALIASES:
		if int(KEYPAD_ALIASES[kp]) == code:
			var a := InputEventKey.new()
			a.physical_keycode = kp as Key
			out.append(a)
	return out


## Rebuild the InputMap actions bs_<name> from a 26-code table (and the port actions from their codes).
static func register_input_map(table: Array, port: Array = []) -> void:
	var names := ACTIONS + PORT_ACTIONS
	var codes := table.slice(0, ACTIONS.size())
	while codes.size() < ACTIONS.size():
		codes.append(0)
	codes += port
	for i in names.size():
		var act := "bs_" + str(names[i])
		if InputMap.has_action(act):
			InputMap.action_erase_events(act)
		else:
			InputMap.add_action(act, 0.2)
		if i < codes.size() and int(codes[i]) != 0:
			for e: InputEvent in _events_for(int(codes[i])):
				InputMap.action_add_event(act, e)


## The 26 codes and the port codes in one list (CONTROLS' duplicate check); unbound port slots (0) never clash.
static func all_codes(d: Dictionary) -> Array:
	return (d.get("keys", []) as Array) + (d.get("port_keys", []) as Array)


## The name the CONTROLS screen shows (0xE80C5 per scancode, 0xED50E[-code] for mouse buttons).
static func key_name(code: int) -> String:
	if code < 0:
		var mn: Array = menus().get("mouse_names", {}).get("names", [])
		return str(mn[-code]) if -code < mn.size() else "M%d" % [{-1: 1, -2: 2, -4: 3}.get(code, 0)]
	var names: Array = menus().get("key_names", {}).get("names", [])
	if code < names.size():
		return str(names[code])
	return OS.get_keycode_string(scancode_to_key(code) as Key).to_upper()


## True when key `k` is bound to `action` (screens that close on their own action's key: the spellbook bar,
## the inventory).
static func key_bound(action: String, k: int) -> bool:
	var act := "bs_" + action
	if not InputMap.has_action(act):
		return false
	for e: InputEvent in InputMap.action_get_events(act):
		if e is InputEventKey and int((e as InputEventKey).physical_keycode) == k:
			return true
	return false


## The spell hot key a key press means, 0-7 for F1-F8, or -1 (HOT KEYS). F1-F8 always (reserved, 0xE8291). Modern also
## takes the number row 1-8, unless that number is bound to an action (the action wins).
static var numbers_last := false   # the last spell slot key pressed was the number row (labels follow it)


static func hot_key_name(slot: int) -> String:
	return str(slot + 1) if numbers_last and not preload("res://scripts/settings.gd").original_hot_keys() else "F%d" % (slot + 1)


static func hot_key_for(k: int) -> int:
	if k >= KEY_F1 and k <= KEY_F8:
		numbers_last = false
		return k - KEY_F1
	if k >= KEY_1 and k <= KEY_8 and not preload("res://scripts/settings.gd").original_hot_keys():
		for act: StringName in InputMap.get_actions():
			if str(act).begins_with("bs_") and key_bound(str(act).substr(3), k):
				return -1
		numbers_last = true
		return k - KEY_1
	return -1


static func hot_key_index(e: InputEventKey) -> int:
	if e == null:
		return -1
	var k := int(e.physical_keycode) if e.physical_keycode != KEY_NONE else int(e.keycode)
	var n := hot_key_for(k)
	return n if n >= 0 else (hot_key_for(int(e.keycode)) if e.keycode >= KEY_F1 and e.keycode <= KEY_F8 else -1)


static func message(id: String) -> String:
	return str(menus().get("strings", {}).get(id, {}).get("text", ""))


## Slider position p = (x - x0) x 100 / (x1 - x0) (code: each slider handler).
static func slider_p(x: float, x0: float, x1: float) -> float:
	return clampf((x - x0) * 100.0 / (x1 - x0), 0.0, 100.0)


## code (0x1F54C / 0x1F5AA): p x 3/100 + 0.01
static func sens_from(p: float) -> float:
	return p * 3.0 / 100.0 + 0.01


## The CONTROLS sensitivity bars. Original: whole positions, p x 3/100 + 0.01 (0.03 steps). Modern: no rounding and a
## squared curve, 0.01 + 3 x (p/100)^2 (the same 0.01-3.01 range, fine steps at the low end where players set it).
## Sensitivities are what is stored, so switching keeps the player's speed.
static func sens_from_fine(p: float) -> float:
	return 0.01 + 3.0 * pow(clampf(p, 0.0, 100.0) / 100.0, 2.0)


static func fine_p(sens: float) -> float:
	return 100.0 * sqrt(clampf((sens - 0.01) / 3.0, 0.0, 1.0))


static func sens_for_slider(p: float, original: bool) -> float:
	return sens_from(floorf(p)) if original else sens_from_fine(p)


## The bar's filled share 0-1 for a sensitivity (code: (s - 0.01) / 2.99; modern: the curve's position).
static func sens_fill(sens: float, original: bool) -> float:
	return clampf((sens - 0.01) / 2.99, 0.0, 1.0) if original else fine_p(sens) / 100.0


## code (0x1F6A8): p/10 + 8 ticks
static func dclick_from(p: float) -> int:
	return int(p) / 10 + 8


## code (0x1F7D5): p x 256/100 clamped 10..256, a byte (256 wrapped to 0 and the main loop 0x12BDE made it 128).
## Bug fix: clamped to 255.
static func turn_rate_from(p: float) -> int:
	return clampi(int(p) * 256 / 100, 10, 255)
