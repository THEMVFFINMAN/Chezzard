extends Node

var crashed = false

enum Piece_Type_ENUMs {
	PAWN,
	BISHOP,
	KNIGHT,
	ROOK,
	QUEEN,
	KING,
	ARCHBISHOP,
	GIRAFFE,
	SHORTROOK,
	SHORTBISHOP,
	SHORTPAWN,
	MULE,
	CHANCELLOR,
	ROYALKNIGHT,
	ROYALBISHOP,
	ROYALROOK,
	MAN,
	KNIGHTRIDER,
	AMAZON,
	PRINCESS,
	WALL,
	EMPRESS,
	PRINCE,
	STONE,
	IRONQUEEN,
	FERZ,
	ALFIL,
	DABBABA,
	GOLDGENERAL,
	SILVERGENERAL,
	CAMEL,
	ZEBRA,
	WILDEBEEST,
	DABBABARIDER,
	BUFFALO,
	BACKPAWN,
	PSEUDOKING,
	ROYALQUEEN,
	NONE
}

# Master piece registry: the single source of truth for every piece type. Used
# both by the live game (name + default FEN letter) and by VariantBuilder, which
# generates a fresh variants.ini for a chosen roster from "kind"/"betza".
#
#   kind:  standard = inherited from the chess parent (fixed letter, not emitted)
#          builtin  = a Fairy-Stockfish built-in, emitted as "<builtin> = <letter>"
#          custom   = emitted as "customPieceN = <letter>:<betza>"
#          immobile = the wall blocker, emitted as "immobile = <letter>"
#          wall     = game-side-only piece (sent to the engine as a "*" wall), so
#                     it is NEVER emitted into the variant
#   flags: pawn (promotion/en-passant pawn type), promote (promotion target),
#          royal (a pseudo-royal piece — a side loses when its royals go extinct;
#          ALL royal types in the roster are registered, so mixed armies like
#          prince-vs-king work)
const PIECE_REGISTRY = {
	Piece_Type_ENUMs.PAWN:        {"name": "pawn",        "fen": "p", "kind": "standard", "pawn": true},
	Piece_Type_ENUMs.BISHOP:      {"name": "bishop",      "fen": "b", "kind": "standard", "promote": true},
	Piece_Type_ENUMs.KNIGHT:      {"name": "knight",      "fen": "n", "kind": "standard", "promote": true},
	Piece_Type_ENUMs.ROOK:        {"name": "rook",        "fen": "r", "kind": "standard", "promote": true},
	Piece_Type_ENUMs.QUEEN:       {"name": "queen",       "fen": "q", "kind": "standard", "promote": true},
	Piece_Type_ENUMs.KING:        {"name": "king",        "fen": "k", "kind": "standard", "royal": true},
	Piece_Type_ENUMs.ARCHBISHOP:  {"name": "archbishop",  "fen": "a", "kind": "builtin", "builtin": "archbishop"},
	Piece_Type_ENUMs.GIRAFFE:     {"name": "giraffe",     "fen": "g", "kind": "custom", "betza": "G"},
	Piece_Type_ENUMs.SHORTROOK:   {"name": "shortrook",   "fen": "s", "kind": "custom", "betza": "R4"},
	Piece_Type_ENUMs.SHORTBISHOP: {"name": "shortbishop", "fen": "t", "kind": "custom", "betza": "B3"},
	Piece_Type_ENUMs.SHORTPAWN:   {"name": "shortpawn",   "fen": "z", "kind": "custom", "betza": "fmWfceF", "pawn": true},
	Piece_Type_ENUMs.MULE:        {"name": "mule",        "fen": "m", "kind": "custom", "betza": "F"},
	Piece_Type_ENUMs.CHANCELLOR:  {"name": "chancellor",  "fen": "e", "kind": "builtin", "builtin": "chancellor"},
	Piece_Type_ENUMs.ROYALKNIGHT: {"name": "royalknight", "fen": "c", "kind": "builtin", "builtin": "centaur", "promote": true, "royal": true},
	Piece_Type_ENUMs.ROYALBISHOP: {"name": "royalbishop", "fen": "h", "kind": "custom", "betza": "WFB", "royal": true},
	Piece_Type_ENUMs.ROYALROOK:   {"name": "royalrook",   "fen": "i", "kind": "custom", "betza": "WFR", "royal": true},
	Piece_Type_ENUMs.MAN:         {"name": "man",         "fen": "f", "kind": "custom", "betza": "WF"},
	Piece_Type_ENUMs.KNIGHTRIDER: {"name": "knightrider", "fen": "d", "kind": "custom", "betza": "NN"},
	Piece_Type_ENUMs.AMAZON:      {"name": "amazon",      "fen": "x", "kind": "builtin", "builtin": "amazon"},
	Piece_Type_ENUMs.PRINCESS:    {"name": "princess",    "fen": "u", "kind": "custom", "betza": "R4B3"},
	Piece_Type_ENUMs.WALL:        {"name": "wall",        "fen": "w", "kind": "immobile"},
	Piece_Type_ENUMs.EMPRESS:     {"name": "empress",     "fen": "j", "kind": "custom", "betza": "Q"},
	# Orthogonal-only royal (Wazir) -- the diminished "short king." No diagonal
	# movement, and never castles (board.gd's castling tracking only
	# recognizes literal KING) -- Big (-> KING) is the only way to get either.
	Piece_Type_ENUMs.PRINCE:      {"name": "prince",      "fen": "l", "kind": "custom", "betza": "W", "royal": true},
	# Prince + full queen slide -- no existing piece covered this combo (unlike
	# Royal Bishop/Rook/Knight, which all happened to already exist), so this
	# is a genuinely new piece rather than a lookup-table reuse.
	Piece_Type_ENUMs.ROYALQUEEN:  {"name": "royalqueen",  "fen": "j", "kind": "custom", "betza": "QWF", "royal": true},
	# Moves and is checkmated exactly like a real king, but is a distinct enum
	# from literal KING -- needed for variants (e.g. Atomic) where the engine
	# flatly refuses literal KING (parser.cpp: "Can not use kings with
	# blastOnCapture"). "name": "king" is deliberate, not a typo -- it makes
	# give_piece_name_from_piece_type() resolve to the existing white_king/
	# black_king sprite, so it looks exactly like a king with zero new art.
	Piece_Type_ENUMs.PSEUDOKING:  {"name": "king",        "fen": "y", "kind": "custom", "betza": "WF", "royal": true},
	Piece_Type_ENUMs.STONE:       {"name": "stone",       "fen": "o", "kind": "wall", "betza": "WF"},  # uncapturable king-mover (game-side, "*")
	Piece_Type_ENUMs.IRONQUEEN:   {"name": "queen",       "fen": "v", "kind": "wall", "betza": "Q"},   # uncapturable queen (game-side, "*")
	# --- Extra fairy pieces. No fixed "fen": letters are assigned dynamically per
	# roster (so they never burn the 26-letter budget). Each needs sprites — add
	# white_<name>/black_<name> animations before putting one on the board.
	Piece_Type_ENUMs.FERZ:          {"name": "ferz",          "kind": "custom", "betza": "F"},        # 1 step diagonal (colorbound)
	Piece_Type_ENUMs.ALFIL:         {"name": "alfil",         "kind": "custom", "betza": "A"},        # 2-square diagonal jump
	Piece_Type_ENUMs.DABBABA:       {"name": "dabbaba",       "kind": "custom", "betza": "D"},        # 2-square orthogonal jump
	Piece_Type_ENUMs.GOLDGENERAL:   {"name": "goldgeneral",   "kind": "custom", "betza": "WfF"},      # shogi gold
	Piece_Type_ENUMs.SILVERGENERAL: {"name": "silvergeneral", "kind": "custom", "betza": "FfW"},      # shogi silver
	Piece_Type_ENUMs.CAMEL:         {"name": "camel",         "kind": "custom", "betza": "C"},        # (1,3) leaper (colorbound)
	Piece_Type_ENUMs.ZEBRA:         {"name": "zebra",         "kind": "custom", "betza": "Z"},        # (2,3) leaper
	Piece_Type_ENUMs.WILDEBEEST:    {"name": "wildebeest",    "kind": "custom", "betza": "NC"},       # knight + camel
	Piece_Type_ENUMs.DABBABARIDER:  {"name": "dabbabarider",  "kind": "custom", "betza": "DD"},       # "one-colour rook"
	Piece_Type_ENUMs.BUFFALO:       {"name": "buffalo",       "kind": "custom", "betza": "NCZ"},      # knight + camel + zebra
	# Pawnback-style pawn: moves/captures forward normally, but can also step
	# backward (no capture) one square. Betza copied verbatim from Fairy-
	# Stockfish's own pawnback_variant(). NEEDS A SPRITE (white_backpawn /
	# black_backpawn) before it's usable on a real board -- no art yet.
	Piece_Type_ENUMs.BACKPAWN:      {"name": "backpawn",      "kind": "custom", "betza": "fbmWfceFifmnD", "pawn": true},
}

