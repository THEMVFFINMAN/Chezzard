extends Control

# Between-floor shop. Deckbuilder-style: buy a generic upgrade card, THEN
# immediately pick which of your army's pieces to drop it on.
#
# Two completely different UIs depending on RunState.test_mode:
#   - Real run (test_mode false): your army on the left, the shelf on the
#     right -- 2 random cards (rerollable), 2 sealed packs (pick 1 of 3) and a
#     relic. Buying a card lights up the pieces it can go on.
#   - Test Shop (test_mode true): _render_queue_builder lets you pick HOW
#     MANy of each card to test, then _start_board_test shows your actual
#     army as real piece sprites on a real board. Click a piece, confirm
#     yes/no, it applies for free (no gold check -- the whole point is to
#     test every purchase without friction) and moves to the next queued
#     card, until the queue's empty.

const MIN_SQUARE = 28.0
const MAX_SQUARE = 72.0  # piece.tscn's actual clickable area is 64x64 (32x32 shape * 2x scale) -- square must exceed that or adjacent squares overlap and steal clicks
const HUD_HEIGHT = 150.0  # fixed strip at the top reserved for status text, so it can never overlap the board below it
const SHOP_ROWS = 4  # ranks of your side shown in the real shop
const TestBoardStub = preload("res://Scripts/test_board_stub.gd")

@onready var center_container: CenterContainer = $CenterContainer
@onready var gold_label: Label = $CenterContainer/Panel/Margin/VBox/GoldLabel
@onready var floor_label: Label = $CenterContainer/Panel/Margin/VBox/FloorLabel
@onready var offers_box: VBoxContainer = $CenterContainer/Panel/Margin/VBox/Offers
@onready var test_hotseat_btn: Button = $CenterContainer/Panel/Margin/VBox/TestHotseat
@onready var piece_scene = preload("res://Scenes/piece.tscn")

# Every card a run can offer. "value" is the material/modifier name, the
# movement key, or which variant of big/grow_pawn it is. "cost" is flat and
# paid once -- placement never costs extra, whichever piece it lands on. "desc"
# is "[Type] Name (text)"; the card face is split out of it (see _card_text()).
# add_pawn/grow_pawn target empty squares instead of pieces -- see _slots_for().
const CARD_OFFERS = [
	{"kind": "material", "value": "silver", "rarity": "common", "cost": 10, "desc": "[Material] Silver (+50% capture gold)"},
	{"kind": "material", "value": "gold", "rarity": "common", "cost": 20, "desc": "[Material] Gold (+100% capture gold)"},
	{"kind": "material", "value": "diamond", "rarity": "uncommon", "cost": 30, "desc": "[Material] Diamond (+150% capture gold, no downside)"},
	{"kind": "material", "value": "glass", "rarity": "uncommon", "cost": 30, "desc": "[Material] Glass (4x capture gold, 25% break chance)"},
	{"kind": "material", "value": "blood", "rarity": "uncommon", "cost": 40, "desc": "[Material] Blood (5x capture gold, lost for good if it dies)"},
	{"kind": "material", "value": "iron", "rarity": "rare", "cost": 80, "desc": "[Material] Iron (uncapturable, but can't capture; not for royals)"},
	{"kind": "modifier", "value": "veteran", "rarity": "common", "cost": 40, "desc": "[Money Trait] Veteran (+1 capture gold per capture it's made this run)"},
	{"kind": "modifier", "value": "inspire", "rarity": "common", "cost": 40, "desc": "[Money Trait] Inspire (neighbours earn double capture gold)"},
	{"kind": "modifier", "value": "swap", "rarity": "common", "cost": 40, "desc": "[Attack Trait] Swap (once per battle, trade places with a friendly piece)"},
	{"kind": "modifier", "value": "duelist", "rarity": "common", "cost": 40, "desc": "[Attack Trait] Duelist (can only move by capturing, but can't be captured the turn after it does)"},
	{"kind": "modifier", "value": "berserker", "rarity": "common", "cost": 40, "desc": "[Attack Trait] Berserker (must capture if it can, but its first capture each battle earns a bonus move)"},
	{"kind": "modifier", "value": "giant_slayer", "rarity": "common", "cost": 35, "desc": "[Money Trait] Giant Slayer (+4 gold for capturing something worth more than itself)"},
	{"kind": "modifier", "value": "nest_egg", "rarity": "common", "cost": 35, "desc": "[Money Trait] Nest Egg (+8 gold if it's alive when you win)"},
	{"kind": "modifier", "value": "pathfinder", "rarity": "common", "cost": 35, "desc": "[Money Trait] Pathfinder (+15 gold if it's on the enemy half when you win)"},
	{"kind": "modifier", "value": "heirloom", "rarity": "common", "cost": 35, "desc": "[Money Trait] Heirloom (pays you 15 gold whenever it's captured)"},
	{"kind": "modifier", "value": "apprentice", "rarity": "common", "cost": 35, "desc": "[Attack Trait] Apprentice (short piece grows to full size after 3 captures)"},
	{"kind": "modifier", "value": "lone_wolf", "rarity": "common", "cost": 35, "desc": "[Money Trait] Lone Wolf (double gold for captures with no friendly piece next to it)"},
	{"kind": "modifier", "value": "gambler", "rarity": "uncommon", "cost": 45, "desc": "[Money Trait] Gambler (each capture pays either nothing or triple)"},
	{"kind": "modifier", "value": "twin", "rarity": "uncommon", "cost": 60, "desc": "[Money Trait] Twin (pick two pieces: both earn double capture gold while both are alive)"},
	{"kind": "modifier", "value": "headhunter", "rarity": "uncommon", "cost": 50, "desc": "[Money Trait] Headhunter (double gold for captures worth 5 or more)"},
	{"kind": "modifier", "value": "herald", "rarity": "uncommon", "cost": 50, "desc": "[Money Trait] Herald (+3 gold each time it gives check)"},
	{"kind": "modifier", "value": "martyr", "rarity": "uncommon", "cost": 60, "desc": "[Defense Trait] Martyr (if captured, the capturing piece dies too)"},
	{"kind": "modifier", "value": "sanctuary", "rarity": "uncommon", "cost": 60, "desc": "[Defense Trait] Sanctuary (once per battle, can't be captured the turn it's first attacked)"},
	{"kind": "modifier", "value": "recall", "rarity": "uncommon", "cost": 60, "desc": "[Attack Trait] Recall (once per battle, jump back to its starting square)"},
	{"kind": "modifier", "value": "bodyguard", "rarity": "uncommon", "cost": 70, "desc": "[Defense Trait] Bodyguard (uncapturable while next to your king)"},
	{"kind": "modifier", "value": "zombie", "rarity": "uncommon", "cost": 80, "desc": "[Defense Trait] Zombie (demotes a rung instead of dying, if captured)"},
	{"kind": "modifier", "value": "phoenix", "rarity": "uncommon", "cost": 90, "desc": "[Defense Trait] Phoenix (first death each battle, it comes back)"},
	{"kind": "modifier", "value": "mimic", "rarity": "uncommon", "cost": 60, "desc": "[Attack Trait] Mimic (each battle, becomes the first piece it captures until the battle ends)"},
	{"kind": "modifier", "value": "true_mimic", "rarity": "rare", "cost": 120, "desc": "[Attack Trait] True Mimic (permanently becomes the first piece it captures)"},
	{"kind": "modifier", "value": "avenger", "rarity": "rare", "cost": 90, "desc": "[Attack Trait] Avenger (after a friendly piece is captured, its next move earns a bonus move)"},
	{"kind": "modifier", "value": "vampiric", "rarity": "rare", "cost": 100, "desc": "[Attack Trait] Vampiric (capturing grants one bonus move)"},
	{"kind": "modifier", "value": "double", "rarity": "rare", "cost": 120, "desc": "[Attack Trait] Double (move twice)"},
	{"kind": "modifier", "value": "thick_skin", "rarity": "common", "cost": 40, "desc": "[Defense Trait] Thick Skin (pawns can't capture it)"},
	{"kind": "modifier", "value": "stubborn", "rarity": "common", "cost": 40, "desc": "[Defense Trait] Stubborn (can't be captured until it has moved)"},
	{"kind": "modifier", "value": "last_words", "rarity": "common", "cost": 40, "desc": "[Defense Trait] Last Words (whatever captures it is frozen for 2 turns)"},
	{"kind": "modifier", "value": "coward", "rarity": "uncommon", "cost": 50, "desc": "[Defense Trait] Coward (once per battle, if it's attacked when your turn ends, it runs to a safe square)"},
	{"kind": "modifier", "value": "buddy_system", "rarity": "uncommon", "cost": 60, "desc": "[Defense Trait] Buddy System (can't be captured while next to another of your pieces of the same type)"},
	{"kind": "modifier", "value": "decoy", "rarity": "uncommon", "cost": 60, "desc": "[Defense Trait] Decoy (once per battle, when your king is in check, it can swap places with him)"},
	{"kind": "modifier", "value": "trampler", "rarity": "rare", "cost": 100, "desc": "[Attack Trait] Trampler (once per battle, a capture also takes the pawn right behind)"},
	{"kind": "modifier", "value": "bully", "rarity": "rare", "cost": 110, "desc": "[Attack Trait] Bully (enemy pieces it attacks can't capture. Kings still can)"},
	{"kind": "modifier", "value": "grudge", "rarity": "ultra_rare", "cost": 150, "desc": "[Attack Trait] Grudge (once per battle, it can capture whatever took your last piece, from anywhere)"},
	{"kind": "movement", "value": "king", "rarity": "uncommon", "cost": 50, "desc": "[Movement] King (add a one-step royal stride)"},
	{"kind": "movement", "value": "knight", "rarity": "uncommon", "cost": 70, "desc": "[Movement] Knight (add a knight's leap)"},
	{"kind": "movement", "value": "bishop", "rarity": "uncommon", "cost": 70, "desc": "[Movement] Bishop (add diagonal sliding)"},
	{"kind": "movement", "value": "rook", "rarity": "uncommon", "cost": 70, "desc": "[Movement] Rook (add orthogonal sliding)"},
	{"kind": "movement", "value": "queen", "rarity": "rare", "cost": 110, "desc": "[Movement] Queen (add full diagonal+orthogonal sliding)"},
	{"kind": "movement", "value": "rider", "rarity": "uncommon", "cost": 70, "desc": "[Movement] Knightrider (a Knight keeps leaping in a straight line until something's in the way)"},
	{"kind": "movement", "value": "camel", "rarity": "common", "cost": 35, "desc": "[Movement] Camel (Knight, Mule or Pawn becomes a Camel: jumps 3 squares and 1 to the side)"},
	{"kind": "movement", "value": "giraffe", "rarity": "common", "cost": 25, "desc": "[Movement] Giraffe (Knight, Mule or Pawn becomes a Giraffe: jumps 3 squares diagonally)"},
	{"kind": "big", "value": "pawn", "rarity": "common", "cost": 10, "desc": "[Recruit] Big Pawn (Short Pawn becomes a full Pawn)"},
	{"kind": "big", "value": "piece", "rarity": "common", "cost": 30, "desc": "[Recruit] Big (remove a piece's \"short\" restriction)"},
	{"kind": "add_pawn", "value": "", "rarity": "common", "cost": 30, "desc": "[Recruit] Refill Pawn (replace a slot you've lost a piece from)"},
	{"kind": "grow_pawn", "value": "short", "rarity": "common", "cost": 40, "desc": "[Recruit] Grow Short Pawn (add a brand new pawn, one rank ahead)"},
	{"kind": "grow_pawn", "value": "full", "rarity": "uncommon", "cost": 70, "desc": "[Recruit] Grow Pawn (add a brand new full pawn, one rank ahead)"},
	{"kind": "grow_pawn", "value": "giraffe", "rarity": "common", "cost": 45, "desc": "[Recruit] Grow Giraffe (add a brand new Giraffe, one rank ahead)"},
	{"kind": "grow_pawn", "value": "camel", "rarity": "uncommon", "cost": 60, "desc": "[Recruit] Grow Camel (add a brand new Camel, one rank ahead)"},
	{"kind": "grow_pawn", "value": "rider", "rarity": "rare", "cost": 110, "desc": "[Recruit] Grow Knightrider (add a brand new Knightrider, one rank ahead)"},
]

