extends Node
## Root of the app: swaps between the menus and the level.
##
## Command-line options (after `--`):
##   --custom-maps        CUSTOM MAPS
##   --test-map=<folder>  play a custom map
##   --dedicated=<json>   a dedicated server (with --headless)
##   --data=, --master=   the converted data's folder, the master server

const FrontEnd := preload("res://scripts/front_end.gd")
const LevelViewer := preload("res://scripts/level_viewer.gd")
const LevelCollision := preload("res://scripts/level_collision.gd")
const WeaponView := preload("res://scripts/weapon_view.gd")
const Player := preload("res://scripts/player.gd")
const PC := preload("res://scripts/player_constants.gd")
const Combat := preload("res://scripts/combat.gd")
const Character := preload("res://scripts/character.gd")
const SpriteBillboard := preload("res://scripts/sprite_billboard.gd")
const Monster := preload("res://scripts/monster.gd")
const MonsterAI := preload("res://scripts/monster_ai.gd")
const Hud := preload("res://scripts/hud.gd")
const InventoryScreen := preload("res://scripts/inventory_screen.gd")
const WorldItems := preload("res://scripts/world_items.gd")
const Items := preload("res://scripts/items.gd")
const Inventory := preload("res://scripts/inventory.gd")
const ItemModelView := preload("res://scripts/item_model_view.gd")
const Settings := preload("res://scripts/settings.gd")
const ConfirmDialogScript := preload("res://scripts/confirm_dialog.gd")
const MouseModeScript := preload("res://scripts/mouse_mode.gd")
const LevelLighting := preload("res://scripts/level_lighting.gd")
const Jump := preload("res://scripts/jump.gd")
const LevelMachinery := preload("res://scripts/level_machinery.gd")
const NodeGraphScript := preload("res://scripts/node_graph.gd")
const MonsterMathScript := preload("res://scripts/monster_math.gd")
const Dialogue := preload("res://scripts/dialogue.gd")
const TalkFlags := preload("res://scripts/talk_flags.gd")
const DialogueActions := preload("res://scripts/dialogue_actions.gd")
const ConversationScreen := preload("res://scripts/conversation_screen.gd")
const ObjectTalker := preload("res://scripts/object_talker.gd")
const BsText := preload("res://scripts/bs_text.gd")
const BsFont := preload("res://scripts/bs_font.gd")
const MessageLineScript := preload("res://scripts/message_line.gd")
const LevelText := preload("res://scripts/level_text.gd")
const RiddleScreen := preload("res://scripts/riddle_screen.gd")
const BookScreen := preload("res://scripts/book_screen.gd")
const PlayerInputScript := preload("res://scripts/player_input.gd")
const LevelScripts := preload("res://scripts/level_scripts.gd")
const Sigils := preload("res://scripts/sigils.gd")
const VideoPlayer := preload("res://scripts/video_player.gd")
const LevelSky := preload("res://scripts/level_sky.gd")
const Interiors := preload("res://scripts/interiors.gd")
const Spells := preload("res://scripts/spells.gd")
const SpellbookBar := preload("res://scripts/spellbook_bar.gd")
const SpellDialogs := preload("res://scripts/spell_dialogs.gd")
const DetectOverlay := preload("res://scripts/detect_overlay.gd")
const ActiveEffects := preload("res://scripts/active_effects.gd")
const Bindings := preload("res://scripts/bindings.gd")
const HelpPage := preload("res://scripts/help_page.gd")
const MenuScreenScript := preload("res://scripts/menu_screen.gd")
const SharpUi := preload("res://scripts/sharp_ui.gd")
const SaveGameScript := preload("res://scripts/save_game.gd")
const NetSessionScript := preload("res://scripts/net_session.gd")

## The developer tools: null in a copy of the game without their files, and then nothing opens them.
static var MainMenu: GDScript = _tool_script("main_menu")
static var TextureBrowser: GDScript = _tool_script("texture_browser")
static var ModelViewer: GDScript = _tool_script("model_viewer")
static var DevKeyScript: GDScript = _tool_script("dev_key")
static var SpectateScript: GDScript = _tool_script("spectate")


static func _tool_script(n: String) -> GDScript:
	var p := "res://scripts/%s.gd" % n
	return load(p) if ResourceLoader.exists(p) else null


static func is_dev_list(n: Node) -> bool:
	return n != null and MainMenu != null and n.get_script() == MainMenu
const MapCatalogueScript := preload("res://scripts/map_catalogue.gd")
const ModsScript := preload("res://scripts/mods.gd")
const ModMapsScript := preload("res://scripts/mod_maps.gd")
const CharacterMaker := preload("res://scripts/character_maker.gd")
const Advancement := preload("res://scripts/advancement.gd")
const ClassStore := preload("res://scripts/class_store.gd")
const Automap := preload("res://scripts/automap.gd")
const NetRules8c := preload("res://scripts/net_rules.gd")

var current: Node
## The mouse travel since the level-up sheet's last frame, counted until the next level's first play frame (MOUSE CARRY
## = Original applies it there, level_viewer.gd).
var advance_mickeys := Vector2.ZERO
var counting_mickeys := false


func _input(e: InputEvent) -> void:
	if counting_mickeys and e is InputEventMouseMotion:
		advance_mickeys += (e as InputEventMouseMotion).relative


var carry := {}   # the player moving on to the next level: {"stats", "inventory"}; a new game: {"stats", "items", "caster", "new_game"}
## The developer path: `--dev`, `--level=` or the developer level list. The level viewer's own keys (F10, 1-5, N, P, F,
## PgUp/PgDn) work only then, so no original key is shadowed in a normal run.
var dev_mode := false
## The developer key: Ctrl+Shift+D opens the developer list from anywhere and, on the list, goes back to the game
## (SELECT SCENARIO). Only in debug builds, so a release never has it, whatever it is started with. F12 is the spellbook (action 11)
## and Ctrl+D alone was the old hidden key on SELECT SCENARIO; neither is used.
var dev_key_enabled := false
var _dev_key: Node = null


