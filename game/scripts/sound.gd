extends Node
## Addresses are GAME.EXE's; code unless marked.
##
## Effects copy the original's player (0x1C227, per-frame update 0x1C54E, gameplay entry 0x1CBD4):
## - 6 channels; a new sound takes the first finished one, or is dropped when all 6 are busy.
## - Range R = range x 768 / 127 (range 127 = 768 units). Distance d from the listener (the player) in the game's
##   3D approximation (code: 0x1C3A2 / 0x41734 call 0x46022, dist2d then 0x1B91B with dy). A one-shot with d >= R isn't
##   started; volume 127 when d < 25, else clamp(127 - d x 127 / R, 0, 127); pan 64 +- diff x 63 / 512, diff
##   the angle from the listener's heading to the source in 2048ths of a turn, folded to 0..512 (behind mirrors
##   in front). Volume and pan follow the source every frame; a one-shot whose source leaves the range stops.
## - Channel state is tracked here (each sound's length from build/sounds/sounds.json), not read back from
##   Godot's players, so "busy" is exact and tests run headless. Each channel is an AudioStreamPlayer on its own
##   bus ("Sfx0".."Sfx5") with an AudioEffectPanner; volume_db = linear_to_db(vol / 127 x effects / 127)
##   (port's choice: MSS volumes taken as linear amplitude).
## - The players keep running while the tree is paused, as the original's mixer plays on under its menus (the
##   book's page sound plays on the paused book screen).
## Music: the CD audio (GOG: MUSIC/TrackNN.ogg, copied to build/music by bsre.sound), looping (0x1BF8B); music at
## volume 10 or below is stopped, not muted (0x1BE6E).

const MonsterMath := preload("res://scripts/monster_math.gd")
const Settings := preload("res://scripts/settings.gd")

const CHANNELS := 6            # code: 6 sample channels at 0x3B46F0
## With several fighters in a network game the own swings, blows and grunts filled the 6 channels and the others'
## footsteps and blows were dropped (heard only while spectating). Modern sound mixes up to 24 at once.
const MODERN_CHANNELS := 24


## How many channels a new sound may use.
static func channel_limit() -> int:
	return CHANNELS if Settings.original_sound() else MODERN_CHANNELS
const RANGE := 127             # code: 0x1CBD4 plays at range 127 ...
const CULL := 768              # code: ... and skips a non-player source this far away
const NEAR := 25               # code: full volume within 25 units
const MUSIC_OFF_AT := 10       # code: music volume 10 or below stops the CD
const BARE_HANDS_SWING := 418  # code (0x49501): no weapon readied
const FOOTSTEP_EVERY := 128    # code (0x4174C): units walked between footsteps
const AMBIENT_ROLL := 200      # code (0x1CDB8): rand() <= 200 per frame ...
const AMBIENT_NEAR := 64       # code: ... at a path node 64 ...
const AMBIENT_FAR := 600       # code: ... to 600 units away
const GAME_FPS := 30.0         # code: per-frame rolls run at the game's (clamped) 30 Hz
const RAND_MAX := 32767        # code: Watcom rand() 0..0x7FFF

var enabled := true            # code: CFG `timer` != 0 turns all sound off (no option for it yet)
var effects_volume := 127      # 0-127 (code default 127, 0xDA404)
var creature_volume := 127     # 0-127: the creatures' cries, on top of the effects volume
var dialogue_volume := 127     # 0-127: the spoken dialogue (VOICE_BUS)
const VOICE_BUS := "Voice"     # conversation_screen.gd plays here, so a change is heard at once
const VIDEO_BUS := "Video"     # video_player.gd
var music_volume := 127        # 0-127 (code default 127, 0xDA400)
var listener: Node3D = null    # the local player; null = the viewport's camera
var rng := RandomNumberGenerator.new()

