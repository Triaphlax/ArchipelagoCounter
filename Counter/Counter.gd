extends Node

const WORLD_CONNECTION_FILLER_TIER := 0
const WORLD_CONNECTION_USEFUL_TIER := 1
const WORLD_CONNECTION_PROGRESSION_TIER := 2

signal update
signal timer_update
signal timers_pause_state_changed
signal log(log_message: LogMessage)
signal load_complete
signal pre_save
signal active_player_changed(active_players: Array)
signal too_many_connections(active_players: Array)
signal normal_connections_again(active_players: Array)
## Signal bus equivalent
signal broadcast(message: String, args: Dictionary)
signal test_mode_changed
signal test_game_changed

var settings: Settings

var initialized := false
var test_mode_active := false
var test_game_slot := ""

var items: Dictionary[String, int] = {}
var checks := 0
var total_checks := 0
var total_checks_counted_slots: Array[int] = []
var completed_games: Array[String] = []
var game_checks: Dictionary[String, int] = {}
var total_game_checks: Dictionary[String, int] = {}

var save: Save

var active_players: Array = []
var global_timer_started := false
var timers_paused := false
var summary_file: FileAccess
var world_connections_file: FileAccess
var summary_finalized := true
var summary_last_game := ""
var world_connections_last_world := ""
var summary_connected_games: Array[String] = []
var summary_games_with_checks: Array[String] = []
var world_connection_item_tiers: Dictionary = {}

var checksums := {}
var playerNames: Array = []
var players: Array = []
var slot_data := {}
# relates game to a lookup table that relates item id to name
var item_lookup: Dictionary[String, Dictionary]
# relates game to a lookup table that relates location id to name
var location_lookup: Dictionary[String, Dictionary]
# relates slot id to game name
var game_lookup: Dictionary[int, String] = {}


func _process(delta: float) -> void:
	if timers_paused:
		return
	var timer_updated := false
	if global_timer_started:
		save.timer += delta
		timer_updated = true
	if len(active_players) > 0:
		for player in active_players:
			var game := get_slot_from_id(player)
			if game not in save.game_timer:
				save.game_timer[game] = 0.0
			save.game_timer[game] += delta
		timer_updated = true
	if timer_updated:
		timer_update.emit()


func pause_timers() -> void:
	set_timers_paused(true)


func toggle_timers_paused() -> void:
	set_timers_paused(not timers_paused)


func set_timers_paused(paused: bool) -> void:
	var state_changed := timers_paused != paused
	timers_paused = paused
	if timers_paused:
		flush_save()
	if state_changed:
		timers_pause_state_changed.emit()

func toggle_test_mode() -> void:
	test_mode_active = not test_mode_active
	test_mode_changed.emit()

func set_test_game_slot(slot_name: String) -> void:
	test_game_slot = slot_name
	test_game_changed.emit()


func _ready():
	if OS.get_cmdline_user_args().has("--summary-tests"):
		return

	tree_exiting.connect(on_quit)
	print("Loading settings and save...")
	on_load()
	
	print("Fetching Room Info")
	var socket := Socket.new(settings.archipelago_connection_data["url"], settings.archipelago_connection_data["password"])
	add_child(socket)
	await socket.fetch_room_info()
	for slot in settings.games:
		print("Building lookup for {0} ({1})".format([slot, settings.games[slot]]))
		await build_lookup(settings.games[slot], socket)
		game_checks[slot] = 0
		total_game_checks[slot] = 0
	
	for slot in settings.games:
		var game := settings.games[slot]
		print("Fetching inventory for {0}".format([slot]))
		var inventory := await socket.fetch_inventory(game, slot, checksums[game])
		process_connected(inventory.connected_packet)
		if inventory.received_items_packet != {}:
			process_received_items(get_slot_id_from_name(slot), inventory.received_items_packet)
	
	process_save()
	
	var watch_slot: String = settings.games.keys()[0]
	var watch_game: String = settings.games[watch_slot]
	print("Watching for updates on {0} ({1})".format([watch_slot, watch_game]))
	socket.watch_for_updates(watch_game, watch_slot, checksums[watch_game])
	socket.updates_received.connect(updates_received)
	initialized = true
	update.emit()
	load_complete.emit()
	print("Load complete")


