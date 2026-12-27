extends Node

@onready var square_scene = preload("res://Scenes/square.tscn")
@onready var piece_scene = preload("res://Scenes/piece.tscn")
@onready var top_level = get_parent()

# Emitted when the Back/Forward buttons should be enabled/disabled. The
# BoardAuxiliaryContainer listens and toggles its own buttons, so this script
# never reaches across scenes into them.
signal nav_buttons_enabled(enabled)

var started = false

var possible_letters = ['a', 'b', 'c', 'd', 'e', 'f', 'g', 'h', 'i', 'j', 'k', 'l', 'm', 'n', 'o', 'p', 'q', 'r', 's', 't', 'u', 'v', 'w', 'x', 'y', 'z']
var holding_piece = false
var held_piece = null
var last_held_piece = null

var pending_promotion = {}

var letters_size = 0
var numbers_size = 0

#var generated_fen_string = "rnbqkbnr/pppppppp/8/8/4w3/8/ZZZZZZZZ/SMTULTMS"

var generated_fen_string = ""  # set per-game from the mode's layout (GameModes.default_layout)

var board_array : Array

var length = 8
var width = 8

var white_to_move = true
var blank_space_counter = 0

var regex

var skip_for_loop = 0

var black_move_timer

var en_passant_square = ""
var en_passant_attacker_square = ""
var en_passant_pawn_location = ""

var white_castled = false
var black_castled = false

var white_king_moved = false
var black_king_moved = false
var white_rook_queenside_moved = false
var white_rook_kingside_moved = false
var black_rook_queenside_moved = false
var black_rook_kingside_moved = false

# Actual starting files of each rook, used instead of literal "a"/"h" so castling
# rights tracking works when the back rank isn't the standard layout (chess960).
# Defaulted to the standard corners so every non-960 mode is unaffected.
var white_rook_queenside_start_file = "a"
var white_rook_kingside_start_file = "h"
var black_rook_queenside_start_file = "a"
var black_rook_kingside_start_file = "h"

var moves = []
var redo_moves = []
var double_pending_piece = null  # a "double" piece between its two moves (null = normal)
var _rewinding = false  # an undo/redo is still sliding pieces around


var captured_pieces = []
var captured_piece = false

var squares_dict = {}

# Set right before conduct_castling_checks() runs for a chess960 castle: the
# rook's current square (the engine reports castling as "king moves onto its
# own rook"). Cleared once consumed.
var _castle_rook_hint_square = ""

var computer_opponent
var player_white

# --- Per-game rule toggles (Inspector-settable on the Board node) ---
@export var disable_white_castling := false
@export var disable_black_castling := false
# Flip swaps the king-file (e) and queen-file (d) starting pieces for that side.
# A flipped side also loses castling (its royal leaves the e-file).
@export var flip_white_king_queen := false
@export var flip_black_king_queen := false
@export var three_check := false  # win by delivering 3 checks
@export var chess960 := false  # random back rank; castling via king-captures-rook notation
@export var draws_favor_black := false  # a result that would be a draw is instead an automatic Black win
@export var draws_favor_white := false  # same, for White -- the run's "Checkmate Insurance" relic (you're always White in battles)
# Real Atomic Chess (engine blastOnCapture = true, see GameModes "bomber"):
# EVERY capture, either colour, explodes -- not just modifier-tagged pieces
# (that's the separate per-piece "atomic" check below). Mirrors the engine's
# own blast on the client board so our board_array/FEN stay in sync with
# what the engine thinks happened; see the _exploding consumption in move().
@export var blast_on_capture := false
# Petrified: every piece except royals and pawns turns into an immobile wall
# right after capturing. See the _petrifying consumption in move().
@export var petrified_mode := false
var petrify_player_only := false  # Medusa: her own pieces don't turn to stone
var stone_lasts := 0  # Medusa: petrified pieces wake up after missing this many turns (0 = stone for good)
var _petrifying = null

# Atomic (per-piece modifier, Custom mode): a piece flagged "atomic" that
# captures blows up -- itself plus every adjacent non-pawn piece (either
# colour) -- same real-Atomic-chess blast radius, just scoped to one piece
# instead of a whole-game rule. Consumed alongside _petrifying/_glass_breaking
# further down in move().
var _exploding = null

# The Necromancer: one-sided Crazyhouse. Every piece Black captures goes into
# Black's hand (black_hand, piece enums), and the engine may drop it back onto
# the board as Black's own (bestmove "Q@d4" -> drop_piece()). White's captures
# just leave the board as normal -- the variant sets dropRegionWhite = -, and
# White's hand is never sent in the FEN, so the player can never drop.
@export var necromancer := false
var black_hand := []
var _hand_label: Label = null

# Chezzard: he spins his wheel all through the fight, and levels up at random (chezzard_wheel.gd).
@export var spins_wheel := false
var chezzard_level := 1
var chezzard_extra_elo := 0  # Sharp Mind, spun mid-fight
var promote_early := false  # Short Ladder relic
var _trojan_used := false
var _getaway_used := false
var _stolen_used := false
var _whoopee_used := false
var _mustache_used := false
var _chair := ""          # Haunted Chair: the square, once you've lost a piece on it
var _chair_down := false  # ...and whether the block is there yet
var _killer_of_white = null  # Grudge: what captured each side's last piece
var _killer_of_black = null
var _ask_pending := false  # the computer's move waits for _ask_allowed()
var _stolen_spin = null  # this turn's Stolen Slice spin, until you move
var _my_wheel = preload("res://Scripts/chezzard_wheel.gd").new(self, true)
var enemy_relics := []  # his: Globals.CHEZZARD_RELICS
var enemy_relics_used := []  # the once-a-fight ones that are spent
var _his_last_stand_turns := 0
var wheel_landed := []  # what it landed on this fight
var _chez_wheel = preload("res://Scripts/chezzard_wheel.gd").new(self)
var _slide: Tween = null  # the computer's piece on its way to its square

# Relic / modifier battle state (see Globals.RELICS / Globals.MODIFIERS).
@export var opening_book_moves := 0  # Opening Book relic: bonus moves before the enemy's first turn
var _bonus_turn_pending := false     # between the two halves of an Opening Book turn
var _gravedigger_count := 0          # Gravedigger relic: captures so far this battle
var _mate_by_pawn := false           # Executioner relic: the winning mate was a pawn move
# Testing hook: assign materials to squares at startup, e.g. {"d1": "gold"}.
@export var test_materials := {}
# Per-game { square -> [modifier names] }, set from the mode's placements.
var test_modifiers := {}
var capture_gold_mult := 1       # floor effects: Tax Collector 0, Gold Rush 2
var origin_overrides := {}       # start square -> real army slot, when they differ (Mirror Match)

# 3-check tracking (used only when three_check is on)
signal three_check_won(white_won)
var white_checks := 0
var black_checks := 0

# Emitted once when the side to move has no legal moves (checkmate/stalemate).
# board_container listens and shows the game-over popup.
signal game_over(result_text)
var game_over_emitted := false
var win_awarded := false  # economy: win reward paid once per battle
var player_won := false  # set at game over: did the player (white) win?
var _glass_breaking = null  # a glass piece that rolled to shatter after capturing
var _slippery_popup: CanvasLayer = null  # the active Yes/No "upright this piece?" prompt, if any
var _martyr_killing = null  # a capturer that must also die -- the piece it just captured was tagged "martyr"

# Vs-computer Undo limiting (hotseat is unrestricted -- see undo()). Set by
# board_container at battle start: 1 baseline, +1 if the "mulligan" relic is
# owned during a run. -1 means "unset" -- treated as unlimited, a safe
# fallback if something ever builds a board without going through the normal
# board_container._configure_and_start() path.
var undo_charges_remaining := -1

# Mode flags (set by GameModes.apply). unroyal: no royalty, win by capturing all
# enemy pieces. head_of_snake_white/black: on THAT colour's checkmate, royalty
# passes to the next piece instead of ending the game -- independent, so a
# "lopsided" game can give it to only one side.
var unroyal := false
var _glove_checks := 0      # Dueling Glove relic: checks paid for this battle
var _gunpowder_used := false
var _gorgon_used := false
var _heir_used := false
var _last_stand_turns := 0  # Last Stand relic: your turns since you were down to its last few pieces
var enemy_needs_queens := false  # Queen Mother: with no Queen left the rest give up and you win
var enemy_flees_at := 0  # Goblin Horde: once this few enemies are left they run away and you win (0 = never)
var head_of_snake_white := false
var head_of_snake_black := false
var stone_kings := false  # Rat King: a mated king turns to stone until only one is left
# King of the Hill / King Race: both end the game via the engine's own
# "flag reached" rule, not checkmate, which doesn't reduce legal moves to
# zero -- so the normal perft-based game-over detection never fires for
# either. Checked client-side every turn instead (_check_koth_win /
# _check_king_race_win).
var koth := false
var king_race := false

# Brittle curse: an enemy debuff, not a shop modifier. While on, a rotating
# 3-turn cycle (ticked once per player turn, in _finish_move) targets one
# random non-royal player piece: turn 1 of the cycle marks it (mild warning),
# turn 2 upgrades the warning (severe), and turn 3 shatters it if it's still
# the same un-moved piece. Moving the targeted piece at any point clears the
# threat, but the cycle still runs its full 3 turns before targeting a new
# piece -- dodging early doesn't speed up the next pick.
@export var brittle_curse := false
var _brittle_target = null
var _brittle_tick := 0
var _brittle_pick_pending := false  # a new target is due once this turn's legal moves are in

func _enter_tree():
	# Registered early (before children are ready) so nested nodes can find the
	# board via the "board" group instead of brittle get_parent() chains.
	add_to_group("board")

func _ready():
	black_move_timer = $black_move_timer
	regex = RegEx.new()
	regex.compile(r"([a-zA-Z]\d+)")
	# The board itself is built by board_container once the game mode is chosen
	# (build_board), so mode settings (board size, FEN, rules) apply first.

# Builds the board for the current mode config. Called by board_container after
# the mode and opponent are picked.
func build_board():
	computer_opponent = get_parent().computer_opponent
	player_white = get_parent().player_white
	initiate_board(length, width)
	generated_fen_string = _apply_starting_flips(generated_fen_string)
	generate_board_from_fen_string(generated_fen_string)
	_apply_test_materials()
	if chess960:
		_record_960_start_files()
	black_hand = []
	_update_hand_label()
	freeze_black_pieces()

# Chess960: the rooks aren't on a/h, so record which file each side's rooks
# actually started on (lower file = queenside, higher file = kingside) — the
# castling-rights tracking below keys off these instead of literal "a"/"h".
func _record_960_start_files():
	for white in [true, false]:
		var grp = "white_pieces" if white else "black_pieces"
		var rook_files = []
		for p in get_tree().get_nodes_in_group(grp):
			if not p.dead and p.piece_type == Globals.Piece_Type_ENUMs.ROOK:
				rook_files.append(possible_letters.find(p.chess_position[0]))
		if rook_files.size() < 2:
			continue
		rook_files.sort()
		if white:
			white_rook_queenside_start_file = possible_letters[rook_files[0]]
			white_rook_kingside_start_file = possible_letters[rook_files[1]]
		else:
			black_rook_queenside_start_file = possible_letters[rook_files[0]]
			black_rook_kingside_start_file = possible_letters[rook_files[1]]
	
func check_wall(move):
	if get_square(move).piece_type == Globals.Piece_Type_ENUMs.WALL:
		return true
		
	return false
	
	
func add_legal_moves_to_pieces(legal_moves):
	Globals.dprint("[movegen] engine returned %d raw legal moves: %s" % [legal_moves.size(), legal_moves])
	while legal_moves.size() > 0:
		var legal_move = legal_moves.pop_back()
		legal_move = legal_move.split(":")[0]

		var legal_move_array = get_array_of_individual_moves_from_fen_string(legal_move)

		var piece = get_piece(legal_move_array[0])

		if piece != null:
			Globals.dprint("[movegen] %s -> %s assigned to %s (%s) at %s" % [legal_move_array[0], legal_move_array[1], Globals.give_piece_name_from_piece_type(piece.piece_type), "white" if piece.white else "black", piece.chess_position])
			piece.add_legal_move(legal_move_array[1])
			if legal_move_array.size() == 3:
				piece.add_promotion_piece(legal_move_array[2])
		else:
			Globals.dprint("[movegen] WARNING: move %s -> %s has no piece at the from-square (engine/client desync?)" % [legal_move_array[0], legal_move_array[1]])
			


		
# Wall pieces (stone, iron*) go to the engine as "*" wall squares, so the engine
# never generates their moves. We add them game-side for the side to move (right
# after the engine's legal moves). They only step onto empty squares — never
# capturing.
# A piece is an uncapturable "wall" if it has the iron/stone material (works on
# ANY base piece), is a legacy STONE/IRONQUEEN type, or is the literal WALL
# piece type (a placed obstacle, or a piece that just petrified). Walls go to
# the engine as "*" and the game generates their moves (below) -- WALL gets
# none at all, since it's meant to be genuinely dead, not just uncapturable.
func _is_wall_piece(piece):
	if piece == null:
		return false
	if piece.piece_material == "iron" or piece.piece_material == "stone":
		return true
	if piece.piece_type == Globals.Piece_Type_ENUMs.STONE \
		or piece.piece_type == Globals.Piece_Type_ENUMs.IRONQUEEN \
		or piece.piece_type == Globals.Piece_Type_ENUMs.WALL:
		return true
	if piece is Dictionary:
		return false  # _zombie_square_ok()'s stand-in -- no modifiers to check
	# Sanctuary (this enemy turn only) and an on-duty Bodyguard are walls too.
	if piece.sanctuary_active:
		return true
	return piece.has_modifier("bodyguard") and _bodyguard_on_duty(piece)

# Bodyguard: on duty while next to one of its own royals -- unless it's
# attacking the enemy royal, since a wall's check is invisible to the engine.
func _bodyguard_on_duty(piece):
	if piece.dead:
		return false
	var guarding = false
	for r in _royals(piece.white):
		if _chebyshev(piece.chess_position, r.chess_position) == 1:
			guarding = true
			break
	if not guarding:
		return false
	for r in _royals(not piece.white):
		if _attacks_geom(piece, r.chess_position):
			return false
	return true

# Every live royal piece of a colour (any registry "royal" type, not just
# KING/PRINCE like _find_royal()).
func _royals(white):
	var out = []
	for p in get_tree().get_nodes_in_group("white_pieces" if white else "black_pieces"):
		if not p.dead and Globals.PIECE_REGISTRY.get(p.piece_type, {}).get("royal", false):
			out.append(p)
	return out

func _chebyshev(a, b):
	var df = abs(possible_letters.find(a[0]) - possible_letters.find(b[0]))
	var dr = abs(int(a.substr(1)) - int(b.substr(1)))
	return max(df, dr)

# Is `piece` attacked by any live enemy piece right now?
func _is_attacked(piece):
	for p in get_tree().get_nodes_in_group("black_pieces" if piece.white else "white_pieces"):
		if not p.dead and _attacks(p, piece.chess_position) and not _cant_capture(p, piece):
			return true
	return false

# Traits that stop one piece capturing another. Never about a king: check and mate
# stay what they always are.
func _cant_capture(attacker, victim):
	if Globals.is_royal(victim.piece_type):
		return false
	if victim.has_modifier("thick_skin") and Globals.is_pawn_type(attacker.piece_type):
		return true
	if victim.has_modifier("stubborn") and not victim.moved:
		return true
	if victim.has_modifier("buddy_system") and _has_buddy(victim):
		return true
	return _is_bullied(attacker)

func _has_buddy(piece):
	return get_tree().get_nodes_in_group("white_pieces" if piece.white else "black_pieces").any(func(p):
		return not p.dead and p != piece and p.piece_type == piece.piece_type and _chebyshev(p.chess_position, piece.chess_position) == 1)

func _is_bullied(piece):
	return not Globals.is_royal(piece.piece_type) and get_tree().get_nodes_in_group("black_pieces" if piece.white else "white_pieces").any(func(p):
		return not p.dead and p.has_modifier("bully") and _attacks(p, piece.chess_position))

# Would a trait forbid this move?
func _banned(piece, to):
	if piece.cooldown_until > moves.size():
		return true
	var victim = get_piece(to)
	if victim == null and _is_capturing_move(piece, to):
		victim = get_en_passant_piece()
	return victim != null and victim.white != piece.white and _cant_capture(piece, victim)

# Ask the computer for its move. If a trait limits what it may do, that waits for the
# list of legal moves (on_perft_done), so it can be told which ones to pick from.
func _ask_enemy():
	_ask_pending = false
	for p in get_tree().get_nodes_in_group("pieces"):
		if p.dead:
			continue
		if (p.cooldown_until > moves.size() and p.white == white_to_move) or (p.white != white_to_move \
				and ["thick_skin", "stubborn", "buddy_system", "bully"].any(func(m): return p.has_modifier(m))):
			_ask_pending = true
			return
	top_level.send_to_stockfish("go depth 10")

func _ask_allowed(listed, in_check):
	_ask_pending = false
	var okay = []
	for line in listed:
		var uci = line.split(":")[0]
		var squares = get_array_of_individual_moves_from_fen_string(uci)
		var p = null if "@" in uci else get_piece(squares[0])
		if p == null or not _banned(p, squares[1]):
			okay.append(uci)
	if not okay.is_empty():
		top_level.send_to_stockfish("go depth 10 searchmoves " + " ".join(okay))
		return
	for p in get_tree().get_nodes_in_group("white_pieces" if white_to_move else "black_pieces"):
		p.legal_moves = []
	if in_check:
		check_game_over(true)  # the only ways out were captures he can't make
	else:
		_pass_turn()

# Is the side to move in check? Computed from the board, NOT from the engine's
# eval: that only prints "(in check)" for a side with one literal KING, never
# for pseudo-royals (Prince, Royal Knight, Pseudoking, two Kings, ...), so
# mating any of those used to be scored as a draw.
func is_in_check():
	return _royal_attacked(white_to_move)

func _royal_attacked(white):
	var royals = _royals(white)
	if blast_on_capture:
		# Atomic: a royal touching the enemy royal can't be checked (capturing
		# it would blow up both).
		for r in royals:
			for e in _royals(not white):
				if _chebyshev(r.chess_position, e.chess_position) == 1:
					return false
	for r in royals:
		if not _is_wall_piece(r) and _is_attacked(r):  # an iron/stone royal can't be captured
			return true
	return false

# One finished "go perft 1": refresh every piece's legal moves for the new
# position, then settle check / game over.
func on_perft_done(engine_moves, no_engine_moves):
	if game_over_emitted:
		return
	var turn = white_to_move
	var in_check = is_in_check()
	if three_check and in_check:
		register_check(not white_to_move)  # whoever just moved gave the check
		if game_over_emitted:
			return  # that was the third one
	if in_check:
		_pay_herald()
	var listed = engine_moves.duplicate()  # the next line empties it
	add_legal_moves_to_pieces(engine_moves)
	add_wall_piece_moves()
	apply_modifier_filters()
	_update_skip_button()
	_update_slice_button()
	if white_to_move != turn:
		return  # a double piece had no second move: the turn passed, and its own perft is coming
	if (double_pending_piece != null or _bonus_turn_pending) and computer_opponent and is_computer_turn():
		_ask_bonus_move(listed)
		return
	if _ask_pending and not no_engine_moves and computer_opponent and is_computer_turn():
		_ask_allowed(listed, in_check)
		if game_over_emitted or white_to_move != turn:
			return
	unfreeze_buttons()
	if _brittle_pick_pending and white_to_move == player_white:
		_brittle_pick_pending = false
		_brittle_target = _pick_brittle_target()
		if _brittle_target != null:
			_brittle_target.brittle_stage = 1
			_brittle_target.queue_redraw()
	if no_engine_moves:
		if not in_check and not _side_to_move_has_move() and _cancel_spin():
			return
		check_game_over(in_check)
	elif _stuck_by_modifiers(in_check):
		if in_check:
			check_game_over(true)  # nothing allowed to move can save the king
		else:
			_pass_turn()
	elif _insufficient_material():
		_end_in_draw("nobody can checkmate")