var _meta := {}                # sounds.json: "id" -> {rate, frames, ms}
var _triggers := {}            # triggers.json (GAME.EXE tables)
var _streams := {}             # id -> AudioStreamWAV (preload_all; loaded on first use until it is done)
var _preload_task := -1
var _channels: Array = []      # per channel: {} (free) or {id, source, pos, left_ms, vol, pan}
var _players: Array[AudioStreamPlayer] = []
var _buses: PackedInt32Array = []
var _recording := false
var _log: Array = []
var _ambient_acc := 0.0
var _music := AudioStreamPlayer.new()
var _music_streams := {}
var music_track := 0           # the track asked for (0 = none)
var shuffling := false         # an arena's mix: another track at each track's end (play_shuffle)
var _mix_left: Array = []           # the tracks this round of the mix has still to play
const MIX_TRACKS := [2, 3, 4, 5, 6, 7, 8]   # every track on the CD


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	rng.randomize()
	effects_volume = Settings.effects_volume()
	music_volume = Settings.music_volume()
	creature_volume = Settings.creature_volume()
	dialogue_volume = Settings.dialogue_volume()
	for b: String in [VOICE_BUS, VIDEO_BUS]:
		AudioServer.add_bus()
		AudioServer.set_bus_name(AudioServer.bus_count - 1, b)
		AudioServer.set_bus_send(AudioServer.bus_count - 1, "Master")
	_apply_buses()
	for k in MODERN_CHANNELS:
		var bus := AudioServer.bus_count
		AudioServer.add_bus(bus)
		AudioServer.set_bus_name(bus, "Sfx%d" % k)
		AudioServer.set_bus_send(bus, "Master")
		AudioServer.add_bus_effect(bus, AudioEffectPanner.new())
		_buses.append(bus)
		var p := AudioStreamPlayer.new()
		p.bus = "Sfx%d" % k
		add_child(p)
		_players.append(p)
		_channels.append({})
	add_child(_music)
	_music.finished.connect(func() -> void:   # code: the CD poll re-plays a finished track (it loops)
		if shuffling:
			_next_in_mix()
		elif music_track > 0 and _music.stream != null:
			_music.play())


func _data(nm: String) -> Dictionary:
	var v: Variant = Data.read_json(Data.build_dir.path_join("sounds").path_join(nm))
	return v if v is Dictionary else {}


## The GAME.EXE sound tables (build/sounds/triggers.json).
func triggers() -> Dictionary:
	if _triggers.is_empty():
		_triggers = _data("triggers.json")
	return _triggers


func length_ms(id: int) -> float:
	if _meta.is_empty():
		_meta = _data("sounds.json")
	return float(_meta.get(str(id), {}).get("ms", 0.0))


## Every sound read ahead on a worker thread as the first level opens (a hitch before the first jump's sound on a slower
## PC): each was read from the disk the moment it first played. All of them are 8 MB.
func preload_all() -> void:
	if _preload_task != -1 or not enabled:
		return
	length_ms(0)
	triggers()
	if _meta.is_empty():
		return   # no converted data yet: asked again by the next level
	var dir: String = Data.build_dir.path_join("sounds")
	var ids: Array = _meta.keys()
	_preload_task = WorkerThreadPool.add_task(func() -> void:
		var got := {}
		for id: String in ids:
			var s := load_wav(dir.path_join(id + ".wav"))
			if s != null:
				got[int(id)] = s
		_preloaded.call_deferred(got))


func _preloaded(got: Dictionary) -> void:
	_streams.merge(got)   # one already played keeps its stream


func _exit_tree() -> void:
	if _preload_task != -1:
		WorkerThreadPool.wait_for_task_completion(_preload_task)
		_preload_task = -2


func _stream(id: int) -> AudioStream:
	if not _streams.has(id):
		var path := Data.build_dir.path_join("sounds/%d.wav" % id)
		_streams[id] = load_wav(path)
	return _streams[id]


## A converted WAV (sounds, voices, video audio), null if missing. (a warning per voice line): in a third of the files
## the RIFF size is short of the file (an odd data chunk's pad byte, or a data chunk that runs past it); Godot warns
## "file size N is larger than the expected size". The RIFF size is set to the file's own before decoding; no byte is
## dropped (dropping them cut real samples off: "p_position > length").
static func load_wav(path: String) -> AudioStreamWAV:
	if not FileAccess.file_exists(path):
		return null
	var b := FileAccess.get_file_as_bytes(path)
	if b.size() >= 12 and b.slice(0, 4).get_string_from_ascii() == "RIFF" and b.decode_u32(4) + 8 != b.size():
		b.encode_u32(4, b.size() - 8)
	return AudioStreamWAV.load_from_buffer(b)


# --- the original's maths -----------------------------------------------------------------------------------

static var acute_hearing := false   # the player's advantage (ADV 19, +0x194): range x 1024/127, not 768/127


static func range_units(r: int) -> int:
	return r * (1024 if acute_hearing else 768) / 127


static func volume_for(d: int, r_units: int) -> int:
	if d < NEAR:
		return 127
	return clampi(127 - d * 127 / maxi(r_units, 1), 0, 127)


