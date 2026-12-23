extends Node

# Talks to Fairy-Stockfish through EngineBridge, which transparently uses the
# native GDExtension on mobile (and desktop, once compiled) or falls back to the
# stockfish.exe subprocess on desktop while the extension isn't built yet.

const MODE_SELECT_SCENE = preload("res://Scenes/mode_select.tscn")
const CurseWheel = preload("res://Scripts/curse_wheel.gd")
const GAME_OVER_SCENE = preload("res://Scenes/game_over.tscn")

var engine: EngineBridge

var board

var promotion = false

var is_running: bool = false

var set_custom_variant_string: String = "setoption name UCI_Variant value custom"
var start_position_string: String = "position start"
var start_game_string: String = "ucinewgame"
var go_depth_string: String = "go depth 10"

var regex = RegEx.new()
var regex_moves_pattern = r"^[a-zA-Z]\d{1,2}[a-zA-Z]\d{1,2}[qrbn]?: 1$"

var legal_moves = []

var thread_timer

var board_size = Vector2.ZERO

var computer_opponent = false
var player_white = true
var current_variant = "custom"
var _variant_path_override = ""  # set when a mode uses a generated variants.ini


func _ready():
	thread_timer = $thread_timer

	regex.compile(regex_moves_pattern)

	board = get_node("Board")
	board.game_over.connect(_on_game_over)
	board.three_check_won.connect(_on_three_check_won)

	engine = EngineBridge.new()
	engine.name = "EngineBridge"
	add_child(engine)
	engine.line_received.connect(_on_engine_line)
	engine.start()

	get_tree().set_auto_accept_quit(false)
	_setup_gold_hud()

	# In a run, jump straight into the current floor; otherwise pick a mode.
	if RunState.in_run:
		# Give the engine a moment to boot before we configure the variant. The
		# mode-select path gets this delay for free (the human takes time to click);
		# auto-starting from _ready would otherwise send commands to a dead engine
		# and the first perft comes back empty -> instant "draw" -> run over.
		var boot = Timer.new()
		boot.wait_time = 1.0
		boot.one_shot = true
		add_child(boot)
		boot.timeout.connect(_start_run_battle)
		boot.start()
	else:
		_show_mode_select()


func _exit_tree():
	stop_stockfish()  # stop the engine on scene change (battle <-> shop)
	# RunState is an autoload -- gold_changed outlives this scene, so the
	# connection below must be dropped explicitly or it piles up a stale
	# listener (closing over this scene's now-freed _gold_label) on every
	# reload, each firing -> crashing on the next gold change.
	if RunState.gold_changed.is_connected(_refresh_gold_label):
		RunState.gold_changed.disconnect(_refresh_gold_label)


var _gold_label: Label = null
var _elo_bonus := 0  # floor effect (Sharp Mind), added to this battle's target

# Floating "Floor X/6 — Gold: N" counter, shown only during a run.
func _setup_gold_hud():
	if not RunState.in_run:
		return
	var layer = CanvasLayer.new()
	_gold_label = Label.new()
	_gold_label.position = Vector2(16, 12)
	_gold_label.add_theme_font_size_override("font_size", 22)
	add_child(layer)
	layer.add_child(_gold_label)
	_refresh_gold_label(RunState.gold)
	RunState.gold_changed.connect(_refresh_gold_label)

	# Debug / convenience: instantly win the current battle and continue the run.
	var win_btn = Button.new()
	win_btn.text = "Auto-Win"
	win_btn.position = Vector2(16, 44)
	win_btn.pressed.connect(func(): board.force_win_player())
	layer.add_child(win_btn)


func _refresh_gold_label(total):
	if is_instance_valid(_gold_label):
		_gold_label.text = "Floor %d/%d   Gold: %d" % [RunState.floor, RunState.FLOOR_COUNT, total]


func _show_mode_select():
	var popup = MODE_SELECT_SCENE.instantiate()
	add_child(popup)
	popup.mode_chosen.connect(_on_mode_chosen.bind(popup))
	popup.start_run.connect(_on_start_run.bind(popup))
	popup.test_shop.connect(_on_test_shop.bind(popup))


func _on_start_run(popup):
	popup.queue_free()
	RunState.start_run()
	# Reload so the gold HUD / run routing in _ready pick up the fresh run state.
	get_tree().reload_current_scene()


func _on_test_shop(popup):
	popup.queue_free()
	RunState.start_test_shop()
	get_tree().change_scene_to_file("res://Scenes/shop.tscn")


func _show_popup(text):
	var popup = GAME_OVER_SCENE.instantiate()
	add_child(popup)
	popup.set_result(text)


