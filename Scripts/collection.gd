extends "res://Scripts/menu_page.gd"

# Everything there is to find. Anything not found yet shows as "???", plus how to
# get it if it has to be unlocked.

const Progress = preload("res://Scripts/progress.gd")
const RoadEvents = preload("res://Scripts/road_events.gd")

var tab := "Bosses"


func _init() -> void:
	layer = 30


func build() -> void:
	layer = 30  # above the run setup page
	var tabs = row(page)
	for t in ["Bosses", "? events", "Relics", "Armies"]:
		var b = button(tabs, t, func():
			tab = t
			rebuild())
		if t == tab:
			b.add_theme_color_override("font_color", GOLD)
	var list = entries(tab)
	text(page, "Found %d of %d" % [list.filter(func(e): return e["found"]).size(), list.size()], 18)
	var scroll = ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	page.add_child(scroll)
	var grid = GridContainer.new()
	grid.columns = 2
	grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	grid.add_theme_constant_override("h_separation", 24)
	grid.add_theme_constant_override("v_separation", 14)
	scroll.add_child(grid)
	for e in list:
		var box = VBoxContainer.new()
		box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		grid.add_child(box)
		text(box, e["name"] if e["found"] else "???", 18, GOLD if e["found"] else DIM)
		text(box, e["text"], 14, null if e["found"] else DIM)
	button(page, "Back", queue_free)


# [{"name", "text", "found"}] for a tab.
static func entries(which: String) -> Array:
	var out = []
	match which:
		"Bosses":
			for id in Globals.ENEMIES:
				var wins = Progress.count("beaten", id)
				var met = Progress.count("met", id) > 0
				out.append({"name": Globals.ENEMIES[id]["name"], "found": met,
					"text": "%s\nBeaten %d time%s." % [Globals.ENEMIES[id]["desc"], wins, "" if wins == 1 else "s"] if met else Globals.ENEMIES[id].get("hint", "You haven't met this one.")})
		"? events":
			for id in RoadEvents.TITLES:
				var seen = Progress.count("counts", id)
				out.append({"name": RoadEvents.TITLES[id], "found": seen > 0,
					"text": "Met %d time%s." % [seen, "" if seen == 1 else "s"] if seen > 0 else "Somewhere down a road."})
		"Relics":
			for id in Globals.RELICS:
				var found = Progress.count("relics", id) > 0
				var hint = "Turns up in runs."
				if not Progress.is_unlocked(id):
					hint = "Locked: " + Globals.UNLOCKS[id]["how"]
				out.append({"name": Globals.RELICS[id]["name"], "found": found, "text": Globals.RELICS[id]["desc"] if found else hint})
		"Armies":
			for id in Globals.ARMIES:
				var open = Progress.is_unlocked(id)
				var best = Progress.count("armies", id)
				var won = "\nHasn't beaten Chezzard yet." if best == 0 else "\nBeat Chezzard at Trouble %d." % (best - 1)
				out.append({"name": Globals.ARMIES[id]["name"], "found": open,
					"text": Globals.ARMIES[id]["desc"] + won if open else "Locked: " + Globals.UNLOCKS[id]["how"]})
	return out
