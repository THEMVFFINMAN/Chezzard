extends RefCounted

# Chezzard's wheel in his own fight: the only thing that lets him do anything odd.
# The numbers and the slices are in Globals (WHEEL_*, CHEZZARD_*). The board calls
# after_his_move(), so you always answer the board you see. The result is applied
# first and the wheel then spins for show (curse_wheel.gd).
#
# To add a slice: an entry in Globals.WHEEL_TRICKS and a "_<id>" function here that
# changes the board and returns what to say, or "" if it has nothing to work on. One
# that leaves either king attacked is taken back and tried again, or swapped for another.
# Nothing here ever reaches the run army: what you lose comes back after the fight.

const CurseWheel = preload("res://Scripts/curse_wheel.gd")

var b  # the board
var _popup = null
var mine := false


# `is_mine`: the player is spinning (Stolen Slice relic), so "his" and "yours" swap.
func _init(board, is_mine = false):
	b = board
	mine = is_mine


# The Stolen Slice relic's spin. Only slices that need no pieces the engine hasn't
# been told about. {} if none of them can do anything.
func steal() -> Dictionary:
	var snap = b._snapshot()
	var ids = ["shrink", "yoink", "walls", "kaboom", "shuffle", "clone", "conjure"]
	ids.shuffle()
	for id in ids.duplicate():
		for attempt in 6:
			var text = call("_" + id)
			if text == "":
				break
			if not _kings_attacked():
				_pop_up(id, ids, text)
				_popup.lines = ["Hey! That's MY wheel!", "Give that back!", "Oh, that's just rude."]
				b.top_level.add_child(_popup)
				return {"snap": snap}
			b._lay_out(snap)
		ids.erase(id)
	return {}


# Nothing happens while you're in check: it could turn a check into a mate.
func after_his_move() -> void:
	b._mark_enchanted([])
	b.top_level.show_spin("")
	tick()
	if not b.moves.back().has("from_position") or b._royal_attacked(b.player_white):
		return
	_level_up()
	if _due():
		_spin()


# He gets smarter and spins more often.
func _level_up() -> void:
	if b.chezzard_level >= Globals.CHEZZARD_ELO.size() or randi() % Globals.CHEZZARD_LEVEL_ODDS != 0:
		return
	b.chezzard_level += 1
	b.flash_message("Chezzard is level %d!" % b.chezzard_level)
	b.top_level.show_spin("")
	b.top_level.update_elo()


# Enough of his moves since the last spin? Read off the move list, so undo needs no
# counter. A spin held back by a check comes on his next turn instead.
func _due() -> bool:
	var since = 0
	for i in range(b.moves.size() - 1, -1, -1):
		if b.moves[i].has("spin"):
			break
		if b.moves[i]["piece"].white != b.player_white:
			since += 1
	return since >= Globals.WHEEL_EVERY[b.chezzard_level - 1]


# Slices it hasn't landed on this fight come first. Among those, every one that can
# do something right now is equally likely.
func _spin() -> void:
	var snap = b._snapshot()
	var ids = Globals.WHEEL_TRICKS.keys() + Globals.WHEEL_CURSES
	ids.shuffle()
	ids.sort_custom(func(x, y): return b.wheel_landed.count(x) < b.wheel_landed.count(y))
	for id in ids.duplicate():
		for attempt in 6:
			var text = _curse(id) if id in Globals.WHEEL_CURSES else call("_" + id)
			if text == "":
				break
			if not _kings_attacked():
				b.wheel_landed.append(id)
				b.moves.back()["spin"] = {"id": id, "text": "%s! %s" % [Globals.wheel_slice(id)["name"], text], "snap": snap}
				b.top_level.update_elo()
				_show(id, ids, text)
				return
			b._lay_out(snap)
		ids.erase(id)  # it can't do anything right now, so it's not on the wheel


func _pop_up(id, ids, text) -> void:
	ids.shuffle()
	_popup = CurseWheel.new()
	_popup.slices = ids
	_popup.fixed = id
	_popup.fixed_text = text


func _show(id, ids, text) -> void:
	_pop_up(id, ids, text)
	var said = b.moves.back()["spin"]["text"]
	_popup.finished.connect(func(_id): b.top_level.show_spin(said))
	b.top_level.add_child(_popup)


func take_back(spin) -> void:
	if is_instance_valid(_popup):
		_popup.queue_free()
	if not mine:
		b.top_level.show_spin("")
	b._lay_out(spin["snap"])