func _on_game_over(text):
	_finish_game(board.player_won, text)


func _on_three_check_won(white_won):
	var text
	if computer_opponent:
		text = "You Win" if white_won else "You Lose"
	else:
		text = "White Wins" if white_won else "Black Wins"
	_finish_game(board.player_won, text)


# End of a battle: in a run, advance to the shop / next floor (or end the run);
# otherwise just the normal game-over popup.
func _finish_game(won, text):
	if not RunState.in_run:
		_show_popup(text)
		return
	if won:
		RunState.advance()
		if RunState.is_complete():
			RunState.in_run = false
			_show_popup("Run Complete! You beat Chezzard.")
		else:
			get_tree().change_scene_to_file("res://Scenes/shop.tscn")
	else:
		RunState.in_run = false
		_show_popup("Run Over — Floor %d" % RunState.floor)


func _on_mode_chosen(vs_computer, mode_id, popup):
	# Resolve once (not GameModes.apply() + a separate modes() lookup) so a
	# per-game-randomized mode (e.g. chess960's layout) is consistent between
	# the board-flags pass and the build/start pass below.
	var m = GameModes.get_mode(mode_id)
	current_variant = GameModes.apply_config(board, m)  # board flags + static variant name
	popup.queue_free()
	_configure_and_start(m, vs_computer)


# Start the current run floor: your army vs the floor's enemy. In test_mode,
# it's against whichever enemy the Test Shop has picked (default: a plain
# standard army).
func _start_run_battle():
	var m = RunState.test_battle() if RunState.test_mode else RunState.current_battle()
	if m.has("desc"):
		_add_battle_note(m["name"], m["desc"], Color(1.0, 0.9, 0.6))
	if RunState.test_mode:
		if RunState.test_effect != "":
			_apply_floor_effect(m, RunState.test_effect)
	elif RunState.floor in RunState.WHEEL_FLOORS:
		var wheel = CurseWheel.new()
		wheel.slices = RunState.wheel_slices(m)
		add_child(wheel)
		_apply_floor_effect(m, await wheel.finished)
	current_variant = GameModes.apply_config(board, m)
	# Debug: test_hotseat (set by the shop's "Test vs Human" button) plays
	# this one battle human-vs-human instead of vs the AI, so an upgraded
	# piece's movement can be checked freely from either side.
	var vs_computer = not RunState.test_hotseat
	RunState.test_hotseat = false
	_configure_and_start(m, vs_computer)


# Apply a rolled effect and keep it on screen for the whole battle.
func _apply_floor_effect(m, id):
	var e = Globals.EFFECTS[id]
	var landed = RunState.apply_effect(m, id)
	if e["kind"] == "none":
		return
	_add_battle_note(e["name"], e["desc"] if landed else "Fizzled! (Cursebreaker)", CurseWheel.KIND_COLORS[e["kind"]][0].lightened(0.5))


var _battle_notes: VBoxContainer = null

# The enemy's rule and any wheel effect, stacked left of the board all battle.
func _add_battle_note(title, desc, color):
	if _battle_notes == null:
		var layer = CanvasLayer.new()
		add_child(layer)
		_battle_notes = VBoxContainer.new()
		_battle_notes.position = Vector2(16, 160)
		_battle_notes.add_theme_constant_override("separation", 16)
		layer.add_child(_battle_notes)
	var label = Label.new()
	label.text = "%s\n%s" % [title, desc]
	label.custom_minimum_size = Vector2(230, 0)
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.add_theme_font_size_override("font_size", 15)
	label.add_theme_color_override("font_color", color)
	_battle_notes.add_child(label)
	return label


var _spell_label: Label = null

# The spell Chezzard just cast, until he moves again.
func show_spell(text):
	if _spell_label == null:
		_spell_label = _add_battle_note("", "", Color(0.85, 0.6, 1.0))
		_spell_label.add_theme_font_size_override("font_size", 20)
	_spell_label.text = text