# What each grow_pawn card puts on the board.
const GROW_PIECES = {
	"short": Globals.Piece_Type_ENUMs.SHORTPAWN, "full": Globals.Piece_Type_ENUMs.PAWN,
	"giraffe": Globals.Piece_Type_ENUMs.GIRAFFE, "camel": Globals.Piece_Type_ENUMs.CAMEL,
	"rider": Globals.Piece_Type_ENUMs.KNIGHTRIDER,
}

# --- Shelf tuning (everything here is a starting point for playtesting) ---
const CARD_SLOTS = 2
const PACK_SIZE = 3           # cards revealed per pack; you keep one
const REROLL_COST = 10
const REROLL_STEP = 5         # each reroll in a visit costs this much more
const UNCOMMON_CHANCE = 0.25
const RARE_CHANCE = [0.05, 0.15]  # after floor 1 -> after the second-to-last floor
const ULTRA_RARE_CHANCE = [0.01, 0.03]

# "kinds": which CARD_OFFERS kinds can be inside.
const Progress = preload("res://Scripts/progress.gd")
# Not for sale: what the Marked Cards relic's button places.
const REDEAL = {"kind": "redeal", "value": "redeal", "rarity": "common", "cost": 0,
	"desc": "[Relic] Marked Cards (swap this piece for a random one worth about the same, for good)"}

# Always these two, one of each per shop: what a piece is, and what it's like.
const PACKS = {
	"piece": {"name": "Piece Pack", "kinds": ["movement", "add_pawn", "grow_pawn"], "cost": 45,
		"sub": "New pieces, new moves", "color": Color(0.45, 0.80, 0.55)},
	"trait": {"name": "Trait Pack", "kinds": ["modifier", "material"], "cost": 50,
		"sub": "Money, Attack, Defense", "color": Color(0.60, 0.45, 0.85)},
}

# Cursed deal: a strong upgrade for a fraction of its price, with a downgrade
# (Globals.CURSES) stuck on. Any upgrade here is as likely as any other.
const DEAL_UPGRADES = ["queen", "knight", "bishop", "rook", "rider", "double", "vampiric", "avenger", "phoenix", "bodyguard", "zombie", "martyr"]
const DEAL_PRICE = 0.35

const RARITY_COLORS = {
	"cursed": Color(0.55, 0.85, 0.20),
	"common": Color(0.55, 0.62, 0.72),
	"uncommon": Color(0.35, 0.75, 0.45),
	"rare": Color(0.90, 0.35, 0.35),
	"ultra_rare": Color(1.0, 0.45, 0.95),
	"pack": Color(0.60, 0.45, 0.85),
	"relic": Color(0.95, 0.75, 0.25),
}

