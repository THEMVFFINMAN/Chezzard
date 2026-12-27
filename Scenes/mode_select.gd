extends CanvasLayer

# Emitted when the player starts a game: which opponent + which game mode id.
signal mode_chosen(vs_computer, mode_id)
# Emitted when the player starts the roguelike run (army + 6-floor climb).
signal start_run
# Debug/testing: jump straight to the shop (see RunState.start_test_shop()).
signal test_shop

@onready var mode_option = $CenterContainer/Panel/VBox/ModeOption
@onready var kings_row = $CenterContainer/Panel/VBox/KingsRow
@onready var white_kings_spin = $CenterContainer/Panel/VBox/KingsRow/WhiteKings
@onready var black_kings_spin = $CenterContainer/Panel/VBox/KingsRow/BlackKings
@onready var snake_row = $CenterContainer/Panel/VBox/SnakeRow
@onready var white_snake_check = $CenterContainer/Panel/VBox/SnakeRow/WhiteSnake
@onready var black_snake_check = $CenterContainer/Panel/VBox/SnakeRow/BlackSnake

@onready var difficulty_option = $CenterContainer/Panel/VBox/DifficultyOption
@onready var elo_row = $CenterContainer/Panel/VBox/EloRow
@onready var elo_spin = $CenterContainer/Panel/VBox/EloRow/Elo


func _ready() -> void:
	_setup_difficulty()
	# Populate the mode dropdown from the GameModes table (order = insertion).
	var ms = GameModes.modes()
	var i = 0
	for id in ms:
		mode_option.add_item(ms[id]["name"])
		mode_option.set_item_metadata(i, id)
		i += 1
	mode_option.item_selected.connect(_on_mode_option_item_selected)
	white_kings_spin.value_changed.connect(_on_white_kings_changed)
	black_kings_spin.value_changed.connect(_on_black_kings_changed)
	white_kings_spin.value = GameModes.lopsided_white_count
	black_kings_spin.value = GameModes.lopsided_black_count
	white_snake_check.toggled.connect(_on_white_snake_toggled)
	black_snake_check.toggled.connect(_on_black_snake_toggled)
	white_snake_check.button_pressed = GameModes.snake_white_enabled
	black_snake_check.button_pressed = GameModes.snake_black_enabled
	_on_mode_option_item_selected(max(mode_option.selected, 0))


# The run's difficulty tier (Globals.ELO_TIERS, plus Custom). Saved as soon as
# it changes, so it's still picked next time.
func _setup_difficulty() -> void:
	for id in Globals.ELO_TIERS:
		var t = Globals.ELO_TIERS[id]
		# Show what the engine will really play at (it can't go below 500).
		var lo = RunState.elo_to_uci_elo(t["start"])
		var hi = RunState.elo_to_uci_elo(t["end"])
		_add_difficulty(id, "%s (%s Elo)" % [t["name"], str(lo) if lo == hi else "%d to %d" % [lo, hi]])
	_add_difficulty("manual", "Custom")
	elo_spin.value = RunState.manual_elo
	elo_row.visible = RunState.difficulty_tier == "manual"
	difficulty_option.item_selected.connect(func(i):
		RunState.difficulty_tier = difficulty_option.get_item_metadata(i)
		elo_row.visible = RunState.difficulty_tier == "manual"
		RunState.save_settings())
	elo_spin.value_changed.connect(func(v):
		RunState.manual_elo = int(v)
		RunState.save_settings())


func _add_difficulty(id: String, text: String) -> void:
	difficulty_option.add_item(text)
	var i = difficulty_option.item_count - 1
	difficulty_option.set_item_metadata(i, id)
	if id == RunState.difficulty_tier:
		difficulty_option.select(i)


# "Lopsided Kings" needs the White/Black Kings spinboxes; "Head of Snake"
# needs the per-side enable checkboxes -- each hidden for every other mode.
func _on_mode_option_item_selected(index: int) -> void:
	var mode_id = mode_option.get_item_metadata(index)
	kings_row.visible = (mode_id == "lopsided_kings")
	snake_row.visible = (mode_id == "head_of_snake")


func _on_white_kings_changed(value: float) -> void:
	GameModes.lopsided_white_count = int(value)


func _on_black_kings_changed(value: float) -> void:
	GameModes.lopsided_black_count = int(value)


func _on_white_snake_toggled(pressed: bool) -> void:
	GameModes.snake_white_enabled = pressed


func _on_black_snake_toggled(pressed: bool) -> void:
	GameModes.snake_black_enabled = pressed


func _selected_mode() -> String:
	return mode_option.get_item_metadata(mode_option.selected)


func _on_human_pressed() -> void:
	mode_chosen.emit(false, _selected_mode())


func _on_computer_pressed() -> void:
	mode_chosen.emit(true, _selected_mode())


func _on_start_run_pressed() -> void:
	var setup = preload("res://Scripts/run_setup.gd").new()
	setup.start.connect(func(): start_run.emit())
	add_child(setup)


func _on_test_shop_pressed() -> void:
	test_shop.emit()
