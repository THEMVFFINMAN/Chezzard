extends StaticBody2D

const IRON_MATERIAL = preload("res://Assets/iron_material.tres")

var white = true
var piece_type
var has_mouse = false
var chess_position = ""
var picked_up = false

var default_location = Vector2.ZERO

var previous_chess_position = ""

var SPEED = 50

var activated = false

var board

var dead = false

var promotion_piece = ""
var select_promotion_piece = false

# Material flag (e.g. "gold", "glass", "blood"); "" = plain. Drives the recolor
# shader and (later) the economy/risk effects in Globals.MATERIAL_EFFECTS.
# (Named piece_material to avoid CanvasItem's built-in "material" property.)
var piece_material = ""

# Modifier rule tags (e.g. "racist", "time1", "double") — separate from material,
# can stack. See Globals.MODIFIERS. Mechanics are WIP; this records the flags.
var piece_modifiers = []

# Ply count (board.moves.size()) at/after which a timed piece may move again.
var cooldown_until = 0

# Metronome modifier only: alternates every time board.apply_modifier_filters()
# processes this piece's own side's turn (true = resting this turn).
var metronome_resting = false

# The square this piece started the battle on — its slot in the run army.
var origin = ""

# Brittle curse stage, set/cleared by board.gd (0 = not targeted, 1 = mild
# warning, 2 = severe warning, about to shatter). Placeholder ring art until
# there's real iconography for this.
var brittle_stage = 0

# Per-battle modifier state, set/cleared by board.gd.
var swap_used = false          # Swap: its one swap this battle is spent
var avenge_ready = false       # Avenger: a friendly died, its next move earns a bonus move
var recall_used = false        # Recall: its one jump home this battle is spent
var sanctuary_used = false     # Sanctuary: its one protected turn this battle is spent
var sanctuary_active = false   # Sanctuary: uncapturable for the current enemy turn
var enchanted = false          # Chezzard's latest spin touched this piece
var stone_left = 0             # Medusa: turn changes until this statue wakes up (0 = not one that will)
var stone_of = 0               # ...and the piece type it goes back to
var trick_left = 0             # Chezzard's wheel: turns until this clone/block goes, or this borrowed piece returns
var trick = {}                 # ...and what a borrowed piece gets back then (chezzard_wheel.gd)
var frenzy_used = false        # Berserker: its one bonus move this battle is spent
var just_captured = false      # Duelist: captured on the turn being played
var moved = false              # Stubborn: has it left its starting square yet
var coward_used = false        # Coward, Decoy, Trampler, Grudge: once per battle each
var decoy_used = false
var trample_used = false
var grudge_used = false
var wimp_count = 0             # Wimp: consecutive own turns started under attack

func delete_self():
	dead = true
	global_position= Vector2(-200, -200)
	if self not in get_parent().captured_pieces:
		get_parent().captured_pieces.append(self)

var legal_moves = []

func add_promotion_piece(piece):
	if piece not in promotion_piece:
		promotion_piece += piece
	select_promotion_piece = true


func add_legal_move(legal_move):
	if legal_move not in legal_moves:
		if !board.check_wall(legal_move):
			legal_moves.append(legal_move)


func initialize(is_white, piece_sprite, chess_location, _piece_type, _global_position):
	white = is_white
	piece_type = _piece_type
	chess_position = chess_location
	get_node("Sprite2D").play(piece_sprite)
	global_position = _global_position
	if is_white:
		add_to_group("white_pieces")
	else:
		add_to_group("black_pieces")

func _ready():
	board = get_parent()
	mouse_entered.connect(_on_mouse_entered)
	mouse_exited.connect(_on_mouse_exited)
	# Hide leftover debug overlays.
	get_node("Label").visible = false
	get_node("Label2").visible = false
	# Draw modifier overlays (cooldown badge / racist bar) on top of the sprite.
	get_node("Sprite2D").show_behind_parent = true
	# Apply the recolor shader for this piece's material (iron pieces get it via
	# their type even without an explicit material flag set).
	_apply_material_visual()

# Picks the right recolor ShaderMaterial: an explicit material flag wins,
# otherwise iron pieces fall back to the iron material.
func _apply_material_visual():
	if piece_material != "" and Globals.MATERIALS.has(piece_material):
		get_node("Sprite2D").material = Globals.MATERIALS[piece_material]
	elif Globals.is_iron(piece_type):
		get_node("Sprite2D").material = IRON_MATERIAL