# True if this piece type is "a pawn" for promotion/en-passant/attack-shape
# purposes (the registry's "pawn" flag), not just the two original hardcoded
# PAWN/SHORTPAWN types. Use this instead of a hardcoded enum check so new pawn
# variants (e.g. BACKPAWN) don't silently fall through promotion handling.
func is_pawn_type(piece_type):
	return PIECE_REGISTRY.get(piece_type, {}).get("pawn", false)

var _char_to_enum := {}
# When a generated roster is active these override the registry defaults so reused
# letters resolve per-roster. Empty = use registry defaults.
var _active_enum_to_char := {}

func _ready() -> void:
	for piece_type in PIECE_REGISTRY:
		var f = PIECE_REGISTRY[piece_type].get("fen", "")
		if f != "":
			_char_to_enum[f] = piece_type

# Swap in a roster's letter assignment (from VariantBuilder) for the current game.
func set_active_char_map(char_to_enum, enum_to_char):
	_char_to_enum = char_to_enum
	_active_enum_to_char = enum_to_char

# Restore the default registry letter map (for static / non-generated variants).
func reset_char_map():
	_active_enum_to_char = {}
	_char_to_enum = {}
	for piece_type in PIECE_REGISTRY:
		var f = PIECE_REGISTRY[piece_type].get("fen", "")
		if f != "":
			_char_to_enum[f] = piece_type

# The default registry letter for each piece as { enum: letter } — for building
# positions in canonical letters (static variants / non-generated modes).
func default_enum_to_char():
	var m = {}
	for piece_type in PIECE_REGISTRY:
		var f = PIECE_REGISTRY[piece_type].get("fen", "")
		if f != "":
			m[piece_type] = f
	return m


func give_piece_name_from_piece_type(enum_value):
	if PIECE_REGISTRY.has(enum_value):
		return PIECE_REGISTRY[enum_value]["name"]
	return ""


func get_piece_type_enum_from_string(value):
	return _char_to_enum.get(value.to_lower(), Piece_Type_ENUMs.NONE)


# Iron pieces reuse their base sprite + the iron recolor shader (no custom art).
func is_iron(type):
	return type == Piece_Type_ENUMs.IRONQUEEN


# --- Material system ---
# A material is a per-piece visual+gameplay flag, independent of the piece's
# movement. Each maps to a recolor ShaderMaterial. "iron"/"stone" are the
# uncapturable family (movement handled by the wall mechanism in board.gd);
# silver/gold/glass/blood are normal capturable pieces with economy effects.
const MATERIALS = {
	"iron":    preload("res://Assets/iron_material.tres"),
	"silver":  preload("res://Assets/silver_material.tres"),
	"gold":    preload("res://Assets/gold_material.tres"),
	"glass":   preload("res://Assets/glass_material.tres"),
	"blood":   preload("res://Assets/blood_material.tres"),
	"stone":   preload("res://Assets/stone_material.tres"),
	"diamond": preload("res://Assets/diamond_material.tres"),
}

# Gameplay effects per material (wired to the economy later). money_mult scales
# gold earned; break_chance is the per-trigger shatter probability (glass);
# lose_on_loss ends the run if the piece dies (blood).
const MATERIAL_EFFECTS = {
	"silver":  {"money_mult": 1.5, "break_chance": 0.0,  "lose_on_loss": false},
	"gold":    {"money_mult": 2.0, "break_chance": 0.0,  "lose_on_loss": false},
	# Safe tier above Gold -- deliberately below Glass's 4x so Glass still has
	# a reason to exist despite its break chance.
	"diamond": {"money_mult": 2.5, "break_chance": 0.0,  "lose_on_loss": false},
	"glass":   {"money_mult": 4.0, "break_chance": 0.25, "lose_on_loss": false},
	"blood":   {"money_mult": 5.0, "break_chance": 0.0,  "lose_on_loss": true},
}

func get_material_shader(name):
	return MATERIALS.get(name, null)


