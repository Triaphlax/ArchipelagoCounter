extends Node

const CounterScript = preload("res://Counter/Counter.gd")
const ItemScript = preload("res://LogMessage/LogMessage_Item.gd")
const SaveScript = preload("res://Save.gd")
const SettingsScript = preload("res://Settings.gd")

var failures: Array[String] = []


func _ready() -> void:
	call_deferred("_run_tests")


func _run_tests() -> void:
	_test_self_awards_are_omitted()
	_test_connected_game_without_items_gets_placeholder()
	_test_empty_connected_game_is_not_final_section()
	_test_game_with_item_does_not_get_placeholder()
	_test_item_flags_render_expected_icons()
	_test_world_connection_markers_and_tier_upgrades()
	_test_saved_log_seeds_world_connection_tiers()
	_test_same_game_items_do_not_create_world_connections()

	if failures.is_empty():
		print("Summary and world connection tests passed (8 tests).")
		get_tree().quit(0)
		return

	for failure in failures:
		push_error(failure)
	get_tree().quit(1)


func _test_self_awards_are_omitted() -> void:
	var counter := _new_counter("user://summary_self_awards_test.txt")
	counter.record_summary_connection("Jigsaw")
	counter.record_summary_connection("K-ON!")
	counter.record_summary_connection("DOOM")

	_append_item(counter, 1, 1, 1, "Jigsaw self item")
	_append_item(counter, 2, 2, 2, "K-ON! self item")
	_append_item(counter, 3, 3, 3, "DOOM self item")

	var summary := _finalize_and_read(counter, "user://summary_self_awards_test.txt")
	_assert(summary.is_empty(), "Self-awarded items should not add summary lines.")


func _test_connected_game_without_items_gets_placeholder() -> void:
	var counter := _new_counter("user://summary_no_items_test.txt")
	counter.record_summary_connection("Jigsaw")
	counter.record_summary_connection("Jigsaw")

	var summary := _finalize_and_read(counter, "user://summary_no_items_test.txt")
	_assert(summary.contains("# Jigsaw\n-# No new items"), "A connected game without checks should get one no-items placeholder.")
	_assert(summary.split("-# No new items", false).size() == 2, "Duplicate connections should not duplicate the no-items placeholder.")


func _test_empty_connected_game_is_not_final_section() -> void:
	var counter := _new_counter("user://summary_nonfinal_empty_game_test.txt")
	counter.record_summary_connection("Jigsaw")
	counter.record_summary_connection("K-ON!")

	var summary := _finalize_and_read(counter, "user://summary_nonfinal_empty_game_test.txt")
	_assert(
		summary.contains("# Jigsaw\n-# No new items\n\n# K-On! After School Live!!\n-# No new items"),
		"An empty connected game's placeholder should be followed by the next game's summary section."
	)


func _test_game_with_item_does_not_get_placeholder() -> void:
	var counter := _new_counter("user://summary_with_item_test.txt")
	counter.record_summary_connection("DOOM")
	_append_item(counter, 3, 4, 42, "A cross-game item")

	var summary := _finalize_and_read(counter, "user://summary_with_item_test.txt")
	_assert(summary.contains("A cross-game item"), "A found item should be written to the summary.")
	_assert(not summary.contains("-# No new items"), "A game with a recorded item should not get the no-items placeholder.")


func _test_item_flags_render_expected_icons() -> void:
	var counter := _new_counter("user://summary_item_icons_test.txt")
	_append_item(counter, 4, 1, 1, "Progress item", 1)
	_append_item(counter, 4, 1, 2, "Useful item", 2)
	_append_item(counter, 4, 1, 3, "Filler item")

	var summary := _finalize_and_read(counter, "user://summary_item_icons_test.txt")
	_assert(
		summary.contains(":small_red_triangle: **Test location** - Progress item for _Test receiver_"),
		"Progress items should use the small red triangle marker."
	)
	_assert(
		summary.contains(":small_blue_diamond: **Test location** - Useful item for _Test receiver_"),
		"Useful items should use the small blue diamond marker."
	)
	_assert(
		summary.contains("-# :black_small_square: **Test location** - Filler item for _Test receiver_"),
		"Items without advancement or useful flags should use the black square marker."
	)


func _test_world_connection_markers_and_tier_upgrades() -> void:
	var world_path := "user://world_connections_tier_test.txt"
	var counter := _new_world_counter(world_path)
	_append_world_item(counter, 1, 4, 1, "First filler")
	_append_world_item(counter, 1, 4, 2, "Repeated filler")
	_append_world_item(counter, 1, 4, 3, "Useful upgrade", 2)
	_append_world_item(counter, 1, 4, 4, "Repeated useful")
	_append_world_item(counter, 1, 4, 5, "Progression upgrade", 1)
	_append_world_item(counter, 1, 4, 6, "Lower tier after progression", 2)

	var world_connections := _finalize_world_and_read(counter, world_path)
	_assert(
		world_connections.contains("# Jigsaw\n:small_red_triangle: **Test location** - First filler for _Other Game_"),
		"The first item-game-to-world connection should be marked as progression."
	)
	_assert(
		world_connections.contains("-# :black_small_square: **Test location** - Repeated filler for _Other Game_"),
		"Repeated connections without a tier upgrade should use the filler marker."
	)
	_assert(
		world_connections.contains(":small_blue_diamond: **Test location** - Useful upgrade for _Other Game_"),
		"A useful item should mark a tier upgrade over a filler connection."
	)
	_assert(
		world_connections.contains(":small_blue_diamond: **Test location** - Progression upgrade for _Other Game_"),
		"An advancement item should mark a tier upgrade over a useful connection."
	)
	_assert(
		world_connections.contains("-# :black_small_square: **Test location** - Lower tier after progression for _Other Game_"),
		"An item below the connection's best tier should remain filler."
	)
	_assert(world_connections.split(":small_blue_diamond:", false).size() == 3, "Only strict tier upgrades should use the useful marker.")