# Downgrades: never sold, only listed in the Test Shop queue builder so they
# can be put on a piece and played. Nothing in a real run hands these out yet.
const DOWNGRADE_OFFERS = [
	{"kind": "modifier", "value": "racist",       "cost": 0, "desc": "[Curse] Racist (stuck on its starting square colour)"},
	{"kind": "modifier", "value": "time1",        "cost": 0, "desc": "[Curse] Time 1 (locked 1 turn after moving)"},
	{"kind": "modifier", "value": "time2",        "cost": 0, "desc": "[Curse] Time 2 (locked 2 turns after moving)"},
	{"kind": "modifier", "value": "slippery",     "cost": 0, "desc": "[Curse] Slippery (spend a turn to upright it)"},
	{"kind": "modifier", "value": "petrify",      "cost": 0, "desc": "[Curse] Petrify (turns to a wall after capturing)"},
	{"kind": "modifier", "value": "atomic",       "cost": 0, "desc": "[Curse] Atomic (capturing blows itself + neighbours up)"},
	{"kind": "modifier", "value": "slow_starter", "cost": 0, "desc": "[Curse] Slow Starter (frozen its first 3 turns)"},
	{"kind": "modifier", "value": "metronome",    "cost": 0, "desc": "[Curse] Metronome (rests every other turn)"},
	{"kind": "modifier", "value": "chained",      "cost": 0, "desc": "[Curse] Chained (stays within 3 squares of its start)"},
	{"kind": "modifier", "value": "pacifist",     "cost": 0, "desc": "[Curse] Pacifist (can never capture)"},
	{"kind": "modifier", "value": "cursed_gold",  "cost": 0, "desc": "[Curse] Cursed Gold (no gold for its captures)"},
	{"kind": "modifier", "value": "traitor",      "cost": 0, "desc": "[Curse] Traitor (15% chance a battle starts with it on the enemy side)"},
	{"kind": "modifier", "value": "wimp",         "cost": 0, "desc": "[Curse] Wimp (flees if attacked at the start of 2 of your turns in a row)"},
	{"kind": "modifier", "value": "rusted",       "cost": 0, "desc": "[Curse] Rusted (25% chance a move fails and the turn is lost)"},
]

# Everything the Test Shop queue builder lists: real cards, then downgrades.
func _test_cards() -> Array:
	return CARD_OFFERS + DOWNGRADE_OFFERS

# --- Real-run shelf state (one shop visit) ---
var _cards := []           # CARD_OFFERS entries, null once bought
var _deal = null           # the cursed deal: a CARD_OFFERS entry plus "curse", null once bought
var _packs := []           # PACKS keys, null once opened
var _news := ""             # unlocked since the last shop
var _relic = null          # Globals.RELICS id, or null
var _rerolls := 0          # paid rerolls this visit
var _open_pack := []       # revealed cards while a pack is open (already paid for)
var _open_pack_name := ""
var _placing = null        # the card waiting for a target, or null
var _placing_slot := -1    # its index in _cards, FROM_PACK or IN_STOCK
const FROM_PACK = -1       # already paid for
const CURSED_DEAL = -3     # the cursed deal
const IN_STOCK = -2        # a Big card: paid on placing, never sells out
var _replacing = null      # {"rank", "file", "piece", "old"}: waiting for a yes to replace that trait
var _twin_first = null     # Twin card only: the first piece picked (a slot dict), in either flow
var _shelf: Control = null
var _info: Label = null    # hovered-piece description under the board

# --- Test-mode queue/board state ---
var _queue_spins := {}      # CARD_OFFERS index -> SpinBox, queue-builder screen
var _queue := []            # flattened list of card dicts to test, in order
var _queue_pos := 0
var _board_root: Node2D = null
var _board_bg: Control = null
var _board_pieces := []     # instantiated piece nodes this test-board render, for cleanup
var _test_hud: VBoxContainer = null  # status text during active board-testing -- NOT inside
                                      # center_container, so it can never overlap the board


func _ready() -> void:
	floor_label.text = "Floor %d of %d cleared" % [RunState.floor - 1, RunState.FLOOR_COUNT]
	test_hotseat_btn.visible = RunState.test_mode
	if RunState.test_mode:
		_render_queue_builder()
	else:
		center_container.visible = false
		get_viewport().size_changed.connect(_render_shop)
		_roll_shelf()
		_render_shop()


func _exit_tree() -> void:
	_clear_board_visual()
	if _test_hud != null:
		_test_hud.queue_free()
		_test_hud = null


# Debug/testing: play the next floor as human-vs-human instead of vs the AI,
# so you can freely move the upgraded piece around (and its opponent's
# pieces, to get them out of the way) without fighting the engine's play.
func _on_test_hotseat_pressed() -> void:
	RunState.test_hotseat = true
	get_tree().change_scene_to_file("res://Scenes/main.tscn")


func _on_next_floor_pressed() -> void:
	if RunState.has_roads():
		add_child(preload("res://Scripts/road.gd").new())
		return
	get_tree().change_scene_to_file("res://Scenes/main.tscn")


# =====================================================================
# TEST MODE: queue builder -> real board, one card at a time
# =====================================================================

# "How many of each do you want to test?" -- a quantity per card type.
func _render_queue_builder() -> void:
	_awaiting_click = false
	_clear_board_visual()
	if _test_hud != null:
		_test_hud.queue_free()
		_test_hud = null
	center_container.visible = true
	for c in offers_box.get_children():
		c.queue_free()
	_queue_spins.clear()
	offers_box.visible = true
	gold_label.text = "Gold: %d (ignored in test mode)" % RunState.gold

	var title = Label.new()
	title.text = "How many of each do you want to test?"
	offers_box.add_child(title)

	# The list is far taller than the window, so it scrolls.
	var scroll = ScrollContainer.new()
	scroll.custom_minimum_size = Vector2(760, get_viewport().get_visible_rect().size.y * 0.3)
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	offers_box.add_child(scroll)
	var list = VBoxContainer.new()
	list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(list)

	var cards = _test_cards()
	for i in cards.size():
		var card = cards[i]
		var row = HBoxContainer.new()
		var lbl = Label.new()
		lbl.text = card["desc"]
		lbl.custom_minimum_size = Vector2(620, 0)
		row.add_child(lbl)
		var spin = SpinBox.new()
		spin.min_value = 0
		spin.max_value = 10
		spin.value = 0
		row.add_child(spin)
		list.add_child(row)
		_queue_spins[i] = spin

	# Relics: tick to own them for the test battle (no purchase needed).
	var relic_title = Label.new()
	relic_title.text = "Relics to own while testing:"
	list.add_child(relic_title)
	for id in Globals.RELICS:
		var cb = CheckBox.new()
		cb.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		cb.text = "%s: %s" % [Globals.RELICS[id]["name"], Globals.RELICS[id]["desc"]]
		cb.button_pressed = RunState.has_relic(id)
		cb.toggled.connect(func(on):
			if on:
				RunState.add_relic(id)
			else:
				RunState.relics.erase(id))
		list.add_child(cb)

	# Pick the test battle's enemy, and force a wheel effect onto it.
	_test_picker("Enemy for the test battle:", "Standard army", Globals.ENEMIES, RunState.test_enemy,
		func(id): RunState.test_enemy = id)
	_test_picker("Curse for the test battle:", "None", Globals.EFFECTS, RunState.test_effect,
		func(id): RunState.test_effect = id)

	var start_btn = Button.new()
	start_btn.text = "Start Testing"
	start_btn.pressed.connect(_on_start_testing_pressed)
	offers_box.add_child(start_btn)