static func dev_key_allowed(_args: Array, debug: bool) -> bool:
	return debug and DevKeyScript != null


static func is_dev_key(e: InputEvent) -> bool:
	var k := e as InputEventKey
	return k != null and k.pressed and not k.echo and k.ctrl_pressed and k.shift_pressed and not k.alt_pressed \
		and (k.keycode == KEY_D or k.physical_keycode == KEY_D)


## The developer key: the list from anywhere (an intro under way is dropped, a paused screen let go); the same key
## on the list goes back to the game.
func dev_key() -> void:
	if not dev_key_enabled:
		return
	get_tree().paused = false
	if is_dev_list(current):
		back_to_game()
	else:
		show_menu(true)


## Ctrl+Shift+I, with the developer key's rule (debug builds only), turns the own player's invincibility on and off
## (player.gd dev_invincible): no damage, never dies. It holds across levels and network games (each machine's own
## player) until turned off or the game quits.
static func is_invincible_key(e: InputEvent) -> bool:
	var k := e as InputEventKey
	return k != null and k.pressed and not k.echo and k.ctrl_pressed and k.shift_pressed and not k.alt_pressed \
		and (k.keycode == KEY_I or k.physical_keycode == KEY_I)


func toggle_invincible() -> void:
	if not dev_key_enabled:
		return
	var P: GDScript = load("res://scripts/player.gd")
	P.dev_invincible = not P.dev_invincible
	var lv: Node = current
	if lv != null and lv.get("messages") != null:
		lv.messages.show_message("Invincible: %s (developer)" % ("OFF" if not P.dev_invincible else ("ON" if P.invincible_now() else "not in a game another machine hosts")))


func _add_dev_key() -> void:
	_dev_key = Node.new()
	_dev_key.name = "dev_key"
	_dev_key.process_mode = Node.PROCESS_MODE_ALWAYS   # paused screens (death, videos) included
	_dev_key.set_script(DevKeyScript)
	add_child(_dev_key)
	# _input goes to the last child first: keep the key's node there so no screen can take the press before it
	child_entered_tree.connect(func(n: Node) -> void:
		if n != _dev_key and n.get_parent() == self and is_instance_valid(_dev_key):
			move_child.call_deferred(_dev_key, -1))


## NEW GAME with the created character: CharacterMaker.finalize's {"stats", "items", "caster"}. The race bonus is added
## at game start (0x12AD3 -> 0x3BA58, not when a save is loaded); the first campaign level opens and its player is
## built from the carry instead of data/character_test.json.
func start_new_game(new_carry: Dictionary, cinematic := true) -> void:
	CharacterMaker.apply_race_bonus(new_carry["stats"])
	new_carry["new_game"] = true
	carry = new_carry
	var c: Variant = Data.read_json(Data.build_dir.path_join("levels/campaign.json"))
	var first := "L1"
	if c is Dictionary and not (c.get("files", []) as Array).is_empty():
		first = str(c["files"][0])
	open_level(first, cinematic)


## Single player with a saved character (personal_save.gd to_carry + "file"): the campaign level it reached starts
## afresh (its own items and creatures, as a level start) with the character as saved; the race bonus is in its record
## already. No intro.
func continue_character(c: Dictionary) -> void:
	var file := str(c.get("file", ""))
	var camp: Variant = Data.read_json(Data.build_dir.path_join("levels/campaign.json"))
	if not (camp is Dictionary) or not (camp.get("files", []) as Array).has(file.to_upper()):
		file = str(camp["files"][0]) if camp is Dictionary and not (camp.get("files", []) as Array).is_empty() else "L1"
	c.erase("file")
	c.erase("personal")
	carry = c
	open_level(file.to_upper())


## The network game's map with the created character (0x12914-0x12B9E): the race bonus as in single player, the map
## from the catalogue (a mod map from its own folder), the game's play number (no single-player reset); the level opens
## the pre-game chat room (level_viewer._open_net_room).
func start_network_game(new_carry: Dictionary, rejoin := false, save := {}) -> void:
	net_kept = {}
	if not rejoin:
		CharacterMaker.apply_race_bonus(new_carry["stats"])
		new_carry["new_game"] = true
	carry = new_carry
	if Net.is_host() and not rejoin and save.is_empty():
		save = preload("res://scripts/coop_save.gd").take_resume()   # a co-op game from a save
	if Net.is_host():
		Net.served_map()   # a new map's download bundle is built while the level loads (cached per map)
	var r: Dictionary = MapCatalogueScript.for_game(Net.settings)   # map download: by hash first
	var v := LevelViewer.new()
	v.app = self
	v.level_name = str(r.get("file", Net.settings.get("file", "L1")))
	v.level_dir = str(r.get("dir", ""))
	v.play_override = int(Net.settings.get("play", 1))
	v.net_game = true
	v.dev = false
	v.from_save = save   # the host's co-op load (the level opens its room after the saved state)
	dev_mode = false
	_swap(v)


## The dedicated server running this process (null in a normal game).
const DedicatedScript := preload("res://scripts/dedicated.gd")
var dedicated: Node = null