func build_lookup(game: String, socket: Socket):
	if game in item_lookup:
		return ## Game already has lookup
	
	var data_package = await get_data_package_for_game(game, socket)
	if data_package == {}:
		return
	item_lookup[game] = {} as Dictionary[int, String]
	for item in data_package["item_name_to_id"]:
		item_lookup[game][int(data_package["item_name_to_id"][item])] = item
	
	location_lookup[game] = {} as Dictionary[int, String]
	for location in data_package["location_name_to_id"]:
		location_lookup[game][int(data_package["location_name_to_id"][location])] = location
	
	checksums[game] = data_package["checksum"]


func get_data_package_for_game(game: String, socket: Socket) -> Dictionary:
	var override := settings.get_override_data_package_file_for_game(game)
	if override != {}:
		return override
	
	var data_package = await socket.fetch_data_package(game)
	if data_package == null:
		return {}
	return data_package


func process_connected(packet):
	var slot_id := int(packet["slot"])
	if slot_id in total_checks_counted_slots:
		return
	
	if players == []:
		players = packet["players"]
	if playerNames == []:
		for player in players:
			playerNames.append(player.alias)

	record_summary_connection(get_slot_from_id(slot_id))
	
	slot_data[get_slot_from_id(slot_id)] = packet["slot_data"]
	
	total_checks_counted_slots.append(slot_id)
	
	var location_count := 0
	for location in packet["missing_locations"]:
		if not is_location_excluded(slot_id, int(location)):
			location_count += 1
	
	for location in packet["checked_locations"]:
		if not is_location_excluded(slot_id, int(location)):
			location_count += 1
	
	total_checks += location_count
	total_game_checks[get_slot_from_id(slot_id)] += location_count


func is_location_excluded(slot_id: int, location_id: int) -> bool:
	if location_id == -1:
		return true
	
	var game_name := get_game_from_slot(slot_id)
	var excluded_locations := settings.get_excluded_locations_for_game(game_name)
	
	if excluded_locations == []:
		return false
	
	var location_name := get_location_name_from_id(slot_id, location_id)
	
	for excluded_location in excluded_locations:
		var r := RegEx.create_from_string(excluded_location)
		if r.search(location_name):
			return true
	
	return false


func process_received_items(slot_id: int, packet):
	for item in packet["items"]:
		if item["player"] <= 0: #Invalid player, not real item
			continue
		
		var item_id := int(item["item"])
		var location_id := int(item["location"])
		var sending_slot_id := int(item["player"])
		
		if not is_location_excluded(sending_slot_id, location_id):
			checks += 1
			game_checks[get_slot_from_id(sending_slot_id)] += 1
		get_item(slot_id, item_id)


func updates_received(updates: Array[Socket.Update]):
	for update in updates:
		update_received(update)
		log_update(update)
	
	update.emit()


func update_received(update: Socket.Update):
	if update is Socket.Update_Player:
		var up := update as Socket.Update_Player
		if up.update_type == Socket.Update_Player.Player_Update_Type.Join:
			if not global_timer_started:
				start_summary()
			global_timer_started = true
			var slot_name := get_slot_from_id(up.slot)
			record_summary_connection(slot_name)
			var global_fraction: float = save.timer - floor(save.timer)
			save.game_timer[slot_name] = floor(save.game_timer.get(slot_name, 0.0)) + global_fraction
			active_players.append(up.slot)
			if len(active_players) > 1:
				too_many_connections.emit()
				return
			active_player_changed.emit(active_players)
		elif up.update_type == Socket.Update_Player.Player_Update_Type.Part:
			active_players.erase(up.slot)
			save.truncate_timers()
			if len(active_players) == 1:
				normal_connections_again.emit()
				return
			active_player_changed.emit(active_players)
			flush_save()
	elif update is Socket.Update_Goal:
		var slot_name := get_slot_from_id(update.slot)
		if slot_name not in save.goal_times:
			var timezone := Time.get_time_zone_from_system()
			save.goal_times[slot_name] = {
				"global_timer": floor(save.timer),
				"game_timer": floor(save.game_timer.get(slot_name, 0.0)),
				"timestamp": Time.get_datetime_string_from_system() + Time.get_offset_string_from_offset_minutes(timezone["bias"])
			}
		flush_save()
	
	if update is Socket.Update_Item:
		var ui := update as Socket.Update_Item
		
		if not is_location_excluded(ui.sending_player_id, ui.location_id):
			checks += 1
			game_checks[get_slot_from_id(ui.sending_player_id)] += 1
		get_item(ui.receiving_player_id, ui.item_id)


