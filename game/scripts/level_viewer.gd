extends Node3D
## Fly through one exported level.
##
## Top-right toolbar (developer path, F10): level drop-down, Prev / Next level, Developer list.
## Walk mode (default): the game's controls, see player_input.gd. F toggles free-fly.
## Developer keys (debug builds only, `dev`): F10 help, status and toolbar
##       (hidden by default) · 1 wireframe · 2 back-face culling · 3 level lights · 4 markers · 5 textures N / P next /
##       previous spawn marker · PageUp / PageDown previous / next level · F free-fly Always: Ctrl+F6 atmosphere ·
##       Ctrl+F7 fog · Ctrl+F9 lighting · Print Screen screenshot · Esc Command line (after `--`): --level=L1
##       [--marker=N] [--yaw=DEG] [--pitch=DEG] [--fov=DEG] [--lift=M] [--at=X,Y,Z] [--walk] [--weapon=TYPE]
##       [--swing=DX,DY --swing-ms=T] (walk shots: ready a weapon; capture T ms into a swing) [--shot=path.png] (save
##       one screenshot after loading, then quit) [--wait-ms=T] (with --shot: let the level run T ms first, e.g.
##       machinery frames) [--lighting=original|modern] [--no-monsters] [--perf] (comparison shots; not saved; --perf
##       prints frame time) [--walk --talk] (with --shot: open a conversation with the nearest talker first) [--walk
##       --loot] (with --shot: kill the nearest creature 2.2 m ahead and drop a sword: world models) [--walk --plaque]
##       (with --shot: show a plaque's text and a message line) [--text-panel=original|modern] (the backdrop behind
##       text over the view, this run only) [--water-look=original|modern] (the water surface's look, this run only)
##       [--smooth=on|off] (TEXTURES SMOOTH / SHARP, this run only) [--resolution=low|high] (RESOLUTION 640x480 /
##       Native, this run only) [--walk --book] (with --shot: open the first book) [--walk --inventory
##       [--inv-doll=S,R,H,E,M] [--inv-wear=STEM,...] [--inv-hold=N,X,Y] [--inv-select=N [--inv-key=K]]] (with --shot:
##       the inventory; N = left item to label
##                                                            K = put it on F<K> first)
##       [--walk --keys-list]  (with --shot: click the compass for the hot-key list)
##       [--walk --spawn-shield=MS[L]]  (with --shot: the spawn shield with MS left; L = the match start's)
##       [--walk --teleport | --dispel]  (with --shot: Teleport's dialog / Dispel Magic's list with two effects)
##       [--walk --spellbook [--spell-row=N] [--spell-hover=NAME]]  (with --shot: the spellbook bar, row N
##                                       highlighted; NAME = a hotspot to rest on for its tooltip, plus a message)
##       [--walk --enter=ID [--turn=DEG]]  (with --shot: use interior door ID first, then turn DEG)
##       [--walk --ending=death|failure [--ending-ms=T]]  (with --shot: the ending screen, T ms into its video)

const FlyCamera := preload("res://scripts/fly_camera.gd")
const LevelCollision := preload("res://scripts/level_collision.gd")
const Player := preload("res://scripts/player.gd")
const PlayerInput := preload("res://scripts/player_input.gd")
const LevelMachinery := preload("res://scripts/level_machinery.gd")
const PvpExtras := preload("res://scripts/pvp_extras.gd")
const LevelLighting := preload("res://scripts/level_lighting.gd")
const CeilingCaps := preload("res://scripts/ceiling_caps.gd")
const WorldItems := preload("res://scripts/world_items.gd")
const Items := preload("res://scripts/items.gd")
const InventoryScreen := preload("res://scripts/inventory_screen.gd")
const SpellbookBar := preload("res://scripts/spellbook_bar.gd")
const SpellDialogs := preload("res://scripts/spell_dialogs.gd")
const DetectOverlay := preload("res://scripts/detect_overlay.gd")
const Summoning := preload("res://scripts/summoning.gd")
const Spells := preload("res://scripts/spells.gd")
const ConversationScreen := preload("res://scripts/conversation_screen.gd")
const ObjectTalker := preload("res://scripts/object_talker.gd")
const LevelText := preload("res://scripts/level_text.gd")
const RiddleScreen := preload("res://scripts/riddle_screen.gd")
const BookScreen := preload("res://scripts/book_screen.gd")
const LevelScripts := preload("res://scripts/level_scripts.gd")
const SigilsScript := preload("res://scripts/sigils.gd")
const LevelSkyScript := preload("res://scripts/level_sky.gd")
const EndingScreen := preload("res://scripts/ending_screen.gd")
const VideoPlayerScript := preload("res://scripts/video_player.gd")
const TalkFlagsScript := preload("res://scripts/talk_flags.gd")
const Settings := preload("res://scripts/settings.gd")
const MessageLine := preload("res://scripts/message_line.gd")
const TeamPicture := preload("res://scripts/team_picture.gd")
const Bindings := preload("res://scripts/bindings.gd")
const Monster := preload("res://scripts/monster.gd")
const NodeGraph := preload("res://scripts/node_graph.gd")
const Character := preload("res://scripts/character.gd")
const Inventory := preload("res://scripts/inventory.gd")
const Hud := preload("res://scripts/hud.gd")
const UiStack := preload("res://scripts/ui_stack.gd")
const EffectIcons := preload("res://scripts/effect_icons.gd")
const BloodEffect := preload("res://scripts/blood_effect.gd")
const StubPage := preload("res://scripts/stub_page.gd")
const AutomapScreen := preload("res://scripts/automap_screen.gd")
const CharacterSheet := preload("res://scripts/character_sheet.gd")
const Advancement := preload("res://scripts/advancement.gd")
const MouseMode := preload("res://scripts/mouse_mode.gd")
const Childguard := preload("res://scripts/childguard.gd")
const OptionsBar := preload("res://scripts/options_bar.gd")
const Thrown := preload("res://scripts/thrown.gd")
const ScreenSizeDialog := preload("res://scripts/screen_size_dialog.gd")
const SneakView := preload("res://scripts/sneak_view.gd")
const ControlsScreen := preload("res://scripts/controls_screen.gd")
const PC := preload("res://scripts/player_constants.gd")
const SpriteBillboardScript := preload("res://scripts/sprite_billboard.gd")
const InteriorsScript := preload("res://scripts/interiors.gd")
const CodedFlat := preload("res://scripts/coded_flat.gd")
const SpawnOverride := preload("res://scripts/spawn_override.gd")
const SaveGameScript := preload("res://scripts/save_game.gd")
const ChatRoom := preload("res://scripts/chat_room.gd")
const ChatBar := preload("res://scripts/chat_bar.gd")
const NetRules := preload("res://scripts/net_rules.gd")
const CreatureSpecials := preload("res://scripts/creature_specials.gd")
const Water := preload("res://scripts/water.gd")
const WaterView := preload("res://scripts/water_view.gd")
const VehiclesScript := preload("res://scripts/vehicles.gd")
const NetWorldScript := preload("res://scripts/net_world.gd")
const NetSharedScript := preload("res://scripts/net_shared.gd")
const NetFlowScript := preload("res://scripts/net_flow.gd")
const MapCatalogue := preload("res://scripts/map_catalogue.gd")
const ModsScript := preload("res://scripts/mods.gd")
const NetFlagsScript := preload("res://scripts/net_flags.gd")
const BotManagerScript := preload("res://scripts/bot_manager.gd")
const BotRosterScript := preload("res://scripts/bot_roster.gd")
const ModLevel := preload("res://scripts/mod_level.gd")
const NetSynchScript := preload("res://scripts/net_synch.gd")
const NetCoopScript := preload("res://scripts/net_coop.gd")
const PersonalSaveScript := preload("res://scripts/personal_save.gd")
## Creature types placed: all sixteen of the creature table (the campaign's spawns and overrides name every one of
## them).
const BUILT_CREATURES := [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15]

const MARKER_COLOURS := {
	"start": Color(1.0, 0.9, 0.2),
	"bstart": Color(0.3, 0.5, 1.0),
	"rstart": Color(1.0, 0.3, 0.3),
	"restart": Color(0.3, 1.0, 0.4),
	"view": Color(0.3, 1.0, 1.0),
}
const EYE_HEIGHT := 1.0  # default metres above a spawn marker (markers sit ~0.6 m above the floor)

var app: Node
var level_name := "L1"
## network games only (app.start_network_game): the map's folder (a mod map's own), the game's play number
## (D / C rows play as 4, 0x344D5), and the pre-game chat room over the loaded level.
var level_dir := ""
var play_override := 0
var net_game := false
var chat_room: Node = null
var chat_bar: CanvasLayer = null
var net_world: Node = null   # net_world.gd, the in-level sync (network games only)
var net_shared: Node = null  # net_shared.gd, the shared world (network games only)
var net_flow: Node = null    # net_flow.gd, score, death, the in-game room, the level end (network games only)
var net_synch: Node = null   # net_synch.gd, the SYNCHRONIZING picture while a request or a peer waits
var net_flags: Node = null   # net_flags.gd, capture the flag (network games on a map with the flag objects)
var net_coop: Node = null    # net_coop.gd, co-op on the modern rules (talk, saves, scaling, pause, endings)
var coop_party: Dictionary = {}   # the party's records for the save being written (save_state "coop")
var spawn_chance_used := -1       # the spawn chance this network level placed its creatures with (tests)


## A network level of a co-op game on the modern rules (CO-OP = MODERN, the host's): it keeps what single player has
## (the talkers, the coded flats, the spawns' codes) and the creature counts scale (net_coop.gd). the play view's auto
## help waits while the player isn't in play yet: a network room (pre-game, death, level end), a menu or front-end
## screen (UiStack), a pausing screen (inventory, sheet, spellbook, controls ...) or the options bar is up. It shows
## once they are all gone. (The original has no help topic for the chat room.)
func in_play_blocked() -> bool:
	if not is_inside_tree() or is_queued_for_deletion():
		return true
	if app != null and app.get("current") != self:
		return true
	if chat_room != null and is_instance_valid(chat_room) and chat_room.is_open():
		return true
	if net_flow != null and is_instance_valid(net_flow) and int(net_flow.get("room_reason")) != 0:
		return true
	if options_bar != null and is_instance_valid(options_bar) and bool(options_bar.get("is_open")):
		return true
	return UiStack.any_up() or get_tree().paused

## PVP ITEMS (pvp_extras.gd): this network game adds the port's extra items, chests and gems to the map.
func pvp_extras_on() -> bool:
	var net: Node = get_node_or_null("/root/Net")
	return net_game and net != null and PvpExtras.on(net.settings)


func coop_story() -> bool:
	if has_meta("coop_story_test"):
		return true   # tests: the co-op start's rules on a level opened alone
	var net: Node = get_node_or_null("/root/Net")
	return net_game and net != null and NetCoopScript.story(net.settings)
var bot_manager: Node = null # 8-bots: bot_manager.gd, the host's bots (deathmatch and team games on the host)
var _room_lines: Array = []  # the class save's lines for the level-end room
var meta: Dictionary = {}
var level_root: Node3D
var cam: Camera3D
var hud: Label
var toolbar: Control
var help: Label
var env: Environment
var sun: DirectionalLight3D
var lights_root := Node3D.new()
var markers_root := Node3D.new()
var markers: Array[Dictionary] = []  # {kind, pos}
var marker_idx := 0
var eye_lift := EYE_HEIGHT
var materials: Array[BaseMaterial3D] = []
var opt_wire := false
var opt_cull := true
var opt_lights := false
var opt_markers := false   # off by default (key 4)
var opt_overlay := false   # the help, status lines and toolbar hidden by default (F10)
var opt_textures := true
var walking := false
var player: CharacterBody3D
var player_input: Node
var collision: Dictionary = {}
var lighting: Node = null    # level_lighting.gd: the original's shading, haze and flickering lights
var machinery: Node = null
var world_items: Node = null
var conversation: CanvasLayer = null       # conversation_screen.gd (pauses the game)
var level_text: Node = null                # level_text.gd: plaques and riddles
var level_scripts: Node = null             # level_scripts.gd: the level's own rules
var sigils: Node = null                    # sigils.gd: sigil barriers
var level_sky: Node = null                 # level_sky.gd: the original's sky plane
var ceiling_caps: Node = null              # ceiling_caps.gd: design call, flat caps over open rooms (modern lighting)
var interiors: Node = null                 # interiors.gd: interior buildings loaded into the level (STRU 100 / 101)
var water_view: Node3D = null              # water_view.gd: the water surface and the underwater view
var vehicles: Node = null                  # vehicles.gd: boats and the balloon
var spellbook_bar: CanvasLayer = null      # spellbook_bar.gd (F12 / B)
var dev := false
var map_test := false   # a custom map opened by CUSTOM MAPS / --test-map: F flips free-fly (map making)
## A load (LoadGame 0x303FE): the saved game (save_game.gd read) this level is opened for.
var from_save: Dictionary = {}
var from_bar := false
var from_save_skipped_rolls := false
var stub_page: CanvasLayer = null
var automap_screen: CanvasLayer = null
var character_sheet: Node = null          # character_sheet.gd, made on first use
var options_bar: CanvasLayer = null        # options_bar.gd (Esc, the Command Bar's options button)
var screen_size_dialog: CanvasLayer = null # screen_size_dialog.gd (SCREEN00)
var controls_screen: CanvasLayer = null    # controls_screen.gd (CONTROLS)
var view_size := 7                         # SCREEN SIZE 1-7
var view_resolution := "high"
var view_fov := 0                          # FIELD OF VIEW (Settings.fov) last applied
var _view_frame: CanvasLayer = null        # the border around a smaller view
var shots_taken := 0
var shot_dir := ""
var inventory_screen: CanvasLayer = null   # the original inventory screen (pauses the game)   # world_items.gd: items lying around, containers, sacks   # level_machinery.gd: panels, doors, triggers (level-owned)
var messages: CanvasLayer = null    # the message line (top of the view)
var hud_layer: CanvasLayer = null   # the original HUD, while walking
var sneak_view: CanvasLayer = null  # sneak_view.gd: the port's sneak vignette
var team_picture: CanvasLayer = null   # team_picture.gd: the play keys' hidden team picture (0x40F3D)
var effect_icons: CanvasLayer = null   # effect_icons.gd: the active-effect icons at the top left (0x28F11)
var players: Array = []          # level-owned list the monsters target (co-op: every player)
var monsters_root := Node3D.new()
var node_graph: RefCounted = null
var level_rng := RandomNumberGenerator.new()
static var loot_seed := -1   # tests: >= 0 seeds the level's rolls (the spawn tables, creatures' loot, "stuff" containers)
var _preloaded := {}   # creature index -> sprite frames loaded at level start
var saved_textures := {}  # material -> its texture, so textures can be switched off and back on


## Two bookcase models put their shelf-of-books pictures on upside down (the texture's v runs up the face; the same
## pictures on play 2's library shelves and play 6's other cases run down): play 1's SORBOOKS (every copy) and play 6's
## case 51. Modern: per object, those faces' v is mirrored within the surface (the level data is untouched). Level ->
## {node name or "_MODEL" suffix: [the pictures]}.
const FLIP_PICTURES := {"L1": {"_SORBOOKS": ["BOOK01", "BOOK02", "BOOK03"]}, "L6": {"obj51_L6BOO1": ["BOOK03"]}}


static func flip_pictures(root: Node, level: String, mats: Dictionary) -> int:
	if Settings.original_bookcase_flip() or not FLIP_PICTURES.has(level) or root == null:
		return 0
	var flipped := 0
	for mi: MeshInstance3D in root.find_children("obj*", "MeshInstance3D", true, false):
		var bsis: Array = []
		for k: String in FLIP_PICTURES[level]:
			if (k.begins_with("_") and String(mi.name).ends_with(k)) or String(mi.name) == k:
				bsis = FLIP_PICTURES[level][k]
		if bsis.is_empty() or not (mi.mesh is ArrayMesh):
			continue
		var src := mi.mesh as ArrayMesh
		var out := ArrayMesh.new()
		for k in src.get_surface_count():
			var arrays := src.surface_get_arrays(k)
			var mat := src.surface_get_material(k)
			var info: Variant = mats.get(String(mat.resource_name)) if mat != null else null
			if info is Dictionary and str(info.get("bsi", "")).to_upper() in bsis and arrays[Mesh.ARRAY_TEX_UV] != null:
				var uv: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV]
				var lo := INF
				var hi := -INF
				for t: Vector2 in uv:
					lo = minf(lo, t.y)
					hi = maxf(hi, t.y)
				for i in uv.size():
					uv[i].y = lo + hi - uv[i].y
				arrays[Mesh.ARRAY_TEX_UV] = uv
				flipped += 1
			out.add_surface_from_arrays(src.surface_get_primitive_type(k), arrays)
			out.surface_set_material(k, mat)
			out.surface_set_name(k, src.surface_get_name(k))
		mi.mesh = out
	return flipped