# Capture value (gold) per piece, for the economy. Uncapturable wall pieces never
# get taken, so they don't need a value here.
const PIECE_VALUES = {
	Piece_Type_ENUMs.PAWN: 1, Piece_Type_ENUMs.SHORTPAWN: 1, Piece_Type_ENUMs.BACKPAWN: 1,
	Piece_Type_ENUMs.KNIGHT: 3, Piece_Type_ENUMs.BISHOP: 3,
	Piece_Type_ENUMs.ROOK: 5, Piece_Type_ENUMs.QUEEN: 9,
	Piece_Type_ENUMs.KING: 4, Piece_Type_ENUMs.PRINCE: 4, Piece_Type_ENUMs.PSEUDOKING: 4,
	Piece_Type_ENUMs.SHORTROOK: 4, Piece_Type_ENUMs.SHORTBISHOP: 3,
	Piece_Type_ENUMs.MULE: 2, Piece_Type_ENUMs.MAN: 3,
	Piece_Type_ENUMs.PRINCESS: 6, Piece_Type_ENUMs.GIRAFFE: 2,
	Piece_Type_ENUMs.KNIGHTRIDER: 5, Piece_Type_ENUMs.EMPRESS: 9,
	Piece_Type_ENUMs.ARCHBISHOP: 7, Piece_Type_ENUMs.CHANCELLOR: 8,
	Piece_Type_ENUMs.AMAZON: 12, Piece_Type_ENUMs.ROYALKNIGHT: 5,
	Piece_Type_ENUMs.ROYALBISHOP: 5, Piece_Type_ENUMs.ROYALROOK: 6,
	Piece_Type_ENUMs.ROYALQUEEN: 10,
	Piece_Type_ENUMs.WALL: 0,
	Piece_Type_ENUMs.FERZ: 2, Piece_Type_ENUMs.ALFIL: 2,
	Piece_Type_ENUMs.DABBABA: 2, Piece_Type_ENUMs.GOLDGENERAL: 3,
	Piece_Type_ENUMs.SILVERGENERAL: 3, Piece_Type_ENUMs.CAMEL: 2,
	Piece_Type_ENUMs.ZEBRA: 2, Piece_Type_ENUMs.WILDEBEEST: 5,
	Piece_Type_ENUMs.DABBABARIDER: 4, Piece_Type_ENUMs.BUFFALO: 6,
}

func is_royal(piece_type):
	return PIECE_REGISTRY.get(piece_type, {}).get("royal", false)

func piece_value(piece_type):
	return PIECE_VALUES.get(piece_type, 1)


