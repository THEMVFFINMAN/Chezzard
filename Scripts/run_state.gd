extends Node

# Run-wide state: a persistent army, gold, and a 6-floor climb. Drives the
# roguelike loop — board_container reads current_battle(); the shop edits army.
signal gold_changed(total)

const FLOOR_COUNT = 6
const Progress = preload("res://Scripts/progress.gd")
const WHEEL_FLOORS = [3, 5]  # floors where Chezzard spins his wheel first

var gold := 0
var floor := 0
var in_run := false
var lost_origins := []     # army start-squares lost permanently (e.g. blood deaths)
var pressed = null         # Press Gang: the piece type fighting for you next
var lost_pieces := []      # type of every piece lost for good this run, even if its slot was refilled (the Collector)
var army := {}             # persistent white layout { rank: [cells] }
var relics := []           # owned relic ids (run-wide passives, see Globals.RELICS)
var test_mode := false     # debug: shop shows every card/relic, no rolling/filtering, repeat buys allowed
var enemies := []          # this run's Globals.ENEMIES ids, one per floor
var test_enemy := ""       # debug: Globals.ENEMIES id the Test Shop's battle is against
var test_effect := ""      # debug: Globals.EFFECTS id forced onto the Test Shop's battle
var test_hotseat := false  # debug: next battle is human-vs-human instead of vs the AI
var veteran_kills := {}    # army origin square -> captures made by a "veteran" piece this run
var apprentice_captures := {}  # army origin square -> captures made by an "apprentice" piece this run
var twins := {}            # army origin square -> its twin's origin square (both directions)
var round_wins := 0        # rounds won / lost against this floor's enemy (Globals.ENEMIES "best_of")
var round_losses := 0
var round_effect := ""     # the wheel's effect, kept for every round against this enemy
var round_fizzled := false # Cursebreaker stopped it
var _roads := []           # this floor's two roads, once rolled (see roads())
var road_perks := {}       # what a "?" did to the coming fight (road_perk())
var seen_events := []      # "?" encounters already met this run
var cards_used_floor := -1 # Marked Cards: the floor whose shop already used its swap
var dice_used_floor := -1  # Loaded Dice: the floor whose shop already used its free reroll

# --- AI difficulty (Elo) ---
# A player preference, not run state -- deliberately NOT reset by start_run()/
# start_test_shop(). Picked on the start screen (mode_select.gd) and kept in
# SETTINGS_PATH. "manual" reads manual_elo instead of an ELO_TIERS entry.
const SETTINGS_PATH = "user://settings.cfg"
var difficulty_tier := "intermediate"  # a Globals.ELO_TIERS key, or "manual"
var manual_elo := 1200                 # only read when difficulty_tier == "manual"
var army_id := "court"                 # Globals.ARMIES id for the next run (run_setup.gd)
var trouble := 0                       # how many of Globals.TROUBLES are on


func _ready():
	var cfg = ConfigFile.new()
	if cfg.load(SETTINGS_PATH) != OK:
		return  # first launch -- keep the defaults
	var tier = cfg.get_value("run", "difficulty_tier", difficulty_tier)
	if tier == "manual" or Globals.ELO_TIERS.has(tier):
		difficulty_tier = tier
	manual_elo = elo_to_uci_elo(int(cfg.get_value("run", "manual_elo", manual_elo)))
	trouble = clampi(int(cfg.get_value("run", "trouble", 0)), 0, Progress.max_trouble())
	var picked = cfg.get_value("run", "army", army_id)
	if Globals.ARMIES.has(picked) and Progress.is_unlocked(picked):
		army_id = picked


func save_settings():
	var cfg = ConfigFile.new()
	cfg.set_value("run", "difficulty_tier", difficulty_tier)
	cfg.set_value("run", "manual_elo", manual_elo)
	cfg.set_value("run", "trouble", trouble)
	cfg.set_value("run", "army", army_id)
	cfg.save(SETTINGS_PATH)


func start_run():
	in_run = true
	test_mode = false
	test_hotseat = false
	floor = 1
	gold = 0
	lost_origins = []
	lost_pieces = []
	pressed = null
	relics = []
	veteran_kills = {}
	apprentice_captures = {}
	twins = {}
	dice_used_floor = -1
	cards_used_floor = -1
	_roads = []
	road_perks = {}
	seen_events = []
	_reset_rounds()
	var picked = Globals.ARMIES[army_id]
	army = picked["layout"].duplicate(true)
	gold = picked.get("gold", 0)
	for i in picked.get("relics", 0):
		add_relic(Progress.relics().filter(func(r): return not has_relic(r)).pick_random())
	if trouble_on(4):
		var slots = army_slots()
		slots.shuffle()
		for s in slots:
			var c = RoadEvents.curse_for("", s["piece"], [])
			if c != "" and not Globals.is_pawn_type(s["piece"]) and not (army[s["rank"]][s["file"]] is Dictionary and army[s["rank"]][s["file"]].has("modifiers")):
				add_modifier(s["rank"], s["file"], c)
				break
	enemies = _roll_enemies()
	gold_changed.emit(gold)


# Debug/testing: jump straight to the shop with a fresh army and plenty of
# gold, skipping the run/battle loop entirely -- lets you buy an upgrade,
# place it, then play floor 1 for real to test the result without having to
# Start Run + Auto-Win every time. test_mode tells the shop to show every
# card and relic at once instead of rolling a random sample, and to allow
# buying the same card repeatedly (e.g. Big on every short piece in turn).
# Same starting army as a real run -- all short -- so the short-piece-first
# progression is actually exercised, not skipped.
func start_test_shop():
	in_run = true
	test_mode = true
	test_hotseat = false
	floor = 1
	gold = 99999
	lost_origins = []
	lost_pieces = []
	pressed = null
	relics = []
	veteran_kills = {}
	apprentice_captures = {}
	twins = {}
	dice_used_floor = -1
	cards_used_floor = -1
	_roads = []
	road_perks = {}
	seen_events = []
	_reset_rounds()
	army = _default_army()
	enemies = _roll_enemies()
	gold_changed.emit(gold)