func _ready() -> void:
	add_to_group("summoner")   # Monster Summoning asks the level for its creature (spell_projectile.gd)
	RenderingServer.set_debug_generate_wireframes(true)
	_build_toolbar()
	_build_environment()
	var dir := level_dir if level_dir != "" else Data.levels_dir()
	var path := dir.path_join(level_name + ".glb")
	if level_dir != "" and DirAccess.dir_exists_absolute(level_dir.path_join("textures")):
		ModsScript.use_map_textures(level_dir.path_join("textures"))   # map download: a downloaded map's own textures
	else:
		ModsScript.clear_map_textures()
	level_root = Data.load_glb(path)
	if level_root == null:
		_fail("Could not load " + path)
		return
	add_child(level_root)
	# The .glb carries KHR lights with guessed units; use our own from the sidecar JSON instead.
	for l in level_root.find_children("*", "Light3D", true, false):
		l.queue_free()
	var m: Variant = Data.read_json(dir.path_join(level_name + ".json"))
	if m is Dictionary:
		meta = m
	ModLevel.prepare(level_root, meta)   # 11: a modkit map's models and textures, mods' texture PNGs (mod_level.gd)
	flip_pictures(level_root, level_name, meta.get("materials", {}))   # two bookcase pictures
	# The STRU 122 rule of this load (0x246EC); modern co-op loads the single-player layout (the network-only
	# records carry the goal items the original's co-op hands out instead of its conversations)
	LevelCollision.network = net_game and not coop_story()
	preload("res://scripts/world_items.gd").add_missing(level_name, meta.get("objects", []))
	collision = LevelCollision.build(level_root, meta.get("objects", []))
	# the interiors this level names join the same world (code 0x234A8); their objects, flats and lights are
	# appended to meta, so every system below sees them
	interiors = InteriorsScript.new()
	interiors.name = "interiors"
	add_child(interiors)
	interiors.setup(level_root, level_name, meta, collision)
	interiors.load_files(meta.get("interiors", []), dir if int(meta.get("modkit", 0)) > 0 else "")   # R11-28: a mod's own
	_setup_water()
	meta["flats"] = pair_flats(meta.get("flats", []), play_number(), _own_sex())
	Childguard.apply_swaps(meta.get("flats", []), play_number())   # code (0x255C9-0x25681): at level load
	_collect_materials()
	_net_row_lighting()   # the chosen LEVELS.TXT row's fog, haze and ambient (Cf1 has two rows)
	lighting = LevelLighting.new()
	lighting.name = "lighting"
	add_child(lighting)
	lighting.setup(level_root, meta)
	interiors.lighting = lighting
	lighting.env = env
	lighting.set_atmosphere(Settings.atmosphere())
	lighting.set_original_fog(Settings.original_fog())
	ceiling_caps = CeilingCaps.new()
	ceiling_caps.name = "ceiling_caps"
	add_child(ceiling_caps)
	ceiling_caps.setup(level_name, lighting.haze_colour())
	set_lighting_mode(Settings.lighting_mode())
	env.background_color = lighting.haze_colour()   # code: beyond the far distance only the haze shows
	level_sky = LevelSkyScript.new()
	level_sky.name = "sky"
	level_sky.lighting = lighting
	add_child(level_sky)
	level_sky.setup(env, meta.get("sky"), int(meta.get("lighting", {}).get("far", 1336)), lighting.haze_colour())
	if app and app.get("carry") is Dictionary and app.carry.get("stats") is Dictionary:
		Items.player_sex = str(app.carry["stats"].get("sex", "M"))   # the level's items are made for this player (0x52CB4)
	world_items = WorldItems.new()
	world_items.name = "world_items"
	world_items.lighting = lighting   # the item models are lit like the level's own objects
	add_child(world_items)
	machinery = LevelMachinery.new()
	machinery.name = "machinery"
	add_child(machinery)
	machinery.modkit = int(meta.get("modkit", 0)) > 0
	machinery.level_name = level_name
	machinery.lighting = lighting   # the item panels' stage textures are made like the level's
	machinery.setup(level_root, meta.get("objects", []), meta.get("flats", []), collision["bodies"])
	machinery.load_quiet_ms = machinery.LOAD_QUIET_MS
	if pvp_extras_on():
		PvpExtras.add_gems(self)   # PVP ITEMS: the added spell-point gems (every machine, the same ids)
	machinery.players = players
	machinery.platform_reset = lifts_reset(net_game, machinery.modkit, level_mode(level_name))
	# a raised platform resets only once nobody is on or by it: the session's figures and bot bodies too
	machinery.others = func() -> Array:
		if net_world == null:
			return []
		var out: Array = []
		for k: int in net_world.figures:   # the people's figures (a bot's figure isn't where its body is: the body counts)
			var f: Node = net_world.figures[k]
			if is_instance_valid(f) and not f.is_queued_for_deletion() and not bool(net_world.net.players.get(k, {}).get("bot", false)):
				out.append(f)
		var bm: Node = get("bot_manager")
		if bm != null:
			out.append_array(bm.bodies())
		return out
	machinery.teleport.connect(func(by: Node, to: Vector3) -> void:
		if by and (by == player or by.get("bot") == true) and net_shared != null and net_shared.teleport_blocked(to):
			by.message.emit(NetRules.text("teleport_blocked", "The teleporter is blocked on the other side!"))   # 0x4B040 (8-bots: a bot too)
			return
		if by and by.is_in_group("net_remote") and net_world != null and net_world.get("checks") != null \
				and Thrown.throws(by.global_position, to, machinery.teleport_ms):
			net_world.checks.thrown(int(by.slot), machinery.teleport_ms)   # HOST CHECKS let the flight be
		if by and by == player and player.has_method("throw_to") and Thrown.throws(by.global_position, to, machinery.teleport_ms):
			player.throw_to(to, machinery.teleport_ms)   # a catapult throws, it doesn't teleport
		elif by and by.has_method("spawn_at"):
			BloodEffect.teleport_fx(by, to)
			by.spawn_at(to)
			if by == player or by.get("bot") == true:
				face(by, machinery.teleport_yaw))   # a modkit destination's facing; none: the heading stays
	vehicles = VehiclesScript.new()
	vehicles.name = "vehicles"
	add_child(vehicles)
	vehicles.setup(collision["bodies"], meta.get("objects", []))
	_build_lights()
	_build_markers()
	add_child(monsters_root)
	conversation = ConversationScreen.new()
	conversation.name = "conversation"
	add_child(conversation)
	conversation.load_data()
	# The typo table (TALK DATA) knows the flags this level's books and script objects set
	for o: Dictionary in meta.get("objects", []):
		if o.get("script_flag") != null:
			conversation.engine.book_flags.append(str(o["script_flag"]))
	conversation.world_items = world_items
	conversation.machinery = machinery
	conversation.monsters_root = monsters_root
	conversation.spawner = spawn_creature
	conversation.nodes = func() -> RefCounted: return node_graph
	conversation.retarget = _queue_retarget
	conversation.end_frame.connect(func(rec: int) -> void: show_ending("endframe", rec))
	_spawn_monsters()
	for t: Node in ObjectTalker.attach_all(level_root, meta.get("objects", []), collision["bodies"], conversation):
		if net_game and not coop_story():
			t.remove_from_level()   # code (0x246C2): a talking object isn't in a network level (modern co-op keeps it)
	level_text = LevelText.new()
	level_text.name = "level_text"
	add_child(level_text)
	var rsc: Variant = Data.read_json(Data.build_dir.path_join("text/rsc.json"))
	if int(meta.get("modkit", 0)) > 0 and meta.get("texts") is Dictionary:
		rsc = (rsc as Dictionary).duplicate() if rsc is Dictionary else {}
		rsc.merge(meta["texts"], true)   # R11-30: a modkit map's own plaques and riddles (ids from 900001)
	var name_table: Variant = Data.read_json(Data.build_dir.path_join("text/names.json"))
	level_text.setup(meta.get("objects", []), collision["bodies"], rsc if rsc is Dictionary else {},
		name_table if name_table is Dictionary else {}, null)
	sigils = SigilsScript.new()
	sigils.name = "sigils"
	add_child(sigils)
	sigils.setup(level_root, meta.get("objects", []))
	level_scripts = LevelScripts.new()
	level_scripts.name = "level_scripts"
	add_child(level_scripts)
	level_scripts.setup(meta.get("objects", []), machinery, play_number(), TalkFlagsScript.session())
	level_scripts.rope_creature = rope_creature
	conversation.closed.connect(level_scripts.on_conversation_closed)
	level_scripts.ally_calls.connect(_ally_calls)
	preload("res://scripts/monster_caster.gd").level_number = play_number()   # code: 0xDA43A for monsters' spells
	level_scripts.advance_requested.connect(advance_level)
	level_scripts.ending_requested.connect(func(kind: String, rec: int) -> void: show_ending(kind, rec))
	var riddles := RiddleScreen.new()
	riddles.name = "riddle"
	add_child(riddles)
	riddles.level_text = level_text
	riddles.machinery = machinery
	level_text.riddle_screen = riddles
	world_items.setup(level_root, meta.get("objects", []), collision["bodies"], node_graph,
		play_number())
	var loot_rng := RandomNumberGenerator.new()
	loot_rng.randomize()
	if loot_seed >= 0:
		loot_rng.seed = loot_seed
	from_save_skipped_rolls = not from_save.is_empty()
	for mon: Node in monsters_root.get_children():
		mon.world_items = world_items
		for code: Dictionary in mon.spawn.get("loot", []):
			mon.carried.append(world_items.item_from(code, play_number()))
		mon.add_random_loot(play_number(), loot_rng)   # code (0x466FE): row 8 + creature type, at placement
	if from_save.is_empty():
		roll_stuff(loot_rng)
		var net_node: Node = get_node_or_null("/root/Net")
		if net_game and net_node != null and PvpExtras.chests_on(net_node.settings):
			PvpExtras.roll_map_chests(self, loot_rng)   # the map's own random chests (Blood Pit's)
		if pvp_extras_on():
			PvpExtras.add_items(self, loot_rng)   # PVP ITEMS: a client's are replaced by the host's item table
	interiors.monsters_root = monsters_root
	interiors.world_items = world_items
	interiors.machinery = machinery
	interiors.zone_changed.connect(func(z: String) -> void:
		env.background_color = lighting.haze_colour()
		if level_sky:
			level_sky.set_zone(z)   # code: no sky inside an interior
		if ceiling_caps:
			ceiling_caps.set_zone(z))
	# The final rule's named talker flats; code (0x25456): none in a network level
	interiors.coded = CodedFlat.build_all(level_root, meta.get("flats", [])) if not net_game or coop_story() else []
	var zone_roots := {}
	for zn: String in interiors.zones:
		zone_roots[zn] = interiors.zones[zn]["root"]
	for t: Node in ObjectTalker.attach_flats(level_root, meta.get("flats", []), lighting.flats, zone_roots, func() -> String: return interiors.zone):
		if str(t.get("zone")) == "":
			interiors.main_nodes.append(t.body)   # the level's own: not selectable from inside an interior
		if net_game and not coop_story():
			t.remove_from_level()   # code (0x25456): a talking flat isn't in a network level (modern co-op keeps it)
	_attach_flat_movers()
	interiors.finish(play_number())
	water_view = WaterView.new()
	add_child(water_view)
	water_view.setup(self)
	interiors.zone_changed.connect(func(_z: String) -> void: water_view.refresh(true))   # the zone's view and water
	add_child(lights_root)
	add_child(markers_root)
	lights_root.visible = opt_lights

	cam = FlyCamera.new()
	add_child(cam)
	cam.current = true
	_build_hud()
	start_music(true)   # code (0x2671E): the level's CD track at the end of level setup
	if not from_save.is_empty():
		_start_from_save()
		if net_game:
			_open_net_room()   # a co-op load opens the room over the saved world, as the next level does
		return
	_apply_cmdline()
	if net_game:
		_open_net_room()


func _start_from_save() -> void:
	set_walk(true)
	apply_save(from_save)
	player.cam.current = true
	player_input.set_captured(true)
	if from_bar:
		open_options()
		for i in 2:
			await get_tree().process_frame
		if is_instance_valid(options_bar) and options_bar.is_open:
			options_bar.last_thumbnail = SaveGameScript.capture(get_viewport())


## The level's CD track (code): play number n plays track n + 1 (the CD's tracks 2-8). Any other level outside the
## campaign plays none.
func music_track() -> int:
	var c: Variant = Data.read_json(Data.build_dir.path_join("levels/campaign.json"))
	if play_override <= 0 and (not (c is Dictionary) or not c.get("play", {}).has(level_name.to_upper())):
		return 0
	if play_number() == 8 and not Settings.original_last_music():
		return 8
	return play_number() + 1


## Plays this level's music: its own track, or in a deathmatch, team or flag game a random mix of them all
## (`fresh`: a new match starts another track, else a mix already playing goes on).
func start_music(fresh: bool) -> void:
	var net: Node = get_node_or_null("/root/Net")
	var type: int = int(net.settings.get("type", NetRules.Type.COOP)) if net_game and net != null else NetRules.Type.SINGLE
	if type in [NetRules.Type.DEATHMATCH, NetRules.Type.TEAM] and not Settings.original_arena_music():
		if fresh or not Sound.shuffling:
			Sound.play_shuffle()
		return
	Sound.play_music(music_track())


func _exit_tree() -> void:
	if net_game:   # END GAME, a load, the developer key: leaving a network level leaves the game
		var net: Node = get_node_or_null("/root/Net")
		# Not when the game moves on to its next level (LevelAdvance, the session goes on) nor a detached level (its
		# tally waited for the server's next match, now joined)
		if net != null and net.active() and not net_detached and not (app != null and bool(app.get("net_moving_on"))):
			net.close()
	if Water.owner_id == get_instance_id():   # a level replaced by the next one leaves the new one's water alone
		Water.level = Water.NONE   # menus start dry (code: 0x22F92 at every load)
		Water.main_level = Water.NONE
		Water.play = 0
		Water.owner_id = 0
	Sound.reset()   # the level's sounds end with it
	if Sound.listener and is_ancestor_of(Sound.listener):
		Sound.listener = null


func _build_toolbar() -> void:
	var layer := CanvasLayer.new()
	layer.layer = 2
	add_child(layer)
	var bar := HBoxContainer.new()
	bar.set_anchors_preset(Control.PRESET_TOP_RIGHT)
	bar.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	bar.position = Vector2(-12, 8)
	bar.add_theme_constant_override("separation", 6)
	layer.add_child(bar)
	toolbar = bar
	var index := Data.level_index()
	var picker := OptionButton.new()
	picker.focus_mode = Control.FOCUS_NONE  # keep keys (Space, WASD) for the camera
	picker.custom_minimum_size = Vector2(330, 0)
	for i in index.size():
		var e: Dictionary = index[i]
		picker.add_item(Data.level_label(e))
		if e["name"] == level_name:
			picker.select(i)
	picker.item_selected.connect(func(i: int) -> void: app.open_level(index[i]["name"]))
	bar.add_child(picker)
	for spec: Array in [["< Prev", -1], ["Next >", 1]]:
		var b := Button.new()
		b.text = spec[0]
		b.focus_mode = Control.FOCUS_NONE
		var step: int = spec[1]
		b.pressed.connect(func() -> void: _step_level(step))
		bar.add_child(b)
	var menu := Button.new()
	menu.text = "Developer list (Esc)"
	menu.focus_mode = Control.FOCUS_NONE
	menu.pressed.connect(func() -> void: app.show_menu(true))
	bar.add_child(menu)


func _step_level(step: int) -> void:
	var index := Data.level_index()
	if index.is_empty() or app == null:
		return
	var at := 0
	for i in index.size():
		if index[i]["name"] == level_name:
			at = i
	app.open_level(index[posmod(at + step, index.size())]["name"])


func _build_environment() -> void:
	env = Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.04, 0.04, 0.07)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color.WHITE
	env.ambient_light_energy = 0.35
	var we := WorldEnvironment.new()
	we.environment = env
	add_child(we)
	preload("res://scripts/display.gd").apply_level(env)   # brightness, smooth textures
	sun = DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-55.0, 35.0, 0.0)
	sun.light_energy = 0.9
	add_child(sun)


func _collect_materials() -> void:
	var seen := {}
	for mi: MeshInstance3D in level_root.find_children("*", "MeshInstance3D", true, false):
		if mi.mesh == null:
			continue
		for s in mi.mesh.get_surface_count():
			var mat := mi.mesh.surface_get_material(s) as BaseMaterial3D
			if mat and not seen.has(mat):
				seen[mat] = true
				materials.append(mat)
				saved_textures[mat] = mat.albedo_texture


## Show the game's textures (true) or the flat placeholder colours (false).
func set_textures(on: bool) -> void:
	opt_textures = on
	for mat in materials:
		mat.albedo_texture = saved_textures.get(mat) if on else null
	if lighting:
		lighting.set_textured(on)


func _build_lights() -> void:
	# GUESS at units: RADI is in level units like positions, BRIT seen 0..~60.
	for li: Dictionary in meta.get("lights", []):
		var o := OmniLight3D.new()
		var p: Array = li["pos"]
		o.position = Vector3(p[0], p[1], p[2])
		o.omni_range = maxf(float(li["radius"]) / 100.0, 0.5)
		o.light_energy = clampf(float(li["brightness"]) / 30.0, 0.1, 3.0)
		o.light_color = Color(1.0, 0.9, 0.75)
		lights_root.add_child(o)


## The player's start (code: STRU 101 = 0 or 666 sets 0x3C338C as each file loads, so the last one wins, an
## interior's included; 0x2365C puts the player there, inside that interior when the flat came with one):
## {pos: Vector3, zone: String}, or {} when no flat marks it.
static func level_start_of(flats: Array) -> Dictionary:
	var out := {}
	for f: Dictionary in flats:
		if f.get("level_start") and f.get("pos") is Array:
			var p: Array = f["pos"]
			out = {"pos": Vector3(p[0], p[1], p[2]), "zone": str(f.get("zone", ""))}
	return out


## Start markers the original's maps put in the wrong place (a match on Dm3 began on top of the map). Dm3's red start
## at (9.52, -1.96) is 64 units higher than every other start on that floor, which is on the roof over it (found by a
## scan of every multiplayer level: the only one). Original start spots keep it.
const MARKER_FIXES := {"L11": [["rstart", Vector3(9.52, 5.22, -1.96), Vector3(0, -0.64, 0)]]}


static func marker_fix(level: String, kind: String, at: Vector3) -> Vector3:
	for e: Array in MARKER_FIXES.get(level.to_upper(), []):
		if str(e[0]) == kind and at.distance_to(e[1]) < 0.05 and not Settings.original_start_spots():
			return at + (e[2] as Vector3)
	return at


func _build_markers() -> void:
	var sphere := SphereMesh.new()
	sphere.radius = 0.15
	sphere.height = 0.3
	var level_start: Dictionary = level_start_of(meta.get("flats", []))
	for f: Dictionary in meta.get("flats", []):
		if f.has("zone"):
			continue   # an interior's markers are door destinations
		var kind := str(f.get("file", "")).to_lower()
		if not MARKER_COLOURS.has(kind) or f.get("pos") == null:
			continue
		var p: Array = f["pos"]
		var mk := {"kind": kind, "pos": marker_fix(str(level_name), kind, Vector3(p[0], p[1], p[2]))}
		if f.get("yaw") != null:
			mk["yaw"] = float(f["yaw"])   # a modkit map's facing (the editor's arrow); the original markers carry none
		markers.append(mk)
	for v: Dictionary in meta.get("views", []):
		var p: Array = v["pos"]
		markers.append({"kind": "view", "pos": Vector3(p[0], p[1], p[2])})
	# single-player start first, then team starts, respawns, views
	var rank := {"start": 0, "bstart": 1, "rstart": 2, "restart": 3, "view": 4}
	markers.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return rank[a["kind"]] < rank[b["kind"]])
	if not level_start.is_empty():
		markers.push_front({"kind": "start", "pos": level_start["pos"], "zone": level_start["zone"]})
	for mk in markers:
		var mi := MeshInstance3D.new()
		mi.mesh = sphere
		var mat := StandardMaterial3D.new()
		mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		mat.albedo_color = MARKER_COLOURS[mk["kind"]]
		mi.material_override = mat
		mi.position = mk["pos"]
		markers_root.add_child(mi)