# --- Modifiers ---
# A modifier is a per-piece rule tag, separate from material; several can stack
# on one piece. Applied via a placement/cell "modifiers": [...] key or
# piece.apply_modifiers(). Mechanics are scaffolded here, not all wired yet.
const MODIFIERS = {
	"racist":   {"desc": "colourbound: only the square colour it starts on", "colorbound": true},
	"time1":    {"desc": "after moving, locked for 1 full turn", "cooldown": 1},
	"time2":    {"desc": "after moving, locked for 2 full turns", "cooldown": 2},
	"double":   {"desc": "may move twice in a row (short-range pieces)", "extra_moves": 1},
	# A negative: this piece has no legal moves of its own at all (cleared in
	# apply_modifier_filters, same spot cooldown clears a timed piece's moves)
	# -- the only thing its owner can do with it is spend their ENTIRE turn
	# uprighting it (board.prompt_slippery_correction(), a Yes/No prompt), which
	# clears the tag and hands the turn over same as any real move. No partial
	# state -- one confirm either keeps the turn (No) or spends the whole thing
	# correcting it (Yes); it never also moves anywhere in the same turn.
	"slippery": {"desc": "cannot move -- spend a turn to upright it instead", "slippery": true},
	"petrify":  {"desc": "turns into an immobile wall right after capturing", "petrify": true},
	"atomic":   {"desc": "capturing blows up itself + adjacent non-pawns", "atomic": true},
	# Captured while NOT currently a pawn -> respawns one rung down the
	# demotion ladder (see ZOMBIE_DEMOTE/_COMPOUND_PARENTS below) at (or near)
	# its original battle-start square instead of staying dead. Since
	# board.gd checks is_pawn_type(piece_type) at the moment of capture, not
	# this flag alone, the charge re-arms every time it demotes to something
	# that ISN'T itself pawn-type -- a Rook steps down to Short Rook, and if
	# THAT dies too, down again to Short Pawn, which finally ends the chain
	# (any pawn-type death, including Short Pawn's, is final -- never
	# retriggers). Never a valid target for a royal piece (shop.gd excludes
	# it) -- a respawning king would break checkmate.
	"zombie": {"desc": "if captured while not a pawn, demotes one rung instead of dying", "zombie": true},
	# Capturing grants ONE bonus move, right after -- piggybacks on the exact
	# same board.double_pending_piece machinery as "double" (board.gd's
	# apply_modifier_filters already restricts every other piece's legal_moves
	# and re-enables this one for its second pickup whenever that var is set,
	# regardless of which modifier set it), so this is capped at the same
	# ceiling "double" is: one extra action, never a chain, even if that bonus
	# move also captures. Priced like a rare card specifically because it's
	# conditional (needs a capture to unlock) rather than "double"'s
	# unconditional extra move.
	"vampiric": {"desc": "capturing grants one bonus move immediately after", "vampiric": true},
	# If THIS piece is captured, its capturer dies too (mutual kill) -- same
	# single-target-destroy shape as glass/atomic's own on-capture consumption
	# in board.gd's move(), just triggered by being the VICTIM instead of the
	# aggressor. A deterrent/trap piece: fine to put on a piece you want the
	# enemy to think twice about trading into.
	"martyr": {"desc": "if captured, the capturing piece dies too", "martyr": true},
	# A negative, not offered in the shop (see shop.gd's CARD_OFFERS) --
	# frozen for its first 3 turns via the same cooldown_until field time1/
	# time2 reuse after moving, just armed ONCE at battle start instead
	# (board._init_modifier_state()) and never re-triggered afterward.
	"slow_starter": {"desc": "frozen for its first 3 turns, then free for the rest of the battle", "start_cooldown": 3},
	# A negative, not offered in the shop -- alternates active/resting based
	# purely on its own side's turn PARITY (board.gd's apply_modifier_filters,
	# toggled once per its side's own turn-opportunity), regardless of
	# whether it actually moved on an active turn. Unlike time1/time2, this
	# never stops alternating for the rest of the battle.
	"metronome": {"desc": "forced to rest every other turn, whether it moved or not", "metronome": true},
	# A negative, not offered in the shop -- a leash: can only land within
	# CHAINED_LEASH (board.gd) squares, Chebyshev distance, of the square it
	# started the battle on (piece.origin), regardless of how far its own
	# movement shape would otherwise reach.
	"chained": {"desc": "can only move within 3 squares of its starting square", "chained": true},
	# A negative, not offered in the shop -- can move, but its legal_moves are
	# filtered down to non-capturing squares only (board.gd's
	# apply_modifier_filters). Same flavor of restriction as an iron/stone
	# piece's own move generation (never captures), just layered onto a
	# piece's REAL movement shape instead of replacing it with a wall's.
	"pacifist": {"desc": "can move, but never capture", "pacifist": true},
	# Unlike pacifist/slow_starter/metronome/chained above, this one DOES show
	# up in the shop (see CARD_OFFERS) -- an aggressive, opt-in trade-off: all
	# the reach of its normal movement shape, but it simply can't do anything
	# with a turn that isn't a capture.
	"duelist": {"desc": "can only move by capturing", "duelist": true},
	# Shop-offered, like duelist above. Softer than duelist: only forces the
	# capture when one's actually on the table (board.gd's apply_modifier_filters
	# keeps the full normal move list on a turn where nothing's capturable).
	"berserker": {"desc": "must capture if a capture is available, otherwise moves normally", "berserker": true},
	# --- Upgrades (shop-offered) ---
	# Uncapturable while standing next to one of its own royals -- reuses the
	# iron "*" wall-square trick (board._is_wall_piece), so while on duty it
	# also can't capture (wall moves are game-side, empty squares only). Never
	# goes on duty while it's attacking the enemy royal (the engine can't see a
	# wall's check).
	"bodyguard": {"desc": "uncapturable while next to your king (but can't capture while guarding)", "bodyguard": true},
	# Zombie's respawn without the demotion: the first death each battle, it
	# comes straight back as the same piece at (or near) its starting square,
	# minus this tag. The run army keeps the tag, so it re-arms next battle.
	"phoenix": {"desc": "the first time it dies each battle, it comes back on its starting square", "phoenix": true},
	"inspire": {"desc": "friendly pieces next to it earn double gold for captures", "inspire": true},
	# Drag it onto a friendly piece to trade places -- once per battle, not while
	# in check, never with a royal or wall piece.
	"swap": {"desc": "once per battle, swap places with any friendly piece instead of moving", "swap": true},
	# Kill count lives in RunState.veteran_kills (keyed by army slot), so it
	# carries across the whole run.
	"veteran": {"desc": "+1 gold per capture for every capture it has made this run", "veteran": true},
	# Automatic, once per battle: the first enemy turn it starts under attack,
	# it becomes an uncapturable wall square for that one turn.
	"sanctuary": {"desc": "once per battle, the first time it's attacked it can't be captured that turn", "sanctuary": true},
	# Gold upgrades. Capture ones pay in board._award_capture(), "won battle"
	# ones in board._award_win_once().
	"headhunter": {"desc": "double gold for capturing anything worth 5 or more", "min_value": 5},
	"giant_slayer": {"desc": "+4 gold for capturing something worth more than itself", "gold": 4},
	"herald": {"desc": "+3 gold each time it gives check", "gold": 3},
	"nest_egg": {"desc": "+8 gold if it's still alive when you win", "gold": 8},
	"pathfinder": {"desc": "+15 gold if it's on the enemy half when you win", "gold": 15},
	"heirloom": {"desc": "pays you 15 gold whenever it's captured", "gold": 15},
	# Its starting square is an extra move from anywhere, once per battle (only
	# if that's empty and leaves your king safe). See board._is_recall_move().
	"recall": {"desc": "once per battle, jump back to its starting square from anywhere", "recall": true},
	"lone_wolf": {"desc": "double gold for captures made with no friendly piece next to it", "lone_wolf": true},
	"gambler": {"desc": "each capture pays either nothing or triple", "mult": 3},
	# Always on two pieces at once; the pairing lives in RunState.twins.
	"twin": {"desc": "earns double capture gold while its twin is alive", "twin": true},
	# One stored bonus move (piece.avenge_ready), run through the same
	# double_pending_piece machinery as "double"/"vampiric".
	"avenger": {"desc": "after a friendly piece is captured, its next move is followed by a bonus move", "avenger": true},
	# Battle-only: the run army keeps the original piece and the tag, so it
	# re-arms every battle. Never on a royal -- it would stop being one.
	"mimic": {"desc": "becomes the first piece it captures, for the rest of the battle", "mimic": true},
	# The permanent version: changes RunState.army too, and spends the tag.
	"true_mimic": {"desc": "permanently becomes the first piece it captures", "mimic": true},
	# Counted in RunState.apprentice_captures, paid out in RunState.advance().
	"apprentice": {"desc": "after 3 captures this run it grows to full size for free (after the battle)", "captures": 3},
	# --- Downgrades (not shop-offered) ---
	"cursed_gold": {"desc": "earns no gold for captures", "cursed_gold": true},
	# Rolled once at battle setup (board_container._apply_traitors): defects to
	# the enemy for that battle only, then returns to your army afterward.
	"traitor": {"desc": "small chance each battle to start on the enemy side", "chance": 0.15},
	# Under attack at the start of 2 of your turns in a row -> it flees the
	# battle (gone for this battle only, not lost from the run).
	"wimp": {"desc": "flees the battle if it starts 2 of your turns in a row under attack", "flee_after": 2},
	# Rust rolls when you try to move it: the move fails and the whole turn is
	# lost. Never rolls while you're in check (a lost turn there would be illegal).
	"rusted": {"desc": "25% chance each move that it seizes up and the turn is lost", "fail_chance": 0.25},
}

# Modifiers that can never go on a royal piece -- each one would make a royal
# respawn, vanish, change sides, or turn into an engine-invisible wall square.
const NON_ROYAL_MODIFIERS = ["zombie", "phoenix", "bodyguard", "swap", "sanctuary", "traitor", "wimp", "recall", "mimic", "true_mimic"]

