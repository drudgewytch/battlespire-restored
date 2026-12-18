extends RefCounted
## The player's settings, saved in user://settings.cfg. Non-original options are labelled; the defaults are
## the original's behaviour.

const PATH := "user://settings.cfg"
const TEST_PATH := "user://settings_test.cfg"
static var path := PATH   # the file in use; test runs switch to their own (use_test_file)


static func _cfg() -> ConfigFile:
	var c := ConfigFile.new()
	c.load(path)
	return c


## Modern always; the setter is for tests. These were small fixes to the original's bugs and small presentation touches
## nobody would switch back, folded into the port: the getter is false (modern) for players whatever an old settings
## file saved, and set_X(v) only holds in memory for this run (tests and comparison shots still reach the original's
## code path, which stays). A fresh file (use_fresh_file) resets them.
const NO_ROW := [
	"original_magic_cape", "original_entry_point", "original_entry_facing", "original_sack_spot",
	"original_level_potions", "original_item_elements", "original_ally_casters", "original_coded_flats",
	"original_sigil_edge", "original_skill_groups", "original_bow_arrows", "original_detect_names", "original_swim_training", "original_swim_speed", "original_drops", "original_wedged", "original_mouse_carry",
	"original_talk_flags", "original_talk_data", "original_talk_reset", "original_level_points",
	"original_advance_steps", "original_character_sheet", "original_ctf", "original_switch_press",
	"original_machinery", "original_empty_sacks", "original_monster_sounds", "original_sound",
	"original_list_overflow", "original_hotkey_message", "original_help_keys", "original_figure_clip",
	"original_walk_anim", "original_mouse_steps", "original_chat_bar", "original_synch", "original_join_screens",
	"original_spell_cancel", "original_weapon_table", "original_combat_feel", "original_chase", "original_summon_fight", "original_message_repeat", "original_bare_speed", "original_floor_open", "original_chat_history",
	"original_ui_scaling", "original_swim_keys", "original_item_respawn", "original_pvp_magic", "original_pvp_bows",
	"original_pvp_items", "original_esc_pause", "original_talk_hostile", "original_victor_attack", "original_talk_greet", "original_arrow_model",
	"original_item_hints", "original_caster_aim", "original_spell_splash", "original_hit_range",
	"original_actor_spacing", "original_message_lines", "original_respawn_spot", "original_start_spots", "original_arena_music",
	"original_caster_elements", "original_race_text", "original_arrow_weight", "original_skill_cap",
	"original_lift_steps", "original_map_marker", "original_lift_call", "original_bookcase_flip", "original_load_bar",
	"original_mp_join", "original_low_steps", "original_exit_drop", "original_text_marks", "original_caster_melee", "original_caster_wards", "original_last_room", "original_dead_end", "original_anchor_count", "original_equip_rules", "original_bag_tabs", "original_missing_items", "original_keep_gate", "original_teleport_spot", "original_riddle_twin", "original_roof_potions",
	"original_blunt_skeleton", "original_metal_hit", "original_race_traits", "original_cursor_aim", "original_detect_compass", "original_vampiric_drain", "original_talk_personality"]
static var _no_row := {}


static func _no_row_get(key: String) -> bool:
	return bool(_no_row.get(key, false))


static func _no_row_set(key: String, on: bool) -> void:
	_no_row[key] = on


## Modern co-op's level list, coop_unlock.gd: the highest play number this machine has finished (app.gd advance_from,
## at each level's end). Kept in the settings file, so a test run keeps its own.
static func campaign_done() -> int:
	return int(_cfg().get_value("progress", "campaign_done", 0))


static func note_campaign_done(play: int) -> void:
	if play <= campaign_done():
		return
	var c := _cfg()
	c.set_value("progress", "campaign_done", play)
	c.save(path)


## Test runs read and write a fresh file of their own, so an aborted run can't leave the player's settings changed.
## The file is per process: every copy of the project shares the same user:// folder, and parallel test runs used to
## overwrite each other's settings mid-run (flaky Childguard / PIN / sound checks that passed alone).
static func use_test_file() -> void:
	use_fresh_file(test_path())


static func test_path() -> String:
	return "user://settings_test_%d.cfg" % OS.get_process_id()


## A fresh settings file of its own (tests, comparison shots); the player's is never touched.
static func use_fresh_file(p: String) -> void:
	path = p
	_spell_effects_cache = null
	_item_display_cache = null
	_auto_help = false   # tests and shots start with auto help off
	help_override = null
	_captions = null
	_original_vehicles = null
	_original_time_limit = null
	_original_coop = null
	_coop_pause = null
	_original_creation_elements = null
	_original_sneak_view = null
	_original_stealth_backstab = null
	_port_tooltips = null
	_controls_cache = null
	_facing_line_cache = null
	_childguard_cache = null
	_death_view_cache = null
	_original_effect_icons = null
	_original_quick_move = null
	_original_text_panel = null
	_original_water_look = null
	_original_last_music = null
	_m9.clear()
	_no_row.clear()
	load("res://scripts/sharp_ui.gd").refresh()
	if FileAccess.file_exists(p):
		DirAccess.remove_absolute(p)


## "classic" (the original's lighting, default) or "dark" (opt-in, non-original).
static func atmosphere() -> String:
	return str(_cfg().get_value("visual", "atmosphere", "classic"))


static func set_atmosphere(name: String) -> void:
	var c := _cfg()
	c.set_value("visual", "atmosphere", name)
	c.save(path)


## Fog: modern by default: nothing is cut off at any distance and a soft haze builds over twice the original's
## distance.
const DEFAULT_ORIGINAL_FOG := false


static func original_fog() -> bool:
	return bool(_cfg().get_value("visual", "original_fog", DEFAULT_ORIGINAL_FOG))


static func set_original_fog(on: bool) -> void:
	var c := _cfg()
	c.set_value("visual", "original_fog", on)
	c.save(path)


## Spell effects: Invisibility, Shadow, Chameleon and Running work by default (a bug fix: GAME.EXE sets them and never
## reads them). True = "original mode": they do nothing, as in GAME.EXE.
const DEFAULT_ORIGINAL_SPELL_EFFECTS := false


static var _spell_effects_cache: Variant = null   # read every frame by the AI: kept in memory


static func original_spell_effects() -> bool:
	if _spell_effects_cache == null:
		_spell_effects_cache = bool(_cfg().get_value("gameplay", "original_spell_effects", DEFAULT_ORIGINAL_SPELL_EFFECTS))
	return bool(_spell_effects_cache)


static func set_original_spell_effects(on: bool) -> void:
	_spell_effects_cache = on
	var c := _cfg()
	c.set_value("gameplay", "original_spell_effects", on)
	c.save(path)


## Item display: magic item labels show their remaining charges by default (modern presentation; GAME.EXE's label
## 0x4F37D never reads them). True = "original mode": hidden.
const DEFAULT_ORIGINAL_ITEM_DISPLAY := false


static var _item_display_cache: Variant = null   # read by every label draw: kept in memory


static func original_item_display() -> bool:
	if _item_display_cache == null:
		_item_display_cache = bool(_cfg().get_value("gameplay", "original_item_display", DEFAULT_ORIGINAL_ITEM_DISPLAY))
	return bool(_item_display_cache)


static func set_original_item_display(on: bool) -> void:
	_item_display_cache = on
	var c := _cfg()
	c.set_value("gameplay", "original_item_display", on)
	c.save(path)


## Lighting: "original" (the original's per-pixel light loop and haze tables) or "modern" (Godot's own lights, lit
## materials and fog; not original). F9 toggles it.
const DEFAULT_LIGHTING_MODE := "original"


static func lighting_mode() -> String:
	var m := str(_cfg().get_value("visual", "lighting_mode", DEFAULT_LIGHTING_MODE))
	return m if m in ["original", "modern"] else DEFAULT_LIGHTING_MODE


static func set_lighting_mode(mode: String) -> void:
	var c := _cfg()
	c.set_value("visual", "lighting_mode", mode)
	c.save(path)


## Sound: effects and music volume 0-127, both 127 by default (code: 0xDA404 / 0xDA400). Music at 10 or below is
## stopped (code).
const DEFAULT_EFFECTS_VOLUME := 127
const DEFAULT_MUSIC_VOLUME := 127


static func effects_volume() -> int:
	return int(_cfg().get_value("sound", "effects_volume", DEFAULT_EFFECTS_VOLUME))


static func set_effects_volume(v: int) -> void:
	var c := _cfg()
	c.set_value("sound", "effects_volume", clampi(v, 0, 127))
	c.save(path)


## the creatures' cries, as a share of the effects volume, and the spoken dialogue, 0-127
## (not original: one volume for all sounds).
static func creature_volume() -> int:
	return int(_cfg().get_value("sound", "creature_volume", 127))


static func set_creature_volume(v: int) -> void:
	var c := _cfg()
	c.set_value("sound", "creature_volume", clampi(v, 0, 127))
	c.save(path)


static func dialogue_volume() -> int:
	return int(_cfg().get_value("sound", "dialogue_volume", 127))


static func set_dialogue_volume(v: int) -> void:
	var c := _cfg()
	c.set_value("sound", "dialogue_volume", clampi(v, 0, 127))
	c.save(path)


static func music_volume() -> int:
	return int(_cfg().get_value("sound", "music_volume", DEFAULT_MUSIC_VOLUME))


static func set_music_volume(v: int) -> void:
	var c := _cfg()
	c.set_value("sound", "music_volume", clampi(v, 0, 127))
	c.save(path)


## Machinery: modern by default: looping decorations that nothing can start in the original (a "C" controller on an
## object with no trigger controller and no LINK pointing at it: the L5 windmill sails and bells) run from level load.
## Original mode keeps them still (GAME.EXE never starts them). Cached: the level reads it once at load. modern
## also reads a flat mover written as a target spot as one (the last level's fourth image); original adds it as a move,
## as GAME.EXE does.
const DEFAULT_ORIGINAL_MACHINERY := false


## Help pages pop up by themselves the first time a screen opens, as in the original. on by default (reversing the
## call, when they waited for each screen's "?"). A preference: both modes on.
const DEFAULT_AUTO_HELP := true


static var _auto_help: Variant = null


## Repetitive sounds vary slightly; original mode plays them identically. Also: a hazard floor's hurt cries at most one
## per 0.6 s (player.gd).


