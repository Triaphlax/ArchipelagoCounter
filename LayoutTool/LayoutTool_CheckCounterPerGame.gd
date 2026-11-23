class_name LayoutTool_CheckCounterPerGame
extends LayoutTool_CheckCounter

@export var show_in_test_mode := false
@export var progress_bar: ProgressBar
@export var progress_label: Label
@export var progress_bar_container: Control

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
	var display_game := ""
	if Counter.test_mode_active and show_in_test_mode and Counter.test_game_slot != "":
		display_game = Counter.test_game_slot
	elif game in Counter.playerNames:
		display_game = game

	if display_game != "":
		modulate.a = 1.0
		if display_game == game:
			update_text(Counter.game_checks.get(game, 0), Counter.total_game_checks.get(game, 0))
		else:
			text = text_format.format([
				0,
				0,
				display_game,
				get_full_game_name(display_game)
			])
		update_progress_display(display_game, true)
	elif Counter.test_mode_active and show_in_test_mode:
		modulate.a = 1.0
		text = text_format.format([0, 0, "", "Game"])
		update_progress_display("", true)
	else:
		modulate.a = 0.0
		update_progress_display("", false)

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

func update_progress_display(slot_name: String, is_visible: bool) -> void:
	if progress_bar == null or progress_label == null or progress_bar_container == null:
		return

	progress_bar_container.visible = (
		game in Counter.playerNames
		or (Counter.test_mode_active and show_in_test_mode)
	)
	progress_bar.modulate.a = 1.0 if is_visible else 0.0
	progress_label.modulate.a = 1.0 if is_visible else 0.0

	if not is_visible:
		progress_bar.value = 0.0
		progress_label.text = ""
		return

	var checks: int = Counter.game_checks.get(slot_name, 0)
	var total_checks: int = Counter.total_game_checks.get(slot_name, 0)
	var percentage_tenths := 0
	if total_checks > 0:
		percentage_tenths = roundi(float(checks) / float(total_checks) * 1000.0)

	var digit_count := maxi(5, len(str(total_checks)))
	var checks_text := str(checks).pad_zeros(digit_count)
	var total_checks_text := str(total_checks).pad_zeros(digit_count)
	var percentage_text := str(int(percentage_tenths / 10)).pad_zeros(2)
	percentage_text += ".{0}".format([percentage_tenths % 10])

	progress_bar.value = clampf(
		float(percentage_tenths) / 10.0,
		progress_bar.min_value,
		progress_bar.max_value
	)
	progress_label.text = "{0} / {1} ({2}%)".format([
		checks_text,
		total_checks_text,
		percentage_text
	])

func change_game(active_players: Array):
	var player_count = active_players.size()
	if player_count > 1:
		game = "Too many games!!!"
	elif player_count == 0:
		game = ""
	else:
		game = Counter.get_slot_from_id(active_players[0])
	update()
		
