extends CanvasLayer

# Between floors: pick one of two roads (RunState.roads), each leading to a
# different enemy. One of them passes a "?", a strange encounter (RoadEvents)
# that plays out before the fight. Built entirely in code, on top of the shop.

const RoadEvents = preload("res://Scripts/road_events.gd")
const GOLD = Color(0.95, 0.75, 0.25)
const PURPLE = Color(0.70, 0.45, 0.95)

var _col: VBoxContainer
var buttons := []  # every button on the current page


func _ready() -> void:
	layer = 20
	var shade = ColorRect.new()
	shade.color = Color(0.04, 0.03, 0.08)
	shade.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(shade)  # also blocks clicks to the shop underneath
	var center = CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(center)
	_col = VBoxContainer.new()
	_col.custom_minimum_size = Vector2(760, 0)
	_col.add_theme_constant_override("separation", 16)
	center.add_child(_col)
	_show_roads()


func _clear() -> void:
	buttons = []
	for c in _col.get_children():
		_col.remove_child(c)
		c.queue_free()


func _show_roads() -> void:
	_clear()
	_text(_col, "Floor %d: pick your road" % RunState.floor, 28)
	var row = HBoxContainer.new()
	row.add_theme_constant_override("separation", 24)
	_col.add_child(row)
	for road in RunState.roads():
		var foe = Globals.ENEMIES[road["enemy"]]
		var box = _panel(row, GOLD if road["event"] == "" else PURPLE)
		_text(box, foe["name"], 24)
		_text(box, "Danger: " + ["Easy", "Medium", "Hard"][foe["tier"] - 1], 16)
		_text(box, foe["desc"], 16).size_flags_vertical = Control.SIZE_EXPAND_FILL
		_text(box, "Win: %d gold" % RunState.win_gold(road["enemy"]), 16).add_theme_color_override("font_color", GOLD)
		var q = _text(box, "?  Something strange on the way" if road["event"] != "" else " ", 16)
		q.add_theme_color_override("font_color", PURPLE)
		_button(box, "Take this road", _take.bind(road))
	_button(_col, "Back to the shop", queue_free)


func _take(road) -> void:
	RunState.take_road(road)
	if road["event"] == "":
		_fight()
	else:
		_show_event(RoadEvents.build(road["event"]))


func _show_event(event) -> void:
	_clear()
	_text(_col, "?", 48).add_theme_color_override("font_color", PURPLE)
	_text(_col, event["title"], 28)
	_text(_col, event["text"], 18)
	_text(_col, "Gold: %d" % RunState.gold, 16).add_theme_color_override("font_color", GOLD)
	for option in event["options"]:
		var b = _button(_col, option["label"], _choose.bind(option))
		b.disabled = option.get("cost", 0) > RunState.gold


func _choose(option) -> void:
	var result = option["apply"].call()
	_clear()
	_text(_col, result, 22)
	_text(_col, "Gold: %d" % RunState.gold, 16).add_theme_color_override("font_color", GOLD)
	_button(_col, "On to the fight", _fight)


func _fight() -> void:
	get_tree().change_scene_to_file("res://Scenes/main.tscn")


func _panel(parent: Node, border: Color) -> VBoxContainer:
	var style = StyleBoxFlat.new()
	style.bg_color = Color(0.13, 0.13, 0.18)
	style.border_color = border
	style.set_border_width_all(2)
	style.set_corner_radius_all(8)
	style.set_content_margin_all(18)
	var panel = PanelContainer.new()
	panel.add_theme_stylebox_override("panel", style)
	panel.custom_minimum_size = Vector2(368, 290)
	parent.add_child(panel)
	var box = VBoxContainer.new()
	box.add_theme_constant_override("separation", 10)
	panel.add_child(box)
	return box


func _text(parent: Node, text: String, font_size: int) -> Label:
	var l = Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", font_size)
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	parent.add_child(l)
	return l


func _button(parent: Node, text: String, on_press: Callable) -> Button:
	var b = Button.new()
	b.text = text
	b.custom_minimum_size = Vector2(0, 44)
	b.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	b.pressed.connect(on_press)
	parent.add_child(b)
	buttons.append(b)
	return b