## Modern always; the setter is for tests.
static func original_sound() -> bool: return _no_row_get("original_sound")
static func set_original_sound(on: bool) -> void: _no_row_set("original_sound", on)
## A network game's message line shows the newest 6 lines (the chat and kill lines covered most of the view). Original:
## the code's 16 slots, a new line dropped while they are full (0x1D211).
static func original_message_lines() -> bool: return _no_row_get("original_message_lines")
static func set_original_message_lines(on: bool) -> void: _no_row_set("original_message_lines", on)
## In a deathmatch, team or flag game a respawn takes the spot farthest from the living enemies (net_flow.gd /
## bot_manager.gd respawn_spot). Original: the restart search round the death (0x5DC9B), which put a player back beside
## the one who had just killed them.
static func original_respawn_spot() -> bool: return _no_row_get("original_respawn_spot")
static func set_original_respawn_spot(on: bool) -> void: _no_row_set("original_respawn_spot", on)
## In deathmatch, team and flag games the start markers are shuffled each match (level_viewer.gd net_start_spot);
## original: slot order, the same marker every match.
static func original_start_spots() -> bool: return _no_row_get("original_start_spots")
static func set_original_start_spots(on: bool) -> void: _no_row_set("original_start_spots", on)
## Deathmatch, team and flag games play the CD's tracks in a random order (level_viewer.gd
## start_music); original: track 5 over and over on every arena (play number 4).
static func original_arena_music() -> bool: return _no_row_get("original_arena_music")
static func set_original_arena_music(on: bool) -> void: _no_row_set("original_arena_music", on)


static func auto_help() -> bool:
	if _auto_help == null:
		_auto_help = bool(_cfg().get_value("visual", "auto_help", DEFAULT_AUTO_HELP))
	return _auto_help


static func set_auto_help(on: bool) -> void:
	var c := _cfg()
	if on and not auto_help():
		c.set_value("visual", "help_epoch", help_epoch() + 1)   # off -> on: every page counts as unseen again
	c.set_value("visual", "auto_help", on)
	c.save(path)
	_auto_help = on


## Each time AUTO HELP goes from off to on the epoch goes up, and a character whose help_seen was kept under another
## epoch starts over (HelpPage.queue_auto), so pages shown, or marked by the "?", while it was off pop up again. A file
## saved with AUTO HELP set before the epoch existed (the maintainer turned it on by hand) counts as epoch 1, so its
## characters start over once.
static func help_epoch() -> int:
	var c := _cfg()
	return int(c.get_value("visual", "help_epoch", 1 if c.has_section_key("visual", "auto_help") else 0))


## The help pages' wording (no row): the original's painted pages when every ALL ORIGINAL / ALL MODERN switch is
## original (OptionsList.mode_of_all, the check behind those buttons), else the modern re-lettered pages (help_text.gd;
## rebound keys are painted over in both, help_keys.gd). Read at each page shown, so it follows the switches at once.
## help_override: tests and shots (true / false; null = from the switches).
static var help_override: Variant = null


static func help_pages_original() -> bool:
	if help_override != null:
		return bool(help_override)
	return str(load("res://scripts/options_list.gd").mode_of_all()) == "original"


## Modern always; the setter is for tests.
static func original_machinery() -> bool: return _no_row_get("original_machinery")
static func set_original_machinery(on: bool) -> void: _no_row_set("original_machinery", on)


## Switch press (not original): a used wall switch sinks a little into its mount and springs back (level_machinery.gd
## `_press`). GAME.EXE never moves a switch (activation 0x4BD7E only plays its STRU 121 sound for a use controller).
## True = the original's still switch. Read only when a switch is used.
const DEFAULT_ORIGINAL_SWITCH_PRESS := false


## Modern always; the setter is for tests.
static func original_switch_press() -> bool: return _no_row_get("original_switch_press")
static func set_original_switch_press(on: bool) -> void: _no_row_set("original_switch_press", on)


## Captions over the intro (on by default; the original asks at install, SPIRE.CFG `captions`). Cached: the video
## player reads it every frame.
const DEFAULT_CAPTIONS := true
static var _captions: Variant = null


static func captions() -> bool:
	if _captions == null:
		_captions = bool(_cfg().get_value("visual", "captions", DEFAULT_CAPTIONS))
	return _captions


static func set_captions(on: bool) -> void:
	var c := _cfg()
	c.set_value("visual", "captions", on)
	c.save(path)
	_captions = on


## Closing growl: a creature following the walking player at the edge of its reach flips chase <-> melee every few
## frames, and GAME.EXE plays the attack sound unconditionally on each entry to melee (0x44C8F / 0x446C6; the sound
## player has no per-source check, 0x1C227), so it repeats several times a second. Modern by default: one closing growl
## per engagement (monster_ai.gd). True = the original's.
const DEFAULT_ORIGINAL_MONSTER_SOUNDS := false


## Modern always; the setter is for tests.
static func original_monster_sounds() -> bool: return _no_row_get("original_monster_sounds")
static func set_original_monster_sounds(on: bool) -> void: _no_row_set("original_monster_sounds", on)


## Swimming training (bug fix): the 5 s tick trains Swimming when the footstep counter moved (0x40D00), and the
## footstep point only moves on a floor (0x4175F), so once a swimmer has gone 128 units off the floor the counter grows
## every frame and Swimming trains on every tick even floating still. Modern by default: in water the point follows the
## swimmer, so only real movement counts. True = the original's free training.
const DEFAULT_ORIGINAL_SWIM_TRAINING := false


## Modern always; the setter is for tests.
static func original_swim_training() -> bool: return _no_row_get("original_swim_training")
## Modern keys while in water: JUMP held swims up and SNEAK MODE held swims down, beside MOVE UP / DOWN (port; the
## original reads only MOVE UP / DOWN there).
static func original_swim_keys() -> bool: return _no_row_get("original_swim_keys")
static func set_original_swim_keys(on: bool) -> void: _no_row_set("original_swim_keys", on)
static func set_original_swim_training(on: bool) -> void: _no_row_set("original_swim_training", on)
## The forward speed in water (water.gd swim_speed): true = the code's flat Swimming bonus.
static func original_swim_speed() -> bool: return _no_row_get("original_swim_speed")
static func set_original_swim_speed(on: bool) -> void: _no_row_set("original_swim_speed", on)


## Vehicles: boarding a boat copies its raw heading word into the player's (0x4D8DD), which mirrors the view against
## the boat's course (the object angle sense is the player's mirrored), and the boats' rock steps every 50 ms
## (0x4DAA1), and a vehicle that starts touching something can never move. Modern by default: the view turns to the
## course, the rock is smooth and a move that doesn't press deeper is allowed. True = all as the original.
const DEFAULT_ORIGINAL_VEHICLES := false
static var _original_vehicles: Variant = null


static func original_vehicles() -> bool:
	if _original_vehicles == null:
		_original_vehicles = bool(_cfg().get_value("gameplay", "original_vehicles", DEFAULT_ORIGINAL_VEHICLES))
	return _original_vehicles


static func set_original_vehicles(on: bool) -> void:
	var c := _cfg()
	c.set_value("gameplay", "original_vehicles", on)
	c.save(path)
	_original_vehicles = on


## The chat bar: the original's Esc only sets a flag the bar never reads, so only Enter closes it (0x16854). Modern by
## default: Esc closes it without sending. True = the original.
const DEFAULT_ORIGINAL_CHAT_BAR := false


## The 2D screens drawn with sharp bilinear scaling (sharp_ui.gd: even strokes at a non-whole scale); original = each
## texel snapped to the nearest screen pixel.
static func original_ui_scaling() -> bool: return _no_row_get("original_ui_scaling")
static func set_original_ui_scaling(on: bool) -> void:
	_no_row_set("original_ui_scaling", on)
	load("res://scripts/sharp_ui.gd").refresh()


## Modern always; the setter is for tests.
static func original_chat_bar() -> bool: return _no_row_get("original_chat_bar")
static func set_original_chat_bar(on: bool) -> void: _no_row_set("original_chat_bar", on)
## Esc's options bar pauses a single-player game (the manual's "ESC freezes time"); original: it never pauses (code
## 0x2EA56). The setter is for tests.
static func original_esc_pause() -> bool: return _no_row_get("original_esc_pause")
## The setter is for tests.
static func original_load_bar() -> bool: return _no_row_get("original_load_bar")
## A deathmatch or team game this machine hosts takes players after the start when DROP-IN is on; original: joining
## closes at the start (0x651AC). Unlike the other no-row switches it follows ALL ORIGINAL / ALL MODERN
## (options_list.gd set_all keeps it in the file under its own key); the setter is for tests and holds in memory only.
## The host's value is the game's (`original_mp_join` in its settings).
static func original_mp_join() -> bool:
	if _no_row.has("original_mp_join"):
		return bool(_no_row["original_mp_join"])
	return bool(_cfg().get_value("network", "all_original_mp_join", false))
static func set_original_mp_join(on: bool) -> void: _no_row_set("original_mp_join", on)
## ALL ORIGINAL / ALL MODERN's hold on the original MP join rule (options_list.gd set_all).
static func set_all_original_mp_join(on: bool) -> void:
	var c := _cfg()
	c.set_value("network", "all_original_mp_join", on)
	c.save(path)
static func set_original_load_bar(on: bool) -> void: _no_row_set("original_load_bar", on)
static func set_original_esc_pause(on: bool) -> void: _no_row_set("original_esc_pause", on)


## A network player who dies over a burning floor loses the keys and goal items it drops (0x603C6 never puts them down,
## so a co-op goal can become impossible): a bug, fixed by default (they go to the nearest floor that doesn't burn).
## True = the original's loss.
const DEFAULT_ORIGINAL_DROPS := false


## Modern always; the setter is for tests.
static func original_drops() -> bool: return _no_row_get("original_drops")
static func set_original_drops(on: bool) -> void: _no_row_set("original_drops", on)


## A stack of one arrow shows the single arrow (the flying arrow's model) on the floor and in the inventory. The
## original draws every item type with one model (the quiver: 0x5222F). True = the original's.
static func original_arrow_model() -> bool: return _no_row_get("original_arrow_model")
static func set_original_arrow_model(on: bool) -> void: _no_row_set("original_arrow_model", on)


## Its label's second line says so before the weight. The original shows the weight alone (0x4F8B8). True = the
## original's.
static func original_item_hints() -> bool: return _no_row_get("original_item_hints")
static func set_original_item_hints(on: bool) -> void: _no_row_set("original_item_hints", on)