# Only real runs count towards anything in Progress, not the Test Shop.
func _real_run():
	return in_run and not test_mode


func trouble_on(level):
	return _real_run() and trouble >= level


func took_deal():
	if _real_run():
		Progress.bump("stats", "deals")


# The floor's enemy is beaten ("flawless": without losing a piece, "fast": within
# 20 moves).
func record_win(flawless, fast):
	if not _real_run():
		return
	Progress.bump("beaten", current_enemy())
	if flawless:
		Progress.bump("stats", "flawless")
	if fast:
		Progress.bump("stats", "fast")


func record_run_end(won):
	if not _real_run():
		return
	Progress.bump("stats", "wins" if won else "losses")
	if won:
		Progress.raise_to("armies", army_id, trouble + 1)
		if trouble == Progress.max_trouble() and trouble < Globals.TROUBLES.size():
			Progress.raise_to("stats", "trouble", trouble + 1)
			Progress.add_news("Trouble %d: %s" % [trouble + 1, Globals.TROUBLES[trouble]])


func wheel_spins():
	return floor in WHEEL_FLOORS or (trouble_on(2) and floor >= 2)


# --- Rounds (an enemy with "best_of") ---
func _reset_rounds():
	round_wins = 0
	round_losses = 0
	round_effect = ""
	round_fizzled = false


func rounds_needed():
	return int(Globals.ENEMIES.get(current_enemy(), {}).get("best_of", 1) / 2) + 1


# Would winning the round being played beat this enemy?
func on_match_point():
	return not in_run or round_wins + 1 >= rounds_needed()


# Count a finished round. True once somebody has won enough of them.
func finish_round(won):
	if won:
		round_wins += 1
	else:
		round_losses += 1
	return maxi(round_wins, round_losses) >= rounds_needed()


# --- The road to the next floor (road.gd) ---
# Two enemies you haven't fought yet, as {"enemy", "event"}: easy ones early on,
# then an easier one against a harder one. One road has a "?" on it.
# Rolled once per floor, so looking and going back to the shop changes nothing.
const ROAD_TIERS = {2: [1, 1], 3: [1, 2], 4: [2, 3], 5: [2, 3]}  # floor -> danger of each road

const COLLECTOR_NEEDS = 5  # pieces lost for good before he shows up

func has_roads():
	return not test_mode and ROAD_TIERS.has(floor)


func roads():
	if _roads.is_empty():
		var left = Globals.ENEMIES.keys().filter(func(id): return id not in ["chezzard", "collector"] and id not in enemies.slice(0, floor - 1))
		for tier in ROAD_TIERS[floor]:
			if trouble_on(6) and floor >= 3:
				tier = mini(tier + 1, 3)
			left.shuffle()
			left.sort_custom(func(a, b): return absi(Globals.ENEMIES[a]["tier"] - tier) < absi(Globals.ENEMIES[b]["tier"] - tier))
			var tied = left.filter(func(id): return Globals.ENEMIES[id]["tier"] == Globals.ENEMIES[left[0]]["tier"])
			var id = _least("met", tied)  # ones you know least about first
			left.erase(id)
			_roads.append({"enemy": id, "event": ""})
		# The Collector is rare enough: once he can come, he does, until you fight him.
		if lost_pieces.size() >= COLLECTOR_NEEDS and "collector" not in enemies.slice(0, floor - 1):
			_roads[1]["enemy"] = "collector"
		var events = RoadEvents.available().filter(func(e): return e not in seen_events)
		if not events.is_empty():
			_roads.pick_random()["event"] = _least("counts", events)
		_roads.shuffle()
	return _roads


func take_road(road):
	enemies[floor - 1] = road["enemy"]
	road_perks = {}
	if road["event"] == "":
		return
	# The shop may have changed what this one needs, and some depend on the enemy.
	var events = RoadEvents.available()
	if road["event"] not in events:
		road["event"] = _least("counts", events.filter(func(e): return e not in seen_events))
	seen_events.append(road["event"])
	Progress.bump("counts", road["event"])


# --- "?" encounters ---
const RoadEvents = preload("res://Scripts/road_events.gd")

# One of the ids the player has seen least across every run (a Progress section),
# so you meet them all before any repeats.
func _least(section, ids):
	var least = ids.map(func(id): return Progress.count(section, id)).min()
	return ids.filter(func(id): return Progress.count(section, id) == least).pick_random()


# Something an encounter does to the coming fight, with the line shown beside the
# board. Lasts for every round of it. "elo", "remove" (a piece type the enemy
# starts one short of), "hollow_crown" or "win_bonus" (gold).
func road_perk(key, value, note):
	road_perks[key] = value
	road_perks["note"] = note


func apply_road_perks(cfg):
	cfg["elo_bonus"] = cfg.get("elo_bonus", 0) + road_perks.get("elo", 0)
	if road_perks.has("hollow_crown"):
		cfg["brittle_curse"] = true
	if road_perks.has("remove"):
		var row = cfg["layout"]["black"][8]
		if row is Array and road_perks["remove"] in row:
			row[row.find(road_perks["remove"])] = null


# Which pieces a spy could keep out of the coming fight. Never a rook: castling
# expects those to be there.
func spy_targets():
	if enemies[floor - 1] == "gambler":
		return []  # his pieces aren't dealt until the fight starts
	var row = enemy_battle(enemies[floor - 1])["layout"]["black"].get(8)
	var E = Globals.Piece_Type_ENUMs
	return [E.KNIGHT, E.BISHOP].filter(func(t): return row is Array and t in row)


func piece_at(rank, file):
	var cell = army[rank][file]
	return cell["piece"] if cell is Dictionary else cell


# What beating this enemy on this floor pays, before relics.
func win_gold(id):
	return (60 if trouble_on(1) else 75) + 15 * floor + 25 * (Globals.ENEMIES.get(id, {}).get("tier", 1) - 1 if floor < FLOOR_COUNT else 0)


func current_enemy():
	return test_enemy if test_mode else enemies[floor - 1]