## The character a dropped player reconnects with: its state when its level ended.
var net_last_carry := {}
## A dedicated server's next map this player follows it to: {target "ip:port", password, points, carry}.
var net_follow := {}
const JoinCodeScript := preload("res://scripts/join_code.gd")
const FOLLOW_LINE := "Following the server to its next map..."
const FOLLOW_GAP_S := 1.5
## a character that couldn't follow its server yet (the next map's download refused, cancelled or failed, or no
## answer) is kept, as net_follow: the next join of the same server plays it (multi_front.gd). Any network game ends it.
var net_kept := {}
const KEPT_LINE := "Your character is kept for that server: join again."
## Answers that asking again won't change.
const FOLLOW_STOPS := ["no_map", "map", "version", "data", "exe", "password", "banned", "ban", "kicked", "character"]
var follow_tries := 20             # tests shorten these
var follow_answer_ms := 5000.0


## Join the dedicated server again (it hosts its next map a few seconds after its tally) and drop into the new match
## with the same character. A server that doesn't come back, or whose next game asks another points budget, leaves this
## player at MULT00 as before.
func _follow_server() -> void:
	var f := net_follow
	net_follow = {}
	if f.is_empty():
		return   # a second call for the same end (the first is following)
	# From the tally the player stays on it (the level is detached from the session) until the next match starts or
	# its Exit is pressed; otherwise (a player still loading) MULT00 with the line, as before
	var holder: Node = current
	var on_tally: bool = holder != null and holder.get("net_flow") != null and holder.net_flow.get("tally") != null
	if not on_tally:
		get_tree().paused = false
		show_front_end("MULT00")
		if current is FrontEnd:
			current.screen.message(FOLLOW_LINE)
	var by_code: bool = JoinCodeScript.is_code(str(f["target"]))   # it was joined by its code: the same code again
	var at := str(f["target"]).rsplit(":", true, 1)
	var why_not := "host_left"
	for i in follow_tries:
		await get_tree().create_timer(FOLLOW_GAP_S, true, false, true).timeout
		if on_tally and (current != holder or not is_instance_valid(holder) or holder.net_flow.get("tally") == null):
			return   # Exit on the tally: the player left
		if (not on_tally and not (current is FrontEnd)) or Net.active():
			return   # the player went elsewhere meanwhile
		var res := []
		var heard := func(ok: bool, why: String) -> void: res.append([ok, why])
		Net.join_result.connect(heard, CONNECT_ONE_SHOT)
		var offers := []
		var offered := func(title: String, n: int) -> void: offers.append([title, n])
		Net.map_offer.connect(offered)
		var err := OK
		var jc: Node = null
		if by_code:
			jc = JoinCodeScript.join(Net, str(f["target"]), str(f["password"]), preload("res://scripts/master_client.gd").configured_url())
		else:
			err = Net.join_game(at[0], int(at[1]), str(f["password"]))
		var t0 := Time.get_ticks_msec()
		while err == OK and res.is_empty() and offers.is_empty() and Time.get_ticks_msec() - t0 < follow_answer_ms * (3.0 if by_code else 1.0):
			await get_tree().process_frame
		Net.map_offer.disconnect(offered)
		if not offers.is_empty():
			# The next map isn't on this machine (it sat on the tally, retrying): ask, as a first join
			Net.join_result.disconnect(heard)
			if (on_tally and (current != holder or not is_instance_valid(holder) or holder.net_flow.get("tally") == null)) \
					or (not on_tally and not (current is FrontEnd)):
				Net.decline_map()   # the player left in that frame
				return
			get_tree().paused = false
			net_kept = f
			show_front_end("FOLLOW")
			current.open_follow_offer(f, offers[0][0], offers[0][1])
			return
		if err != OK or res.is_empty() or not res[0][0]:
			# No answer: this attempt's connection goes before the next (left open, it would join later unseen and
			# take a bot's place)
			if Net.join_result.is_connected(heard):
				Net.join_result.disconnect(heard)
			if jc != null and is_instance_valid(jc):
				jc.stop(true)   # nor may its code's try go on
			Net.leave()
			if not res.is_empty() and not res[0][0] and str(res[0][1]) in FOLLOW_STOPS:
				why_not = str(res[0][1])
				break
			continue
		if on_tally and (current != holder or not is_instance_valid(holder) or holder.net_flow.get("tally") == null):
			Net.leave()   # Exit pressed while this attempt was answered
			return
		if str(res[0][1]) == "dropin" and int(Net.settings.get("points", 0)) == int(f["points"]):
			get_tree().paused = false   # the tally's pause (its level goes now)
			start_network_game(f["carry"], true)
			return
		Net.leave()   # another kind of game, or another budget: the player chooses again
		break
	if on_tally:
		if current != holder:
			return
		get_tree().paused = false
		show_front_end("MULT00")
	if current is FrontEnd:
		net_kept = f
		current.screen.message(preload("res://scripts/multi_front.gd").REASONS[why_not])
		current.screen.message(KEPT_LINE)


## the server moved on while this player made its character (front_end.gd): join
## the match it runs now with the finished character. The race bonus goes on here, once, as start_network_game's.
func follow_created(to: Dictionary, made: Dictionary) -> void:
	if not made.has("personal"):
		CharacterMaker.apply_race_bonus(made["stats"])
		made["new_game"] = true
	net_follow = to.duplicate()
	net_follow["carry"] = made
	_follow_server()


## A reconnect accepted (multi_front.gd): the running map with the character as it was (no race bonus again).
func rejoin_network_game() -> void:
	var c: Dictionary = net_last_carry
	net_last_carry = {}
	start_network_game(c, true)