func _test_picker(title: String, none_text: String, table: Dictionary, current: String, on_pick: Callable) -> void:
	var row = HBoxContainer.new()
	offers_box.add_child(row)
	_text(row, title, 16)
	var pick = OptionButton.new()
	pick.add_item(none_text)
	pick.set_item_metadata(0, "")
	for id in table:
		pick.add_item(table[id]["name"])
		pick.set_item_metadata(pick.item_count - 1, id)
		if id == current:
			pick.select(pick.item_count - 1)
	pick.item_selected.connect(func(i): on_pick.call(pick.get_item_metadata(i)))
	row.add_child(pick)


func _on_start_testing_pressed() -> void:
	_queue.clear()
	var cards = _test_cards()
	for i in _queue_spins:
		var count = int(_queue_spins[i].value)
		for n in count:
			_queue.append(cards[i])
	if _queue.is_empty():
		return
	_queue_pos = 0
	_start_board_test()


func _start_board_test() -> void:
	center_container.visible = false  # the shop panel would otherwise sit centered ON TOP of the board
	_ensure_test_hud()
	_build_board_visual()
	_show_current_queue_item()


# Square size + board origin, computed from the actual viewport every time so
# the board always fits below the fixed HUD strip instead of overflowing or
# overlapping it.
func _board_metrics() -> Dictionary:
	var vp = get_viewport().get_visible_rect().size
	if not RunState.test_mode:
		# Real shop: just your own half, in the left 40% of the window.
		var s = clampf(vp.x * 0.4 / 8.0, MIN_SQUARE, 110.0)
		return {"square": s, "origin": Vector2(vp.x * 0.02, 90.0), "rows": SHOP_ROWS}
	var avail_w = vp.x - 40.0
	var avail_h = vp.y - HUD_HEIGHT - 20.0
	var sq = clamp(min(avail_w, avail_h) / 8.0, MIN_SQUARE, MAX_SQUARE)
	var board_px = sq * 8.0
	var origin = Vector2((vp.x - board_px) / 2.0, HUD_HEIGHT)
	return {"square": sq, "origin": origin, "rows": 8}


# Rebuilds the on-screen board (checkered squares + piece sprites) from
# RunState.army -- called once at the start, and again after every applied
# upgrade (a piece's type/sprite may have changed).
func _build_board_visual() -> void:
	_clear_board_visual()
	var metrics = _board_metrics()
	var sq = metrics["square"]
	var origin = metrics["origin"]
	var rows = metrics["rows"]
	var lost = RunState.lost_slots().map(func(l): return Vector2i(l["file"], l["rank"]))

	_board_bg = Control.new()
	_board_bg.mouse_filter = Control.MOUSE_FILTER_IGNORE  # never steal clicks meant for a piece
	add_child(_board_bg)
	for rank in range(1, rows + 1):
		for file in range(8):
			var r = ColorRect.new()
			r.position = origin + Vector2(file, rows - rank) * sq
			r.size = Vector2(sq, sq)
			r.mouse_filter = Control.MOUSE_FILTER_IGNORE
			r.color = Color(0.82, 0.74, 0.60) if (rank + file) % 2 == 0 else Color(0.40, 0.30, 0.22)
			_board_bg.add_child(r)

	_board_root = TestBoardStub.new()
	add_child(_board_root)
	for rank in range(1, rows + 1):
		var row = RunState.army.get(rank, [])
		for file in range(8):
			var cell = row[file] if file < row.size() else null
			if cell == null:
				continue
			if Vector2i(file, rank) in lost:
				_spawn_ghost(rank, file, origin, sq, rows)  # dead piece's slot (Refill Pawn target)
				continue
			_spawn_piece(cell, rank, file, origin, sq, rows)

	# Blank growth-row squares have no piece to click -- give them a ghost
	# marker so Grow Pawn/Grow Short Pawn actually have something clickable.
	for slot in RunState.growth_slots():
		_spawn_ghost(slot["rank"], slot["file"], origin, sq, rows)


func _spawn_piece(cell, rank: int, file: int, origin: Vector2, sq: float, rows: int) -> void:
	var piece_type = cell["piece"] if cell is Dictionary else cell
	var sprite_name = "white_" + Globals.give_piece_name_from_piece_type(piece_type)
	var p = piece_scene.instantiate()
	var pos = origin + Vector2(file, rows - rank) * sq + Vector2(sq, sq) / 2.0
	_board_root.add_child(p)
	# Pure display + click-target: legal_moves stays empty forever, so
	# piece.gd's own pickup/drag _process() logic never triggers. Clicking is
	# detected by OUR _process() below polling p.has_mouse (set by piece.gd's
	# own mouse_entered/mouse_exited, which fire regardless of legal_moves)
	# -- the same hover+poll pattern piece.gd itself uses, not the
	# CollisionObject2D.input_event signal, which nothing else in this
	# project actually relies on and turned out not to fire here.
	p.initialize(true, sprite_name, _square(rank, file), piece_type, pos)
	p.origin = _square(rank, file)  # the per-run counter badges read it
	# piece.tscn's art is drawn at a fixed pixel size (2x the 16px atlas tiles
	# = 32px) regardless of our square size, so scale it to actually fill a
	# differently-sized square instead of floating at a mismatched scale.
	p.scale = Vector2.ONE * (sq / 32.0)
	if cell is Dictionary and cell.get("material", "") != "":
		p.apply_material(cell["material"])
	if cell is Dictionary and cell.get("modifiers", []).size() > 0:
		p.apply_modifiers(cell["modifiers"])
	_board_pieces.append({"node": p, "rank": rank, "file": file, "piece_type": piece_type})


func _spawn_ghost(rank: int, file: int, origin: Vector2, sq: float, rows: int) -> void:
	var g = GhostMarker.new()
	g.position = origin + Vector2(file, rows - rank) * sq + Vector2(sq, sq) / 2.0
	g.size = sq * 0.25
	_board_root.add_child(g)
	_board_pieces.append({"node": g, "rank": rank, "file": file, "piece_type": null})


func _clear_board_visual() -> void:
	if _board_root != null:
		_board_root.queue_free()
		_board_root = null
	if _board_bg != null:
		_board_bg.queue_free()
		_board_bg = null
	_board_pieces.clear()


func _ensure_test_hud() -> VBoxContainer:
	if _test_hud == null:
		_test_hud = VBoxContainer.new()
		_test_hud.position = Vector2(20, 16)
		_test_hud.custom_minimum_size = Vector2(500, 0)
		add_child(_test_hud)
	return _test_hud


func _clear_test_hud() -> void:
	if _test_hud != null:
		for c in _test_hud.get_children():
			c.queue_free()


func _show_current_queue_item() -> void:
	var hud = _ensure_test_hud()
	_clear_test_hud()
	if _queue_pos >= _queue.size():
		_awaiting_click = false
		_show_queue_complete()
		return
	_awaiting_click = true
	var card = _queue[_queue_pos]
	var title = Label.new()
	title.text = "Testing %d/%d: %s" % [_queue_pos + 1, _queue.size(), card["desc"]]
	hud.add_child(title)
	var hint = Label.new()
	hint.text = "Click a valid piece on the board below: %s" % _valid_target_hint(card)
	hud.add_child(hint)
	var skip_btn = Button.new()
	skip_btn.text = "Skip this one"
	skip_btn.pressed.connect(_advance_queue)
	hud.add_child(skip_btn)
	_update_piece_validity_visuals(card)


