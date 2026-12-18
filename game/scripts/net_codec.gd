extends RefCounted
## In-level network messages: the original's packet types (names kept so every rule traces to its handler)
## and the binary snapshots. Reliable events travel as Variant arrays led by the type (net_session.gd `send_game`); the
## two streams the original sends unreliably and often travel as compact binary (`send_fast`): LocalData (the own
## avatar, type 4) and MonsterMove (the host's creatures, type 20).
##
## Units are the original's: positions in world units (1 unit = 1 cm in the port), rounded to int as 0x755A0 + fistp
## does; yaw as a u16 of 2048 to the turn (0x7FF mask). The original's LocalData variants (types 1, 4-11: deltas and
## partial packets every 3 ticks, an absolute one every 36) and its one-creature round-robin are not copied: every
## snapshot is absolute, so a lost one costs nothing.

const MARK := 0xFF   # first byte of a binary packet: never a Variant type header (those are < 0x40)

enum T {
	LOCAL_DATA = 4, USER_SPELL = 12, MONSTER_SPELL = 13, INTERNAL_SPELL = 14,
	U2U_ATTACK = 15, M2U_ATTACK = 16, U2M_ATTACK = 17, MONSTER_MOVE = 20, USER_KNOCK = 21, MONSTER_KNOCK = 22,
	USER_DEATH = 23, MONSTER_DEATH = 24, STATS = 39, FIRE_ARROW = 46, ARROW_HIT = 47, ARROW_STUCK = 48,
	DISPEL_SIGIL = 59, SUMMON = 63,
	CREATURE_TABLE = 110, CREATURE_SPAWN = 111, CREATURE_HURT = 112,
	# The shared world and the co-op flow
	TRIGGER = 18, DESTROY_ITEM = 26, PICK_ITEM = 27, MOVE_ITEM = 28, DROP_ITEM = 29,
	ENTER = 50, LEAVE = 51, ENTER_GRANTED = 52, ENTER_DENIED = 53, LEVEL_ADVANCE = 54, SUBMAP = 55,
	LEVEL_SPECIFIC = 58, REGENERATE = 62,
	ITEM_TABLE = 113, RESYNC_REQ = 114, RESYNC = 115, MISS = 116, HOLDER_ADD = 117, RESPAWN = 118,
	# A blow landed on a player or bot: [119, victim slot] (every other machine shows its blood)
	PLAYER_HURT = 119,
	# Capture the flag: [61, slot, action 0-6, flag 0 blue / 1 red]
	CAPTURE_FLAG = 61,
	# co-op campaign parity, one envelope with a sub-kind (net_coop.gd): [90, slot, kind, ...]
	COOP = 90,
	# A client's character at every start, for the host's checks (net_world.gd): [91, slot, summary]
	CHARACTER = 91,
}

## Game messages the session hands to the world (the lobby's own types 2, 35, 37, 38, 43, 60, 100-103 stay there).
static func is_game_type(t: int) -> bool:
	return (t >= 4 and t <= 99 and t not in [35, 37, 38, 43, 60]) or (t >= 110 and t <= 119)


# --- state word (0x6438D | 0x6448A) -------------------------------------------------------------------------------

enum Pose { NORMAL = 0, SWING = 1, KNOCK = 2, DUCK = 3, CAST = 4, JUMP = 5 }
const S_SNEAK := 0x8          # footsteps muted (0x5E15F)
const S_REFLECT := 0x10
const S_SIGIL := 0x20         # sigil parker
const S_INVISIBLE := 0x100
const S_LANTERN := 0x200
const S_CLOAK := 0x400
const S_SHIELD := 0x800       # port: under a respawn shield (shield_hidden; sent with S_INVISIBLE, which draws it)
const POSE_MASK := 0x7
const DUCK_EYE := 50          # code: ducking when the eye is under 50 units


static func pose(state: int) -> int:
	return state & POSE_MASK


## A player or bot under a respawn shield (player.gd) is unseen: by people (the state word's invisible bit), by bots
## (bot_manager.gd enemies_of, bot_brain.gd) and by creatures (monster_ai.gd). The match start's locked shield hides no
## one: everyone waits out the setup time in view. A remote player's figure knows its shield by the state word's
## S_SHIELD bit (remote_player.gd spawn_shielded), apart from the Invisibility spell, so Detect Invisibility doesn't
## see through it. A peer of an older build sends no S_SHIELD (and ignores it): its shield is then only the invisible
## bit, as before.
static func shield_hidden(p: Node) -> bool:
	if p == null or not is_instance_valid(p):
		return false
	if p.get("spawn_shielded") == true:
		return true
	var shield: Variant = p.get("spawn_shield_ms")
	return shield != null and float(shield) > 0.0 and not bool(p.get("spawn_shield_locked"))