## The network session ended (Quit in the room, the host left or was lost, a boot): MULT00, with the reason when the
## session didn't end by our own choice. Quit from the room in play (after the C key or a death) goes to SELECT
## SCENARIO instead.
var net_quit_to_menu := false
func net_session_ended(reason: String) -> void:
	if not net_follow.is_empty():
		_follow_server.call_deferred()
		return
	if spectating:   # a spectated match (spectate.gd) goes back to the developer list
		end_spectate()
		dev_mode = true
		show_menu()
		return
	if dedicated != null and dedicated.session_over(reason):
		return   # a dedicated server hosts its next game instead of showing the front end
	if current is LevelViewer and current.get("player") != null and reason in ["host_lost", "booted"]:
		var p: Node = current.player
		net_last_carry = {"stats": p.stats, "inventory": p.inventory, "caster": p.caster.snapshot(), "clock_ms": int(p.game_ms)}
	get_tree().paused = false
	var to_menu := net_quit_to_menu and reason == "left"   # Quit in the room in play
	net_quit_to_menu = false
	show_front_end("" if to_menu else "MULT00")
	var why: Dictionary = NetRules8c.ENDED_LINES
	if why.has(reason) and current is FrontEnd:
		await get_tree().process_frame
		if current is FrontEnd:
			current.screen.message(why[reason])


## code (0x268A1), after jump.smk and the advance-mode sheet (level_viewer.advance_level; the sheet's close already
## wrote the pool left back to `build_points`, 0x55ADC): the play number + 1 (7 becomes 8, 0x2699D-0x269A6), the
## class auto-save at the new level (0x391D6 -> 0x3B39C; it may ask EXIST0 and waits for the answer), flags cleared
## (0x43CFD), the same player in the next level. Plays 7 and up have no sheet and no save (0x268BF). The 4c
## `experience` key is gone: the level's bonus reaches the player only through the sheet's pool.
## - `class_level` (+0x29F, the character's level the backstab reads) goes to the new play number. The original writes
##   it only when the class is saved, so a NO to the overwrite question leaves it; the port's default advances it
##   either way, and Settings.original_level_points keeps the original's.
## - The sneak flag and the rest of the record go on unchanged. Nothing follows the last level (it ends another way).
func advance_from(lv: Node) -> void:
	var c: Variant = Data.read_json(Data.build_dir.path_join("levels/campaign.json"))
	if not (c is Dictionary):
		return
	var files: Array = c["files"]
	var i := files.find(str(lv.level_name).to_upper())
	if i < 0 or i + 1 >= files.size():
		return
	var n: int = lv.play_number()
	Settings.note_campaign_done(n)   # a finished level opens the next on modern co-op's list
	lv.player.end_level()   # a ready spell is refunded (already done before the sheet); timed effects go on
	var st: Dictionary = lv.player.stats
	Automap.clear(st)   # code (0x43CFD -> 0x43CAA): the automap masks go, every level starts unexplored
	var next_play := n + 1
	if next_play == 7:
		next_play = 8   # code (0x2699D-0x269A6)
	if Advancement.wants_sheet(n, false):   # code (0x268BF): from play 7 up, no sheet and no class save
		var saved := "none"
		if str(st.get("class_name", "")) != "":
			saved = await auto_save_class(lv, next_play)
		if not (saved == "skipped" and Settings.original_level_points()):
			st["class_level"] = next_play   # port fix; the save writes it too (0x3B4B2)
	if not is_instance_valid(lv):
		return   # the level was freed while the question was up
	carry = {"stats": st, "inventory": lv.player.inventory, "caster": lv.player.caster.snapshot(),
		# The player object outlives the level (0x268A1 parks it, 0x22ECC / 0x2365C set only x, y, z), so the next
		# level starts with this heading (+3) and look pitch (record +0x29C)
		"yaw": lv.player.yaw, "pitch": lv.player.pitch,
		"clock_ms": int(lv.player.game_ms)}
	# the record now belongs to the next level: the old player (freed with its level, at the end of a frame that may
	# still tick it) stops, so it can't run the carried effects on its own clock once they are moved to the new one
	lv.player.process_mode = Node.PROCESS_MODE_DISABLED
	if lv.has_method("store_personal"):
		lv.store_personal(next_play, str(files[i + 1]))   # the whole character at every level end
	advance_mickeys = Vector2.ZERO   # from here (the sheet and its question drained the counters) to the first frame
	counting_mickeys = true
	TalkFlags.session().reset()
	if lv.get("net_game") == true and Net.active():
		await _net_next_level(str(files[i + 1]), next_play)   # the next map as a network level, its room
		return
	open_level(str(files[i + 1]))


## The co-op game moves on (every machine the same way): the session's map becomes the next campaign file, the LOADING
## GAME LEVEL picture (clip 1:18:08) while it loads, and the level opens its level-end room.
var net_loading: CanvasLayer = null
var net_moving_on := false   # the swap to the next network level is under way (the old level keeps the session)


func _net_next_level(file: String, play: int) -> void:
	for r: Dictionary in MapCatalogueScript.for_type(NetRules8c.Type.COOP):
		if str(r.get("file", "")).to_upper() == file.to_upper():
			Net.settings["map"] = str(r["id"])
			Net.settings["hash"] = MapCatalogueScript.content_hash(r)   # a reconnect checks this map
	Net.settings["file"] = file
	Net.settings["play"] = play
	net_loading = MenuScreenScript.new()
	net_loading.place = MenuScreenScript.Place.FULL
	add_child(net_loading)
	net_loading.layer = 30
	net_loading.setup("LOADING", [])
	net_loading.open(false)
	# Loading, as before the first level: the load answers nobody, and a long one was taken for a lost player (20 s)
	# or a lost host (30 s). The next level's room says Finished again (its reason 3)
	Net.set_status(NetRules8c.St.LOADING)
	for k in 2:
		await get_tree().process_frame
	net_moving_on = true
	start_network_game(carry, true)
	await get_tree().process_frame   # the old level leaves the tree at the end of the swap's frame
	net_moving_on = false
	if is_instance_valid(net_loading):
		net_loading.queue_free()
	net_loading = null