func get_item(slot_id: int, item_id: int):
	var slot_name := get_slot_from_id(slot_id)
	
	var item_name := get_item_name_from_id(slot_id, item_id)
	var item_code := "{0}::{1}".format([slot_name, item_name])
	if item_code not in items:
		items[item_code] = 0
	
	items[item_code] += 1


func log_update(update: Socket.Update):
	var log_object := LogMessage.from_update(update)
	if log_object == null:
		return
	
	if log_object is LogMessage_Item:
		var item := log_object as LogMessage_Item
		populate_item_names(item)
		append_item_summary(item)
		append_world_connection(item)

	process_log_entry(log_object)
	
	save.log.append(log_object)
	log.emit(log_object)


func start_summary() -> void:
	var backups_directory := OS.get_executable_path().get_base_dir().path_join("Backups")
	var summary_directory := backups_directory.path_join("Summaries")
	var world_connections_directory := backups_directory.path_join("WorldConnections")
	for directory in [summary_directory, world_connections_directory]:
		if DirAccess.dir_exists_absolute(directory):
			continue
		var directory_error := DirAccess.make_dir_recursive_absolute(directory)
		if directory_error != OK:
			push_error("Could not create summary directory '{0}': {1}".format([directory, error_string(directory_error)]))
			return

	summary_file = open_timestamped_file(summary_directory, "Summary")
	if summary_file == null:
		return

	world_connections_file = open_timestamped_file(world_connections_directory, "WorldConnections")
	if world_connections_file == null:
		summary_file.close()
		summary_file = null
		return

	summary_last_game = ""
	world_connections_last_world = ""
	summary_finalized = false
	summary_connected_games.clear()
	summary_games_with_checks.clear()


func open_timestamped_file(directory: String, prefix: String) -> FileAccess:
	var timestamp := Time.get_datetime_string_from_system().replace(":", "-")
	var file_path := directory.path_join("{0}_{1}.txt".format([prefix, timestamp]))
	var suffix := 1
	while FileAccess.file_exists(file_path):
		file_path = directory.path_join("{0}_{1}_{2}.txt".format([prefix, timestamp, suffix]))
		suffix += 1

	var file := FileAccess.open(file_path, FileAccess.WRITE)
	if file == null:
		push_error("Could not create file '{0}': {1}".format([file_path, error_string(FileAccess.get_open_error())]))
	return file


func record_summary_connection(slot_name: String) -> void:
	if not slot_name.is_empty() and slot_name != "Someone" and slot_name not in summary_connected_games:
		summary_connected_games.append(slot_name)