func _build_hud() -> void:
	var layer := CanvasLayer.new()
	add_child(layer)
	hud = Label.new()
	hud.position = Vector2(12, 8)
	hud.add_theme_color_override("font_shadow_color", Color.BLACK)
	hud.add_theme_constant_override("shadow_offset_x", 1)
	hud.add_theme_constant_override("shadow_offset_y", 1)
	hud.mouse_filter = Control.MOUSE_FILTER_IGNORE
	layer.add_child(hud)
	help = Label.new()
	help.text = ("Walk: arrows/WASD move, Del/End turn, Ins/Home look, Alt/Space jump, left click use, right mouse swing (hold and drag), R switch weapon, L lantern, V full screen view\n"
		+ "Fly: WASD, Space/E up, Q/Ctrl down, Shift fast, right mouse look · F walk/fly  1 wireframe  2 culling  3 lights  4 markers  5 textures  N/P spawn  PgUp/PgDn level  PrtSc screenshot  Esc menu  F10 hide this")
	help.set_anchors_preset(Control.PRESET_TOP_LEFT)
	help.position = Vector2(12, 96)   # under the status lines, clear of the HUD panel at the bottom
	help.add_theme_color_override("font_shadow_color", Color.BLACK)
	help.mouse_filter = Control.MOUSE_FILTER_IGNORE
	layer.add_child(help)
	markers_root.visible = opt_markers
	_show_overlay()


## Put the camera at an exact point (Godot metres); used by --at for comparison shots.
func place_camera(pos: Vector3) -> void:
	cam.position = pos


## Walk (true) with the game's body and controls, or fly freely (false). Design calls: a level opened from the menu
## fades in from black (not in the original; skipped in the original fog/look mode); walking starts with mouselook on.
## The player starts on the start floor, as in the original.
const INTRO_FADE_S := 1.5
var cinematic := false
var intro_fade: ColorRect = null


func _start_intro() -> void:
	if not cinematic or player == null or Settings.original_fog():
		return
	var layer := CanvasLayer.new()
	layer.layer = 7
	add_child(layer)
	intro_fade = ColorRect.new()
	intro_fade.color = Color(0, 0, 0, 1)
	intro_fade.mouse_filter = Control.MOUSE_FILTER_IGNORE
	intro_fade.set_anchors_preset(Control.PRESET_FULL_RECT)
	layer.add_child(intro_fade)
	# Wait for the level to be drawing, or a slow load's long first frame swallows the fade
	for i in 3:
		await get_tree().process_frame
	if not is_instance_valid(intro_fade):
		return
	var tw := create_tween()
	tw.tween_property(intro_fade, "color:a", 0.0, INTRO_FADE_S).set_ease(Tween.EASE_IN_OUT)


## On a level's first frame its collision isn't in the physics space yet, so the spawn's floor ray misses and the
## player would drop from the marker. Place them again once physics has stepped.
func _land_when_physics_ready() -> void:
	var at := player.global_position
	await get_tree().physics_frame
	if walking and is_instance_valid(player) and player.global_position.distance_to(at) < 1.0:
		player.spawn_at(at)
		# A developer start with no heading of its own (none carried from a level, none on the marker) faces the most
		# open way. Play keeps the original's (an advance carries the last level's heading); the test app keeps the
		# default
		var no_marker_yaw: bool = marker_yaw_at(markers[marker_idx]["pos"] if not markers.is_empty() else at) == null
		if dev and carried_from_level.is_empty() and no_marker_yaw \
				and not net_game and app != null and not app.has_method("_test_main"):
			face(player, open_yaw_at(player.global_position))


## MOUSE CARRY = Original (code 0x3F3FA, 0x4206E): the mouse travel counted since the sheet, applied as one mouse
## look (the port's in-play mapping, PlayerInput.BASE_SENSITIVITY x the controls' sensitivity and reverse) with the
## code's pitch clamp of 256 / 2048 of a turn (45 degrees). Returns (yaw, pitch).
static func carried_turn(yaw: float, pitch: float, mickeys: Vector2, ctl: Dictionary) -> Vector2:
	var k: float = PlayerInput.BASE_SENSITIVITY
	var y := yaw - mickeys.x * k * float(ctl.get("sens_x", 1.0))
	var p := pitch - mickeys.y * k * float(ctl.get("sens_y", 1.0)) * (-1.0 if ctl.get("mouse_reverse", false) else 1.0)
	return Vector2(y, clampf(p, -PI / 4.0, PI / 4.0))


## [yaw, pitch] brought from the previous level by the advance (app.carry), applied once the player exists.
var carried_view: Array = []
var carried_from_level: Array = []   # what was applied (the command-line view leaves it alone)


func set_walk(on: bool) -> void:
	if on == walking and (not on or player != null):
		return
	walking = on
	markers_root.visible = opt_markers and not on   # the start marker sat at the player's feet
	if on:
		if player == null:
			player = Player.new()
			if app and app.get("carry") is Dictionary and not app.carry.is_empty():
				carried_view = [app.carry["yaw"], app.carry.get("pitch", 0.0)] if app.carry.has("yaw") else []
				player.stats = app.carry["stats"]          # the player coming from the previous level, or a new game
				if app.carry.has("inventory"):
					player.inventory = app.carry["inventory"]
				else:                                      # the created character's items, none worn
					var inv := Inventory.new(int(player.stats["attributes"]["str"]))
					for it: Dictionary in app.carry.get("items", []):
						inv.items.append(it)
					player.inventory = inv
				if app.carry.has("caster"):                # the book as edited, learned spells, the keys
					player.caster.restore(app.carry["caster"])
				if app.carry.has("clock_ms"):              # the timed effects go on, onto this level's clock
					player.shift_clock(int(player.game_ms) - int(app.carry["clock_ms"]))
				app.carry = {}
			else:
				player.stats = Character.load_file("res://data/character_test.json")   # developer paths
			add_child(player)
			player.prepare_marker()
			Sound.preload_all()
			players.append(player)
			_retarget()   # the creatures spawned before the player: their candidate lists gain it (0x45377 lists it)
			player.combat.world_items = world_items
			player.caster.level_number = play_number()   # code: 0xDA43A (magnitudes; the caster level stays 0 in single player)
			inventory_screen = InventoryScreen.new()
			add_child(inventory_screen)
			player.inventory_screen = inventory_screen
			inventory_screen.world_items = world_items   # a discard with nothing open lands at the player's feet
			player.conversation = conversation
			player.level_scripts = level_scripts
			player.sync_weapon()
			spellbook_bar = SpellbookBar.new()
			add_child(spellbook_bar)
			player.spellbook_bar = spellbook_bar
			var dialogs := SpellDialogs.new()
			dialogs.name = "spell_dialogs"
			add_child(dialogs)
			player.spell_dialogs = dialogs
			player.sigils = sigils
			player.vehicles = vehicles
			vehicles.player = player
			var detect := DetectOverlay.new()
			detect.player = player
			add_child(detect)
			var books := BookScreen.new()
			books.name = "book_screen"
			if int(meta.get("modkit", 0)) > 0 and meta.get("books") is Dictionary:
				books.mod_books = meta["books"]   # R11-30: a modkit map's own books (ids from 5001)
			add_child(books)
			player.book_screen = books
			stub_page = StubPage.new()
			add_child(stub_page)
			player.stub_page = stub_page
			if lighting:
				lighting.player = player
				player.lighting = lighting   # the light at the player for Stealth
			messages = MessageLine.new()
			add_child(messages)
			player.message.connect(messages.show_message)
			if app and app.get("class_save_messages") is Array:   # the class auto-save's lines (0x3B39C) survive the load
				for t: Variant in app.class_save_messages:
					messages.show_message(str(t))
					_room_lines.append(str(t))   # in network play they show in the level-end room too (clip 1:18:13)
				app.class_save_messages.clear()
			level_text.messages = messages
			spellbook_bar.messages = messages   # the modern bind note replaces the HotKey hint
			team_picture = TeamPicture.new()
			team_picture.messages = messages
			add_child(team_picture)
			hud_layer = Hud.new()
			hud_layer.player = player
			add_child(hud_layer)
			hud_layer.help.hold_auto = in_play_blocked   # not over the pre-game room or any screen
			hud_layer.help.queue_auto(Hud.HELP_TOPIC, Hud.HELP_PAGES, player)   # code (0x12F87), if auto help is on
			sneak_view = SneakView.new()
			sneak_view.level = self
			sneak_view.hud = hud_layer
			sneak_view.player = player
			add_child(sneak_view)
			effect_icons = EffectIcons.new()
			effect_icons.player = player
			add_child(effect_icons)
			player_input = PlayerInput.new()
			player_input.player = player
			add_child(player_input)
			options_bar = OptionsBar.new()
			options_bar.level = self
			options_bar.player = player
			add_child(options_bar)
			player.options_bar = options_bar
			screen_size_dialog = ScreenSizeDialog.new()
			screen_size_dialog.level = self
			add_child(screen_size_dialog)
			screen_size_dialog.closed.connect(_back_to_play)
			controls_screen = ControlsScreen.new()
			add_child(controls_screen)
			apply_screen(Settings.screen_size(), shot_resolution if shot_resolution != "" else Settings.resolution())
		player.yaw = cam.yaw
		if not carried_view.is_empty():   # the heading and pitch the last level ended with (0x268A1)
			player.yaw = float(carried_view[0])
			player.pitch = float(carried_view[1])
			_mouse_carry_due = app != null and app.get("counting_mickeys") == true   # on the first play frame
			player.cam.rotation = Vector3(player.pitch, 0, 0)
			carried_from_level = carried_view
			carried_view = []
		player.rotation = Vector3(0, player.yaw, 0)
		if from_save.is_empty():   # a load puts the player where the save says
			_goto_marker(marker_idx)
			_land_when_physics_ready()
			if not dev:
				preload("res://scripts/quick_saves.gd").level_started(self)   # AUTOSAVE
		player.cam.current = true
		Sound.listener = player   # sounds are heard from the player (code: distance and heading from the player)
	else:
		Sound.listener = null     # free-fly: heard from the camera
		cam.position = player.global_position + Vector3(0, player.cam.position.y, 0)
		cam.look(player.yaw, player.pitch)
		cam.current = true
		player_input.set_captured(false)
	player.set_physics_process(on)
	if hud_layer:
		hud_layer.visible = on and not hud_hidden
	if effect_icons:
		effect_icons.visible = on and not hud_hidden
	player.weapon_view.visible = on
	player_input.set_physics_process(on)
	player_input.set_process_unhandled_input(on)
	cam.set_process(not on)
	cam.set_process_unhandled_input(not on)


func _show_overlay() -> void:
	for c: CanvasItem in [hud, help, toolbar]:
		if c:
			c.visible = opt_overlay


## Hide every overlay (HUD, help, toolbar, spawn markers) for comparison screenshots.
func set_clean(on: bool) -> void:
	for c: CanvasItem in [hud, help, toolbar]:
		if c:
			c.visible = not on and opt_overlay
	markers_root.visible = opt_markers and not on


## Camera vertical FOV (degrees) and eye height above the current spawn marker (metres).
func set_view(fov_deg: float, lift_m: float) -> void:
	eye_lift = lift_m
	cam.fov = fov_deg
	_goto_marker(marker_idx)


## For the --loot shot: the first of 16 directions with level floor `dist` m ahead of `feet` and nothing in
## between (else straight ahead).
func _open_floor_dir(feet: Vector3, dist: float) -> Vector3:
	var space := get_world_3d().direct_space_state
	for k in 16:
		var a: float = player.yaw + k * TAU / 16.0
		var d := Vector3(-sin(a), 0, -cos(a))
		var up := Vector3(0, 0.6, 0)
		if not space.intersect_ray(PhysicsRayQueryParameters3D.create(feet + up, feet + d * dist + up, 1)).is_empty():
			continue
		var ok := true
		for f: float in [0.5, 1.0, 1.5, 2.0, dist]:
			var hit := space.intersect_ray(PhysicsRayQueryParameters3D.create(feet + d * f + up, feet + d * f - up, 1))
			ok = ok and not hit.is_empty() and absf((hit["position"] as Vector3).y - feet.y) < 0.15
		if ok:
			return d
	var y: float = player.yaw
	return Vector3(-sin(y), 0, -cos(y))