# --- Zombie demotion ladder ---
# What a captured "zombie" piece respawns as (see board.gd's
# _zombie_respawn). Two shapes:
#  - ZOMBIE_DEMOTE: an atomic single-direction piece (Rook/Bishop/Knight/
#    Pawn), or a rider that's just that atomic's leap repeated (Knightrider,
#    Dabbabarider), demotes to its own pre-existing diminished counterpart --
#    a fixed naming/content fact, not something derivable from anything
#    else, so this is the one part that's genuinely hardcoded.
#  - ZOMBIE_COMPOUND_PARENTS: every OTHER piece lists the fundamental
#    movement identities it's built from (Bishop/Rook/Knight/Pawn/Camel/
#    Zebra only -- King/royalty is deliberately never listed, since it's
#    never a legal landing spot: a Royal Bishop's only listed parent is
#    Bishop, a Man's only listed parent is Pawn). zombie_target() picks the
#    single highest-value listed parent and lands on its FULL-size form (not
#    demoted further) -- e.g. Bishop+Rook (Queen, Empress, or Royal Queen
#    once King is excluded) goes back to a full Rook, since Rook outvalues
#    Bishop. A tie (equal-value parents, e.g. Bishop+Knight -> Archbishop)
#    picks randomly between them. Anything missing from BOTH tables (already
#    diminished, or genuinely unmapped -- Giraffe, Alfil, Dabbaba, the shogi
#    generals, bare Ferz/Camel/Zebra: none of these have an in-game
#    diminished sibling or a tracked parent pair) bottoms out at Short Pawn.
# Everything here is audited against the full Piece_Type_ENUMs list -- not
# just what's currently reachable through the shop -- so a piece that isn't
# player-placeable TODAY (Wildebeest, Buffalo, Dabbabarider, Empress) still
# resolves correctly the day something makes it reachable.
const ZOMBIE_DEMOTE = {
	Piece_Type_ENUMs.ROOK: Piece_Type_ENUMs.SHORTROOK,
	Piece_Type_ENUMs.BISHOP: Piece_Type_ENUMs.SHORTBISHOP,
	Piece_Type_ENUMs.KNIGHT: Piece_Type_ENUMs.MULE,
	Piece_Type_ENUMs.KNIGHTRIDER: Piece_Type_ENUMs.MULE,
	Piece_Type_ENUMs.PAWN: Piece_Type_ENUMs.SHORTPAWN,
	Piece_Type_ENUMs.DABBABARIDER: Piece_Type_ENUMs.DABBABA,
}
const ZOMBIE_COMPOUND_PARENTS = {
	Piece_Type_ENUMs.QUEEN: [Piece_Type_ENUMs.BISHOP, Piece_Type_ENUMs.ROOK],
	Piece_Type_ENUMs.EMPRESS: [Piece_Type_ENUMs.BISHOP, Piece_Type_ENUMs.ROOK],  # betza "Q" -- mechanically a Queen under a different name
	Piece_Type_ENUMs.ARCHBISHOP: [Piece_Type_ENUMs.BISHOP, Piece_Type_ENUMs.KNIGHT],
	Piece_Type_ENUMs.CHANCELLOR: [Piece_Type_ENUMs.ROOK, Piece_Type_ENUMs.KNIGHT],
	Piece_Type_ENUMs.AMAZON: [Piece_Type_ENUMs.BISHOP, Piece_Type_ENUMs.ROOK, Piece_Type_ENUMs.KNIGHT],
	Piece_Type_ENUMs.WILDEBEEST: [Piece_Type_ENUMs.KNIGHT, Piece_Type_ENUMs.CAMEL],
	Piece_Type_ENUMs.BUFFALO: [Piece_Type_ENUMs.KNIGHT, Piece_Type_ENUMs.CAMEL, Piece_Type_ENUMs.ZEBRA],
	# King component dropped from every one of these -- never a legal target.
	Piece_Type_ENUMs.MAN: [Piece_Type_ENUMs.PAWN],
	Piece_Type_ENUMs.ROYALBISHOP: [Piece_Type_ENUMs.BISHOP],
	Piece_Type_ENUMs.ROYALROOK: [Piece_Type_ENUMs.ROOK],
	Piece_Type_ENUMs.ROYALKNIGHT: [Piece_Type_ENUMs.KNIGHT],
	Piece_Type_ENUMs.ROYALQUEEN: [Piece_Type_ENUMs.BISHOP, Piece_Type_ENUMs.ROOK],
}

func zombie_target(piece_type):
	if ZOMBIE_DEMOTE.has(piece_type):
		return ZOMBIE_DEMOTE[piece_type]
	if ZOMBIE_COMPOUND_PARENTS.has(piece_type):
		var parents = ZOMBIE_COMPOUND_PARENTS[piece_type]
		var best_value = -1
		for p in parents:
			best_value = max(best_value, piece_value(p))
		var tied = parents.filter(func(p): return piece_value(p) == best_value)
		return tied[randi() % tied.size()]
	return Piece_Type_ENUMs.SHORTPAWN  # already short, or genuinely unmapped -- bottom rung


# "Clipped Wings" effect support: strip a compound piece down to the single
# highest-value movement identity it's built from (e.g. Queen -> Rook, since
# Rook(5) outvalues Bishop(3); a tie, e.g. Archbishop's Bishop/Knight both at
# 3, picks randomly between them) -- the SAME highest-value-parent /
# random-tie-break rule zombie_target() already uses above, reusing
# ZOMBIE_COMPOUND_PARENTS rather than a second table. Deliberately NOT the
# same function: zombie_target()'s "genuinely unmapped -> Short Pawn" bottom
# rung is specific to a captured zombie piece having to land SOMEWHERE --
# here, a piece that isn't a listed compound is simply not a "multi piece"
# and is left alone (a Rook, Pawn, or Prince comes back unchanged, not
# demoted). Royal pieces are excluded outright even though a couple appear in
# ZOMBIE_COMPOUND_PARENTS (for zombie-ladder completeness) -- stripping a
# Royal Queen down to a plain Rook would silently delete the player's own
# royalty mid-run, not just weaken a piece.
func simplify_target(piece_type):
	if PIECE_REGISTRY.get(piece_type, {}).get("royal", false):
		return piece_type
	if not ZOMBIE_COMPOUND_PARENTS.has(piece_type):
		return piece_type
	var parents = ZOMBIE_COMPOUND_PARENTS[piece_type]
	var best_value = -1
	for p in parents:
		best_value = max(best_value, piece_value(p))
	var tied = parents.filter(func(p): return piece_value(p) == best_value)
	return tied[randi() % tied.size()]

# Flip to true for the full [uci]/[movegen]/[board_dump]/[game_over]/etc. trace
# that was used to hunt the FEN-corruption bug -- very noisy, off by default.
var debug_logging = true

func dprint(msg):
	if debug_logging:
		print(msg)


