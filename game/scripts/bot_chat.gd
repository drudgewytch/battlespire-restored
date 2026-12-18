extends RefCounted
## The bots' optional taunts (Settings BOT CHAT, off by default). Short lines of our own writing, sent through the chat
## room's own path from the bot's slot (net_session.gd _relay_chat), at most one per bot every COOLDOWN_MS. Nothing
## here names a person or the story.

const Settings := preload("res://scripts/settings.gd")
const COOLDOWN_MS := 8000
# a few in the setting's voice, most plain (our own writing, no spoilers)
const KILL := ["The Spire claims another.", "Too slow.", "Stay down.", "Another one for the tally.",
	"Akatosh grant you better aim.", "Sheathe that before you hurt yourself."]
const DEATH := ["Lucky blow.", "I'll find my way back.", "Well struck.", "By the Nine, that stung.", "Next time."]

var rng := RandomNumberGenerator.new()
var _last := {}   # slot -> ms


func _init() -> void:
	rng.randomize()


func on_kill(mgr: Node, killer: int, victim: int) -> void:
	if not Settings.bot_chat():
		return
	_say(mgr, killer, KILL[rng.randi() % KILL.size()])
	if mgr.bots.has(victim) and rng.randf() < 0.4:
		_say(mgr, victim, DEATH[rng.randi() % DEATH.size()])


func _say(mgr: Node, slot: int, text: String) -> void:
	var now := int(mgr.clock_ms)
	if now - int(_last.get(slot, -COOLDOWN_MS)) < COOLDOWN_MS:
		return
	_last[slot] = now
	mgr.net._relay_chat(slot, 0, text)