func _apply_cmdline() -> void:
	var yaw := 0.0
	var pitch := 0.0
	var shot := ""
	var fov := cam.fov
	var lift := eye_lift
	var at := ""
	var walk_shot := false
	var weapon := -2
	var swing := Vector2.ZERO
	var swing_ms := 0.0
	var enter := -1
	var turn := 0.0
	var ride := -1
	var ride_up := 0.0
	var yaw_given := false
	var pitch_given := false
	for a in preload("res://scripts/launch_args.gd").current():
		if a.begins_with("--marker="):
			marker_idx = int(a.substr(9))
		elif a.begins_with("--yaw="):
			yaw = deg_to_rad(float(a.substr(6)))
			yaw_given = true
		elif a.begins_with("--pitch="):
			pitch = deg_to_rad(float(a.substr(8)))
			pitch_given = true
		elif a.begins_with("--shot="):
			shot = a.substr(7)
		elif a.begins_with("--fov="):
			fov = float(a.substr(6))
		elif a.begins_with("--lift="):
			lift = float(a.substr(7))
		elif a.begins_with("--at="):
			at = a.substr(5)
		elif a == "--walk":
			walk_shot = true
		elif a == "--no-monsters":
			clear_monsters()   # for calm comparison shots
		elif a.begins_with("--lighting="):
			set_lighting_mode(a.substr(11))   # for comparison shots (not saved)
		elif a.begins_with("--text-panel="):
			Settings.override_original_text_panel(a.substr(13) == "original")   # comparison shots (not saved)
		elif a.begins_with("--water-look="):
			Settings.override_original_water_look(a.substr(13) == "original")   # comparison shots (not saved)
		elif a.begins_with("--resolution="):
			shot_resolution = a.substr(13)   # comparison shots (not saved)
			apply_screen(Settings.screen_size(), shot_resolution)
		elif a.begins_with("--smooth="):
			preload("res://scripts/display.gd").set_smooth(a.substr(9) == "on")
		elif a.begins_with("--atmosphere=") and lighting:
			lighting.set_atmosphere(a.substr(13))   # for comparison shots (not saved)
		elif a.begins_with("--weapon="):
			weapon = int(a.substr(9))
		elif a.begins_with("--swing="):
			var d := a.substr(8).split(",")
			swing = Vector2(float(d[0]), float(d[1]))
		elif a.begins_with("--swing-ms="):
			swing_ms = float(a.substr(11))
		elif a.begins_with("--enter="):
			enter = int(a.substr(8))
		elif a.begins_with("--turn="):
			turn = deg_to_rad(float(a.substr(7)))
		elif a.begins_with("--ride="):
			ride = int(a.substr(7))       # board this vehicle (object id) for the shot
		elif a.begins_with("--ride-up="):
			ride_up = float(a.substr(10))  # and lift it this many metres
	set_view(fov, lift)
	var marker_yaw: Variant = null   # a modkit start's facing (the editor's arrow) over the default and a carried one
	if not yaw_given and not markers.is_empty():
		marker_yaw = markers[posmod(marker_idx, markers.size())].get("yaw")
		if marker_yaw != null:
			yaw = float(marker_yaw)
	cam.look(yaw, pitch)
	if shot == "" or walk_shot:
		set_walk(true)
		if yaw_given or marker_yaw != null or carried_from_level.is_empty():   # an advance keeps the last level's heading
			player.yaw = yaw
			player.rotation = Vector3(0, yaw, 0)
		if pitch_given or carried_from_level.is_empty():
			player.pitch = pitch
		if shot == "":
			player_input.set_captured(true)   # mouselook on when walking starts
			_start_intro()
	if at != "":
		var p := at.split(",")
		place_camera(Vector3(float(p[0]), float(p[1]), float(p[2])))
		if walking and player:   # walking: the player stands there (the HUD's pos), not just the fly camera
			player.spawn_at(Vector3(float(p[0]), float(p[1]), float(p[2])))
			player.yaw = yaw
	cam.look(yaw, pitch)
	if shot != "":
		set_clean(true)
		for i in 10:
			await get_tree().process_frame
		if walk_shot:
			for i in 60:   # let the walking player settle onto the floor first
				await get_tree().physics_frame
			if enter >= 0 and interiors:
				interiors.use(enter, player)
				player.yaw += turn
				for i in 30:
					await get_tree().physics_frame
			if ride >= 0 and vehicles and not vehicles.entry(ride).is_empty():
				var ve: Dictionary = vehicles.entry(ride)
				player.spawn_at((ve["pos"] as Vector3) + Vector3(0, 0.3, 0))
				for i in 10:
					await get_tree().physics_frame
				vehicles.use(ride, player)
				player.global_position.y += ride_up
				vehicles.follow(ride, player.global_position + Vector3(0, Water.OBJECT_OVER_FEET, 0), float(ve["yaw"]))
				if ve["kind"] == "balloon" or yaw_given:
					player.yaw = yaw
				player.pitch = pitch
				for i in 20:
					await get_tree().physics_frame
			if weapon >= -1:
				player.combat.ready_weapon(weapon)
				await get_tree().process_frame
			for u in preload("res://scripts/launch_args.gd").current():
				if u.begins_with("--face="):   # a created character's face on the Command Bar ("M,5" = sex, race)
					var fp := u.substr(7).split(",")
					var Portrait := load("res://scripts/portrait.gd")
					player.stats["sex"] = fp[0]
					player.stats["race"] = int(fp[1])
					player.stats["face"] = Portrait.default_face(fp[0], int(fp[1]))
					await get_tree().process_frame
			if preload("res://scripts/launch_args.gd").current().has("--bow"):
				var arrows := Items.make(Items.ARROWS, 2, 0)
				arrows["qty"] = 25
				var bow := Items.make(9, 3, 0)
				for it: Dictionary in [arrows, bow]:
					player.inventory.add(it)
					player.inventory.equip(it)
				player.sync_weapon()
				var rng := RandomNumberGenerator.new()
				rng.seed = 5
				var magic: Dictionary = load("res://scripts/magic_items.gd").make_by_id(-1, 1, rng)   # a label to check
				if not magic.is_empty():
					player.inventory.add(magic)
				for i in 3:
					await get_tree().physics_frame
				for u in preload("res://scripts/launch_args.gd").current():
					if u.begins_with("--bow-ms="):   # fire, then shoot this long after the release
						player_input.set_physics_process(false)
						player.intents["swing"] = Vector2.ZERO
						await get_tree().physics_frame
						await get_tree().physics_frame
						for i in int(float(u.substr(9)) / 1000.0 * Engine.physics_ticks_per_second):
							await get_tree().physics_frame
			if preload("res://scripts/launch_args.gd").current().has("--inventory") and inventory_screen:
				for u in preload("res://scripts/launch_args.gd").current():
					if u.begins_with("--inv-doll="):   # sex,race,hair,eyes,mouth (inv-drag comparison shots)
						var d := u.get_slice("=", 1).split(",")
						player.stats["sex"] = d[0]
						player.stats["race"] = int(d[1])
						player.stats["face"] = [int(d[2]), int(d[3]), int(d[4])]
					if u.begins_with("--inv-wear="):   # stems to make and wear, e.g. hlmt506,wpns601 (arrows: "arrows")
						for st: String in u.get_slice("=", 1).split(","):
							var it := Items.make(Items.ARROWS, 1, 0) if st == "arrows" else _shot_item(st)
							player.inventory.add(it)
							player.inventory.equip(it)
						player.sync_weapon()
				inventory_screen.open(player, [])
				for u in preload("res://scripts/launch_args.gd").current():
					if u.begins_with("--inv-hold="):   # lift pack item N and hold it at x,y: --inv-hold=N,X,Y
						var h := u.get_slice("=", 1).split(",")
						var li: Array = inventory_screen.left_items()
						if int(h[0]) < li.size():
							inventory_screen.select_item(li[int(h[0])])
							inventory_screen.start_drag(li[int(h[0])])
							inventory_screen.motion(Vector2(float(h[1]), float(h[2])))
					if u.begins_with("--inv-select="):   # label + frame for the left list's item N
						var li: Array = inventory_screen.left_items()
						var n := int(u.get_slice("=", 1))
						if n >= 0 and n < li.size():
							inventory_screen.select_item(li[n])
					if u.begins_with("--inv-key=") and inventory_screen.selected != null:   # put it on F<n>
						inventory_screen.bind_key(int(u.get_slice("=", 1)) - 1)
				for i in 3:
					await get_tree().process_frame
			if preload("res://scripts/launch_args.gd").current().has("--spellbook") and spellbook_bar:
				player.stats["help_seen"] = [SpellbookBar.HELP_TOPIC]   # the bar, not its first-time help page
				spellbook_bar.open(player)
				for u in preload("res://scripts/launch_args.gd").current():
					if u.begins_with("--spell-row="):   # highlight book row N
						spellbook_bar.move(int(u.get_slice("=", 1)))
				var t0 := Time.get_ticks_msec()
				while Time.get_ticks_msec() - t0 < SpellbookBar.SLIDE_MS + 200:   # let it slide up
					await get_tree().process_frame
				for u in preload("res://scripts/launch_args.gd").current():
					if u.begins_with("--spell-hover="):   # rest the cursor on a hotspot for its tooltip
						var r: Rect2 = spellbook_bar.hotspot(u.get_slice("=", 1))
						player.message.emit(SpellbookBar.HOTKEY_MSG)   # and a message in the boxed style
						t0 = Time.get_ticks_msec()
						while Time.get_ticks_msec() - t0 < SpellbookBar.TOOLTIP_MS + 200:
							spellbook_bar.hover(r.get_center())
							await get_tree().process_frame
			if preload("res://scripts/launch_args.gd").current().has("--teleport") and player.spell_dialogs:
				player.spell_dialogs.open_teleport(player)
				for i in 3:
					await get_tree().process_frame
			if preload("res://scripts/launch_args.gd").current().has("--dispel") and player.spell_dialogs:   # two effects running
				for id: int in [Spells.DETECT_ENEMY, Spells.SLOW_FALL]:
					Spells.apply(Spells.prepare(Spells.template(id), player.stats, 1, 1), player.stats, {"now": int(player.game_ms)})
				player.spell_dialogs.open_dispel(player)
				for i in 3:
					await get_tree().process_frame
			for sa: String in preload("res://scripts/launch_args.gd").current():   # the spawn shield's icon and countdown
				if sa.begins_with("--spawn-shield=") and player.has_method("start_spawn_shield"):
					var locked := sa.ends_with("L")
					player.start_spawn_shield(float(sa.substr(15).trim_suffix("L")), locked,
						preload("res://scripts/net_flow.gd").SETUP_MSG if locked else "")
					player.set_physics_process(false)   # the time left stays put for the picture
					for i in 3:
						await get_tree().process_frame
			if preload("res://scripts/launch_args.gd").current().has("--keys-list") and hud_layer:   # the compass click's hot-key list
				hud_layer.click(hud_layer.buttons().get("compass", Rect2()).get_center())
				for i in 3:
					await get_tree().process_frame
			if preload("res://scripts/launch_args.gd").current().has("--sigil") and sigils and not sigils.sigils.is_empty():
				var m: Node3D = sigils.sigils[sigils.sigils.keys()[0]]["mesh"]
				var stand: Vector3 = m.global_position + Vector3(0, -0.6, 1.8)
				player.spawn_at(stand)
				player.yaw = 0.0
				for i in 30:
					await get_tree().physics_frame
			if preload("res://scripts/launch_args.gd").current().has("--book") and player.book_screen:
				var ids: Variant = Data.read_json(Data.build_dir.path_join("text/books.json"))
				if ids is Array and not ids.is_empty():
					player.book_screen.open_book(int(ids[0]), player)
				for i in 3:
					await get_tree().process_frame
			if preload("res://scripts/launch_args.gd").current().has("--plaque") and level_text:
				var ids: Array = level_text.plaques.keys()
				if not ids.is_empty():
					level_text.read(int(ids[0]), player)
				player.message.emit("You are too far away.")
				for i in 3:
					await get_tree().process_frame
			if preload("res://scripts/launch_args.gd").current().has("--loot") and world_items:   # a fresh kill's sack and a dropped item
				var fwd := _open_floor_dir(player.global_position, 2.6)   # turn to open, level floor
				player.yaw = atan2(-fwd.x, -fwd.z)
				player.rotation = Vector3(0, player.yaw, 0)
				for i in 3:
					await get_tree().physics_frame
				var victim: Node = null
				for mon: Node in monsters_root.get_children():
					if not mon.dead and (victim == null or mon.global_position.distance_to(player.global_position) < victim.global_position.distance_to(player.global_position)):
						victim = mon
				if victim:
					victim.global_position = player.global_position + fwd * 2.2
					if victim.carried.is_empty():
						victim.carried.append(Items.make(36, 0, 0))
					victim.take_damage(100000, player)
				world_items.drop_item(player.global_position + fwd * 1.3 + fwd.cross(Vector3.UP) * 0.6, Items.make(1, 1, 0))
				for i in 3:
					await get_tree().physics_frame
			if preload("res://scripts/launch_args.gd").current().has("--talk") and conversation:
				var best: Node = null
				for mon: Node in monsters_root.get_children():
					if mon.talk_code != "" and (best == null or mon.global_position.distance_to(player.global_position) < best.global_position.distance_to(player.global_position)):
						best = mon
				if best:
					conversation.start(best, player)
				for i in 40:
					await get_tree().process_frame
			for u in preload("res://scripts/launch_args.gd").current():
				if u.begins_with("--ending="):   # the ending screen over its video, --ending-ms in (default 1500)
					show_ending(u.get_slice("=", 1), 1058)
					var ms := 1500
					for v in preload("res://scripts/launch_args.gd").current():
						if v.begins_with("--ending-ms="):
							ms = int(v.get_slice("=", 1))
					var t0 := Time.get_ticks_msec()
					while Time.get_ticks_msec() - t0 < ms:
						await get_tree().process_frame
			if swing != Vector2.ZERO:
				player_input.set_physics_process(false)   # else local input overwrites the scripted swing
				player.intents["swing"] = swing
				await get_tree().physics_frame   # the swing starts on the player's next physics step
				while player.combat.elapsed_ms < swing_ms and player.combat.busy():
					await get_tree().process_frame
		for u in preload("res://scripts/launch_args.gd").current():
			if u.begins_with("--wait-ms="):   # let the world (machinery) run that long first
				for i in int(float(u.substr(10)) / 1000.0 * Engine.physics_ticks_per_second):
					await get_tree().physics_frame
			if u.begins_with("--dive-ms=") and walk_shot and player:   # hold MOVE DOWN that long (water shots)
				player_input.set_physics_process(false)
				for i in int(float(u.substr(10)) / 1000.0 * Engine.physics_ticks_per_second):
					player.intents = {"vertical": -1.0}
					await get_tree().physics_frame
				player.intents = {}
				player_input.set_physics_process(true)
				for i in 3:
					await get_tree().process_frame
		if preload("res://scripts/launch_args.gd").current().has("--perf"):   # mean frame time over 240 frames, vsync off
			DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
			for i in 30:
				await get_tree().process_frame
			var t0 := Time.get_ticks_usec()
			for i in 240:
				await get_tree().process_frame
			print("perf: %.2f ms a frame (lighting %s)" % [(Time.get_ticks_usec() - t0) / 240000.0, lighting.mode if lighting else "-"])
		await RenderingServer.frame_post_draw
		get_viewport().get_texture().get_image().save_png(shot)
		print("saved ", shot)
		get_tree().quit()


# --- network games --------------------------------------------------------------------------------------------------

## The level is loaded (0x12AF1): the pre-game chat room over it, the world waiting; the game's lines go to the message
## line and the room; the start places the player; the session's end leaves the level. a network game plays the row
## the host chose: its own far / fog start / haze / ambient (maps.json "lighting", from LEVELS.TXT), as the original's
## level start reads the row's columns. The .json's own lighting is the file's first row's.
func _net_row_lighting() -> void:
	var net: Node = get_node_or_null("/root/Net")
	if not net_game or net == null:
		return
	var row: Dictionary = MapCatalogue.for_game(net.settings)
	if row.get("lighting") is Dictionary and str(row.get("file", "")).to_upper() == level_name.to_upper():
		var lit: Dictionary = meta.get("lighting", {}).duplicate()
		lit.merge(row["lighting"], true)
		meta["lighting"] = lit


func _open_net_room() -> void:
	var net: Node = get_node_or_null("/root/Net")
	if net == null or not net.active():
		_on_net_ended("host_left")   # the game ended while the map loaded
		return
	net.message.connect(_on_net_message)
	net.started.connect(_on_net_started)
	net.ended.connect(_on_net_ended)
	net_world = NetWorldScript.new()
	add_child(net_world)
	net_world.setup(self, net)   # listening from now (the host's table can come before the LOADING card ends)
	var ns: Node = NetSharedScript.new()
	add_child(ns)
	ns.setup(self, net, net_world)
	if player_input:
		player_input.set_captured(false)
	chat_room = ChatRoom.new()
	chat_room.name = "chat_room"
	add_child(chat_room)
	chat_room.class_requested.connect(start_class_change)   # CLASS on the ready screen (PvP games)
	scoreboard = preload("res://scripts/scoreboard.gd").new()   # SCORES held shows the scoreboard
	scoreboard.level = self
	add_child(scoreboard)
	chat_room.quit.connect(func() -> void:
		if coop_story() and net.level_live:
			store_personal(play_number(), level_name)   # leaving from the room keeps the character too
		if app != null and chat_room.quit_to_menu:
			app.set("net_quit_to_menu", true)   # the room in play's Quit goes to SELECT SCENARIO
		net.leave())
	var nf: Node = NetFlowScript.new()
	add_child(nf)
	nf.setup(self, net, net_world, net_shared)
	var sy: Node = NetSynchScript.new()
	sy.setup(self, net)
	add_child(sy)
	var fl: Node = NetFlagsScript.new()
	if fl.setup(self, net, net_world):   # the flags, when the map has them (0x240FC)
		add_child(fl)
	else:
		fl.free()
	if coop_story():
		var nc: Node = NetCoopScript.new()
		add_child(nc)
		nc.setup(self, net, net_world, net_shared)
	if net.is_host() and BotRosterScript.allowed(net.settings):
		var bm: Node = BotManagerScript.new()
		add_child(bm)
		bm.setup(self, net, net_world)   # 8-bots: before the start, so the first table is heard
	if net.level_index > 0:
		chat_room.open_game(3)   # the level-end room, status Finished, before the next start
		for t: String in _room_lines:
			chat_room.screen.message(t)
	else:
		chat_room.open_room()
	get_tree().paused = true
	if net.level_live:   # the start came before the room (a fast host): go at once
		_on_net_started(net.game_seed, net.places)


func _on_net_message(t: String) -> void:
	if messages:
		var net: Node = get_node_or_null("/root/Net")
		var chat: bool = net != null and t != "" and str(net.get("chat_line")) == t
		var colon := t.find(": ")
		messages.show_message(t, Color.WHITE, colon + 1 if chat and colon > 0 else 0)   # a chat line's name in gold


## StartGame (0x60CA9 / 0x5D645): the LOADING card, the player at its start spot (red team -> rstart, the rest ->
## bstart, 0x5DC9B), the room closes (a hard cut, clip 0:00:22-0:00:23) and the world runs.
func _on_net_started(_seed_value: int, places: Dictionary) -> void:
	if chat_room != null:
		chat_room.show_loading()
	get_tree().create_timer(0.5, true, false, true).timeout.connect(_finish_net_start.bind(places))


func _finish_net_start(places: Dictionary) -> void:
	var net: Node = get_node_or_null("/root/Net")
	if not is_inside_tree() or net == null or not net.active():
		return
	var mine: Variant = places.get(net.my_slot)
	var spot: Variant = start_spot_for(mine)
	# A reconnect into a running deathmatch, team or flag game starts as a drop-in too (the respawn rule's place and
	# the 10 s respawn shield, the match's clock from the host): it used to get the match start's 30 s countdown, as
	# if the match were beginning
	var pvp_drop: bool = (bool(net.get("dropped_in")) or bool(net.get("rejoined"))) \
		and int(net.settings.get("type", 2)) != preload("res://scripts/net_rules.gd").Type.COOP
	if player != null:
		if spot != null:
			player.respawn_at(spot)   # every network start resets the player (0x34D15 -> 0x5DC05: health, spell points)
			face_marker(player, spot)
			var open_yaw: Variant = coop_start_yaw(mine)
			if open_yaw != null:
				face(player, open_yaw)
		else:
			_on_net_message(no_markers_line())   # port: the original stopped there (0x5DD34, a fatal error); its line
	if chat_room != null:
		chat_room.close_room()
	InventoryScreen.reset_filters()   # a network game starts with every inventory tab on
	get_tree().paused = false
	# Menus never pause a network game. The level runs under the tree's pause from now on; the pause flag then only
	# means "a menu is up", which locks the own player's input (player_input.gd).
	process_mode = Node.PROCESS_MODE_ALWAYS
	net.set_status(NetRules.St.READY)   # in play (11), a reconnect too
	if net.get("dedicated") == true:
		make_absent()   # a dedicated server's own player only keeps the level running
	elif player_input:
		player_input.set_captured(true)
	if net_world != null:
		net_world.begin()
	if net_shared != null:
		net_shared.begin()
	if net_flow != null:
		if pvp_drop:
			net_flow.place_drop_in()   # the respawn rule's start, then the respawn shield
		net_flow.begin_match(pvp_drop)   # the limit lines, the time limit's clock and warnings
	if net_coop != null:
		net_coop.begin()   # the shared talk flags, the creatures' health, a co-op load's records
	if bot_manager != null:
		bot_manager.begin(places)   # 8-bots: the bots' bodies at their start places
	_make_team_border(net)


## A dedicated server has no player of its own. The level still makes one (the level's code expects it); it is hidden,
## takes no input, has no collision, is no creature's target and sends nothing (net_world.gd).
func make_absent() -> void:
	if player == null:
		return
	player.set_meta("absent", true)
	player.visible = false
	player.set_physics_process(false)
	player.set_process(false)
	player.set_process_input(false)
	player.set_process_unhandled_input(false)
	if player is CollisionObject3D:
		(player as CollisionObject3D).collision_layer = 0
		(player as CollisionObject3D).collision_mask = 0
	if player_input:
		player_input.set_captured(false)
		player_input.set_process(false)
		player_input.set_process_input(false)
		player_input.set_process_unhandled_input(false)
	_queue_retarget()


## In team games a 1 px outline round the screen in the own team's colour (0x54D0F (0,0)-(639,479): RGB555 0x001F blue,
## 0x7C00 red). round the whole window, one 640 x 480 pixel (the HUD's scale) thick.
var team_border: CanvasLayer = null
const TEAM_BORDER_COLOURS := [Color8(0, 0, 255), Color8(255, 0, 0)]


func _make_team_border(net: Node) -> void:
	if int(net.settings.get("type", NetRules.Type.COOP)) != NetRules.Type.TEAM:
		return
	if player != null:
		# The own player stayed on team 0 whatever its colour, so a red player's summons took the blue team for
		# friends (the figures and bots had their teams; players are team 0/1, player.gd)
		player.team = int(net.my_team())
		player.stats["team"] = player.team
	if team_border != null:
		return
	team_border = CanvasLayer.new()
	team_border.name = "team_border"
	team_border.layer = 7   # over the HUD (5) and the message line (6): 0x12F17 draws last in the frame
	var c := Control.new()
	c.set_anchors_preset(Control.PRESET_FULL_RECT)
	c.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var col: Color = TEAM_BORDER_COLOURS[clampi(int(net.my_team()), 0, 1)]
	team_border.set_meta("colour", col)
	c.draw.connect(func() -> void:
		var vp := c.get_viewport_rect().size
		var k := float(Hud.scale_for(vp))
		for r: Rect2 in [Rect2(0, 0, vp.x, k), Rect2(0, vp.y - k, vp.x, k), Rect2(0, 0, k, vp.y), Rect2(vp.x - k, 0, k, vp.y)]:
			c.draw_rect(r, col))
	c.resized.connect(c.queue_redraw)
	team_border.add_child(c)
	add_child(team_border)