func append_item_summary(item: LogMessage_Item) -> void:
	if summary_finalized or summary_file == null:
		return

	var sender_slot := get_slot_from_id(item.sender_id)
	if sender_slot != "Someone" and sender_slot not in summary_games_with_checks:
		summary_games_with_checks.append(sender_slot)

	var receiver_slot := get_slot_from_id(item.receiver_id)
	if sender_slot in ["Jigsaw", "K-ON!", "DOOM"] and sender_slot == receiver_slot:
		return

	var game_name := sender_slot
	if sender_slot != "Someone":
		game_name = get_full_game_name(sender_slot)
	if game_name != summary_last_game:
		summary_file.store_line("")
		summary_file.store_line("# {0}".format([game_name]))
		summary_last_game = game_name

	var location := item.location_name if not item.location_name.is_empty() else "ID {0}".format([item.location_id])
	var item_name := item.item_name if not item.item_name.is_empty() else "ID {0}".format([item.item_id])
	var receiver := item.receiver_name if not item.receiver_name.is_empty() else "ID {0}".format([item.receiver_id])
	var icon_prefix := ""
	if (item.flags & 1) != 0:
		icon_prefix = ":small_red_triangle:"
	elif (item.flags & 2) != 0:
		icon_prefix = ":small_blue_diamond:"
	else:
		icon_prefix = "-# :black_small_square:"

	summary_file.store_line("{0} **{1}** - {2} for _{3}_".format([icon_prefix, location, item_name, receiver]))
	summary_file.flush()
	if summary_file.get_error() != OK:
		push_error("Could not write an item to the active summary: {0}".format([error_string(summary_file.get_error())]))


func append_world_connection(item: LogMessage_Item) -> void:
	if summary_finalized or world_connections_file == null:
		return

	var marker := observe_world_connection(item)
	if marker.is_empty():
		return

	var sender_slot := get_slot_from_id(item.sender_id)
	var receiver_slot := get_slot_from_id(item.receiver_id)
	var world_name := get_full_game_name(sender_slot)
	if world_name != world_connections_last_world:
		world_connections_file.store_line("")
		world_connections_file.store_line("# {0}".format([world_name]))
		world_connections_last_world = world_name

	var location := item.location_name if not item.location_name.is_empty() else "ID {0}".format([item.location_id])
	var item_name := item.item_name if not item.item_name.is_empty() else "ID {0}".format([item.item_id])
	var receiver_game := get_full_game_name(receiver_slot)
	world_connections_file.store_line("{0} **{1}** - {2} for _{3}_".format([marker, location, item_name, receiver_game]))
	world_connections_file.flush()
	if world_connections_file.get_error() != OK:
		push_error("Could not write an item to the active world connections file: {0}".format([error_string(world_connections_file.get_error())]))


func observe_world_connection(item: LogMessage_Item) -> String:
	var sender_slot := get_slot_from_id(item.sender_id)
	var receiver_slot := get_slot_from_id(item.receiver_id)
	if sender_slot == "Someone" or receiver_slot == "Someone" or settings == null:
		return ""

	var world_game: String = settings.games.get(sender_slot, "")
	var item_game: String = settings.games.get(receiver_slot, "")
	if world_game.is_empty() or item_game.is_empty() or world_game == item_game:
		return ""

	var item_tier := WORLD_CONNECTION_FILLER_TIER
	if (item.flags & 1) != 0:
		item_tier = WORLD_CONNECTION_PROGRESSION_TIER
	elif (item.flags & 2) != 0:
		item_tier = WORLD_CONNECTION_USEFUL_TIER

	var item_tiers: Dictionary = world_connection_item_tiers.get(world_game, {})
	if not item_tiers.has(item_game):
		item_tiers[item_game] = item_tier
		world_connection_item_tiers[world_game] = item_tiers
		return ":small_red_triangle:"

	var previous_tier: int = item_tiers[item_game]
	if item_tier > previous_tier:
		item_tiers[item_game] = item_tier
		world_connection_item_tiers[world_game] = item_tiers
		return ":small_blue_diamond:"
	return "-# :black_small_square:"


func finalize_summary() -> void:
	summary_finalized = true
	if summary_file != null:
		for slot_name in summary_connected_games:
			if slot_name in summary_games_with_checks:
				continue

			var game_name := get_full_game_name(slot_name)
			if game_name != summary_last_game:
				summary_file.store_line("")
				summary_file.store_line("# {0}".format([game_name]))
				summary_last_game = game_name
			summary_file.store_line("-# No new items")

		summary_file.flush()
		summary_file.close()
		summary_file = null
	if world_connections_file != null:
		world_connections_file.flush()
		world_connections_file.close()
		world_connections_file = null