## A creature caster aims at the target's feet from 50 units up (0x2770F), casts without testing the flight line (only
## the AI's level-height sight line), and a blast set off by a wall spares it only within 100 units (the
## complaints-list fix) while the blast reaches 192. Modern: it aims at the target's chest, casts at range only when
## the flight line is clear, and a wall blast spares any caster within the blast radius (monster_caster.gd,
## spell_projectile.gd). True = the original's. No menu row; the setter is for tests.
static func original_caster_aim() -> bool: return _no_row_get("original_caster_aim")
static func set_original_caster_aim(on: bool) -> void: _no_row_set("original_caster_aim", on)
## UESP glitches (the setters are for tests). True = the original's behaviour:
## - caster_elements: every creature but Fire / Frost Daedra rolls its spell's element rand(0..4) (0x478DD), even a
##   spell tied to one element (Poison). Modern: such a spell keeps its own element (monster_caster.gd).
static func original_caster_elements() -> bool: return _no_row_get("original_caster_elements")
static func set_original_caster_elements(on: bool) -> void: _no_row_set("original_caster_elements", on)
## - last_room: level 7's teleporter takes anyone, and the last talk's 3 s end in a fall with nothing to see. Modern: it
##   waits until the player carries what the fight needs, and the death shows who dealt it (level_scripts.gd).
static func original_last_room() -> bool: return _no_row_get("original_last_room")
static func set_original_last_room(on: bool) -> void: _no_row_set("original_last_room", on)
## - caster_wards: a creature's Cure Health, Spell Reflection, Resistance and Absorption go at its opponent, as any spell
##   of its list (0x47922-0x47950). Modern: the three wards go on itself and it casts no Cure Health (monster_caster.gd).
static func original_caster_wards() -> bool: return _no_row_get("original_caster_wards")
static func set_original_caster_wards(on: bool) -> void: _no_row_set("original_caster_wards", on)
## - race_text: the race screen's High Elf bonus text as GAME.EXE has it, naming a skill other than the one the bonus
##   goes to. Modern: the text names the skill that gets it (race_screen.gd).
static func original_race_text() -> bool: return _no_row_get("original_race_text")
static func set_original_race_text(on: bool) -> void: _no_row_set("original_race_text", on)
## - arrow_weight: arrows put straight on the bow slot skip the weight limit. Modern: as picking up (inventory).
static func original_arrow_weight() -> bool: return _no_row_get("original_arrow_weight")
static func set_original_arrow_weight(on: bool) -> void: _no_row_set("original_arrow_weight", on)
## - skill_cap: choosing a skill into a creation slot skips the governing-attribute cap. Modern: clamped to it.
static func original_skill_cap() -> bool: return _no_row_get("original_skill_cap")
static func set_original_skill_cap(on: bool) -> void: _no_row_set("original_skill_cap", on)
## - lift_steps: footsteps count a moving lift's own travel. Modern: only the player's own movement.
static func original_lift_steps() -> bool: return _no_row_get("original_lift_steps")
static func set_original_lift_steps(on: bool) -> void: _no_row_set("original_lift_steps", on)
## - map_marker: the automap's player marker by the original's conversion (automap.gd to_map).
static func original_map_marker() -> bool: return _no_row_get("original_map_marker")
static func set_original_map_marker(on: bool) -> void: _no_row_set("original_map_marker", on)
## - lift_call: the level 6 lift that can't be called from below.
static func original_lift_call() -> bool: return _no_row_get("original_lift_call")
static func set_original_lift_call(on: bool) -> void: _no_row_set("original_lift_call", on)
## - bookcase_flip: the two bookcase pictures drawn upside down.
static func original_bookcase_flip() -> bool: return _no_row_get("original_bookcase_flip")
static func set_original_bookcase_flip(on: bool) -> void: _no_row_set("original_bookcase_flip", on)
## A single-target spell at range that strikes a wall goes off as a 192-unit area in the original (0x2786F, 0x28CC6).
## Modern: it fizzles there (the burst and sound, no effect). True = the original's.
static func original_spell_splash() -> bool: return _no_row_get("original_spell_splash")
static func set_original_spell_splash(on: bool) -> void: _no_row_set("original_spell_splash", on)
## A spell hits the first actor whose feet are within 150 units of it, an arrow within 80 (0x2B502), so missiles hit
## well wide of the body. Modern: the missile must reach the actor's body (its radius and height, plus a small missile
## radius: spell_projectile.gd / arrow_projectile.gd, HitBody). True = the original's.
static func original_hit_range() -> bool: return _no_row_get("original_hit_range")
static func set_original_hit_range(on: bool) -> void: _no_row_set("original_hit_range", on)
## A creature's step is refused only within 40 units of another actor's feet (0x2B502, a 3D distance), so creatures
## overlap or stand on each other, and its floor probe starts 72 units up (0x2BC8A), so a step can snap onto a floor
## above. Modern: creatures keep their two body radii apart at overlapping heights, and a step never lands more than
## the step height above the feet except on a moving floor (monster.gd). True = the original's.
static func original_actor_spacing() -> bool: return _no_row_get("original_actor_spacing")
static func set_original_actor_spacing(on: bool) -> void: _no_row_set("original_actor_spacing", on)
## A low step under a low beam (Caitiff's last stairs) is climbed; original refuses it.
static func original_low_steps() -> bool: return _no_row_get("original_low_steps")
static func set_original_low_steps(on: bool) -> void: _no_row_set("original_low_steps", on)
## Leaving a building sets the player on the ground outside; original drops them from the data's height.
static func original_exit_drop() -> bool: return _no_row_get("original_exit_drop")
static func set_original_exit_drop(on: bool) -> void: _no_row_set("original_exit_drop", on)
## Plaque text drops the data's [[ ]] narration marks; original prints them.
static func original_text_marks() -> bool: return _no_row_get("original_text_marks")
static func set_original_text_marks(on: bool) -> void: _no_row_set("original_text_marks", on)
## A caster in reach fights hand to hand, and a talk's attack comes at once; original keeps the code's.
static func original_caster_melee() -> bool: return _no_row_get("original_caster_melee")
static func set_original_caster_melee(on: bool) -> void: _no_row_set("original_caster_melee", on)
static func original_dead_end() -> bool: return _no_row_get("original_dead_end")
static func set_original_dead_end(on: bool) -> void: _no_row_set("original_dead_end", on)
## The original's equip rules: the item being replaced still counts against its replacement, and a refusal doesn't say
## what stops you (inventory.gd can_use / refusal).
static func original_equip_rules() -> bool: return _no_row_get("original_equip_rules")
static func set_original_equip_rules(on: bool) -> void: _no_row_set("original_equip_rules", on)
## The original's category tabs also hide items inside an opened carried container (0x548DE).
static func original_bag_tabs() -> bool: return _no_row_get("original_bag_tabs")
static func set_original_bag_tabs(on: bool) -> void: _no_row_set("original_bag_tabs", on)
static func original_anchor_count() -> bool: return _no_row_get("original_anchor_count")
static func set_original_anchor_count(on: bool) -> void: _no_row_set("original_anchor_count", on)
static func original_missing_items() -> bool: return _no_row_get("original_missing_items")
static func set_original_missing_items(on: bool) -> void: _no_row_set("original_missing_items", on)
static func original_keep_gate() -> bool: return _no_row_get("original_keep_gate")
static func set_original_keep_gate(on: bool) -> void: _no_row_set("original_keep_gate", on)
## A teleport spot beside a floor at its height lands on it; original keeps the spot.
static func original_teleport_spot() -> bool: return _no_row_get("original_teleport_spot")
static func set_original_teleport_spot(on: bool) -> void: _no_row_set("original_teleport_spot", on)
static func original_riddle_twin() -> bool: return _no_row_get("original_riddle_twin")
static func set_original_riddle_twin(on: bool) -> void: _no_row_set("original_riddle_twin", on)
static func original_roof_potions() -> bool: return _no_row_get("original_roof_potions")
static func set_original_roof_potions(on: bool) -> void: _no_row_set("original_roof_potions", on)
## Blunt weapons do x1.5 to Skeletons; original keeps the code's no rule.
static func original_blunt_skeleton() -> bool: return _no_row_get("original_blunt_skeleton")
static func set_original_blunt_skeleton(on: bool) -> void: _no_row_set("original_blunt_skeleton", on)
## A weapon's metal adds to the hit chance; original adds it to damage only.
static func original_metal_hit() -> bool: return _no_row_get("original_metal_hit")
static func set_original_metal_hit(on: bool) -> void: _no_row_set("original_metal_hit", on)
## Breton, High Elf and Nord carry their element traits; original none.
static func original_race_traits() -> bool: return _no_row_get("original_race_traits")
static func set_original_race_traits(on: bool) -> void: _no_row_set("original_race_traits", on)
## With the "+" cursor up a bow shot flies at the point under the cursor; original keeps the code's aim along the
## heading (0x4A90E).
static func original_cursor_aim() -> bool: return _no_row_get("original_cursor_aim")
static func set_original_cursor_aim(on: bool) -> void: _no_row_set("original_cursor_aim", on)
## A Detect spell puts a pointer on the compass and a bar under it; original draws neither.
static func original_detect_compass() -> bool: return _no_row_get("original_detect_compass")
static func set_original_detect_compass(on: bool) -> void: _no_row_set("original_detect_compass", on)
## Vampiric Drain can take an attribute; original drains Wounds only.
static func original_vampiric_drain() -> bool: return _no_row_get("original_vampiric_drain")
static func set_original_vampiric_drain(on: bool) -> void: _no_row_set("original_vampiric_drain", on)
## A Personality roll can talk round an angry creature; original refuses.
static func original_talk_personality() -> bool: return _no_row_get("original_talk_personality")
static func set_original_talk_personality(on: bool) -> void: _no_row_set("original_talk_personality", on)


## The original's time limit counts 1080 BIOS ticks as a minute (59.3 s) and its warnings name about half the time
## really left (0x5EE45). Fixed by default: real minutes and warnings that name the time left. True = the original's.
const DEFAULT_ORIGINAL_TIME_LIMIT := false
static var _original_time_limit: Variant = null


static func original_time_limit() -> bool:
	if _original_time_limit == null:
		_original_time_limit = bool(_cfg().get_value("gameplay", "original_time_limit", DEFAULT_ORIGINAL_TIME_LIMIT))
	return _original_time_limit