# --- Relics ---
# A relic is a run-wide passive, owned once (RunState.relics). Effects are read at
# the relevant hook (economy in board.gd, war_chest in RunState.advance).
const RELICS = {
	"merchants_scale":     {"name": "Merchant's Scale",     "desc": "+50% gold from wins",              "cost": 60},
	"bloodstone":          {"name": "Bloodstone",           "desc": "+2 gold per capture",              "cost": 50},
	"glassblower":         {"name": "Glassblower's Gloves", "desc": "Glass pieces never break",         "cost": 70},
	"war_chest":           {"name": "War Chest",            "desc": "+15 gold each floor",              "cost": 55},
	# Board/rule-level passives (not piece-specific) -- applied every battle
	# via RunState._apply_relic_battle_effects(), reusing flags board.gd
	# already has rather than inventing new mechanics.
	"siege_breaker":       {"name": "Siege Breaker",        "desc": "Enemy can never castle",           "cost": 50},
	"checkmate_insurance": {"name": "Checkmate Insurance",  "desc": "Draws count as your win",          "cost": 80},
	"confusion_tactics":   {"name": "Confusion Tactics",    "desc": "Enemy starts king/queen swapped",  "cost": 45},
	# Consumable, not a passive: fires exactly once (RunState.lose_piece()),
	# then removes itself from RunState.relics for good -- "one and done," not
	# a recurring per-floor freebie. Cheaper than the always-on relics above
	# for exactly that reason.
	"insurance_policy":    {"name": "Insurance Policy",     "desc": "The next piece you'd permanently lose is saved instead. Used up the moment it triggers.", "cost": 60},
	# Read directly by board_container.gd at battle setup (board.undo_charges_remaining),
	# not through RunState._apply_relic_battle_effects() like the board-flag relics
	# above -- this isn't a @export board.gd flag GameModes.apply_config knows about,
	# it's board_container's own per-battle setup concern.
	"mulligan":            {"name": "Mulligan",             "desc": "+1 Undo per battle (vs. the computer)", "cost": 40},
	# Shop-side: one free reroll per floor (shop.gd, RunState.dice_used_floor).
	"loaded_dice":         {"name": "Loaded Dice",          "desc": "One free shop reroll each floor",  "cost": 45},
	# Win-reward relics, read in board._award_win_once().
	"crown_jewels":        {"name": "Crown Jewels",         "desc": "+25 gold for every royal piece you finish a won battle with", "cost": 55},
	"executioner":         {"name": "Executioner",          "desc": "Checkmating with a pawn pays triple win gold", "cost": 40},
	# Read in RunState.advance() (runs once per won battle).
	"field_medic":         {"name": "Field Medic",          "desc": "After each win, one lost piece slot comes back as a Short Pawn", "cost": 65},
	# board.opening_book_moves, via RunState._apply_relic_battle_effects().
	"opening_book":        {"name": "Opening Book",         "desc": "You make 2 moves before the enemy's first turn", "cost": 75},
	# Read in RunState.apply_effect().
	"cursebreaker":        {"name": "Cursebreaker",         "desc": "Each floor curse has a 50% chance to fizzle", "cost": 60},
	# board._award_capture(); the count is per battle (board._gravedigger_count).
	"gravedigger":         {"name": "Gravedigger",          "desc": "Each capture pays +1 more gold than the last (resets each floor)", "cost": 55},
	# board_container._init_engine(), subtracted before the UCI_Elo clamp.
	"sleeping_draught":    {"name": "Sleeping Draught",     "desc": "The computer plays 100 Elo weaker", "cost": 70},
}


# --- Floor effects (Chezzard's wheel) ---
# One is rolled before every run battle after the first floor (curse_wheel.gd)
# and lasts that battle only. RunState.wheel_slices() picks which are on the
# wheel, RunState.apply_effect() mutates the battle config. "kind" is curse,
# blessing or none (sets the colour, and Cursebreaker only fizzles curses).
const EFFECTS = {
	"chess960":      {"kind": "curse", "name": "Fischer's Gambit", "desc": "The enemy's back rank is shuffled, Chess960-style."},
	"cold_comfort":  {"kind": "curse", "name": "Cold Comfort", "desc": "Draws count as a loss, even with Checkmate Insurance."},
	"hollow_crown":  {"kind": "curse", "name": "Hollow Crown", "desc": "Every 3 turns one of your movable pieces is marked. Move it in time, or it shatters for good."},
	"reversed_siege":{"kind": "curse", "name": "Reversed Siege", "desc": "You can't castle this battle."},
	"mirror_match":  {"kind": "curse", "name": "Mirror Match", "desc": "Your king and queen start swapped, and you can't castle."},
	# Globals.simplify_target(): same highest-value / random-tie-break rule as
	# the zombie demotion ladder.
	"clipped_wings": {"kind": "curse", "name": "Clipped Wings", "desc": "Your compound pieces (Queen, Archbishop, Amazon...) are stripped to their single strongest movement for this battle."},
	"hexed":         {"kind": "curse", "name": "Hexed", "desc": "Two of your pieces get a random downgrade for this battle.", "count": 2},
	"tax_collector": {"kind": "curse", "name": "Tax Collector", "desc": "Your captures pay no gold this battle."},
	"sharp_mind":    {"kind": "curse", "name": "Sharp Mind", "desc": "The computer plays 200 Elo stronger.", "elo": 200},
	"no_takebacks":  {"kind": "curse", "name": "No Takebacks", "desc": "You can't undo this battle."},
	# Both enemy kings must be kept safe, so trapping either one wins.
	"twin_crown":    {"kind": "blessing", "name": "Twin Crown", "desc": "The enemy has two kings, and checkmating either one wins."},
	"gold_rush":     {"kind": "blessing", "name": "Gold Rush", "desc": "Your captures pay double gold this battle."},
	"mercy":         {"kind": "none", "name": "Mercy", "desc": "Nothing happens. A normal battle."},
}