## rel: the source's angle from the listener's heading in 2048ths of a turn (-1024..1024, + = left).
static func pan_for(rel: int) -> int:
	var a := absi(rel) % 2048
	if a > 1024:
		a = 2048 - a
		rel = -rel
	if a > 512:
		a = 1024 - a   # behind mirrors in front
	return 64 - a * 63 / 512 if rel > 0 else 64 + a * 63 / 512


func _ear() -> Node3D:
	if listener != null and is_instance_valid(listener) and listener.is_inside_tree():
		return listener
	return get_viewport().get_camera_3d() if get_viewport() else null


## [volume, pan] for a sound at `pos` heard by the listener; volume -1 when it is out of range R.
func _mix(pos: Vector3, r_units: int) -> Array:
	var ear := _ear()
	if ear == null:
		return [127, 64]
	var at := ear.global_position
	var d := MonsterMath.dist3d(at, pos)
	if d >= r_units:
		return [-1, 64]
	var f := -ear.global_basis.z
	var heading := atan2(-f.x, -f.z)
	var rel := 0
	if d > 0:
		rel = int(round(wrapf(MonsterMath.yaw_to(at, pos) - heading, -PI, PI) * 2048.0 / TAU))
	return [volume_for(d, r_units), pan_for(rel)]


# --- playing -------------------------------------------------------------------------------------------------

## The game's entry point (0x1CBD4): sound `id` from `source` (null or the listener = the player's own sound, full
## volume, centred). Nothing when sound is off; a non-player source 768 units or more away is skipped. Returns true if
## it started. The sounds heard over and over (the jump grunt, footsteps, the landing thud, swings, blows and misses)
## play with a small random pitch and volume change each time so they don't grate; the original plays them identically
## (Settings.original_sound() keeps that). The ids come from the game's own tables.
const PITCH_JITTER := 0.06        # +-6%
const VOLUME_JITTER_DB := 1.5     # +-1.5 dB
const JUMP_LAND_IDS := [400, 401, 431]
var _varied: Dictionary = {}
var _original_sound: Variant = null


func varies(id: int) -> bool:
	if _varied.is_empty():
		for i: int in JUMP_LAND_IDS:
			_varied[i] = true
		for tname: String in ["footsteps", "swing", "hit_creature", "hit_weapon"]:
			for v: Variant in _table(tname):
				if v != null and int(v) > 0:
					_varied[int(v)] = true
		for l: Variant in _table("miss_ids"):
			if l is Array:
				for v: Variant in l:
					_varied[int(v)] = true
		_varied[BARE_HANDS_SWING] = true
	return _varied.has(id)


## [pitch scale, volume change in dB] for one play of sound `id`.
func variation_for(id: int) -> Array:
	if _original_sound == null:
		_original_sound = Settings.original_sound()
	if _original_sound or not varies(id):
		return [1.0, 0.0]
	return [1.0 + rng.randf_range(-PITCH_JITTER, PITCH_JITTER), rng.randf_range(-VOLUME_JITTER_DB, VOLUME_JITTER_DB)]


## : the blow's hit sounds (0x43E0C's table) a little louder in modern; 439 (short blades, bare hands, a creature's
## bite) is the original's faintest and gets more. Original sound: as they are.
const HIT_GAIN_DB := 6.0
const FAINT_HIT_GAIN_DB := {439: 10.0}
const HIT_SOUNDS := [433, 434, 435, 436, 437, 438, 439, 440, 441, 442]


func gain_db(id: int) -> float:
	if _original_sound == null:
		_original_sound = Settings.original_sound()
	if _original_sound or not id in HIT_SOUNDS:
		return 0.0
	return float(FAINT_HIT_GAIN_DB.get(id, HIT_GAIN_DB))


func play(id: int, source: Node3D = null, cry := false) -> bool:
	var own := source == null or source == _ear() or source == listener
	_record(id, source)
	if not enabled or id <= 0:
		return false
	if own:
		return _start(id, null, Vector3.ZERO, RANGE, false, cry)
	if MonsterMath.dist3d(_ear().global_position if _ear() else source.global_position, source.global_position) >= CULL:
		return false
	return _start(id, source, source.global_position, RANGE, false, cry)


## A loud sound heard `units` away, fading evenly over that distance (the tower bell).
func play_far(id: int, source: Node3D, units: int) -> bool:
	_record(id, source)
	if not enabled or id <= 0:
		return false
	return _start(id, source, source.global_position, units * 127 / 768)