## CHAT ROOM (key C, 0x41077): network play only, once the game runs and the player is in play (status Ready).
func open_chat_room() -> void:
	if net_flow != null and net_world != null and net_world.started and player != null and not player.dead:
		net_flow.open_room(1)


## CHAT BAR (key T, 0x41051 -> 0x3683C): network play only (single player: nothing), once the game runs.
func open_chat_bar() -> void:
	var net: Node = get_node_or_null("/root/Net")
	if not net_game or net == null or not net.active() or not net.level_live or player == null:
		return
	if chat_bar == null:
		chat_bar = ChatBar.new()
		chat_bar.name = "chat_bar"
		chat_bar.net = net
		add_child(chat_bar)
	player.chat_bar = chat_bar
	if not chat_bar.is_open():
		chat_bar.open()


## The start marker for a place ["b" | "r", index]: that colour's list in marker order, wrapping.
func net_start_spot(place: Variant) -> Variant:
	if not (place is Array) or (place as Array).size() < 2:
		return null
	var kind := "rstart" if str(place[0]) == "r" else "bstart"
	var list := markers.filter(func(mk: Dictionary) -> bool: return mk["kind"] == kind)
	if list.is_empty():
		return null
	if _shuffle_starts():
		# A different start every match. The match seed (the same on every machine) shuffles the markers, so each
		# place still has its own marker and everyone agrees which
		var rng := RandomNumberGenerator.new()
		rng.seed = hash([int(get_node("/root/Net").game_seed), kind])
		for i in range(list.size() - 1, 0, -1):
			var j := rng.randi_range(0, i)
			var tmp: Dictionary = list[i]
			list[i] = list[j]
			list[j] = tmp
	return list[posmod(int(place[1]), list.size())]["pos"]


## A player's network start: modern co-op on a level with an outdoor single-player start gathers everyone there
## (coop_start_spot); otherwise, and when the start has no room for this place, the network markers (0x5DC9B).
func start_spot_for(place: Variant) -> Variant:
	if coop_story() and place is Array and (place as Array).size() >= 2:
		var at: Variant = coop_start_spot(int(place[1]))
		if at != null:
			return at
	return net_start_spot(place)


## Modern co-op: the original starts every network player on the level's network markers (bstart), which on The Soul
## Cairn stand well into the map. Modern co-op starts the party at the single-player start instead: place 0 on it, the
## others on a ring search around it (COOP_RINGS, nearest first, each spot on the start's floor (a step over it, a
## metre under it at most), with the body's room and headroom, in clear sight of the start and apart from the spots
## before it). Only the level's geometry decides, so every machine finds the same spots for the same places. null: no
## outdoor start, or no room for this place (the markers then).
const COOP_RINGS := [[1.0, 8], [2.0, 12], [3.0, 16], [4.0, 20], [5.0, 24], [6.0, 28]]   # [radius m, spots]
const COOP_APART := 0.9          # metres between two starts (the bodies are 0.32 wide; a margin either way)
const COOP_FLOOR_STEP := 0.3     # a spot's floor at most a step over the start's ...
const COOP_FLOOR_DROP := 1.0     # ... and at most this under it (The Soul Cairn's start stands on a 0.5 m step)
const COOP_WORLD := 1             # walker.gd WORLD_LAYER: the level alone (never bodies, so every machine agrees)
const COOP_PLACES := 9            # net_rules.gd SLOTS: every place there is
const COOP_VIEW: Array[float] = [5.0, 3.5, 2.5, 1.5]   # no team-mate this near (m) ahead in the middle of a view; less where a level has no room ...
const COOP_VIEW_HALF := 0.5      # ... this far to either side of its line, and no wall within COOP_VIEW_WALL
const COOP_VIEW_WALL := 3.0
func coop_start_spot(index: int) -> Variant:
	# the single-player start: the first marker (_goto_marker(0): the flagged start, else the level's start flat)
	var ls: Dictionary = markers[0] if not markers.is_empty() and str(markers[0]["kind"]) == "start" else {}
	if ls.is_empty() or str(ls.get("zone", "")) != "" or player == null or not player.is_inside_tree():
		return null
	var space := player.get_world_3d().direct_space_state
	var base: Variant = _floor_under(space, ls["pos"] as Vector3)
	if base == null:
		return null
	if index <= 0:
		return base
	var open_yaw := open_yaw_at(base)
	var free: Array = []   # every spot a body can start on, nearest first
	for ring: Array in COOP_RINGS:
		for k in int(ring[1]):
			var a := TAU * float(k) / float(ring[1])
			var c: Vector3 = (base as Vector3) + Vector3(cos(a), 0, sin(a)) * float(ring[0])
			var f: Variant = _floor_under(space, c, (base as Vector3).y)
			if f == null or (f as Vector3).y - (base as Vector3).y > COOP_FLOOR_STEP or (base as Vector3).y - (f as Vector3).y > COOP_FLOOR_DROP:
				continue
			if player._spheres_touch_at(f) or player._ceiling_under(f, PC.HEIGHT):
				continue
			var eye := Vector3(0, PC.EYE_HEIGHT, 0)
			if not space.intersect_ray(PhysicsRayQueryParameters3D.create((base as Vector3) + eye, (f as Vector3) + eye, COOP_WORLD)).is_empty():
				continue
			free.append(f)
	var taken: Array = [base]
	# first the spots with a clean view that stand in nobody else's; then, where a level has no room for that, with
	# the team-mates ahead nearer and nearer (0: any spot left)
	for view: float in COOP_VIEW + ([0.0] as Array[float]):
		for f: Vector3 in free:
			if taken.size() >= maxi(COOP_PLACES, index + 1):
				break
			if taken.any(func(t: Vector3) -> bool: return Vector2(t.x - f.x, t.z - f.z).length() < COOP_APART):
				continue
			if view > 0.0 and (_coop_wall_ahead(space, f, open_yaw) or taken.any(func(t: Vector3) -> bool:
					return _coop_in_view(t, f, open_yaw, view) or _coop_in_view(f, t, open_yaw, view))):
				continue
			taken.append(f)
	return taken[index] if index < taken.size() else null


## The heading of a co-op player starting at `at`: the first level's beam, else the party's open way.
func _coop_heading(at: Vector3, open_yaw: float) -> float:
	if not COOP_LOOK_AT.has(level_name):
		return open_yaw
	var to: Vector3 = COOP_LOOK_AT[level_name]
	return atan2(at.x - to.x, at.z - to.z)


func _coop_in_view(from: Vector3, other: Vector3, open_yaw: float, view: float) -> bool:
	var yaw := _coop_heading(from, open_yaw)
	var look := Vector2(-sin(yaw), -cos(yaw))
	var d := Vector2(other.x - from.x, other.z - from.z)
	return d.dot(look) > 0.0 and d.dot(look) < view and absf(d.cross(look)) < COOP_VIEW_HALF


func _coop_wall_ahead(space: PhysicsDirectSpaceState3D, at: Vector3, open_yaw: float) -> bool:
	if COOP_LOOK_AT.has(level_name):
		return false   # the ramp up to what they look at stands that near
	var yaw := open_yaw
	var eye := at + Vector3(0, PC.EYE_HEIGHT, 0)
	return not space.intersect_ray(PhysicsRayQueryParameters3D.create(eye, eye + Vector3(-sin(yaw), 0, -cos(yaw)) * COOP_VIEW_WALL, COOP_WORLD)).is_empty()


## The heading for a modern co-op start: the most open way from the single-player start (the longest clear sight at eye
## height of COOP_LOOKS directions, the first on a tie), the same for the whole party; null when this place didn't
## start there (the markers keep the heading as before). The single player's advance still carries the last level's
## heading. The first level opens as in single player, on the ramp and the beam: each player looks at the beam (object
## 374) from their own place.
const COOP_LOOK_AT := {"L1": Vector3(0.06, 0, -1.2)}
const COOP_LOOKS := 32
func coop_start_yaw(place: Variant) -> Variant:
	if not coop_story() or not (place is Array) or (place as Array).size() < 2 or coop_start_spot(int(place[1])) == null:
		return null
	return _coop_heading(coop_start_spot(int(place[1])) as Vector3, open_yaw_at(coop_start_spot(0) as Vector3))


## Back at `pos` in a modern co-op game the
## view is level, on the first level's beam or else the most open way. Any other game: as it was.
func face_respawn(body: Node, pos: Vector3) -> void:
	if not coop_story():
		return
	var floor_at: Variant = _floor_under(player.get_world_3d().direct_space_state, pos)
	var at: Vector3 = floor_at if floor_at != null else pos
	face(body, _coop_heading(at, open_yaw_at(at)))
	body.pitch = 0.0
	if body.cam != null:
		body.cam.rotation = Vector3.ZERO


## The most open way from `at`: the longest clear sight at eye height of COOP_LOOKS directions (the first on a tie).
func open_yaw_at(at: Vector3) -> float:
	var space := player.get_world_3d().direct_space_state
	var eye: Vector3 = at + Vector3(0, PC.EYE_HEIGHT, 0)
	var best := -1.0
	var best_yaw := 0.0
	for k in COOP_LOOKS:
		var yaw := TAU * float(k) / float(COOP_LOOKS)
		var to := eye + Vector3(-sin(yaw), 0, -cos(yaw)) * 60.0
		var hit := space.intersect_ray(PhysicsRayQueryParameters3D.create(eye, to, COOP_WORLD))
		var d: float = eye.distance_to(hit["position"]) if not hit.is_empty() else 60.0
		if d > best + 0.01:
			best = d
			best_yaw = yaw
	return best_yaw


## The floor under `at` (a ray from a little over `from_y`, or over `at`, down 3 m), null if none.
func _floor_under(space: PhysicsDirectSpaceState3D, at: Vector3, from_y := INF) -> Variant:
	var top := (at.y if from_y == INF else from_y) + 0.5
	var hit := space.intersect_ray(PhysicsRayQueryParameters3D.create(Vector3(at.x, top, at.z), Vector3(at.x, top - 3.0, at.z), COOP_WORLD))
	if hit.is_empty() or (hit["normal"] as Vector3).y < 0.7:
		return null
	return (hit["position"] as Vector3) + Vector3(0, 0.01, 0)


func _shuffle_starts() -> bool:
	var net: Node = get_node_or_null("/root/Net")
	if net == null or not net_game:
		return false
	var nr := preload("res://scripts/net_rules.gd")
	return nr.competitive(int(net.settings.get("type", nr.Type.COOP)), str(net.settings.get("letter", "N"))) \
		and not bool(net.settings.get("original_start_spots", Settings.original_start_spots()))


## A modkit map's facing: the yaw of the start or respawn marker at `pos`, from the editor's arrow (the flat's "yaw"),
## or null when none is there or it has no key (the original markers carry none).
func marker_yaw_at(pos: Vector3) -> Variant:
	for mk: Dictionary in markers:
		if mk.has("yaw") and (mk["pos"] as Vector3).is_equal_approx(pos):
			return mk["yaw"]
	return null


## `net` stays for the callers; it no longer decides.
static func lifts_reset(_net: bool, modkit: bool, mode: String) -> bool:
	return modkit or mode.left(1).to_upper() in ["D", "C"]


## A level's mode letters from index.json ("NNF", "DNF", ...), "" when it isn't listed.
static func level_mode(level_key: String) -> String:
	for e: Variant in Data.level_index():
		if e is Dictionary and str(e.get("name", "")).to_upper() == level_key.to_upper():
			return str(e.get("mode", "")) if e.get("mode") != null else ""
	return ""


static func face(body: Node, yaw: Variant) -> void:
	if yaw == null or body == null:
		return
	body.yaw = float(yaw)
	(body as Node3D).rotation = Vector3(0, float(yaw), 0)


## A player or bot just put on the marker at `pos` takes its facing, when the map gives one.
func face_marker(body: Node, pos: Vector3) -> void:
	face(body, marker_yaw_at(pos))


## CLASS on the ready screen (deathmatch, team and flag games). The room makes way for this game's class flow
## (creation.gd's class change: YOUR CHARACTERS or PICK CLASS, the host's budget, SAVED CHARS' kit rule through
## PersonalSave.to_carry); the lobby shows Picking Class / Modifying Class meanwhile, so the game can't start and READY
## isn't there. Done: in the room before the game or between maps the new class is the player's at once; in the room
## after a death it waits for the respawn (net_flow.respawn). Either way the room comes back.
var class_flow: Node = null
var pending_class := {}
var scoreboard: CanvasLayer = null   # scoreboard.gd (network games)


func start_class_change() -> void:
	if class_flow != null or player == null or chat_room == null:
		return
	var why: int = chat_room.reason
	var game: bool = chat_room.in_game
	chat_room.close_room()
	class_flow = preload("res://scripts/creation.gd").new()
	class_flow.app = app
	class_flow.net = get_node_or_null("/root/Net")
	class_flow.process_mode = Node.PROCESS_MODE_ALWAYS   # the room before the game pauses the world
	add_child(class_flow)
	var back := func() -> void:
		if class_flow != null:
			class_flow.queue_free()
			class_flow = null
		if game:
			chat_room.open_game(why)
		else:
			chat_room.open_room()
	class_flow.cancelled.connect(back)
	class_flow.finished.connect(func(carry: Dictionary) -> void:
		if game and why == 2:
			pending_class = carry   # after a death: the new class at the respawn
		else:
			apply_class(carry)
		back.call()
		if game and why == 2 and chat_room.screen != null:
			chat_room.screen.message(CLASS_AT_RESPAWN))
	class_flow.start_class_change(player.stats)


const CLASS_AT_RESPAWN := "Your new class is yours when you go back into the game."


## The class change's carry onto the player (as a network start: the race bonus unless it's a saved character, the
## inventory, the spellbook), then the host hears the new character (T.CHARACTER, its budget and gear checks).
func apply_class(carry: Dictionary) -> void:
	if player == null or not (carry.get("stats") is Dictionary):
		return
	var st: Dictionary = carry["stats"]
	if not carry.has("personal"):
		preload("res://scripts/character_maker.gd").apply_race_bonus(st)
	for k: String in ["team", "fullscreen"]:   # kept from the character in play
		if player.stats.has(k):
			st[k] = player.stats[k]
	player.stats = st
	if carry.has("inventory"):
		player.inventory = carry["inventory"]
	else:
		var inv := Inventory.new(int(st["attributes"]["str"]))
		for it: Dictionary in carry.get("items", []):
			inv.items.append(it)
		player.inventory = inv
	if carry.has("caster"):
		player.caster.restore(carry["caster"])
	player.stats["wounds"] = int(player.stats.get("wounds_max", player.stats.get("wounds", 1)))
	player.sync_weapon()
	if hud_layer != null and hud_layer.has_method("update_portrait"):
		hud_layer.update_portrait(player.stats)
	if net_world != null and net_world.has_method("send_character"):
		net_world.send_character()


## The session ended (Quit, the host left, a boot): back to MULT00 with the reason.
func _on_net_ended(reason: String) -> void:
	if net_flow != null and is_instance_valid(net_flow) and net_flow.tally != null and net_flow.tally_ends_game \
			and reason != "left":
		if reason == "host_left" and _follow_server():
			# A dedicated server moved on to its next map; this player follows it. the tally stays up while the app
			# joins the next match (its Exit still leaves); the level hears no more of the session, so the next one's
			# messages can't reach it before it is replaced
			detach_from_net()
			app.net_session_ended.call_deferred(reason)
			return
		return   # the tally stays until its own "End the game." (then MULT00, without the reason's line)
	if get_node_or_null("ending") != null and reason != "left":
		return   # an ending stays until its own end (the intro then; the session is already over)
	if reason == "host_left" and not (net_world != null and net_world.started):
		# Still loading (a rejoin) when the server's match ended, so it never saw the tally: it follows the server to
		# its next map too (net_follow set; the app joins again instead of "host closed")
		_follow_server()
	if app != null and app.has_method("net_session_ended"):
		app.net_session_ended.call_deferred(reason)


## Every connection from the session's signals to this level and the nodes under it goes (the tally stays up while the
## app joins the server's next match in the same session object).
var net_detached := false
func detach_from_net() -> void:
	var net: Node = get_node_or_null("/root/Net")
	if net == null:
		return
	net_detached = true
	for sig: Dictionary in net.get_signal_list():
		for c: Dictionary in net.get_signal_connection_list(sig["name"]):
			var o: Object = (c["callable"] as Callable).get_object()
			if o is Node and (o == self or is_ancestor_of(o)):
				net.disconnect(sig["name"], c["callable"])


## The dedicated server this player was in closed its tally to host the next map of its rotation (it takes drop-ins):
## the app joins it again with this character (no character screen). True when it does. A player still loading its
## level (a rejoin) follows with the character it was loading with.
func _follow_server() -> bool:
	var net: Node = get_node_or_null("/root/Net")
	if net == null or app == null or not net.settings.get("dedicated") == true \
			or not bool(net.settings.get("drop_in", false)) or str(net.get("_join_target")) == "":
		return false
	var carry: Variant = app.get("carry")
	if player != null:
		carry = {"stats": player.stats, "inventory": player.inventory, "caster": player.caster.snapshot(), "clock_ms": int(player.game_ms)}
	if not (carry is Dictionary) or not (carry as Dictionary).has("stats"):
		return false
	Player.clear_timed(carry["stats"])   # the next match starts with no buffs or debuffs
	(carry as Dictionary).erase("clock_ms")
	app.set("net_follow", {"target": str(net.get("_join_target")), "password": str(net.password),
		"points": int(net.settings.get("points", 0)), "carry": carry})
	return true


func _goto_marker(i: int) -> void:
	if markers.is_empty():
		cam.position = Vector3(0, 2, 0)
		return
	marker_idx = posmod(i, markers.size())
	var mk: Dictionary = markers[marker_idx]
	var lift := 0.0 if mk["kind"] == "view" else eye_lift
	cam.position = mk["pos"] + Vector3(0, lift, 0)
	if walking and player:
		var z := str(mk.get("zone", ""))
		if interiors and z != interiors.zone and (z == "" or interiors.zones.has(z)):
			interiors.enter_zone(z, interiors._first_record.get(z) if z != "" else null)   # code (0x2365C)
			player.teleport_to(mk["pos"])   # its collision was only just switched on: the floor again next step
		else:
			player.spawn_at(mk["pos"])   # feet on the floor under the marker, as the game does
		face(player, mk.get("yaw"))   # a modkit map's facing; none: the heading stays


