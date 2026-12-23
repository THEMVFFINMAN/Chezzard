extends Node

# Run-wide state: a persistent army, gold, and a 6-floor climb. Drives the
# roguelike loop — board_container reads current_battle(); the shop edits army.
signal gold_changed(total)

const FLOOR_COUNT = 6
const WHEEL_FLOORS = [3, 5]  # floors where Chezzard spins his wheel first

var gold := 0
var floor := 0
var in_run := false
var lost_origins := []     # army start-squares lost permanently (e.g. blood deaths)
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
var dice_used_floor := -1  # Loaded Dice: the floor whose shop already used its free reroll

# --- AI difficulty (Elo) ---
# A player preference, not run state -- deliberately NOT reset by start_run()/
# start_test_shop(). Picked on the start screen (mode_select.gd) and kept in
# SETTINGS_PATH. "manual" reads manual_elo instead of an ELO_TIERS entry.
const SETTINGS_PATH = "user://settings.cfg"
var difficulty_tier := "intermediate"  # a Globals.ELO_TIERS key, or "manual"
var manual_elo := 1200                 # only read when difficulty_tier == "manual"


func _ready():
	var cfg = ConfigFile.new()
	if cfg.load(SETTINGS_PATH) != OK:
		return  # first launch -- keep the defaults
	var tier = cfg.get_value("run", "difficulty_tier", difficulty_tier)
	if tier == "manual" or Globals.ELO_TIERS.has(tier):
		difficulty_tier = tier
	manual_elo = elo_to_uci_elo(int(cfg.get_value("run", "manual_elo", manual_elo)))


func save_settings():
	var cfg = ConfigFile.new()
	cfg.set_value("run", "difficulty_tier", difficulty_tier)
	cfg.set_value("run", "manual_elo", manual_elo)
	cfg.save(SETTINGS_PATH)


func start_run():
	in_run = true
	test_mode = false
	test_hotseat = false
	floor = 1
	gold = 0
	lost_origins = []
	relics = []
	veteran_kills = {}
	apprentice_captures = {}
	twins = {}
	dice_used_floor = -1
	army = _default_army()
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
	relics = []
	veteran_kills = {}
	apprentice_captures = {}
	twins = {}
	dice_used_floor = -1
	army = _default_army()
	enemies = _roll_enemies()
	gold_changed.emit(gold)


func advance():
	floor += 1
	if has_relic("war_chest"):
		add_gold(15, "war_chest")
	# Field Medic: advance() only runs after a won battle, so this is "after
	# each win" -- one random lost slot comes back as a Short Pawn.
	if has_relic("field_medic") and not lost_origins.is_empty():
		var slot = lost_slots()[randi() % lost_origins.size()]
		add_pawn(slot["rank"], slot["file"])
		print("[run] Field Medic restored the slot at %s" % slot["origin"])
	_graduate_apprentices()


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


func is_complete():
	return floor > FLOOR_COUNT


func add_gold(amount, reason = ""):
	gold += amount
	gold_changed.emit(gold)
	print("[gold] +%d (%s) -> %d total" % [amount, reason, gold])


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
	lost_origins.append(origin)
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


func grow_pawn(file: int, short: bool) -> void:
	if not army.has(GROWTH_ROW):
		army[GROWTH_ROW] = [null, null, null, null, null, null, null, null]
	army[GROWTH_ROW][file] = Globals.Piece_Type_ENUMs.SHORTPAWN if short else Globals.Piece_Type_ENUMs.PAWN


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


# Hamlet King first, Chezzard last, and a random draw (no repeats) in between.
func _roll_enemies():
	var pool = Globals.ENEMIES.keys()
	pool.erase("hamlet_king")
	pool.erase("chezzard")
	pool.shuffle()
	return ["hamlet_king"] + pool.slice(0, FLOOR_COUNT - 2) + ["chezzard"]


# Battle config for the current floor: your army vs the floor's enemy.
func current_battle():
	var cfg = enemy_battle(enemies[floor - 1])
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
		"bomber":
			_match_bomber_royals(cfg)
		"chezzard":
			# A plain army that won't stay plain: see Globals.SPELLS. No castling,
			# since his rooks may not be rooks any more.
			cfg["spells"] = true
			cfg["disable_black_castling"] = true
			cfg["extra_roster"] = Globals.SPELL_PIECES + [E.PAWN]
	return cfg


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
	if royal == E.KING:
		royal = E.PSEUDOKING
		var white = cfg["layout"]["white"]
		for rank in white:
			for f in white[rank].size():
				var cell = white[rank][f]
				if cell is Dictionary and cell["piece"] == E.KING:
					white[rank][f] = cell.duplicate()
					white[rank][f]["piece"] = royal
				elif not (cell is Dictionary) and cell == E.KING:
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
	if has_relic("opening_book"):
		cfg["opening_book"] = 1  # one bonus move = 2 moves before the enemy's first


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
			return one_king  # it deals a standard back rank with one king
		"twin_crown":
			# A second king would help the Hydra and the Mountain King, not you.
			return one_king and E.QUEEN in enemy_back \
				and not cfg.get("head_of_snake_black", false) and not cfg.get("koth", false)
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
			cfg["elo_bonus"] = Globals.EFFECTS["sharp_mind"]["elo"]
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
	cfg["origins"] = {"d1": "e1", "e1": "d1"}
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


# Full 16-piece army, but every piece is the diminished "short" version --
# mirrors a real back rank (rook/knight/bishop/queen/king/bishop/knight/rook)
# using the short-piece family: Short Rook, Mule (knight slot), Short Bishop,
# Princess (short queen), Prince (king slot). The shop builds these up from here.
func _default_army():
	var E = Globals.Piece_Type_ENUMs
	return {
		1: [E.SHORTROOK, E.MULE, E.SHORTBISHOP, E.PRINCESS, E.PRINCE, E.SHORTBISHOP, E.MULE, E.SHORTROOK],
		2: [E.SHORTPAWN, E.SHORTPAWN, E.SHORTPAWN, E.SHORTPAWN, E.SHORTPAWN, E.SHORTPAWN, E.SHORTPAWN, E.SHORTPAWN],
	}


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
		mods.append(modifier)
	d["modifiers"] = mods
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
# tag. Returns the old cell so undo can put it back (null = nothing changed).
func mimic(origin, new_piece):
	var cell = army_cell(origin)
	if not in_run or not (cell is Dictionary) or "true_mimic" not in cell.get("modifiers", []):
		return null
	var d = cell.duplicate(true)
	d["piece"] = new_piece
	d["modifiers"].erase("true_mimic")
	set_army_cell(origin, d)
	return cell


func set_army_cell(origin, cell):
	army[int(origin.substr(1))][origin.unicode_at(0) - "a".unicode_at(0)] = cell


func transform(rank, file, new_piece):
	var d = _cell_dict(rank, file)
	d["piece"] = new_piece
	army[rank][file] = d
