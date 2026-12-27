extends RefCounted

# What the player has done across every run, kept in user://progress.cfg:
#   data[section][id] = how many times. Sections: "counts" ("?" encounters met),
#   "met" / "beaten" (enemies), "relics" (owned), "armies" (runs won with),
#   "stats", and "unlocked" (Globals.UNLOCKS ids).
# Everything is static: call it as Progress.bump(...) from anywhere.

const PATH = "user://progress.cfg"
const SECTION = "progress"

static var data := {}
static var _loaded := false
static var _news := []  # names unlocked since the last take_news()


static func _load() -> void:
	if _loaded:
		return
	_loaded = true
	var cfg = ConfigFile.new()
	if cfg.load(PATH) != OK:
		return
	data = cfg.get_value(SECTION, "data", {})
	if not data.has("counts"):  # saved before there was anything but events
		data["counts"] = cfg.get_value("events", "counts", {})


static func _save() -> void:
	var cfg = ConfigFile.new()
	cfg.set_value(SECTION, "data", data)
	cfg.save(PATH)


static func count(section: String, id: String) -> int:
	_load()
	return data.get(section, {}).get(id, 0)


static func bump(section: String, id: String) -> void:
	raise_to(section, id, count(section, id) + 1)


# Record a new best; anything lower than what's there changes nothing.
static func raise_to(section: String, id: String, value: int) -> void:
	if value <= count(section, id):
		return
	data.get_or_add(section, {})[id] = value
	for u in Globals.UNLOCKS:
		var need = Globals.UNLOCKS[u]
		if not is_unlocked(u) and count(need["section"], need["id"]) >= need["count"]:
			data.get_or_add("unlocked", {})[u] = 1
			var thing = Globals.ARMIES[u] if Globals.ARMIES.has(u) else Globals.RELICS[u]
			_news.append("%s: %s" % ["New army" if Globals.ARMIES.has(u) else "New relic in the shop", thing["name"]])
	_save()


static func add_news(text: String) -> void:
	_news.append(text)


# What was unlocked since this was last asked, one per line ("" if nothing).
static func take_news() -> String:
	var out = "\n".join(_news)
	_news = []
	return out


static func is_unlocked(id: String) -> bool:
	return not Globals.UNLOCKS.has(id) or count("unlocked", id) > 0


# Relic ids that can turn up in a run.
static func relics() -> Array:
	return Globals.RELICS.keys().filter(is_unlocked)


# Highest trouble level that can be picked.
static func max_trouble() -> int:
	return mini(count("stats", "trouble"), Globals.TROUBLES.size())