# Greys out + X-marks every board piece that ISN'T a legal target for the
# given card, so it's obvious at a glance what you can/can't click instead
# of finding out by trial and error.
func _update_piece_validity_visuals(card) -> void:
	for entry in _board_pieces:
		var p = entry["node"]
		if not is_instance_valid(p):
			continue
		for c in p.get_children():
			if c is XMark:
				c.queue_free()
		if _target_ok(card, entry["piece_type"], entry["rank"], entry["file"]):
			p.modulate = Color.WHITE
		else:
			p.modulate = Color(0.55, 0.55, 0.55, 1.0)
			p.add_child(XMark.new())


# Human-readable list of which pieces a card can currently land on, for the
# on-screen hint (materials/modifiers take anything, so just say so).
func _valid_target_hint(card) -> String:
	if card["value"] == "twin":
		return "the first of two pieces" if _twin_first == null else "its twin (the first is on %s)" % _square(_twin_first["rank"], _twin_first["file"])
	if card["kind"] == "modifier" and card["value"] in Globals.NON_ROYAL_MODIFIERS:
		return "any non-royal piece"
	if card["kind"] == "material" and card["value"] == "iron":
		return "any non-royal piece"
	if card["value"] == "apprentice":
		return "any short piece"
	if card["kind"] == "material" or card["kind"] == "modifier":
		return "any piece"
	if card["kind"] == "add_pawn":
		return "an empty slot where you've lost a piece this run"
	if card["kind"] == "grow_pawn":
		return "a blank square one rank ahead of your pawn row"
	if card["kind"] == "big" and card["value"] == "pawn":
		return "Shortpawn"
	var table = Globals.BIG_UPGRADES if card["kind"] == "big" else Globals.MOVEMENT_UPGRADES.get(card["value"], {})
	var names = []
	for pt in table:
		var n = Globals.give_piece_name_from_piece_type(pt).capitalize()
		if n not in names:
			names.append(n)
	return ", ".join(names) if not names.is_empty() else "(nothing in your current army yet)"


# Polls for a click on the board every frame -- deliberately NOT using
# physics picking (CollisionObject2D.input_event, or piece.gd's own
# has_mouse/mouse_entered) at all, since two different attempts at that both
# silently failed to fire for these dynamically-spawned pieces and I can't
# confirm why. This instead does plain geometry against the exact same
# origin/sq this frame's board was actually drawn with -- no physics
# subsystem involved, so it can't have the same failure mode.
# Only live while actually waiting on a pick (_awaiting_click), so a click
# during e.g. the Yes/No confirm doesn't double-fire.
var _awaiting_click := false

func _process(_delta: float) -> void:
	if _info != null:
		_update_info()
	if not _awaiting_click or _board_pieces.is_empty():
		return
	if not Input.is_action_just_pressed("left_click"):
		return
	var entry = _entry_under_mouse()
	if entry != null:
		_on_board_piece_clicked(entry["rank"], entry["file"], entry["piece_type"])


func _entry_under_mouse() -> Variant:
	var metrics = _board_metrics()
	var sq = metrics["square"]
	var rows = metrics["rows"]
	var rel = get_viewport().get_mouse_position() - metrics["origin"]
	if rel.x < 0.0 or rel.y < 0.0 or rel.x >= sq * 8.0 or rel.y >= sq * rows:
		return null
	var file = int(rel.x / sq)
	var rank = rows - int(rel.y / sq)
	for entry in _board_pieces:
		if entry["rank"] == rank and entry["file"] == file:
			return entry
	return null


func _on_board_piece_clicked(rank: int, file: int, piece_type) -> void:
	if not RunState.test_mode:
		_place_card(rank, file, piece_type)
		return
	if _queue_pos >= _queue.size():
		return
	var card = _queue[_queue_pos]
	if not _target_ok(card, piece_type, rank, file):
		return  # not a legal target for the card currently being tested
	if card["value"] == "twin" and _twin_first == null:
		_twin_first = {"rank": rank, "file": file}
		_show_current_queue_item()
		return
	_awaiting_click = false
	_show_confirm(card, {"rank": rank, "file": file, "piece": piece_type})


func _show_confirm(card, slot) -> void:
	var hud = _ensure_test_hud()
	_clear_test_hud()
	var pname = "the empty slot" if card["kind"] in ["add_pawn", "grow_pawn"] else Globals.give_piece_name_from_piece_type(slot["piece"]).capitalize()
	var sq = _square(slot["rank"], slot["file"])
	var title = Label.new()
	title.text = "Apply %s to %s (%s)?" % [card["desc"], pname, sq]
	hud.add_child(title)
	var row = HBoxContainer.new()
	var yes_btn = Button.new()
	yes_btn.text = "Yes"
	yes_btn.pressed.connect(_confirm_queue_apply.bind(slot))
	row.add_child(yes_btn)
	var no_btn = Button.new()
	no_btn.text = "No"
	no_btn.pressed.connect(func():
		_twin_first = null
		_show_current_queue_item())
	row.add_child(no_btn)
	hud.add_child(row)


func _confirm_queue_apply(slot) -> void:
	var card = _queue[_queue_pos]
	_apply_card(card, slot)
	_advance_queue()


func _advance_queue() -> void:
	_twin_first = null
	_queue_pos += 1
	_build_board_visual()  # a piece's type may have changed -- re-render from RunState.army
	_show_current_queue_item()


func _show_queue_complete() -> void:
	_clear_board_visual()
	if _test_hud != null:
		_test_hud.queue_free()
		_test_hud = null
	center_container.visible = true
	for c in offers_box.get_children():
		c.queue_free()
	offers_box.visible = true
	var title = Label.new()
	title.text = "Queue complete. Build another, or test a battle below."
	offers_box.add_child(title)
	var again_btn = Button.new()
	again_btn.text = "Queue More"
	again_btn.pressed.connect(_render_queue_builder)
	offers_box.add_child(again_btn)


# Shared by both the test queue and the real shop flow below.
func _apply_card(card, slot) -> void:
	match card["kind"]:
		"material":
			RunState.set_material(slot["rank"], slot["file"], card["value"])
		"modifier" when card["value"] == "twin":
			RunState.add_twins(_twin_first["rank"], _twin_first["file"], slot["rank"], slot["file"])
			_twin_first = null
		"modifier":
			RunState.add_modifier(slot["rank"], slot["file"], card["value"])
		"movement":
			RunState.transform(slot["rank"], slot["file"], Globals.MOVEMENT_UPGRADES[card["value"]][slot["piece"]])
		"big":
			RunState.transform(slot["rank"], slot["file"], Globals.BIG_UPGRADES[slot["piece"]])
		"add_pawn":
			RunState.add_pawn(slot["rank"], slot["file"])
		"grow_pawn":
			RunState.grow_piece(slot["file"], GROW_PIECES[card["value"]])
		"redeal":
			RunState.redeal(slot["rank"], slot["file"])
			RunState.cards_used_floor = RunState.floor
	if card.has("curse"):
		RunState.add_modifier(slot["rank"], slot["file"], card["curse"])
		RunState.took_deal()


# =====================================================================
# REAL RUN: Big always in stock + 2 random cards + a cursed deal + a Piece Pack + a Trait Pack + 1 relic
# =====================================================================

func _roll_shelf() -> void:
	_rerolls = 0
	_cards = _roll_cards(CARD_OFFERS, CARD_SLOTS)
	_deal = _roll_deal()
	_packs = []
	for id in PACKS:
		if _pack_pool(id).size() >= 2:  # nothing to choose between otherwise
			_packs.append(id)
	_relic = _roll_relic()


# A random upgrade + curse that at least one of your pieces can take.
func _roll_deal() -> Variant:
	var deals = []
	for c in CARD_OFFERS:
		if c["value"] not in DEAL_UPGRADES or c["kind"] not in ["movement", "modifier"]:
			continue
		var curses = Globals.CURSES.duplicate()
		curses.shuffle()
		for curse in curses:
			var d = c.duplicate()
			d["curse"] = curse
			d["cost"] = int(snappedf(c["cost"] * DEAL_PRICE, 5))
			if _card_is_offerable(d):
				deals.append(d)
				break
	return null if deals.is_empty() else deals.pick_random()