func advance():
	floor += 1
	_reset_rounds()
	_roads = []
	road_perks = {}
	if has_relic("war_chest"):
		add_gold(15, "war_chest")
	# Field Medic: advance() only runs after a won battle, so this is "after
	# each win" -- one random lost slot comes back as a Short Pawn.
	if has_relic("field_medic") and not lost_origins.is_empty():
		var slot = lost_slots()[randi() % lost_origins.size()]
		add_pawn(slot["rank"], slot["file"])
		print("[run] Field Medic restored the slot at %s" % slot["origin"])
	_graduate_apprentices()
	if has_relic("giants_belt"):
		var short = army_slots().filter(func(s): return Globals.BIG_UPGRADES.has(s["piece"]) and not Globals.is_royal(s["piece"]))
		if not short.is_empty():
			var s = short.pick_random()
			transform(s["rank"], s["file"], Globals.BIG_UPGRADES[s["piece"]])


# Apprentice modifier: enough captures and the short piece grows up (the same
# result as a Big card), spending the tag.
func _graduate_apprentices():
	for slot in army_slots():
		var cell = army[slot["rank"]][slot["file"]]
		if not (cell is Dictionary) or "apprentice" not in cell.get("modifiers", []):
			continue
		var origin = "%s%d" % [String.chr(97 + slot["file"]), slot["rank"]]
		if apprentice_captures.get(origin, 0) < Globals.MODIFIERS["apprentice"]["captures"]:
			continue
		if not Globals.BIG_UPGRADES.has(slot["piece"]):
			continue
		transform(slot["rank"], slot["file"], Globals.BIG_UPGRADES[slot["piece"]])
		army[slot["rank"]][slot["file"]]["modifiers"].erase("apprentice")
		apprentice_captures.erase(origin)
		print("[run] Apprentice at %s graduated" % origin)


func add_apprentice_capture(origin):
	if origin != "":
		apprentice_captures[origin] = apprentice_captures.get(origin, 0) + 1


# Veteran modifier: a capture made by the piece from this army slot.
func add_veteran_kill(origin):
	if origin != "":
		veteran_kills[origin] = veteran_kills.get(origin, 0) + 1


func has_relic(id):
	return id in relics


func add_relic(id):
	if id not in relics:
		relics.append(id)
		if _real_run():
			Progress.bump("relics", id)


func is_complete():
	return floor > FLOOR_COUNT


func add_gold(amount, reason = ""):
	gold += amount
	if _real_run():
		Progress.raise_to("stats", "most_gold", gold)
	gold_changed.emit(gold)
	print("[gold] +%d (%s) -> %d total" % [amount, reason, gold])


# Everything about the run that a move in battle can change, for the board's undo.
const _BATTLE_STATE = ["gold", "lost_origins", "lost_pieces", "relics", "army", "veteran_kills", "apprentice_captures", "twins", "pressed"]

func battle_snapshot():
	var out = {}
	for n in _BATTLE_STATE:
		var v = get(n)
		out[n] = v.duplicate(true) if v is Array or v is Dictionary else v
	return out


func restore_battle(snap):
	for n in snap:
		set(n, snap[n].duplicate(true) if snap[n] is Array or snap[n] is Dictionary else snap[n])
	gold_changed.emit(gold)


# A piece permanently removed from the run army (e.g. a blood piece that died,
# or a brittle-curse shatter). The sole choke point for every permanent-loss
# source in the game, which is what makes Insurance Policy a single check
# here instead of needing a separate guard at each call site: it consumes
# itself (removed from `relics` entirely, not just "used this floor") the
# first time ANY of them would otherwise take effect, then never helps again.
func lose_piece(origin):
	if origin == "" or origin in lost_origins:
		return
	if has_relic("insurance_policy"):
		relics.erase("insurance_policy")
		print("[run] Insurance Policy saved the piece from %s (relic consumed)" % origin)
		return
	var cell = army_cell(origin)
	if cell != null:
		lost_pieces.append(cell["piece"] if cell is Dictionary else cell)
	lost_origins.append(origin)
	if has_relic("finders_fee"):
		add_gold(30, "finders_fee")
	_break_twins(origin)
	apprentice_captures.erase(origin)
	veteran_kills.erase(origin)  # whatever refills this slot later starts fresh
	print("[run] permanently lost the piece from %s" % origin)


const GROWTH_ROW = 3  # one rank ahead of the starting pawn row (rank 2) -- where a grown pawn lands


# --- Army growth (shop "Grow Pawn"/"Grow Short Pawn" cards) ---
# Unlike lost_slots() below, this isn't a refill -- it adds a brand new piece
# past the starting 16, onto a blank square one rank ahead of your pawn row.
func growth_slots():
	var slots := []
	var row = army.get(GROWTH_ROW, [])
	for file in 8:
		if file >= row.size() or row[file] == null:
			slots.append({"rank": GROWTH_ROW, "file": file})
	return slots


func grow_piece(file: int, piece_type: int) -> void:
	if not army.has(GROWTH_ROW):
		army[GROWTH_ROW] = [null, null, null, null, null, null, null, null]
	army[GROWTH_ROW][file] = piece_type


# --- Lost-slot recovery (shop "Refill Pawn" card) ---
# lose_piece() never actually clears the slot in `army` -- it just masks it
# out of battle layouts via lost_origins -- so these slots still technically
# hold their old (dead) piece data until refilled.
func lost_slots():
	var slots := []
	for origin in lost_origins:
		var file = origin.unicode_at(0) - "a".unicode_at(0)
		var rnk = int(origin.substr(1))
		slots.append({"rank": rnk, "file": file, "origin": origin})
	return slots


# Refill a lost slot with a fresh Short Pawn -- it's alive again, as a plain
# pawn regardless of what used to be there.
func add_pawn(rank, file):
	var origin = "%s%d" % [String.chr(97 + file), rank]
	lost_origins.erase(origin)
	army[rank][file] = Globals.Piece_Type_ENUMs.SHORTPAWN