# Build and launch a battle from a mode/battle config dict.
func _configure_and_start(m, vs_computer):
	computer_opponent = vs_computer
	player_white = true
	board.computer_opponent = vs_computer
	board.player_white = true
	# Vs-computer Undo limiting: 1 baseline, +1 if the "mulligan" relic is
	# owned during a run (relics don't exist outside a run, so a standalone
	# "vs Computer" game from mode-select always gets exactly 1). Hotseat
	# games never consult this (see board.undo()).
	board.undo_charges_remaining = 1
	if RunState.in_run and RunState.has_relic("mulligan"):
		board.undo_charges_remaining += 1
	if m.get("no_undo", false):
		board.undo_charges_remaining = 0
	_elo_bonus = m.get("elo_bonus", 0)
	# Resolve the starting placements first, so the roster can be derived from them.
	var pl
	if m.has("placements"):
		pl = m["placements"]
	else:
		pl = VariantBuilder.layout_to_placements(m.get("layout", GameModes.default_layout()), board.width)
	var defectors = _apply_traitors(pl)
	var enum_to_char
	if m.get("generated", false):
		# Build a fresh variants.ini from the roster (explicit, else just the pieces
		# in play + promotion targets). Its letter map is shared with parsing.
		var roster = m.get("roster", VariantBuilder.roster_for_placements(pl)).duplicate()
		for e in m.get("extra_roster", []):  # pieces that can turn up mid-battle
			if e not in roster:
				roster.append(e)
		var build = VariantBuilder.build(roster, board.length, "generated", m.get("rules", []), m.get("royal_count", 1), board.width)
		_variant_path_override = VariantBuilder.write_variant_file(build["text"])
		current_variant = build["variant"]
		Globals.set_active_char_map(build["char_to_enum"], build["enum_to_char"])
		enum_to_char = build["enum_to_char"]
	else:
		_variant_path_override = ""
		Globals.reset_char_map()
		enum_to_char = Globals.default_enum_to_char()
	# Position always comes from the layout/placements — never a hardcoded FEN.
	board.generated_fen_string = VariantBuilder.placements_to_fen(pl, enum_to_char, board.width, board.length)
	board.test_materials = VariantBuilder.placements_materials(pl)
	board.test_modifiers = VariantBuilder.placements_modifiers(pl)
	board.build_board()
	if not defectors.is_empty():
		board.flash_message("Traitor! Your %s defected to the enemy" % ", ".join(defectors))
	_init_engine()


# Traitor modifier: each tagged (non-royal) White piece rolls once per battle
# to start on the enemy side instead -- its mirrored square if that's free,
# else the nearest free square on the enemy's half. Battle-only: this edits
# the placement list, never RunState.army, so it's back in your army next
# floor. Returns the names of the pieces that defected.
func _apply_traitors(pl):
	var occupied = {}
	for p in pl:
		occupied[p["sq"]] = true
	var defected = []
	for p in pl:
		if not p.get("white", true) or "traitor" not in p.get("modifiers", []):
			continue
		if Globals.PIECE_REGISTRY.get(p["piece"], {}).get("royal", false):
			continue
		if randf() >= Globals.MODIFIERS["traitor"]["chance"]:
			continue
		var target = _traitor_square(p, occupied)
		if target == "":
			continue
		occupied.erase(p["sq"])
		occupied[target] = true
		Globals.dprint("[traitor] %s at %s defects to %s" % [Globals.give_piece_name_from_piece_type(p["piece"]), p["sq"], target])
		p["sq"] = target
		p["white"] = false
		p.erase("modifiers")
		defected.append(Globals.give_piece_name_from_piece_type(p["piece"]).capitalize())
	return defected


func _traitor_square(p, occupied):
	var file = p["sq"].unicode_at(0) - "a".unicode_at(0)
	var rank = int(p["sq"].substr(1))
	var mirror_rank = board.length + 1 - rank
	var is_pawn = Globals.is_pawn_type(p["piece"])
	var best = ""
	var best_d = 999
	for r in range(board.length, floori(board.length / 2.0), -1):
		if is_pawn and (r == 1 or r == board.length):
			continue  # a pawn can't start on either back rank
		for f in board.width:
			var sq = "%s%d" % [String.chr(97 + f), r]
			if occupied.has(sq):
				continue
			var d = max(abs(f - file), abs(r - mirror_rank))
			if d < best_d:
				best_d = d
				best = sq
	return best


func _notification(what):
	if what == NOTIFICATION_WM_CLOSE_REQUEST:
		stop_stockfish()
		get_tree().quit() # default behavior