func _test_saved_log_seeds_world_connection_tiers() -> void:
	var world_path := "user://world_connections_history_test.txt"
	var counter := _new_world_counter(world_path)
	counter.save = SaveScript.new()
	counter.save.log.append(_create_item(1, 4, 50, "Historical progression", 1))
	counter.save.log.append(_create_item(1, 4, 51, "Historical filler"))
	counter.process_save()

	_append_world_item(counter, 1, 4, 52, "Current useful", 2)
	var world_connections := _finalize_world_and_read(counter, world_path)
	_assert(not world_connections.contains(":small_red_triangle:"), "A link in APCounter's saved log should not appear new.")
	_assert(not world_connections.contains(":small_blue_diamond:"), "Saved progression tier should trump a later useful item.")
	_assert(world_connections.contains("-# :black_small_square: **Test location** - Current useful for _Other Game_"), "A previously seen link without a tier upgrade should be filler.")


func _test_same_game_items_do_not_create_world_connections() -> void:
	var world_path := "user://world_connections_same_game_test.txt"
	var counter := _new_world_counter(world_path)
	_append_world_item(counter, 1, 1, 60, "Same-game item", 1)
	_append_world_item(counter, 1, 4, 61, "Cross-game item")

	var world_connections := _finalize_world_and_read(counter, world_path)
	_assert(not world_connections.contains("Same-game item"), "An item found in its own game's world should not create a world connection.")
	_assert(world_connections.contains(":small_red_triangle: **Test location** - Cross-game item for _Other Game_"), "A self-game item should not affect the novelty of a separate world connection.")


func _new_counter(path: String) -> Node:
	var counter = CounterScript.new()
	counter.settings = _new_settings()
	counter.players = [
		{"slot": 1, "name": "Jigsaw", "alias": "Jigsaw"},
		{"slot": 2, "name": "K-ON!", "alias": "K-ON!"},
		{"slot": 3, "name": "DOOM", "alias": "DOOM"},
		{"slot": 4, "name": "Other", "alias": "Other"},
	]
	counter.summary_file = FileAccess.open(path, FileAccess.WRITE)
	counter.summary_finalized = false
	counter.summary_last_game = ""
	counter.summary_connected_games.clear()
	counter.summary_games_with_checks.clear()
	_assert(counter.summary_file != null, "Could not open summary test output: " + path)
	return counter


func _new_world_counter(path: String) -> Node:
	var counter = _new_counter(path + ".summary")
	counter.world_connections_file = FileAccess.open(path, FileAccess.WRITE)
	counter.world_connections_last_world = ""
	counter.world_connection_item_tiers.clear()
	_assert(counter.world_connections_file != null, "Could not open world connections test output: " + path)
	return counter


func _new_settings() -> Resource:
	return SettingsScript.new({
		"games": [
			{"slot": "Jigsaw", "game": "Jigsaw"},
			{"slot": "K-ON!", "game": "K-On! After School Live!!"},
			{"slot": "DOOM", "game": "DOOM 1993"},
			{"slot": "Other", "game": "Other Game"},
		],
		"conditions": {},
		"log_colors": {
			"timestamp": "#ffffff",
			"item": "#ffffff",
			"fill": "#ffffff",
			"prog": "#ffffff",
			"usef": "#ffffff",
			"location": "#ffffff",
			"default_slot": "#ffffff",
			"slots": {},
		},
		"archipelago_connection_data": {
			"version": {"build": 0, "major": 0, "minor": 0},
		},
	})


func _append_item(counter: Node, sender_id: int, receiver_id: int, item_id: int, item_name: String, flags: int = 0) -> void:
	counter.append_item_summary(_create_item(sender_id, receiver_id, item_id, item_name, flags))


func _append_world_item(counter: Node, sender_id: int, receiver_id: int, item_id: int, item_name: String, flags: int = 0) -> void:
	counter.append_world_connection(_create_item(sender_id, receiver_id, item_id, item_name, flags))


func _create_item(sender_id: int, receiver_id: int, item_id: int, item_name: String, flags: int = 0) -> LogMessage_Item:
	var item = ItemScript.new(0.0, 0.0, sender_id, receiver_id, 100, item_id, flags)
	item.location_name = "Test location"
	item.item_name = item_name
	item.receiver_name = "Test receiver"
	return item


func _finalize_and_read(counter: Node, path: String) -> String:
	counter.finalize_summary()
	var summary := FileAccess.get_file_as_string(path)
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	counter.free()
	return summary


func _finalize_world_and_read(counter: Node, path: String) -> String:
	counter.finalize_summary()
	var world_connections := FileAccess.get_file_as_string(path)
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path + ".summary"))
	counter.free()
	return world_connections


func _assert(condition: bool, message: String) -> void:
	if not condition:
		failures.append(message)