func _fail(msg: String) -> void:
	push_error(msg)
	if net_game and get_node_or_null("/root/Net") != null:
		get_node("/root/Net").close()   # a network map that can't load leaves the game
	var layer := CanvasLayer.new()
	add_child(layer)
	var l := Label.new()
	l.text = msg + ("\n\nEsc: back to the developer list" if dev else "\n\nEsc: back to SELECT SCENARIO")
	l.position = Vector2(40, 40)
	layer.add_child(l)


## The lighting mode, live ("modern" = Godot's lights; see level_lighting.gd). The viewer's debug sun lights nothing in
## the original mode (every surface is unshaded) but would in the modern one: off there.
func set_lighting_mode(m: String) -> void:
	if lighting:
		lighting.set_lighting_mode(m)
	if ceiling_caps and lighting:
		ceiling_caps.set_modern(lighting.mode == "modern", lighting.haze_colour())
	if sun:
		sun.visible = not opt_lights and not (lighting and lighting.mode == "modern")


## The line for a network map without start markers (0xE898D).
static func no_markers_line() -> String:
	return NetRules.text("no_markers")


## The original's gamma keys (0x1DF12): Ctrl + "=" / Ctrl + "-" (scancodes 13 / 12) step the picture's brightness and
## say the gamma line (level_flow.json gamma: its format, and the 0.1 a step shows as). The original lifts its palette
## by 0..9 steps (shown 1.0 to 1.9, the config's "gamma"); the port steps its own brightness setting instead
## (Settings.brightness, -2..2, the MORE OPTIONS row), applied at once, and shows 1 + step x 0.1 (0.8 to 1.2).
const GAMMA_UP := 13
const GAMMA_DOWN := 12


func gamma_key(up: bool) -> void:
	var allowed: Array = Settings.M9["brightness"][2]
	var b := clampi(Settings.brightness() + (1 if up else -1), int(allowed.min()), int(allowed.max()))
	if b != Settings.brightness():
		Settings.set_brightness(b)
	preload("res://scripts/display.gd").apply_level(env)
	var g: Variant = CreatureSpecials.flow().get("gamma", {})
	var fmt := str((g as Dictionary).get("format", "")) if g is Dictionary else ""
	if messages and fmt != "":
		messages.show_message(fmt % (1.0 + float((g as Dictionary).get("scale", 0.1)) * b))


## A screenshot to build/screenshots (or shot_dir). Print Screen takes it (it was F12, which opens the spellbook bar
## as in the original, 0x40EEC). Windows often delivers Print Screen only as a release, so a release takes one too
## unless its press already did.
var _print_down := false


func screenshot() -> void:
	shots_taken += 1
	var dir := shot_dir if shot_dir != "" else Data.build_dir.path_join("screenshots")
	DirAccess.make_dir_recursive_absolute(dir)
	var file := dir.path_join("%s_%s_%d.png" % [level_name, Time.get_datetime_string_from_system().replace(":", "-"), shots_taken])
	var img := get_viewport().get_texture().get_image()
	if img != null:   # none in a headless run
		save_shot(img, file)


## Write a screenshot; a file that can't be written says the original's line (0x1E2D6 -> 0x1E2DC). False on failure.
func save_shot(img: Image, file: String) -> bool:
	if img.save_png(file) != OK:
		var line := str(CreatureSpecials.flow().get("screenshot_error", ""))
		if messages and line != "":
			messages.show_message(line)
		return false
	print("saved ", file)
	return true


## Not original: F12 hides the whole HUD (the Command Bar and vials, the effect icons, the team border and the message
## line) for a clean view; F12 again shows it. The weapon in hand stays.
var hud_hidden := false


var _hud_was := {}   # each layer's own visibility when hidden, put back as it was


func toggle_hud() -> void:
	hud_hidden = not hud_hidden
	for k: String in ["hud_layer", "effect_icons", "team_border", "messages"]:
		var n: Variant = get(k)
		if not (n is CanvasLayer and is_instance_valid(n)):
			continue
		if hud_hidden:
			_hud_was[k] = (n as CanvasLayer).visible
			(n as CanvasLayer).visible = false
		else:
			(n as CanvasLayer).visible = bool(_hud_was.get(k, true))


func _unhandled_input(e: InputEvent) -> void:
	if get_tree().paused:
		return   # a network level runs under menus; its keys still wait, as a paused level's do
	if e is InputEventKey and (e as InputEventKey).keycode == KEY_PRINT and not e.echo:
		if e.pressed:
			_print_down = true
			screenshot()
		elif not _print_down:
			screenshot()
		else:
			_print_down = false
		return
	if not (e is InputEventKey and e.pressed and not e.echo):
		return
	var ke := e as InputEventKey
	# The port's display toggles moved off the original's F6/F7/F9 to Ctrl+F6 / Ctrl+F7 / Ctrl+F9 (and the SCREEN SIZE
	# dialog's MORE... row).
	if ke.ctrl_pressed and ke.keycode in [KEY_F6, KEY_F7, KEY_F9]:
		get_viewport().set_input_as_handled()
		match ke.keycode:
			KEY_F6:
				toggle_atmosphere()
			KEY_F7:
				toggle_fog()
			KEY_F9:
				toggle_lighting()
		return
	if ke.keycode == KEY_F12 and not ke.ctrl_pressed and not ke.alt_pressed and walking:
		get_viewport().set_input_as_handled()
		toggle_hud()
		return
	if ke.ctrl_pressed and walking and Bindings.code_for_event(ke) in [GAMMA_UP, GAMMA_DOWN]:
		get_viewport().set_input_as_handled()
		gamma_key(Bindings.code_for_event(ke) == GAMMA_UP)
		return
	if ke.keycode == KEY_ESCAPE:
		get_viewport().set_input_as_handled()  # don't let the next screen see this press
		escape()
		return
	if not dev:
		if map_test and ke.keycode == KEY_F and not ke.echo:
			set_walk(not walking)   # map testing: fly round a custom map (the other developer keys stay off)
			get_viewport().set_input_as_handled()
		return   # the viewer's keys belong to the developer path (--dev, the developer list)
	match ke.keycode:
		KEY_F10:
			opt_overlay = not opt_overlay
			_show_overlay()
		KEY_1:
			opt_wire = not opt_wire
			get_viewport().debug_draw = Viewport.DEBUG_DRAW_WIREFRAME if opt_wire else Viewport.DEBUG_DRAW_DISABLED
		KEY_2:
			opt_cull = not opt_cull
			for mat in materials:
				mat.cull_mode = BaseMaterial3D.CULL_BACK if opt_cull else BaseMaterial3D.CULL_DISABLED
		KEY_3:
			opt_lights = not opt_lights
			lights_root.visible = opt_lights
			env.ambient_light_energy = 0.1 if opt_lights else 0.35
			sun.visible = not opt_lights and not (lighting and lighting.mode == "modern")
		KEY_4:
			opt_markers = not opt_markers
			markers_root.visible = opt_markers
		KEY_5:
			set_textures(not opt_textures)
		KEY_F:
			set_walk(not walking)
		KEY_N:
			_goto_marker(marker_idx + 1)
		KEY_P:
			_goto_marker(marker_idx - 1)
		KEY_PAGEDOWN:
			get_viewport().set_input_as_handled()  # don't let the next screen see this press
			_step_level(1)
		KEY_PAGEUP:
			get_viewport().set_input_as_handled()  # don't let the next screen see this press
			_step_level(-1)


## Esc in play (code 0x2EA56): the options bar over the Command Bar (no pause). Free-fly on the developer path
## has no bar: Esc goes back to the developer list there; off it (a level that failed to load) to SELECT SCENARIO.
func escape() -> void:
	if walking and options_bar != null:
		# Not over the network room either (after a death the room is the way back)
		if not options_bar.is_open and not (player != null and player.window_open()) \
				and not (chat_room != null and is_instance_valid(chat_room) and chat_room.is_open()):
			open_options()
	elif app and dev:
		app.show_menu(true)
	elif app:
		app.show_front_end()


func open_options() -> void:
	if options_bar != null and not options_bar.is_open:
		options_bar.open_bar()


func open_screen_size() -> void:
	if screen_size_dialog != null:
		if hud_layer:
			hud_layer.visible = false   # capture S40: the Command Bar is gone while SCREEN SIZE is up
		screen_size_dialog.open_dialog()


## The options bar's OPTIONS (the old SCREEN SIZE button) opens MORE OPTIONS over play; its DONE goes back to play. The
## SCREEN SIZE dialog stays in the code (its size and resolution are MORE OPTIONS rows now).
var more_options: CanvasLayer = null


func open_more_options() -> void:
	if more_options == null:
		more_options = preload("res://scripts/options_screen.gd").new()
		add_child(more_options)
		more_options.closed.connect(_back_to_play)
		more_options.buttons[more_options.B.DONE]["tooltip"] = "Back to the game."
	# In single player MORE OPTIONS pauses like the options bar it came from (the bar closes under it, and the world
	# ran on behind the screen); a network game never pauses, original Esc keeps the running world
	more_options.pause_world = not Settings.original_esc_pause() and not net_game
	more_options.open_options(self)


## CONTROLS (code 0x1F481), from the options bar.
func open_controls() -> void:
	if controls_screen != null:
		controls_screen.open_controls(player)


func _back_to_play() -> void:
	if character_sheet != null and character_sheet.is_open():
		return   # a screen opened over the sheet closed: the sheet is still up (it took the pointer back)
	if hud_layer and walking:
		hud_layer.visible = not hud_hidden
	if walking and player_input != null and player_input.captured:   # cursor mode (E) keeps its pointer
		MouseMode.set_mode(Input.MOUSE_MODE_VISIBLE if player_input.cursor_held or player_input.cursor_mode() else Input.MOUSE_MODE_CAPTURED)


## Resolution: "high" = the modern render, "low" = the 3D view rendered at 480 lines and scaled up. FIELD OF VIEW
## (Settings.fov) is applied here too (it keeps its vertical angle at every window shape, Hor+). `win_size` stands in
## for the window's size (tests).
var shot_resolution := ""   # --resolution= (comparison shots, this run only)


func apply_screen(size: int, resolution: String, win_size := Vector2.ZERO) -> void:
	view_size = clampi(size, 1, 7)
	view_resolution = resolution
	view_fov = Settings.fov()
	var vp := get_viewport()
	if vp == null:
		return
	var win_now: Vector2 = win_size if win_size != Vector2.ZERO else vp.get_visible_rect().size
	var display := preload("res://scripts/display.gd")
	vp.scaling_3d_scale = display.scale_3d_for(resolution, win_now.y)
	vp.scaling_3d_mode = display.scaling_mode_for(resolution)   # 640x480: hard pixels
	if win_size == Vector2.ZERO:
		vp.msaa_3d = display.msaa_drawn(resolution)
	if player != null:
		player.cam.fov = camera_fov(view_fov, view_size, win_now)
		player.cam.set_meta("fov_original", camera_fov(0, view_size, win_now))   # weapon_view.gd keeps its place by it
	if _view_frame == null:
		_view_frame = CanvasLayer.new()
		_view_frame.layer = 4   # under the HUD
		for k in 4:
			var rect_n := ColorRect.new()
			rect_n.color = Color.BLACK
			rect_n.mouse_filter = Control.MOUSE_FILTER_IGNORE
			_view_frame.add_child(rect_n)
		add_child(_view_frame)
		vp.size_changed.connect(func() -> void: apply_screen(view_size, view_resolution))
	var win := vp.get_visible_rect().size
	var r := view_rect(win)
	var parts := [Rect2(0, 0, win.x, r.position.y), Rect2(0, r.end.y, win.x, win.y - r.end.y),
		Rect2(0, r.position.y, r.position.x, r.size.y), Rect2(r.end.x, r.position.y, win.x - r.end.x, r.size.y)]
	for k in 4:
		var c: ColorRect = _view_frame.get_child(k)
		c.position = parts[k].position
		c.size = parts[k].size
	_view_frame.visible = view_size < 7


static func view_fraction(size: int) -> Vector2:
	if size >= 7:
		return Vector2.ONE
	return Vector2((320.0 + 45.0 * size) / 640.0, (240.0 + 34.0 * size) / 480.0)


const FOV_V_MAX := 130.0   # 150 at 16:9 = 129.0 vertical: every row value stays distinct, a hand-edited one can't break the view


## The player camera's vertical fov (Godot's, KEEP_HEIGHT) for FIELD OF VIEW `fov_h` (0 = the original's: PC.FOV_V_DEG
## over the SCREEN SIZE view, so a wider window shows more at the sides; else the horizontal degrees across the view
## at 16:9, Hor+: the view's vertical angle is the one a 16:9 view gets at `fov_h`, kept at every window shape, so a
## 4:3 window sees less at the sides and a 21:9 or 32:9 ultrawide more, without stretching). The view's vertical is
## clamped to FOV_V_MAX. The camera draws the whole window; the frame covers the rest, so the view's half-height
## tangent is scaled by its share of the window (f.y). `win` is kept for callers (the vertical no longer needs it).
static func camera_fov(fov_h: int, size: int, win: Vector2) -> float:
	var f := view_fraction(size)
	if fov_h <= 0 or win.x <= 0.0 or win.y <= 0.0:
		return rad_to_deg(2.0 * atan(tan(deg_to_rad(PC.FOV_V_DEG) / 2.0) / f.y))
	var half_v := tan(deg_to_rad(minf(view_v_deg(fov_h), FOV_V_MAX)) / 2.0)   # the view's own half-height tangent
	return rad_to_deg(2.0 * atan(half_v / f.y))


## The vertical angle of a 16:9 view `fov_h` degrees across (unclamped).
static func view_v_deg(fov_h: float) -> float:
	return rad_to_deg(2.0 * atan(tan(deg_to_rad(fov_h) / 2.0) * 9.0 / 16.0))


func view_rect(win: Vector2) -> Rect2:
	var f := view_fraction(view_size)
	var sz := (win * f).round()
	return Rect2(((win - sz) / 2.0).round(), sz)


## The character sheet and the automap: CHAR. SHEET / AUTOMAP actions, Command Bar buttons. The stub page is left for
## nothing here any more.
func open_stub_page(kind: String) -> void:
	if kind == "automap":
		open_automap()
		return
	if kind == "sheet":
		open_sheet()
		return
	if stub_page != null and not stub_page.visible:
		stub_page.open(kind)


## The character sheet in normal mode (0x558DC with argument 0): F9 (CHAR. SHEET) and the Command Bar portrait
## (hotspot 0 of 0xED838). Closing it returns to play.
func open_sheet() -> bool:
	if not walking or player == null:
		return false
	_make_sheet()
	if character_sheet.is_open():
		return false
	character_sheet.open(player)
	return true


func _make_sheet() -> void:
	if character_sheet == null:
		character_sheet = CharacterSheet.new()
		character_sheet.level = self
		add_child(character_sheet)
		player.character_sheet = character_sheet
		character_sheet.closed.connect(_back_to_play)


## The automap (0x57415): the AUTOMAP action, the Command Bar's button, and the character sheet's AUTOMAP pill
## (0x56141; the sheet calls this, and reopens itself on `automap_screen.closed`). False, and nothing shown,
## where the current file has no map.
func open_automap() -> bool:
	if not walking or player == null:
		return false
	if automap_screen == null:
		automap_screen = AutomapScreen.new()
		add_child(automap_screen)
		player.automap_screen = automap_screen
		automap_screen.closed.connect(_back_to_play)
	automap_screen.others = automap_others()
	automap_screen.shows = func(f: Node) -> bool: return automap_others().any(func(o: Array) -> bool: return o[0] == f)
	return automap_screen.open_map(player)


## The other players the automap shows, by game type, colour and the own Detect Enemy.
func automap_others() -> Array:
	var out := []
	var net: Node = get_node_or_null("/root/Net")
	if net_world == null or net == null or not net.active():
		return out
	var type := int(net.settings.get("type", NetRules.Type.COOP))
	var detect := int(player.stats.get("flags", 0)) & Spells.F_DETECT_ENEMY != 0
	for f: Node in net_world.figure_list():
		var t := int(f.get("team"))
		if NetRules.automap_shows(type, net.my_team(), t, detect):
			out.append([f, AutomapScreen.WHITE if t == net.my_team() else AutomapScreen.NET_GREEN])
	return out


## Fog: modern (default) or the original's; saved. Ctrl+F7.
func toggle_fog() -> void:
	var on := not Settings.original_fog()
	Settings.set_original_fog(on)
	if lighting:
		lighting.set_original_fog(on)
	if level_sky:
		level_sky.set_original(on)
	if messages:
		messages.show_message("Fog: %s" % ("Original" if on else "Modern (no cut-off)"))


## Lighting: the original's (default) or modern Godot lighting (not original); saved. Ctrl+F9.
func toggle_lighting() -> void:
	var next_mode := "original" if lighting and lighting.mode == "modern" else "modern"
	Settings.set_lighting_mode(next_mode)
	set_lighting_mode(next_mode)
	if messages:
		messages.show_message("Lighting: %s" % ("Modern (not original)" if next_mode == "modern" else "Original"))


## The MORE OPTIONS screen (options_screen.gd) sets fog, lighting, atmosphere and the render resolution in
## Settings; this brings the level in line with them, quietly (the screen tells the player in its own box).
func apply_display_settings() -> void:
	var fog := Settings.original_fog()
	if lighting:
		if lighting.original_fog != fog:
			lighting.set_original_fog(fog)
		if lighting.atmosphere != Settings.atmosphere():
			lighting.set_atmosphere(Settings.atmosphere())
		if lighting.mode != Settings.lighting_mode():
			set_lighting_mode(Settings.lighting_mode())
	if level_sky:
		level_sky.set_original(fog)
	if view_resolution != Settings.resolution() or view_size != Settings.screen_size() or view_fov != Settings.fov():
		apply_screen(Settings.screen_size(), Settings.resolution())   # SCREEN SIZE is a MORE OPTIONS row
	preload("res://scripts/display.gd").apply_level(env)   # brightness, smooth textures
	get_viewport().size_changed.emit()   # HUD SIZE / TEXT SIZE: every 640x480 layer lays itself out again