## A co-op load moves the game to the save's map as the next level does (net_coop.gd go_to_load; the session's
## next_level already ran): every machine with its character as it is now (the saved records come at the start,
## coop_save.gd), the host with the save's world.
func net_load_level(file: String, play: int, map_id: String, map_hash: String, save: Dictionary) -> void:
	if not (current is LevelViewer) or not Net.active():
		return
	Net.set_status(NetRules8c.St.LOADING)   # as _net_next_level: two frames for the word to go out first
	for k in 2:
		await get_tree().process_frame
	if not (current is LevelViewer) or not Net.active():
		return
	var p: Node = current.get("player")
	var c := {"stats": p.stats, "inventory": p.inventory, "caster": p.caster.snapshot(), "yaw": p.yaw, "pitch": p.pitch,
		"clock_ms": int(p.game_ms)} \
		if p != null else carry
	TalkFlags.session().reset()   # the save's (the host's) or the resync's (clients) come with the start
	Net.settings["map"] = map_id
	Net.settings["hash"] = map_hash
	Net.settings["file"] = file
	Net.settings["play"] = play
	net_moving_on = true
	start_network_game(c, true, save)
	await get_tree().process_frame
	net_moving_on = false


## Never a game save: the class goes to user://classes/ (ClassStore, rules).
## - "Saving out your level %d class..." goes on the message stack (0x1D211), the label "%s (%d)" (0xD6298: the class
##   name +0x17A, the play number) is compared with the class list ignoring case (0x7816C)
## - a match asks EXIST0 (0x2000A -> 0x1FE2F) in one frame over the last frame drawn, the game stopped while it asks;
##   NO aborts the save (0x3B458 -> 0x3B620: nothing written, no "saved" line, +0x20A / +0x29F untouched) and the level
##   change goes on (0x391D6 returns to 0x269B1); YES deletes the match and saves
## - written: +0x20A := [0x3F5898] (original mode only: the stale creation POINTS; the port keeps the sheet's
##   leftover), +0x29F := the play number (`class_level`), "Your level %d class has been saved.". The stack is not
##   drawn while the question is up in a single-player game (0x1FEAC: 0x1D3A8 only in network games) and survives the
##   level load, so both lines show on the next level: they wait in `class_save_messages` for the next level's message
##   line. Returns "saved" or "skipped".
signal class_autosaved(result: String)
var class_overwrite: CanvasLayer = null   # the EXIST0 question while auto_save_class waits (tests answer it)
var class_save_messages: Array = []        # the save's lines for the next level's message line


func auto_save_class(lv: Node, play_number: int) -> String:
	var p: Node = lv.get("player")
	var st: Dictionary = p.stats
	var rec := CharacterMaker.class_from_player(st, p.inventory, p.caster)
	var r := ClassStore.save(rec, play_number, false)
	class_save_messages.append(r["messages"][0])
	if r["result"] == "exists":
		var dlg := ConfirmDialogScript.new()
		dlg.image = "EXIST0"
		add_child(dlg)
		dlg.layer = 16
		class_overwrite = dlg
		var was_paused := get_tree().paused
		get_tree().paused = true
		# the sheet's close handed mouselook back (level_viewer._back_to_play) before this deferred save: free the
		# pointer while it asks (the game cursor stays set in a level), then give the mode back
		var mouse_was := MouseModeScript.get_mode()
		MouseModeScript.set_mode(Input.MOUSE_MODE_VISIBLE)
		dlg.ask()
		var yes: bool = await dlg.answered
		MouseModeScript.set_mode(mouse_was)
		get_tree().paused = was_paused
		class_overwrite = null
		dlg.queue_free()
		if not yes:
			class_autosaved.emit("skipped")
			return "skipped"
		r = ClassStore.save(rec, play_number, true)
	st["class_level"] = play_number                 # code (0x3B4B2)
	if Settings.original_level_points():
		st["build_points"] = int(rec["points"])     # code (0x3B4A1): the stale creation POINTS
	class_save_messages.append(r["messages"][1])
	class_autosaved.emit("saved")
	return "saved"


## Tests and developer shots run in app_tests.gd, a subclass of this script that a release export leaves out. These
## flags hand the run to it.
const TEST_APP := "res://scripts/app_tests.gd"
const TEST_FLAGS := ["--selftest", "--uitest", "--only=", "--net-peer=", "--bot-match=", "--test-settings", "--video=",
	"--menu-shot=", "--gallery=", "--gallery-clip=", "--perf-run="]


static func wants_test_app(args: Array) -> bool:
	for a: String in args:
		for f: String in TEST_FLAGS:
			if a == f or (f.ends_with("=") and a.begins_with(f)):
				return true
	return false


## The game's icon: the original's own, in gold, which the conversion made from the player's copy
## (tools/bsre/branding.py) for the window and its taskbar button. Without it the exe's built-in icon stays.
static func game_icon_path(build: String) -> String:
	return build.path_join("branding").path_join("icon.png")


func apply_game_icon() -> bool:
	var path := game_icon_path(Data.build_dir)
	if not FileAccess.file_exists(path):
		return false
	var img := Image.load_from_file(path)
	if img == null or img.is_empty():
		return false
	DisplayServer.set_icon(img)
	preload("res://scripts/mac_app.gd").apply_icon(path)   # macOS: the app's own icon, for starting the game
	preload("res://scripts/linux_app.gd").add_entry(path)   # Linux: the applications menu
	return true