## A sound at a fixed point (the ambient sounds at path nodes, 0x1CDA5).
func play_at(id: int, pos: Vector3, r := RANGE) -> bool:
	_record(id, null, pos)
	if not enabled or id <= 0:
		return false
	return _start(id, null, pos, r, true)


func _start(id: int, source: Node3D, pos: Vector3, r: int, positioned := false, cry := false) -> bool:
	var ms := length_ms(id)
	if ms <= 0.0:
		return false   # no such sound (or no converted data)
	var placed := source != null or positioned
	var mix := _mix(pos, range_units(r)) if placed else [127, 64]
	if mix[0] < 0:
		return false   # code: a one-shot out of range isn't started
	for k in channel_limit():
		if _channels[k].is_empty():
			var vary: Array = variation_for(id)
			_channels[k] = {"id": id, "source": source, "pos": pos, "placed": placed, "range": range_units(r),
				"left_ms": ms / float(vary[0]), "vol": mix[0], "pan": mix[1], "vary_db": float(vary[1]) + gain_db(id), "cry": cry}
			_apply(k)
			var s := _stream(id)
			if s:
				_players[k].stream = s
				_players[k].pitch_scale = float(vary[0])
				_players[k].play()
			return true
	return false   # code: all 6 busy: dropped


func _apply(k: int) -> void:
	var c: Dictionary = _channels[k]
	var lin := float(c["vol"]) / 127.0 * float(effects_volume) / 127.0
	if c.get("cry", false):
		lin *= float(creature_volume) / 127.0
	_players[k].volume_db = (linear_to_db(lin) + float(c.get("vary_db", 0.0))) if lin > 0.0 else -80.0
	var pan := AudioServer.get_bus_effect(_buses[k], 0) as AudioEffectPanner
	if pan:
		pan.pan = clampf((float(c["pan"]) - 64.0) / 63.0, -1.0, 1.0)


func _stop(k: int) -> void:
	_channels[k] = {}
	_players[k].stop()


## Recompute volume and pan of every playing positioned sound (0x1C54E); stop those out of range.
func update_channels() -> void:
	for k in _channels.size():
		var c: Dictionary = _channels[k]
		if c.is_empty() or not c["placed"]:
			continue
		var src: Variant = c["source"]
		if src != null and is_instance_valid(src) and (src as Node3D).is_inside_tree():
			c["pos"] = (src as Node3D).global_position
		var mix := _mix(c["pos"], c["range"])
		if mix[0] < 0:
			_stop(k)
			continue
		if mix[0] != c["vol"] or mix[1] != c["pan"]:
			c["vol"] = mix[0]
			c["pan"] = mix[1]
			_apply(k)


## Time passes for the channels (ms): finished ones free up.
func advance(ms: float) -> void:
	for k in _channels.size():
		if not _channels[k].is_empty():
			_channels[k]["left_ms"] -= ms
			if _channels[k]["left_ms"] <= 0.0:
				_stop(k)


func _process(delta: float) -> void:
	advance(delta * 1000.0)
	update_channels()


func busy_channels() -> int:
	var n := 0
	for c: Dictionary in _channels:
		n += 0 if c.is_empty() else 1
	return n


## The channel playing `id` (the first), or {}.
func channel_of(id: int) -> Dictionary:
	for c: Dictionary in _channels:
		if not c.is_empty() and int(c["id"]) == id:
			return c
	return {}


func channel_db(id: int) -> float:
	for k in _channels.size():
		if not _channels[k].is_empty() and int(_channels[k]["id"]) == id:
			return _players[k].volume_db
	return -80.0


func reset() -> void:
	for k in _channels.size():
		_stop(k)


## The effects master volume 0-127 (code: the digital master volume, 0x1BEC5). Not saved here: settings.gd does.
func set_effects_volume(v: int) -> void:
	effects_volume = clampi(v, 0, 127)
	_apply_buses()
	for k in _channels.size():
		if not _channels[k].is_empty():
			_apply(k)


func set_creature_volume(v: int) -> void:
	creature_volume = clampi(v, 0, 127)
	for k in _channels.size():
		if not _channels[k].is_empty():
			_apply(k)


func set_dialogue_volume(v: int) -> void:
	dialogue_volume = clampi(v, 0, 127)
	_apply_buses()


## the SOUND volume is the master of every sound but the music: the dialogue and the videos follow it too.
func _apply_buses() -> void:
	var all := effects_volume / 127.0
	for e: Array in [[VOICE_BUS, all * dialogue_volume / 127.0], [VIDEO_BUS, all]]:
		var b := AudioServer.get_bus_index(e[0])
		if b >= 0:
			AudioServer.set_bus_volume_db(b, linear_to_db(e[1]) if e[1] > 0.0 else -80.0)