# --- Run enemies ---
# One themed enemy per floor, each with its own rules. "mode" is the GameModes
# entry whose rules and army it brings; RunState.enemy_battle() swaps your run
# army in and adapts the rules to it. Floor 1 is always the Hamlet King, the
# last floor is always Chezzard, and the rest are drawn from the others.
const ENEMIES = {
	"hamlet_king":   {"mode": "hamlet_king",    "name": "Hamlet King", "desc": "A minor lord with an army as small as yours."},
	"duelist":       {"mode": "three_check",    "name": "The Duelist", "desc": "Three checks win. That goes for both of you."},
	"mountain_king": {"mode": "koth",           "name": "Mountain King", "desc": "Whoever walks their king onto one of the four center squares wins."},
	"goblin_horde":  {"mode": "horde",          "name": "Goblin Horde", "desc": "24 pawns and no king. Capture every last one."},
	"rat_king":      {"mode": "lopsided_kings", "name": "Rat King", "desc": "Three kings. A checkmated king turns to stone, so you have to mate them all."},
	"medusa":        {"mode": "petrified",      "name": "Medusa", "desc": "Any piece that captures turns to stone. Only kings and pawns are immune."},
	"hydra":         {"mode": "head_of_snake",  "name": "Hydra", "desc": "Checkmate its king and the next piece takes the crown. Pawns can't wear it."},
	"bomber":        {"mode": "bomber",         "name": "The Bomber", "desc": "Every capture explodes, taking everything next to it except pawns."},
	"necromancer":   {"mode": "necromancer",    "name": "The Necromancer", "desc": "Whatever he captures, he can drop back on the board as his own."},
	"chezzard":      {"mode": "standard",       "name": "Chezzard", "desc": "He never stops changing his army. After every second move he casts a spell on his own side."},
}

# --- Chezzard's spells ---
# One is cast after every SPELL_EVERY-th move he makes (board._cast_spell()),
# picked by weight.
# "gain" = how much stronger ([min, max] in piece_value) the new piece is than
# the old one. All the tuning for the final fight is here.
const SPELL_EVERY = 2
const SPELLS = {
	"upgrade":   {"weight": 25, "gain": [1, 3]},
	"transmute": {"weight": 30, "gain": [-1, 1]},
	"swap":      {"weight": 25},
	"summon":    {"weight": 10},
	"backfire":  {"weight": 10, "gain": [-5, -2]},
}

# What his pieces can turn into (anything here needs sprites and a value above).
const SPELL_PIECES = [
	Piece_Type_ENUMs.KNIGHT, Piece_Type_ENUMs.BISHOP, Piece_Type_ENUMs.ROOK, Piece_Type_ENUMs.QUEEN,
	Piece_Type_ENUMs.MULE, Piece_Type_ENUMs.MAN, Piece_Type_ENUMs.CAMEL, Piece_Type_ENUMs.GIRAFFE,
	Piece_Type_ENUMs.SHORTROOK, Piece_Type_ENUMs.SHORTBISHOP, Piece_Type_ENUMs.PRINCESS, Piece_Type_ENUMs.KNIGHTRIDER,
	Piece_Type_ENUMs.ARCHBISHOP, Piece_Type_ENUMs.CHANCELLOR, Piece_Type_ENUMs.AMAZON,
]


# What Hexed can put on a piece: downgrades that hurt without removing it.
const HEXES = ["racist", "time1", "slippery", "slow_starter", "metronome", "chained", "pacifist", "rusted"]


# --- AI difficulty (Elo) tiers ---
# A run picks one tier (RunState.difficulty_tier); RunState.floor_elo()
# linearly ramps "start" -> "end" across the run's floors, then layers a FRESH
# +/-100 random roll on top EVERY floor (not one offset fixed for the whole
# run). Fairy-Stockfish's own UCI_Elo option floors at 500 and ceils at 2850
# (confirmed in native/Fairy-Stockfish/src/ucioption.cpp: Option(1350, 500,
# 2850)) -- a target below 500 (e.g. Beginner's early floors) is still
# computed and can still be displayed as-is, but gets clamped only at the
# point it's actually sent to the engine (RunState.elo_to_uci_elo()), so
# Beginner's nominal "300" realistically plays its first couple of floors at
# the engine's real floor of 500.
# Elite is deliberately flat (start == end): picking the top preset means
# you're at the ceiling from floor 1, nowhere further to ramp to within the
# ladder -- going past 2000 is a manual-mode-only choice.
const ELO_TIERS = {
	"beginner":     {"name": "Beginner",     "start": 300,  "end": 600},
	"intermediate": {"name": "Intermediate", "start": 600,  "end": 1000},
	"advanced":     {"name": "Advanced",     "start": 1000, "end": 1500},
	"master":       {"name": "Master",       "start": 1500, "end": 2000},
	"elite":        {"name": "Elite",        "start": 2000, "end": 2000},
}

# Manual mode (the 6th selection, RunState.difficulty_tier == "manual") has no
# table entry above -- its start is derived from the player's chosen ceiling
# (RunState.manual_elo) instead of a fixed pair, same ramp-then-jitter shape
# as every preset tier. 400 is a flat, easily-retuned constant, picked to
# land roughly where a manually-chosen example run already described itself
# starting (target 2500 -> starts around 2100-2200).
const MANUAL_ELO_SPAN = 400


# --- Piece transformations ---
# Deckbuilder-style shop cards: you buy a card (a material, a modifier, a
# movement add-on, or "Big") at a flat price, THEN pick which of your own
# pieces to drop it on for free -- placement never costs extra regardless of
# target. See shop.gd for the buy-then-target-pick flow.

# "Big": removes the "short"/diminished restriction -- one fixed full-
# strength target each. Only short pieces belong here; KNIGHT is already
# full-strength, so it's deliberately NOT a Big target (no de-limiting to do).
const BIG_UPGRADES = {
	Piece_Type_ENUMs.SHORTROOK: Piece_Type_ENUMs.ROOK,
	Piece_Type_ENUMs.SHORTBISHOP: Piece_Type_ENUMs.BISHOP,
	Piece_Type_ENUMs.SHORTPAWN: Piece_Type_ENUMs.PAWN,
	Piece_Type_ENUMs.MULE: Piece_Type_ENUMs.KNIGHT,
	Piece_Type_ENUMs.PRINCESS: Piece_Type_ENUMs.QUEEN,
	# PRINCE is orthogonal-only (Wazir) and never castles. KING is the native
	# "kind": "standard" royal type, so this grants diagonal movement AND real
	# castling in one upgrade (board.gd's castling tracking only recognizes
	# literal KING).
	Piece_Type_ENUMs.PRINCE: Piece_Type_ENUMs.KING,
}