# The engine sees legal moves, but modifiers (cooldowns, Duelist, Pacifist, ...)
# forbid all of them. Uprighting a Slippery piece still counts as something to do.
func _stuck_by_modifiers(in_check):
	if (computer_opponent and is_computer_turn()) or _side_to_move_has_move():
		return false
	if in_check:
		return true
	for p in get_tree().get_nodes_in_group("white_pieces" if white_to_move else "black_pieces"):
		if not p.dead and p.has_modifier("slippery"):
			return false
	return true

# Nothing can move this turn: skip it. If the other side was just skipped too,
# nobody can ever move again.
func _pass_turn():
	if not moves.is_empty() and moves.back().get("forced", false):
		_end_in_draw("nobody can move")
		return
	redo_moves.clear()
	var piece = null
	for p in get_tree().get_nodes_in_group("white_pieces" if white_to_move else "black_pieces"):
		if not p.dead:
			piece = p
			break
	moves.append({"pass": true, "forced": true, "piece": piece, "before": _snapshot()})
	_bonus_turn_pending = false
	en_passant_square = ""
	en_passant_pawn_location = ""
	_flip_turn(piece.white)
	flash_message("None of your pieces can move -- turn skipped" if piece.white == player_white else "None of their pieces can move -- turn skipped")
	_finish_move("pass", "")

# Pieces that can never checkmate with only their own king's help, checked against
# every position. A lone Prince is far easier to mate, so his list is shorter.
const _CANT_MATE_KING = [Globals.Piece_Type_ENUMs.KNIGHT, Globals.Piece_Type_ENUMs.BISHOP, Globals.Piece_Type_ENUMs.SHORTBISHOP,
	Globals.Piece_Type_ENUMs.MULE, Globals.Piece_Type_ENUMs.FERZ, Globals.Piece_Type_ENUMs.GIRAFFE, Globals.Piece_Type_ENUMs.CAMEL,
	Globals.Piece_Type_ENUMs.ZEBRA, Globals.Piece_Type_ENUMs.ALFIL, Globals.Piece_Type_ENUMs.DABBABA,
	Globals.Piece_Type_ENUMs.DABBABARIDER, Globals.Piece_Type_ENUMs.KNIGHTRIDER]
const _CANT_MATE_PRINCE = [Globals.Piece_Type_ENUMs.BISHOP, Globals.Piece_Type_ENUMs.SHORTBISHOP,
	Globals.Piece_Type_ENUMs.MULE, Globals.Piece_Type_ENUMs.FERZ]
const _ONE_COLOUR = [Globals.Piece_Type_ENUMs.BISHOP, Globals.Piece_Type_ENUMs.SHORTBISHOP,
	Globals.Piece_Type_ENUMs.MULE, Globals.Piece_Type_ENUMs.FERZ]

# Automatic draw: neither side has enough left to ever checkmate. King vs Prince
# isn't one -- the King checks diagonally, the Prince can't, and it's a forced win.
func _insufficient_material():
	if koth or king_race or unroyal or spins_wheel or not black_hand.is_empty():
		return false  # there's another way to win, or more pieces to come
	var E = Globals.Piece_Type_ENUMs
	var kings = {true: [], false: []}
	var others = []
	var walls = false
	for p in get_tree().get_nodes_in_group("pieces"):
		if p.dead:
			continue
		if p.piece_type in [E.KING, E.PRINCE, E.PSEUDOKING]:
			kings[p.white].append(p.piece_type == E.PRINCE)
		elif p.piece_type == E.WALL:
			walls = true
		else:
			others.append(p)
	if kings[true].size() != 1 or kings[false].size() != 1 or kings[true] != kings[false]:
		return false
	if others.is_empty():
		return true
	if walls or three_check:
		return false  # a wall can box a king in, and Three Check only needs checks
	var princes = kings[true][0]
	if others.size() == 1:
		return others[0].piece_type in (_CANT_MATE_PRINCE if princes else _CANT_MATE_KING)
	# Any number of bishops, all on one colour of square.
	var colours = {}
	for p in others:
		if p.piece_type not in _ONE_COLOUR:
			return false
		colours[(possible_letters.find(p.chess_position[0]) + int(p.chess_position.substr(1))) % 2] = true
	return not princes and colours.size() == 1

# You just gave check: Dueling Glove pays for any, Herald only if the piece that
# moved is itself giving it.
func _pay_herald():
	if white_to_move == player_white or moves.is_empty():
		return
	if _glove_checks < 5 and RunState.in_run and RunState.has_relic("dueling_glove"):
		_glove_checks += 1
		RunState.add_gold(6, "dueling_glove")
	var record = moves.back()
	var piece = record["piece"]
	if piece.dead or piece.white != player_white or not piece.has_modifier("herald") or record.get("herald_paid", false):
		return
	for r in _royals(white_to_move):
		if _attacks(piece, r.chess_position):
			record["herald_paid"] = true  # a crowning re-runs this position
			RunState.add_gold(Globals.MODIFIERS["herald"]["gold"], "herald")
			return

func add_wall_piece_moves():
	var group = "white_pieces" if white_to_move else "black_pieces"
	for piece in get_tree().get_nodes_in_group(group):
		if piece.dead or not _is_wall_piece(piece):
			continue
		# Legacy dedicated types keep their own movement; otherwise an iron/stone
		# piece keeps its BASE type's movement.
		match piece.piece_type:
			Globals.Piece_Type_ENUMs.STONE:
				_add_king_step_moves(piece)
			Globals.Piece_Type_ENUMs.IRONQUEEN:
				_add_slider_moves(piece, true, true)  # orthogonal + diagonal = queen
			Globals.Piece_Type_ENUMs.WALL:
				pass  # fully immobile -- no moves at all, not even to block a check
			_:
				_add_base_type_moves(piece)
		# The engine never sees wall moves, so nothing else stops one exposing the
		# king (stepping out of a pin) or ignoring a check. Keep only moves that
		# leave the royals safe -- in check, that means blocking the line.
		piece.legal_moves = piece.legal_moves.filter(func(m): return _wall_move_safe(piece, m))

# Would moving wall piece `piece` to the empty square `to` leave its own royal
# attacked? Temporarily applies the move to the square occupancy _attacks()
# reads, then restores it.
func _wall_move_safe(piece, to):
	var from_pos = piece.chess_position
	var from_sq = get_square(from_pos)
	var to_sq = get_square(to)
	from_sq.has_piece = false
	to_sq.has_piece = true
	piece.chess_position = to
	var safe = not _royal_attacked(piece.white)
	piece.chess_position = from_pos
	to_sq.has_piece = false
	from_sq.has_piece = true
	return safe

# Does `piece` attack `target` (movement + blocking, ignoring check legality)? Used
# to find the checker. Enemy walls are "*" to the engine and never give check.
func _attacks(piece, target):
	if _is_wall_piece(piece):
		return false
	return _attacks_geom(piece, target)

# _attacks() without the wall check -- pure movement geometry + blocking.
func _attacks_geom(piece, target):
	var pf = possible_letters.find(piece.chess_position[0])
	var pr = int(piece.chess_position.substr(1, piece.chess_position.length() - 1))
	var tf = possible_letters.find(target[0])
	var tr = int(target.substr(1, target.length() - 1))
	var df = tf - pf
	var dr = tr - pr
	if df == 0 and dr == 0:
		return false
	var adf = abs(df)
	var adr = abs(dr)
	var ranges = _slide_ranges(piece.piece_type)
	if (df == 0 or dr == 0) and ranges[0] >= max(adf, adr) and _ray_clear(piece.chess_position, target):
		return true
	if adf == adr and ranges[1] >= adf and _ray_clear(piece.chess_position, target):
		return true
	for o in _leap_offsets(piece.piece_type):
		if df == o[0] and dr == o[1]:
			return true
	if piece.piece_type == Globals.Piece_Type_ENUMs.KNIGHTRIDER and _rider_reaches(pf, pr, df, dr):
		return true
	if Globals.is_pawn_type(piece.piece_type):
		if dr == (1 if piece.white else -1) and adf == 1:
			return true
	return false

# Knightrider: repeated knight leaps in one direction, every landing square
# before the target empty.
func _rider_reaches(pf, pr, df, dr):
	for o in _OFF_KNIGHT:
		var n = maxi(abs(df), abs(dr)) / 2
		if n < 1 or df != o[0] * n or dr != o[1] * n:
			continue
		for k in range(1, n):
			if get_square(str(possible_letters[pf + o[0] * k]) + str(pr + o[1] * k)).has_piece:
				return false
		return true
	return false

# [orthogonal range, diagonal range] for sliders/steppers (0 = doesn't slide that
# way, 99 = unlimited). King-type steps are range 1. Leapers use _leap_offsets.
func _slide_ranges(t):
	var E = Globals.Piece_Type_ENUMs
	match t:
		E.ROOK, E.CHANCELLOR: return [99, 0]
		E.BISHOP, E.ARCHBISHOP: return [0, 99]
		E.QUEEN, E.EMPRESS, E.AMAZON, E.ROYALQUEEN: return [99, 99]
		E.ROYALROOK: return [99, 1]
		E.ROYALBISHOP: return [1, 99]
		E.SHORTROOK: return [4, 0]
		E.SHORTBISHOP: return [0, 3]
		E.PRINCESS: return [4, 3]
		E.KING, E.MAN, E.STONE, E.ROYALKNIGHT: return [1, 1]
		E.PRINCE: return [1, 0]
		E.MULE, E.FERZ: return [0, 1]
		_: return [0, 0]

# Leap offsets [df, dr] for jumpers (and the jumping component of compounds).
func _leap_offsets(t):
	var E = Globals.Piece_Type_ENUMs
	match t:
		E.KNIGHT, E.ARCHBISHOP, E.CHANCELLOR, E.AMAZON, E.ROYALKNIGHT, E.KNIGHTRIDER:
			return _OFF_KNIGHT
		E.CAMEL: return _OFF_CAMEL
		E.ZEBRA: return _OFF_ZEBRA
		E.ALFIL: return _OFF_ALFIL
		E.DABBABA, E.DABBABARIDER: return _OFF_DABBABA
		E.GIRAFFE: return _OFF_GIRAFFE
		E.WILDEBEEST: return _OFF_KNIGHT + _OFF_CAMEL
		E.BUFFALO: return _OFF_KNIGHT + _OFF_CAMEL + _OFF_ZEBRA
		_: return []

# True if every square strictly between `from_sq` and `to_sq` (along a line) is empty.
func _ray_clear(from_sq, to_sq):
	var ff = possible_letters.find(from_sq[0])
	var fr = int(from_sq.substr(1, from_sq.length() - 1))
	var tf = possible_letters.find(to_sq[0])
	var tr = int(to_sq.substr(1, to_sq.length() - 1))
	var sf = sign(tf - ff)
	var sr = sign(tr - fr)
	var nf = ff + sf
	var nr = fr + sr
	while nf != tf or nr != tr:
		if get_square(str(possible_letters[nf]) + str(nr)).has_piece:
			return false
		nf += sf
		nr += sr
	return true

# Sliding move generation to empty squares only (stops before any piece, since
# wall pieces can't capture). orthogonal = rook lines, diagonal = bishop lines.
func _add_slider_moves(piece, orthogonal, diagonal, max_range = 0):
	var dirs = []
	if orthogonal:
		dirs += [[1, 0], [-1, 0], [0, 1], [0, -1]]
	if diagonal:
		dirs += [[1, 1], [1, -1], [-1, 1], [-1, -1]]
	var file_index = possible_letters.find(piece.chess_position[0])
	var rank = int(piece.chess_position.substr(1, piece.chess_position.length() - 1))
	for d in dirs:
		var nf = file_index
		var nr = rank
		var steps = 0
		while true:
			nf += d[0]
			nr += d[1]
			steps += 1
			if nf < 0 or nf >= width or nr < 1 or nr > length:
				break
			if max_range > 0 and steps > max_range:
				break  # range-limited slider (shortrook = 4, shortbishop = 3, ...)
			var target = str(possible_letters[nf]) + str(nr)
			if get_square(target).has_piece:
				break  # blocked — can't capture, so stop before the piece
			piece.add_legal_move(target)

func _add_king_step_moves(piece):
	var file_index = possible_letters.find(piece.chess_position[0])
	var rank = int(piece.chess_position.substr(1, piece.chess_position.length() - 1))
	for df in [-1, 0, 1]:
		for dr in [-1, 0, 1]:
			if df == 0 and dr == 0:
				continue
			var nf = file_index + df
			var nr = rank + dr
			if nf < 0 or nf >= width or nr < 1 or nr > length:
				continue
			var target = str(possible_letters[nf]) + str(nr)
			if not get_square(target).has_piece:
				piece.add_legal_move(target)

# Offset tables for game-side move generation of iron/stone wall pieces.
const _DIRS_ORTHO := [[1, 0], [-1, 0], [0, 1], [0, -1]]
const _DIRS_DIAG := [[1, 1], [1, -1], [-1, 1], [-1, -1]]
const _DIRS_KING := [[1, 0], [-1, 0], [0, 1], [0, -1], [1, 1], [1, -1], [-1, 1], [-1, -1]]
const _OFF_KNIGHT := [[1, 2], [2, 1], [2, -1], [1, -2], [-1, -2], [-2, -1], [-2, 1], [-1, 2]]
const _OFF_CAMEL := [[1, 3], [3, 1], [3, -1], [1, -3], [-1, -3], [-3, -1], [-3, 1], [-1, 3]]
const _OFF_ZEBRA := [[2, 3], [3, 2], [3, -2], [2, -3], [-2, -3], [-3, -2], [-3, 2], [-2, 3]]
const _OFF_ALFIL := [[2, 2], [2, -2], [-2, 2], [-2, -2]]
const _OFF_DABBABA := [[2, 0], [-2, 0], [0, 2], [0, -2]]
const _OFF_GIRAFFE := [[3, 3], [3, -3], [-3, -3], [-3, 3]]  # what the engine's "G" really is

# Add a leap to each given offset, onto empty squares only (walls never capture).
func _add_offset_moves(piece, offsets):
	var file_index = possible_letters.find(piece.chess_position[0])
	var rank = int(piece.chess_position.substr(1, piece.chess_position.length() - 1))
	for o in offsets:
		var nf = file_index + o[0]
		var nr = rank + o[1]
		if nf < 0 or nf >= width or nr < 1 or nr > length:
			continue
		var target = str(possible_letters[nf]) + str(nr)
		if not get_square(target).has_piece:
			piece.add_legal_move(target)

# One-step-forward generation for iron pawns (no capture, no double-step).
func _add_pawn_moves(piece):
	var file_index = possible_letters.find(piece.chess_position[0])
	var rank = int(piece.chess_position.substr(1, piece.chess_position.length() - 1))
	var nr = rank + (1 if piece.white else -1)
	if nr >= 1 and nr <= length:
		var target = str(possible_letters[file_index]) + str(nr)
		if not get_square(target).has_piece:
			piece.add_legal_move(target)

# Generate an iron piece's moves from its BASE type's movement (empty squares
# only). Riders / shogi generals fall back to a king step for now.
func _add_base_type_moves(piece):
	var E = Globals.Piece_Type_ENUMs
	match piece.piece_type:
		E.QUEEN, E.EMPRESS:
			_add_slider_moves(piece, true, true, 0)
		E.ROOK:
			_add_slider_moves(piece, true, false, 0)
		E.BISHOP:
			_add_slider_moves(piece, false, true, 0)
		E.SHORTROOK:
			_add_slider_moves(piece, true, false, 4)
		E.SHORTBISHOP:
			_add_slider_moves(piece, false, true, 3)
		E.PRINCESS:
			_add_slider_moves(piece, true, false, 4)
			_add_slider_moves(piece, false, true, 3)
		E.KING, E.MAN:
			_add_offset_moves(piece, _DIRS_KING)
		E.PRINCE:
			_add_offset_moves(piece, _DIRS_ORTHO)   # wazir
		E.MULE, E.FERZ:
			_add_offset_moves(piece, _DIRS_DIAG)    # ferz
		E.KNIGHT:
			_add_offset_moves(piece, _OFF_KNIGHT)
		E.CAMEL:
			_add_offset_moves(piece, _OFF_CAMEL)
		E.ZEBRA:
			_add_offset_moves(piece, _OFF_ZEBRA)
		E.ALFIL:
			_add_offset_moves(piece, _OFF_ALFIL)
		E.DABBABA:
			_add_offset_moves(piece, _OFF_DABBABA)
		E.GIRAFFE:
			_add_offset_moves(piece, _OFF_GIRAFFE)
		E.WILDEBEEST:
			_add_offset_moves(piece, _OFF_KNIGHT)
			_add_offset_moves(piece, _OFF_CAMEL)
		E.BUFFALO:
			_add_offset_moves(piece, _OFF_KNIGHT)
			_add_offset_moves(piece, _OFF_CAMEL)
			_add_offset_moves(piece, _OFF_ZEBRA)
		E.ARCHBISHOP:
			_add_slider_moves(piece, false, true, 0)
			_add_offset_moves(piece, _OFF_KNIGHT)
		E.CHANCELLOR:
			_add_slider_moves(piece, true, false, 0)
			_add_offset_moves(piece, _OFF_KNIGHT)
		E.AMAZON:
			_add_slider_moves(piece, true, true, 0)
			_add_offset_moves(piece, _OFF_KNIGHT)
		E.ROYALKNIGHT:
			_add_offset_moves(piece, _DIRS_KING)
			_add_offset_moves(piece, _OFF_KNIGHT)
		E.ROYALBISHOP:
			_add_offset_moves(piece, _DIRS_KING)
			_add_slider_moves(piece, false, true, 0)
		E.ROYALROOK:
			_add_offset_moves(piece, _DIRS_KING)
			_add_slider_moves(piece, true, false, 0)
		E.PAWN, E.SHORTPAWN, E.BACKPAWN:
			_add_pawn_moves(piece)  # NOTE: forward-only -- an iron/stone BACKPAWN loses its backward step
		_:
			_add_offset_moves(piece, _DIRS_KING)    # fallback (riders / shogi generals)

## Apply test materials (Inspector dict of square -> material name) after setup.
func _apply_test_materials():
	for sq in test_materials:
		var p = get_piece(sq)
		if p:
			p.apply_material(test_materials[sq])
	for sq in test_modifiers:
		var p = get_piece(sq)
		if p:
			p.apply_modifiers(test_modifiers[sq])
			_init_modifier_state(p)
	for sq in origin_overrides:
		var p = get_piece(sq)
		if p:
			p.origin = origin_overrides[sq]

# One-time setup for modifiers that establish starting state at battle setup,
# rather than re-arming on some later event the way time1/time2's cooldown
# re-arms after a move -- currently just Slow Starter.
func _init_modifier_state(piece):
	if piece.has_modifier("slow_starter"):
		piece.cooldown_until = 2 * Globals.MODIFIERS["slow_starter"]["start_cooldown"]