static func set_original_time_limit(on: bool) -> void:
	var c := _cfg()
	c.set_value("gameplay", "original_time_limit", on)
	c.save(path)
	_original_time_limit = on


## Capture the flag's original bugs, fixed by default: a death costs 500 on the flag maps (only captures were meant to
## count), a team needs one capture past the limit, the others' capture sound is inverted, the host's player misses the
## others' steals and returns, a flag sent home from lava on another machine stays tilted. True = the original's.
const DEFAULT_ORIGINAL_CTF := false


## Modern always; the setter is for tests.
static func original_ctf() -> bool: return _no_row_get("original_ctf")
static func set_original_ctf(on: bool) -> void: _no_row_set("original_ctf", on)


## (not original): in a deathmatch or flag game the level's own items (placed by the level or map, or rolled into its
## "stuff" containers at the start) come back at their spot a while after they are taken (net_shared.gd ITEM RESPAWN):
## archers ran out of arrows and casters of spell points. The original only returns used-up potions and scrolls into a
## random sack or chest (Regenerate, 0x5555B), kept either way. True = no respawn. The host's value is the game's.
const DEFAULT_ORIGINAL_ITEM_RESPAWN := false


## Modern always; the setter is for tests.: PvP spell regeneration for every character with a spellbook (player.gd
## pvp_sp_regen); the host's, in its game settings. true = the original's (none). No menu row.
static func original_pvp_magic() -> bool: return _no_row_get("original_pvp_magic")
static func set_original_pvp_magic(on: bool) -> void: _no_row_set("original_pvp_magic", on)
## No menu row.
static func original_pvp_bows() -> bool: return _no_row_get("original_pvp_bows")
static func set_original_pvp_bows(on: bool) -> void: _no_row_set("original_pvp_bows", on)
## : PVP ITEMS (pvp_extras.gd): the port's extra potions, arrows, chests and gems on the original deathmatch and flag
## maps; the host's, in its game settings. true = the original's (none). No menu row.
static func original_pvp_items() -> bool: return _no_row_get("original_pvp_items")
static func set_original_pvp_items(on: bool) -> void: _no_row_set("original_pvp_items", on)
static func original_item_respawn() -> bool: return _no_row_get("original_item_respawn")
static func set_original_item_respawn(on: bool) -> void: _no_row_set("original_item_respawn", on)


## A network request that waits (a pick-up, boarding, a flag, a summon) or a peer gone quiet shows the SYNCHRONIZING
## picture after 1 s. The original freezes the game and centres it (0x63FB5); the port never freezes and shows it small
## in a corner. True = centred, full size (still no freeze).
const DEFAULT_ORIGINAL_SYNCH := false


## Modern always; the setter is for tests.
static func original_synch() -> bool: return _no_row_get("original_synch")
static func set_original_synch(on: bool) -> void: _no_row_set("original_synch", on)
## A co-op game plays like single player with friends: conversations, saves, the full story path and endings, monsters
## on, creatures scaled to the group. True = the original's cut-down co-op (talk refused 0x5852D, talkers removed at
## load 0x246C2, saves refused 0x2EF77, every marker spawns 0x2636C, the last level's beam ends the game 0x4AC4B). The
## host's value is the game's (net_coop.gd).
const DEFAULT_ORIGINAL_COOP := false
static var _original_coop: Variant = null


static func original_coop() -> bool:
	if _original_coop == null:
		_original_coop = bool(_cfg().get_value("gameplay", "original_coop", DEFAULT_ORIGINAL_COOP))
	return _original_coop


static func set_original_coop(on: bool) -> void:
	var c := _cfg()
	c.set_value("gameplay", "original_coop", on)
	c.save(path)
	_original_coop = on


## In a modern co-op game the world stops while every player is in a menu (port; the original never pauses a network
## game, 0x12D52). The host's value is the game's. True = pause.
const DEFAULT_COOP_PAUSE := false
static var _coop_pause: Variant = null


static func coop_pause() -> bool:
	if _coop_pause == null:
		_coop_pause = bool(_cfg().get_value("gameplay", "coop_pause", DEFAULT_COOP_PAUSE))
	return _coop_pause


static func set_coop_pause(on: bool) -> void:
	var c := _cfg()
	c.set_value("gameplay", "coop_pause", on)
	c.save(path)
	_coop_pause = on
## Not in the original: off by default; a preference outside ALL ORIGINAL / ALL MODERN.
static var _bot_chat: Variant = null


static func bot_chat() -> bool:
	if _bot_chat == null:
		_bot_chat = bool(_cfg().get_value("multiplayer", "bot_chat", false))
	return _bot_chat


static func set_bot_chat(on: bool) -> void:
	var c := _cfg()
	c.set_value("multiplayer", "bot_chat", on)
	c.save(path)
	_bot_chat = on


## Element advantages bought at creation. GAME.EXE sells Resistance, Immunity, Low Tolerance and Critical Weakness but
## no gameplay code reads the character's own bytes (+0x192/+0x193/+0x19F/+0x1A0): a bug, fixed by default (the port's
## element save reads them). True = the original's no-op (finalize clears them).
const DEFAULT_ORIGINAL_CREATION_ELEMENTS := false
static var _original_creation_elements: Variant = null


static func original_creation_elements() -> bool:
	if _original_creation_elements == null:
		_original_creation_elements = bool(_cfg().get_value("gameplay", "original_creation_elements", DEFAULT_ORIGINAL_CREATION_ELEMENTS))
	return _original_creation_elements


static func set_original_creation_elements(on: bool) -> void:
	var c := _cfg()
	c.set_value("gameplay", "original_creation_elements", on)
	c.save(path)
	_original_creation_elements = on


## Modern by default: the swing button (right mouse) puts the spell away and gives its spell points back
## (spell_caster.gd put_away), with no swing and no sound. True = the original's.
const DEFAULT_ORIGINAL_SPELL_CANCEL := false


## Modern always; the setter is for tests.
static func original_spell_cancel() -> bool: return _no_row_get("original_spell_cancel")
static func set_original_spell_cancel(on: bool) -> void: _no_row_set("original_spell_cancel", on)


## Modern by default: the hint makes way for "<spell> set to Fn." at once. True = the original's (no message). Help
## pages (help_keys.gd): Modern paints the player's bound keys over the art's printed ones; Original shows the art.
const DEFAULT_ORIGINAL_HELP_KEYS := false


## Modern always; the setter is for tests.
static func original_help_keys() -> bool: return _no_row_get("original_help_keys")
static func set_original_help_keys(on: bool) -> void: _no_row_set("original_help_keys", on)


const DEFAULT_ORIGINAL_HOTKEY_MESSAGE := false


## Modern always; the setter is for tests.
static func original_hotkey_message() -> bool: return _no_row_get("original_hotkey_message")
static func set_original_hotkey_message(on: bool) -> void: _no_row_set("original_hotkey_message", on)


## The active-effect icons (effect_icons.gd, GAME.EXE 0x28F11) are the original's in both modes. Modern extra by
## default: each icon's time left, or Shield's pool, under it, and an icon past the right edge drawn on the next row
## (the original skips it, 0x290DF). True = the original's icons only.
const DEFAULT_ORIGINAL_EFFECT_ICONS := false
static var _original_effect_icons: Variant = null   # read every frame: kept in memory


static func original_effect_icons() -> bool:
	if _original_effect_icons == null:
		_original_effect_icons = bool(_cfg().get_value("visual", "original_effect_icons", DEFAULT_ORIGINAL_EFFECT_ICONS))
	return _original_effect_icons


static func set_original_effect_icons(on: bool) -> void:
	var c := _cfg()
	c.set_value("visual", "original_effect_icons", on)
	c.save(path)
	_original_effect_icons = on


## Rows of the list widget (0x16CFE: CHOOSE CLASS, the skill picker, SPELLS, CHOOSE SPELL, the spellbook bar). Modern
## by default: each row sits on the parchment and fits it (list_fit.gd). True = the original's drawing: the text from
## the region's x0, long rows running past the parchment.
const DEFAULT_ORIGINAL_LIST_OVERFLOW := false


## Modern always; the setter is for tests.
static func original_list_overflow() -> bool: return _no_row_get("original_list_overflow")
static func set_original_list_overflow(on: bool) -> void: _no_row_set("original_list_overflow", on)


## Text over the 3D view (plaques were hard to read): the message area's lines and a riddle's question. Modern by
## default: one soft see-through black panel round the whole block (message_line.gd). True = the original's (0x1D3A8 in
## play: one hard band per line, the widest line + 8 wide, the view halved behind it, no shadow text; riddles bare).
const DEFAULT_ORIGINAL_TEXT_PANEL := false
static var _original_text_panel: Variant = null   # read every frame: kept in memory


static func original_text_panel() -> bool:
	if _original_text_panel == null:
		_original_text_panel = bool(_cfg().get_value("visual", "original_text_panel", DEFAULT_ORIGINAL_TEXT_PANEL))
	return _original_text_panel


static func set_original_text_panel(on: bool) -> void:
	var c := _cfg()
	c.set_value("visual", "original_text_panel", on)
	c.save(path)
	_original_text_panel = on


## For comparison shots (--text-panel=original|modern): this run only, not saved.
static func override_original_text_panel(on: bool) -> void:
	_original_text_panel = on


## Unspent level-end points. GAME.EXE's class save after the advance sheet sets +0x20A from the character maker's
## points global [0x3F5898], overwriting the sheet's leftover (0x55ADC wrote it): unspent points become the stale
## creation value, or 0 after a load. Fixed by default (kept); true = the original's.
const DEFAULT_ORIGINAL_LEVEL_POINTS := false


## Modern always; the setter is for tests.
static func original_level_points() -> bool: return _no_row_get("original_level_points")
static func set_original_level_points(on: bool) -> void: _no_row_set("original_level_points", on)


## The advance sheet's two step bugs: a refused attribute raise runs the lower branch (0x5637E -> 0x563C1), and a skill
## lowers until its base equals the effective value stored at opening (0x57184 against 0x3FBD90), so a race-boosted
## skill drops below its opening base. Fixed by default; true = the original's.
const DEFAULT_ORIGINAL_ADVANCE_STEPS := false


## Modern always; the setter is for tests.
static func original_advance_steps() -> bool: return _no_row_get("original_advance_steps")
static func set_original_advance_steps(on: bool) -> void: _no_row_set("original_advance_steps", on)