func _ready() -> void:
	var args := preload("res://scripts/launch_args.gd").current()
	# a test flag is looked for in all of them: a release that has no tests says so and quits, never starts the game
	if wants_test_app(preload("res://scripts/launch_args.gd").unfiltered()) and not has_method("_test_main"):
		_hand_to_test_app()
		return
	SharpUi.install(get_tree())   # sharp bilinear for every 640 x 480 screen, tests included
	preload("res://scripts/display.gd").close_splash(get_tree().root)   # the boot splash window becomes the game window
	apply_game_icon()
	dev_key_enabled = dev_key_allowed(args, OS.is_debug_build())
	if dev_key_enabled:
		_add_dev_key()
	var fl := Node.new()
	fl.set_script(preload("res://scripts/frame_log.gd"))
	fl.name = "frame_log"
	fl.process_mode = Node.PROCESS_MODE_ALWAYS   # the Ctrl+F counter runs in menus too (the log itself skips a paused tree)
	add_child(fl)   # a FRAMES line in the log every 5 s while a level is loaded
	if has_method("_test_main"):
		await call("_test_main", args)
		return
	start(args)


## A test flag: this node gives its place to the test app (same name, same spot in the tree), which then starts
## the run. A release has no test app: it says so and quits with 2.
func _hand_to_test_app() -> void:
	if not ResourceLoader.exists(TEST_APP):
		print("tests are not part of this build")
		get_tree().quit(2)
		return
	_swap_in_test_app.call_deferred()


func _swap_in_test_app() -> void:
	var t: Node = (load(TEST_APP) as GDScript).new()
	var tree := get_tree()
	var parent := get_parent()
	var at := get_index()
	parent.remove_child(self)
	t.name = name
	parent.add_child(t)
	parent.move_child(t, at)
	tree.current_scene = t
	queue_free()


## A dedicated server (`--dedicated=`) or the game.
func start(args: Array) -> void:
	for a in args:
		if a.begins_with("--dedicated="):   # a dedicated server (with --headless; config: dedicated.gd)
			dev_mode = false
			dedicated = DedicatedScript.new()
			var code: int = dedicated.run(self, a.substr(12))
			if code != 0:
				_end_run(code)
			return
	first_run_modern()
	launch(args)


## A first start (no settings file yet) begins in ALL MODERN (modern lighting, textures and every modern switch);
## preferences such as anti-aliasing keep their own defaults. Returns the rows it changed.
static func first_run_modern() -> Array:
	if FileAccess.file_exists(Settings.path):
		return []
	var changed: Array = preload("res://scripts/options_list.gd").set_all("modern")
	if not FileAccess.file_exists(Settings.path):
		var c := ConfigFile.new()
		c.set_value("meta", "first_run", true)
		c.save(Settings.path)   # an existing file marks the first start as done
	return changed


## The end of a run that stops on its own (a dedicated server that could not start). The test app also clears its
## test files here.
func _end_run(code: int) -> void:
	get_tree().quit(code)


## The start-up order (code 0x31B50): STORY.SMK (its opening frames are the logo) on a plain launch, then the
## front end (SELECT SCENARIO). `--dev` opens the developer level list instead; `--level=` a level.
func launch(args: Array) -> void:
	preload("res://scripts/display.gd").apply_all(get_tree())   # window mode, MSAA, vsync, FPS cap
	if "--dev" in args and dev_key_enabled:   # a released game has no developer path
		dev_mode = true
	for a: String in args:
		if a.begins_with("--level=") and dev_key_enabled:
			dev_mode = true
			open_level(a.substr(8))
			return
	for a: String in args:
		if a.begins_with("--spectate=") and SpectateScript != null:   # developer: a bots-only match from the spectator camera
			dev_mode = true
			var sp: Dictionary = SpectateScript.parse_arg(a.substr(11))
			var why := spectate(str(sp["map"]), str(sp["mode"]), int(sp["bots"]))
			if why != "":
				print("SPECTATE: ", why)
				show_menu()
			return
	if dev_mode:
		show_menu()
		return
	# one line for the package checks: the data's status and the folder in use
	print("DATA: %s %s" % [Data.data_status(), Data.build_dir])
	if Data.data_status() != "ok":   # no usable data: SETUP's notice (run the installer) instead of the intro
		show_setup()
		return
	for a: String in args:
		if a.begins_with("--test-map=") or a == "--custom-maps":   # 11: TrenchBroom's launch profile, CUSTOM MAPS
			var why := test_map(a.substr(11)) if a.begins_with("--test-map=") else "-"
			if why != "":
				custom_maps_message = why if why != "-" else ""
				show_front_end("CUSTOM")
			return
	if intro_wanted(args):
		play_intro()   # code (0x328FB): the intro plays at launch
		return
	show_front_end()


## SETUP as the screen, at launch without usable data. Windows: setup_screen.gd, a notice to run the installer again
## (there the game never converts the data itself). Where there is no installer and the converter is bundled (macOS,
## Linux): guided_setup.gd, which sets the player's copy up. `status` overrides the data's (shots), `guided` the choice.
func show_setup(status := "", guided := guided_setup_here()) -> Node:
	dev_mode = false
	var s: CanvasLayer = (preload("res://scripts/guided_setup.gd") if guided else preload("res://scripts/setup_screen.gd")).new()
	s.quit_requested.connect(quit_game)
	if guided:
		s.restart_requested.connect(restart_game)
	_swap(s)
	s.open_setup(status)
	return s


static func guided_setup_here() -> bool:
	return OS.get_name() != "Windows" and preload("res://scripts/converter_runner.gd").bundled_python() != ""


var restart_stub := false        # tests: record a restart instead of restarting
var restart_requested := false


## A fresh start after SETUP: every screen's art and tables are read again from the new data.
func restart_game() -> void:
	restart_requested = true
	if restart_stub:
		return
	OS.set_restart_on_exit(true, OS.get_cmdline_args())
	quit_game("restart after setup")