# --------------------------------------------------------------------------------------------------------------------

func start_recording() -> void:
	_log = []
	_recording = true


func stop_recording() -> void:
	_recording = false


## Every request since start_recording(): [{id, source, pos}].
func recorded() -> Array:
	return _log


func recorded_ids() -> Array:
	var out := []
	for r: Dictionary in _log:
		out.append(int(r["id"]))
	return out


func _record(id: int, source: Node3D, pos := Vector3.ZERO) -> void:
	if _recording:
		_log.append({"id": id, "source": source, "pos": pos})


# --- which sound (tables from GAME.EXE, build/sounds/triggers.json) -------------------------------------------

func _table(nm: String) -> Array:
	var t: Variant = triggers().get(nm, [])
	return t if t is Array else []


## Footsteps (0x417C3): player 0's pair, alternating feet.
func footstep_id(foot: int) -> int:
	var t := _table("footsteps")
	return int(t[foot & 1]) if t.size() >= 2 else 0


## The player's swing (0x49567) by weapon type; -1 = bare hands (418, 0x49506). 0 = none (ranged weapons).
func swing_id(weapon_type: int) -> int:
	if weapon_type < 0:
		return BARE_HANDS_SWING
	var t := _table("swing")
	return int(t[weapon_type]) if weapon_type < t.size() and t[weapon_type] != null else 0


## A blow lands (0x43E0C): by the player's weapon type (bare hands = type 15), or by the attacking creature's type.
func hit_id(attacker: Node) -> int:
	if attacker != null and attacker.has_method("creature_type"):
		var t := _table("hit_creature")
		var c: int = attacker.creature_type()
		return int(t[c]) if c >= 0 and c < t.size() else 0
	var w := _table("hit_weapon")
	var wt := 15
	if attacker != null and attacker.get("combat") != null and int(attacker.combat.weapon_type) >= 0:
		wt = int(attacker.combat.weapon_type)
	elif attacker != null and attacker.is_in_group("net_remote") and attacker.get("stats") is Dictionary \
			and int(attacker.stats.get("weapon_type", -1)) >= 0:
		wt = int(attacker.stats["weapon_type"])   # another machine's player or bot: the weapon its STATS report
	return int(w[wt]) if wt < w.size() else 0


## A blow misses (0x43E6A): by the target's creature flag, 0 -> one of 3, 1 -> one of 9. The player's own entry is
## creature type 0 (assumed: the player's +0x24E looks like 0 in single player).
func miss_id(target: Node, roll: RandomNumberGenerator = null) -> int:
	var flags := _table("miss_flag")
	var lists := _table("miss_ids")
	var c: int = target.creature_type() if target != null and target.has_method("creature_type") else 0
	if flags.is_empty() or lists.size() < 2 or c < 0 or c >= flags.size():
		return 0
	var l: Array = lists[0] if int(flags[c]) == 0 else lists[1]
	var r := roll if roll else rng
	return int(l[r.randi_range(0, l.size() - 1)])


## A creature's sound (0x48749): slot 0 idle, 1 attack, 2 hurt, 3 death.
func monster_id(type: int, slot: int) -> int:
	var t := _table("monster_sets")
	return int(t[type][slot]) if type >= 0 and type < t.size() and slot >= 0 and slot < 4 else 0


## code (0x48749 with its first argument 0): such a call plays only when rand() <= 2000 (about 6%).
func monster_sound(m: Node3D, slot: int, always: bool, roll: RandomNumberGenerator = null) -> bool:
	var r := roll if roll else rng
	if not always and r.randi_range(0, RAND_MAX) > 2000:
		return false
	return play(monster_id(m.creature_type(), slot), m, true)


## The player is hurt (0x4382C / 0x43846): rand() < 30000 (91.5%), 421/422 male, 423/424 female.
func hurt_id(sex: String, roll: RandomNumberGenerator = null) -> int:
	var r := roll if roll else rng
	if r.randi_range(0, RAND_MAX) >= 30000:
		return 0
	return (423 if sex == "F" else 421) + r.randi_range(0, 1)


## Not original: a player's death cry in a network game, where no death video (and its sound) follows. The death
## screams the code never plays: 425/426 male, 427/428 female (assumed: laid out as the hurt cries).
func death_id(sex: String, roll: RandomNumberGenerator = null) -> int:
	var r := roll if roll else rng
	return (427 if sex == "F" else 425) + r.randi_range(0, 1)