## The melee view states the code sends as the swing pose (0x643CC): 5 and 7-11, the swing itself.
static func swinging_state(view_state: int) -> bool:
	return view_state == 5 or (view_state >= 7 and view_state <= 11)


## The own avatar's state word: the pose (swing, knockback, ducking, casting, airborne, in that order of the code's
## tests) and the bits the others draw from.
static func state_word(p: Node) -> int:
	var w: int = Pose.NORMAL
	var cb: Variant = p.get("combat")
	var cs: Variant = p.get("caster")
	if cb != null and (bool(cb.punching) or swinging_state(int(cb.state))):
		w = Pose.SWING
	elif float(p.get("net_push_ms") if p.get("net_push_ms") != null else 0.0) > 0.0:
		w = Pose.KNOCK
	elif int(p.get("eye_units") if p.get("eye_units") != null else 72) < DUCK_EYE:
		w = Pose.DUCK
	elif cs != null and float(cs.cast_ms) >= 0.0:
		w = Pose.CAST
	elif p is CharacterBody3D and airborne(p as CharacterBody3D):
		w = Pose.JUMP
	var st: Dictionary = p.get("stats") if p.get("stats") is Dictionary else {}
	var fl := int(st.get("flags", 0))
	if bool(st.get("sneak", false)):
		w |= S_SNEAK
	if fl & 0x8000:            # Spells.F_REFLECTION
		w |= S_REFLECT
	var shielded := shield_hidden(p)
	if fl & 0x20 or shielded:
		w |= S_INVISIBLE
	if shielded:
		w |= S_SHIELD
	if bool(st.get("lantern", preload("res://scripts/settings.gd").lantern_lit_at_start(Net.active(), Net.settings))):   # as player.gd
		w |= S_LANTERN
	if int(st.get("cloak", 0)) != 0:
		w |= S_CLOAK
	if bool(st.get("sigil_parker", false)):
		w |= S_SIGIL   # parking a sigil with its amulet (record +0x4C, 0x5B684)
	return w


## Airborne as the code's record (+0x48) has it: a jump (walker.gd `airborne`), or no floor within the floor probe's
## reach (STEP_DOWN) under the feet. Not is_on_floor() alone: the walker climbs a slope by step-ups (the code's floor
## probe, walker.gd _try_step_up), which leave it false for the whole ramp, so a figure walking up a ramp showed the
## J set and seemed to float up it (bot videos). Not while swimming (the Z set).
const AIR_PROBE := 0.30   # m under the feet: STEP_DOWN (0.25) and a little for a fresh step down a slope


static func airborne(p: CharacterBody3D) -> bool:
	if bool(p.get("swimming")) or p.is_on_floor():
		return false
	if bool(p.get("airborne")):
		return true
	if p.has_method("standing_on_floor") and bool(p.call("standing_on_floor")):
		return false   # held at a ledge's edge
	if not p.is_inside_tree():
		return true
	var q := PhysicsRayQueryParameters3D.create(p.global_position + Vector3(0, 0.05, 0), p.global_position - Vector3(0, AIR_PROBE, 0), 1, [p.get_rid()])
	return p.get_world_3d().direct_space_state.intersect_ray(q).is_empty()


# --- units ---------------------------------------------------------------------------------------------------------

static func to_units(m: float) -> int:
	return int(roundf(m * 100.0))


static func yaw_code(rad: float) -> int:
	return int(roundf(fposmod(rad, TAU) / TAU * 2048.0)) & 0x7FF


static func yaw_rad(code: int) -> float:
	return float(code & 0x7FF) * TAU / 2048.0


static func _put_pos(b: StreamPeerBuffer, p: Vector3) -> void:
	b.put_32(to_units(p.x))
	b.put_32(to_units(p.y))
	b.put_32(to_units(p.z))


static func _get_pos(b: StreamPeerBuffer) -> Vector3:
	var x := b.get_32()
	var y := b.get_32()
	var z := b.get_32()
	return Vector3(x, y, z) / 100.0


# --- binary snapshots ----------------------------------------------------------------------------------------------