# Hamlet King first, Chezzard last. The random draw in between is only a stand-in:
# take_road() puts your own pick there.
func _roll_enemies():
	var pool = Globals.ENEMIES.keys()
	pool.erase("hamlet_king")
	pool.erase("chezzard")
	pool.erase("collector")
	pool.shuffle()
	return ["hamlet_king"] + pool.slice(0, FLOOR_COUNT - 2) + ["chezzard"]


# Battle config for the current floor: your army vs the floor's enemy.
func current_battle():
	var cfg = enemy_battle(enemies[floor - 1])
	_apply_trouble(cfg)
	_apply_relic_battle_effects(cfg)
	return cfg


# An enemy's own mode (rules + army) with your run army in place of White's.
func enemy_battle(id):
	var E = Globals.Piece_Type_ENUMs
	var enemy = Globals.ENEMIES[id]
	var cfg = GameModes.get_mode(enemy["mode"]).duplicate(true)
	cfg["layout"] = {
		"white": _army_layout(),
		"black": cfg.get("layout", GameModes.default_layout())["black"],
	}
	cfg["generated"] = true
	cfg.erase("variant")  # the bundled variants don't know your army's pieces
	cfg["name"] = enemy["name"]
	cfg["desc"] = enemy["desc"]
	match id:
		"duelist":
			cfg["rules"] = ["checkCounting = true"]
		"mountain_king":
			cfg["rules"] = [
				"flagPieceWhite = {%d}" % _army_royal(), "flagPieceBlack = {%d}" % E.KING,
				"flagRegionWhite = d4 e4 d5 e5", "flagRegionBlack = d4 e4 d5 e5",
			]
		"rat_king":
			cfg["layout"]["black"] = GameModes._kings_layout(1, 3)["black"]
			cfg["royal_count"] = 3
		"hydra":
			cfg["head_of_snake_white"] = false
			cfg["head_of_snake_black"] = true
		"goblin_horde":
			cfg["enemy_flees_at"] = Globals.GOBLINS_FLEE_AT
		"medusa":
			cfg["petrify_player_only"] = true  # it's her curse: her own pieces are safe
			cfg["stone_lasts"] = Globals.STONE_LASTS
		"bomber":
			_match_bomber_royals(cfg)
		"stable_master":
			cfg["layout"]["black"] = {
				8: [E.KNIGHTRIDER, E.KNIGHT, E.CAMEL, E.KNIGHTRIDER, E.KING, E.CAMEL, E.KNIGHT, E.KNIGHTRIDER], 7: E.PAWN}
			cfg["own_army"] = true
		"giants":
			cfg["layout"]["black"] = {8: [null, null, E.CHANCELLOR, E.AMAZON, E.KING, E.ARCHBISHOP, null, null], 7: E.PAWN}
			cfg["disable_black_castling"] = true
			cfg["own_army"] = true
		"doppelganger":
			var copy = {}
			for slot in army_slots():
				var row = copy.get_or_add(9 - slot["rank"], [null, null, null, null, null, null, null, null])
				row[slot["file"]] = slot["piece"]
			cfg["layout"]["black"] = copy
			cfg["disable_black_castling"] = true
			cfg["own_army"] = true
		"queen_mother":
			cfg["layout"]["black"] = {
				8: [E.SHORTROOK, E.MULE, E.QUEEN, E.QUEEN, E.QUEEN, E.SHORTBISHOP, E.MULE, E.SHORTROOK], 7: E.SHORTPAWN}
			cfg["disable_black_castling"] = true
			cfg["unroyal"] = true
			cfg["enemy_needs_queens"] = true
			cfg["own_army"] = true
		"gambler":
			for side in ["white", "black"]:
				for rank in cfg["layout"][side]:
					var row = cfg["layout"][side][rank]
					if row is Array:
						cfg["layout"][side][rank] = row.map(_deal_piece)
			cfg["disable_white_castling"] = true
			cfg["disable_black_castling"] = true
			cfg["own_army"] = true
		"collector":
			var front = [null, null, null, null, null, null, null, null]
			var taken = lost_pieces.duplicate()
			taken.sort_custom(func(a, b): return Globals.piece_value(a) > Globals.piece_value(b))
			var files = [3, 4, 2, 5, 1, 6, 0, 7]  # the best ones in the middle
			for i in mini(taken.size(), 8):
				front[files[i]] = taken[i]
			cfg["layout"]["black"] = {
				8: [E.SHORTROOK, E.MULE, E.SHORTBISHOP, E.PRINCESS, E.KING, E.SHORTBISHOP, E.MULE, E.SHORTROOK], 7: E.PAWN, 6: front}
			cfg["disable_black_castling"] = true
			cfg["own_army"] = true
		"chezzard":
			# A plain army that won't stay plain: see chezzard_wheel.gd. No castling,
			# since his rooks may not be rooks any more.
			cfg["spins_wheel"] = true
			cfg["disable_black_castling"] = true
			cfg["extra_roster"] = Globals.WHEEL_PIECES + [E.PAWN, E.SHORTPAWN]
			_pack_chezzard(cfg)
	# Two Princes: both are royal, and a mated one turns to stone.
	var royals = army_slots().filter(func(s): return Globals.is_royal(s["piece"])).size()
	if royals > 1:
		cfg["royal_count"] = maxi(cfg.get("royal_count", 1), royals)
		cfg["stone_kings"] = true
	return cfg


# The Gambler, and the Marked Cards relic: a layout cell with its piece swapped for a different one worth about
# the same. Kings and pawns stay; materials and modifiers stay with the square.
func _deal_piece(cell):
	if cell == null:
		return null
	var piece = cell["piece"] if cell is Dictionary else cell
	if Globals.is_royal(piece) or Globals.is_pawn_type(piece):
		return cell
	var stuck = cell is Dictionary and "racist" in cell.get("modifiers", [])  # a colour-bound Knight could never move
	var pool = Globals.WHEEL_PIECES.filter(func(t): return t != piece and not (stuck and t == Globals.Piece_Type_ENUMs.KNIGHT) and absf(Globals.piece_value(t) - Globals.piece_value(piece)) <= 1)
	if pool.is_empty():
		return cell
	if cell is Dictionary:
		var d = cell.duplicate(true)
		d["piece"] = pool.pick_random()
		return d
	return pool.pick_random()