# Temporary things (a borrowed piece, a clone, blocks) end when their time is up.
# If that would open a line to a king, they wait another turn.
func tick() -> void:
	for p in b.get_tree().get_nodes_in_group("pieces"):
		if p.dead or p.trick_left == 0:
			continue
		p.trick_left -= 1
		if p.trick_left == 0:
			var snap = b._snapshot()
			_end_trick(p)
			if _kings_attacked():
				b._lay_out(snap)
				p.trick_left = 1
		p.queue_redraw()


func _end_trick(p) -> void:
	if not p.trick.has("mods"):
		_remove(p)
		return
	p.piece_modifiers = p.trick["mods"].duplicate()
	p.cooldown_until = p.trick["cooldown"]
	var home = p.trick["home"]
	p.trick = {}
	_change_side(p, home)
	b.flash_message("You get your %s back" % _name(p) if p.white == b.player_white else "Their %s goes home" % _name(p))


# --- The slices ---

func _shrink() -> String:
	var short = {}
	for type in Globals.BIG_UPGRADES:
		short[Globals.BIG_UPGRADES[type]] = type
	var hit = _yours().filter(func(p): return short.has(p.piece_type))
	if hit.is_empty():
		return ""
	hit.shuffle()
	hit = hit.slice(0, 3)
	var names = hit.map(func(p): return _name(p))
	for p in hit:
		_turn_into(p, short[p.piece_type])
	b._mark_enchanted(hit)
	return "%s %s: now short, until the fight ends." % ["Their" if mine else "Your", ", ".join(names)]


# Not the piece he just moved: it's still sliding, and it may be open to en passant.
func _shuffle() -> String:
	var pieces = (_yours() if mine else _his()).filter(func(p): return p != _last_moved())
	if pieces.size() < 3:
		return ""
	var free = pieces.map(func(p): return p.chess_position)
	free.shuffle()
	var spots = {}
	pieces.sort_custom(func(x, y): return Globals.is_pawn_type(x.piece_type) and not Globals.is_pawn_type(y.piece_type))
	for p in pieces:  # pawns pick first, since they can't stand everywhere
		var ok = free.filter(func(sq): return b._pawn_rank_ok(p.piece_type, sq))
		if ok.is_empty():
			return ""
		spots[p] = ok[0]
		free.erase(ok[0])
	for p in spots:
		b._place(p, b.get_square(spots[p]))
	b._mark_enchanted(pieces)
	return "Their army trades places." if mine else "His army trades places."


func _yoink() -> String:
	var options = _yours().filter(func(p): return not Globals.is_pawn_type(p.piece_type) and p != b._brittle_target \
		and not (b.enemy_needs_queens and p.piece_type == Globals.Piece_Type_ENUMs.QUEEN))
	if options.is_empty() or _yours().size() < 4:
		return ""
	var p = options.pick_random()
	b._mark_rook_moved_from(p.chess_position, p)
	# Its modifiers are yours, not his: they come back with it.
	p.trick = {"mods": p.piece_modifiers.duplicate(), "cooldown": p.cooldown_until, "home": p.white}
	p.trick_left = Globals.TRICK_LASTS
	p.piece_modifiers = []
	p.cooldown_until = 0
	_change_side(p, not p.white)
	b._mark_enchanted([p])
	return ("You borrow their %s for %d turns." if mine else "He borrows your %s for %d turns.") % [_name(p), Globals.TRICK_LASTS]


func _hocus_pocus() -> String:
	# A colour-bound piece could end up as a Knight that can't move.
	var options = _yours().filter(func(p): return not Globals.is_pawn_type(p.piece_type) and not p.has_modifier("racist"))
	if options.is_empty():
		return ""
	var p = options.pick_random()
	var was = _name(p)
	var value = Globals.piece_value(p.piece_type)
	_turn_into(p, Globals.WHEEL_PIECES.filter(func(t): return t != p.piece_type and absf(Globals.piece_value(t) - value) <= 4).pick_random())
	b._mark_enchanted([p])
	return "Your %s is now %s, until the fight ends." % [was, b._a(_name(p))]


func _walls() -> String:
	var free = []
	for rank in range(3, b.length - 1):
		for file in b.width:
			var sq = str(b.possible_letters[file]) + str(rank)
			if not b.get_square(sq).has_piece and sq != b.en_passant_square:
				free.append(sq)
	if free.size() < 8:
		return ""
	free.shuffle()
	var made = []
	for sq in free.slice(0, 3):
		var p = _make(Globals.Piece_Type_ENUMs.PAWN, sq, not b.player_white)
		b._set_piece_type(p, Globals.Piece_Type_ENUMs.WALL)
		made.append(p)
	b._mark_enchanted(made)
	return "Three blocks drop on the board for %d turns." % Globals.TRICK_LASTS


