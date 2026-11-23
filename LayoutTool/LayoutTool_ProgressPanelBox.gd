extends PanelContainer

var game := ""

# Called when the node enters the scene tree for the first time.
func _ready() -> void:
	var tint = get_node("Tint")
	game = name
	
	Counter.update.connect(update)
	Counter.test_mode_changed.connect(update)
	tint.setGame(name)
	update()
	
func update():
	if Counter.test_mode_active or game in Counter.playerNames:
		modulate.a = 1.0
	else:
		modulate.a = 0.0

func _process(delta: float) -> void:
	pass