func _pack_pool(id) -> Array:
	return CARD_OFFERS.filter(func(c): return c["kind"] in PACKS[id]["kinds"] and _card_is_offerable(c))


# Up to `count` different cards from `pool`: the colour first (every colour is as
# likely as any other, however many cards it has), then rarity, then a card of it.
func _roll_cards(pool: Array, count: int) -> Array:
	var left = pool.filter(func(c): return c["kind"] != "big" and _card_is_offerable(c))  # Big is always in stock
	var out = []
	while out.size() < count and not left.is_empty():
		var colours = {}
		for c in left:
			colours.get_or_add(_card_colour(c), []).append(c)
		var group = colours.values().pick_random()
		var weights = _rarity_weights()
		var total = 0.0
		var present = {}
		for c in group:
			present[c["rarity"]] = weights[c["rarity"]]
		for r in present:
			total += present[r]
		var roll = randf() * total
		var rarity = present.keys().back()
		for r in present:
			roll -= present[r]
			if roll < 0.0:
				rarity = r
				break
		var card = group.filter(func(c): return c["rarity"] == rarity).pick_random()
		out.append(card)
		left.erase(card)
	return out


# "money", "attack", "defense", or "piece" for new pieces and moves. Materials go
# with what they're for: Iron protects, the rest earn.
func _card_colour(card) -> String:
	match card["kind"]:
		"modifier":
			return Globals.trait_kind(card["value"])
		"material":
			return "defense" if card["value"] == "iron" else "money"
	return "piece"


# Rares get likelier the deeper you are (RunState.floor is already the NEXT
# floor here, so the first shop is floor 2 and the last is FLOOR_COUNT).
func _rarity_weights() -> Dictionary:
	var t = clampf(float(RunState.floor - 2) / float(RunState.FLOOR_COUNT - 2), 0.0, 1.0)
	var rare = lerpf(RARE_CHANCE[0], RARE_CHANCE[1], t)
	var ultra = lerpf(ULTRA_RARE_CHANCE[0], ULTRA_RARE_CHANCE[1], t)
	return {"common": 1.0 - UNCOMMON_CHANCE - rare - ultra, "uncommon": UNCOMMON_CHANCE, "rare": rare, "ultra_rare": ultra}


# False if this card has zero legal targets right now -- e.g. Big with no
# short piece left, Refill Pawn with no lost slot, Grow Pawn with the growth
# row already full. Any card-sampling path (this roll, and eventually pack
# contents) must gate on this so a dead option can never actually be offered.
func _card_is_offerable(card) -> bool:
	return _valid_targets(card, _slots_for(card)).size() >= (2 if card["value"] == "twin" else 1)


# A random unowned relic id (null if you own them all).
func _roll_relic() -> Variant:
	var available = []
	for id in Progress.relics():
		if not RunState.has_relic(id):
			available.append(id)
	return null if available.is_empty() else available.pick_random()


# Refill Pawn's valid targets are LOST slots; Grow Pawn's are blank GROWTH
# slots -- neither is occupied army_slots() like every other card -- route to
# the right source.
func _slots_for(card):
	match card["kind"]:
		"add_pawn":
			return RunState.lost_slots()
		"grow_pawn":
			return RunState.growth_slots()
		_:
			return RunState.army_slots()


# Which slots a card can legally land on.
func _valid_targets(card, slots):
	var valid = []
	for slot in slots:
		if _target_ok(card, slot.get("piece"), slot["rank"], slot["file"]):
			valid.append(slot)
	return valid


func _target_ok(card, piece_type, rank: int = -9999, file: int = -9999) -> bool:
	if card.has("curse"):
		var plain = card.duplicate()
		plain.erase("curse")
		if piece_type == null or Globals.is_royal(piece_type) or not _target_ok(plain, piece_type, rank, file):
			return false
		var after = Globals.MOVEMENT_UPGRADES[card["value"]][piece_type] if card["kind"] == "movement" else piece_type
		var cell = _army_cell(rank, file)
		var old = _replaces(card, rank, file)
		var mods = cell.get("modifiers", []).filter(func(m): return m != old) if cell is Dictionary else []
		return Globals.curse_fits(card["curse"], card["value"], after, mods)
	match card["kind"]:
		"add_pawn":
			for slot in RunState.lost_slots():
				if slot["rank"] == rank and slot["file"] == file:
					return true
			return false
		"grow_pawn":
			for slot in RunState.growth_slots():
				if slot["rank"] == rank and slot["file"] == file:
					return true
			return false
	# Every other card needs an actual piece to land on -- rules out the
	# blank ghost-marker squares rendered for the two slot kinds above.
	if piece_type == null:
		return false
	match card["kind"]:
		"redeal":
			return not Globals.is_royal(piece_type) and not Globals.is_pawn_type(piece_type)
		"material":
			if _has_material(card, rank, file):
				return false
			return card["value"] != "iron" or not Globals.is_royal(piece_type)  # an iron king could never be mated
		"modifier":
			var on_it = _army_cell(rank, file)
			if on_it is Dictionary and card["value"] in on_it.get("modifiers", []):
				return false  # a different trait of the same kind gets replaced -- see _replaces()
			if card["value"] == "twin" and _twin_first != null and _twin_first["rank"] == rank and _twin_first["file"] == file:
				return false  # needs a second, different piece
			if card["value"] == "apprentice":
				return Globals.BIG_UPGRADES.has(piece_type)
			# A respawning / vanishing / defecting / walled-off royal would break
			# checkmate and extinction detection outright (see NON_ROYAL_MODIFIERS).
			if card["value"] in Globals.NON_ROYAL_MODIFIERS and Globals.PIECE_REGISTRY.get(piece_type, {}).get("royal", false):
				return false
			return true
		"movement":
			var result = Globals.MOVEMENT_UPGRADES.get(card["value"], {}).get(piece_type)
			if result == null or not _has_art(result):
				return false
			return Globals.is_royal(piece_type) or not Globals.is_royal(result) or _can_be_royal(rank, file)
		"big":
			if card["value"] == "pawn":
				return piece_type == Globals.Piece_Type_ENUMs.SHORTPAWN
			return Globals.BIG_UPGRADES.has(piece_type) and piece_type != Globals.Piece_Type_ENUMs.SHORTPAWN
	return false


# The trait this card would push off the piece there ("" if none): a piece holds one
# of each kind.
func _replaces(card, rank: int, file: int) -> String:
	var cell = _army_cell(rank, file)
	if card["kind"] != "modifier" or not (cell is Dictionary):
		return ""
	for m in cell.get("modifiers", []):
		if Globals.trait_kind(m) == Globals.trait_kind(card["value"]):
			return m
	return ""


# The piece is already made of this -- buying it again would do nothing.
func _has_material(card, rank: int, file: int) -> bool:
	var cell = _army_cell(rank, file)
	return cell is Dictionary and cell.get("material", "") == card["value"]


# King Movement turns a normal piece royal -- not allowed on one carrying
# something a royal can't have (iron, zombie, ...).
func _can_be_royal(rank: int, file: int) -> bool:
	var cell = _army_cell(rank, file)
	if not (cell is Dictionary):
		return true
	if cell.get("material", "") in ["iron", "stone"]:
		return false
	for m in cell.get("modifiers", []):
		if m in Globals.NON_ROYAL_MODIFIERS:
			return false
	return true