## Spells: call these where a spell launches and where it lands. The element's sound
## slot is s = {0, 1, 3, 2, 4}[element]: launch 404 + s (0x275F9), impact 409 + s (0x278A9).
const SPELL_SLOT := [0, 1, 3, 2, 4]


func spell_launch(element: int, source: Node3D = null) -> bool:
	return play(404 + SPELL_SLOT[element], source) if element >= 0 and element < 5 else false


func spell_impact(element: int, source: Node3D = null) -> bool:
	return play(409 + SPELL_SLOT[element], source) if element >= 0 and element < 5 else false


# --- ambient sounds (0x1CDA5, called every frame from the main loop at 0x132F5) -------------------------------

## Per physics frame while walking: at the game's 30 Hz, rand() <= 200 plays a random entry of the ambient table
## at a path node (see ambient_fire).
func ambient_step(delta: float, nodes: PackedVector3Array) -> void:
	_ambient_acc += delta * GAME_FPS
	while _ambient_acc >= 1.0:
		_ambient_acc -= 1.0
		if rng.randi_range(0, RAND_MAX) <= AMBIENT_ROLL:
			ambient_fire(nodes)


## code (0x1A554): the nodes 64-600 units from the player are counted, and the game then uses that COUNT as an
## index into the whole node table (a slip in the original: the sound plays at node[count], which may be far
## away and then quiet or not started). Copied as is. Returns the node index used, or -1.
func ambient_fire(nodes: PackedVector3Array) -> int:
	var ear := _ear()
	if ear == null or nodes.is_empty():
		return -1
	var at := ear.global_position
	var n := 0
	for p in nodes:
		var d := MonsterMath.dist3d(at, p)
		if d >= AMBIENT_NEAR and d <= AMBIENT_FAR:
			n += 1
	if n == 0 or n >= nodes.size():
		return -1   # none in range; past the table's end (assumed: the original reads beyond it)
	var t := _table("ambient")
	if t.is_empty():
		return -1
	play_at(int(t[rng.randi_range(0, t.size() - 1)]), nodes[n])
	return n


# --- music ----------------------------------------------------------------------------------------------------

## Play CD track `track` looping (0x1BEFB); the same track already playing carries on. 0 stops.
func play_music(track: int) -> void:
	if track == music_track and not shuffling and (_music.playing or music_volume <= MUSIC_OFF_AT):
		return
	shuffling = false
	music_track = track
	_refresh_music(true)


## An arena match's music (level_viewer.gd start_music): the CD's tracks in a random order, all of them once before
## any comes again and never one twice running. Each machine mixes its own.
func play_shuffle() -> void:
	shuffling = true
	_next_in_mix()


func _next_in_mix() -> void:
	if _mix_left.is_empty():
		_mix_left = MIX_TRACKS.filter(func(t: int) -> bool: return _music_stream(t) != null)
		_mix_left.shuffle()
		if _mix_left.size() > 1 and _mix_left.back() == music_track:
			_mix_left.push_front(_mix_left.pop_back())
	music_track = int(_mix_left.pop_back()) if not _mix_left.is_empty() else 0
	_refresh_music(true)


func stop_music() -> void:
	shuffling = false
	music_track = 0
	_music.stop()


func music_playing() -> bool:
	return _music.playing


## Music volume 0-127; at 10 or below the music stops (code: the CD is stopped, not muted), above it plays again.
func set_music_volume(v: int) -> void:
	music_volume = clampi(v, 0, 127)
	_refresh_music(false)


func _refresh_music(restart: bool) -> void:
	if music_track <= 0 or music_volume <= MUSIC_OFF_AT:
		_music.stop()
		return
	_music.volume_db = linear_to_db(float(music_volume) / 127.0)
	if restart or not _music.playing:
		var s := _music_stream(music_track)
		if s == null:
			_music.stop()
			return
		if s is AudioStreamOggVorbis:
			(s as AudioStreamOggVorbis).loop = not shuffling
		_music.stream = s
		_music.play()


func _music_stream(track: int) -> AudioStream:
	if not _music_streams.has(track):
		var path := Data.build_dir.path_join("music/Track%02d.ogg" % track)
		var s: AudioStreamOggVorbis = AudioStreamOggVorbis.load_from_file(path) if FileAccess.file_exists(path) else null
		if s:
			s.loop = true
		_music_streams[track] = s
	return _music_streams[track]
