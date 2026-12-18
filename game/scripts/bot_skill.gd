extends RefCounted
## The host's skill setting. It changes only how a bot uses its character (reaction, aim, lead, turn rate, how often it
## decides, how well it picks a swing, how much it strafes, whether it sprints: SKILLED up); stats never change.

const LEVELS := ["NOVICE", "AVERAGE", "SKILLED", "EXPERT", "MASTER"]
const TABLE := {
	"NOVICE": {"reaction_ms": 900.0, "aim_deg": 9.0, "lead": 0.0, "turn_deg": 180.0, "decide_hz": 3.0, "best_sector": 0.2, "strafe": 0.15, "memory_ms": 2000.0, "hear_m": 4.0, "dodge": 0.1, "sprint": false},
	"AVERAGE": {"reaction_ms": 650.0, "aim_deg": 6.0, "lead": 0.4, "turn_deg": 260.0, "decide_hz": 4.0, "best_sector": 0.45, "strafe": 0.35, "memory_ms": 3000.0, "hear_m": 5.0, "dodge": 0.3, "sprint": false},
	"SKILLED": {"reaction_ms": 450.0, "aim_deg": 4.0, "lead": 0.7, "turn_deg": 360.0, "decide_hz": 6.0, "best_sector": 0.7, "strafe": 0.6, "memory_ms": 4000.0, "hear_m": 6.0, "dodge": 0.55, "sprint": true},
	"EXPERT": {"reaction_ms": 300.0, "aim_deg": 2.5, "lead": 0.9, "turn_deg": 480.0, "decide_hz": 8.0, "best_sector": 0.85, "strafe": 0.75, "memory_ms": 5000.0, "hear_m": 6.0, "dodge": 0.75, "sprint": true},
	"MASTER": {"reaction_ms": 180.0, "aim_deg": 1.2, "lead": 1.0, "turn_deg": 600.0, "decide_hz": 10.0, "best_sector": 0.95, "strafe": 0.9, "memory_ms": 6000.0, "hear_m": 7.0, "dodge": 0.9, "sprint": true},
}
const DEFAULT := "AVERAGE"


static func get_level(name: String) -> Dictionary:
	return TABLE.get(name.to_upper(), TABLE[DEFAULT])


static func next(name: String, step := 1) -> String:
	var i := LEVELS.find(name.to_upper())
	return LEVELS[posmod((i if i >= 0 else 1) + step, LEVELS.size())]