# Game-side modifier move filters, run after legal moves are populated. "racist"
# (colourbound) keeps a piece to squares of the colour it currently stands on
# (which is the colour it started on, since it only ever moves same-colour). The
# engine still sees a normal piece — fine, since the player picks from the
# filtered set and same-colour moves are a subset of the engine's legal moves.
func apply_modifier_filters():
	for group in ["white_pieces", "black_pieces"]:
		for piece in get_tree().get_nodes_in_group(group):
			if piece.dead:
				continue
			piece.queue_redraw()  # refresh the cooldown/racist/slippery/metronome overlay
			if piece.has_modifier("slippery"):
				piece.legal_moves = []  # no normal move -- only prompt_slippery_correction() can spend this piece's turn
				continue
			# Metronome: alternates active/resting based purely on its OWN side's
			# turn parity, regardless of whether it actually moved on an active
			# turn. Gated on white_to_move == piece.white because this loop runs
			# for BOTH colours every single ply -- without that gate the state
			# would flip twice per round (once per side's ply) and cancel out.
			if piece.has_modifier("metronome") and white_to_move == piece.white:
				if piece.metronome_resting:
					piece.legal_moves = []
				piece.metronome_resting = not piece.metronome_resting
			if piece.cooldown_until > moves.size():
				piece.legal_moves = []  # timed piece still on cooldown this turn
				continue
			if piece.white == white_to_move:
				piece.legal_moves = piece.legal_moves.filter(func(m): return not _banned(piece, m))
			if piece.has_modifier("racist"):
				_filter_colorbound(piece)
			if piece.has_modifier("chained"):
				_filter_chained(piece)
			if piece.has_modifier("pacifist"):
				_filter_pacifist(piece)
			if piece.has_modifier("duelist"):
				_filter_duelist(piece)
			if piece.has_modifier("berserker"):
				_filter_berserker(piece)
			if piece.has_modifier("swap") and not piece.swap_used and piece.white == white_to_move:
				_add_swap_targets(piece)
			if piece.has_modifier("recall") and piece.white == white_to_move:
				_add_recall_target(piece)
			if piece.white == white_to_move:
				_add_trades(piece)
				_add_grudge(piece)
	_add_getaway()
	# A bonus move can never take the king: he's had no turn to get out of the way.
	if double_pending_piece != null or _bonus_turn_pending:
		var kings = _royals(not white_to_move).map(func(r): return r.chess_position)
		for piece in get_tree().get_nodes_in_group("white_pieces" if white_to_move else "black_pieces"):
			piece.legal_moves = piece.legal_moves.filter(func(m): return m not in kings)
	# Double: during the second half, only the double piece may move.
	if _bonus_turn_pending and double_pending_piece == null and not _side_to_move_has_move():
		_end_bonus_turn()
	if double_pending_piece != null:
		for piece in get_tree().get_nodes_in_group("pieces"):
			if piece != double_pending_piece:
				piece.legal_moves = []
		if double_pending_piece.legal_moves.is_empty():
			_end_bonus_turn()  # can't move again -> just end the turn
		else:
			# Re-enable the piece for its second pickup. We skipped _flip_turn (to keep
			# the turn), which is normally what re-enables the side-to-move's pieces, so
			# without this the double piece's collision stays disabled and it can't be
			# grabbed again.
			double_pending_piece.get_node("CollisionShape2D").disabled = computer_opponent and is_computer_turn()

# Recall: the starting square as one extra move. Skipped when the piece could
# get there by its normal movement, so move() can tell the two apart.
func _add_recall_target(piece):
	if _is_wall_piece(piece) or not _is_recall_move(piece, piece.origin):
		return
	if get_square(piece.origin).has_piece or piece.origin in piece.legal_moves:
		return
	if _wall_move_safe(piece, piece.origin):  # it's empty -- just don't expose the king
		piece.legal_moves.append(piece.origin)

func _is_recall_move(piece, to):
	return piece.has_modifier("recall") and not piece.recall_used and piece.origin != "" \
		and to == piece.origin and to != piece.chess_position and not _attacks_geom(piece, to)

# Decoy trait (your king, when he's in check) and Fake Mustache relic (any of your
# pieces): a king trades places with one of his own.
func _add_trades(piece):
	if double_pending_piece != null or _bonus_turn_pending:
		return
	for other in get_tree().get_nodes_in_group("white_pieces" if piece.white else "black_pieces"):
		if other.chess_position not in piece.legal_moves and _king_trade(piece, other) != "":
			piece.legal_moves.append(other.chess_position)

# "decoy", "mustache" or "" if `piece` can't trade places with `other` that way.
func _king_trade(piece, other):
	if piece.dead or other.dead or _is_wall_piece(piece) or _is_wall_piece(other):
		return ""
	var kind = ""
	var king = null
	if Globals.is_royal(other.piece_type) and not Globals.is_royal(piece.piece_type) and piece.has_modifier("decoy") and not piece.decoy_used:
		king = other
		kind = "decoy"
		if not _is_attacked(king):
			return ""
	elif Globals.is_royal(piece.piece_type) and not Globals.is_royal(other.piece_type) and piece.white == player_white \
			and not _mustache_used and RunState.in_run and RunState.has_relic("fake_mustache"):
		king = piece
		kind = "mustache"
		if chess960 and other.piece_type == Globals.Piece_Type_ENUMs.ROOK:
			return ""  # that's how castling is written there
	if king == null:
		return ""
	var friend = piece if king == other else other
	if not _pawn_rank_ok(friend.piece_type, king.chess_position):
		return ""
	var a = piece.chess_position
	piece.chess_position = other.chess_position
	other.chess_position = a
	var safe = not _royal_attacked(piece.white)
	other.chess_position = piece.chess_position
	piece.chess_position = a
	return kind if safe else ""

# Grudge trait: the piece that took your last one, from anywhere.
func _add_grudge(piece):
	var target = _grudge_target(piece)
	if target == null or target.chess_position in piece.legal_moves or not _is_grudge(piece, target.chess_position):
		return
	if not _banned(piece, target.chess_position) and _jump_safe(piece, target.chess_position):
		piece.legal_moves.append(target.chess_position)

func _grudge_target(piece):
	if not piece.has_modifier("grudge") or piece.grudge_used or Globals.is_royal(piece.piece_type) or _is_wall_piece(piece):
		return null
	var killer = _killer_of_white if piece.white else _killer_of_black
	if killer == null or killer.dead or killer.white == piece.white or _is_wall_piece(killer) or Globals.is_royal(killer.piece_type):
		return null
	return killer

func _is_grudge(piece, to):
	var target = _grudge_target(piece)
	return target != null and target.chess_position == to and not _attacks_geom(piece, to) \
		and (_pawn_rank_ok(piece.piece_type, to) or _is_promotion_rank(to, piece.white))

# Take `piece` off its square and put it on the free square `sq`.
func _relocate(piece, sq):
	var old = get_square(piece.chess_position)
	if piece.chess_position == en_passant_pawn_location or sq == en_passant_square:
		en_passant_square = ""
		en_passant_pawn_location = ""
	_mark_rook_moved_from(piece.chess_position, piece)
	old.has_piece = false
	old.piece_type = Globals.Piece_Type_ENUMs.NONE
	_place(piece, get_square(sq))

# The free square nearest to `home` where `ok` holds with the piece standing on it.
func _nearest_free(piece, home, ok: Callable):
	var from = piece.chess_position
	var free = squares_dict.keys().filter(func(sq): return (sq == from or not get_square(sq).has_piece) and _pawn_rank_ok(piece.piece_type, sq))
	free.sort_custom(func(x, y): return _chebyshev(x, home) < _chebyshev(y, home) or (_chebyshev(x, home) == _chebyshev(y, home) and x < y))
	var found = ""
	get_square(from).has_piece = false
	for sq in free:
		if sq == from:
			continue
		piece.chess_position = sq
		get_square(sq).has_piece = true
		var good = ok.call()
		get_square(sq).has_piece = false
		if good:
			found = sq
			break
	piece.chess_position = from
	get_square(from).has_piece = true
	return found

# Whoopee Cushion relic: the first piece to check you each battle goes back to its
# starting square (or the nearest free one). Never if that would leave their king
# hanging on your turn.
func _whoopee():
	if _whoopee_used or white_to_move != player_white or not RunState.in_run or not RunState.has_relic("whoopee_cushion") \
			or not _royal_attacked(player_white):
		return
	_stop_slide()
	var mine = _royals(player_white)
	for p in get_tree().get_nodes_in_group("black_pieces" if player_white else "white_pieces"):
		if p.dead or Globals.is_royal(p.piece_type) or p.origin in ["", p.chess_position] or not mine.any(func(r): return _attacks(p, r.chess_position)):
			continue
		var sq = _nearest_free(p, p.origin, func(): return not _royal_attacked(not player_white) and not mine.any(func(r): return _attacks(p, r.chess_position)))
		if sq == "":
			continue
		_relocate(p, sq)
		_whoopee_used = true
		flash_message("PFFFT! Their %s goes back to %s" % [_type_name(p.piece_type), sq])
		return

# Haunted Chair relic: a block on the square where you lost your first piece, as soon
# as whatever took it has left.
func _haunt():
	if _chair_down or not RunState.in_run or not RunState.has_relic("haunted_chair"):
		return
	if _chair == "":
		for p in captured_pieces:
			if p.white == player_white:
				_chair = p.chess_position
				break
	if _chair == "" or get_square(_chair).has_piece:
		return
	if _chair == en_passant_square:
		en_passant_square = ""
		en_passant_pawn_location = ""
	var block = make_piece_from_string(Globals.get_fen_string_from_enum(Globals.Piece_Type_ENUMs.PAWN, not player_white), _chair)
	block.origin = ""
	_place(block, get_square(_chair))
	_set_piece_type(block, Globals.Piece_Type_ENUMs.WALL)
	_chair_down = true
	flash_message("The chair on %s is haunted. Nobody sits there now" % _chair)

# Coward trait: still attacked as your turn ends, so it runs. Not while it's giving
# check itself, and never if that would expose your king.
func _run_away(p):
	if p.coward_used or _is_wall_piece(p) or _royals(not p.white).any(func(r): return _attacks(p, r.chess_position)) or not _is_attacked(p):
		return
	var colour = _square_color(p.chess_position)
	var sq = _nearest_free(p, p.chess_position, func(): return not _is_attacked(p) and not _royal_attacked(p.white) \
		and (not p.has_modifier("racist") or _square_color(p.chess_position) == colour))
	if sq == "":
		return
	_relocate(p, sq)
	p.coward_used = true
	p.queue_redraw()
	flash_message("Coward! Your %s runs to %s" % [_type_name(p.piece_type), sq])

# Trampler trait: the enemy pawn right behind what was just captured ("behind" = one
# rank further from the capturer's own side). Kept for later if taking it would open a
# line to your own king.
func _trample(piece):
	if piece.trample_used or not piece.has_modifier("trampler"):
		return
	var sq = piece.chess_position[0] + str(int(piece.chess_position.substr(1)) + (1 if piece.white else -1))
	var pawn = get_piece(sq) if squares_dict.has(sq) else null
	if pawn == null or pawn.white == piece.white or not Globals.is_pawn_type(pawn.piece_type) or _is_wall_piece(pawn):
		return
	pawn.dead = true
	get_square(sq).has_piece = false
	if _royal_attacked(piece.white):
		pawn.dead = false
		get_square(sq).has_piece = true
		return
	get_square(sq).piece_type = Globals.Piece_Type_ENUMs.NONE
	_award_capture(piece, pawn)
	pawn.delete_self()
	piece.trample_used = true
	piece.queue_redraw()
	flash_message("Trampled! The pawn behind goes too")

# Getaway Horse relic: a Knight's jump for your king, once per fight. The engine
# doesn't know about it, so it can even get him out of a "checkmate".
func _add_getaway():
	if _getaway_used or white_to_move != player_white or not RunState.in_run or not RunState.has_relic("getaway_horse"):
		return
	for king in _royals(player_white):
		if _is_wall_piece(king):
			continue
		for sq in squares_dict:
			if _is_getaway(king, king.chess_position, sq) and sq not in king.legal_moves and _jump_safe(king, sq):
				king.legal_moves.append(sq)

func _is_getaway(king, from, to):
	if _getaway_used or king.white != player_white or not RunState.in_run or not RunState.has_relic("getaway_horse") or not Globals.is_royal(king.piece_type):
		return false
	var df = absi(possible_letters.find(from[0]) - possible_letters.find(to[0]))
	var dr = absi(int(from.substr(1)) - int(to.substr(1)))
	return mini(df, dr) == 1 and maxi(df, dr) == 2 and not _attacks_geom(king, to)

func _jump_safe(king, to):
	var there = get_piece(to)
	if there == null:
		return not get_square(to).has_piece and _wall_move_safe(king, to)
	if there.white == king.white or _is_wall_piece(there) or Globals.is_royal(there.piece_type):
		return false
	there.dead = true
	var safe = _wall_move_safe(king, to)
	there.dead = false
	get_square(to).has_piece = true
	return safe

# Trojan Horse relic: at the start of your turn, if you've lost a Knight or Mule. Two
# Pawns on the free squares nearest to where it fell, never attacking their king:
# he'd have had no turn to answer it.
func _drop_trojans():
	var E = Globals.Piece_Type_ENUMs
	if _trojan_used or white_to_move != player_white or not RunState.in_run or not RunState.has_relic("trojan_horse"):
		return
	var fallen = captured_pieces.filter(func(p): return p.white == player_white and p.piece_type in [E.KNIGHT, E.MULE] and not p.has_modifier("phoenix"))
	if fallen.is_empty():
		return
	var home = fallen[0].chess_position
	var free = squares_dict.keys().filter(func(sq): return not get_square(sq).has_piece and sq != en_passant_square and _pawn_rank_ok(E.PAWN, sq) and not _is_promotion_rank(sq, player_white))
	free.sort_custom(func(x, y): return _chebyshev(x, home) < _chebyshev(y, home))
	var made = 0
	for sq in free:
		if made == 2:
			break
		var p = make_piece_from_string(Globals.get_fen_string_from_enum(E.PAWN, player_white), sq)
		p.origin = ""
		if _royals(not player_white).any(func(r): return _attacks(p, r.chess_position)):
			p.dead = true
			p.global_position = Vector2(-200, -200)
			continue
		_place(p, get_square(sq))
		made += 1
	_trojan_used = true
	flash_message("Trojan Horse! Two Pawns climb out")

# Stolen Slice relic: your own spin of the wheel, once per fight, any time in your turn.
var _slice_button: CanvasLayer = null

func _can_steal_slice():
	return RunState.in_run and RunState.has_relic("stolen_slice") and not _stolen_used and not game_over_emitted \
		and white_to_move == player_white and double_pending_piece == null and not _bonus_turn_pending

func _update_slice_button():
	var wanted = _can_steal_slice()
	if wanted and _slice_button == null:
		_slice_button = CanvasLayer.new()
		add_child(_slice_button)
		var b = Button.new()
		b.text = "Spin his wheel"
		b.custom_minimum_size = Vector2(150, 40)
		b.position = Vector2(get_viewport().get_visible_rect().size.x - 170, 290)
		b.pressed.connect(steal_slice)
		_slice_button.add_child(b)
	elif not wanted and _slice_button != null:
		_slice_button.queue_free()
		_slice_button = null

func steal_slice():
	if not _can_steal_slice() or top_level.pending_perfts > 0 or _rewinding or not pending_promotion.is_empty() or holding_piece:
		return
	if is_in_check():
		flash_message("Not while you're in check")
		return
	var spin = _my_wheel.steal()
	if spin.is_empty():
		flash_message("The wheel has nothing to work with right now")
		return
	_stolen_used = true
	_stolen_spin = spin
	redo_moves.clear()
	_update_slice_button()
	_refresh_moves()

# The board changed without a move: ask the engine for the legal moves again.
func _refresh_moves():
	for p in get_tree().get_nodes_in_group("pieces"):
		p.legal_moves = []
	top_level.send_to_stockfish("position fen " + generate_fen_string())
	top_level.perft()

# Swap: every friendly square it could trade places with becomes a "move" (the
# drop lands on a friendly piece; move() routes that to _do_swap()). Both
# squares stay occupied, so no line to the king opens or closes -- which is
# also why it's never offered in check (a swap can't resolve one).
func _add_swap_targets(piece):
	if double_pending_piece != null or _bonus_turn_pending or is_in_check():
		return
	if Globals.PIECE_REGISTRY.get(piece.piece_type, {}).get("royal", false) or _is_wall_piece(piece):
		return
	for f in get_tree().get_nodes_in_group("white_pieces" if piece.white else "black_pieces"):
		if f.dead or f == piece or _is_wall_piece(f):
			continue
		if Globals.PIECE_REGISTRY.get(f.piece_type, {}).get("royal", false):
			continue
		if not _pawn_rank_ok(piece.piece_type, f.chess_position) or not _pawn_rank_ok(f.piece_type, piece.chess_position):
			continue
		if f.chess_position not in piece.legal_moves:
			piece.legal_moves.append(f.chess_position)

# A pawn-type piece can't be swapped onto either back rank (stuck/unpromoted).
func _pawn_rank_ok(piece_type, sq):
	if not Globals.is_pawn_type(piece_type):
		return true
	var r = int(sq.substr(1))
	return r != 1 and r != length

func _filter_colorbound(piece):
	if piece.legal_moves.is_empty():
		return
	var start_color = _square_color(piece.chess_position)
	var keep = []
	for m in piece.legal_moves:
		if _square_color(m) == start_color:
			keep.append(m)
	piece.legal_moves = keep

# Square colour by file+rank parity (independent of any piece on it). Same parity
# = same colour; that's all the racist modifier needs.
func _square_color(pos):
	var file_index = possible_letters.find(pos[0])
	var rank = int(pos.substr(1, pos.length() - 1))
	return (file_index + rank) % 2

# Chained: a leash around the square this piece started the battle on
# (piece.origin), Chebyshev distance -- independent of how far its own
# movement shape would otherwise reach.
const CHAINED_LEASH = 3

func _filter_chained(piece):
	if piece.legal_moves.is_empty():
		return
	var origin = piece.origin if piece.origin != "" else piece.chess_position
	var of = possible_letters.find(origin[0])
	var orank = int(origin.substr(1, origin.length() - 1))
	var keep = []
	for m in piece.legal_moves:
		var mf = possible_letters.find(m[0])
		var mrank = int(m.substr(1, m.length() - 1))
		if max(abs(mf - of), abs(mrank - orank)) <= CHAINED_LEASH:
			keep.append(m)
	piece.legal_moves = keep

# True if `piece` landing on `m` would capture something -- a normal capture
# (m is occupied), or an en passant capture (m is EMPTY -- the captured pawn
# sits on a different square -- but it's a pawn-type's diagonal step onto the
# current en_passant_square, mirroring conduct_en_passant_check's own
# "previous_chess_position[0] != chess_position[0] and chess_position ==
# en_passant_square" test). Shared by pacifist/duelist/berserker so none of
# them silently treat an en passant capture as a quiet move.
func _is_capturing_move(piece, m):
	if get_square(m).has_piece:
		return true
	return Globals.is_pawn_type(piece.piece_type) and m == en_passant_square and piece.chess_position[0] != m[0]