func redeal(rank, file):
	army[rank][file] = _deal_piece(army[rank][file])


# Chezzard's own relics and upgrades, new ones every fight. The rest of what they do
# is in board.gd (_his_relic()); board_container hands out the upgrades.
func _pack_chezzard(cfg):
	var E = Globals.Piece_Type_ENUMs
	var types = army_slots().map(func(s): return s["piece"])
	var pool = Globals.CHEZZARD_RELICS.keys().filter(func(id):
		match id:
			"cracked_mirror": return E.QUEEN in types
			"siege_breaker": return E.KING in types and E.ROOK in types and not has_relic("siege_breaker")
		return true)
	pool.shuffle()
	var relics_of_his = pool.slice(0, Globals.CHEZZARD_START_RELICS)
	cfg["enemy_relics"] = relics_of_his
	cfg["enemy_upgrades"] = Globals.CHEZZARD_START_UPGRADES
	if "siege_breaker" in relics_of_his:
		cfg["disable_white_castling"] = true
	if "pawn_storm" in relics_of_his:
		cfg["rules"] = cfg.get("rules", []) + ["doubleStepRegionBlack = *1 *2 *3 *4 *5 *6 *7 *8"]
	if "cracked_mirror" in relics_of_his:
		var white = cfg["layout"]["white"]
		for rank in white:
			for f in white[rank].size():
				var cell = white[rank][f]
				if cell is Dictionary and cell["piece"] == E.QUEEN:
					white[rank][f] = cell.duplicate(true)  # never the run army itself
					white[rank][f]["piece"] = E.PRINCESS
				elif cell is int and cell == E.QUEEN:
					white[rank][f] = E.PRINCESS


# What the run's trouble level does to a fight (Globals.TROUBLES).
func _apply_trouble(cfg):
	var E = Globals.Piece_Type_ENUMs
	var black = cfg["layout"]["black"]
	var last = floor == FLOOR_COUNT
	cfg["elo_bonus"] = (100 if trouble_on(3) else 0) + (100 if trouble_on(8) and last else 0)
	if trouble_on(5):
		cfg["undo_base"] = 0
	if trouble_on(7):
		# In front of the pawns, on the first free square nearest the middle.
		var front = black.keys().min() - 1
		for file in [3, 4, 2, 5]:
			if cfg["layout"]["white"].get(front, [null, null, null, null, null, null, null, null])[file] == null:
				var row = [null, null, null, null, null, null, null, null]
				row[file] = E.KNIGHT
				black[front] = row
				break
	if trouble_on(8) and last:
		var back = black[8]
		back[back.find(E.QUEEN)] = E.AMAZON


# The piece type your army's king is right now (Prince, King, Royal Rook...).
func _army_royal():
	for slot in army_slots():
		if Globals.is_royal(slot["piece"]):
			return slot["piece"]
	return Globals.Piece_Type_ENUMs.PRINCE


# With blastOnCapture the engine calls a side extinct if it lacks ANY royal type
# in the variant, so both sides need the same one: the Bomber copies yours. It
# also refuses a literal KING, so that becomes the identical PSEUDOKING.
func _match_bomber_royals(cfg):
	var E = Globals.Piece_Type_ENUMs
	var royal = _army_royal()
	var types = army_slots().map(func(s): return s["piece"]).filter(Globals.is_royal)
	if royal == E.KING or types.any(func(t): return t != royal):
		if royal == E.KING:
			royal = E.PSEUDOKING
		var white = cfg["layout"]["white"]
		for rank in white:
			for f in white[rank].size():
				var cell = white[rank][f]
				if cell is Dictionary and Globals.is_royal(cell["piece"]):
					white[rank][f] = cell.duplicate()
					white[rank][f]["piece"] = royal
				elif cell != null and not (cell is Dictionary) and Globals.is_royal(cell):
					white[rank][f] = royal
	cfg["layout"]["black"][8][4] = royal


# Debug/testing: your current (test) army vs. the enemy picked in the Test Shop,
# or a plain standard army if none is. Used for both "Next Floor" and "Test vs
# Human" while test_mode.
func test_battle():
	var cfg
	if test_enemy != "":
		cfg = enemy_battle(test_enemy)
	else:
		cfg = {
			"generated": true,
			"layout": {"white": _army_layout(), "black": GameModes.default_layout()["black"]},
			"name": "Test Battle",
		}
	_apply_relic_battle_effects(cfg)
	return cfg


