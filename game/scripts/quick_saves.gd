extends RefCounted
## The autosave at each level start (AUTOSAVE, into the reserved `auto` slot) and the opt-in quick-save / quick-load
## keys (bindings.gd port actions QUICK SAVE / QUICK LOAD, unbound until the player sets them on MORE OPTIONS).
## GAME.EXE has neither. Single player only, like every save (0xE82F5); a dead player isn't saved (save_game.gd).

const Settings := preload("res://scripts/settings.gd")
const SaveGame := preload("res://scripts/save_game.gd")
const ConfirmDialog := preload("res://scripts/confirm_dialog.gd")
const MouseMode := preload("res://scripts/mouse_mode.gd")

const AUTOSAVE_DELAY_S := 1.0          # port: once the level has settled round the player
const AUTO_NAME := "Autosave"
const QUICK_NAME := "Quick save"
const SAVED := "Quick save done."
const NO_QUICK := "There is no quick save."
const LOAD_ASK := "Load the quick save?"
const NOT_NOW := "You cannot save now."

static var last_dialog: CanvasLayer = null   # the last quick-load question (tests)


static func exists(slot: String) -> bool:
	return FileAccess.file_exists(SaveGame.slot_dir(slot).path_join(SaveGame.FILE))


## A new level start (a new game or a level advance; not a loaded game): the autosave after a short settle.
static func level_started(lv: Node) -> void:
	if not Settings.autosave() or lv == null or not lv.is_inside_tree() or not lv.get("from_save").is_empty():
		return
	# The timer can outlive the level (a quit or a level change while paused under the settle); a captured freed node
	# makes the engine print "Lambda capture at index 0 was freed", so the lambda holds a WeakRef
	var ref: WeakRef = weakref(lv)
	lv.get_tree().create_timer(AUTOSAVE_DELAY_S, false).timeout.connect(func() -> void:
		var l: Node = ref.get_ref()
		if l != null and l.is_inside_tree():
			autosave(l))


## "" or why not (save_game.gd write's reasons, "off").
static func autosave(lv: Node) -> String:
	if not Settings.autosave():
		return "off"
	var coop: Node = lv.get("net_coop")
	if SaveGame.SpellCaster.network_game and not (coop != null and coop.is_host()):
		return "network"   # no saves in a network game but a co-op host's (save_game.gd write): no thumbnail either
	return SaveGame.write(SaveGame.AUTO, AUTO_NAME, SaveGame.capture(lv.get_viewport()), lv, false)


static func quick_save(lv: Node) -> String:
	var why := SaveGame.write(SaveGame.QUICK, QUICK_NAME, SaveGame.capture(lv.get_viewport()), lv, false)
	var msgs: Variant = lv.get("messages")
	if msgs != null:
		msgs.show_message(SAVED if why == "" else NOT_NOW)
	return why


## The quick-load key: at once in ORIGINAL SAVE CONFIRM, else after ARE YOU SURE ("Load the quick save?").
## Returns "none" (no quick save), "asked" or "loaded".
static func quick_load(lv: Node) -> String:
	var msgs: Variant = lv.get("messages")
	if SaveGame.SpellCaster.network_game:   # no saves in a network game (0xE82F5)
		if msgs != null:
			msgs.show_message(NOT_NOW)
		return "none"
	if not exists(SaveGame.QUICK):
		if msgs != null:
			msgs.show_message(NO_QUICK)
		return "none"
	if Settings.original_save_confirm():
		_load(lv)
		return "loaded"
	var sure := ConfirmDialog.new()
	sure.image = "SURE00"
	lv.add_child(sure)
	last_dialog = sure
	if msgs != null:
		msgs.show_message(LOAD_ASK)
	lv.get_tree().paused = true   # single player pauses under a question, as under the original's menus
	# The pointer is shown for YES / NO and captured again on NO (as the options bar does, options_bar.gd
	# _mouse_before); a YES loads, and the load captures it
	var mouse_before := MouseMode.get_mode()
	MouseMode.set_mode(Input.MOUSE_MODE_VISIBLE)
	sure.answered.connect(func(yes: bool) -> void:
		if msgs != null and is_instance_valid(msgs):
			msgs.remove(LOAD_ASK)
		if is_instance_valid(lv) and lv.is_inside_tree():
			lv.get_tree().paused = false
		if not yes and mouse_before == Input.MOUSE_MODE_CAPTURED:
			MouseMode.set_mode(Input.MOUSE_MODE_CAPTURED)
		sure.queue_free()
		if yes and is_instance_valid(lv):
			_load(lv))
	sure.ask()
	return "asked"


static func _load(lv: Node) -> void:
	var app: Variant = lv.get("app")
	if app != null:
		# A quick load goes straight back to play, in original mode too (only the options bar's own LOAD comes back to
		# the bar there, load_game's from_bar), so it is loaded as from outside the bar
		app.load_game(SaveGame.QUICK, true)