# Runtime hook (upgrades / tests): set a piece's material and refresh its look.
func apply_material(new_material):
	piece_material = new_material
	_apply_material_visual()

# Set the piece's modifier tags (accepts a single name or a list).
func apply_modifiers(mods):
	piece_modifiers = mods.duplicate() if mods is Array else [mods]

func has_modifier(modifier_name):
	return modifier_name in piece_modifiers


# --- Modifier overlays (rough placeholders; redrawn each turn by the board) ---
func _draw():
	# Royal glow: a soft gold ring behind/around any piece that's actually
	# royal (King, Prince, Pseudoking, and the Royal Knight/Bishop/Rook/Queen
	# compounds) -- without this there's no way to tell "a Bishop with King
	# Movement on it" (now genuinely royal) apart from a plain stat-boosted
	# piece just by looking at the board. Placeholder until there's real art.
	if Globals.PIECE_REGISTRY.get(piece_type, {}).get("royal", false):
		draw_arc(Vector2.ZERO, 17.0, 0.0, TAU, 32, Color(1, 0.85, 0.2, 0.9), 2.5)
	# Turns left, top left: a locked piece, a statue, or something Chezzard's wheel did.
	var left = trick_left
	if stone_left > 0:
		left = int((stone_left + 1) / 2)
	elif _cooldown_turns() > 0:
		left = _cooldown_turns()
	if left > 0:
		_draw_badge(Vector2(-12, -12), str(left))
	# Traits: good ones down the right side, curses along the left, in their kind's
	# colour. Placeholder letters until there's art.
	var good = 0
	var bad = 0
	for id in piece_modifiers:
		var letter = _badge_text(id)
		if letter == "":
			continue
		var kind = Globals.trait_kind(id)
		var spot
		if kind == "curse":
			spot = CURSE_SPOTS[mini(bad, CURSE_SPOTS.size() - 1)]
			bad += 1
		else:
			spot = TRAIT_SPOTS[mini(good, TRAIT_SPOTS.size() - 1)]
			good += 1
		_draw_badge(spot, letter, Globals.TRAIT_COLORS[kind])
	# Racist: two bars under the piece, in the colour it can move on.
	if has_modifier("racist"):
		var bar = Color(0.95, 0.95, 0.95) if _racist_light() else Color(0.12, 0.12, 0.12)
		draw_rect(Rect2(-8, 13, 16, 2), bar)
		draw_rect(Rect2(-8, 16, 16, 2), bar)
	if has_modifier("avenger") and avenge_ready:
		draw_arc(Vector2.ZERO, 16.0, 0.0, TAU, 32, Color(1, 0.45, 0.1, 1), 3.0)
	if enchanted:
		draw_arc(Vector2.ZERO, 16.0, 0.0, TAU, 32, Color(0.75, 0.3, 1, 1), 3.0)
	# Sanctuary active this enemy turn: a cyan ring. Wimp one scare from
	# fleeing: a pale blue ring.
	if sanctuary_active:
		draw_arc(Vector2.ZERO, 16.0, 0.0, TAU, 32, Color(0.2, 0.9, 1, 1), 3.0)
	elif wimp_count >= 1:
		draw_arc(Vector2.ZERO, 15.0, 0.0, TAU, 32, Color(0.6, 0.75, 1, 1), 2.0)
	# Brittle curse: a warning ring, amber (1 turn left) then red and thicker
	# (last chance before it shatters). Placeholder until there's real art.
	if brittle_stage == 1:
		draw_arc(Vector2.ZERO, 15.0, 0.0, TAU, 32, Color(1, 0.7, 0, 1), 2.0)
	elif brittle_stage == 2:
		draw_arc(Vector2.ZERO, 15.0, 0.0, TAU, 32, Color(1, 0.1, 0.1, 1), 3.0)