func populate_item_names(item: LogMessage_Item) -> void:
	var sender_slot := get_slot_from_id(item.sender_id)
	if item.sender_name.is_empty() and sender_slot != "Someone":
		item.sender_name = get_player_name_from_id(item.sender_id)
	if item.location_name.is_empty() and settings.games.has(sender_slot):
		var sender_game: String = settings.games[sender_slot]
		if location_lookup.has(sender_game):
			item.location_name = get_location_name_from_id(item.sender_id, item.location_id)

	var receiver_slot := get_slot_from_id(item.receiver_id)
	if item.receiver_name.is_empty() and receiver_slot != "Someone":
		item.receiver_name = get_player_name_from_id(item.receiver_id)
	if item.item_name.is_empty() and settings.games.has(receiver_slot):
		var receiver_game: String = settings.games[receiver_slot]
		if item_lookup.has(receiver_game):
			item.item_name = get_item_name_from_id(item.receiver_id, item.item_id)


func get_player_name_from_id(id: int) -> String:
	for player in players:
		if int(player["slot"]) == id:
			return player["alias"]
	
	return "Someone"


func get_game_from_slot(id: int) -> String:
	if not id in game_lookup:
		var slot_name := get_slot_from_id(id)
		game_lookup[id] = settings.games[slot_name]
	
	return game_lookup[id]


func get_full_game_name(slot_name: String) -> String:
	var full_game_name: String = settings.games.get(slot_name, slot_name)
	match slot_name:
		"Celeste":
			full_game_name = "Celeste"
		"DOOM":
			full_game_name = "DOOM"
		"KH2":
			full_game_name = "Kingdom Hearts II"
		"LADX":
			full_game_name = "Link's Awakening DX"
		"MKDD":
			full_game_name = "Mario Kart: Double Dash!!"
		"MM":
			full_game_name = "Majora's Mask"
		"OoT":
			full_game_name = "Ocarina of Time"
		"MonkeyBall":
			full_game_name = "Monkeyed Ball 2: Witty Subtitle"
		"SRCW":
			full_game_name = "Sonic Racing CrossWorlds"
	return full_game_name


func get_slot_id_from_name(name: String) -> int:
	for player in players:
		if player["name"] == name:
			return int(player["slot"])
	
	return -1


func get_slot_from_id(id: int) -> String:
	for player in players:
		if int(player["slot"]) == id:
			return player["name"]
	
	return "Someone"


func get_item_name_from_id(slot_id: int, item_id: int) -> String:
	var game := get_game_from_slot(slot_id)
	
	if item_id in item_lookup[game]:
		return item_lookup[game][item_id]
	
	return "Something"


func get_location_name_from_id(slot_id: int, location_id: int) -> String:
	var game := get_game_from_slot(slot_id)
	
	if location_id in location_lookup[game]:
		return location_lookup[game][location_id]
	
	return "Somewhere"


func get_item_count(code: String) -> int:
	if code in items:
		return items[code]
	
	return 0


func get_color_for_slot(slot: String) -> Color:
	if slot in settings.custom_slot_colors:
		return settings.custom_slot_colors[slot]
	return settings.log_default_slot_color


func on_load():
	load_settings()
	load_save()


func on_quit():
	finalize_summary()
	flush_save()


func flush_save():
	pre_save.emit()
	save.save()


func load_settings():
	var settings_data := Save.load_file("APSettings.json")
	if settings_data == {}:
		return
	
	settings = Settings.new(settings_data)


func load_save():
	save = Save.load()
	timer_update.emit()


func process_save():
	world_connection_item_tiers.clear()
	for log in save.log:
		if log is LogMessage_Item:
			var item := log as LogMessage_Item
			populate_item_names(item)
			observe_world_connection(item)
		process_log_entry(log)


func process_log_entry(log_message: LogMessage):
	if log_message is LogMessage_SlotEvent and log_message.type == LogMessage_SlotEvent.TYPE.GOAL:
		completed_games.append(get_slot_from_id(log_message.slot))


func loaded():
	if initialized:
		return
	
	await load_complete