func _army_cell(rank: int, file: int) -> Variant:
	var row = RunState.army.get(rank, [])
	return row[file] if file >= 0 and file < row.size() else null


# False for a piece with no sprite yet (currently Royal Queen) -- it would be
# invisible on the board, so nothing may turn into one until the art exists.
var _sprite_frames: SpriteFrames = null

func _has_art(piece_type) -> bool:
	if _sprite_frames == null:
		var p = piece_scene.instantiate()
		_sprite_frames = p.get_node("Sprite2D").sprite_frames
		p.free()
	return _sprite_frames.has_animation("white_" + Globals.give_piece_name_from_piece_type(piece_type))


func _pack_cost(id) -> int:
	return int(ceilf(PACKS[id]["cost"] / 10.0) * 5) if RunState.has_relic("skeleton_key") else PACKS[id]["cost"]


func _reroll_cost() -> int:
	if RunState.has_relic("loaded_dice") and RunState.dice_used_floor != RunState.floor:
		return 0  # Loaded Dice: the first reroll each floor is free
	return REROLL_COST + REROLL_STEP * _rerolls


func _on_reroll() -> void:
	var cost = _reroll_cost()
	if RunState.gold < cost:
		return
	if cost == 0:
		RunState.dice_used_floor = RunState.floor
	else:
		RunState.add_gold(-cost, "reroll")
		_rerolls += 1
	_cards = _roll_cards(CARD_OFFERS, CARD_SLOTS)
	_deal = _roll_deal()
	_render_shop()


func _on_card_pressed(i: int) -> void:
	if _cards[i] == null or RunState.gold < _cards[i]["cost"]:
		return
	_placing = _cards[i]
	_placing_slot = i
	_render_shop()


func _on_deal_pressed() -> void:
	if _deal == null or RunState.gold < _deal["cost"]:
		return
	_placing = _deal
	_placing_slot = CURSED_DEAL
	_render_shop()


func _on_big_pressed(card) -> void:
	if RunState.gold < card["cost"]:
		return
	_placing = card
	_placing_slot = IN_STOCK
	_render_shop()


func _on_pack_pressed(i: int) -> void:
	var id = _packs[i]
	if id == null or RunState.gold < _pack_cost(id):
		return
	var contents = _roll_cards(_pack_pool(id), PACK_SIZE)
	if contents.is_empty():
		return  # every target went away since the shelf was rolled
	RunState.add_gold(-_pack_cost(id), "pack")
	_packs[i] = null
	_open_pack = contents
	_open_pack_name = PACKS[id]["name"]
	_render_shop()


func _on_pack_card_pressed(i: int) -> void:
	_placing = _open_pack[i]
	_placing_slot = FROM_PACK
	_render_shop()


func _on_relic_pressed() -> void:
	if _relic == null or RunState.gold < Globals.RELICS[_relic]["cost"]:
		return
	RunState.add_gold(-Globals.RELICS[_relic]["cost"], "shop")
	RunState.add_relic(_relic)
	_relic = null
	_render_shop()


# A square was clicked while a card is waiting for its target. Shelf cards are
# paid for here, so backing out never costs anything; pack cards already were.
func _place_card(rank: int, file: int, piece_type, replace_ok := false) -> void:
	if _placing == null or not _target_ok(_placing, piece_type, rank, file):
		return
	var old = _replaces(_placing, rank, file)
	if old != "" and not replace_ok:
		_replacing = {"rank": rank, "file": file, "piece": piece_type, "old": old}
		_render_shop()
		return
	_replacing = null
	if _placing["value"] == "twin" and _twin_first == null:
		_twin_first = {"rank": rank, "file": file}
		_render_shop()
		return
	if _placing_slot != FROM_PACK:
		if RunState.gold < _placing["cost"]:
			return
		RunState.add_gold(-_placing["cost"], "shop")
		if _placing_slot == CURSED_DEAL:
			_deal = null
		elif _placing_slot != IN_STOCK:
			_cards[_placing_slot] = null
	else:
		_open_pack = []
	_apply_card(_placing, {"rank": rank, "file": file, "piece": piece_type})
	_placing = null
	_render_shop()


# --- Real-run rendering: rebuilt from the state above after every click ---

func _render_shop() -> void:
	_build_board_visual()
	_highlight_targets()
	_awaiting_click = _placing != null
	if _shelf != null:
		_shelf.queue_free()
	var vp = get_viewport().get_visible_rect().size
	_shelf = Control.new()
	_shelf.set_anchors_preset(Control.PRESET_FULL_RECT)
	_shelf.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_shelf)

	var metrics = _board_metrics()
	_text(_shelf, "Floor %d cleared" % (RunState.floor - 1), 24).position = Vector2(vp.x * 0.02, 24)
	_info = _text(_shelf, "", 15)
	_info.position = metrics["origin"] + Vector2(0, metrics["square"] * metrics["rows"] + 14)
	_info.custom_minimum_size = Vector2(metrics["square"] * 8.0, 0)
	_info.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART

	# Anything unlocked, in the bottom left corner for as long as you're here.
	var fresh = Progress.take_news()
	if fresh != "":
		_news = fresh if _news == "" else _news + "\n" + fresh
	if _news != "":
		var l = _text(_shelf, "Unlocked!\n" + _news, 16)
		l.add_theme_color_override("font_color", Color(0.95, 0.75, 0.25))
		l.position = Vector2(metrics["origin"].x, vp.y - 24 - 24 * l.text.split("\n").size())

	var col = VBoxContainer.new()
	col.position = Vector2(vp.x * 0.45, 24)
	col.size = Vector2(vp.x * 0.53, vp.y - 48)
	col.add_theme_constant_override("separation", 10)
	_shelf.add_child(col)
	var gold = _text(col, "Gold: %d" % RunState.gold, 24)
	gold.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT

	if _placing != null:
		_render_placing(col)
	elif not _open_pack.is_empty():
		_render_open_pack(col)
	else:
		_render_shelf(col)


func _render_shelf(col: VBoxContainer) -> void:
	var bigs = HBoxContainer.new()
	bigs.name = "Bigs"
	bigs.add_theme_constant_override("separation", 10)
	col.add_child(bigs)
	for c in CARD_OFFERS:
		if c["kind"] != "big":
			continue
		var what = "Big Pawn: Short Pawn to Pawn" if c["value"] == "pawn" else "Big: short piece to full size"
		var b = _button(bigs, "%s  (%dg)" % [what, c["cost"]], _on_big_pressed.bind(c))
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.custom_minimum_size = Vector2(0, 36)
		b.disabled = RunState.gold < c["cost"] or not _card_is_offerable(c)
	var head = HBoxContainer.new()
	col.add_child(head)
	_text(head, "Cards (each goes on one piece)", 18).size_flags_horizontal = Control.SIZE_EXPAND_FILL
	if RunState.has_relic("marked_cards") and RunState.cards_used_floor != RunState.floor:
		_button(head, "Swap a piece (free)", _on_big_pressed.bind(REDEAL)).disabled = not _card_is_offerable(REDEAL)
	var cost = _reroll_cost()
	var reroll = _button(head, "Reroll (free)" if cost == 0 else "Reroll (%dg)" % cost, _on_reroll)
	reroll.name = "Reroll"
	reroll.disabled = RunState.gold < cost
	var cards = _row(col)
	for i in _cards.size():
		var c = _cards[i]
		if c == null:
			_sold(cards)
		else:
			var t = _card_text(c)
			_face(cards, t["name"], "%s %s" % [c["rarity"].capitalize(), t["type"]], t["text"], c["rarity"], c["cost"], _on_card_pressed.bind(i), c)
	if _deal == null:
		_sold(cards)
	else:
		_face(cards, "Cursed %s" % _card_text(_deal)["name"], "Cursed Deal", _deal_text(_deal), "cursed", _deal["cost"], _on_deal_pressed)

	_text(col, "Packs (see %d, keep 1) and a relic (helps your whole army)" % PACK_SIZE, 18)
	var row = _row(col)
	for i in _packs.size():
		if _packs[i] == null:
			_sold(row)
		else:
			var p = PACKS[_packs[i]]
			_face(row, p["name"], p["sub"], "Reveals %d cards. Keep 1." % PACK_SIZE, "pack", _pack_cost(_packs[i]), _on_pack_pressed.bind(i), null, p["color"])
	if _relic == null:
		_sold(row)
	else:
		var r = Globals.RELICS[_relic]
		_face(row, r["name"], "Relic", r["desc"], "relic", r["cost"], _on_relic_pressed)

	var next = _button(col, "Next floor", _on_next_floor_pressed)
	next.name = "NextFloor"
	next.custom_minimum_size = Vector2(0, 44)