## The start-up sequence: the intro (STORY.SMK, captions on by default, a click skips it), then the front end
## (SELECT SCENARIO). At launch, and after the end of a session (death, ENDFRAME, the scripted endings;
## call: "after death you should start with the intro video to menu sequence"). The original restarts the program
## there (rep.dat, SPIRE.BAT) and skips the intro on the restart (0x31B50's argument): the port plays it.
func play_intro(back_to := "") -> void:
	dev_mode = false
	if current:
		current.queue_free()   # the level under the death / ending screen goes
		current = null
	get_tree().paused = false
	var vp := VideoPlayer.new()
	vp.name = "intro"
	add_child(vp)
	if back_to != "":
		vp.skip_grace_ms = 400.0   # REPLAY INTRO: the second press of a double click doesn't skip it
	vp.finished.connect(func() -> void:
		vp.queue_free()
		show_front_end.call_deferred(back_to))   # back_to: the screen REPLAY INTRO was chosen on (the OPTIONS hub)
	vp.play.call_deferred("STORY")


## The intro (STORY) plays on a plain launch, not when a level, test or shot is asked for.
func intro_wanted(args: Array) -> bool:
	for a: String in args:
		if a.begins_with("--"):
			return false
	return true


## The developer level list (main_menu.gd): --dev, or the developer key (Ctrl+Shift+D) from anywhere. With `park` (the
## player's own ways in from play: the developer key, Esc or the list button in a developer level) a level in play is
## parked: kept as it is, hidden and stopped, so the list's Back to game goes back into it. Without it (screens and
## tests going back to the list) the level is left and freed, as before.
func show_menu(park := false) -> void:
	if spectating and not (park and current is LevelViewer):
		end_spectate()   # a spectated match left for good (a screen or test going back to the list)
		park = false
	if MainMenu == null:
		show_front_end()
		return
	var m: Node = MainMenu.new()
	m.app = self
	# Esc or the developer key in a spectated match parks it too; Back to game returns to it
	if park and current is LevelViewer and not current.is_queued_for_deletion() and (current.get("walking") or spectating):
		_park(current)
		current = null
	_swap(m)


var parked: Node = null            # the level left for the developer list
var _parked_layers: Array = []     # its canvas layers that were showing
var _parked_audio: Array = []      # its sound players that were playing
var _parked_mouse := Input.MOUSE_MODE_VISIBLE
var _parked_always: Array = []     # its nodes that run whatever the parent (the spectator, paused screens): stopped too


func _park(lv: Node) -> void:
	_drop_parked()
	parked = lv
	_parked_mouse = MouseModeScript.get_mode()
	lv.process_mode = Node.PROCESS_MODE_DISABLED
	_parked_always = []
	for c: Node in lv.find_children("*", "", true, false):
		if c.process_mode == Node.PROCESS_MODE_ALWAYS:
			c.process_mode = Node.PROCESS_MODE_DISABLED
			_parked_always.append(c)
	if lv is Node3D:
		(lv as Node3D).visible = false
	_parked_layers = []
	for c: Node in lv.find_children("*", "CanvasLayer", true, false):
		if (c as CanvasLayer).visible:
			(c as CanvasLayer).visible = false
			_parked_layers.append(c)
	_parked_audio = []
	for c: Node in lv.find_children("*", "", true, false):
		if (c is AudioStreamPlayer or c is AudioStreamPlayer3D or c is AudioStreamPlayer2D) and c.playing:
			c.stream_paused = true
			_parked_audio.append(c)


func _drop_parked() -> void:
	if parked != null and is_instance_valid(parked):
		if spectating:   # a parked spectated match ends with its level
			if Net.ended.is_connected(parked._on_net_ended):
				Net.ended.disconnect(parked._on_net_ended)
			spectating = false
			Net.leave()
			SpectateScript.restore()
		parked.queue_free()
	parked = null
	_parked_always = []
	_parked_layers = []
	_parked_audio = []


## The developer list's Back to game (and the developer key on the list): the parked level as it was left, else
## SELECT SCENARIO.
func back_to_game() -> void:
	if parked == null or not is_instance_valid(parked) or parked.is_queued_for_deletion():
		parked = null
		show_front_end()
		return
	var lv := parked
	parked = null
	drop_intro()
	if current:
		current.queue_free()
	current = lv
	lv.process_mode = Node.PROCESS_MODE_INHERIT
	for c: Node in _parked_always:
		if is_instance_valid(c):
			c.process_mode = Node.PROCESS_MODE_ALWAYS
	_parked_always = []
	if lv is Node3D:
		(lv as Node3D).visible = true
	for c: Node in _parked_layers:
		if is_instance_valid(c):
			(c as CanvasLayer).visible = true
	for c: Node in _parked_audio:
		if is_instance_valid(c):
			c.stream_paused = false
	_parked_layers = []
	_parked_audio = []
	MenuScreenScript.use_game_cursor(true)
	MouseModeScript.set_mode(_parked_mouse)
	dev_mode = bool(lv.get("dev"))
	if lv.has_method("start_music"):
		lv.start_music(false)


## SELECT SCENARIO (front_end.gd), or `start_at` (the OPTIONS hub after REPLAY INTRO). Re-entering skips the intro
## (code: 0x31B50's argument).
func show_front_end(start_at := "") -> void:
	dev_mode = false
	var f := FrontEnd.new()
	f.app = self
	if start_at != "":
		f.start_at = start_at
	_swap(f)


var quit_stub := false       # tests: record a quit instead of quitting
var quit_requested := false


## Exit -> ARE YOU SURE, DROP TO DOS (code 0x333BC).
func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_CLOSE_REQUEST:
		print("QUIT: the window was closed (its X, Alt+F4 or Windows)")


func quit_game(why := "") -> void:
	print("QUIT: ", why if why != "" else "quit_game")   # the log says what ended the game
	quit_requested = true
	if not quit_stub:
		get_tree().quit()