# Board/rule-level relics (not piece-specific) -- applied to every battle's
# config, reusing existing board.gd flags rather than inventing new mechanics.
func _apply_relic_battle_effects(cfg):
	if has_relic("siege_breaker"):
		cfg["disable_black_castling"] = true
	if has_relic("checkmate_insurance"):
		cfg["draws_favor_white"] = true
	if has_relic("confusion_tactics"):
		cfg["flip_black_king_queen"] = true
	if has_relic("pawn_storm"):
		cfg["rules"] = cfg.get("rules", []) + ["doubleStepRegionWhite = *1 *2 *3 *4 *5 *6 *7 *8"]
	if has_relic("cracked_mirror"):
		var E = Globals.Piece_Type_ENUMs
		for rank in cfg["layout"]["black"]:
			var row = cfg["layout"]["black"][rank]
			if row is Array:
				cfg["layout"]["black"][rank] = row.map(func(t): return E.PRINCESS if t == E.QUEEN else t)
	if has_relic("stone_steps"):
		var row = cfg["layout"]["white"].get(2, [])
		for file in [3, 4]:
			if file < row.size() and row[file] != null:
				var d = row[file].duplicate(true) if row[file] is Dictionary else {"piece": row[file]}
				if not Globals.is_royal(d["piece"]):
					d["material"] = "iron"
					row[file] = d
	if has_relic("heir_apparent"):
		cfg["extra_roster"] = cfg.get("extra_roster", []) + [Globals.Piece_Type_ENUMs.PRINCESS]
	if has_relic("hydras_blood"):
		cfg["extra_roster"] = cfg.get("extra_roster", []) + [Globals.Piece_Type_ENUMs.KING]  # what it crowns
	if has_relic("trojan_horse") or has_relic("stolen_slice"):
		cfg["extra_roster"] = cfg.get("extra_roster", []) + [Globals.Piece_Type_ENUMs.PAWN]
	if has_relic("stolen_slice"):
		# What the wheel's Shrink Ray can make of his pieces.
		for rank in cfg["layout"]["black"]:
			var row = cfg["layout"]["black"][rank]
			for t in (row if row is Array else [row]):
				for small in Globals.BIG_UPGRADES:
					if t is int and Globals.BIG_UPGRADES[small] == t and not Globals.is_royal(small):
						cfg["extra_roster"].append(small)
	if has_relic("short_ladder"):
		var rows = cfg.get("length", 8)
		cfg["rules"] = cfg.get("rules", []) + ["promotionRegionWhite = *%d *%d" % [rows - 1, rows]]
		cfg["promote_early"] = true
	if has_relic("press_gang") and pressed != null:
		_place_extra(cfg, pressed)
	if has_relic("bribe"):
		_bribe(cfg)
	if has_relic("wrong_address"):
		var E = Globals.Piece_Type_ENUMs
		var swapped = {E.ROOK: E.BISHOP, E.BISHOP: E.ROOK, E.SHORTROOK: E.SHORTBISHOP, E.SHORTBISHOP: E.SHORTROOK}
		for rank in cfg["layout"]["black"]:
			var row = cfg["layout"]["black"][rank]
			if row is Array:
				cfg["layout"]["black"][rank] = row.map(func(t): return swapped.get(t, t) if t is int else t)
	if has_relic("haunted_chair"):
		cfg["extra_roster"] = cfg.get("extra_roster", []) + [Globals.Piece_Type_ENUMs.PAWN]  # what the block is made from
	if has_relic("opening_book"):
		cfg["opening_book"] = 1  # one bonus move = 2 moves before the enemy's first


# An extra piece for this battle only (Press Gang, Bribe): on the first free square,
# from the back row up (a pawn can't stand on the back row).
func _place_extra(cfg, type):
	var white = cfg["layout"]["white"]
	for rank in ([2, 3] if Globals.is_pawn_type(type) else [1, 2, 3]):
		var row = white.get_or_add(rank, [null, null, null, null, null, null, null, null])
		if not (row is Array):
			continue
		for file in [3, 4, 2, 5, 1, 6, 0, 7]:
			if file < row.size() and row[file] == null:
				row[file] = type
				cfg["origins"] = cfg.get("origins", {})
				cfg["origins"]["%s%d" % [String.chr(97 + file), rank]] = ""
				return true
	return false


# Bribe: a random enemy pawn leaves his side and starts on yours.
func _bribe(cfg):
	var black = cfg["layout"]["black"]
	var pawns = []
	for rank in black:
		if black[rank] is int:  # one piece type for the whole rank
			var full = []
			full.resize(cfg.get("width", 8))
			full.fill(black[rank])
			black[rank] = full
		if black[rank] is Array:
			for file in black[rank].size():
				var cell = black[rank][file]
				if cell != null and Globals.is_pawn_type(cell["piece"] if cell is Dictionary else cell):
					pawns.append([rank, file])
	if pawns.is_empty():
		return
	var pick = pawns.pick_random()
	var cell = black[pick[0]][pick[1]]
	if _place_extra(cfg, cell["piece"] if cell is Dictionary else cell):
		black[pick[0]] = black[pick[0]].duplicate()
		black[pick[0]][pick[1]] = null


# --- Floor effects (Globals.EFFECTS) ---
const WHEEL_CURSES = 5  # plus every eligible blessing/none slice

# The effect ids on this battle's wheel, shuffled. Anything that would do
# nothing (or be unfair) against this exact battle is left off.
func wheel_slices(cfg):
	var curses = []
	var out = []
	for id in Globals.EFFECTS:
		if not _effect_eligible(id, cfg):
			continue
		if Globals.EFFECTS[id]["kind"] == "curse":
			curses.append(id)
		else:
			out.append(id)
	curses.shuffle()
	out.append_array(curses.slice(0, WHEEL_CURSES))
	out.shuffle()
	return out


func _effect_eligible(id, cfg):
	var E = Globals.Piece_Type_ENUMs
	var back = cfg["layout"]["white"].get(1, [])
	var enemy_back = cfg["layout"]["black"].get(8, [])
	if not (enemy_back is Array):
		enemy_back = []  # a rank of pawns (Goblin Horde)
	var one_king = E.KING in enemy_back and enemy_back.filter(func(t): return t != null and Globals.is_royal(t)).size() == 1
	var types = []
	for rank in cfg["layout"]["white"]:
		for cell in cfg["layout"]["white"][rank]:
			if cell != null:
				types.append(cell["piece"] if cell is Dictionary else cell)
	match id:
		"cold_comfort":
			return has_relic("checkmate_insurance")  # a draw already loses the run otherwise
		"reversed_siege":
			return E.KING in types and E.ROOK in types and not cfg.get("disable_white_castling", false)  # nothing else castles
		"clipped_wings":
			return types.any(func(t): return Globals.simplify_target(t) != t)
		"mirror_match":
			return back[3] != null and back[4] != null
		"chess960":
			return one_king and not cfg.get("own_army", false)  # it deals a standard back rank with one king
		"twin_crown":
			# A second king would help the Hydra and the Mountain King, not you.
			return one_king and E.QUEEN in enemy_back \
				and not cfg.get("head_of_snake_black", false) and not cfg.get("koth", false) \
				and not cfg.get("stone_kings", false)
	return true