## Atmosphere: Classic (the original) or Dark (opt-in, non-original); saved. Ctrl+F6.
func toggle_atmosphere() -> void:
	var next := "dark" if lighting and lighting.atmosphere == "classic" else "classic"
	Settings.set_atmosphere(next)
	if lighting:
		lighting.set_atmosphere(next)
	if messages:
		messages.show_message("Atmosphere: %s" % ("Dark (not original)" if next == "dark" else "Classic"))


func _process(_delta: float) -> void:
	if process_mode == Node.PROCESS_MODE_ALWAYS and get_tree().paused:
		# A network level runs under a menu's pause, but the tree's pause stops the physics server too, so the moving
		# floors' collisions stood still while they moved on. The physics runs on while the level does.
		PhysicsServer3D.set_active(true)
	if hud == null or cam == null:
		return
	var title := level_name
	var mk := ""
	if not markers.is_empty():
		mk = "   marker %d/%d (%s)" % [marker_idx + 1, markers.size(), markers[marker_idx]["kind"]]
	var cov: Dictionary = meta.get("texture_coverage", {})
	var tex := "textures %s" % ("on" if opt_textures else "off")
	if cov.get("faces", 0) > 0:
		tex += " (%.1f%% of faces)" % (100.0 * cov["textured"] / cov["faces"])
	var pos: Vector3 = player.global_position if walking and player else cam.position
	hud.text = "%s%s   [%s]\npos %.1f, %.1f, %.1f   heading %d°   speed %.1f m/s\nwire %s · cull %s · level lights %s · %s · %d fps" % [
		title, mk, "walking" if walking else "free-fly", pos.x, pos.y, pos.z,
		int(round(fposmod(-rad_to_deg(cam.yaw), 360.0))), cam.speed,
		"on" if opt_wire else "off", "on" if opt_cull else "off", "on" if opt_lights else "off",
		tex, Engine.get_frames_per_second()]


## Place the level's monsters as the game does at level start: a coded spawn is always its script's creature; an
## uncoded one appears with the level's chance, as one of the four creatures in the level's table. Only creature types
## in BUILT_CREATURES are placed for now.
var _talk_defaults := {}
var _activation := 1500
var rope_creature: Node = null   # code [0x16C238]: play 5's creature the rope moves


const NET_HEALTH_TYPE := 6
const NET_HEALTH := 120


## The random-creature row is indexed by the play number (0xE80A1), so a D or C map (play 4) uses the row
## of the campaign level played fourth; the exporter keyed the rows by campaign file only.
static func net_creature_table(play: int, own: Array) -> Array:
	var c: Variant = Data.read_json(Data.build_dir.path_join("levels/campaign.json"))
	if not (c is Dictionary) or not (c.get("play") is Dictionary):
		return own
	for file: String in c["play"]:
		if int(c["play"][file]) == play:
			var info: Variant = Data.read_json(Data.build_dir.path_join("monsters").path_join(file + ".json"))
			if info is Dictionary and not (info.get("table", []) as Array).is_empty():
				return info["table"]
	return own


## The last level has nine guards for network play only, each with the armour's whole set. Modern co-op loads the
## single-player layout but keeps one of them for each player, the building's three first, so a full game of eight can
## be armoured. Two records are short of a set nobody could complete: one gives the cuirass the pauldron's type (26),
## one has a plain pauldron. They are whole here.
const SET_GUARDS := [100102, 100103, 100104, 353, 350, 351, 352, 354, 355]


static func set_guards(play: int, count: int) -> Array:
	return SET_GUARDS.slice(0, count) if play == LevelScripts.LAST_PLAY else []


static func _whole_set(sp: Dictionary) -> Dictionary:
	var out := sp.duplicate(true)
	for l: Dictionary in out["loot"]:
		for n: Array in LevelScripts.LAST_ROOM_ARMOUR:
			if l.get("magic") != null and int(l["magic"]) == n[1]:
				l["type"] = n[0]
			elif l.get("magic") == null and l.get("type") != null and int(l["type"]) == n[0]:
				l["kind"] = "magic"
				l["magic"] = n[1]
	return out


func _spawn_monsters() -> void:
	DetectOverlay.range_units = DetectOverlay.RANGE
	var info: Variant = Data.read_json(Data.build_dir.path_join("monsters").path_join(level_name + ".json"))
	if int(meta.get("modkit", 0)) > 0:
		info = meta.get("monsters")   # 11: a modkit map carries its own spawns
	var defs: Variant = Data.read_json(Data.build_dir.path_join("monsters/creatures.json"))
	if not (info is Dictionary and defs is Array):
		return
	node_graph = NodeGraph.from_json(info.get("nodes", [])) if not info.get("nodes", []).is_empty() else null
	_talk_defaults = info.get("talk_defaults", {})
	_activation = int(info.get("activation", 1500))
	DetectOverlay.range_units = _activation
	level_rng.randomize()
	if loot_seed >= 0:
		level_rng.seed = loot_seed
	if not from_save.is_empty():
		return   # a load: the saved creatures are made by apply_save (code: 0x303FE skips 0x461BE)
	var table: Array = info.get("table", [])
	var roll := func(lo: int, hi: int) -> int: return level_rng.randi_range(lo, hi)
	var chance := int(info.get("chance", 100))
	if net_game:
		var net: Node = get_node_or_null("/root/Net")
		if net != null and not bool(net.settings.get("monsters", true)):
			return   # code (0x462B5): monsters off places none at all, coded spawns included
		# code (0x2636C): every spawn in network play; modern co-op scales the level's own by the players
		chance = NetCoopScript.spawn_chance(chance, maxi(net.players.size(), 1)) if coop_story() else 100
		spawn_chance_used = chance
		table = net_creature_table(play_number(), table)   # a D map plays as level 4 and takes row 4
	# The interiors' own spawn flats join the same list with the same rules (code: interiors load inside the level
	# load, 0x234A8, before the spawn pass 0x461BE); each creature keeps its interior as `zone` (0x4654E)
	var mp_only := {}   # code (0x25AB6): a spawn flat with STRU 122 = 1 is removed at load in single player
	for f: Dictionary in meta.get("flats", []):
		if LevelCollision.removed_here(f):   # STRU 122 = 0 instead in network play
			mp_only[int(f.get("id", -1))] = true
	var net_node: Node = get_node_or_null("/root/Net")
	var guards: Array = set_guards(play_number(), maxi(net_node.players.size(), 1)) if coop_story() and net_node != null else []
	for sp: Dictionary in info.get("spawns", []) + info.get("interior_spawns", []):
		if mp_only.has(int(sp.get("id", -1))):
			if not guards.has(int(sp.get("id", -1))):
				continue
			sp = _whole_set(sp)
		# code (0x462B5): an override (STRU 106) always spawns as its creature; a coded spawn always as its script's;
		# others by the level's chance from its table (SpawnOverride.creature_for)
		var kind := SpawnOverride.creature_for(sp, table, chance, roll)
		if kind < 0 and SpawnOverride.parse(sp.get("setting"))["present"]:
			var p0: Array = sp["pos"]
			print("spawn override %d: invalid creature at %s, not placed" % [int(sp.get("id", 0)), str(p0)])   # code 0xD6563
		if kind < 0 or not BUILT_CREATURES.has(kind) or kind >= (defs as Array).size():
			continue
		if not _preloaded.has(int(kind)):
			_preloaded[int(kind)] = SpriteBillboardScript.preload_frames(str(defs[int(kind)]["sprite_prefix"]))
		var m := Monster.new()
		m.setup(defs[int(kind)], sp, players, node_graph, int(info.get("activation", 1500)), level_rng.randi())
		if net_game and int(kind) == NET_HEALTH_TYPE and not coop_story():
			m.stats["wounds"] = NET_HEALTH   # code (0x46816): this creature type gets 120 health in network play
			m.stats["wounds_max"] = NET_HEALTH
		# code (0x584C6): the spawn's own script (STRU 108), else the level's default for the creature type
		m.talk_code = str(sp["code"]).to_upper() if sp.get("code") != null else str(_talk_defaults.get(str(int(kind)), ""))
		if net_game and not coop_story():
			m.talk_code = ""   # code (0x25A4C): a coded spawn loses its code-table entry in network play
		m.conversation = conversation
		if CreatureSpecials.apply_spawn(m, play_number(), str(sp["code"]) if sp.get("code") != null else ""):
			rope_creature = m   # code (0x4669F): [0x16C238], moved by the rope (level_scripts.gd)
		var p: Array = sp["pos"]
		m.place(monsters_root, Vector3(p[0], p[1], p[2]))
		m.roster_changed.connect(_queue_retarget)
	_retarget()


## A creature brought in by a conversation (SUMMON / MONSTERRALLY) at `at`; null for types not built yet.
func spawn_creature(type: int, at: Vector3) -> Node:
	if net_world != null and net_world.started and not net_world.is_host():
		return null   # the host makes every creature (a client's appear from its CREATURE_SPAWN)
	var defs: Variant = Data.read_json(Data.build_dir.path_join("monsters/creatures.json"))
	if not (defs is Array) or not BUILT_CREATURES.has(type) or type >= defs.size():
		return null
	if not _preloaded.has(type):
		_preloaded[type] = SpriteBillboardScript.preload_frames(str(defs[type]["sprite_prefix"]))
	var m := Monster.new()
	m.setup(defs[type], {"start_state": 9, "overrides": {}}, players, node_graph, _activation, level_rng.randi())
	m.zone = str(interiors.zone) if interiors else ""   # made where the player is (summons, SUMMON, MONSTERRALLY)
	m.talk_code = str(_talk_defaults.get(str(type), ""))
	m.conversation = conversation
	m.world_items = world_items
	m.place(monsters_root, at)
	m.roster_changed.connect(_queue_retarget)
	m.tree_exited.connect(_queue_retarget)
	_retarget()
	if net_world != null:
		net_world.creature_added.call_deferred(m)   # an id and the clients' mirror, once the caller set it up
	return m


## Monster Summoning (summoning.gd): a fresh creature of the type rolled from the level's table, on the
## caster's team, for `duration_ms`. Returns the message for the caster ("" when it came).
func summon(by: Node, duration_ms: int, roll: Callable) -> String:
	if net_world != null and net_world.started and not net_world.is_host():
		net_world.request_summon(duration_ms)   # the host decides; its answer comes as a message
		return ""
	if by.has_method("in_interior") and by.in_interior():
		return Summoning.CROWDED_MSG   # code (0x47BDB): [0x16C1AC], the current interior, not a mover
	var info: Variant = Data.read_json(Data.build_dir.path_join("monsters").path_join(level_name + ".json"))
	var table: Array = Summoning.table_for(info.get("table", []) if info is Dictionary else [], net_world != null)
	if table.size() < 4:
		return Summoning.NONE_MSG
	var type := Spells.summon_creature(table, roll)
	var actors: Array = players + monsters_root.get_children().filter(func(who: Node) -> bool: return "dead" in who and not who.dead and not who.frozen)
	var recent: Array = by.get("recent_positions") if by.get("recent_positions") is Array else []
	var at: Variant = Summoning.spot(by, actors, level_rng, recent)
	if at == null:
		return Summoning.NONE_MSG
	var m := spawn_creature(type, at)
	if m == null:
		return Summoning.NONE_MSG   # a creature type the port doesn't build yet
	m.team = int(by.get("team"))
	if _summon_own_side():
		_summon_side += 1
		m.team = SUMMON_SIDE + _summon_side   # in deathmatch it hunts every other player (monster_ai.gd)
	m.talk_code = ""   # a summon doesn't talk (assumed)
	m.summon_left_ms = float(duration_ms)
	if Summoning.one_per_caster(net_world != null):
		for old: Node in get_tree().get_nodes_in_group("summons"):
			if old != m and old.get_meta("summoner", 0) == by.get_instance_id() and not old.is_queued_for_deletion():
				old.remove_from_level()   # the caster's earlier summon leaves as at the end of its time
	m.set_meta("summoner", by.get_instance_id())
	m.add_to_group("summons")
	_retarget()
	return ""


## Not original: a summon dies with its summoner. Where the creature is the real one (the host, or single player; a
## client's is a mirror) it dies, as from a blow, once its summoner is dead or gone: the own player, a host's bot, or a
## person's figure (its UserDeath). Looked at every SUMMON_LOOK_S.
const SUMMON_LOOK_S := 0.25
var _summon_look := 0.0


func _summons_follow(delta: float) -> void:
	_summon_look += delta
	if _summon_look < SUMMON_LOOK_S:
		return
	_summon_look = 0.0
	for m: Node in get_tree().get_nodes_in_group("summons"):
		if m.is_queued_for_deletion() or bool(m.get("dead")) or bool(m.get("net_mirror")) or not m.has_method("die"):
			continue
		var by_id := int(m.get_meta("summoner", 0))
		if by_id == 0:
			continue
		var by: Object = instance_from_id(by_id)
		if by == null or not is_instance_valid(by) or (by as Node).is_queued_for_deletion() or bool(by.get("dead")):
			m.die()


## A summon fights its summoner's opponents. In team, flag and co-op games that is the other team (it takes its
## summoner's); in deathmatch every player is on team 0, so a summon there gets a side of its own and hunts every
## player but its summoner (monster_ai.gd skips the summoner) and their summons. PVP MAGIC original keeps team 0.
const SUMMON_SIDE := 1000


## A summon takes on whoever its summoner strikes, if that one is its summoner's opponent, and stays on them until they
## die or leave its range (monster_ai.gd focus). Called on the host for every blow that lands (player, figure and
## creature take_damage, and the blows the host relays between other players).
func note_strike(by: Variant, victim: Variant) -> void:
	if not (by is Node) or not (victim is Node) or not is_instance_valid(by) or not is_instance_valid(victim) or by == victim:
		return
	if net_flow == null or not net_flow.pvp_on("original_pvp_magic", Settings.original_pvp_magic()):
		return
	var bid: int = (by as Node).get_instance_id()
	for s: Node in get_tree().get_nodes_in_group("summons"):
		if s == victim or s.is_queued_for_deletion() or int(s.get_meta("summoner", 0)) != bid or s.get("ai") == null:
			continue
		if (victim as Node).get("team") != s.team and not bool((victim as Node).get("dead")):
			s.ai.focus = victim
var _summon_side := 0


func _summon_own_side() -> bool:
	var net: Node = get_node_or_null("/root/Net")
	if net_world == null or net == null or int(net.settings.get("type", NetRules.Type.COOP)) != NetRules.Type.DEATHMATCH:
		return false
	return net_flow == null or net_flow.pvp_on("original_pvp_magic", Settings.original_pvp_magic())


## code (0x48476): a creature picks among the listed actors of any other team (monster_ai.gd `_pick_target`, the
## activation radius applied there). Each creature's candidates are the level's players and creatures not on its
## team: one shared list per team, rebuilt when the roster changes (spawn, summon, death, hiding, removal, PCTEAM),
## never per creature or per frame. With only team-8 creatures about, their list is just the players.
func _retarget() -> void:
	_retarget_queued = false
	if not is_inside_tree() or monsters_root == null:
		return
	var by_team := {}
	var everyone: Array = players if net_world == null else players + net_world.target_list()   # remote players too (8-bots: bot bodies)
	everyone = everyone.filter(func(p: Variant) -> bool: return is_instance_valid(p) and not (p as Node).has_meta("absent"))   # a dedicated host's own player
	for p: Node in everyone:
		if is_instance_valid(p):
			(by_team.get_or_add(int(p.get("team")), []) as Array).append(p)
	var live: Array = []
	for m: Node in monsters_root.get_children():
		if not ("dead" in m) or m.is_queued_for_deletion() or m.dead:   # effects (blood) also live under monsters_root
			continue
		live.append(m)
		if m.visible and float(m.get("_hidden_ms")) <= 0.0:   # not TELEPORT_n-hidden ones
			(by_team.get_or_add(int(m.team), []) as Array).append(m)
	var others := {}
	for m: Node in live:
		var t := int(m.team)
		if not others.has(t):
			var list: Array = []
			for k: int in by_team:
				if k != t:
					list.append_array(by_team[k])
			others[t] = list
		m.targets = others[t]
		m.players = everyone


var _retarget_queued := false


## One refresh at the end of the frame however many changes asked for it.
func _queue_retarget() -> void:
	if _retarget_queued or not is_inside_tree() or is_queued_for_deletion():
		return
	_retarget_queued = true
	_retarget.call_deferred()


## The level's exit (code 0x268A1): jump.smk, then (plays 1-6, single player) the sheet in advance mode with the
## level's bonus (0x558DC: the Wounds rise, the refills), then app.advance_from (the play number + 1, the class save,
## the next level in play order with the same player). One pass only: a second exit trigger while the video, the sheet
## or the save is under way does nothing.
var _advancing := false
const JUMP_SKIP_GRACE_MS := 600.0


func advance_level() -> void:
	if net_flow != null and not net_flow.advancing:
		net_flow.finish_level()   # LevelAdvance to everyone first (0x68399); it comes back here
		return
	if _advancing or not can_advance(play_number()):
		return
	if not (app and app.has_method("advance_from") and player) or get_node_or_null("video"):
		return
	_advancing = true
	if dedicated_host():
		_after_video.call_deferred()   # nobody watches jump.smk on a dedicated server
		return
	var vp := VideoPlayerScript.new()   # code: jump.smk on every advance
	vp.name = "video"
	# A click already on its way (a swing or a use as the exit is reached) skipped the 3 s video in its first frame;
	# as REPLAY INTRO's, clicks wait out a short grace
	vp.skip_grace_ms = JUMP_SKIP_GRACE_MS
	add_child(vp)
	vp.finished.connect(func() -> void: _after_video.call_deferred())
	vp.play.call_deferred("JUMP")


## In network play the tally comes between the video and the sheet.
func _after_video() -> void:
	if net_flow != null:
		net_flow.show_tally(_after_jump)
	else:
		_after_jump()


