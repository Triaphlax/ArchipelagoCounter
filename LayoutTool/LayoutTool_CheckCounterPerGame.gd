class_name LayoutTool_CheckCounterPerGame
extends LayoutTool_CheckCounter

@export var show_in_test_mode := false

var game := ""

func _ready():
	Counter.update.connect(update)
	Counter.active_player_changed.connect(change_game)
	Counter.test_mode_changed.connect(update)
	Counter.test_game_changed.connect(update)
	update()
	await Counter.loaded()
	update()

func setGame(pgame):
	game = pgame
	update()

func update():
	if Counter.test_mode_active and show_in_test_mode and Counter.test_game_slot != "":
		modulate.a = 1.0
		text = text_format.format([
			0,
			0,
			Counter.test_game_slot,
			get_full_game_name(Counter.test_game_slot)
		])
	elif game not in Counter.playerNames:
		if Counter.test_mode_active and show_in_test_mode:
			modulate.a = 1.0
			text = text_format.format([0, 0, "", "Game"])
		else:
			modulate.a = 0.0
	else:
		modulate.a = 1.0
		update_text(Counter.game_checks[game], Counter.total_game_checks[game])

func update_text(checks: int, total_checks: int):
	var total_checks_digits := len(str(total_checks))
	var checks_str := str(checks).pad_zeros(total_checks_digits)
	var percent := str((float(checks) / float(total_checks)) * 100)
	percent = percent.pad_zeros(2)
	percent = percent.pad_decimals(2)

	var full_game_name := get_full_game_name(game)

	#var cpm := str(60.0 * (float(checks) / Counter.save.timer))
	#cpm = cpm.pad_decimals(4)

	text = text_format.format([checks, total_checks, game, full_game_name])

func get_full_game_name(slot_name: String) -> String:
	var full_game_name: String = Counter.settings.games.get(slot_name, slot_name)
	match slot_name:
		"OoT":
			full_game_name = "Ocarina of Time"
		"MonkeyBall":
			full_game_name = "Monkeyed Ball 2: Witty Subtitle"
		"SRCW":
			full_game_name = "Sonic Racing CrossWorlds"
	return full_game_name

func change_game(active_players: Array):
	var player_count = active_players.size()
	if player_count > 1:
		game = "Too many games!!!"
	elif player_count == 0:
		game = ""
	else:
		game = Counter.get_slot_from_id(active_players[0])
	update()
		