# Pacifist: can move, but never capture.
func _filter_pacifist(piece):
	var keep = []
	for m in piece.legal_moves:
		if not _is_capturing_move(piece, m):
			keep.append(m)
	piece.legal_moves = keep

# Duelist: can ONLY move by capturing -- no capture available means no move
# at all this turn.
func _filter_duelist(piece):
	var keep = []
	for m in piece.legal_moves:
		if _is_capturing_move(piece, m):
			keep.append(m)
	piece.legal_moves = keep

# Berserker: if ANY capture is on offer, it must take one -- otherwise moves
# normally.
func _filter_berserker(piece):
	var captures = []
	for m in piece.legal_moves:
		if _is_capturing_move(piece, m):
			captures.append(m)
	if not captures.is_empty():
		piece.legal_moves = captures

# --- Slippery modifier ---
# A slippery piece has no legal_moves of its own (see apply_modifier_filters) --
# clicking it instead offers to spend the WHOLE turn uprighting it. Called by
# piece.gd's own click handling (has_mouse + a fresh click), not the normal
# pickup/drag path, since that path is gated on legal_moves.size() > 0.
func prompt_slippery_correction(piece):
	if _slippery_popup != null or piece.white != white_to_move or pending_promotion.size() > 0:
		return  # a prompt is already up, it's not this piece's turn, or mid-promotion
	if double_pending_piece != null:
		return  # that piece still owes its second move
	if is_in_check():
		flash_message("You're in check -- no time to upright it")
		return
	freeze_pieces()
	freeze_buttons()

	var layer = CanvasLayer.new()
	var panel = PanelContainer.new()
	panel.position = get_viewport().get_visible_rect().size / 2.0 - Vector2(150, 45)
	var vbox = VBoxContainer.new()
	var label = Label.new()
	var piece_name = Globals.give_piece_name_from_piece_type(piece.piece_type).capitalize()
	label.text = "Your %s slipped and fell. Spend your turn to set it upright?" % piece_name
	label.custom_minimum_size = Vector2(300, 0)
	label.autowrap_mode = TextServer.AUTOWRAP_WORD
	vbox.add_child(label)
	var row = HBoxContainer.new()
	var yes_btn = Button.new()
	yes_btn.text = "Yes"
	yes_btn.pressed.connect(_confirm_slippery_correction.bind(piece))
	row.add_child(yes_btn)
	var no_btn = Button.new()
	no_btn.text = "No"
	no_btn.pressed.connect(_cancel_slippery_correction)
	row.add_child(no_btn)
	vbox.add_child(row)
	panel.add_child(vbox)
	layer.add_child(panel)
	add_child(layer)
	_slippery_popup = layer

func _cancel_slippery_correction():
	if _slippery_popup != null:
		_slippery_popup.queue_free()
		_slippery_popup = null
	unfreeze_buttons()
	if white_to_move:
		unfreeze_white_pieces()
	else:
		unfreeze_black_pieces()

# Confirmed: the piece is upright again (modifier cleared for good -- it does
# not re-slip later) and the WHOLE turn is spent doing it, same as any real move.
func _confirm_slippery_correction(piece):
	if _slippery_popup != null:
		_slippery_popup.queue_free()
		_slippery_popup = null
	redo_moves.clear()
	moves.append({"upright": true, "piece": piece, "before": _snapshot()})
	piece.piece_modifiers.erase("slippery")
	piece.queue_redraw()
	unfreeze_buttons()
	_bonus_turn_pending = false
	en_passant_square = ""
	en_passant_pawn_location = ""
	_flip_turn(piece.white)
	_finish_move("upright", piece.chess_position)

# Called (deferred) when the engine's perft for the side to move was 0. Wall
# pieces (stone/iron) are added game-side, so re-check real legal moves before
# declaring the game over, then emit game_over with the popup text.
func check_game_over(in_check):
	if game_over_emitted:
		return
	if _side_to_move_has_move():
		Globals.dprint("[game_over] check_game_over called but side to move still has a move -- not over")
		return  # a stone/iron piece can still move -> not over
	# Head of Snake applies per-colour: whenever the MATED colour (white_to_move,
	# the side with no legal moves) has its flag on, royalty passes to the next
	# piece instead of ending the game.
	var mated_white = white_to_move
	var this_side_has_head_of_snake = head_of_snake_white if mated_white else head_of_snake_black
	if this_side_has_head_of_snake and _crown_next_royal():
		Globals.dprint("[game_over] head of snake: royalty passed to a new piece, game continues")
		return
	if stone_kings and _petrify_mated_royal():
		return
	# Hydra's Blood relic. Not against the Bomber: his engine rules can't have a King.
	if in_check and mated_white == player_white and not blast_on_capture and RunState.in_run and RunState.has_relic("hydras_blood"):
		RunState.relics.erase("hydras_blood")
		if _crown_next_royal():
			flash_message("Hydra's Blood! Another piece takes the crown")
			return
	if in_check and mated_white != player_white and _his_relic("hydras_blood"):
		_spend_his_relic("hydras_blood")
		if _crown_next_royal():
			flash_message("Hydra's Blood! Another of his pieces takes the crown")
			return
	# Stalemate is a draw — except in head-of-snake, where reaching here means a
	# side is truly finished (mated and out of heads, or the player mated).
	var draw = (not in_check) and not this_side_has_head_of_snake
	if draw:
		_end_in_draw()
		return
	var text = _game_over_text(white_to_move)
	Globals.dprint("[game_over] mated_white=%s in_check=%s head_of_snake=%s -> %s" % [mated_white, in_check, this_side_has_head_of_snake, text])
	game_over_emitted = true
	_mate_by_pawn = _last_move_was_player_pawn()
	_award_win_once(not white_to_move)  # the side to move lost
	emit_signal("game_over", text)

# A drawn game, unless Cold Comfort or Checkmate Insurance hands it to one side.
func _end_in_draw(reason = ""):
	Globals.dprint("[game_over] draw (%s) favor_black=%s favor_white=%s" % [reason, draws_favor_black, draws_favor_white])
	game_over_emitted = true
	if draws_favor_black or draws_favor_white:
		_award_win_once(not draws_favor_black)
		emit_signal("game_over", _game_over_text(draws_favor_black) + " (Draw)")
	else:
		emit_signal("game_over", "Draw" if reason == "" else "Draw (%s)" % reason)

# Executioner: the last real move was the player's, made by a pawn that's still
# a pawn (a promotion that mates doesn't count -- it isn't a pawn any more).
func _last_move_was_player_pawn():
	if moves.is_empty():
		return false
	var r = moves.back()
	if not r.has("from_position"):
		return false  # a drop, swap, skipped turn...
	return r["piece"].white == player_white and Globals.is_pawn_type(r["piece"].piece_type) and r.get("promoted_to", null) == null

func _side_to_move_has_move():
	var group = "white_pieces" if white_to_move else "black_pieces"
	for piece in get_tree().get_nodes_in_group(group):
		if not piece.dead and piece.legal_moves.size() > 0:
			return true
	return false

# Game-over text from the loser's colour (player perspective vs the AI, or hot-seat).
func _game_over_text(white_loses):
	if computer_opponent:
		return "You Lose" if white_loses else "You Win"
	return "Black Wins" if white_loses else "White Wins"

# --- Economy ---
# Capture bonus: the captured piece's value scaled by the CAPTURER's material
# multiplier (gold/silver/blood/glass). Only the player's own captures pay out.
# A glass capturer may then shatter (rolled here, applied in move()).
func _award_capture(capturer, captured):
	if capturer == null or captured == null or capturer.white != player_white:
		return
	var eff = Globals.MATERIAL_EFFECTS.get(capturer.piece_material, {})
	var amount = int(round(Globals.piece_value(captured.piece_type) * eff.get("money_mult", 1.0)))
	if _inspired(capturer, captured.chess_position):
		amount *= 2  # Inspire: a friendly inspire piece next to the capture
	if capturer.has_modifier("lone_wolf") and _is_alone(capturer, captured.chess_position):
		amount *= 2
	if capturer.has_modifier("twin") and _twin_alive(capturer):
		amount *= 2
	if capturer.has_modifier("veteran") and capturer.origin != "":
		amount += RunState.veteran_kills.get(capturer.origin, 0)  # +1 per earlier capture this run
		RunState.add_veteran_kill(capturer.origin)
		capturer.queue_redraw()  # its badge shows the kill count
	if RunState.has_relic("bloodstone"):
		amount += 2  # Bloodstone relic: flat bonus per capture
	if RunState.has_relic("gravedigger"):
		_gravedigger_count += 1
		amount += _gravedigger_count  # Gravedigger relic: +1, +2, +3, ... this battle
	if capturer.has_modifier("headhunter") and Globals.piece_value(captured.piece_type) >= Globals.MODIFIERS["headhunter"]["min_value"]:
		amount *= 2
	if capturer.has_modifier("giant_slayer") and Globals.piece_value(captured.piece_type) > Globals.piece_value(capturer.piece_type):
		amount += Globals.MODIFIERS["giant_slayer"]["gold"]
	if capturer.has_modifier("apprentice"):
		RunState.add_apprentice_capture(capturer.origin)
		capturer.queue_redraw()  # its badge shows the count
	if capturer.has_modifier("gambler"):
		if randf() < 0.5:
			amount = 0
			flash_message("Gambler: bust!")
		else:
			amount *= Globals.MODIFIERS["gambler"]["mult"]
			flash_message("Gambler: triple!")
	if capturer.has_modifier("cursed_gold"):
		amount = 0  # Cursed Gold: nothing at all, bonuses included
	amount *= capture_gold_mult
	if amount > 0:
		RunState.add_gold(amount, "capture")
	var break_chance = eff.get("break_chance", 0.0)
	if RunState.has_relic("glassblower"):
		break_chance = 0.0  # Glassblower's Gloves relic: glass never shatters
	if break_chance > 0.0 and randf() < break_chance:
		_glass_breaking = capturer

# Lone Wolf: no other live friendly piece next to the square it captured on.
func _is_alone(piece, sq):
	for p in get_tree().get_nodes_in_group("white_pieces" if piece.white else "black_pieces"):
		if not p.dead and p != piece and _chebyshev(p.chess_position, sq) == 1:
			return false
	return true

func _twin_alive(piece):
	var twin = RunState.twins.get(piece.origin, "")
	if twin == "":
		return false
	for p in get_tree().get_nodes_in_group("white_pieces" if piece.white else "black_pieces"):
		if not p.dead and p != piece and p.origin == twin and p.has_modifier("twin"):
			return true
	return false

# Avenger: these pieces were just captured by the other side -- every surviving
# avenger of theirs that isn't already charged gets charged.
func _charge_avengers(dead_pieces, capturer):
	for d in dead_pieces:
		if d.white == capturer.white:
			continue
		for p in get_tree().get_nodes_in_group("white_pieces" if d.white else "black_pieces"):
			if not p.dead and p != d and p.has_modifier("avenger") and not p.avenge_ready:
				_set_avenge_ready([p], true)

func _set_avenge_ready(pieces, ready):
	for p in pieces:
		p.avenge_ready = ready
		p.queue_redraw()

func _set_piece_type(piece, type):
	piece.piece_type = type
	get_square(piece.chess_position).piece_type = type
	piece.get_node("Sprite2D").play(("white_" if piece.white else "black_") + Globals.give_piece_name_from_piece_type(type))
	piece.queue_redraw()

# Mimic / True Mimic: become `type` on the board (True Mimic: in the run army too).
func _do_mimic(piece, type):
	if piece.has_modifier("true_mimic"):
		RunState.mimic(piece.origin, type)
	piece.piece_modifiers.erase("mimic")
	piece.piece_modifiers.erase("true_mimic")
	# A pawn capturing on the last rank still promotes instead (True Mimic's
	# army slot has already changed).
	if not (Globals.is_pawn_type(piece.piece_type) and _is_promotion_rank(piece.chess_position, piece.white)):
		_set_piece_type(piece, type)
	flash_message("Mimic! It is now a %s" % Globals.give_piece_name_from_piece_type(type).capitalize())

# Heirloom: one of YOUR pieces was just captured by the enemy.
func _pay_heirloom(capturer, captured):
	if captured.white != player_white or capturer.white == player_white:
		return
	if captured.has_modifier("heirloom"):
		RunState.add_gold(Globals.MODIFIERS["heirloom"]["gold"], "heirloom")
	if RunState.in_run and RunState.has_relic("hard_lessons"):
		RunState.add_gold(4, "hard_lessons")

# Nest Egg / Pathfinder: what your surviving pieces pay for a won battle.
func _survivor_gold():
	var total = 0
	for p in get_tree().get_nodes_in_group("white_pieces" if player_white else "black_pieces"):
		if p.dead:
			continue
		if p.has_modifier("nest_egg"):
			total += Globals.MODIFIERS["nest_egg"]["gold"]
		var rank = int(p.chess_position.substr(1))
		if p.has_modifier("pathfinder") and (rank > length / 2.0 if player_white else rank <= length / 2.0):
			total += Globals.MODIFIERS["pathfinder"]["gold"]
	return total

# Inspire: some OTHER live friendly piece with "inspire" stands next to the
# capturer's start square or the square it captured on.
func _inspired(capturer, capture_sq):
	for p in get_tree().get_nodes_in_group("white_pieces" if capturer.white else "black_pieces"):
		if p.dead or p == capturer or not p.has_modifier("inspire"):
			continue
		if _chebyshev(p.chess_position, capturer.chess_position) == 1 or _chebyshev(p.chess_position, capture_sq) == 1:
			return true
	return false

# Blood: when one of YOUR blood pieces is captured it's lost PERMANENTLY from the
# run army (recorded for the next battle's rebuild). It is not royal — losing it
# does not end the battle; it just dies normally and never comes back this run.
func _on_blood_death(captured):
	if captured == null or captured.white != player_white:
		return
	if Globals.MATERIAL_EFFECTS.get(captured.piece_material, {}).get("lose_on_loss", false):
		RunState.lose_piece(captured.origin)

# Debug / convenience: end the current battle as a player win (Auto-Win button).
func force_win_player():
	if game_over_emitted:
		return
	game_over_emitted = true
	_award_win_once(player_white)
	emit_signal("game_over", _game_over_text(not player_white))

# Over within 20 of your own moves.
func is_fast_win():
	return moves.filter(func(m): return m["piece"].white == player_white).size() <= 20

# Win reward: the primary, mode-agnostic income — paid once when YOU win.
func _award_win_once(winner_white):
	if win_awarded:
		return
	win_awarded = true
	player_won = (winner_white == player_white)
	if player_won and RunState.in_run and RunState.has_relic("press_gang"):
		var taken = captured_pieces.filter(func(p): return p.white != player_white and p.trick_left == 0 and not Globals.is_royal(p.piece_type) and p.piece_type != Globals.Piece_Type_ENUMs.WALL)
		RunState.pressed = taken.back().piece_type if not taken.is_empty() else null
	if player_won and RunState.on_match_point():
		var amount = RunState.win_gold(RunState.current_enemy()) if RunState.in_run else 75 + 15 * RunState.floor
		if RunState.has_relic("merchants_scale"):
			amount = int(round(amount * 1.5))  # Merchant's Scale relic
		if RunState.has_relic("executioner") and _mate_by_pawn:
			amount *= 3  # Executioner relic: the mating move was a pawn's
		if RunState.has_relic("crown_jewels"):
			amount += 25 * _royals(player_white).size()  # Crown Jewels relic
		if RunState.in_run:
			amount += RunState.road_perks.get("win_bonus", 0)
			if RunState.has_relic("summit_flag") and _royals(player_white).any(func(r): return (int(r.chess_position.substr(1)) > length / 2.0) == player_white):
				amount += 60
			if RunState.has_relic("running_shoes") and is_fast_win():
				amount += 50
		RunState.add_gold(amount + _survivor_gold(), "win")

# Unroyal: a side with no pieces left has lost (you win by capturing everything).
func _check_unroyal_win():
	if game_over_emitted:
		return false
	for white in [true, false]:
		var grp = "white_pieces" if white else "black_pieces"
		var alive = false
		var alive_count = 0
		var queens = 0
		for p in get_tree().get_nodes_in_group(grp):
			if not p.dead and not ((p.trick_left > 0 or p.origin == "") and p.piece_type == Globals.Piece_Type_ENUMs.WALL):
				alive = true
				alive_count += 1
				# Princess: what Cracked Mirror makes of a Queen. A Queen turned to stone still counts.
				if (p.stone_of if p.stone_left > 0 else p.piece_type) in [Globals.Piece_Type_ENUMs.QUEEN, Globals.Piece_Type_ENUMs.PRINCESS]:
					queens += 1
		if alive and white != player_white and alive_count <= enemy_flees_at:
			_rout(grp, "The last goblins run for it!")
			return true
		if alive and white != player_white and enemy_needs_queens and queens == 0:
			_rout(grp, "No Queens left. She gives up!")
			return true
		if not alive:
			Globals.dprint("[unroyal] %s has zero pieces left -> game over" % ("white" if white else "black"))
			game_over_emitted = true
			_award_win_once(not white)  # this side has no pieces -> the other won
			emit_signal("game_over", _game_over_text(white))
			return true
	return false

# The last few enemies lose their nerve: you've won, and they run off the board
# before the result shows.
func _rout(grp, message):
	game_over_emitted = true
	_award_win_once(player_white)
	flash_message(message)
	freeze_pieces()
	var run = create_tween().set_parallel()
	for p in get_tree().get_nodes_in_group(grp):
		if not p.dead:
			p.z_index = 10
			run.tween_property(p, "global_position:y", p.global_position.y - 900, 1.2).set_ease(Tween.EASE_IN).set_trans(Tween.TRANS_QUAD).set_delay(randf() * 0.4)
	run.chain().tween_callback(func(): emit_signal("game_over", _game_over_text(not player_white)))

# Atomic (blast_on_capture): a side's royal can be destroyed directly by
# a nearby explosion with no "check" ever involved -- check_game_over()'s
# perft/in_check-based win-vs-draw split has no way to tell that apart from a
# genuine stalemate (confirmed: blowing up the enemy king gave a Draw).
# Same category as Unroyal/KOTH/King Race -- needs its own direct check.
func _check_atomic_win():
	if game_over_emitted:
		return false
	for white in [true, false]:
		if _royals(white).is_empty():
			Globals.dprint("[atomic] %s has no king left -> game over" % ("white" if white else "black"))
			game_over_emitted = true
			_award_win_once(not white)  # this side's king was blown up -> the other won
			emit_signal("game_over", _game_over_text(white) + " (Explosion)")
			return true
	return false

# King of the Hill: a royal piece sitting on d4/e4/d5/e5 wins immediately. This is
# an engine "flag reached" rule, not checkmate, so it does NOT reduce legal
# moves to zero -- the normal perft-based check_game_over() never fires for
# it, hence this separate, direct, client-side check every turn.
const _KOTH_HILL = ["d4", "e4", "d5", "e5"]
func _check_koth_win():
	if game_over_emitted:
		return false
	for white in [true, false]:
		var grp = "white_pieces" if white else "black_pieces"
		for p in get_tree().get_nodes_in_group(grp):
			if not p.dead and Globals.is_royal(p.piece_type) and p.chess_position in _KOTH_HILL:
				Globals.dprint("[koth] %s king reached the hill (%s) -> game over" % ["white" if white else "black", p.chess_position])
				game_over_emitted = true
				_award_win_once(white)
				emit_signal("game_over", _game_over_text(not white) + " (King of the Hill)")
				return true
	return false