## After jump.smk (0x2697F): the sheet when Advancement.wants_sheet, else straight on. Port guards: a level outside the
## campaign (play_number() counts it as 1) has no next file, so advance_from would do nothing: nothing happens here
## either (no Wounds rise, no sheet, no save), and the exit can trigger again. A menus.json without the "sheet" block
## (an older export) has no sheet to show (no Exit button, no Esc): the advance runs without it (the Wounds
## rise, the pool back to the build points) and the level goes on.
func _after_jump() -> void:
	var n := play_number()
	if not in_campaign():
		_advancing = false
		return
	if not Advancement.wants_sheet(n, false) or player == null or dedicated_host():   # no sheet without a player
		app.advance_from(self)
		if is_instance_valid(self) and app.get("current") == self:
			_advancing = false   # advance_from went nowhere
		return
	player.end_level()
	var s := Advancement.open(player.stats, n)
	var sm := CharacterSheet.meta()
	if not (sm.get("tables") is Dictionary) or (sm["tables"] as Dictionary).is_empty():
		push_warning("menus.json has no character sheet: re-run the export (python -m bsre.refresh <game dir>); the level end goes on without it")
		Advancement.close(s, player.stats)
		app.advance_from(self)
		return
	_make_sheet()
	if character_sheet.is_open():
		character_sheet.close()   # (defensive) a normal-mode sheet left open: closed before the advance one opens
	character_sheet.closed.connect(func() -> void: app.advance_from.call_deferred(self), CONNECT_ONE_SHOT)
	character_sheet.open(player, "advance", s)


## This level runs on a dedicated server (no player of its own).
func dedicated_host() -> bool:
	var net: Node = get_node_or_null("/root/Net")
	return net_game and net != null and net.get("dedicated") == true and net.is_host()


## The level's file is in the campaign with a next file after it (what advance_from needs to go on).
func in_campaign() -> bool:
	var c: Variant = Data.read_json(Data.build_dir.path_join("levels/campaign.json"))
	if not (c is Dictionary) or not (c.get("files") is Array):
		return false
	var files: Array = c["files"]
	var i := files.find(str(level_name).to_upper())
	return i >= 0 and i + 1 < files.size()


## code (0x268A1): the advance does nothing from play number 7 up (the last file's play number is 8); the campaign is
## linear by play number (no level-to-level links in the data).
static func can_advance(play: int) -> bool:
	return play >= 1 and play < 7


## An end of the session (death, a conversation's ENDFRAME, a scripted ending): its screen, then the menu.
func show_ending(_kind: String, record: int) -> void:
	if get_node_or_null("ending"):
		return
	_ally_voice.stop()   # never over the ending
	# another player's ending (or one under a menu that doesn't pause) finds this player's menus open: the video plays alone
	NetFlowScript.close_level_menus(self)
	if chat_bar != null and is_instance_valid(chat_bar) and chat_bar.visible:
		chat_bar.close()
	if chat_room != null and is_instance_valid(chat_room) and chat_room.is_open():
		chat_room.close_room()
	if net_coop != null:
		net_coop.ending(_kind, record)   # every player sees the session's ending
	if net_game:
		process_mode = Node.PROCESS_MODE_INHERIT   # the world stops under this player's ending
	TalkFlagsScript.session().reset()   # code: 0x43CFD
	Sound.stop_music()   # code (0x1C0A6 from 0x12A5C): the death and end paths stop the CD
	var es := EndingScreen.new()
	es.name = "ending"
	add_child(es)
	var text: String = level_text.record(record) if level_text and record >= 0 else ""
	# code: death and ENDFRAME play chop2.smk under the record; the scripted failure ending plays anchors.smk
	es.open(record, text, level_text.macros(player) if level_text and player else {}, _ending_clip(_kind))
	get_tree().paused = true
	MouseMode.set_mode(Input.MOUSE_MODE_VISIBLE)
	# After the screen, the start-up sequence (the intro, then SELECT SCENARIO), never the developer list (the click
	# led to the asset viewer). The original restarts to its menu (rep.dat).
	es.finished.connect(func() -> void:
		get_tree().paused = false
		_leave_net_game()   # a co-op game's ending ends this player's session (the intro, as in single player)
		if app and app.has_method("play_intro"):
			app.play_intro.call_deferred())


func _leave_net_game() -> void:
	var net: Node = get_node_or_null("/root/Net")
	if not net_game or net == null:
		return
	if net.ended.is_connected(_on_net_ended):
		net.ended.disconnect(_on_net_ended)
	if net.active():
		if coop_story():
			store_personal(play_number(), level_name)   # drop-out keeps the character as it left
		net.leave()


## This player's character into its personal save (PERSONAL SAVES; a no-op in original mode or for a character the
## CharacterMaker didn't make). `play` / `file` = the level it reached; a network game's score with it.
func store_personal(play: int, file: String) -> String:
	if player == null or bool(player.get("dead")):
		return ""
	var extra := {}
	var net: Node = get_node_or_null("/root/Net")
	if net_game and net != null and net.active():
		var me: Dictionary = net.players.get(net.my_slot, {})
		extra = {"score": int(me.get("score", 0)), "kills": int(me.get("kills", 0))}
	return PersonalSaveScript.store(player, play, file, extra)


## The video under an ending: the scripted failure plays anchors.smk; the final rule's ending the video by the player's
## sex (0x130B1: [0x1703B6] set -> the first name, else the second; names from level_flow.json); death and ENDFRAME
## chop2.smk.
func _ending_clip(kind: String) -> String:
	match kind:
		"failure":
			return "ANCHORS"
		"final":
			var v: Dictionary = CreatureSpecials.flow().get("final_videos", {})
			return str(v.get("F" if player and player.sex() == "F" else "M", ""))
	return "CHOP2"


## The level's number in the campaign's play order (code 0xDA43A; build/levels/campaign.json), which every per-level
## table uses; levels outside the campaign count as 1. Water (water.gd): the level's own height (0x26481: the WATR
## chunk gated by the play number and the LEVELS.TXT flag) is the global one; interiors.gd swaps in a door record's
## while inside.
func _setup_water() -> void:
	var row: Dictionary = Water.level_rows().get(level_name.to_upper(), {})
	Water.play = play_number()
	Water.main_level = Water.effective_level(play_number(), int(row.get("watr", Water.NONE)), str(row.get("flag", "N")))
	Water.tint = Color(0, 0, 0, 0)
	if int(meta.get("modkit", 0)) > 0:
		Water.main_level = int(meta.get("water", Water.NONE))   # R11-26: a modkit map's own height (its LEVELS.TXT row)
		Water.tint = Water.parse_tint(str(meta.get("water_color", "")))   # the map's water in its own colour
	Water.level = Water.main_level
	Water.owner_id = get_instance_id()


func water_level() -> int:
	return Water.level


func play_number() -> int:
	if play_override > 0:
		return play_override   # the network game's play number
	var c: Variant = Data.read_json(Data.build_dir.path_join("levels/campaign.json"))
	return int(c.get("play", {}).get(level_name.to_upper(), 1)) if c is Dictionary else 1


## Static level data (geometry, flats, STRU tables) is rebuilt by the level loader, never saved.
func save_state() -> Dictionary:
	var mons := []
	for m: Node in monsters_root.get_children():
		if "ai" in m and m.has_method("snapshot") and not m.is_queued_for_deletion():
			mons.append(m.snapshot())
	var talkers := {}
	for t: Node in _talkers():
		talkers[int(t.spawn.get("id", -1))] = t.snapshot()
	var s := {"interiors": interiors.snapshot(), "machinery": machinery.snapshot(),
		"level_scripts": level_scripts.snapshot(), "talk_flags": TalkFlagsScript.session().snapshot(),
		"world_items": world_items.snapshot(), "monsters": mons, "talkers": talkers, "sigils": sigils.snapshot(),
		"vehicles": vehicles.snapshot()}
	if player != null:
		s["player"] = player.snapshot()
	if messages != null:
		s["messages"] = messages.snapshot()
	if not coop_party.is_empty():
		s["coop"] = {"players": coop_party}   # every player's record (coop_save.gd)
	return {"level": level_name, "play": play_number(), "zone": interiors.zone, "state": s}


## The flats with movers (machinery.attach_flat) carry their sprite, talker and coded-flat node when they move.
func _attach_flat_movers() -> void:
	for id: int in machinery.machines:
		if machinery.machines[id]["mesh"] != null:
			continue
		var nodes := []
		for mi: Node in lighting.flats:
			if mi.has_meta("flat_id") and int(mi.get_meta("flat_id")) == id:
				nodes.append(mi)
		for t: Node in _talkers():
			if int(t.spawn.get("id", -1)) == id:
				nodes.append(t)
				nodes.append(t.body)
		for c: Node in interiors.coded:
			if int(c.flat_id) == id:
				nodes.append(c)
		if not nodes.is_empty():
			machinery.attach_flat(id, nodes)


func _talkers() -> Array:
	return level_root.get_children().filter(func(n: Node) -> bool: return n.get_script() == ObjectTalker)


## The saved state on this freshly loaded level (LoadGame 0x303FE after the level load): the interior first (so the
## positions land in the right group of geometry), then the machinery, the level's rules, the talk flags, the world
## items, the creatures (made again from the save; the level's own placement is not used), the talking objects, the
## sigils, the vehicles, the player and the message lines.
func apply_save(d: Dictionary) -> void:
	var s: Dictionary = d.get("state", {})
	interiors.restore(s.get("interiors", {}))
	machinery.restore(s.get("machinery", {}))
	level_scripts.restore(s.get("level_scripts", {}))
	TalkFlagsScript.session().restore(s.get("talk_flags", {}))
	world_items.restore(s.get("world_items", {}))
	restore_monsters(s.get("monsters", []))
	var talkers: Dictionary = s.get("talkers", {})
	for t: Node in _talkers():
		var id := int(t.spawn.get("id", -1))
		if talkers.has(id):
			t.restore(talkers[id])
	sigils.restore(s.get("sigils", {}))
	vehicles.restore(s.get("vehicles", {}))   # before the player, who takes up a saved ride
	if player != null and s.get("player") is Dictionary:
		player.restore(s["player"])
		if player_input != null:
			player_input.set("intents", {})
	if messages != null and s.get("messages") is Dictionary:
		messages.restore(s["messages"])
	Items._next_uid = maxi(Items._next_uid, _max_uid(s) + 1)   # new items stay distinct from the loaded ones
	_retarget()


static func _max_uid(v: Variant) -> int:
	var m := 0
	if v is Dictionary:
		m = int(v.get("uid", 0)) if v.get("uid") is int else 0
		for k: Variant in v:
			m = maxi(m, _max_uid(v[k]))
	elif v is Array:
		for x: Variant in v:
			m = maxi(m, _max_uid(x))
	return m


## The creatures of a save, made again (0x2FC18 creates what the level file doesn't hold): every creature now in the
## level goes first.
func restore_monsters(list: Array) -> void:
	for m: Node in monsters_root.get_children():
		if "ai" in m:
			m.free()
	rope_creature = null
	var defs: Variant = Data.read_json(Data.build_dir.path_join("monsters/creatures.json"))
	if not (defs is Array):
		return
	for e: Dictionary in list:
		_restore_one(defs, e)
	if level_scripts:
		level_scripts.rope_creature = rope_creature
	if interiors:
		interiors.apply_zone_to_creatures()   # the loaded creatures wait or move by the restored zone
	_retarget()


func _restore_one(defs: Array, e: Dictionary) -> Node:
	var t := int(e.get("type", -1))
	if not BUILT_CREATURES.has(t) or t >= defs.size():
		return null
	if not _preloaded.has(t):
		_preloaded[t] = SpriteBillboardScript.preload_frames(str(defs[t]["sprite_prefix"]))
	var sp: Dictionary = e.get("spawn") if e.get("spawn") is Dictionary else {"start_state": 9, "overrides": {}}
	var m := Monster.new()
	m.setup(defs[t], sp, players, node_graph, _activation, level_rng.randi())
	m.conversation = conversation
	m.world_items = world_items
	if CreatureSpecials.apply_spawn(m, play_number(), str(sp["code"]) if sp.get("code") != null else ""):
		rope_creature = m
	m.restore(e)
	m.place(monsters_root, e.get("pos", Vector3.ZERO))
	m.restore_body(e)
	m.roster_changed.connect(_queue_retarget)
	if bool(e.get("summoned", false)):
		m.add_to_group("summons")
		m.tree_exited.connect(_queue_retarget)
	return m


## A creature the host made during play, as a mirror on this client (net_world.gd CREATURE_SPAWN).
func mirror_creature(e: Dictionary) -> Node:
	var defs: Variant = Data.read_json(Data.build_dir.path_join("monsters/creatures.json"))
	if not (defs is Array):
		return null
	var m := _restore_one(defs, e)
	if m != null and interiors:
		interiors.apply_zone_to_creatures()
	_queue_retarget()
	return m


func clear_monsters() -> void:
	for m in monsters_root.get_children():
		m.free()


## Single-player death (code, 0x13541): 2000 ms after the player dies the game plays chop2.smk and the
## session ends. The video isn't played yet (Smacker playback arrives with cutscenes); the session ends.
const DEATH_MS := 2000.0
var _dead_ms := -1.0
var death_fade: ColorRect = null   # the screen fades to black after dying


func _start_death_fade() -> void:
	var layer := CanvasLayer.new()
	layer.layer = 7   # over the 3D view, HUD and messages; under the death screen
	add_child(layer)
	death_fade = ColorRect.new()
	death_fade.color = Color(0, 0, 0, 0)
	death_fade.mouse_filter = Control.MOUSE_FILTER_IGNORE
	death_fade.set_anchors_preset(Control.PRESET_FULL_RECT)
	layer.add_child(death_fade)


var _mouse_carry_due := false


## The first play frame after an advance stops counting the mouse travel; MOUSE CARRY = Original applies it there as
## the original's first mouse look does (0x12CDE -> 0x3F3FA).
func _apply_mouse_carry() -> void:
	_mouse_carry_due = false
	if app == null or app.get("counting_mickeys") != true:
		return
	app.counting_mickeys = false
	if Settings.original_mouse_carry() and is_instance_valid(player):
		var turned := carried_turn(player.yaw, player.pitch, app.advance_mickeys, Settings.controls())
		player.yaw = turned.x
		player.pitch = turned.y
		player.rotation = Vector3(0, player.yaw, 0)
		player.cam.rotation = Vector3(player.pitch, 0, 0)
	app.advance_mickeys = Vector2.ZERO


func _physics_process(delta: float) -> void:
	if _mouse_carry_due:
		_apply_mouse_carry()
	if sigils and sigils.monsters_root == null:
		sigils.monsters_root = monsters_root   # read in place each frame (no per-frame array)
		sigils.actors = players
	if walking and player and not player.dead and node_graph:
		Sound.ambient_step(delta, node_graph.positions)   # code (0x1CDA5): ambient sounds at path nodes
	if walking and team_picture != null and not get_tree().paused:
		team_picture.poll()   # code (0x40E75): the play keys, every frame of play
	_summons_follow(delta)
	if player == null or not player.dead or not walking:
		return
	if net_flow != null:
		return   # no death video in network play; net_flow.gd opens the chat room
	if _dead_ms < 0.0:
		_dead_ms = 0.0
		_start_death_fade()
	_dead_ms += delta * 1000.0
	if death_fade:   # fade out while falling; none in original mode
		death_fade.color.a = 0.0 if Settings.original_death_view() else clampf(_dead_ms / DEATH_MS, 0.0, 1.0)
	if _dead_ms >= DEATH_MS:
		show_ending("death", 1058)   # code (0x135D2): the death screen with record 1058, then the menu
		_dead_ms = -1e9


## An item for a comparison shot from a doll stem ("hlmt506", "wpns601", "pnts108"): its template and that stem.
func _shot_item(stem: String) -> Dictionary:
	var kinds := {"hlmt": 24, "brst": 25, "pldn": 26, "grev": 27, "boot": 28, "gaun": 29}
	var t := Items.CLOTHES
	if stem.begins_with("wpns"):
		t = int(stem.substr(4)) - 600
	elif kinds.has(stem.left(4)):
		t = kinds[stem.left(4)]
	var it := Items.make(t, 1, int(stem.right(1)) % 4)
	it["stem"] = stem
	return it


## code (0x526B1): a "stuff" marker becomes a sack or chest with the level's random loot, or nothing.
func roll_stuff(loot_rng: RandomNumberGenerator) -> void:
	for f: Dictionary in meta.get("flats", []):
		if str(f.get("file", "")).to_lower() == "stuff" and f.get("pos") != null:
			var fp: Array = f["pos"]
			world_items.zone = str(f.get("zone", ""))   # an interior's marker makes that interior's container
			world_items.random_container(Vector3(fp[0], fp[1], fp[2]), play_number(), loot_rng)
	world_items.zone = ""


## code (0x25553-0x255F6): on levels 7 and 8 two figures stand on one spot and the player's sex picks the one drawn: a
## male player's level hides "josian", a female player's "vatasha" (object +0x14 bit 1).
const PAIR_LEVELS := [7, 8]


static func pair_flats(flats: Array, play: int, sex: String) -> Array:
	if not play in PAIR_LEVELS:
		return flats
	var hidden := "vatasha" if sex == "F" else "josian"
	return flats.filter(func(f: Dictionary) -> bool: return not str(f.get("file", "")).to_lower().begins_with(hidden))


## This machine's player's sex while the level loads (a saved game set it before: app.gd load_save).
func _own_sex() -> String:
	if app and app.get("carry") is Dictionary and app.carry.get("stats") is Dictionary:
		return str(app.carry["stats"].get("sex", "M"))
	return Items.player_sex


## The ally's line of the last talk (level_scripts.gd ally_calls): her voice, on the dialogue volume, and a message line.
const ALLY_SCRIPT := "JM2"
const ALLY_LINE := "JM2A21"
var _ally_voice := AudioStreamPlayer.new()


func _ally_calls() -> void:
	var engine: Variant = conversation.engine
	var script: Dictionary = engine.scripts.get(ALLY_SCRIPT, {}) if engine != null else {}
	for row: Dictionary in script.get("lines", []):
		if str(row.get("say", "")) != ALLY_LINE:
			continue
		var text := str(row.get("text", ""))
		text = text.substr(text.find("]") + 1).strip_edges()
		player.message.emit("%s: %s" % [str(script.get("name", "")).strip_edges(), text])
		break
	var wav: String = ConversationScreen.voice_path(ALLY_LINE)
	var stream: AudioStreamWAV = Sound.load_wav(wav) if wav != "" else null
	if stream == null:
		return
	if _ally_voice.get_parent() == null:
		_ally_voice.name = "ally_voice"
		_ally_voice.bus = Sound.VOICE_BUS
		add_child(_ally_voice)
	_ally_voice.stream = stream
	_ally_voice.play()


func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE and is_instance_valid(_ally_voice) and _ally_voice.get_parent() == null:
		_ally_voice.free()
