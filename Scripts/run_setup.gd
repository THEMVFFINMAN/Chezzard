extends "res://Scripts/menu_page.gd"

# Before a run: which army, and how much trouble (Globals.ARMIES / TROUBLES).
# Both picks live in RunState and are remembered for next time.

signal start

const Progress = preload("res://Scripts/progress.gd")
const Collection = preload("res://Scripts/collection.gd")


func build() -> void:
	RunState.trouble = mini(RunState.trouble, Progress.max_trouble())
	if not Progress.is_unlocked(RunState.army_id):
		RunState.army_id = "court"
	text(page, "Pick your army", 26)
	var top = row(page)
	top.size_flags_vertical = Control.SIZE_EXPAND_FILL
	var list = VBoxContainer.new()
	list.custom_minimum_size = Vector2(300, 0)
	list.add_theme_constant_override("separation", 6)
	top.add_child(list)
	for id in Globals.ARMIES:
		var open = Progress.is_unlocked(id)
		var b = button(list, Globals.ARMIES[id]["name"] if open else "Locked: " + Globals.UNLOCKS[id]["how"], func():
			RunState.army_id = id
			rebuild())
		b.disabled = not open
		b.custom_minimum_size.y = 36
		b.alignment = HORIZONTAL_ALIGNMENT_LEFT
		b.clip_text = true
		if id == RunState.army_id:
			b.add_theme_color_override("font_color", GOLD)

	var info = VBoxContainer.new()
	info.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	info.add_theme_constant_override("separation", 6)
	top.add_child(info)
	var army = Globals.ARMIES[RunState.army_id]
	text(info, army["name"], 22, GOLD)
	text(info, army["desc"], 16)
	var preview = Control.new()
	preview.custom_minimum_size = Vector2(320, 120)
	preview.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	preview.draw.connect(_draw_army.bind(preview, army["layout"]))
	info.add_child(preview)

	var level = row(info)
	var less = button(level, "Less trouble", _change_trouble.bind(-1))
	less.disabled = RunState.trouble == 0
	text(level, "Trouble %d" % RunState.trouble, 20, GOLD).horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	var more = button(level, "More trouble", _change_trouble.bind(1))
	more.disabled = RunState.trouble >= Progress.max_trouble()
	var lines = []
	for i in RunState.trouble:
		lines.append("%d. %s" % [i + 1, Globals.TROUBLES[i]])
	if lines.is_empty():
		lines.append("No extra rules.")
	if RunState.trouble == Progress.max_trouble() and RunState.trouble < Globals.TROUBLES.size():
		lines.append("Beat Chezzard here to unlock Trouble %d." % (RunState.trouble + 1))
	text(info, "\n".join(lines), 14)

	var bottom = row(page)
	button(bottom, "Back", queue_free)
	button(bottom, "Collection", func(): add_child(Collection.new()))
	button(bottom, "Start run", func():
		RunState.save_settings()
		start.emit())


func _change_trouble(by: int) -> void:
	RunState.trouble += by
	rebuild()


func _draw_army(c: Control, layout: Dictionary) -> void:
	var piece = preload("res://Scenes/piece.tscn").instantiate()
	var frames = piece.get_node("Sprite2D").sprite_frames
	piece.free()
	for r in 3:
		for f in 8:
			var box = Rect2(f * 40, (2 - r) * 40, 40, 40)
			c.draw_rect(box, Color(0.42, 0.30, 0.22) if (r + f) % 2 == 0 else Color(0.80, 0.72, 0.58))
			var cell = layout.get(r + 1, [])
			cell = cell[f] if f < cell.size() else null
			if cell != null:
				var type = cell["piece"] if cell is Dictionary else cell
				c.draw_texture_rect(frames.get_frame_texture("white_" + Globals.give_piece_name_from_piece_type(type), 0), box, false)