# Mutates a battle config from current_battle()/test_battle(). Returns false if
# Cursebreaker made it fizzle.
func apply_effect(cfg, effect_id):
	if Globals.EFFECTS[effect_id]["kind"] == "curse" and has_relic("cursebreaker") and randf() < 0.5:
		print("[run] Cursebreaker: %s fizzled" % effect_id)
		return false
	match effect_id:
		"twin_crown":
			_apply_twin_crown_effect(cfg)
		"chess960":
			_apply_chess960_effect(cfg)
		"cold_comfort":
			cfg["draws_favor_black"] = true
		"hollow_crown":
			cfg["brittle_curse"] = true
		"reversed_siege":
			cfg["disable_white_castling"] = true
		"mirror_match":
			_apply_mirror_match_effect(cfg)
		"clipped_wings":
			_apply_clipped_wings_effect(cfg)
		"hexed":
			_apply_hexed_effect(cfg)
		"tax_collector":
			cfg["capture_gold_mult"] = 0
		"gold_rush":
			cfg["capture_gold_mult"] = 2
		"sharp_mind":
			cfg["elo_bonus"] = cfg.get("elo_bonus", 0) + Globals.EFFECTS["sharp_mind"]["elo"]
		"no_takebacks":
			cfg["no_undo"] = true
	return true


# Mirror Match: swap the d1/e1 cells themselves, so materials and modifiers
# travel with their piece. "origins" tells the board which army slot each one
# really belongs to, so losing one doesn't cost you the other.
func _apply_mirror_match_effect(cfg):
	var row = cfg["layout"]["white"][1]
	var d = row[3]
	row[3] = row[4]
	row[4] = d
	cfg["origins"] = cfg.get("origins", {})
	cfg["origins"].merge({"d1": "e1", "e1": "d1"})
	cfg["disable_white_castling"] = true


# Hexed: tags copies of the cells, so the run army never sees the downgrades.
func _apply_hexed_effect(cfg):
	var white = cfg["layout"]["white"]
	var spots = []
	for rank in white:
		for f in white[rank].size():
			var cell = white[rank][f]
			if cell != null and not Globals.is_royal(cell["piece"] if cell is Dictionary else cell):
				spots.append([rank, f])
	spots.shuffle()
	for spot in spots.slice(0, Globals.EFFECTS["hexed"]["count"]):
		var cell = white[spot[0]][spot[1]]
		var copy = cell.duplicate(true) if cell is Dictionary else {"piece": cell}
		copy["modifiers"] = copy.get("modifiers", []) + [Globals.HEXES.pick_random()]
		white[spot[0]][spot[1]] = copy


# Twin Crown: finds the enemy's actual Queen/King files on whichever rank this
# floor's back rank lives on, then mirrors a second King onto the opposite
# side of the Queen from the real one -- same mirrored-offset rule the player-
# facing version used, just aimed at cfg["layout"]["black"] instead of
# RunState.army. Overwrites whatever's on that square already (nothing, on
# the early "dwarf" floors; a Bishop or Archbishop on later ones) -- same
# one-way trade-off as any other board mutation in this file. Bumps
# royal_count so VariantBuilder keeps both enemy Kings registered as
# pseudo-royal (a shared royal_count only needs to be >= the larger side's
# count, so this doesn't loosen anything for the player's own royal(s)).
func _apply_twin_crown_effect(cfg):
	var E = Globals.Piece_Type_ENUMs
	var black = cfg["layout"].get("black", {})
	var back_rank = -1
	var queen_file = -1
	var king_file = -1
	for rank in black:
		var row = black[rank]
		if not (row is Array):
			continue
		for f in row.size():
			if row[f] == E.QUEEN:
				queen_file = f
				back_rank = rank
			elif row[f] == E.KING:
				king_file = f
	if queen_file == -1 or king_file == -1:
		return  # this floor's enemy has no Queen/King pair to mirror off of
	var mirror_file = queen_file - (king_file - queen_file)
	if mirror_file < 0 or mirror_file >= black[back_rank].size():
		return
	black[back_rank][mirror_file] = E.PSEUDOKING  # the engine only moves one literal KING per side
	cfg["royal_count"] = max(cfg.get("royal_count", 1), 2)


# Fischer's Gambit: replaces the enemy's own King-bearing back rank with a
# freshly randomized Chess960 arrangement (GameModes' own generator) --
# literal Rook/Knight/Bishop/Queen/King only, so this discards any
# floor-specific pieces on that rank (e.g. the Wizard floor's Archbishops) --
# whoever wires floor selection should decide whether that floor is even
# eligible. The player's side is untouched; board.gd's castling-file tracking
# is already per-side independent (see game_modes.gd's own Chess960 mode), so
# this coexists with whatever non-standard army the player is fielding.
func _apply_chess960_effect(cfg):
	var E = Globals.Piece_Type_ENUMs
	var black = cfg["layout"].get("black", {})
	var back_rank = -1
	for rank in black:
		if black[rank] is Array and E.KING in black[rank]:
			back_rank = rank
			break
	if back_rank == -1:
		return  # this floor's enemy has no King-bearing back rank to shuffle
	black[back_rank] = GameModes._random_960_back_rank()
	cfg["chess960"] = true
	cfg["rules"] = cfg.get("rules", []) + ["chess960 = true"]


# Clipped Wings: every compound piece on the PLAYER's side (cfg["layout"]["white"],
# not "black" like the two effects above) gets replaced with
# Globals.simplify_target()'s single-strongest-component result. Battle-scoped
# only, like every other effect here -- this reads/rebuilds the battle config's
# layout, never RunState.army itself, so next floor your Queen is still a Queen
# regardless of what happened to it this fight. Cells carrying a material/
# modifier dict are duplicated before their "piece" field is swapped, so this
# never mutates the actual persistent army cell out from under RunState.
func _apply_clipped_wings_effect(cfg):
	var white = cfg["layout"].get("white", {})
	for rank in white:
		var row = white[rank]
		if not (row is Array):
			continue
		for f in row.size():
			var cell = row[f]
			var piece_type = cell["piece"] if cell is Dictionary else cell
			if piece_type == null:
				continue
			var simplified = Globals.simplify_target(piece_type)
			if simplified == piece_type:
				continue  # not a compound (or royal) -- left alone
			if cell is Dictionary:
				var d = cell.duplicate()
				d["piece"] = simplified
				row[f] = d
			else:
				row[f] = simplified