## Modern by default (false = vignette on); true = "original mode", the icon only.
const DEFAULT_ORIGINAL_SNEAK_VIEW := false
static var _original_sneak_view: Variant = null   # read every frame: kept in memory


static func original_sneak_view() -> bool:
	if _original_sneak_view == null:
		_original_sneak_view = bool(_cfg().get_value("visual", "original_sneak_view", DEFAULT_ORIGINAL_SNEAK_VIEW))
	return bool(_original_sneak_view)


static func set_original_sneak_view(on: bool) -> void:
	var c := _cfg()
	c.set_value("visual", "original_sneak_view", on)
	c.save(path)
	_original_sneak_view = on


## Stealth and the backstab (rule: bug fixes by default). GAME.EXE never lets either work: the creature AI reads the
## hidden flag only as non-zero (0x44CF0) after 0x40D87 compared the Stealth roll against an address (0x40DBB), and
## every caller of the melee resolve 0x4241F pushes a backstab flag of 0. By default the port's notice check
## (monster_ai.gd) and backstab (player_combat.gd) work; true = the original's (sneaking hides nothing, no attack is
## ever a backstab).
const DEFAULT_ORIGINAL_STEALTH_BACKSTAB := false
static var _original_stealth_backstab: Variant = null   # read by every awake creature's target pick: kept in memory


static func original_stealth_backstab() -> bool:
	if _original_stealth_backstab == null:
		_original_stealth_backstab = bool(_cfg().get_value("gameplay", "original_stealth_backstab", DEFAULT_ORIGINAL_STEALTH_BACKSTAB))
	return bool(_original_stealth_backstab)


static func set_original_stealth_backstab(on: bool) -> void:
	var c := _cfg()
	c.set_value("gameplay", "original_stealth_backstab", on)
	c.save(path)
	_original_stealth_backstab = on


## In normal mode the skill - / + columns (0x56F5A / 0x57074, no mode check) spend the points left over, though the
## help says skills cannot be changed there; and the rows are built only at opening (0x55E04 at 0x55A75), so an item
## worn in the inventory over the sheet shows only after reopening. Fixed by default (the columns do nothing in normal
## mode, the rows are rebuilt on coming back); true = the original's.
const DEFAULT_ORIGINAL_CHARACTER_SHEET := false


## Modern always; the setter is for tests.
static func original_character_sheet() -> bool: return _no_row_get("original_character_sheet")
static func set_original_character_sheet(on: bool) -> void: _no_row_set("original_character_sheet", on)


## The port's extra tooltip lines on the creation screens (a second line on each advantage / disadvantage saying what
## it does in play, and the one-line class notes). On by default; false = original mode.
const DEFAULT_PORT_TOOLTIPS := true
static var _port_tooltips: Variant = null


static func port_tooltips() -> bool:
	if _port_tooltips == null:
		_port_tooltips = bool(_cfg().get_value("visual", "port_tooltips", DEFAULT_PORT_TOOLTIPS))
	return _port_tooltips


static func set_port_tooltips(on: bool) -> void:
	var c := _cfg()
	c.set_value("visual", "port_tooltips", on)
	c.save(path)
	_port_tooltips = on
## Controls (the CONTROLS.DAT values, kept here: the original's file is never touched). Fresh settings use the WASD
## preset (earlier wish; the port has shipped WASD ). DEFAULT on the CONTROLS screen gives the original's keys.
## "original" = the faithful default.
const DEFAULT_PRESET := "wasd"
## Turn rate and the VIEW/CURSOR movement mode are per character in the original (player +0x2E0, +0x226 bit 0x80);
## these are the values stamped into a new player's stats.
const TURN_RATE_DEFAULT := 128
const MOVEMENT_MODE_DEFAULT := "view"
static var _controls_cache: Variant = null   # read on every mouse motion: kept in memory


static func controls() -> Dictionary:
	if _controls_cache == null:
		var Bindings: GDScript = load("res://scripts/bindings.gd")
		var d: Dictionary = Bindings.default_controls()
		d["keys"] = Bindings.preset(DEFAULT_PRESET)
		var c := _cfg()
		var keys: Variant = c.get_value("controls", "keys", [])
		if keys is Array and (keys as Array).size() == 26:
			d["keys"] = (keys as Array).map(func(k: Variant) -> int: return int(k))
		d["sens_x"] = clampf(float(c.get_value("controls", "sens_x", d["sens_x"])), 0.01, 3.01)
		d["sens_y"] = clampf(float(c.get_value("controls", "sens_y", d["sens_y"])), 0.01, 3.01)
		d["mouse_reverse"] = bool(c.get_value("controls", "mouse_reverse", false))
		d["double_click_ticks"] = clampi(int(c.get_value("controls", "double_click_ticks", 8)), 8, 18)
		# port actions (CURSOR TOGGLE): stored, or the preset's, unbound when the keys are the original's
		var port: Variant = c.get_value("controls", "port_keys", [])
		if port is Array and not (port as Array).is_empty() and (port as Array).size() <= Bindings.PORT_ACTIONS.size():
			# actions added later take the preset's key when it is free (HOLSTER, SPRINT)
			d["port_keys"] = Bindings.pad_port_keys((port as Array).map(func(k: Variant) -> int: return int(k)), d["keys"])
			if (port as Array).size() <= Bindings.PORT_ACTIONS.find("scores"):
				Bindings.move_tab_to_scores(d)   # an older WASD layout's Tab becomes SCORES, FULLSCREEN goes to V
			if not bool(c.get_value("controls", "toggle_on_enter", false)):
				Bindings.move_toggle_to_enter(d)   # once: an E chosen after this stays (set_controls marks it)
		else:
			d["port_keys"] = Bindings.port_preset("original" if d["keys"] == Bindings.original_defaults() else DEFAULT_PRESET)
		_controls_cache = d
	return (_controls_cache as Dictionary).duplicate(true)


static func set_controls(d: Dictionary) -> void:
	var c := _cfg()
	c.set_value("controls", "keys", (d["keys"] as Array).duplicate())
	for k: String in ["sens_x", "sens_y", "mouse_reverse", "double_click_ticks"]:
		c.set_value("controls", k, d[k])
	if d.has("port_keys"):
		c.set_value("controls", "port_keys", (d["port_keys"] as Array).duplicate())
		c.set_value("controls", "toggle_on_enter", true)
	c.save(path)
	_controls_cache = d.duplicate(true)


## SCREEN SIZE (SCREEN.DAT's values): size 1-7 (code default 7) and the resolution, "high" = the modern render, "low" =
## the 480-line original-mode render.
static func screen_size() -> int:
	return clampi(int(_cfg().get_value("screen", "size", 7)), 1, 7)


static func set_screen_size(s: int) -> void:
	var c := _cfg()
	c.set_value("screen", "size", clampi(s, 1, 7))
	c.save(path)


## RESOLUTION (a size list): "high" is Native (the window's own size), "low" the original's 640x480 (480 lines), the
## rest a width x height (display.gd applies them).
const RESOLUTIONS := ["high", "low", "1280x720", "1920x1080", "2560x1440", "3840x2160"]


static func resolution() -> String:
	var r := str(_cfg().get_value("screen", "resolution", "high"))
	return r if r in RESOLUTIONS else "high"


static func set_resolution(r: String) -> void:
	var c := _cfg()
	c.set_value("screen", "resolution", r)
	c.save(path)


## The automap's facing line (the rule: modern presentation by default): a visible 16 px line from the marker along the
## facing. The original draws it with a byte-wide write that leaves it almost invisible (0x576D8; capture S37): false =
## "original mode", no line.
const DEFAULT_AUTOMAP_FACING_LINE := true


static var _facing_line_cache: Variant = null   # read by every marker draw: kept in memory


static func automap_facing_line() -> bool:
	if _facing_line_cache == null:
		_facing_line_cache = bool(_cfg().get_value("visual", "automap_facing_line", DEFAULT_AUTOMAP_FACING_LINE))
	return bool(_facing_line_cache)


static func set_automap_facing_line(on: bool) -> void:
	_facing_line_cache = on
	var c := _cfg()
	c.set_value("visual", "automap_facing_line", on)
	c.save(path)


## Childguard: a port setting, off by default, applying the original's swaps (childguard.gd). The original's
## install-time password is offered as an optional PIN of 4-8 digits, kept only as a salted SHA-256 in settings.cfg;
## with a PIN set, switching Childguard off (or changing the PIN) needs it.
const DEFAULT_CHILDGUARD := false
const PIN_MIN := 4
const PIN_MAX := 8


static var _childguard_cache: Variant = null   # read at every hit: kept in memory


static func childguard() -> bool:
	if _childguard_cache == null:
		_childguard_cache = bool(_cfg().get_value("family", "childguard", DEFAULT_CHILDGUARD))
	return bool(_childguard_cache)


## Switch it; false (and nothing changes) when switching off needs a PIN and `pin` isn't it.
static func set_childguard(on: bool, pin := "") -> bool:
	if not on and childguard() and childguard_pin_set() and not check_childguard_pin(pin):
		return false
	_childguard_cache = on
	var c := _cfg()
	c.set_value("family", "childguard", on)
	c.save(path)
	return true


static func childguard_pin_set() -> bool:
	return str(_cfg().get_value("family", "pin_hash", "")) != ""


static func _pin_hash(pin: String, salt: String) -> String:
	return (salt + ":" + pin).sha256_text()


static func valid_pin(pin: String) -> bool:
	return pin.length() >= PIN_MIN and pin.length() <= PIN_MAX and pin.is_valid_int() and not pin.contains("-") \
		and not pin.contains("+")


## Set (or, with "" for `pin`, clear) the PIN; a PIN already set must be given as `old`.
static func set_childguard_pin(pin: String, old := "") -> bool:
	if childguard_pin_set() and not check_childguard_pin(old):
		return false
	if pin != "" and not valid_pin(pin):
		return false
	var c := _cfg()
	if pin == "":
		c.set_value("family", "pin_hash", "")
		c.set_value("family", "pin_salt", "")
	else:
		var salt := "%08x%08x" % [randi(), randi()]
		c.set_value("family", "pin_salt", salt)
		c.set_value("family", "pin_hash", _pin_hash(pin, salt))
	c.save(path)
	return true


static func check_childguard_pin(pin: String) -> bool:
	var c := _cfg()
	var h := str(c.get_value("family", "pin_hash", ""))
	return h != "" and _pin_hash(pin, str(c.get_value("family", "pin_salt", ""))) == h