# King Race: same "flag reached, doesn't zero out legal moves" problem as
# King of the Hill -- a KING reaching the far rank (board.length) wins
# immediately, checked directly instead of relying on perft-based detection.
func _check_king_race_win():
	if game_over_emitted:
		return false
	for white in [true, false]:
		var grp = "white_pieces" if white else "black_pieces"
		for p in get_tree().get_nodes_in_group(grp):
			if not p.dead and p.piece_type == Globals.Piece_Type_ENUMs.KING and int(p.chess_position.substr(1)) == length:
				Globals.dprint("[king_race] %s king reached rank %d (%s) -> game over" % ["white" if white else "black", length, p.chess_position])
				game_over_emitted = true
				_award_win_once(white)
				emit_signal("game_over", _game_over_text(not white) + " (King Race)")
				return true
	return false

# Brittle curse tick: called once at the start of each of the player's own
# turns (from _finish_move, before the position is sent to the engine, so a
# shatter is reflected in the next legal-move query). See the brittle_curse
# var comment for the 3-turn cycle shape.
func _brittle_tick_curse():
	if _brittle_target != null and _brittle_target.dead:
		_brittle_target = null  # died some other way (e.g. a normal capture)
	match _brittle_tick:
		0:
			_brittle_pick_pending = true  # on_perft_done() marks it: only a piece that can move
		1:
			if _brittle_target != null:
				_brittle_target.brittle_stage = 2
				_brittle_target.queue_redraw()
		2:
			if _brittle_target != null:
				_shatter_brittle_target()
	_brittle_tick = (_brittle_tick + 1) % 3

func _pick_brittle_target():
	var grp = "white_pieces" if player_white else "black_pieces"
	var candidates = []
	for p in get_tree().get_nodes_in_group(grp):
		if p.dead:
			continue
		if Globals.is_royal(p.piece_type) or p.legal_moves.is_empty():
			continue  # never the king, and never a piece you couldn't save
		candidates.append(p)
	if candidates.is_empty():
		return null
	return candidates[randi() % candidates.size()]

func _shatter_brittle_target():
	var p = _brittle_target
	_brittle_target = null
	if p == null or p.dead:
		return
	get_square(p.chess_position).has_piece = false
	if p.white == player_white:
		RunState.lose_piece(p.origin)  # permanently gone for the rest of the run, same as a blood death
	p.delete_self()
	flash_message("Your %s shattered!" % Globals.give_piece_name_from_piece_type(p.piece_type).capitalize())

# Head of Snake: the mated royal disappears and royalty passes to the next
# non-pawn piece, scanning the mated side's back rank forward. False if there is none.
func _crown_next_royal():
	var white = white_to_move  # the checkmated side (to move, no legal moves)
	var next = _next_crownable(white)
	var old_royal = _find_royal(white)
	if next == null:
		if old_royal != null:
			get_square(old_royal.chess_position).has_piece = false
			old_royal.delete_self()
		return false
	var crown = {"old": old_royal, "next": next, "type": Globals.Piece_Type_ENUMs.KING}
	_change_royal(crown)
	return true

# Rat King: a mated king turns to stone and its side plays on with the rest.
# If the next king is stuck too, the mate check that follows takes that one as well.
func _petrify_mated_royal():
	var white = white_to_move
	var royals = _royals(white)
	if royals.size() < 2:
		return false  # the last one: a real checkmate
	for r in royals:
		if _is_attacked(r):
			flash_message("One of the kings turns to stone!")
			_change_royal({"old": null, "next": r, "type": Globals.Piece_Type_ENUMs.WALL})
			return true
	return false  # nobody attacked: a stalemate

# Apply a crowning / petrified king after a mate, and let the mated side move again.
func _change_royal(crown):
	_apply_crown(crown)
	for p in get_tree().get_nodes_in_group("pieces"):
		p.legal_moves = []
	# Re-sync and hand the turn back to the enemy so its new head actually plays.
	top_level.send_to_stockfish("position fen " + generate_fen_string())
	_ask_enemy()
	top_level.send_to_stockfish("eval")
	top_level.perft()

func _apply_crown(crown):
	var next = crown["next"]
	if crown["old"] != null:
		get_square(crown["old"].chess_position).has_piece = false
		crown["old"].delete_self()
	_set_piece_type(next, crown["type"])
	if next.white:  # the new king never castles
		white_king_moved = true
	else:
		black_king_moved = true

func _find_royal(white):
	var grp = "white_pieces" if white else "black_pieces"
	for p in get_tree().get_nodes_in_group(grp):
		if not p.dead and Globals.is_royal(p.piece_type):
			return p
	return null

func _next_crownable(white):
	var ranks = range(1, length + 1) if white else range(length, 0, -1)
	for r in ranks:
		for f in range(width):
			var p = get_piece(str(possible_letters[f]) + str(r))
			if p != null and not p.dead and p.white == white \
					and not Globals.is_royal(p.piece_type) and not Globals.is_pawn_type(p.piece_type) and not _is_wall_piece(p) and p.trick_left == 0:
				return p
	return null

# Atomic blast: destroys every non-pawn piece (either colour) on the 8 squares
# around center_sq. Pawns are immune to the blast (same as real Atomic chess),
# though they still die normally if directly captured. So are iron/stone pieces
# and walls, which the engine sees as "*" squares. Returns the destroyed pieces.
func _explode_adjacent(center_sq):
	var cf = possible_letters.find(center_sq[0])
	var cr = int(center_sq.substr(1))
	var cleared = []
	for df in [-1, 0, 1]:
		for dr in [-1, 0, 1]:
			if df == 0 and dr == 0:
				continue
			var nf = cf + df
			var nr = cr + dr
			if nf < 0 or nf >= width or nr < 1 or nr > length:
				continue
			var sq = possible_letters[nf] + str(nr)
			var p = get_piece(sq)
			if p != null and not p.dead and not Globals.is_pawn_type(p.piece_type) and not _is_wall_piece(p):
				get_square(sq).has_piece = false
				p.delete_self()
				cleared.append(p)
	return cleared

# Zombie respawn: `captured` comes back one rung down Globals'
# demotion ladder (Globals.zombie_target) at its original battle-start
# square (captured.origin), or if that's unavailable, the nearest empty
# square that neither attacks nor is attacked by the enemy. Keeps the same
# `origin` as before (still the same run-army slot, just a weaker piece
# occupying it now) and keeps the "zombie" modifier tag -- the ladder
# target is never pawn-type except at the very bottom (Short Pawn), so the
# charge naturally re-arms rung by rung until it bottoms out there.
func _zombie_respawn(captured):
	var is_white = captured.white
	var home = captured.origin if captured.origin != "" else captured.chess_position
	var target_type = Globals.zombie_target(captured.piece_type)
	var target_sq = home if _zombie_square_ok(home, is_white, target_type) else _zombie_nearest_safe_square(home, is_white, target_type)
	if target_sq == "":
		Globals.dprint("[zombie] no safe square found for %s's respawn near %s -- staying dead" % ["white" if is_white else "black", home])
		return
	var prefix = "white_" if is_white else "black_"
	var new_piece = piece_scene.instantiate()
	new_piece.white = is_white
	new_piece.add_to_group("white_pieces" if is_white else "black_pieces")
	new_piece.piece_type = target_type
	new_piece.get_node("Sprite2D").play(prefix + Globals.give_piece_name_from_piece_type(target_type))
	new_piece.chess_position = target_sq
	new_piece.origin = captured.origin
	new_piece.apply_modifiers(["zombie"])
	var sq = get_square(target_sq)
	new_piece.global_position = sq.global_position + sq.get_node("CollisionShape2D").shape.extents
	add_child(new_piece)
	new_piece.get_node("CollisionShape2D").disabled = computer_opponent and is_white != player_white
	sq.has_piece = true
	sq.piece_type = target_type
	sq.white = is_white
	Globals.dprint("[zombie] %s demotes to %s at %s (home was %s)" % [Globals.give_piece_name_from_piece_type(captured.piece_type), Globals.give_piece_name_from_piece_type(target_type), target_sq, home])

# Nearest-first search (Chebyshev distance, ties broken by file then rank)
# for a square that passes _zombie_square_ok, starting from `center`.
func _zombie_nearest_safe_square(center, is_white, piece_type):
	var cf = possible_letters.find(center[0])
	var cr = int(center.substr(1, center.length() - 1))
	var candidates = []
	for f in width:
		for r in range(1, length + 1):
			if f == cf and r == cr:
				continue
			candidates.append({"sq": possible_letters[f] + str(r), "d": max(abs(f - cf), abs(r - cr))})
	candidates.sort_custom(func(a, b): return a["d"] < b["d"])
	for c in candidates:
		if _zombie_square_ok(c["sq"], is_white, piece_type):
			return c["sq"]
	return ""

# Empty, and a `piece_type` of `is_white` placed there would neither attack
# nor be attacked by the enemy. Reuses _attacks()'s real movement logic (via
# a lightweight stand-in Dictionary instead of a real piece node) so this
# works correctly for whatever the demotion ladder actually produces -- a
# Rook's reach is nothing like a Pawn's.
func _zombie_square_ok(sq, is_white, piece_type):
	var s = get_square(sq)
	if s == null or s.has_piece:
		return false
	var enemy_group = "black_pieces" if is_white else "white_pieces"
	var fake = {"chess_position": sq, "piece_type": piece_type, "white": is_white, "piece_material": ""}
	for p in get_tree().get_nodes_in_group(enemy_group):
		if p.dead:
			continue
		if _attacks(p, sq) or _attacks(fake, p.chess_position):
			return false
	return true


func conduct_castling_checks(piece_to_move, previous_chess_position, chess_position):
	if piece_to_move.piece_type == Globals.Piece_Type_ENUMs.ROOK:
		if piece_to_move.white:
			if previous_chess_position[0] == white_rook_queenside_start_file:
				white_rook_queenside_moved = true
			elif previous_chess_position[0] == white_rook_kingside_start_file:
				white_rook_kingside_moved = true
		else:
			if previous_chess_position[0] == black_rook_queenside_start_file:
				black_rook_queenside_moved = true
			elif previous_chess_position[0] == black_rook_kingside_start_file:
				black_rook_kingside_moved = true

	if piece_to_move.piece_type == Globals.Piece_Type_ENUMs.KING:
		# Chess960: the engine reports castling as the king landing on its own
		# rook's square. move() detects that and leaves the rook's square here
		# via _castle_rook_hint_square (and remaps chess_position to the king's
		# real landing square, g/c, before calling this). Handle it generically
		# instead of the file-letter heuristic below, which assumes a standard
		# e1/a1/h1 start.
		if chess960 and _castle_rook_hint_square != "":
			var rook_sq = _castle_rook_hint_square
			_castle_rook_hint_square = ""
			var kingside = possible_letters.find(rook_sq[0]) > possible_letters.find(previous_chess_position[0])
			var rank = previous_chess_position.substr(1, previous_chess_position.length() - 1)
			var rook_dest = ("f" if kingside else "d") + rank
			Globals.dprint("[chess960] castle: king %s->%s, rook %s->%s, kingside=%s" % [previous_chess_position, chess_position, rook_sq, rook_dest, kingside])
			if piece_to_move.white:
				white_king_moved = true
				white_castled = true
			else:
				black_king_moved = true
				black_castled = true
			castle_rook(rook_sq, rook_dest)
			return

		if piece_to_move.white:
			white_king_moved = true

			if previous_chess_position[0] == "e" and previous_chess_position.substr(1) == chess_position.substr(1):
				if chess_position[0] == "g" and !white_rook_kingside_moved:
					white_castled = true
					castle_rook("h1", "f1")


				if chess_position[0] == "c" and !white_rook_queenside_moved:
					white_castled = true
					castle_rook("a1", "d1")

		else:
			black_king_moved = true

			if previous_chess_position[0] == "e" and previous_chess_position.substr(1) == chess_position.substr(1):
				# Black's back rank is board.length, not always 8 (e.g. a
				# long/short-board mode) -- white's is always rank 1.
				if chess_position[0] == "g" and !black_rook_kingside_moved:
					black_castled = true
					castle_rook("h" + str(length), "f" + str(length))

				if chess_position[0] == "c" and !black_rook_queenside_moved:
					black_castled = true
					castle_rook("a" + str(length), "d" + str(length))


	if piece_to_move.piece_type == Globals.Piece_Type_ENUMs.ROOK:
		if piece_to_move.white:
			if chess_position[0] == white_rook_queenside_start_file:
				white_rook_queenside_moved = true
			elif chess_position[0] == white_rook_kingside_start_file:
				white_rook_kingside_moved = true
		else:
			if chess_position[0] == black_rook_queenside_start_file:
				black_rook_queenside_moved = true
			elif chess_position[0] == black_rook_kingside_start_file:
				black_rook_kingside_moved = true
				
func conduct_en_passant_check(piece_to_move, previous_chess_position, chess_position):
	if piece_to_move.piece_type == Globals.Piece_Type_ENUMs.PAWN:
		var pawn_pos_1 = int(previous_chess_position.substr(1, previous_chess_position.length() - 1))
		var pawn_pos_2 = int(chess_position.substr(1, chess_position.length() - 1))
		
		if previous_chess_position[0] != chess_position[0] and chess_position == en_passant_square:
			var captured_pawn = get_en_passant_piece()
			var captured_square = get_square(get_en_passant_piece().chess_position)
			
			if captured_pawn != null:
				captured_pawn.delete_self()
				
			captured_square.has_piece = false
			captured_piece = true
			
		if abs(pawn_pos_2 - pawn_pos_1) == 2:
			en_passant_square = previous_chess_position[0]
			if piece_to_move.white:
				en_passant_square += str(pawn_pos_2 - 1)
			else:
				en_passant_square += str(pawn_pos_2 + 1)
				
			en_passant_pawn_location = chess_position
			#print(en_passant_square)
		else:
			en_passant_square = ""
			en_passant_pawn_location = ""
	else:
		en_passant_square = ""
		en_passant_pawn_location = ""
		
func is_computer_turn():
	return (white_to_move == !player_white)

# Called by on_perft_done() when the side to move is in check.
# by_white = the side that just moved (i.e. who delivered the check).
func register_check(by_white):
	if not three_check:
		return
	if by_white:
		white_checks += 1
	else:
		black_checks += 1
	Globals.dprint("[three_check] %s delivered a check -> white=%d black=%d" % ["white" if by_white else "black", white_checks, black_checks])
	if white_checks >= 3:
		Globals.dprint("[three_check] white wins on 3 checks")
		game_over_emitted = true
		_award_win_once(true)
		three_check_won.emit(true)
	elif black_checks >= 3:
		Globals.dprint("[three_check] black wins on 3 checks")
		game_over_emitted = true
		_award_win_once(false)
		three_check_won.emit(false)
		
# The Duelist: a move by the side to move that gives its winning third check, as
# [from, to], or [] if there is none. The engine only counts checks against a
# literal KING, so on its own it never goes for the last one against a Prince.
func third_check_move():
	if not three_check or (white_checks if white_to_move else black_checks) != 2:
		return []
	for p in get_tree().get_nodes_in_group("white_pieces" if white_to_move else "black_pieces"):
		if p.dead:
			continue
		var from = p.chess_position
		for to in p.legal_moves:
			# Try it on the board, look for check, and put everything back.
			var to_square = get_square(to)
			var was_occupied = to_square.has_piece
			get_square(from).has_piece = false
			to_square.has_piece = true
			p.chess_position = to
			var checks = _royal_attacked(not white_to_move)
			p.chess_position = from
			to_square.has_piece = was_occupied
			get_square(from).has_piece = true
			if checks:
				return [from, to]
	return []

