extends RefCounted
## The original's MULT06 lists every N row for co-op, lets the host turn monsters off and pick any point budget
## (MULT07, 0x3471A). With CO-OP MODERN:
## - the level list offers only the levels the host has earned: the level after the highest one finished on this
##   machine (Settings.campaign_done, written at each level's end) or the level a personal character has reached
##   ("play"), at least 1; mod maps are always offered. Saved games and classes don't count: a class can start on any
##   level, and a save of it then claims a level nobody finished.
## - monsters stay on
## - the point budget is single player's (5000, NetRules.DEFAULT_POINTS: a single-player class is worth 5000).
## CO-OP ORIGINAL keeps the original's choices.

const PersonalSave := preload("res://scripts/personal_save.gd")
const SettingsS := preload("res://scripts/settings.gd")
const NetRules := preload("res://scripts/net_rules.gd")

const POINTS := NetRules.DEFAULT_POINTS


## The highest level earned: the one after `done` (the highest play finished; play 7 is skipped, as advance_from
## does), or a personal character's "play" in `chars`; at least 1.
static func max_play(done: int, chars: Array) -> int:
	var best := 1
	if done > 0:
		best = 8 if done + 1 == 7 else done + 1
	for e: Variant in chars:
		if e is Dictionary:
			best = maxi(best, int((e as Dictionary).get("play", 1)))
	return best


## This machine's highest level earned.
static func host_play() -> int:
	return max_play(SettingsS.campaign_done(), PersonalSave.entries())


## The campaign rows up to `top` (mod maps always).
static func filter_rows(rows: Array, top: int) -> Array:
	return rows.filter(func(r: Dictionary) -> bool:
		return str(r.get("source", "")) == "mod" or int(r.get("play", 1)) <= top)