## The death view (the rule: modern presentation by default). Default: the port's fall (the view drops to the floor,
## tips over and fades to black). True = "original mode": the code's straight 1 s drop to 20 units above the origin, no
## tip and no fade (0x3D117).
const DEFAULT_ORIGINAL_DEATH_VIEW := false
static var _death_view_cache: Variant = null


static func original_death_view() -> bool:
	if _death_view_cache == null:
		_death_view_cache = bool(_cfg().get_value("visual", "original_death_view", DEFAULT_ORIGINAL_DEATH_VIEW))
	return bool(_death_view_cache)


static func set_original_death_view(on: bool) -> void:
	var c := _cfg()
	c.set_value("visual", "original_death_view", on)
	c.save(path)
	_death_view_cache = on


## Empty loot sacks (a fix of the original): GAME.EXE leaves an emptied sack on the floor. A death sack is an item
## entity of template 16 (0x47A31 -> 0x521AB) and nothing deletes one when its last item is taken (the inventory's drop
## 0x50763 and close 0x4E676 delete no container; using it again opens it empty, 0x4D0C6). Modern: a run-time sack goes
## once emptied (world_items.gd); chests and the level's own containers always stay. True = the original's. Cached:
## world_items reads it each frame while an empty sack lies about.
const DEFAULT_ORIGINAL_EMPTY_SACKS := false


## Modern always; the setter is for tests.
static func original_empty_sacks() -> bool: return _no_row_get("original_empty_sacks")
static func set_original_empty_sacks(on: bool) -> void: _no_row_set("original_empty_sacks", on)


## Inventory clicks, "ITEM CLICKS" (not original): the original's double-click of either button (0x50036) opens a
## container and uses anything else where it lies (0x501B4; weapons, armour and plain items do nothing). Modern: a
## double-click takes a container's item into the pack, equips a pack item that can be worn, takes a worn one off, and
## moves a pack item with no use into the open container; a right click uses the item; a double-click on a filter tab
## shows only it, again all (inventory_screen.gd `quick_move`, `click_tab`). True = the original's.
const DEFAULT_ORIGINAL_QUICK_MOVE := false
static var _original_quick_move: Variant = null


static func original_quick_move() -> bool:
	if _original_quick_move == null:
		_original_quick_move = bool(_cfg().get_value("gameplay", "original_quick_move", DEFAULT_ORIGINAL_QUICK_MOVE))
	return bool(_original_quick_move)


static func set_original_quick_move(on: bool) -> void:
	var c := _cfg()
	c.set_value("gameplay", "original_quick_move", on)
	c.save(path)
	_original_quick_move = on


## Magic items' elements (bug fix, the rule every bug fixed, the original behind a setting). The item files number the
## elements 1 fire, 2 frost, 3 magicka, 4 poison, 5 shock (each item's name matches), while the use spell (0x505CC)
## reads them as GAME.EXE's own 0 fire, 1 frost, 2 poison, 3 shock, 4 magicka (e >= 5 mod 5): a fire item casts frost,
## frost poison, magicka shock, poison magicka, shock fire (UESP Glitches confirms). Default: each item casts its named
## element (spell_caster.gd item_element). True = the original's shuffle.
const DEFAULT_ORIGINAL_ITEM_ELEMENTS := false


## Modern always; the setter is for tests.
static func original_item_elements() -> bool: return _no_row_get("original_item_elements")
static func set_original_item_elements(on: bool) -> void: _no_row_set("original_item_elements", on)


## Casters on the player's team (bug fix, the rule). A creature on the player's team with no enemy to pick targets that
## player (0x4853A); the melee state walks to such a target (0x441BA), but the decide (0x44D62) and chase (0x44B23)
## states cast at it with no team test, so a summoned or allied caster attacks its summoner until its spells run out
## (UESP Magic and Spells confirms). Default: a caster never casts at its own team (monster_caster.gd try_cast; the
## ally follows instead). True = the original's.
const DEFAULT_ORIGINAL_ALLY_CASTERS := false


## Modern always; the setter is for tests.
static func original_ally_casters() -> bool: return _no_row_get("original_ally_casters")
static func set_original_ally_casters(on: bool) -> void: _no_row_set("original_ally_casters", on)


## Coded flats (bug fix): the attack's coded-flat list (0x4553C, filled from 0x450F8) has no group test, so a named
## talker flat of an interior the player isn't in (not drawn) still knocks the player back when it lies within 90 units
## in front where the groups overlap. Default: only the current zone's count. True = every group's.
const DEFAULT_ORIGINAL_CODED_FLATS := false


## Modern always; the setter is for tests.
static func original_coded_flats() -> bool: return _no_row_get("original_coded_flats")
static func set_original_coded_flats(on: bool) -> void: _no_row_set("original_coded_flats", on)


## Talk flags (original data bug): a reply's SET1 cell naming several flags joined by AND is hashed whole as one name
## (0x59C1F -> 0x595AC), so none of them is set. Default: each named flag is set. True = the whole-cell flag.
const DEFAULT_ORIGINAL_TALK_FLAGS := false


## Modern always; the setter is for tests.
static func original_talk_flags() -> bool: return _no_row_get("original_talk_flags")
static func set_original_talk_flags(on: bool) -> void: _no_row_set("original_talk_flags", on)


## Talk data (original data bugs): errors in the shipped conversation scripts the original runs as written (a flag word
## without its '&', a misspelt flag or action word, SUMMON / COMMAND without their separator or code, reply rows filed
## under the wrong line, a reply-less line's own flag and actions, an ENDFRAME record off by 1000). Default: each is
## read as meant (dialogue.gd, dialogue_actions.gd, conversation_screen.gd). True = as written.
const DEFAULT_ORIGINAL_TALK_DATA := false


## Modern always; the setter is for tests.
static func original_talk_data() -> bool: return _no_row_get("original_talk_data")
static func set_original_talk_data(on: bool) -> void: _no_row_set("original_talk_data", on)


## Original: talk ignores what the player did, 0x4D005 / 0x584C6 test no AI state: a creature the player has hurt never
## greets or opens a conversation itself (monster_ai.gd _maybe_talk), and refuses Select while it is still angry or
## fleeing (player.gd use_target). Modern always; the setter is for tests.
static func original_talk_hostile() -> bool: return _no_row_get("original_talk_hostile")
static func set_original_talk_hostile(on: bool) -> void: _no_row_set("original_talk_hostile", on)


## (Original: play 5's DS2 creature casts at the player on sight, 0x44D62, while its talk promises him sanctuary
## unless he touches it): it leaves the player alone until a player's blow lands (monster_ai.gd _at_peace).
static func original_victor_attack() -> bool: return _no_row_get("original_victor_attack")
static func set_original_victor_attack(on: bool) -> void: _no_row_set("original_victor_attack", on)


## Original: any coded waiting creature greets, 0x487B5: a creature whose every opening is a narration line (a refusal,
## no conversation) never says it wants to talk. Modern always.
static func original_talk_greet() -> bool: return _no_row_get("original_talk_greet")
static func set_original_talk_greet(on: bool) -> void: _no_row_set("original_talk_greet", on)


## Mouse travel after the level-up sheet's last frame (the class save question, the loading picture) stays in the INT
## 33h counters and the first play frame applies it as one turn and look (heading += 2 x dx x sens, pitch += 2 x dy x
## sens, clamped to 45 degrees). Default: nothing carries (the start faces as the last level ended). True = the
## original's carry.
const DEFAULT_ORIGINAL_MOUSE_CARRY := false


## Modern always; the setter is for tests.
static func original_mouse_carry() -> bool: return _no_row_get("original_mouse_carry")
static func set_original_mouse_carry(on: bool) -> void: _no_row_set("original_mouse_carry", on)


## Default: the last level plays track 8. True = the original's silence.
const DEFAULT_ORIGINAL_LAST_MUSIC := false
static var _original_last_music: Variant = null


static func original_last_music() -> bool:
	if _original_last_music == null:
		_original_last_music = bool(_cfg().get_value("gameplay", "original_last_music", DEFAULT_ORIGINAL_LAST_MUSIC))
	return _original_last_music


static func set_original_last_music(on: bool) -> void:
	var c := _cfg()
	c.set_value("gameplay", "original_last_music", on)
	c.save(path)
	_original_last_music = on


## The facing on entering an interior (interiors.gd arrival_yaw). Code (0x4D53B): the player's heading turned around,
## which faces a wall or the door in 13 of play 5's 19 interiors. Default: away from the nearest door, into the room.
## True = the original's turn-around.
const DEFAULT_ORIGINAL_ENTRY_FACING := false


## Modern always; the setter is for tests.
static func original_entry_facing() -> bool: return _no_row_get("original_entry_facing")
static func set_original_entry_facing(on: bool) -> void: _no_row_set("original_entry_facing", on)


## Default: a record whose name names a clothes kind gets that kind. True = the original's random kind.
const DEFAULT_ORIGINAL_MAGIC_CAPE := false


## Modern always; the setter is for tests.
static func original_magic_cape() -> bool: return _no_row_get("original_magic_cape")
static func set_original_magic_cape(on: bool) -> void: _no_row_set("original_magic_cape", on)


## Default: the interior's unnamed destination just inside its gate (interiors.gd). True = the data's spot.
const DEFAULT_ORIGINAL_ENTRY_POINT := false


## Modern always; the setter is for tests.
static func original_entry_point() -> bool: return _no_row_get("original_entry_point")
static func set_original_entry_point(on: bool) -> void: _no_row_set("original_entry_point", on)


## Main menu: modern by default: SELECT SCENARIO has NEW GAME, LOAD GAME, MULTI PLAYER and OPTIONS in the ring
## (front_end.gd). True = the original's SELECT SCENARIO -> SINGLE PLAYER -> LOAD SAVED GAME / NEW GAME (0x31B50). Read
## each time SELECT SCENARIO comes up, so a change shows on the next visit.
const DEFAULT_ORIGINAL_MAIN_MENU := false


static func original_main_menu() -> bool:
	return bool(_cfg().get_value("visual", "original_main_menu", DEFAULT_ORIGINAL_MAIN_MENU))


static func set_original_main_menu(on: bool) -> void:
	var c := _cfg()
	c.set_value("visual", "original_main_menu", on)
	c.save(path)