func move(previous_chess_position, chess_position):
	redo_moves.clear()

	var before = _snapshot()  # what undo goes back to
	var piece_to_move
	if held_piece != null:
		piece_to_move = held_piece
	else:
		piece_to_move = get_piece(previous_chess_position)

	# Swap: dropped onto a friendly piece -> the two trade places instead.
	var swap_with = get_piece(chess_position)
	if swap_with != null and swap_with != piece_to_move and swap_with.white == piece_to_move.white and piece_to_move.has_modifier("swap") \
			and not Globals.is_royal(swap_with.piece_type):
		_do_swap(piece_to_move, swap_with, previous_chess_position, chess_position, before)
		return
	if swap_with != null and swap_with != piece_to_move and swap_with.white == piece_to_move.white:
		var trade = _king_trade(piece_to_move, swap_with)
		if trade != "":
			_do_swap(piece_to_move, swap_with, previous_chess_position, chess_position, before, trade)
			return
	# Rusted: the move may simply fail, spending the whole turn.
	if _rust_fails(piece_to_move):
		_rust_fail(piece_to_move, previous_chess_position, before)
		return

	# Chess960: the engine reports castling as the king landing on its own rook
	# (UCI_Chess960 notation), not g1/c1. Detect that here, before the generic
	# capture logic below runs (which would otherwise delete the rook as a
	# "captured" piece), and remap the destination to the king's real landing
	# square. conduct_castling_checks() reads _castle_rook_hint_square and
	# relocates the rook separately via castle_rook().
	_castle_rook_hint_square = ""
	if chess960 and piece_to_move.piece_type == Globals.Piece_Type_ENUMs.KING:
		var maybe_rook = get_piece(chess_position)
		if maybe_rook != null and maybe_rook.piece_type == Globals.Piece_Type_ENUMs.ROOK and maybe_rook.white == piece_to_move.white:
			_castle_rook_hint_square = chess_position
			var kingside = possible_letters.find(chess_position[0]) > possible_letters.find(previous_chess_position[0])
			var rank = previous_chess_position.substr(1, previous_chess_position.length() - 1)
			Globals.dprint("[chess960] move() detected castle gesture: king %s landed on own rook at %s, remapping destination to %s" % [previous_chess_position, chess_position, ("g" if kingside else "c") + rank])
			chess_position = ("g" if kingside else "c") + rank

	var recalled = _is_recall_move(piece_to_move, chess_position)
	_stolen_spin = null
	var grudged = _is_grudge(piece_to_move, chess_position)
	if grudged:
		piece_to_move.grudge_used = true
		flash_message("Grudge! Your %s never forgets" % _type_name(piece_to_move.piece_type))
	if _is_getaway(piece_to_move, previous_chess_position, chess_position):
		_getaway_used = true
		flash_message("Getaway Horse!")
	var previous_chess_square = get_square(previous_chess_position)
	var second_square = get_square(chess_position)
	var captured_before = captured_pieces.size()
	var mimic_type = null

	if _castle_rook_hint_square != "":
		# The player (or a redo cascade) may have snapped the king's sprite to the
		# square they dropped it on (the rook's square) — correct it to the real
		# landing square now that chess_position has been remapped above.
		piece_to_move.global_position = second_square.global_position + second_square.get_node("CollisionShape2D").shape.extents

	# Chess960: the king may land on the square its own rook is castling from.
	var castling_rook = _castle_rook_hint_square
	if second_square.has_piece and castling_rook == "":
		var captured = get_piece(chess_position)
		if captured != null:
			var reborn = captured.has_modifier("phoenix")
			_award_capture(piece_to_move, captured)
			_pay_heirloom(piece_to_move, captured)
			if (piece_to_move.has_modifier("mimic") or piece_to_move.has_modifier("true_mimic")) and not Globals.is_royal(captured.piece_type):
				mimic_type = captured.piece_type
			if not reborn:
				_on_blood_death(captured)  # a phoenix isn't dead yet -- see _phoenix_respawn()
			captured.delete_self()
			# Phoenix: back on its starting square as the same piece, once.
			if reborn:
				_phoenix_respawn(captured)
			# Zombie: captured while NOT currently a pawn (so a piece
			# that promoted back into something else since its last
			# resurrection still counts) respawns as a plain pawn. Checking
			# is_pawn_type() here instead of consuming the modifier tag is
			# what makes the charge re-arm on promotion and get spent for
			# good on a pawn death -- see the comment on the modifier itself.
			elif captured.has_modifier("zombie") and not Globals.is_pawn_type(captured.piece_type):
				_zombie_respawn(captured)
			# Martyr: the piece just captured takes its capturer down with it.
			# Independent of zombie above (one's about the VICTIM respawning,
			# this is about the CAPTURER dying) -- both can fire on the same
			# capture if a piece somehow carries both tags.
			var gunpowder = captured.white == player_white and piece_to_move.white != player_white and not _gunpowder_used \
				and RunState.in_run and RunState.has_relic("gunpowder")
			if gunpowder:
				_gunpowder_used = true
			elif captured.white != player_white and piece_to_move.white == player_white and _his_relic("gunpowder"):
				gunpowder = true
				_spend_his_relic("gunpowder")
				flash_message("Gunpowder! It takes your piece with it")
			# A king survives it: nothing would end the game without him.
			if (captured.has_modifier("martyr") or gunpowder) and not Globals.is_royal(piece_to_move.piece_type):
				_martyr_killing = piece_to_move
			# Petrify-on-capture: either the whole-game Petrified mode rule
			# (everything but royals and pawns), or an individual piece flagged
			# with the "petrify" modifier (any piece type, any mode -- the
			# same per-piece-tag pattern as racist/time1/double).
			var mode_petrifies = petrified_mode and (not petrify_player_only or piece_to_move.white == player_white) and not Globals.is_royal(piece_to_move.piece_type) and not Globals.is_pawn_type(piece_to_move.piece_type)
			var piece_petrifies = piece_to_move.has_modifier("petrify")
			var shield = piece_to_move.white != player_white and not _gorgon_used and not blast_on_capture \
				and not Globals.is_royal(piece_to_move.piece_type) and not Globals.is_pawn_type(piece_to_move.piece_type) \
				and RunState.in_run and RunState.has_relic("gorgon_shield")
			var his_shield = piece_to_move.white == player_white and _his_relic("gorgon_shield") and _martyr_killing != piece_to_move \
				and not Globals.is_royal(piece_to_move.piece_type) and not Globals.is_pawn_type(piece_to_move.piece_type)
			if his_shield:
				_spend_his_relic("gorgon_shield")
				flash_message("Gorgon Shield! Your piece turns to stone for %d turns" % Globals.STONE_LASTS)
				shield = true
			elif shield:
				_gorgon_used = true
			if shield:
				piece_to_move.stone_left = 2 * Globals.STONE_LASTS + 1
				piece_to_move.stone_of = piece_to_move.piece_type
			if mode_petrifies or piece_petrifies or shield:
				Globals.dprint("[petrified] capture by %s at %s petrifies it (mode_rule=%s, piece_flag=%s)" % [Globals.give_piece_name_from_piece_type(piece_to_move.piece_type), chess_position, mode_petrifies, piece_petrifies])
				_petrifying = piece_to_move
			if piece_to_move.has_modifier("atomic") or blast_on_capture:
				_exploding = piece_to_move
		captured_piece = true
	second_square.has_piece = true
	second_square.piece_type = piece_to_move.piece_type
	second_square.white = piece_to_move.white
	
	
	
	
	conduct_castling_checks(piece_to_move, previous_chess_position, chess_position)
	
	conduct_en_passant_check(piece_to_move, previous_chess_position, chess_position)
	if recalled or grudged:
		piece_to_move.recall_used = piece_to_move.recall_used or recalled
		en_passant_square = ""  # a pawn jumping home isn't a double step
		en_passant_pawn_location = ""

	var freeze = 0
	for d in captured_pieces.slice(captured_before):
		if d.white == piece_to_move.white:
			continue
		if d.white:
			_killer_of_white = piece_to_move
		else:
			_killer_of_black = piece_to_move
		if d.has_modifier("last_words") and not Globals.is_royal(piece_to_move.piece_type):
			freeze = Globals.MODIFIERS["last_words"]["freeze"]
	# Before martyr/glass/atomic below add their own deaths.
	_charge_avengers(captured_pieces.slice(captured_before), piece_to_move)

	# Necromancer: whatever Black just captured (normal or en passant) goes to
	# Black's hand. Read off captured_pieces before martyr/glass/atomic below
	# add their own deaths, and skip a zombie that's about to respawn for White
	# instead (it can't be in both places).
	var hand_added = []
	if necromancer and not piece_to_move.white:
		for i in range(captured_before, captured_pieces.size()):
			var c = captured_pieces[i]
			if c.has_modifier("phoenix") or (c.has_modifier("zombie") and not Globals.is_pawn_type(c.piece_type)):
				continue
			hand_added.append(_hand_type_for(c.piece_type))
		black_hand.append_array(hand_added)
		if hand_added.size() > 0:
			Globals.dprint("[necromancer] captured into hand: %s" % [hand_added.map(func(t): return Globals.give_piece_name_from_piece_type(t))])
			_update_hand_label()

	piece_to_move.chess_position = chess_position
	piece_to_move.moved = true

	# Brittle curse: moving the targeted piece lifts the threat immediately
	# (the cycle still runs its full 3 turns before a new piece is picked).
	if piece_to_move == _brittle_target:
		piece_to_move.brittle_stage = 0
		piece_to_move.queue_redraw()
		_brittle_target = null

	if computer_opponent and (white_to_move == !player_white):
		_slide = get_tree().create_tween()
		_slide.tween_property(piece_to_move, "global_position", second_square.global_position + second_square.get_node("CollisionShape2D").shape.extents, .1)
		
	# "double" pieces move twice in a row: on the first move keep the turn (and
	# remember the piece); on the second, flip normally. Vampiric piggybacks on
	# the exact same double_pending_piece machinery -- a capture earns the same
	# one bonus move "double" gives unconditionally, capped at the same ceiling
	# (never a chain, even if the bonus move also captures).
	# is_player_piece guards both: the AI side never gets a kept-turn bonus,
	# since nothing here asks the engine for a SECOND bestmove on the same
	# side -- granting one to a computer-controlled piece would just deadlock
	# waiting for a human click that never comes.
	# Chezzard is the exception: on_perft_done() asks the engine for his second move.
	var is_player_piece = not computer_opponent or piece_to_move.white or spins_wheel
	var double_first = is_player_piece and piece_to_move.has_modifier("double") and double_pending_piece == null
	var again = piece_to_move.has_modifier("vampiric")
	if captured_piece and double_pending_piece == null and not double_first:
		var stampede = RunState.in_run and RunState.has_relic("stampede") if piece_to_move.white == player_white else _his_relic("stampede")
		if stampede and piece_to_move._is_jumper():
			again = true
		if not again and piece_to_move.has_modifier("berserker") and not piece_to_move.frenzy_used:
			again = true
			piece_to_move.frenzy_used = is_player_piece
	var vampiric_bonus = is_player_piece and again and captured_piece and double_pending_piece == null
	piece_to_move.just_captured = captured_piece or (piece_to_move.just_captured and double_pending_piece == piece_to_move)
	var avenge_bonus = is_player_piece and piece_to_move.has_modifier("avenger") and piece_to_move.avenge_ready \
		and double_pending_piece == null and not _bonus_turn_pending and not double_first and not vampiric_bonus
	if avenge_bonus:
		_set_avenge_ready([piece_to_move], false)
	# Opening Book: the battle's very first move keeps the turn for one more
	# move by ANY piece (unlike double, which pins the second move to the same
	# piece).
	var bonus_first = is_player_piece and opening_book_moves > 0 and moves.size() == 0 and not double_first and not vampiric_bonus and not avenge_bonus
	# Last Stand works the same way, on every 3rd turn once you're down to a few pieces.
	if double_pending_piece == null and not _bonus_turn_pending and (_last_stand() if piece_to_move.white == player_white else _his_last_stand()):
		bonus_first = bonus_first or not (double_first or vampiric_bonus or avenge_bonus)
	if double_first or vampiric_bonus or avenge_bonus or bonus_first:
		# It's still our move -- no en passant for anyone. The engine can crash if
		# it's offered one against the side to move's own pawn.
		en_passant_square = ""
		en_passant_pawn_location = ""
	if double_first or vampiric_bonus or avenge_bonus:
		double_pending_piece = piece_to_move
	elif bonus_first:
		opening_book_moves = maxi(0, opening_book_moves - 1)
		_bonus_turn_pending = true
	else:
		double_pending_piece = null
		_bonus_turn_pending = false
		_flip_turn(piece_to_move.white)

	var record = {
		"piece": piece_to_move,
		"from_position": previous_chess_position,
		"to_position": chess_position,
		"captured": captured_piece,
		"promoted_to": null,  # set by complete_promotion() if this move is a promotion
		"before": before,
	}
	moves.append(record)

	# Timed pieces (time1/time2) lock themselves for N of the mover's own turns.
	for mod in piece_to_move.piece_modifiers:
		var cd = Globals.MODIFIERS.get(mod, {}).get("cooldown", 0)
		if cd > 0:
			piece_to_move.cooldown_until = moves.size() + 2 * cd
	if freeze > 0:
		piece_to_move.cooldown_until = maxi(piece_to_move.cooldown_until, moves.size() + 2 * freeze)
		piece_to_move.queue_redraw()
		flash_message("Last Words! It's frozen for %d turns" % freeze)

	captured_piece = false
	set_previous_square(previous_chess_position)
	if castling_rook != "":
		# King and rook can swap onto each other's squares, so settle all four.
		var rank = castling_rook.substr(1)
		for sq in [previous_chess_position, castling_rook, chess_position, ("f" if chess_position[0] == "g" else "d") + rank]:
			var on_it = get_piece(sq)
			get_square(sq).has_piece = on_it != null
			get_square(sq).piece_type = on_it.piece_type if on_it != null else Globals.Piece_Type_ENUMs.NONE
			if on_it != null:
				get_square(sq).white = on_it.white
	
	for move in piece_to_move.legal_moves:
		get_square(move).get_node("CollisionShape2D").disabled = true
		get_square(move).get_node("premove").visible = false
		
	if record["captured"]:
		_trample(piece_to_move)

	# Martyr: the piece just captured was tagged "martyr" -- its capturer dies
	# too, resolved here first so glass/petrify/atomic below never act on a
	# piece that's already gone.
	var broke = false
	if _martyr_killing == piece_to_move:
		_martyr_killing = null
		get_square(chess_position).has_piece = false
		piece_to_move.delete_self()
		broke = true

	# Glass: a piece that just captured may shatter (break_chance, default 25%).
	if not broke and _glass_breaking == piece_to_move:
		_glass_breaking = null
		get_square(chess_position).has_piece = false
		piece_to_move.delete_self()
		broke = true

	if not broke and mimic_type != null:
		_do_mimic(piece_to_move, mimic_type)

	# Petrified: a piece that just captured (queen/rook/bishop/knight) turns
	# into an immobile, uncapturable wall on the square it landed on -- the
	# same WALL piece type already used for placed obstacles (now also
	# recognized by _is_wall_piece()/add_wall_piece_moves() so it's a genuine
	# dead square, not just a piece with no moves of its own).
	if not broke and _petrifying == piece_to_move:
		_petrifying = null
		Globals.dprint("[petrified] converting piece at %s to WALL" % chess_position)
		if stone_lasts > 0 and piece_to_move.stone_left == 0 and not piece_to_move.has_modifier("petrify"):  # that one is stone for good
			piece_to_move.stone_left = 2 * stone_lasts + 1  # this move's own hand-over counts as one
			piece_to_move.stone_of = piece_to_move.piece_type
		piece_to_move.queue_redraw()
		piece_to_move.piece_type = Globals.Piece_Type_ENUMs.WALL
		second_square.piece_type = Globals.Piece_Type_ENUMs.WALL
		piece_to_move.get_node("Sprite2D").play(("white_" if piece_to_move.white else "black_") + "wall")

	# Atomic: the capturer + every adjacent non-pawn piece (either colour) are
	# destroyed.
	if not broke and _exploding == piece_to_move:
		_exploding = null
		var blown_up = _explode_adjacent(chess_position)
		Globals.dprint("[atomic] %s at %s explodes, also destroying %s" % [Globals.give_piece_name_from_piece_type(piece_to_move.piece_type), chess_position, blown_up.map(func(p): return p.chess_position)])
		get_square(chess_position).has_piece = false
		piece_to_move.delete_self()
		broke = true

	# A pawn reaching the last rank must promote. Defer the engine handoff until a
	# piece is chosen — a pawn sitting on the last rank is an illegal position the
	# engine would reject.
	if not broke and Globals.is_pawn_type(piece_to_move.piece_type) and _is_promotion_rank(chess_position, piece_to_move.white):
		pending_promotion = {"pawn": piece_to_move, "prev": previous_chess_position, "cur": chess_position, "record": record}
		# Clear legal moves so no other piece can be picked up while choosing.
		for p in get_tree().get_nodes_in_group("pieces"):
			p.legal_moves = []
		if not computer_opponent or piece_to_move.white == player_white:
			_show_promotion_popup(piece_to_move)
		else:
			# Opponent (engine) promotion: auto-pick so we don't block on a popup.
			complete_promotion(Globals.Piece_Type_ENUMs.QUEEN)
		return

	_finish_move(previous_chess_position, chess_position)
	

			
			
			
# Hand the turn to the other side (freeze the mover, unfreeze the opponent unless
# the AI controls it). Factored out so the double modifier can skip it.
func _flip_turn(piece_is_white):
	if piece_is_white:
		white_to_move = false
		freeze_white_pieces()
		if !computer_opponent or !is_computer_turn():
			unfreeze_black_pieces()
	else:
		white_to_move = true
		freeze_black_pieces()
		if !computer_opponent or !is_computer_turn():
			unfreeze_white_pieces()
	unfreeze_buttons()  # greys them out instead while the computer thinks
	# A real turn transition (skipped during a double move's first half, which
	# keeps the turn) -- tick the curse exactly once per player turn.
	if brittle_curse and white_to_move == player_white:
		_brittle_tick_curse()

# Medusa: petrified pieces wake up again when their time is up. One that would wake
# up already attacking the king of the side that just moved waits another turn:
# that king could be taken with no chance to answer.
func _tick_statues():
	for p in get_tree().get_nodes_in_group("pieces"):
		if p.dead or p.stone_left == 0:
			continue
		p.stone_left -= 1
		if p.stone_left == 0:
			_set_piece_type(p, p.stone_of)
			if _royal_attacked(not white_to_move):
				_set_piece_type(p, Globals.Piece_Type_ENUMs.WALL)
				p.stone_left = 1
		p.queue_redraw()

# Heir Apparent relic: at the start of your turn, if you've lost a Queen. Not a
# pawn that would be attacking their king from there: he'd have had no turn to
# answer it. If there's no pawn for it yet, it tries again next turn.
func _crown_heir():
	var white = white_to_move
	var yours = white == player_white
	if (_heir_used or not RunState.in_run or not RunState.has_relic("heir_apparent")) if yours else not _his_relic("heir_apparent"):
		return
	if not captured_pieces.any(func(p): return p.white == white and p.piece_type == Globals.Piece_Type_ENUMs.QUEEN and not p.has_modifier("phoenix")):
		return
	var pawns = get_tree().get_nodes_in_group("white_pieces" if white else "black_pieces").filter(func(p):
		return not p.dead and Globals.is_pawn_type(p.piece_type) and not _is_wall_piece(p))
	pawns.shuffle()
	for p in pawns:
		var was = p.piece_type
		_set_piece_type(p, Globals.Piece_Type_ENUMs.PRINCESS)
		if _royals(not white).any(func(r): return _attacks(p, r.chess_position)):
			_set_piece_type(p, was)
			continue
		if yours:
			_heir_used = true
		else:
			_spend_his_relic("heir_apparent")
		if en_passant_pawn_location == p.chess_position:
			en_passant_square = ""
			en_passant_pawn_location = ""
		flash_message("Heir Apparent! %s pawn is a Princess now" % ("Your" if yours else "His"))
		return

# Last Stand relic: counts your turns while you have 5 pieces or fewer. True on
# every 3rd one.
func _last_stand():
	if not RunState.in_run or not RunState.has_relic("last_stand"):
		return false
	var left = 0
	for p in get_tree().get_nodes_in_group("white_pieces" if player_white else "black_pieces"):
		if not p.dead:
			left += 1
	if left > 5:
		return false
	_last_stand_turns += 1
	if _last_stand_turns % 3 != 0:
		return false
	flash_message("Last Stand! Take a bonus move")
	return true

func _his_last_stand():
	if not _his_relic("last_stand"):
		return false
	var his = get_tree().get_nodes_in_group("black_pieces" if player_white else "white_pieces")
	if his.filter(func(p): return not p.dead and p.piece_type != Globals.Piece_Type_ENUMs.WALL).size() > 5:
		return false
	_his_last_stand_turns += 1
	if _his_last_stand_turns % 3 != 0:
		return false
	flash_message("Last Stand! He gets a bonus move")
	return true

# "Skip bonus move" button, shown while a bonus move is waiting for the player.
var _skip_button: CanvasLayer = null

func _update_skip_button():
	var wanted = (double_pending_piece != null or _bonus_turn_pending) and not game_over_emitted \
		and not (computer_opponent and is_computer_turn())
	if wanted and _skip_button == null:
		_skip_button = CanvasLayer.new()
		add_child(_skip_button)
		var b = Button.new()
		b.text = "Skip bonus move"
		b.custom_minimum_size = Vector2(150, 40)
		b.position = Vector2(get_viewport().get_visible_rect().size.x - 170, 240)
		b.pressed.connect(func():
			if top_level.pending_perfts == 0 and not _rewinding and pending_promotion.is_empty() and not holding_piece:
				_end_bonus_turn()
				_update_skip_button())
		_skip_button.add_child(b)
	elif not wanted and _skip_button != null:
		_skip_button.queue_free()
		_skip_button = null

# End the turn without the bonus move: it was skipped, or there isn't one to make.
func _end_bonus_turn():
	var was_white = white_to_move
	double_pending_piece = null
	_bonus_turn_pending = false
	for piece in get_tree().get_nodes_in_group("pieces"):
		piece.legal_moves = []
	_flip_turn(was_white)
	_on_turn_passed()
	top_level.send_to_stockfish("position fen " + generate_fen_string())
	if computer_opponent and is_computer_turn():
		_ask_enemy()
	top_level.send_to_stockfish("eval")
	top_level.perft()

# Chezzard's bonus move: the engine picks one, out of the moves he's allowed.
# `listed` = the engine's own move list. No bonus move while he's giving check: you'd
# have had no turn to answer it, and the engine can't think about that position.
func _ask_bonus_move(listed):
	var allowed = []
	for line in listed:
		var uci = line.split(":")[0]
		var squares = get_array_of_individual_moves_from_fen_string(uci)
		var p = get_piece(squares[0])
		if p != null and squares[1] in p.legal_moves:
			allowed.append(uci)
	if allowed.is_empty() or _royal_attacked(player_white):
		_end_bonus_turn()
		return
	top_level.send_to_stockfish("go depth 10 searchmoves " + " ".join(allowed))