func _clone() -> String:
	var E = Globals.Piece_Type_ENUMs
	var options = _his().filter(func(p): return not Globals.is_pawn_type(p.piece_type) and p.piece_type not in [E.QUEEN, E.AMAZON])
	var sq = b._summon_square(_spinner())
	if options.is_empty() or sq == "":
		return ""
	options.sort_custom(func(x, y): return Globals.piece_value(x.piece_type) > Globals.piece_value(y.piece_type))
	var p = _make(options[0].piece_type, sq)
	b._mark_enchanted([p, options[0]])
	return ("You have a second %s for %d turns." if mine else "He has a second %s for %d turns.") % [_name(p), Globals.TRICK_LASTS]


# He blows up one of his own pieces, but only if it takes at least its worth of
# yours with it. Not your king.
func _kaboom() -> String:
	var bombs = _his()
	bombs.shuffle()
	for bomb in bombs:
		var hit = _yours().filter(func(p): return b._chebyshev(p.chess_position, bomb.chess_position) == 1)
		hit.shuffle()
		hit = hit.slice(0, 3)
		if hit.is_empty() or hit.reduce(func(sum, p): return sum + Globals.piece_value(p.piece_type), 0) < Globals.piece_value(bomb.piece_type):
			continue
		var names = hit.map(func(p): return _name(p))
		if b.en_passant_pawn_location == bomb.chess_position:
			b.en_passant_square = ""
			b.en_passant_pawn_location = ""
		for p in hit:
			b._mark_rook_moved_from(p.chess_position, p)
			_clear(p)
			p.delete_self()
		b._charge_avengers(hit, bomb)
		var text = ("Your %s blows up and takes their %s with it." if mine else "His %s blows up and takes your %s with it.") % [_name(bomb), ", ".join(names)]
		_remove(bomb)
		return text
	return ""


# One of his pieces turns into something about as good, or better.
func _makeover() -> String:
	return _change_one("He turns his %s into %s.", -1, 3)


func _backfire() -> String:
	return _change_one("Oops. His own %s shrinks to %s.", -5, -2)


# `least` and `most`: how much more the new piece is worth than the old one.
func _change_one(text, least, most) -> String:
	var pieces = _his().filter(func(p): return p != _last_moved())
	pieces.shuffle()
	for p in pieces:
		var value = Globals.piece_value(p.piece_type)
		var options = Globals.WHEEL_PIECES.filter(func(t):
			var d = Globals.piece_value(t) - value
			return t != p.piece_type and d >= least and d <= most)
		if options.is_empty():
			continue
		var was = _name(p)
		_turn_into(p, options.pick_random())
		b._mark_enchanted([p])
		return text % [was, b._a(_name(p))]
	return ""


func _switcheroo() -> String:
	var pieces = _his().filter(func(p): return p != _last_moved())
	pieces.shuffle()
	for x in pieces:
		for y in pieces:
			if x.piece_type == y.piece_type or not b._pawn_rank_ok(x.piece_type, y.chess_position) or not b._pawn_rank_ok(y.piece_type, x.chess_position):
				continue
			var x_square = b.get_square(x.chess_position)
			b._place(x, b.get_square(y.chess_position))
			b._place(y, x_square)
			b._mark_enchanted([x, y])
			return "His %s and %s trade places." % [_name(x), _name(y)]
	return ""


func _conjure() -> String:
	var sq = b._summon_square(_spinner())
	if _his().size() >= 15 or sq == "":
		return ""
	var p = _make(Globals.Piece_Type_ENUMs.PAWN, sq)
	p.trick_left = 0  # this one stays
	b._mark_enchanted([p])
	return ("You get a new Pawn on %s." if mine else "He gets a new Pawn on %s.") % sq


func _upgrade() -> String:
	var options = _his().filter(func(p): return not Globals.is_pawn_type(p.piece_type) and p.piece_type not in [Globals.Piece_Type_ENUMs.QUEEN, Globals.Piece_Type_ENUMs.AMAZON] \
		and not p.piece_modifiers.any(func(m): return Globals.CHEZZARD_UPGRADES.has(m)))
	if options.is_empty():
		return ""
	var p = options.pick_random()
	var id = Globals.CHEZZARD_UPGRADES.keys().pick_random()
	p.piece_modifiers.append(id)
	p.sanctuary_used = false
	b._mark_enchanted([p])
	return "His %s gets %s: %s." % [_name(p), id.capitalize(), Globals.CHEZZARD_UPGRADES[id]]