# The army as a layout, with permanently-lost slots emptied.
func _army_layout():
	var out := {}
	for rank in army:
		out[rank] = army[rank].duplicate()
	for origin in lost_origins:
		var file = origin.unicode_at(0) - "a".unicode_at(0)
		var rnk = int(origin.substr(1))
		if out.has(rnk) and file >= 0 and file < out[rnk].size():
			out[rnk][file] = null
	return out


func _default_army():
	return Globals.ARMIES["court"]["layout"].duplicate(true)


# --- AI difficulty (Elo) ---
# Target engine Elo for floor f (1-FLOOR_COUNT): linearly ramps the chosen
# tier's start->end across the run (floor 1 = the tier's low end, floor
# FLOOR_COUNT = its high end), then layers a FRESH +/-100 roll on top --
# rerolled every single floor, never one offset locked in for the whole run.
# This is the nominal/displayable target; it is NOT yet clamped to what the
# engine will actually accept -- see elo_to_uci_elo() for that.
func floor_elo(f):
	var start
	var end
	if difficulty_tier == "manual":
		end = manual_elo
		start = manual_elo - Globals.MANUAL_ELO_SPAN
	else:
		var tier = Globals.ELO_TIERS.get(difficulty_tier, Globals.ELO_TIERS["intermediate"])
		start = tier["start"]
		end = tier["end"]
	var t = float(f - 1) / float(FLOOR_COUNT - 1)
	var target = lerp(float(start), float(end), t)
	return int(round(target)) + (randi() % 201 - 100)  # fresh +/-100 roll


# Clamp a target Elo to what Fairy-Stockfish's own UCI_Elo option actually
# accepts (500-2850 -- see native/Fairy-Stockfish/src/ucioption.cpp). Called
# right before the value is sent to the engine, NOT baked into floor_elo()
# itself, so a tier's nominal numbers (e.g. Beginner's "300") stay meaningful
# to display even though the engine will only ever really play as weak as 500.
func elo_to_uci_elo(target_elo):
	return clampi(target_elo, 500, 2850)


# --- Shop helpers (mutate the army) ---
# Non-empty slots. The royal prince/king IS included -- the movement-compound
# cards (Globals.MOVEMENT_UPGRADES) specifically target it (Prince -> Royal
# Knight/Bishop/Rook/Queen), and all of those stay "royal": true, so it's an
# upgrade, not the "sell/lose your king" case this used to guard against.
func army_slots():
	var slots := []
	for rank in army:
		for file in army[rank].size():
			var cell = army[rank][file]
			if cell == null or "%s%d" % [String.chr(97 + file), rank] in lost_origins:
				continue  # empty, or a dead piece's slot waiting for a refill
			var piece = cell["piece"] if cell is Dictionary else cell
			slots.append({"rank": rank, "file": file, "piece": piece})
	return slots


func _cell_dict(rank, file):
	var cell = army[rank][file]
	return cell.duplicate() if cell is Dictionary else {"piece": cell}


func set_material(rank, file, material):
	var d = _cell_dict(rank, file)
	d["material"] = material
	army[rank][file] = d


func add_modifier(rank, file, modifier):
	var d = _cell_dict(rank, file)
	var mods = d.get("modifiers", []).duplicate()
	if modifier == "apprentice" and modifier not in mods:
		apprentice_captures.erase("%s%d" % [String.chr(97 + file), rank])
	if modifier not in mods:
		# One of each kind: the new one replaces the old. A twin's partner is freed with it.
		if "twin" in mods and Globals.trait_kind(modifier) == "money":
			_break_twins("%s%d" % [String.chr(97 + file), rank])
		mods = mods.filter(func(m): return Globals.trait_kind(m) != Globals.trait_kind(modifier))
		mods.append(modifier)
	d["modifiers"] = mods
	army[rank][file] = d


func remove_modifier(rank, file, modifier):
	var cell = army[rank][file]
	if cell is Dictionary and modifier in cell.get("modifiers", []):
		var d = cell.duplicate(true)
		d["modifiers"].erase(modifier)
		army[rank][file] = d


# Twin card: tag both pieces and remember the pairing.
func add_twins(rank_a, file_a, rank_b, file_b):
	add_modifier(rank_a, file_a, "twin")
	add_modifier(rank_b, file_b, "twin")
	var a = "%s%d" % [String.chr(97 + file_a), rank_a]
	var b = "%s%d" % [String.chr(97 + file_b), rank_b]
	twins[a] = b
	twins[b] = a


# A twin was lost for good: the survivor loses the (now useless) tag, so it can
# be paired up again.
func _break_twins(origin):
	if not twins.has(origin):
		return
	var other = twins[origin]
	twins.erase(origin)
	twins.erase(other)
	var cell = army_cell(other)
	if cell is Dictionary and cell.has("modifiers"):
		cell["modifiers"].erase("twin")


# The army cell a piece started the battle on (null if it isn't an army slot).
func army_cell(origin):
	if origin == "":
		return null
	var row = army.get(int(origin.substr(1)), [])
	var file = origin.unicode_at(0) - "a".unicode_at(0)
	return row[file] if file >= 0 and file < row.size() else null


# True Mimic modifier: this army slot permanently becomes `new_piece`, spending the
# tag.
func mimic(origin, new_piece):
	var cell = army_cell(origin)
	if not in_run or not (cell is Dictionary) or "true_mimic" not in cell.get("modifiers", []):
		return
	var d = cell.duplicate(true)
	d["piece"] = new_piece
	d["modifiers"].erase("true_mimic")
	army[int(origin.substr(1))][origin.unicode_at(0) - "a".unicode_at(0)] = d


func transform(rank, file, new_piece):
	var d = _cell_dict(rank, file)
	d["piece"] = new_piece
	army[rank][file] = d