## Wedged creatures (cbody; an original bug): GAME.EXE refuses every step of a creature whose body spheres already
## touch a face where it stands, or that stands within 40 units of another actor (monster.gd `_wedged`, `_actor_at`),
## so creatures the data places inside a cage, between a bed's rails or 30 units apart never move. Modern: such a
## creature may step away (no sphere test while it touches; a step no nearer the actor); True = as the code.
const DEFAULT_ORIGINAL_WEDGED := false


## Modern always; the setter is for tests.
static func original_wedged() -> bool: return _no_row_get("original_wedged")
static func set_original_wedged(on: bool) -> void: _no_row_set("original_wedged", on)


## Death sack spot (complaints list: "if a key carrier dies out of reach, drop its loot at the nearest reachable floor
## point"): GAME.EXE drops the sack where the creature stands (0x47A31), even in a pocket the player can't get into or
## out of. Modern: kept there when the player can walk to it and back (floor_reach.gd), else at the nearest path node;
## True = always where the creature died.
const DEFAULT_ORIGINAL_SACK_SPOT := false


## Modern always; the setter is for tests.
static func original_sack_spot() -> bool: return _no_row_get("original_sack_spot")
static func set_original_sack_spot(on: bool) -> void: _no_row_set("original_sack_spot", on)


## Level potions on a chest: STRU 115 replaces its object by a potion item (0x26C73 with no container flag -> 0x26E47 /
## 0x26E9D), so a chest that also has STRU 116 contents leaves the world with them. Modern: the potion goes into the
## chest with its contents; True = the original's (the chest becomes the potion).
const DEFAULT_ORIGINAL_LEVEL_POTIONS := false


## Modern always; the setter is for tests.
static func original_level_potions() -> bool: return _no_row_get("original_level_potions")
static func set_original_level_potions(on: bool) -> void: _no_row_set("original_level_potions", on)

## Water look (rule: modern presentation by default). Modern: the surface's texture stays put in the world and is
## blended at full width. True = the original's: the texture moves with the camera (the anchor term's multiplier at
## 0xF4B40 is about 1e-36) and is blended once per two pixels (0xC0880). Both use the decoded blend, texel scale and
## haze pass. Read every frame by water_view.gd.
const DEFAULT_ORIGINAL_WATER_LOOK := false
static var _original_water_look: Variant = null


static func original_water_look() -> bool:
	if _original_water_look == null:
		_original_water_look = bool(_cfg().get_value("visual", "original_water_look", DEFAULT_ORIGINAL_WATER_LOOK))
	return _original_water_look


static func set_original_water_look(on: bool) -> void:
	var c := _cfg()
	c.set_value("visual", "original_water_look", on)
	c.save(path)
	_original_water_look = on


## This run only (comparison shots: --water-look=original|modern); not saved.
static func override_original_water_look(on: bool) -> void:
	_original_water_look = on


## Mod maps are listed either way. Cached per settings file.
const DEFAULT_MODS_ENABLED := true
static var _mods_enabled: Variant = null
static var _mods_enabled_for := ""


static func mods_enabled() -> bool:
	if _mods_enabled == null or _mods_enabled_for != path:
		_mods_enabled = bool(_cfg().get_value("gameplay", "mods_enabled", DEFAULT_MODS_ENABLED))
		_mods_enabled_for = path
	return _mods_enabled


static func set_mods_enabled(on: bool) -> void:
	var c := _cfg()
	c.set_value("gameplay", "mods_enabled", on)
	c.save(path)
	_mods_enabled = on
	_mods_enabled_for = path
## Every value is cached in `_m9` (several are read every frame) and checked against its allowed values, so a
## hand-edited file can't break the game (an unknown value reads as the default).
static var _m9 := {}
const M9 := {   # key: [section, default, allowed values ([] = any bool)]
	"window_mode": ["display", "windowed", ["windowed", "fullscreen", "borderless"]],
	"hud_size": ["display", 0, [0, 1, 2, 3, 4]],
	"smooth_textures": ["display", false, []],
	"msaa": ["display", 0, [0, 2, 4, 8]],
	"vsync": ["display", true, []],
	"fps_limit": ["display", 0, [0, 30, 60, 120, 144]],
	"brightness": ["display", 0, [-2, -1, 0, 1, 2]],
	"fov": ["display", 0, [0, 60, 65, 70, 75, 80, 85, 90, 95, 100, 105, 110, 115, 120, 125, 130, 135, 140, 145, 150]],
	"text_size": ["access", "normal", ["small", "normal", "large", "largest"]],   # SMALL
	"high_contrast": ["access", false, []],
	"coop_talks": ["access", "subtitles", ["subtitles", "window", "off"]],
	"reduced_flashing": ["access", false, []],
	"difficulty": ["gameplay", "normal", ["easy", "normal", "hard"]],
	"autosave": ["gameplay", true, []],   # on by default
	"original_hot_keys": ["controls", false, []],
	"original_jump_charge": ["gameplay", false, []],
	"original_wear_warning": ["gameplay", false, []],
	"item_sort": ["visual", false, []],
	"original_save_confirm": ["gameplay", false, []],
	"original_walk_speed": ["gameplay", false, []],
	"auto_arrows": ["gameplay", true, []],
	"crosshair": ["display", false, []],   # off by default
}


static func _m9_get(key: String) -> Variant:
	if not _m9.has(key):
		var d: Array = M9[key]
		var v: Variant = _cfg().get_value(str(d[0]), key, d[1])
		var allowed: Array = d[2]
		if allowed.is_empty():
			v = bool(v) if (v is bool or v is int) else d[1]
		elif typeof(d[1]) == TYPE_INT:
			v = int(v) if (v is int or v is float) and allowed.has(int(v)) else d[1]
		else:
			v = str(v) if allowed.has(str(v)) else d[1]
		_m9[key] = v
	return _m9[key]


static func _m9_set(key: String, v: Variant) -> void:
	var c := _cfg()
	c.set_value(str(M9[key][0]), key, v)
	c.save(path)
	_m9.erase(key)


static func window_mode() -> String: return _m9_get("window_mode")
static func set_window_mode(v: String) -> void: _m9_set("window_mode", v)
## 0 = AUTO (the whole-number rule in hud.gd scale_for), 1-4 = that scale (capped to fit).
static func hud_size() -> int: return _m9_get("hud_size")
static func set_hud_size(v: int) -> void: _m9_set("hud_size", v)
## Palette-correct bilinear filtering of level textures (off by default, the classic look).
static func smooth_textures() -> bool: return _m9_get("smooth_textures")
static func set_smooth_textures(v: bool) -> void: _m9_set("smooth_textures", v)
static func msaa() -> int: return _m9_get("msaa")
static func set_msaa(v: int) -> void: _m9_set("msaa", v)
static func vsync() -> bool: return _m9_get("vsync")
static func set_vsync(v: bool) -> void: _m9_set("vsync", v)
## 0 = no limit.
static func fps_limit() -> int: return _m9_get("fps_limit")
static func set_fps_limit(v: int) -> void: _m9_set("fps_limit", v)
## -2..2 steps of the 3D view's brightness (0 = as the game draws it).
static func brightness() -> int: return _m9_get("brightness")
static func set_brightness(v: int) -> void: _m9_set("brightness", v)
## FIELD OF VIEW: 0 = the original's view (level_viewer.gd camera_fov), else the horizontal angle in degrees across a
## 16:9 view (Hor+: the vertical angle is kept, so 4:3 sees less at the sides and 21:9 / 32:9 ultrawides see more,
## undistorted). 60..150 in 5s; the old 70..100 saves load as they are. The player's own camera only, never carried to
## other players.
static func fov() -> int: return _m9_get("fov")
static func set_fov(v: int) -> void: _m9_set("fov", v)
## AUTO ARROWS: the worn arrows run out and the next stack in the pack is worn at once (missile.gd next_arrows). Off =
## the original: the bow goes and the inventory is needed.
static func auto_arrows() -> bool: return _m9_get("auto_arrows")
static func set_auto_arrows(v: bool) -> void: _m9_set("auto_arrows", v)
## The message line, captions and HUD tooltips at 1 / 1.25 / 1.5 of their scale.
static func text_size() -> String: return _m9_get("text_size")
static func set_text_size(v: String) -> void: _m9_set("text_size", v)
## how a teammate's conversation nearby is followed: "subtitles" (the voice from where the creature
## stands, two rows above the Command Bar; coop_subtitles.gd), "window" (a copy of the screen in a corner) or "off".
static func coop_talks() -> String: return _m9_get("coop_talks")
static func set_coop_talks(v: String) -> void: _m9_set("coop_talks", v)
static func text_scale() -> float: return {"small": 0.8, "normal": 1.0, "large": 1.25, "largest": 1.5}[text_size()]
## near-opaque text panels and outlined text.
static func high_contrast() -> bool: return _m9_get("high_contrast")
static func set_high_contrast(v: bool) -> void: _m9_set("high_contrast", v)
## A softer, rate-limited hit flash and steady flame lights.
static func reduced_flashing() -> bool: return _m9_get("reduced_flashing")
## A small "+" at the centre of the 3D view in play (hud.gd). The original has none.
static func crosshair() -> bool: return _m9_get("crosshair")
static func set_crosshair(v: bool) -> void: _m9_set("crosshair", v)
static func set_reduced_flashing(v: bool) -> void: _m9_set("reduced_flashing", v)
## Single player only; "normal" is the original (GAME.EXE has no difficulty).
static func difficulty() -> String: return _m9_get("difficulty")
static func set_difficulty(v: String) -> void: _m9_set("difficulty", v)
## Write the reserved `auto` slot at each level start (a new game too). On by default.
static func autosave() -> bool: return _m9_get("autosave")
static func set_autosave(v: bool) -> void: _m9_set("autosave", v)
## True = the CONTROLS sliders' original 0.03 steps; false = fine steps on a squared curve. no menu row: modern always;
## the setter is for tests.
static func original_mouse_steps() -> bool: return _no_row_get("original_mouse_steps")
static func set_original_mouse_steps(on: bool) -> void: _no_row_set("original_mouse_steps", on)
## True = only F1-F8 are the spell hot keys; false = the number row 1-8 too, when not bound to an action.
static func original_hot_keys() -> bool: return _m9_get("original_hot_keys")
static func set_original_hot_keys(v: bool) -> void: _m9_set("original_hot_keys", v)
## True = the code's 2000 / 1000 ms jump charge; false = the faster 1500 / 750 ms.
static func original_jump_charge() -> bool: return _m9_get("original_jump_charge")
static func set_original_jump_charge(v: bool) -> void: _m9_set("original_jump_charge", v)
## True = no warning before an item breaks (the original).
static func original_wear_warning() -> bool: return _m9_get("original_wear_warning")
static func set_original_wear_warning(v: bool) -> void: _m9_set("original_wear_warning", v)
## True = the inventory lists sorted by kind and name; false = the order items were taken (the original's, where
## dragging an item onto another orders the pack by hand). A preference, off by default.
static func item_sort() -> bool: return _m9_get("item_sort")
static func set_item_sort(v: bool) -> void: _m9_set("item_sort", v)
## True = the third engine flag is reset at every conversation start (0x5AF6F, the original's bug). no menu row: modern
## always; the setter is for tests.
static func original_talk_reset() -> bool: return _no_row_get("original_talk_reset")
static func set_original_talk_reset(on: bool) -> void: _no_row_set("original_talk_reset", on)
## True = a passed sigil returns exactly at 300 / 250 units (no hysteresis, the original). no menu row: modern always;
## the setter is for tests.
static func original_sigil_edge() -> bool: return _no_row_get("original_sigil_edge")
static func set_original_sigil_edge(on: bool) -> void: _no_row_set("original_sigil_edge", on)
## True = skills train at one rate whatever their class group (the code, 0x1E3DF); false = primary a little faster and
## minor a little slower, as the manual describes (Character.group_threshold). No menu row.
static func original_skill_groups() -> bool: return _no_row_get("original_skill_groups")
static func set_original_skill_groups(on: bool) -> void: _no_row_set("original_skill_groups", on)
## A bow or crossbow is readied without arrows worn: the carried arrows are worn with it; on: the original's refusal,
## "You have no arrows ready." (inventory.gd equip).
static func original_bow_arrows() -> bool: return _no_row_get("original_bow_arrows")
static func set_original_bow_arrows(on: bool) -> void: _no_row_set("original_bow_arrows", on)
## Detect Enemy's names float just above each head (detect_overlay.gd); on = the original's column down from the top of
## the screen.
static func original_detect_names() -> bool: return _no_row_get("original_detect_names")
static func set_original_detect_names(on: bool) -> void: _no_row_set("original_detect_names", on)
## Approved: true = saving over a used slot and the quick-load key ask nothing (the original never asks); false =
## "Overwrite this save?" / "Load the quick save?" on ARE YOU SURE first.
static func original_save_confirm() -> bool: return _m9_get("original_save_confirm")
static func set_original_save_confirm(v: bool) -> void: _m9_set("original_save_confirm", v)
## True = the code's walking speeds exactly (forward + strafe add up); false = the same speeds scaled so Speed 55 walks
## 2.0 m/s, with the diagonal held to one key's length.
static func original_walk_speed() -> bool: return _m9_get("original_walk_speed")
static func set_original_walk_speed(v: bool) -> void: _m9_set("original_walk_speed", v)
## (bot videos): true = a figure's walk set plays at its file's fixed timing (the code, 0x473C1); false = at its
## measured ground speed over the speed that timing fits (remote_player.gd walk_rate). no menu row: modern always; the
## setter is for tests.
static func original_walk_anim() -> bool: return _no_row_get("original_walk_anim")
static func set_original_walk_anim(on: bool) -> void: _no_row_set("original_walk_anim", on)
## (follow-up, no setting): skills don't rise in deathmatch, team or flag games (a long match mustn't snowball);
## single player and co-op (the story game) train as the original. `net_active` / `net_settings` are Net's.
static func skills_rise(net_active: bool, net_settings: Dictionary) -> bool:
	if not net_active:
		return true
	var t := int(net_settings.get("type", 2))
	return t == 2 or t == 0   # NetRules.Type COOP (2) / SINGLE (0)