# Movement-compound cards: bolt an additional movement type onto a piece that
# doesn't already have it. Keyed by the movement being added, then by the
# piece type it can legally land on -> the resulting (already-registered,
# no new art/betza needed) piece type. Deliberately NOT exhaustive beyond
# this: e.g. adding any of these onto a PAWN (other than "king", below)
# needs a genuinely synthesized custom piece, not a lookup entry, and isn't
# supported by this system yet.
const MOVEMENT_UPGRADES = {
	"knight": {
		Piece_Type_ENUMs.BISHOP: Piece_Type_ENUMs.ARCHBISHOP,
		Piece_Type_ENUMs.ROOK: Piece_Type_ENUMs.CHANCELLOR,
		Piece_Type_ENUMs.QUEEN: Piece_Type_ENUMs.AMAZON,
		Piece_Type_ENUMs.PRINCE: Piece_Type_ENUMs.ROYALKNIGHT,
		# Symmetric with "king" table's KNIGHT entry below -- same destination,
		# starting from the other piece.
		Piece_Type_ENUMs.KING: Piece_Type_ENUMs.ROYALKNIGHT,
		# Second tier: a piece that already has two of the three (bishop+
		# knight, or rook+knight) picks up the third component, completing
		# queen+knight = Amazon either way. Lets a Knight genuinely stack
		# (e.g. Bishop Movement then Rook Movement reaches Amazon via
		# Archbishop, same as going straight there with Queen Movement).
		Piece_Type_ENUMs.CHANCELLOR: Piece_Type_ENUMs.AMAZON,
		# Unlike every other entry in this table, a Pawn has no sliding/leaping
		# identity for a knight's leap to union with -- this is a straight
		# replacement, not a movement-set simplification. Full Pawn only;
		# Short Pawn needs Big first, same as every other short piece.
		Piece_Type_ENUMs.PAWN: Piece_Type_ENUMs.KNIGHT,
	},
	"bishop": {
		Piece_Type_ENUMs.PRINCE: Piece_Type_ENUMs.ROYALBISHOP,
		# Symmetric with "king" table's BISHOP entry below.
		Piece_Type_ENUMs.KING: Piece_Type_ENUMs.ROYALBISHOP,
		Piece_Type_ENUMs.ROOK: Piece_Type_ENUMs.QUEEN,
		# Symmetric with "knight"'s BISHOP entry above -- same destination,
		# starting from the other piece. This is specifically the gap that
		# blocked adding Bishop/Rook to an already-Double Knight.
		Piece_Type_ENUMs.KNIGHT: Piece_Type_ENUMs.ARCHBISHOP,
		Piece_Type_ENUMs.CHANCELLOR: Piece_Type_ENUMs.AMAZON,
		Piece_Type_ENUMs.ROYALROOK: Piece_Type_ENUMs.ROYALQUEEN,
		# Short Bishop's "B3" is a strict subset of full Bishop's "B" -- same
		# family, so this also works as a Big shortcut for this one piece.
		# Mule doesn't get the equivalent treatment under "knight": Mule's
		# actual movement (F, one-step diagonal) has nothing to do with a
		# knight's leap -- it only occupies that slot by layout convention,
		# not by any real movement relationship.
		Piece_Type_ENUMs.SHORTBISHOP: Piece_Type_ENUMs.BISHOP,
		# Straight replacement, not a subset simplification -- see "knight"'s
		# PAWN entry above. Full Pawn only.
		Piece_Type_ENUMs.PAWN: Piece_Type_ENUMs.BISHOP,
	},
	"rook": {
		Piece_Type_ENUMs.PRINCE: Piece_Type_ENUMs.ROYALROOK,
		# Symmetric with "king" table's ROOK entry below.
		Piece_Type_ENUMs.KING: Piece_Type_ENUMs.ROYALROOK,
		Piece_Type_ENUMs.BISHOP: Piece_Type_ENUMs.QUEEN,
		Piece_Type_ENUMs.KNIGHT: Piece_Type_ENUMs.CHANCELLOR,
		Piece_Type_ENUMs.ARCHBISHOP: Piece_Type_ENUMs.AMAZON,
		Piece_Type_ENUMs.ROYALBISHOP: Piece_Type_ENUMs.ROYALQUEEN,
		# Same reasoning as Short Bishop above: "R4" is a strict subset of "R".
		Piece_Type_ENUMs.SHORTROOK: Piece_Type_ENUMs.ROOK,
		# Straight replacement, not a subset simplification -- see "knight"'s
		# PAWN entry above. Full Pawn only.
		Piece_Type_ENUMs.PAWN: Piece_Type_ENUMs.ROOK,
	},
	# King-step (one square any direction) added to a pawn's forward-only
	# step/capture strictly subsumes it -- the union simplifies to exactly
	# "WF", which is Man's actual betza already. Same union logic gives
	# Royal Knight/Bishop/Rook/Queen from the other direction (knight/bishop/
	# rook/queen + king-step) as Prince's own +knight/+bishop/+rook/+queen
	# entries do -- two paths to the same piece, depending which one you're
	# upgrading.
	"king": {
		Piece_Type_ENUMs.PAWN: Piece_Type_ENUMs.MAN,
		Piece_Type_ENUMs.KNIGHT: Piece_Type_ENUMs.ROYALKNIGHT,
		Piece_Type_ENUMs.BISHOP: Piece_Type_ENUMs.ROYALBISHOP,
		Piece_Type_ENUMs.ROOK: Piece_Type_ENUMs.ROYALROOK,
		Piece_Type_ENUMs.QUEEN: Piece_Type_ENUMs.ROYALQUEEN,
	},
	# Bishop/Rook landing on Queen here overlaps with what the "bishop"/
	# "rook" cards above already do for those same pieces -- that's fine,
	# multiple cards are allowed to reach the same result on the same piece.
	"queen": {
		Piece_Type_ENUMs.KNIGHT: Piece_Type_ENUMs.AMAZON,
		Piece_Type_ENUMs.BISHOP: Piece_Type_ENUMs.QUEEN,
		Piece_Type_ENUMs.ROOK: Piece_Type_ENUMs.QUEEN,
		Piece_Type_ENUMs.PRINCE: Piece_Type_ENUMs.ROYALQUEEN,
		# Symmetric with "king" table's QUEEN entry above.
		Piece_Type_ENUMs.KING: Piece_Type_ENUMs.ROYALQUEEN,
		# Straight replacement, not a subset simplification -- see "knight"'s
		# PAWN entry above. Full Pawn only.
		Piece_Type_ENUMs.PAWN: Piece_Type_ENUMs.QUEEN,
	},
}

func get_fen_string_from_enum(value, white):
	var fen_char
	if _active_enum_to_char.has(value):
		fen_char = _active_enum_to_char[value]
	elif PIECE_REGISTRY.has(value):
		fen_char = PIECE_REGISTRY[value]["fen"]
	else:
		print("get fen string from enum error, returned *")
		return "*"
	if white:
		return fen_char.to_upper()
	return fen_char
