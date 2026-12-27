extends CanvasLayer

# Chezzard's wheel: pops up before a run battle and spins for one of
# Globals.EFFECTS. In Chezzard's own fight it keeps coming back (chezzard_wheel.gd). Built entirely in code. Usage:
#   var wheel = CurseWheel.new(); wheel.slices = [...effect ids...]
#   add_child(wheel); var id = await wheel.finished

signal finished(effect_id)

const KIND_COLORS = {
	"curse": [Color(0.55, 0.14, 0.24), Color(0.38, 0.12, 0.36)],
	"blessing": [Color(0.20, 0.52, 0.30), Color(0.16, 0.44, 0.40)],
	"magic": [Color(0.36, 0.22, 0.70), Color(0.24, 0.26, 0.62)],
	"none": [Color(0.35, 0.37, 0.45), Color(0.35, 0.37, 0.45)],
}
const INTRO = [
	"Chezzard is bored. Chezzard has a WHEEL.",
	"You again? Let's make this interesting.",
	"The rules are more of a suggestion, really.",
	"Round and round! Where it stops, I already know.",
]
const OUTRO = {
	"curse": ["Oh, that's a nasty one. I love it.", "Don't look at me. The wheel did it.", "Hee hee hee!"],
	"blessing": ["What?! That one's supposed to be glued shut!", "Fine. FINE. Take it."],
	"magic": ["Abracadabra!", "I meant to do that.", "Ooh, I like this one."],
	"none": ["Nothing? Who put that on there?!"],
}
const SPIN_TIME = 3.2
const FAST_SPIN_TIME = 1.6

var slices := []
# Mid-fight: the result is already decided and applied. It spins by itself, faster.
var fixed := ""
var fixed_text := ""
var lines := []  # what he says instead of the usual
var _result := ""
var _wheel: Control
var _speech: Label
var _title: Label
var _desc: Label
var _button: Button


func _ready() -> void:
	layer = 20
	var shade = ColorRect.new()
	shade.color = Color(0.04, 0.03, 0.08, 0.92 if fixed == "" else 1.0)  # mid-fight, the board would give it away
	shade.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(shade)  # also blocks clicks to whatever is underneath

	var center = CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(center)
	var row = HBoxContainer.new()
	row.add_theme_constant_override("separation", 48)
	center.add_child(row)

	var wheel_box = Control.new()
	wheel_box.custom_minimum_size = Vector2(460, 480)
	row.add_child(wheel_box)
	_wheel = Control.new()
	_wheel.position = Vector2(230, 250)
	_wheel.draw.connect(_draw_wheel)
	wheel_box.add_child(_wheel)
	var pointer = Polygon2D.new()
	pointer.polygon = PackedVector2Array([Vector2(214, 6), Vector2(246, 6), Vector2(230, 44)])
	pointer.color = Color(1, 0.85, 0.2)
	wheel_box.add_child(pointer)

	var col = VBoxContainer.new()
	col.custom_minimum_size = Vector2(400, 0)
	col.alignment = BoxContainer.ALIGNMENT_CENTER
	col.add_theme_constant_override("separation", 14)
	row.add_child(col)
	var portrait = Control.new()
	portrait.custom_minimum_size = Vector2(400, 190)
	portrait.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	portrait.draw.connect(_draw_chezzard.bind(portrait))
	col.add_child(portrait)
	_speech = _label(col, "\"%s\"" % (INTRO if lines.is_empty() else lines).pick_random(), 18)
	_title = _label(col, "", 26)
	_desc = _label(col, "", 17)
	_desc.custom_minimum_size = Vector2(400, 76)
	_button = Button.new()
	_button.text = "Spin the wheel"
	_button.custom_minimum_size = Vector2(0, 48)
	_button.pressed.connect(_spin)
	col.add_child(_button)
	if fixed != "":
		_button.text = "..."
		_spin()


func _label(parent: Node, text: String, font_size: int) -> Label:
	var l = Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", font_size)
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	parent.add_child(l)
	return l


# Every slice is the same size and equally likely, so the wheel shows the real odds.
func _spin() -> void:
	_button.disabled = true
	var i = slices.find(fixed) if fixed != "" else randi() % slices.size()
	_result = slices[i]
	var tween = create_tween()
	tween.tween_property(_wheel, "rotation", _landing_rotation(i, randf_range(0.15, 0.85)), SPIN_TIME if fixed == "" else FAST_SPIN_TIME) \
		.set_trans(Tween.TRANS_QUART).set_ease(Tween.EASE_OUT)
	tween.tween_callback(_show_result)


# Rotation that leaves slice i under the pointer (straight up), `along` of the
# way through it, after a few full turns.
func _landing_rotation(i: int, along: float) -> float:
	return TAU * 5.0 - PI / 2.0 - (i + along) * TAU / slices.size()


func _show_result() -> void:
	var e = Globals.wheel_slice(_result)
	_speech.text = "\"%s\"" % (OUTRO[e["kind"]] if lines.is_empty() else lines).pick_random()
	_title.text = e["name"]
	_title.add_theme_color_override("font_color", KIND_COLORS[e["kind"]][0].lightened(0.45))
	_desc.text = e["desc"] if fixed == "" else fixed_text
	_button.text = "Fight" if fixed == "" else "Back to the fight"
	_button.disabled = false
	if _button.pressed.is_connected(_spin):
		_button.pressed.disconnect(_spin)
	_button.pressed.connect(func():
		finished.emit(_result)
		queue_free())


func _draw_wheel() -> void:
	var step = TAU / slices.size()
	var font = ThemeDB.fallback_font
	for i in slices.size():
		var e = Globals.wheel_slice(slices[i])
		var pts = PackedVector2Array([Vector2.ZERO])
		for k in 17:
			pts.append(Vector2.from_angle((i + k / 16.0) * step) * 210.0)
		_wheel.draw_colored_polygon(pts, KIND_COLORS[e["kind"]][i % 2])
		_wheel.draw_line(Vector2.ZERO, pts[1], Color(0, 0, 0, 0.6), 2.0)
	for i in slices.size():
		_wheel.draw_set_transform(Vector2.ZERO, (i + 0.5) * step)
		_wheel.draw_string(font, Vector2(46, 5), Globals.wheel_slice(slices[i])["name"], HORIZONTAL_ALIGNMENT_RIGHT, 154, 15)
	_wheel.draw_set_transform(Vector2.ZERO)
	_wheel.draw_arc(Vector2.ZERO, 210.0, 0.0, TAU, 96, Color(1, 0.85, 0.2), 6.0)
	_wheel.draw_circle(Vector2.ZERO, 26.0, Color(1, 0.85, 0.2))


# Placeholder portrait: the black king sprite in a wizard hat, until he has art.
func _draw_chezzard(c: Control) -> void:
	var p = preload("res://Scenes/piece.tscn").instantiate()
	var tex = p.get_node("Sprite2D").sprite_frames.get_frame_texture("black_king", 0)
	p.free()
	c.draw_texture_rect(tex, Rect2(120, 40, 150, 150), false)
	var hat = Color(0.36, 0.22, 0.70)
	c.draw_colored_polygon(PackedVector2Array([Vector2(145, 82), Vector2(245, 82), Vector2(215, 2)]), hat)
	c.draw_colored_polygon(PackedVector2Array([Vector2(118, 82), Vector2(272, 82), Vector2(256, 96), Vector2(134, 96)]), hat.darkened(0.25))
	for s in [Vector2(190, 66), Vector2(214, 42), Vector2(224, 70)]:
		c.draw_circle(s, 4.0, Color(1, 0.85, 0.2))