func _finish_move(prev, cur):
	# Engine handoff + legal-move refresh for the next turn. Split out of move()
	# so promotion can run it AFTER a piece is chosen.
	if unroyal and _check_unroyal_win():
		return
	if koth and _check_koth_win():
		return
	if king_race and _check_king_race_win():
		return
	if blast_on_capture and _check_atomic_win():
		return
	if double_pending_piece != null or _bonus_turn_pending:
		# First half of a double move: keep the turn, re-query the same side's moves
		# (restricted to this piece in apply_modifier_filters), no AI handoff.
		# Opening Book's first half does the same, minus the one-piece restriction
		# -- so the whole side gets re-enabled here instead.
		for piece in get_tree().get_nodes_in_group("pieces"):
			piece.legal_moves = []
		if _bonus_turn_pending and not (computer_opponent and is_computer_turn()):
			if white_to_move:
				unfreeze_white_pieces()
			else:
				unfreeze_black_pieces()
		top_level.send_to_stockfish("position fen " + generate_fen_string())
		top_level.send_to_stockfish("eval")
		top_level.perft()
		return
	_on_turn_passed()
	send_move(prev, cur)  # already sends "eval" (alongside "go depth 10") -- don't duplicate it here
	for piece in get_tree().get_nodes_in_group("pieces"):
		piece.legal_moves = []
	top_level.send_to_stockfish("position fen " + generate_fen_string())
	top_level.perft()

# Runs once per real hand-over of the turn, after the move is fully resolved
# (captures, explosions, etc.) and right before the new position goes to the
# engine -- so walls toggled here are what the engine sees.
func _on_turn_passed():
	_tick_statues()  # first, so everything below sees the changed board
	_whoopee()
	_crown_heir()
	_drop_trojans()
	_haunt()
	if not spins_wheel and white_to_move == player_white:
		_my_wheel.tick()
	var player_group = "white_pieces" if player_white else "black_pieces"
	if spins_wheel and white_to_move == player_white:
		_chez_wheel.after_his_move()  # first, so everything below sees the changed board
	if white_to_move == player_white:
		# Your turn starts: last enemy turn's Sanctuary wears off, and every
		# Wimp checks whether it's (still) under attack.
		for p in get_tree().get_nodes_in_group(player_group):
			if p.dead:
				continue
			if p.sanctuary_active:
				p.sanctuary_active = false
				p.queue_redraw()
			if p.has_modifier("wimp"):
				p.wimp_count = p.wimp_count + 1 if _is_attacked(p) else 0
				if p.wimp_count >= Globals.MODIFIERS["wimp"]["flee_after"]:
					_flee(p)
				else:
					p.queue_redraw()
		if spins_wheel:
			_raise_his_sanctuary()
	else:
		if spins_wheel:
			for p in get_tree().get_nodes_in_group("black_pieces" if player_white else "white_pieces"):
				if p.sanctuary_active:
					p.sanctuary_active = false
					p.queue_redraw()
		# The enemy's turn starts: a Sanctuary piece it's attacking gets its one
		# protected turn (never while it's checking the enemy royal -- a wall's
		# check is invisible to the engine).
		for p in get_tree().get_nodes_in_group(player_group):
			# Duelist: safe on the enemy's turn right after it captures (with the
			# same exception for a check).
			if not p.dead and p.just_captured and p.has_modifier("duelist") \
					and not _royals(not p.white).any(func(r): return _attacks_geom(p, r.chess_position)):
				p.sanctuary_active = true
				p.queue_redraw()
			p.just_captured = false
			if not p.dead and p.has_modifier("coward"):
				_run_away(p)
			if p.dead or not p.has_modifier("sanctuary") or p.sanctuary_used:
				continue
			if not _is_attacked(p):
				continue
			var checking = false
			for r in _royals(not p.white):
				if _attacks_geom(p, r.chess_position):
					checking = true
			if checking:
				continue
			p.sanctuary_active = true
			p.sanctuary_used = true
			p.queue_redraw()
			flash_message("Sanctuary! Your %s can't be captured this turn" % Globals.give_piece_name_from_piece_type(p.piece_type).capitalize())

# Sanctuary on one of his pieces: the same as yours, for your turn. Not while it
# gives check, since the engine can't see a wall's check.
func _raise_his_sanctuary():
	for p in get_tree().get_nodes_in_group("black_pieces" if player_white else "white_pieces"):
		if p.dead or p.sanctuary_used or not p.has_modifier("sanctuary") or not _is_attacked(p):
			continue
		if _royals(player_white).any(func(r): return _attacks_geom(p, r.chess_position)):
			continue
		p.sanctuary_active = true
		p.sanctuary_used = true
		p.queue_redraw()
		flash_message("Sanctuary! His %s can't be captured this turn" % _type_name(p.piece_type))

# --- Chezzard's wheel ---
# Spun between his move and yours, so you always answer the board you see. What it
# did is kept on his move's record as "spin".
func _his_relic(id):
	return id in enemy_relics and id not in enemy_relics_used

func _spend_his_relic(id):
	enemy_relics_used.append(id)
	top_level.show_gear()

func _a(noun):
	return ("an " if noun[0] in "AEIOU" else "a ") + noun

func _type_name(piece_type):
	return Globals.give_piece_name_from_piece_type(piece_type).replace("short", "short ").capitalize()

# A random empty square on his half of the board, off his back rank.
func _summon_square(white = not player_white):
	var half = length / 2
	var ranks = range(2, half + 1) if white else range(half + 1, length)
	var free = []
	for r in ranks:
		for f in width:
			var sq = str(possible_letters[f]) + str(r)
			if not get_square(sq).has_piece and sq != en_passant_square:
				free.append(sq)
	return free.pick_random() if not free.is_empty() else ""

# The purple ring: only on what the latest spin touched.
func _mark_enchanted(pieces):
	for p in get_tree().get_nodes_in_group("pieces"):
		if p.enchanted or p in pieces:
			p.enchanted = p in pieces
			p.queue_redraw()

# A spin just left you without a legal move: take it back rather than let it
# end the game as a draw. True if there was one to take back.
func _cancel_spin():
	if _stolen_spin != null:
		_my_wheel.take_back(_stolen_spin)
		_stolen_spin = null
		_refresh_moves()
		return true
	if moves.is_empty() or not moves.back().has("spin"):
		return false
	_chez_wheel.take_back(moves.back()["spin"])
	moves.back().erase("spin")
	for p in get_tree().get_nodes_in_group("pieces"):
		p.legal_moves = []
	top_level.update_elo()
	top_level.send_to_stockfish("position fen " + generate_fen_string())
	top_level.perft()
	return true

# Wimp: leaves the battle (not the run).
func _flee(p):
	var sq = get_square(p.chess_position)
	sq.has_piece = false
	sq.piece_type = Globals.Piece_Type_ENUMs.NONE
	p.dead = true
	p.global_position = Vector2(-200, -200)
	flash_message("Your %s got scared and fled the battle!" % Globals.give_piece_name_from_piece_type(p.piece_type).capitalize())

# Phoenix: same piece, same material, back at (or near) its starting square,
# with every modifier but "phoenix" itself. No safe square -> it stays dead
# (and only then counts as a real death for blood).
func _phoenix_respawn(captured):
	var is_white = captured.white
	var home = captured.origin if captured.origin != "" else captured.chess_position
	var t = captured.piece_type
	var target_sq = home if _zombie_square_ok(home, is_white, t) else _zombie_nearest_safe_square(home, is_white, t)
	if target_sq == "":
		_on_blood_death(captured)
		return
	var new_piece = piece_scene.instantiate()
	new_piece.white = is_white
	new_piece.add_to_group("white_pieces" if is_white else "black_pieces")
	new_piece.piece_type = t
	new_piece.get_node("Sprite2D").play(("white_" if is_white else "black_") + Globals.give_piece_name_from_piece_type(t))
	new_piece.chess_position = target_sq
	new_piece.origin = captured.origin
	new_piece.piece_material = captured.piece_material
	var mods = captured.piece_modifiers.duplicate()
	mods.erase("phoenix")
	new_piece.apply_modifiers(mods)
	var sq = get_square(target_sq)
	new_piece.global_position = sq.global_position + sq.get_node("CollisionShape2D").shape.extents
	add_child(new_piece)
	new_piece.get_node("CollisionShape2D").disabled = computer_opponent and is_white != player_white
	sq.has_piece = true
	sq.piece_type = t
	sq.white = is_white
	flash_message("Phoenix! %s %s rises again on %s" % ["Your" if is_white == player_white else "His", Globals.give_piece_name_from_piece_type(t).capitalize(), target_sq])

# --- Rusted ---
func _rust_fails(piece):
	if not piece.has_modifier("rusted"):
		return false
	if computer_opponent and piece.white != player_white:
		return false
	if double_pending_piece != null or _bonus_turn_pending:
		return false
	if is_in_check():
		return false  # passing while in check would leave the king capturable
	return randf() < Globals.MODIFIERS["rusted"]["fail_chance"]

# The move doesn't happen: the piece snaps home and the turn passes (a "pass"
# record, so it still counts as a ply).
func _rust_fail(piece, prev, before):
	var sq = get_square(prev)
	piece.global_position = sq.global_position + sq.get_node("CollisionShape2D").shape.extents
	for m in piece.legal_moves:
		get_square(m).get_node("CollisionShape2D").disabled = true
		get_square(m).get_node("premove").visible = false
	var record = {
		"pass": true,
		"piece": piece,
		"before": before,
	}
	en_passant_square = ""
	en_passant_pawn_location = ""
	_flip_turn(piece.white)
	moves.append(record)
	flash_message("Rusted! Your %s seized up -- turn lost" % Globals.give_piece_name_from_piece_type(piece.piece_type).capitalize())
	_finish_move(prev, "")

# --- Swap ---
# `kind`: "swap" (the Swap trait), or a king trade ("decoy", "mustache").
func _do_swap(a, b, prev, cur, before, kind = "swap"):
	var a_sq = get_square(prev)
	var b_sq = get_square(cur)
	for m in a.legal_moves:
		get_square(m).get_node("CollisionShape2D").disabled = true
		get_square(m).get_node("premove").visible = false
	var record = {
		"swap": true,
		"kind": kind,
		"piece": a,
		"other": b,
		"from_square": a_sq,
		"to_square": b_sq,
		"before": before,
	}
	_apply_swap(record)
	en_passant_square = ""
	en_passant_pawn_location = ""
	_flip_turn(a.white)
	moves.append(record)
	_finish_move(prev, cur)

func _apply_swap(record):
	var a = record["piece"]
	var b = record["other"]
	_mark_rook_moved_from(record["from_square"].chess_position, a)
	_mark_rook_moved_from(record["to_square"].chess_position, b)
	_place(a, record["to_square"])
	_place(b, record["from_square"])
	match record["kind"]:
		"swap":
			a.swap_used = true
		"decoy":
			a.decoy_used = true
			flash_message("Decoy! Your %s takes his place" % _type_name(a.piece_type))
		"mustache":
			_mustache_used = true
			flash_message("Fake Mustache! Nobody noticed a thing")
	if record["kind"] != "swap":  # the king has moved: no castling any more
		if a.white:
			white_king_moved = true
		else:
			black_king_moved = true
	a.queue_redraw()

func _place(piece, sq):
	piece.moved = piece.moved or piece.chess_position != sq.chess_position
	piece.chess_position = sq.chess_position
	piece.global_position = sq.global_position + sq.get_node("CollisionShape2D").shape.extents
	sq.has_piece = true
	sq.piece_type = piece.piece_type
	sq.white = piece.white

# A rook leaving its starting square by swap loses that side's castling right.
func _mark_rook_moved_from(sq, piece):
	if piece.piece_type != Globals.Piece_Type_ENUMs.ROOK:
		return
	if piece.white:
		if sq == white_rook_kingside_start_file + "1":
			white_rook_kingside_moved = true
		elif sq == white_rook_queenside_start_file + "1":
			white_rook_queenside_moved = true
	else:
		if sq == black_rook_kingside_start_file + str(length):
			black_rook_kingside_moved = true
		elif sq == black_rook_queenside_start_file + str(length):
			black_rook_queenside_moved = true

# Floating one-line notice (Rusted, Phoenix, Traitor, ...), gone after a moment.
func flash_message(text):
	var layer = CanvasLayer.new()
	var label = Label.new()
	label.text = text
	label.add_theme_font_size_override("font_size", 22)
	label.add_theme_color_override("font_outline_color", Color(0, 0, 0))
	label.add_theme_constant_override("outline_size", 6)
	label.position = Vector2(16, 116)
	add_child(layer)
	layer.add_child(label)
	get_tree().create_timer(2.5).timeout.connect(layer.queue_free)

# --- Necromancer drops ---
# The engine's bestmove for a drop is "<letter>@<square>" (e.g. "Q@d4", or
# "+Q@d4" for a promoted drop), labelled by piece type only -- the colour is
# always the side to move. Mirrors move()'s bookkeeping for a piece that comes
# out of the hand instead of off another square.
func drop_piece(piece_char, chess_position):
	redo_moves.clear()
	var before = _snapshot()

	var mover_white = white_to_move
	var ch = piece_char.replace("+", "")
	ch = ch.to_upper() if mover_white else ch.to_lower()
	var piece = make_piece_from_string(ch, chess_position)
	piece.origin = ""  # not a run-army slot -- never "permanently lost"
	black_hand.erase(piece.piece_type)
	var sq = get_square(chess_position)
	sq.has_piece = true
	sq.piece_type = piece.piece_type
	sq.white = piece.white
	Globals.dprint("[necromancer] drops %s on %s (hand now %d)" % [Globals.give_piece_name_from_piece_type(piece.piece_type), chess_position, black_hand.size()])

	var record = {
		"drop": true,
		"piece": piece,
		"to_square": sq,
		"to_position": chess_position,
		"before": before,
	}
	en_passant_square = ""
	en_passant_pawn_location = ""
	_flip_turn(mover_white)
	moves.append(record)
	_update_hand_label()
	_finish_move("@", chess_position)  # prev != cur, so send_move() still hands off

# Pawn-family pieces go into the hand as literal PAWN when the variant has one:
# the engine only keeps literal PAWN drops off the back ranks, so a dropped
# Short Pawn could otherwise land stuck on its own promotion rank.
func _hand_type_for(piece_type):
	var E = Globals.Piece_Type_ENUMs
	if Globals.is_pawn_type(piece_type) and Globals._active_enum_to_char.has(E.PAWN):
		return E.PAWN
	return piece_type

# Small on-screen readout of what the Necromancer is holding.
func _update_hand_label():
	if not necromancer:
		if _hand_label != null:
			_hand_label.visible = false
		return
	if _hand_label == null:
		var layer = CanvasLayer.new()
		_hand_label = Label.new()
		_hand_label.position = Vector2(16, 84)
		_hand_label.custom_minimum_size = Vector2(240, 0)
		_hand_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		_hand_label.add_theme_font_size_override("font_size", 15)
		add_child(layer)
		layer.add_child(_hand_label)
	_hand_label.visible = true
	var counts = {}
	for t in black_hand:
		var n = Globals.give_piece_name_from_piece_type(t).capitalize()
		counts[n] = counts.get(n, 0) + 1
	var parts = []
	for n in counts:
		parts.append(n if counts[n] == 1 else "%s x%d" % [n, counts[n]])
	_hand_label.text = "In his hand: " + (", ".join(parts) if parts.size() > 0 else "(empty)")

func _is_promotion_rank(pos, is_white):
	var rank = int(pos.substr(1, pos.length() - 1))
	if is_white:
		return rank >= (length - 1 if promote_early else length)
	return rank == 1

# A promoting pawn may always become a queen, rook, bishop or knight, captured or
# not, plus any other piece type on its side of the board except pawns, royals and walls.
func get_promotion_choices(is_white):
	var group = "white_pieces" if is_white else "black_pieces"
	var E = Globals.Piece_Type_ENUMs
	var choices = [E.QUEEN, E.ROOK, E.BISHOP, E.KNIGHT]
	for p in get_tree().get_nodes_in_group(group):
		if p.dead or p.piece_type == Globals.Piece_Type_ENUMs.WALL:
			continue
		if Globals.is_pawn_type(p.piece_type) or Globals.is_royal(p.piece_type):
			continue
		if p.piece_type not in choices:
			choices.append(p.piece_type)
	return choices

func _show_promotion_popup(pawn):
	top_level.promotion = true
	freeze_buttons()
	var display_node = get_node("Promotion_display")
	var choices = get_promotion_choices(pawn.white)
	# Next to the pawn, but slid back so every choice stays over the board.
	var margin = get_node("MarginContainer").get_rect().size
	var corner = (get_viewport().get_visible_rect().size + margin) / 2.0  # the board's bottom right
	var strip = Vector2(choices.size() * letters_size, numbers_size) + Vector2(5, 5)  # 5 = the display's own margin
	display_node.global_position = pawn.global_position.min(corner - strip)
	display_node.display(choices, pawn.white)
	display_node.show()

func complete_promotion(chosen_type):
	var pawn = pending_promotion["pawn"]
	pawn.piece_type = chosen_type
	pending_promotion["record"]["promoted_to"] = chosen_type
	var prefix = "white_" if pawn.white else "black_"
	pawn.get_node("Sprite2D").play(prefix + Globals.give_piece_name_from_piece_type(chosen_type))
	get_square(pawn.chess_position).piece_type = chosen_type

	var display_node = get_node("Promotion_display")
	display_node.clear()
	display_node.hide()
	top_level.promotion = false
	unfreeze_buttons()

	var prev = pending_promotion["prev"]
	var cur = pending_promotion["cur"]
	pending_promotion = {}
	_finish_move(prev, cur)

func castle_rook(rook_position, new_rook_position):
	var rook_to_move = get_piece(rook_position)
	if rook_to_move == null:
		print("[castle_rook] ERROR: no piece found at %s (expected the castling rook) -- aborting, board state is now inconsistent" % rook_position)
		return
	var rook_to_move_square = get_square(new_rook_position)
	var old_rook_square = get_square(rook_position)

	rook_to_move.chess_position = new_rook_position
	rook_to_move.moved = true
	old_rook_square.has_piece = false
	old_rook_square.piece_type = Globals.Piece_Type_ENUMs.NONE
					
	var tween = get_tree().create_tween()
	tween.tween_property(rook_to_move, "global_position", rook_to_move_square.global_position + rook_to_move_square.get_node("CollisionShape2D").shape.extents, .05)
	rook_to_move_square.has_piece = true
	rook_to_move_square.piece_type = rook_to_move.piece_type
	rook_to_move_square.white = rook_to_move.white
	
func get_en_passant_piece():
	return get_piece(en_passant_pawn_location)

# --- Undo / redo ---
# Every record in `moves` carries "before": the whole battle (and the run state a
# battle can change) as it stood when that ply started. Undo puts that back, so
# nothing a move did -- gold, deaths, respawns, spins -- needs its own reversal.
# New per-battle state belongs in one of these lists.
const _BOARD_STATE = ["white_to_move", "en_passant_square", "en_passant_pawn_location",
	"white_castled", "black_castled", "white_king_moved", "black_king_moved",
	"white_rook_queenside_moved", "white_rook_kingside_moved", "black_rook_queenside_moved", "black_rook_kingside_moved",
	"white_checks", "black_checks", "double_pending_piece", "opening_book_moves", "_bonus_turn_pending",
	"_gravedigger_count", "_brittle_target", "_brittle_tick", "_brittle_pick_pending", "black_hand", "captured_pieces", "_last_stand_turns",
	"_glove_checks", "_gunpowder_used", "_gorgon_used", "_heir_used", "capture_gold_mult",
	"chezzard_level", "chezzard_extra_elo", "wheel_landed",
	"enemy_relics", "enemy_relics_used", "_his_last_stand_turns",
	"_trojan_used", "_getaway_used", "_stolen_used",
	"_whoopee_used", "_mustache_used", "_chair", "_chair_down", "_killer_of_white", "_killer_of_black"]