# Configure the engine once it's up.
func _init_engine():
	is_running = true
	send_to_stockfish("setoption name Debug Log File value debug.log")
	var vpath = _variant_path_override if _variant_path_override != "" else _variants_path()
	send_to_stockfish("setoption name VariantPath value " + vpath)
	send_to_stockfish("setoption name UCI_Variant value " + current_variant)
	# Difficulty ramps per floor via the engine's own calibrated UCI_Elo option
	# (RunState.floor_elo() ramps the chosen tier's start->end across the run
	# plus a fresh +/-100 roll every floor; elo_to_uci_elo() clamps to what
	# the engine will actually accept, 500-2850).
	if RunState.in_run:
		var target_elo = RunState.floor_elo(RunState.floor) + _elo_bonus
		if RunState.has_relic("sleeping_draught"):
			target_elo -= 100
		var uci_elo = RunState.elo_to_uci_elo(target_elo)
		send_to_stockfish("setoption name UCI_LimitStrength value true")
		send_to_stockfish("setoption name UCI_Elo value " + str(uci_elo))
		Globals.dprint("[difficulty] floor %d (%s) target Elo %d -> UCI_Elo %d" % [RunState.floor, RunState.difficulty_tier, target_elo, uci_elo])

	if board.generated_fen_string.length() > 0:
		# Use the generated FEN (stones become "*" wall squares the engine respects).
		# No throwaway "position startpos" first -- it was immediately overwritten
		# by this line anyway (dead), and for a king-less variant (e.g. Atomic-style
		# modes with "king = -") it's actively harmful: "startpos" falls back to the
		# variant's inherited default startFen (standard chess, from the ":chess"
		# parent), which still contains a literal K/k -- no longer a valid piece
		# once the variant strips king, so parsing it could corrupt engine state
		# before the real FEN below ever gets sent.
		send_to_stockfish("position fen " + board.generate_fen_string())
	else:
		send_to_stockfish(start_position_string)
	send_to_stockfish(start_game_string)

	var timer = Timer.new()
	timer.wait_time = .2
	timer.one_shot = true
	timer.timeout.connect(perft)
	add_child(timer)
	timer.start()


# Copy the bundled variants.ini to a real filesystem path so the native engine
# (which can't read res:// inside an .apk/.ipa) can open it. The globalized
# user:// path is absolute, so it also works for the desktop subprocess.
func _variants_path() -> String:
	var dst := "user://variants.ini"
	var src := "res://Engine/variants.ini"
	var fin := FileAccess.open(src, FileAccess.READ)
	if fin:
		var text := fin.get_as_text()
		fin.close()
		var fout := FileAccess.open(dst, FileAccess.WRITE)
		if fout:
			fout.store_string(text)
			fout.close()
	else:
		push_error("[board_container] could not read " + src + " (make sure *.ini is included in export)")
	return ProjectSettings.globalize_path(dst)


# Lines from "eval"'s verbose per-term breakdown table -- zero diagnostic
# value for move/position debugging, pure noise. "Final evaluation" is kept
# (handy when reading a trace).
const _NOISY_LINE_MARKERS = ["info string", "Contributing terms", "+---", "|", "Classical evaluation"]
func _is_noisy_line(line: String) -> bool:
	if line.strip_edges() == "":
		return true
	for marker in _NOISY_LINE_MARKERS:
		if line.begins_with(marker) or marker in line:
			return true
	return false

# Per-line handler. Both engine backends deliver one UCI line at a time.
func _on_engine_line(line: String) -> void:
	if not _is_noisy_line(line):
		Globals.dprint("[uci] << " + line)
	if line.begins_with("C:\\Users"):
		print("CRASHED")
		return

	if line.begins_with("bestmove"):
		if computer_opponent and board.is_computer_turn():
			if line.split(" ")[1] == "(none)":
				return  # no legal move (mate/stalemate) — game-over/cascade handles it
			thread_timer.start()
			await thread_timer.timeout

			var winning = board.third_check_move()
			if not winning.is_empty():
				board.call_deferred("move", winning[0], winning[1])
				return

			# Necromancer drop, e.g. "Q@d4": a piece from the hand, not a move.
			var best = line.split(" ")[1]
			if "@" in best:
				board.call_deferred("drop_piece", best.split("@")[0], best.split("@")[1])
				return
			var computer_move = board.get_array_of_individual_moves_from_fen_string(best)
			board.call_deferred("move", computer_move[0], computer_move[1])
		return

	# Legal-move line from "go perft 1", e.g. "e2e4: 1".
	if regex.search(line):
		if line not in legal_moves:
			legal_moves.append(line)
		return

	# End of the perft listing -> publish the collected legal moves.
	if line.begins_with("Nodes searched"):
		if not promotion:
			board.call_deferred("on_perft_done", legal_moves.duplicate(), line == "Nodes searched: 0")
		legal_moves.clear()
		return


func perft():
	send_to_stockfish("go perft 1")


# Send a command to the engine. Kept under this name so board.gd is unchanged.
func send_to_stockfish(command: String):
	Globals.dprint("[uci] >> " + command)
	if is_running and engine:
		engine.send(command)


# Stop the engine.
func stop_stockfish():
	is_running = false
	if engine:
		engine.stop()
	print("Engine stopped.")