const TRAIT_SPOTS = [Vector2(12, 12), Vector2(12, -12), Vector2(12, 0), Vector2(0, 14)]
const CURSE_SPOTS = [Vector2(-12, 12), Vector2(-12, 0)]
const BADGES = {
	"double": "2", "vampiric": "V", "avenger": "J", "berserker": "!", "duelist": "D", "swap": "T", "recall": "B",
	"mimic": "m", "true_mimic": "&", "phoenix": "R", "zombie": "Z", "martyr": "X", "sanctuary": "H", "bodyguard": "G",
	"inspire": "I", "giant_slayer": "^", "nest_egg": "E", "pathfinder": "F", "heirloom": "L", "lone_wolf": "1",
	"gambler": "?", "twin": "=", "headhunter": "K", "herald": "+",
	"thick_skin": "#", "buddy_system": "b", "stubborn": "u", "last_words": "W", "coward": "c", "decoy": "d",
	"bully": "U", "trampler": "Y", "grudge": "g",
	"petrify": "P", "atomic": "A", "slippery": "S", "metronome": "M", "chained": "C", "pacifist": "N",
	"cursed_gold": "$", "rusted": "r", "wimp": "w", "traitor": "t", "time1": "1", "time2": "2", "slow_starter": "s",
}

# "" = nothing to show: racist has its own bars, and once-a-battle ones go when used.
func _badge_text(id):
	match id:
		"veteran":
			return str(RunState.veteran_kills.get(origin, 0))
		"apprentice":
			return str(RunState.apprentice_captures.get(origin, 0))
		"swap":
			return "" if swap_used else "T"
		"recall":
			return "" if recall_used else "B"
		"sanctuary":
			return "" if sanctuary_used else "H"
		"stubborn":
			return "" if moved else "u"
		"coward":
			return "" if coward_used else "c"
		"decoy":
			return "" if decoy_used else "d"
		"trampler":
			return "" if trample_used else "Y"
		"grudge":
			return "" if grudge_used else "g"
	return BADGES.get(id, "")

# A small badge: black text in a coloured circle with a black outline.
func _draw_badge(c, text, color = Color(1, 1, 1)):
	draw_circle(c, 6.0, color)
	draw_arc(c, 6.0, 0.0, TAU, 24, Color(0, 0, 0), 1.5)
	draw_string(ThemeDB.fallback_font, c + Vector2(-3, 4), text,
		HORIZONTAL_ALIGNMENT_LEFT, -1, 11, Color(0, 0, 0))

func _cooldown_turns():
	if board == null:
		return 0
	var remaining = cooldown_until - board.moves.size()
	return int((remaining + 1) / 2) if remaining > 0 else 0

func _is_jumper():
	var E = Globals.Piece_Type_ENUMs
	return piece_type in [E.KNIGHT, E.CAMEL, E.ZEBRA, E.ALFIL, E.DABBABA, E.GIRAFFE, E.WILDEBEEST, E.BUFFALO, E.KNIGHTRIDER]

func _racist_light():
	if board == null:
		return true
	return board._square_color(chess_position) == 0

# Called every frame. 'delta' is the elapsed time since the previous frame.
func _process(_delta: float) -> void:

	# Slippery pieces never have legal_moves (see board.apply_modifier_filters),
	# so the normal pickup/drag branch below never fires for them -- a fresh
	# click instead offers to spend the whole turn uprighting it.
	if has_mouse and Input.is_action_just_pressed("left_click") and !picked_up and has_modifier("slippery"):
		board.prompt_slippery_correction(self)
		return

	if has_mouse and Input.is_action_pressed("left_click") and !picked_up and legal_moves.size() > 0:

		for move in legal_moves:
			board.get_square(move).get_node("CollisionShape2D").disabled = false
			board.get_square(move).get_node("premove").visible = true

		picked_up = true
		activated = true

		default_location = global_position

		z_index = 15

		board.held_piece = self
		board.freeze_pieces()
		board.holding_piece = true

	if picked_up:
		if board.holding_piece:
			global_position = get_global_mouse_position()
		if !Input.is_action_pressed("left_click"):
			# A square that catches a legal drop sets holding_piece to null
			# (and runs board.move). If it's still set, the piece was released
			# on a non-legal square (e.g. its own) — treat it as a cancel.
			var move_made = board.holding_piece == null
			picked_up = false
			z_index = 5
			board.holding_piece = false
			board.last_held_piece = board.held_piece
			board.held_piece = null

			get_node("CollisionShape2D").disabled = true

			if not move_made:
				board.cancel_pickup(self)


func _on_mouse_entered():
	if piece_type == Globals.Piece_Type_ENUMs.WALL:
		return

	has_mouse = true


func _on_mouse_exited():
	if piece_type == Globals.Piece_Type_ENUMs.WALL:
		return

	has_mouse = false