func _render_open_pack(col: VBoxContainer) -> void:
	_text(col, "%s: keep one" % _open_pack_name, 18)
	var row = _row(col)
	for i in _open_pack.size():
		var c = _open_pack[i]
		var t = _card_text(c)
		_face(row, t["name"], "%s %s" % [c["rarity"].capitalize(), t["type"]], t["text"], c["rarity"], -1, _on_pack_card_pressed.bind(i), c)
	_button(col, "Skip (keep nothing)", func():
		_open_pack = []
		_render_shop())


func _render_placing(col: VBoxContainer) -> void:
	var t = _card_text(_placing)
	_text(col, "Place %s" % t["name"], 22)
	_wrapped(col, _deal_text(_placing) if _placing.has("curse") else t["text"], 16)
	var prompt = "Click a highlighted square on your board."
	if _placing["value"] == "twin":
		prompt = "Pick the first twin." if _twin_first == null else "Now pick its twin (the first is on %s)." % _square(_twin_first["rank"], _twin_first["file"])
	if _replacing != null:
		var r = _replacing
		_wrapped(col, "Your %s on %s already has %s (%s). Replace it with %s?" % [
			preload("res://Scripts/road_events.gd")._type(r["piece"]), _square(r["rank"], r["file"]),
			r["old"].capitalize(), Globals.MODIFIERS[r["old"]]["desc"], t["name"]], 18)
		_button(col, "Replace %s" % r["old"].capitalize(), func(): _place_card(r["rank"], r["file"], r["piece"], true))
		_button(col, "Keep %s" % r["old"].capitalize(), func():
			_replacing = null
			_render_shop())
		return
	_wrapped(col, prompt, 16)
	_button(col, "Back", func():
		_twin_first = null
		_placing = null
		_render_shop())


# Dim everything the card being placed can't go on; empty-square markers only
# show while they're actually targets.
func _highlight_targets() -> void:
	var metrics = _board_metrics()
	var sq = metrics["square"]
	for entry in _board_pieces:
		var ok = _placing != null and _target_ok(_placing, entry["piece_type"], entry["rank"], entry["file"])
		if ok:  # tint the square too: material shaders ignore the dimming below
			var tint = ColorRect.new()
			tint.position = metrics["origin"] + Vector2(entry["file"], metrics["rows"] - entry["rank"]) * sq
			tint.size = Vector2(sq, sq)
			tint.color = Color(0.3, 0.9, 0.4, 0.45)
			tint.mouse_filter = Control.MOUSE_FILTER_IGNORE
			_board_bg.add_child(tint)
		if entry["node"] is GhostMarker:
			entry["node"].visible = ok
		else:
			entry["node"].modulate = Color.WHITE if ok or _placing == null else Color(0.35, 0.35, 0.35)


func _update_info() -> void:
	var entry = _entry_under_mouse()
	if entry == null or entry["piece_type"] == null:
		_info.text = "Hover a piece to see its upgrades."
		return
	var lines = ["%s (%s)" % [Globals.give_piece_name_from_piece_type(entry["piece_type"]).capitalize(), _square(entry["rank"], entry["file"])]]
	var cell = _army_cell(entry["rank"], entry["file"])
	if cell is Dictionary:
		if cell.get("material", "") != "":
			lines.append("%s" % cell["material"].capitalize())
		for m in cell.get("modifiers", []):
			lines.append("%s: %s" % [m.capitalize(), Globals.MODIFIERS[m]["desc"]])
			if m == "twin":
				lines[-1] += " (%s)" % RunState.twins.get(_square(entry["rank"], entry["file"]), "?")
	_info.text = "\n".join(lines)


# "[Type] Name (text)" -> its three parts.
func _card_text(card) -> Dictionary:
	var d: String = card["desc"]
	var close = d.find("] ")
	var open = d.find(" (", close)
	var text = d.substr(open + 2, d.length() - open - 3)
	return {
		"type": d.substr(1, close - 1),
		"name": d.substr(close + 2, open - close - 2),
		"text": text.left(1).to_upper() + text.substr(1),
	}


func _deal_text(card) -> String:
	return "%s.\nBUT %s: %s." % [_card_text(card)["text"], card["curse"].capitalize(), Globals.MODIFIERS[card["curse"]]["desc"]]


# One card/pack/relic tile. cost < 0 = already paid for.
func _face(parent: Node, title: String, subtitle: String, text: String, color_key: String, cost: int, on_buy: Callable, card = null, color = null) -> void:
	if color == null:
		color = RARITY_COLORS[color_key]
	var panel = _tile(parent, color)
	var box = VBoxContainer.new()
	panel.add_child(box)
	var name_label = _wrapped(box, title, 18)
	if card != null and Globals.TRAIT_COLORS.has(_card_colour(card)):
		name_label.add_theme_color_override("font_color", Globals.TRAIT_COLORS[_card_colour(card)])
	_wrapped(box, subtitle, 13).add_theme_color_override("font_color", color)
	_wrapped(box, text, 14).size_flags_vertical = Control.SIZE_EXPAND_FILL
	var btn = _button(box, "Take" if cost < 0 else "%dg" % cost, on_buy)
	btn.disabled = RunState.gold < cost


func _sold(parent: Node) -> void:
	_wrapped(_tile(parent, Color(0.25, 0.25, 0.3)), "Sold", 16).horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER


func _tile(parent: Node, border: Color) -> PanelContainer:
	var style = StyleBoxFlat.new()
	style.bg_color = Color(0.13, 0.13, 0.18)
	style.border_color = border
	style.set_border_width_all(2)
	style.set_corner_radius_all(6)
	style.set_content_margin_all(10)
	var panel = PanelContainer.new()
	panel.add_theme_stylebox_override("panel", style)
	panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	parent.add_child(panel)
	return panel


func _row(parent: Node) -> HBoxContainer:
	var row = HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	row.custom_minimum_size = Vector2(0, 170)
	parent.add_child(row)
	return row


func _text(parent: Node, text: String, font_size: int) -> Label:
	var l = Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", font_size)
	parent.add_child(l)
	return l


func _wrapped(parent: Node, text: String, font_size: int) -> Label:
	var l = _text(parent, text, font_size)
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	return l


func _button(parent: Node, text: String, on_press: Callable) -> Button:
	var b = Button.new()
	b.text = text
	b.pressed.connect(on_press)
	parent.add_child(b)
	return b


func _square(rank, file) -> String:
	return "%s%d" % [String.chr(97 + file), rank]