func _relic() -> String:
	var options = Globals.CHEZZARD_RELICS.keys().filter(func(id): return id not in b.enemy_relics and not Globals.CHEZZARD_RELICS[id].has("start"))
	if options.is_empty():
		return ""
	var id = options.pick_random()
	b.enemy_relics.append(id)
	return "He pulls out %s. %s" % [Globals.RELICS[id]["name"], Globals.CHEZZARD_RELICS[id]["desc"]]


# The curses from Globals.EFFECTS that make sense halfway through a fight.
func _curse(id) -> String:
	var compound = _yours().filter(func(p): return Globals.simplify_target(p.piece_type) != p.piece_type)
	if (id == "sharp_mind" and b.chezzard_extra_elo > 0) \
			or (id == "hexed" and _yours().size() < 2) \
			or (id == "tax_collector" and b.capture_gold_mult <= 0) \
			or (id == "no_takebacks" and (not b.computer_opponent or b.undo_charges_remaining <= 0)) \
			or (id == "clipped_wings" and compound.is_empty()):
		return ""
	if RunState.has_relic("cursebreaker") and randf() < 0.5:
		return "It fizzled! (Cursebreaker)"
	match id:
		"sharp_mind":
			b.chezzard_extra_elo += Globals.EFFECTS[id]["elo"]
		"tax_collector":
			b.capture_gold_mult = 0
		"no_takebacks":
			b.undo_charges_remaining = 0
		"clipped_wings":
			for p in compound:
				_turn_into(p, Globals.simplify_target(p.piece_type))
			b._mark_enchanted(compound)
		"hexed":
			_hex()
	return Globals.EFFECTS[id]["desc"]


func _hex() -> void:
	var hit = _yours()
	hit.shuffle()
	hit = hit.slice(0, Globals.EFFECTS["hexed"]["count"])
	for p in hit:
		var E = Globals.Piece_Type_ENUMs
		p.piece_modifiers.append(Globals.HEXES.filter(func(h):
			if h in ["slow_starter", "chained"] or p.has_modifier(h):
				return false  # both only make sense from the first move on
			return h != "racist" or p.piece_type not in [E.KNIGHT, E.MULE]).pick_random())  # it could never move
	b._mark_enchanted(hit)


# --- Helpers ---

# "His" is whoever is spinning, "yours" the other side.
func _yours():
	return _side("black_pieces" if _spinner() else "white_pieces")


func _his():
	return _side("white_pieces" if _spinner() else "black_pieces")


func _spinner() -> bool:
	return b.player_white == mine


func _last_moved():
	return null if b.moves.is_empty() else b.moves.back()["piece"]


# Everything the wheel may touch: no kings, no walls, nothing already in one.
func _side(group):
	return b.get_tree().get_nodes_in_group(group).filter(func(p):
		return not p.dead and p.trick_left == 0 and not Globals.is_royal(p.piece_type) and not b._is_wall_piece(p))


func _kings_attacked() -> bool:
	return b._royal_attacked(true) or b._royal_attacked(false)


func _name(p) -> String:
	return b._type_name(p.piece_type)


func _turn_into(p, type) -> void:
	b._mark_rook_moved_from(p.chess_position, p)
	b._set_piece_type(p, type)


# A new piece of his that's gone again after a few turns.
func _make(type, sq, white = _spinner()):
	var p = b.make_piece_from_string(Globals.get_fen_string_from_enum(type, white), sq)
	p.origin = ""
	p.get_node("CollisionShape2D").disabled = white != b.player_white  # his side is frozen on your turn
	p.trick_left = Globals.TRICK_LASTS
	b._place(p, b.get_square(sq))
	return p


func _change_side(p, white) -> void:
	p.white = white
	b._sync_side(p)
	b.get_square(p.chess_position).white = white
	b._set_piece_type(p, p.piece_type)  # the other side's sprite
	p.get_node("CollisionShape2D").disabled = white != b.player_white
	p.legal_moves = []


func _clear(p) -> void:
	var sq = b.get_square(p.chess_position)
	sq.has_piece = false
	sq.piece_type = Globals.Piece_Type_ENUMs.NONE


func _remove(p) -> void:
	b._stop_slide()
	_clear(p)
	p.dead = true
	p.global_position = Vector2(-200, -200)