## The lantern at the start (no setting): lit in single player and co-op as the original (0x3741B), unlit in
## deathmatch, team and flag games. This is the default of a carried record that has never toggled it; a toggle (L) is
## kept in the record either way. `net_active` / `net_settings` are Net's.
static func lantern_lit_at_start(net_active: bool, net_settings: Dictionary) -> bool:
	if not net_active:
		return true
	var t := int(net_settings.get("type", 2))
	return t == 2 or t == 0   # NetRules.Type COOP (2) / SINGLE (0): the story game, lit as single player
static func original_chase() -> bool: return _no_row_get("original_chase")
static func set_original_chase(on: bool) -> void: _no_row_set("original_chase", on)
static func original_summon_fight() -> bool: return _no_row_get("original_summon_fight")
static func set_original_summon_fight(on: bool) -> void: _no_row_set("original_summon_fight", on)
static func original_message_repeat() -> bool: return _no_row_get("original_message_repeat")
static func set_original_message_repeat(on: bool) -> void: _no_row_set("original_message_repeat", on)
static func original_bare_speed() -> bool: return _no_row_get("original_bare_speed")
static func set_original_bare_speed(on: bool) -> void: _no_row_set("original_bare_speed", on)
static func original_floor_open() -> bool: return _no_row_get("original_floor_open")
static func set_original_floor_open(on: bool) -> void: _no_row_set("original_floor_open", on)
static func original_figure_clip() -> bool: return _no_row_get("original_figure_clip")
static func set_original_figure_clip(on: bool) -> void: _no_row_set("original_figure_clip", on)
## Modern always; the setter is for tests.
static func original_weapon_table() -> bool: return _no_row_get("original_weapon_table")
static func set_original_weapon_table(on: bool) -> void: _no_row_set("original_weapon_table", on)
## Modern always; tests only.
static func original_combat_feel() -> bool: return _no_row_get("original_combat_feel")
static func set_original_combat_feel(on: bool) -> void: _no_row_set("original_combat_feel", on)


# --- Server browser, master server, host checks ---------------------------------------------------------------------
## The master server's address (the browser's MASTER field; "" = none: the browser shows LAN games only). Never set,
## the player's own settings use the project's master (master.drudgewytch.net is up); test runs and other fresh files
## start with none, so no test reaches the internet. Clearing the field saves "" (LAN only).
const OFFICIAL_MASTER := "https://master.drudgewytch.net"
static func master_url() -> String:
	return str(_cfg().get_value("network", "master_url", default_master(path)))
static func default_master(file: String) -> String:
	return OFFICIAL_MASTER if file == PATH else ""
static func set_master_url(v: String) -> void:
	var c := _cfg()
	c.set_value("network", "master_url", v.strip_edges().left(200))
	c.save(path)
## true = MULT00 has only the original's two pills (no SERVER BROWSER); false = the modern third pill. no menu row:
## modern always; the setter is for tests.
static func original_join_screens() -> bool: return _no_row_get("original_join_screens")
static func set_original_join_screens(on: bool) -> void: _no_row_set("original_join_screens", on)
## true = a game this machine hosts is listed on the master server (needs a master and an open game port).
static func list_games() -> bool: return bool(_cfg().get_value("network", "list_games", false))
static func set_list_games(v: bool) -> void:
	var c := _cfg()
	c.set_value("network", "list_games", v)
	c.save(path)
## The host's checks on what clients report: "auto" = on for dedicated servers only, "on", "off" (the original trusts
## every client).
static func host_checks() -> String: return str(_cfg().get_value("network", "host_checks", "auto"))
static func set_host_checks(v: String) -> void:
	var c := _cfg()
	c.set_value("network", "host_checks", v if v in ["auto", "on", "off"] else "auto")
	c.save(path)
## FRIENDLY FIRE, the host's for its co-op and team games (on: the original).
static func friendly_fire() -> bool: return bool(_cfg().get_value("network", "friendly_fire", true))
static func set_friendly_fire(v: bool) -> void:
	var c := _cfg()
	c.set_value("network", "friendly_fire", v)
	c.save(path)
## A modern co-op game this machine hosts accepts players after the start (drop-in); false = the original's "no joining
## after the start" (0x651AC). The host's value is the game's (`drop_in` in its settings).
static func drop_in() -> bool: return bool(_cfg().get_value("network", "drop_in", true))
static func set_drop_in(v: bool) -> void:
	var c := _cfg()
	c.set_value("network", "drop_in", v)
	c.save(path)
## A full personal character save (stats, skills, spells, every item, score, the level reached) at every level end and
## co-op save, offered on YOUR CHARACTERS; false = the original's class files only.
static func personal_saves() -> bool: return bool(_cfg().get_value("gameplay", "personal_saves", true))
static func set_personal_saves(v: bool) -> void:
	var c := _cfg()
	c.set_value("gameplay", "personal_saves", v)
	c.save(path)
## SAVED CHARS (row), whether a game this machine hosts takes personal characters (YOUR CHARACTERS): "off" (the
## default: the original has no saved characters in network play), "kit" (the saved character with its class kit only)
## or "gear" (with its gear, keys and goal items left out). The host's value is the game's (`saved_chars`), for every
## mode.
const SAVED_CHARS := ["off", "kit", "gear"]
static func saved_chars() -> String:
	var v := str(_cfg().get_value("network", "saved_chars", "off"))
	return v if v in SAVED_CHARS else "off"
static func set_saved_chars(v: String) -> void:
	var c := _cfg()
	c.set_value("network", "saved_chars", v if v in SAVED_CHARS else "off")
	c.save(path)
## Hosting co-op: a personal character from another level is "warn" (allowed, with a message) or "allow" (silently).
## The host's value is the game's (`level_check`).
static func level_check() -> String: return str(_cfg().get_value("network", "level_check", "warn"))
static func set_level_check(v: String) -> void:
	var c := _cfg()
	c.set_value("network", "level_check", v if v in ["warn", "allow"] else "warn")
	c.save(path)
## PgUp / PgDn and the wheel scroll back through the last chat lines (false = modern); true = the original's message
## queue only (each line for 10 s). (item 41 follow-up): always on, no menu row; the setter is for tests.
static func original_chat_history() -> bool: return _no_row_get("original_chat_history")
static func set_original_chat_history(v: bool) -> void: _no_row_set("original_chat_history", v)
## Join codes (false = modern: a hosted game asks the master for a code, the join list takes codes); true = the
## original's addresses only. Needs a master server either way.
static func original_join_codes() -> bool: return bool(_cfg().get_value("network", "original_join_codes", false))
static func set_original_join_codes(v: bool) -> void:
	var c := _cfg()
	c.set_value("network", "original_join_codes", v)
	c.save(path)