## LocalData (type 4; the original's absolute variant 0x6592A plus the state word): 25 bytes.
static func pack_local(slot: int, seq: int, t_ms: int, pos: Vector3, yaw: float, state: int) -> PackedByteArray:
	var b := StreamPeerBuffer.new()
	b.put_u8(MARK)
	b.put_u8(T.LOCAL_DATA)
	b.put_u8(slot)
	b.put_u16(seq & 0xFFFF)
	b.put_u32(t_ms & 0xFFFFFFFF)
	_put_pos(b, pos)
	b.put_u16(yaw_code(yaw))
	b.put_u16(state & 0xFFFF)
	return b.data_array


const ANIMS := ["walk", "attack", "stun", "special", "death"]
const CF_HIDDEN := 0x1        # TELEPORT_n / out of the level
const CF_INVISIBLE := 0x2     # the creature's Invisibility flag (drawn only with Detect Invisibility)
const CF_CLOAK := 0x4
const CF_NO_TALK := 0x8       # the host's creature refuses Select (monster_ai.gd refuses_talk)
const CF_FLEEING := 0x10       # that refusal is a flight, no Personality roll (player.gd talk_round)
const ROW_BYTES := 18
const MAX_ROWS := 60          # rows per packet (under ENet's 1 KB fragment size... about 1.1 KB at most)


## MonsterMove (type 20; the host's 0x66ACA, batched): rows {id, pos, yaw, anim (ANIMS index), flags}.
static func pack_creatures(t_ms: int, rows: Array) -> PackedByteArray:
	var b := StreamPeerBuffer.new()
	b.put_u8(MARK)
	b.put_u8(T.MONSTER_MOVE)
	b.put_u32(t_ms & 0xFFFFFFFF)
	b.put_u8(mini(rows.size(), 255))
	for i in mini(rows.size(), 255):
		var r: Dictionary = rows[i]
		b.put_u16(int(r["id"]) & 0xFFFF)
		_put_pos(b, r["pos"])
		b.put_u16(yaw_code(float(r["yaw"])))
		b.put_u8(int(r.get("anim", 0)) & 0xFF)
		b.put_u8(int(r.get("flags", 0)) & 0xFF)
	return b.data_array


## A binary packet back to a dictionary ({} for anything malformed): {"t", ...}.
static func unpack(data: PackedByteArray) -> Dictionary:
	if data.size() < 2 or data[0] != MARK:
		return {}
	var b := StreamPeerBuffer.new()
	b.data_array = data
	b.seek(2)
	match int(data[1]):
		T.LOCAL_DATA:
			if data.size() != 25:
				return {}
			var slot := b.get_u8()
			var seq := b.get_u16()
			var t := b.get_u32()
			var pos := _get_pos(b)
			return {"t": T.LOCAL_DATA, "slot": slot, "seq": seq, "time": t, "pos": pos, "yaw": yaw_rad(b.get_u16()),
				"state": b.get_u16()}
		T.MONSTER_MOVE:
			if data.size() < 7:
				return {}
			var t := b.get_u32()
			var n := b.get_u8()
			if data.size() != 7 + n * ROW_BYTES:
				return {}
			var rows := []
			for i in n:
				var id := b.get_u16()
				var pos := _get_pos(b)
				var yaw := yaw_rad(b.get_u16())
				var anim := b.get_u8()
				var fl := b.get_u8()
				rows.append({"id": id, "pos": pos, "yaw": yaw, "anim": anim, "flags": fl})
			return {"t": T.MONSTER_MOVE, "time": t, "rows": rows}
	return {}


# --- reliable messages: field checks --------------------------------------------------------------------------------

## A Vector3 from the wire (Variant arrays carry Vector3 natively), else `dflt`.
static func vec(v: Variant, dflt := Vector3.ZERO) -> Vector3:
	return v if v is Vector3 and (v as Vector3).is_finite() else dflt


## A place a client may name: a finite Vector3 inside the world (no level reaches WORLD_M from the origin; a snapshot's
## 32-bit centimetres could say 21 000 km).
const WORLD_M := 5000.0


static func pos_ok(v: Variant) -> bool:
	if not (v is Vector3) or not (v as Vector3).is_finite():
		return false
	var p: Vector3 = v
	return absf(p.x) <= WORLD_M and absf(p.y) <= WORLD_M and absf(p.z) <= WORLD_M


static func num(v: Variant, lo: int, hi: int, dflt := 0) -> int:
	return clampi(int(v), lo, hi) if (v is int or v is float) else dflt
