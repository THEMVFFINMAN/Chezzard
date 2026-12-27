extends CanvasLayer

# Shared look and widgets for the full-screen pages built in code
# (run_setup.gd, collection.gd).

const GOLD = Color(0.95, 0.75, 0.25)
const DIM = Color(0.55, 0.57, 0.65)

var page: VBoxContainer


func _ready() -> void:
	layer = 20
	var shade = ColorRect.new()
	shade.color = Color(0.07, 0.07, 0.10)
	shade.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(shade)
	var margin = MarginContainer.new()
	margin.set_anchors_preset(Control.PRESET_FULL_RECT)
	for side in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 24)
	add_child(margin)
	page = VBoxContainer.new()
	page.add_theme_constant_override("separation", 12)
	margin.add_child(page)
	build()


func build() -> void:
	pass


func rebuild() -> void:
	for c in page.get_children():
		page.remove_child(c)
		c.queue_free()
	build()


func text(parent: Node, s: String, font_size: int, color = null) -> Label:
	var l = Label.new()
	l.text = s
	l.add_theme_font_size_override("font_size", font_size)
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	if color != null:
		l.add_theme_color_override("font_color", color)
	parent.add_child(l)
	return l


func button(parent: Node, s: String, on_press: Callable) -> Button:
	var b = Button.new()
	b.text = s
	b.custom_minimum_size = Vector2(0, 40)
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	b.pressed.connect(on_press)
	parent.add_child(b)
	return b


func row(parent: Node) -> HBoxContainer:
	var r = HBoxContainer.new()
	r.add_theme_constant_override("separation", 12)
	parent.add_child(r)
	return r