## A saved game (LoadGame 0x303FE): the slot is checked first (a bad one changes nothing: "missing" or "bad_format" is
## returned for the screen), then the session's flags are reset (0x43CFD), the level is opened for the save (the loader
## without the creature placement) and the state applied. From the options bar the bar is up again after the hard cut;
## from the front end play starts as after NEW GAME.
func load_game(slot: Variant, from_front_end := false) -> String:   # 0-9, or SaveGame.AUTO / QUICK
	var r: Dictionary = SaveGameScript.read(slot)
	if not r["ok"]:
		return str(r["message"])
	var data: Dictionary = r["data"]
	if current is LevelViewer and current.get("net_coop") != null and Net.active():
		return current.net_coop.host_load(data)   # the whole group goes to the save
	TalkFlags.session().reset()
	carry = {}
	var st: Variant = data["state"]["player"].get("stats")
	if st is Dictionary:
		Items.player_sex = str(st.get("sex", "M"))   # items made during the load are made for this player (0x52CB4)
	var v := LevelViewer.new()
	v.app = self
	v.level_name = str(data["level"])
	v.from_save = data
	v.from_bar = not from_front_end and Settings.original_load_bar()   # modern, every load to play
	v.dev = dev_mode
	_swap(v)
	return ""


## `cinematic`: the menu's first level load drops the player in with a fade. The intro under way, if any (play_intro).
func intro() -> Node:
	for c: Node in get_children():
		if c is VideoPlayer and str(c.name).begins_with("intro") and not c.is_queued_for_deletion():
			return c
	return null


## Another screen replaces an intro under way (the developer key, a test): it goes without finishing (no front end
## after it) and its pause goes with it.
func drop_intro() -> void:
	var vp := intro()
	if vp != null:
		vp.queue_free()
		get_tree().paused = false


func open_level(level_name: String, cinematic := false) -> void:
	var v := LevelViewer.new()
	v.app = self
	v.level_name = level_name
	v.cinematic = cinematic
	v.dev = dev_mode
	_swap(v)


## Returns "" or why it can't start (no such map, or its first check error).
var custom_maps_message := ""   # shown on CUSTOM MAPS when a --test-map couldn't start


func test_map(folder: String) -> String:
	var f := ModMapsScript.folder_for(folder)
	var r: Dictionary = MapCatalogueScript.find("mod:" + f) if f != "" else {}
	if r.is_empty():
		return "No custom map named %s." % folder
	var chk: Dictionary = ModMapsScript.check_row(r, "single")
	if not (chk["errors"] as Array).is_empty():
		return "%s: %s" % [MapCatalogueScript.label(r), chk["errors"][0]]
	carry = {}
	dev_mode = false
	var v := LevelViewer.new()
	v.app = self
	v.level_name = str(r["file"])
	v.level_dir = str(r["dir"])
	v.play_override = int(r.get("play", 1))
	v.dev = false
	v.map_test = true
	_swap(v)
	return ""


## Developer: spectate a bots-only match (spectate.gd). Returns "" or why it can't start.
var spectating := false


func spectate(map_id: String, mode := "", bots := -1) -> String:
	if SpectateScript == null:
		return "Not in this copy of the game."
	if bots < 0:
		bots = SpectateScript.DEFAULT_BOTS
	if spectating:
		end_spectate()
	carry = {}
	return SpectateScript.begin(self, map_id, mode, bots)


## The spectated match ends quietly (no MULT00): the session is left and the network settings come back.
func end_spectate() -> void:
	if not spectating:
		return
	spectating = false
	if current is LevelViewer and Net.ended.is_connected(current._on_net_ended):
		Net.ended.disconnect(current._on_net_ended)
	Net.leave()
	SpectateScript.restore()
	get_tree().paused = false


func open_textures() -> void:
	if TextureBrowser == null:
		return
	var t: Node = TextureBrowser.new()
	t.app = self
	_swap(t)


func open_models() -> void:
	if ModelViewer == null:
		return
	var m: Node = ModelViewer.new()
	m.app = self
	_swap(m)


## A level on its way out is solid until the end of the tick, and the new level's creatures look for their floor in that
## tick: one whose place is over the old level's floor landed on it and was left in mid-air. So the old one's
## bodies leave every collision layer at once.
static func _unsolid(old: Node) -> void:
	for b: Node in old.find_children("*", "CollisionObject3D", true, false):
		(b as CollisionObject3D).collision_layer = 0


func _swap(n: Node) -> void:
	drop_intro()
	if not is_dev_list(n):
		_drop_parked()   # anything but the developer list ends the parked level
	if current:
		_unsolid(current)
		current.queue_free()
	MouseModeScript.set_mode(Input.MOUSE_MODE_VISIBLE)
	# The game draws its own cursor through the front end and play, whatever screens open and close and however
	# mouselook comes and goes; only the developer tools use the system arrow
	MenuScreenScript.use_game_cursor(n is FrontEnd or n is LevelViewer)
	current = n
	add_child(n)
	if n is Control:   # the app is a plain Node, so a screen's full-rect anchors have nothing to fill
		_fit_screen(n)


## Size a full-screen UI screen to the window and keep it there (the menu's level list and the texture / model
## browsers' lists were 0 px tall).
func _fit_screen(c: Control) -> void:
	var vp := get_viewport()
	c.set_anchors_preset(Control.PRESET_TOP_LEFT)   # sized by hand here: full-rect anchors would warn and fight it
	var fit := func() -> void:
		if is_instance_valid(c):
			c.position = Vector2.ZERO
			c.size = vp.get_visible_rect().size
	fit.call()
	vp.size_changed.connect(fit)
	c.tree_exited.connect(func() -> void:
		if is_instance_valid(vp) and vp.size_changed.is_connected(fit):
			vp.size_changed.disconnect(fit))