const _PIECE_STATE = ["dead", "white", "trick", "trick_left", "piece_type", "chess_position", "legal_moves", "piece_modifiers", "cooldown_until",
	"metronome_resting", "brittle_stage", "swap_used", "avenge_ready", "recall_used", "sanctuary_used",
	"sanctuary_active", "enchanted", "wimp_count", "stone_left", "stone_of", "frenzy_used", "just_captured",
	"moved", "coward_used", "decoy_used", "trample_used", "grudge_used"]

func _read_state(node, names):
	var out = {}
	for n in names:
		var v = node.get(n)
		out[n] = v.duplicate() if v is Array else v
	return out

func _write_state(node, state):
	for n in state:
		node.set(n, state[n].duplicate() if state[n] is Array else state[n])

func _snapshot():
	var pieces = {}
	for p in get_tree().get_nodes_in_group("pieces"):
		pieces[p] = _read_state(p, _PIECE_STATE)
	return {"board": _read_state(self, _BOARD_STATE), "pieces": pieces, "run": RunState.battle_snapshot()}

func _restore(snap):
	_rewinding = true
	_stolen_spin = null
	freeze_buttons()
	freeze_pieces()
	RunState.restore_battle(snap["run"])
	var tween = create_tween().set_parallel()
	tween.tween_interval(.1)
	_lay_out(snap, tween)
	_update_hand_label()
	if spins_wheel:
		top_level.show_spin(moves.back()["spin"]["text"] if not moves.is_empty() and moves.back().has("spin") else "")
		top_level.update_elo()
	# Legal moves came back with the pieces; the engine only needs the position.
	top_level.send_to_stockfish("position fen " + generate_fen_string())
	tween.chain().tween_callback(_restore_done)

# Put every piece back where a snapshot has it: at once, or sliding along `tween`.
func _lay_out(snap, tween = null):
	_write_state(self, snap["board"])
	for sq in squares_dict.values():
		sq.has_piece = false
		sq.piece_type = Globals.Piece_Type_ENUMs.NONE
	for p in get_tree().get_nodes_in_group("pieces"):
		var was_dead = p.dead
		if snap["pieces"].has(p):
			_write_state(p, snap["pieces"][p])
			_sync_side(p)
		else:
			p.dead = true  # it only appeared later (a respawn, drop or summon); kept for redo
		if p.dead:
			p.global_position = Vector2(-200, -200)
			continue
		p.get_node("Sprite2D").play(("white_" if p.white else "black_") + Globals.give_piece_name_from_piece_type(p.piece_type))
		p.queue_redraw()
		var sq = get_square(p.chess_position)
		sq.has_piece = true
		sq.piece_type = p.piece_type
		sq.white = p.white
		var home = sq.global_position + sq.get_node("CollisionShape2D").shape.extents
		if was_dead or tween == null:
			p.global_position = home
		else:
			tween.tween_property(p, "global_position", home, .1)

# The group a piece is in follows its `white` (Chezzard borrows pieces).
func _sync_side(p):
	var wrong = "black_pieces" if p.white else "white_pieces"
	if p.is_in_group(wrong):
		p.remove_from_group(wrong)
		p.add_to_group("white_pieces" if p.white else "black_pieces")

# The computer's last move lands at once, so its slide can't drag a piece back that
# his wheel just took off the board.
func _stop_slide():
	if _slide == null or not _slide.is_valid():
		return
	_slide.kill()
	var p = moves.back()["piece"]
	if not p.dead:
		_place(p, get_square(p.chess_position))

func _restore_done():
	_rewinding = false
	_update_slice_button()
	unfreeze_buttons()
	if white_to_move:
		unfreeze_white_pieces()
	else:
		unfreeze_black_pieces()

# Only between turns: not while the computer is thinking (its reply would land on
# the wrong position), nor while legal moves are still on their way.
func _can_rewind():
	return not _rewinding and not game_over_emitted and pending_promotion.is_empty() and _slippery_popup == null \
		and top_level.pending_perfts == 0 and not (computer_opponent and is_computer_turn())

# Back to the start of the previous turn of whoever is to move now (or of this
# turn, halfway through a double move).
func undo():
	# A Stolen Slice spin this turn comes off first, on its own.
	if _stolen_spin != null and _can_rewind():
		if undo_charges_remaining == 0:
			return
		if undo_charges_remaining > 0:
			undo_charges_remaining -= 1
		_cancel_spin()
		_update_slice_button()
		return
	if moves.is_empty() or not _can_rewind():
		return
	var target = moves.size() - 1
	while target > 0:
		var at = moves[target]["before"]["board"]
		if at["white_to_move"] == white_to_move and at["double_pending_piece"] == null and not at["_bonus_turn_pending"] \
				and not moves[target].get("forced", false):
			break
		target -= 1
	if moves[target].get("forced", false):
		return  # nothing before it but a skipped turn
	# Vs-computer games get a limited number of Undos per battle (hotseat is
	# unrestricted). Redo isn't gated: it only returns to a position you already saw.
	if computer_opponent:
		if undo_charges_remaining == 0:
			Globals.dprint("[undo] no Undo charges left this battle")
			return
		if undo_charges_remaining > 0:
			undo_charges_remaining -= 1
	moves.back()["after"] = _snapshot()  # where redo stops
	while moves.size() > target:
		redo_moves.append(moves.pop_back())
	_restore(redo_moves.back()["before"])

func redo():
	if redo_moves.is_empty() or not _can_rewind():
		return
	while not redo_moves.is_empty():
		var record = redo_moves.pop_back()
		moves.append(record)
		if record.has("after"):
			_restore(record["after"])
			record.erase("after")
			return

func get_array_of_individual_moves_from_fen_string(fen_move):
	var result = []
	var matcher = regex.search(fen_move)
	
	while matcher:
		result.append(matcher.get_string(0))
		matcher = regex.search(fen_move, matcher.get_end())
	
	if fen_move[-1] in "abcdefghijklmnopqrstuvwxyz":
		result.append(fen_move[-1])
	
	return result

	
# Also for a Chess960 castle that leaves the king where he was: still a move.
func send_move(_previous_chess_position, _chess_position):
	var fen_string = generate_fen_string()
	top_level.send_to_stockfish("position fen " + fen_string)
	# "go depth 10" exists purely to make the engine search and eventually print
	# "bestmove ..." for board_container to execute as the AI's move -- it was
	# being sent unconditionally, even in human-vs-human games with no AI move
	# ever needed, and even right before this file also sends ANOTHER "position
	# fen" + "go perft 1" a few lines later in _finish_move (without waiting for
	# "go depth 10"'s search to finish). That's a real search thread still
	# reading the position while we mutate it again underneath it -- a classic
	# data race, and a strong suspect for "a piece's legal moves intermittently
	# look like some other piece's" corruption, worse the more moves have been
	# played (more chances to hit the race window). Only send it when an AI
	# move is actually about to be needed.
	if computer_opponent and is_computer_turn():
		_ask_enemy()
	top_level.send_to_stockfish("eval")

func get_square(chess_location):
	chess_location = chess_location.replace(" ", "")
	return squares_dict[chess_location]
			
func get_piece(chess_location):
	chess_location = chess_location.replace(" ", "")

	for piece in get_tree().get_nodes_in_group("pieces"):

		if chess_location == piece.chess_position and !piece.dead:
			return piece
			
func set_previous_square(chess_position):
	get_square(chess_position).has_piece = false
	get_square(chess_position).piece_type = Globals.Piece_Type_ENUMs.NONE

# Raw board_array dump (what generate_fen_string actually reads from) --
# labeled by each square's OWN chess_position, so if board_array[i][j] and
# squares_dict ever disagree about what square something is (an aliasing/
# construction bug), or a square's has_piece/piece_type are inconsistent
# with what's actually on the visual board, it shows up directly here
# instead of only in the resulting FEN text.
func _debug_dump_board_array():
	if not Globals.debug_logging:
		return
	var lines = []
	for i in range(length):
		var row = []
		for j in range(width):
			var sq = board_array[i][j]
			if sq.has_piece:
				row.append("%s:%s%s" % [sq.chess_position, Globals.give_piece_name_from_piece_type(sq.piece_type).substr(0, 3), ("w" if sq.white else "b")])
			else:
				row.append("%s:." % sq.chess_position)
		lines.append(" ".join(row))
	Globals.dprint("[board_dump]\n" + "\n".join(lines))

func generate_fen_string():
	_debug_dump_board_array()
	var fen_string = ""
	blank_space_counter = 0
	# Squares holding an uncapturable wall piece (iron/stone material, or a legacy
	# STONE/IRONQUEEN) are sent to the engine as "*".
	var wall_at = {}
	for piece in get_tree().get_nodes_in_group("pieces"):
		if not piece.dead and _is_wall_piece(piece):
			wall_at[piece.chess_position] = true
	for i in range(length):
		if i > 0:
			if blank_space_counter > 0:
				fen_string += str(blank_space_counter)
				blank_space_counter = 0
			fen_string += "/"
		
			
			
		for j in range(width):
			var square = board_array[i][j]
			if square.has_piece:
				if blank_space_counter > 0:
					fen_string += str(blank_space_counter)
					blank_space_counter = 0
				if wall_at.has(square.chess_position):
					fen_string += "*"  # iron/stone -> engine wall square (uncapturable, blocks)
				else:
					fen_string += Globals.get_fen_string_from_enum(square.piece_type, square.white)
			elif j == width - 1 and i == length - 1:
				blank_space_counter += 1
				fen_string += str(blank_space_counter)

			else:
				blank_space_counter += 1


	# Necromancer: pieces in hand go right after the board, "[...]" (lower case =
	# Black's). Only Black's hand is ever sent -- White never gets to drop.
	if necromancer:
		var hand = ""
		for t in black_hand:
			hand += Globals.get_fen_string_from_enum(t, false)
		fen_string += "[" + hand + "]"

	if white_to_move:
		fen_string += " w"
	else:
		fen_string += " b"
	
	fen_string += " " + check_castle()
	fen_string += " " + check_en_passant()
	if three_check:
		# Fairy-Stockfish check-count field: <whiteRemaining>+<blackRemaining>.
		fen_string += " " + str(3 - white_checks) + "+" + str(3 - black_checks)
	fen_string += " " + check_half_moves()
	fen_string += " " + check_full_moves()
	
	#print("GENERATED FEN STRING")
	#print(fen_string)

	return fen_string
	
# The engine castles with the outermost rook it finds on the rank, but castle_rook()
# moves whatever stands on the start square: so only offer it if that's a real rook.
func _rook_home(sq, white):
	var p = get_piece(sq)
	return p != null and p.white == white and p.piece_type == Globals.Piece_Type_ENUMs.ROOK and not _is_wall_piece(p)

func check_castle():
	var castle_string = ""
	if !white_castled and not disable_white_castling and not flip_white_king_queen:
		if !white_king_moved:
			if !white_rook_kingside_moved and _rook_home(white_rook_kingside_start_file + "1", true):
				castle_string += "K"
			if !white_rook_queenside_moved and _rook_home(white_rook_queenside_start_file + "1", true):
				castle_string += "Q"
	if !black_castled and not disable_black_castling and not flip_black_king_queen:
		if !black_king_moved:
			if !black_rook_kingside_moved and _rook_home(black_rook_kingside_start_file + str(length), false):
				castle_string += "k"
			if !black_rook_queenside_moved and _rook_home(black_rook_queenside_start_file + str(length), false):
				castle_string += "q"

	if castle_string.length() == 0:
		return "-"
	else:
		return castle_string
	
# Swap the king-file (e) and queen-file (d) pieces on the requested side(s) of
# the starting position. Back ranks are fully populated at game start, so the
# d/e files are characters 3 and 4 of the rank string.
func _apply_starting_flips(fen):
	var ranks = fen.split("/")
	if ranks.size() == 8:
		if flip_black_king_queen:
			ranks[0] = _swap_de(ranks[0])  # rank 8 = black back rank
		if flip_white_king_queen:
			ranks[7] = _swap_de(ranks[7])  # rank 1 = white back rank
	return "/".join(ranks)

func _swap_de(rank):
	if rank.length() < 5:
		return rank
	return rank.substr(0, 3) + rank[4] + rank[3] + rank.substr(5)

func check_en_passant():
	if en_passant_square.length() == 0:
		return "-"
	else:
		return en_passant_square
	
func check_half_moves():
	return "0"
	
func check_full_moves():
	return "1"
	
	
func freeze_black_pieces():
	for black_piece in get_tree().get_nodes_in_group("black_pieces"):
		if !black_piece.picked_up:
			black_piece.get_node("CollisionShape2D").disabled = true
	
func freeze_white_pieces():
	for white_piece in get_tree().get_nodes_in_group("white_pieces"):
		if !white_piece.picked_up:
			white_piece.get_node("CollisionShape2D").disabled = true
			
func unfreeze_black_pieces():
	if !computer_opponent and (white_to_move == !player_white):
		unfreeze_buttons()
		
	for black_piece in get_tree().get_nodes_in_group("black_pieces"):
		if !black_piece.picked_up:
			black_piece.get_node("CollisionShape2D").disabled = false
	
func unfreeze_white_pieces():
	if !computer_opponent and (!white_to_move == player_white):
		unfreeze_buttons()
		
	for white_piece in get_tree().get_nodes_in_group("white_pieces"):
		if !white_piece.picked_up:
			white_piece.get_node("CollisionShape2D").disabled = false
			
func freeze_pieces():
	freeze_white_pieces()
	freeze_black_pieces()
	
func unfreeze_pieces():
	unfreeze_white_pieces()
	unfreeze_black_pieces()
	
func cancel_pickup(piece):
	# Called when a held piece is released somewhere that isn't a legal move
	# (including its own square). No move happened, so the position — and the
	# piece's legal_moves — are unchanged; we just restore the interaction state
	# so play can continue: snap the piece home, hide its move highlights, and
	# re-enable the side to move.
	piece.global_position = piece.default_location
	piece.activated = false
	piece.get_node("CollisionShape2D").disabled = false
	for move in piece.legal_moves:
		get_square(move).get_node("CollisionShape2D").disabled = true
		get_square(move).get_node("premove").visible = false
	if white_to_move:
		unfreeze_white_pieces()
	else:
		unfreeze_black_pieces()

func freeze_buttons():
	nav_buttons_enabled.emit(false)

func unfreeze_buttons():
	nav_buttons_enabled.emit(not (computer_opponent and is_computer_turn()))
	
func generate_board_from_fen_string(fen_string):
	
	
	var char_string = ""
	for single_array in board_array:
		for square in single_array:
			if len(fen_string) > 0:				
				if skip_for_loop > 1:
					skip_for_loop -= 1
					if skip_for_loop == 1:
						fen_string = fen_string.erase(0, 1)
					continue
				
				if fen_string[0] == "/":
					fen_string = fen_string.erase(0, 1)					
				
				
				if !fen_string[0].is_valid_int():
					char_string = fen_string[0]
					var new_piece = make_piece_from_string(char_string, square.chess_position)
					fen_string = fen_string.erase(0, 1)
					
					square.has_piece = true
					square.piece_type = new_piece.piece_type
					square.white = new_piece.white
				else:
					skip_for_loop = int(fen_string[0])
					# A count of exactly 1 is never caught by the "skip_for_loop > 1"
					# branch above (1 is not > 1), so the digit was never erased and
					# this re-read itself forever on every subsequent square -- the
					# single square it represents needs to resolve immediately, here,
					# not over follow-up iterations like counts >= 2 do.
					if skip_for_loop == 1:
						fen_string = fen_string.erase(0, 1)

	
func make_piece_from_string(piece_char, chess_position):
	var animation_string = ""
	
	var new_piece = piece_scene.instantiate()
	if piece_char == piece_char.to_lower():
		new_piece.white = false
		animation_string += "black_"
		new_piece.add_to_group("black_pieces")
	else:
		new_piece.white = true 
		animation_string += "white_"
		new_piece.add_to_group("white_pieces")
		
	new_piece.piece_type = Globals.get_piece_type_enum_from_string(piece_char)
	animation_string += Globals.give_piece_name_from_piece_type(new_piece.piece_type)
	new_piece.get_node("Sprite2D").play(animation_string)
	new_piece.chess_position = chess_position
	new_piece.origin = chess_position  # its slot in the run army (for permanent loss)
		
	new_piece.global_position = get_square(chess_position).global_position + get_square(chess_position).get_node("CollisionShape2D").shape.extents
	
	add_child(new_piece)
	
	return new_piece

func initiate_board(ranks, files):
	# letters_size/numbers_size are read externally by promotion_display.gd as
	# "the X/horizontal" and "the Y/vertical" pixel size of one square — NOT
	# literally tied to file-letters vs rank-numbers. The previous version
	# divided container.size.x by the RANK count and container.size.y by the
	# FILE count (backwards), which only ever looked right because ranks and
	# files were always both 8. Fixed to divide each axis by its own count.
	# Squares are added as children of this Node2D directly (not of
	# MarginContainer) at LOCAL positions, so centering them has to be done
	# here, not via MarginContainer's own anchors -- a Control's anchors
	# resolve against its nearest Control/CanvasItem ancestor's "parent area
	# size", which is not well-defined for a Control parented directly under
	# a plain Node2D (no Control, no CanvasLayer): anchoring it to 50%+-300
	# did NOT produce a box centered on the viewport, it landed near the
	# viewport's center/corner with the offsets not applied as expected.
	# MarginContainer is now just a fixed, unambiguous 600x600 box (see
	# board.tscn) used ONLY for its size; the real on-screen centering is
	# computed here directly from the viewport, which has no such ambiguity.
	var margin_rect = get_node("MarginContainer").get_rect()
	# get_viewport_rect() is a Control-only convenience method; Board is a
	# Node2D, so go through get_viewport() (available on any Node) instead.
	var board_origin = (get_viewport().get_visible_rect().size - margin_rect.size) / 2.0
	letters_size = int(margin_rect.size.x / files)
	numbers_size = int(margin_rect.size.y / ranks)

	var white_checker = false

	for i in range(ranks):

		if white_checker:
			white_checker = false
		else:
			white_checker = true

		board_array.append([])

		for j in range(files):

			var square = square_scene.instantiate()
			square.get_node("CollisionShape2D").shape.extents = Vector2(int(letters_size/2), int(numbers_size/2))
			square.get_node("CollisionShape2D").position = Vector2(letters_size/2, numbers_size/2)

			if white_checker:
				square.get_node("ColorRect").color = Color(1, 1, 1, 1)
				white_checker = false
				square.white = false
			else:
				square.get_node("ColorRect").color = Color(0.4706, 0.5804, 0.3294, 1)
				white_checker = true
				square.white = true


			square.get_node("ColorRect").custom_minimum_size = Vector2(letters_size, numbers_size)
			square.position = board_origin + Vector2(j * letters_size, i * numbers_size)
			square.chess_position = str(possible_letters[j]) + str(ranks - i)

			squares_dict[square.chess_position] = square
			add_child(square)
			board_array[i].append(square)
