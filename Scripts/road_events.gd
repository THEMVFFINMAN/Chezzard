extends RefCounted

# The "?" encounters on the road. build(id) returns
#   {"title", "text", "options": [{"label", "cost" (gold needed, optional), "apply"}]}
# where "apply" does the deed and returns the line shown afterwards. Pieces are
# rolled up front, so every button says exactly what it will do to whom.
# Only the Crown Fitter ever touches your king.
# To add one: write its branch in build() and put its title in TITLES.

const LEAVE = "You walk on. Probably wise."


const Progress = preload("res://Scripts/progress.gd")

const TITLES = {
	"deal": "A Deal in the Dark",
	"altar": "The Hungry Altar",
	"dice": "Goblin Dice",
	"mirror": "The Wobbly Mirror",
	"chest": "A Suspicious Chest",
	"giraffe": "It Followed You Home",
	"clone": "The Clone Vat",
	"pond": "The Quiet Pond",
	"troll": "The Toll Troll",
	"spy": "A Spy in the Bushes",
	"pawnshop": "The Pawn Shop",
	"fusion": "The Fusion Machine",
	"blacksmith": "The Wandering Blacksmith",
	"tattoo": "The Tattoo Artist",
	"guard": "The Sleeping Guard",
	"door": "A Very Small Door",
	"graveyard": "The Old Graveyard",
	"wheel": "Chezzard's Old Wheel",
	"boxing": "The Boxing Ring",
	"potions": "The Potion Seller",
	"library": "The Forbidden Library",
	"matchmaker": "The Matchmaker",
	"frozen": "The Frozen Soldier",
	"collector": "The Relic Collector",
	"taxes": "The Tax Office",
	"goblins": "Goblin Volunteers",
	"traveller": "The Time Traveller",
	"crown": "The Crown Fitter",
}

# Upgrades that change how a piece fights, for the encounters that hand one out.
const GIFTS = ["double", "vampiric", "phoenix", "bodyguard", "zombie", "martyr", "avenger", "sanctuary",
	"recall", "swap", "berserker", "mimic", "thick_skin", "buddy_system", "stubborn", "last_words", "coward", "decoy"]


# Every encounter that would actually offer something right now.
static func available() -> Array:
	return TITLES.keys().filter(func(id): return build(id)["options"].any(func(o): return not o.has("leave")))


static func build(id) -> Dictionary:
	var options = []
	var text = ""
	var leave = "Leave"  # "" = there's no walking away
	match id:
		"deal":
			text = "A hooded figure opens its coat. Everything inside is glowing, and some of it is growling. \"No gold. Just a little... side effect.\""
			for d in _deals().slice(0, 3):
				options.append({"label": "%s: %s. But: %s." % [_name(d["slot"]), d["gain"], _curse_text(d["curse"])], "apply": func():
					d["apply"].call()
					RunState.add_modifier(d["slot"]["rank"], d["slot"]["file"], d["curse"])
					RunState.took_deal()
					return "\"Pleasure doing business.\" When you look back, there's nobody there."})
		"altar":
			text = "An old stone altar with a bowl on top. The bowl licks its lips."
			var big = _pieces(func(s): return Globals.piece_value(s["piece"]) >= 3).pop_front()
			var relics = Progress.relics().filter(func(r): return not RunState.has_relic(r))
			if big != null and not relics.is_empty():
				options.append({"label": "Feed it your %s for a random relic" % _name(big), "apply": func():
					RunState.lose_piece(_origin(big))
					var r = relics.pick_random()
					RunState.add_relic(r)
					return "Crunch. It burps up %s: %s." % [Globals.RELICS[r]["name"], Globals.RELICS[r]["desc"]]})
			var pawns = _pieces(func(s): return Globals.is_pawn_type(s["piece"]))
			if not pawns.is_empty():
				var p = pawns.pick_random()
				options.append({"label": "Feed it your %s for 40 gold" % _name(p), "apply": func():
					RunState.lose_piece(_origin(p))
					RunState.add_gold(40, "altar")
					return "A light snack. It coughs up 40 gold."})
		"dice":
			text = "A goblin shakes a cup. \"Double or nothing! Better than double! Very honest dice!\""
			for bet in [30, 60]:
				options.append({"label": "Bet %d gold: half the time you win %d" % [bet, int(bet * 2.5)], "cost": bet, "apply": func():
					RunState.add_gold(-bet, "dice")
					if randf() < 0.5:
						RunState.add_gold(int(bet * 2.5), "dice")
						return "You win %d gold! The goblin checks his own dice in horror." % int(bet * 2.5)
					return "You lose. \"Very honest dice,\" says the goblin, leaving quickly."})
		"mirror":
			text = "Whoever steps into this mirror comes out as somebody else. About as strong. Probably."
			var spots = _pieces(func(s): return _mirror_pool(s["piece"]).size() > 0)
			for s in spots.slice(0, 2):
				options.append({"label": "Push your %s through" % _name(s), "apply": func():
					var became = _mirror_pool(s["piece"]).pick_random()
					RunState.transform(s["rank"], s["file"], became)
					return "Your %s climbs out as %s." % [_type(s["piece"]), _a(became)]})
		"chest":
			text = "It's just sitting there in the road. It's humming."
			options.append({"label": "Open it: 70 gold, but one random piece gets cursed", "apply": func():
				RunState.add_gold(70, "chest")
				var picks = _pieces(func(_s): return true)
				picks.shuffle()
				for s in picks:
					var c = curse_for("", s["piece"], _mods(s))
					if c != "":
						RunState.add_modifier(s["rank"], s["file"], c)
						return "70 gold! And a puff of green smoke. Your %s: %s." % [_name(s), _curse_text(c)]
				return "70 gold! The green smoke can't find anyone to bother."})
		"giraffe":
			text = "A giraffe has been walking behind you for an hour. It seems to think it's hired."
			if not RunState.growth_slots().is_empty():
				options.append({"label": "Keep it: a Giraffe joins your army", "apply": func():
					RunState.grow_piece(RunState.growth_slots().pick_random()["file"], Globals.Piece_Type_ENUMs.GIRAFFE)
					return "It salutes. Giraffes can't salute, but it tries."})
			options.append({"label": "Sell it to a passing circus for 25 gold", "apply": func():
				RunState.add_gold(25, "giraffe")
				return "25 gold. It looks back at you the whole way down the road."})
		"clone":
			text = "It bubbles. A sign says COPIES MADE, LOYALTY NOT INCLUDED."
			for s in _pieces(func(s): return not RunState.growth_slots().is_empty() and Globals.piece_value(s["piece"]) <= 5 and not Globals.is_pawn_type(s["piece"])).slice(0, 2):
				options.append({"label": "Copy your %s. The copy is a Traitor: %s" % [_name(s), Globals.MODIFIERS["traitor"]["desc"]], "apply": func():
					var file = RunState.growth_slots().pick_random()["file"]
					RunState.grow_piece(file, s["piece"])
					RunState.add_modifier(RunState.GROWTH_ROW, file, "traitor")
					return "A second %s climbs out and gives you a look you don't like." % _type(s["piece"])})
		"pond":
			text = "Clear water, no goblins. For once, something out here is just nice."
			options = _pond_options()
		"troll":
			text = "A troll sits on the bridge. \"Toll,\" he says, holding out a hand the size of a door."
			options.append({"label": "Pay 25 gold: he carries you to the enemy's tent, and they play sleepily (200 Elo weaker) next fight", "cost": 25, "apply": func():
				RunState.add_gold(-25, "troll")
				RunState.road_perk("elo", -200, "Asleep: the enemy plays 200 Elo weaker.")
				return "He tucks your whole army under one arm. You arrive at midnight, very quietly."})
			var snack = _pieces(func(s): return Globals.is_pawn_type(s["piece"])).pop_front()
			if snack != null:
				options.append({"label": "Refuse. Half the time he backs down and drops 60 gold, half the time he eats your %s" % _name(snack), "apply": func():
					if randf() < 0.5:
						RunState.add_gold(60, "troll")
						return "He bursts into tears and runs off, dropping 60 gold."
					RunState.lose_piece(_origin(snack))
					return "Gulp. \"Toll paid,\" says the troll."})
		"spy":
			text = "The bush whispers: \"Psst. For a price, one of theirs doesn't wake up tomorrow.\""
			for t in RunState.spy_targets():
				options.append({"label": "30 gold: the enemy starts without one %s" % _type(t), "cost": 30, "apply": func():
					RunState.add_gold(-30, "spy")
					RunState.road_perk("remove", t, "Sabotage: one enemy %s never showed up." % _type(t))
					return "The bush nods and shuffles away."})
		"pawnshop":
			text = "\"Yes, we've heard the joke,\" says the owner."
			for s in _pieces(func(_s): return true).slice(0, 3):
				var price = 15 + 12 * int(Globals.piece_value(s["piece"]))
				options.append({"label": "Sell your %s for %d gold" % [_name(s), price], "apply": func():
					RunState.lose_piece(_origin(s))
					RunState.add_gold(price, "pawnshop")
					return "%d gold. Your %s waves from the shop window." % [price, _type(s["piece"])]})
		"fusion":
			text = "Two doors in, one door out. The manual is just the word SORRY."
			for f in _fusions().slice(0, 3):
				options.append({"label": "Put in your %s and your %s: out comes %s" % [_name(f["keep"]), _name(f["used"]), _a(f["to"])], "apply": func():
					RunState.lose_piece(_origin(f["used"]))
					RunState.transform(f["keep"]["rank"], f["keep"]["file"], f["to"])
					return "Clunk. Whirr. Out steps %s." % _a(f["to"])})
		"blacksmith":
			text = "\"Hold still,\" she tells your army. \"First one's free.\""
			for m in ["diamond", "glass", "iron"]:
				var s = _pieces(func(s): return _cell(s).get("material", "") == "").pop_front()
				if s != null:
					options.append({"label": "Make your %s %s (%s)" % [_name(s), m.capitalize(), {
							"diamond": "+150% capture gold", "glass": "4x capture gold, 25% chance to break", "iron": "uncapturable, but can't capture"}[m]], "apply": func():
						RunState.set_material(s["rank"], s["file"], m)
						return "Your %s is %s now, and won't stop admiring itself." % [_type(s["piece"]), m]})
		"tattoo":
			text = "He has a needle, a steady hand and no interest in what you want."
			for s in _pieces(func(s): return _gift(s) != "").slice(0, 2):
				options.append({"label": "Your %s gets a tattoo. Artist's choice: usually good, 1 in 4 is a curse" % _name(s), "apply": func():
					var ink = curse_for("", s["piece"], _mods(s)) if randf() < 0.25 else ""
					if ink == "":
						ink = _gift(s)
					RunState.add_modifier(s["rank"], s["file"], ink)
					return "It says %s." % _curse_text(ink)})
		"guard":
			text = "The enemy's lookout is snoring. His gold is right there. So is his horn."
			options.append({"label": "Take his gold: +60, but half the time he wakes up and the enemy is ready for you (150 Elo stronger)", "apply": func():
				RunState.add_gold(60, "guard")
				if randf() < 0.5:
					RunState.road_perk("elo", 150, "Alarm raised: the enemy plays 150 Elo stronger.")
					return "You get the 60 gold. You also get a very loud horn."
				return "60 gold, and he only rolls over."})
			options.append({"label": "Steal the horn: the enemy plays 100 Elo weaker next fight", "apply": func():
				RunState.road_perk("elo", -100, "No alarm: the enemy plays 100 Elo weaker.")
				return "Nobody will be sounding this one."})
		"door":
			text = "It's in the side of a hill, and only a pawn would fit. There's light behind it, and chewing noises."
			for s in _pieces(func(s): return Globals.is_pawn_type(s["piece"])).slice(0, 1):
				options.append({"label": "Send in your %s. It comes back a Queen, comes back rich, or doesn't come back" % _name(s), "apply": func():
					match randi() % 3:
						0:
							RunState.transform(s["rank"], s["file"], Globals.Piece_Type_ENUMs.QUEEN)
							return "The door bursts open. She has a crown now. She won't talk about it."
						1:
							RunState.add_gold(80, "door")
							return "It crawls out dragging 80 gold."
					RunState.lose_piece(_origin(s))
					return "The chewing stops. The light goes out."})
		"graveyard":
			text = "Fresh dirt, cheap shovels, no witnesses."
			var lost = RunState.lost_slots()
			lost.shuffle()
			if not lost.is_empty():
				var grave = lost[0]
				grave["piece"] = RunState.piece_at(grave["rank"], grave["file"])
				options.append({"label": "Dig up your old %s. It comes back a Zombie" % _name(grave), "apply": func():
					RunState.lost_origins.erase(grave["origin"])
					if not Globals.is_royal(grave["piece"]):
						RunState.add_modifier(grave["rank"], grave["file"], "zombie")
					return "It's back. It smells, but it's back."})
			options.append({"label": "Rob the rich graves: 70 gold, but something follows you (Hollow Crown next fight: marked pieces must move or shatter)", "apply": func():
				RunState.add_gold(70, "graveyard")
				RunState.road_perk("hollow_crown", true, "Haunted: every 3 turns one of your pieces is marked. Move it in time, or it shatters for good.")
				return "70 gold. You keep hearing footsteps that stop when you do."})
		"wheel":
			text = "He threw it out because it was \"too fair\". It still spins."
			options.append({"label": "Spin it: gold, a relic, a promotion, a curse or a bill. All equally likely", "apply": func(): return _spin()})
		"boxing":
			text = "\"Anyone wanna fight Big Gorm?\" Big Gorm is a rook with arms."
			for s in _pieces(func(_s): return true).slice(0, 3):
				var odds = mini(30 + 8 * int(Globals.piece_value(s["piece"])), 85)
				options.append({"label": "Your %s steps in: %d%% to win 90 gold, or it ends up cursed" % [_name(s), odds], "apply": func():
					if randi() % 100 < odds:
						RunState.add_gold(90, "boxing")
						return "KNOCKOUT! 90 gold, and Big Gorm asks for an autograph."
					return "Down in one. " + _curse(s)})
		"potions":
			text = "\"My potions are too strong for you, traveller.\" None of them have labels."
			var drinkers = _pieces(func(s): return not Globals.is_pawn_type(s["piece"]))
			var colours = ["red", "blue", "green"]
			for i in mini(3, drinkers.size()):
				var s = drinkers[i]
				options.append({"label": "20 gold: your %s drinks the %s one" % [_name(s), colours[i]], "cost": 20, "apply": func():
					RunState.add_gold(-20, "potion")
					return _potion(s)})
		"library":
			text = "The books are chained up. Some of them are chained up twice. You have time to read one."
			var readers = _pieces(func(s): return _gift(s) != "")
			for s in readers.slice(0, 3):
				var m = _gift(s)
				options.append({"label": "35 gold: your %s learns %s" % [_name(s), _curse_text(m)], "cost": 35, "apply": func():
					RunState.add_gold(-35, "library")
					RunState.add_modifier(s["rank"], s["file"], m)
					return "Your %s closes the book slowly. It knows things now." % _type(s["piece"])})
		"matchmaker":
			text = "\"Oh, these two. DEFINITELY these two.\""
			var single = _pieces(func(s): return "twin" not in _mods(s))
			for i in range(0, mini(4, single.size() - 1), 2):
				var a = single[i]
				var b = single[i + 1]
				options.append({"label": "Pair up your %s and your %s as Twins (double capture gold while both are alive)" % [_name(a), _name(b)], "apply": func():
					RunState.add_twins(a["rank"], a["file"], b["rank"], b["file"])
					return "They've already finished each other's sentences. It's unbearable."})
		"frozen":
			text = "There's somebody inside this block of ice. You can't make out what they are, but they're saluting."
			if not RunState.growth_slots().is_empty():
				options.append({"label": "Thaw them out: a mystery piece joins you, as a Slow Starter (%s)" % Globals.MODIFIERS["slow_starter"]["desc"], "apply": func():
					var type = Globals.WHEEL_PIECES.filter(func(t): return Globals.piece_value(t) <= 5).pick_random()
					var file = RunState.growth_slots().pick_random()["file"]
					RunState.grow_piece(file, type)
					RunState.add_modifier(RunState.GROWTH_ROW, file, "slow_starter")
					return "A %s! \"Is the war over?\" it asks. Awkward." % _type(type)})
				options.append({"label": "Pick their pockets: 30 gold", "apply": func():
					RunState.add_gold(30, "frozen")
					return "30 very cold gold. The salute now feels pointed."})
		"collector":
			text = "She looks straight past you at your bag. \"Is that ORIGINAL?\""
			var others = Progress.relics().filter(func(r): return not RunState.has_relic(r))
			if not RunState.relics.is_empty():
				var mine = RunState.relics.pick_random()
				if not others.is_empty():
					options.append({"label": "Swap your %s for a mystery relic and 25 gold" % Globals.RELICS[mine]["name"], "apply": func():
						var got = others.pick_random()
						RunState.relics.erase(mine)
						RunState.add_relic(got)
						RunState.add_gold(25, "collector")
						return "You get %s: %s." % [Globals.RELICS[got]["name"], Globals.RELICS[got]["desc"]]})
				options.append({"label": "Sell her your %s for 90 gold" % Globals.RELICS[mine]["name"], "apply": func():
					RunState.relics.erase(mine)
					RunState.add_gold(90, "collector")
					return "She hugs it. 90 gold."})
		"taxes":
			text = "Somehow, out here in the wilderness, there is a tax office. It has seen you."
			leave = ""
			var due = int(RunState.gold / 5.0)
			var pawns = _pieces(func(s): return Globals.is_pawn_type(s["piece"])).size()
			options.append({"label": "File honestly: pay %d gold, a fifth of what you have" % due, "apply": func():
				RunState.add_gold(-due, "taxes")
				return "\"Everything seems to be in order.\" You feel empty."})
			options.append({"label": "Claim all %d pawns as your children: 60%% you get %d gold, 40%% you're caught and pay double" % [pawns, 7 * pawns], "apply": func():
				if randf() < 0.6:
					RunState.add_gold(7 * pawns, "taxes")
					return "\"What a lovely big family.\" You get %d gold back." % (7 * pawns)
				RunState.add_gold(-2 * due, "taxes")
				return "\"This one has a beard.\" You pay %d gold." % (2 * due)})
		"goblins":
			text = "Two goblins in pawn costumes. \"We is definitely pawns. We is very brave.\""
			if RunState.growth_slots().size() >= 2:
				options.append({"label": "Hire them: 2 free Short Pawns, both Wimps (%s)" % Globals.MODIFIERS["wimp"]["desc"], "apply": func():
					for i in 2:
						var file = RunState.growth_slots().pick_random()["file"]
						RunState.grow_piece(file, Globals.Piece_Type_ENUMs.SHORTPAWN)
						RunState.add_modifier(RunState.GROWTH_ROW, file, "wimp")
					return "They salute, and hit each other in the face doing it."})
				options.append({"label": "Report them for the reward: 20 gold", "apply": func():
					RunState.add_gold(20, "goblins")
					return "\"We is betrayed!\" 20 gold."})
		"traveller":
			text = "It's you, but older, with a worse haircut. \"No time to explain. Well, some time.\""
			options.append({"label": "Borrow from the future: 70 gold now, but your next win pays 100 less", "apply": func():
				RunState.add_gold(70, "traveller")
				RunState.road_perk("win_bonus", -100, "Borrowed: this win pays 100 gold less.")
				return "\"I remember this,\" they sigh. \"I was broke for a week.\""})
			options.append({"label": "Invest 40 gold: your next win pays 110 more", "cost": 40, "apply": func():
				RunState.add_gold(-40, "traveller")
				RunState.road_perk("win_bonus", 110, "Invested: win this and get 110 extra gold.")
				return "\"Good. Now just don't lose.\" They fade out, looking worried."})
		"crown":
			text = "\"A Prince? At YOUR age?\""
			for s in RunState.army_slots():
				if s["piece"] == Globals.Piece_Type_ENUMs.PRINCE:
					options.append({"label": "20 gold: your Prince becomes a King (he can step diagonally, and castle)", "cost": 20, "apply": func():
						RunState.add_gold(-20, "crown")
						RunState.transform(s["rank"], s["file"], Globals.Piece_Type_ENUMs.KING)
						return "It fits. He's already asking for a bigger chair."})
	if leave != "":
		options.append({"label": leave, "leave": true, "apply": func(): return LEAVE})
	return {"title": TITLES[id], "text": text, "options": options}


static func _pond_options() -> Array:
	var out = []
	var cursed = _pieces(func(s): return _mods(s).any(func(m): return m in Globals.CURSES))
	if not cursed.is_empty():
		var s = cursed[0]
		out.append({"label": "Wash every curse off your %s" % _name(s), "apply": func():
			for c in Globals.CURSES:
				RunState.remove_modifier(s["rank"], s["file"], c)
			return "Your %s comes out sparkling." % _type(s["piece"])})
	var short = _pieces(func(s): return Globals.BIG_UPGRADES.has(s["piece"]) and not Globals.is_pawn_type(s["piece"]))
	if not short.is_empty():
		var s = short[0]
		out.append({"label": "Let your %s drink: it grows to full size" % _name(s), "apply": func():
			RunState.transform(s["rank"], s["file"], Globals.BIG_UPGRADES[s["piece"]])
			return "Gulp. It's a %s now." % _type(Globals.BIG_UPGRADES[s["piece"]])})
	var lost = RunState.lost_slots()
	if not lost.is_empty():
		out.append({"label": "Fish around: a Short Pawn fills one of your lost slots", "apply": func():
			RunState.add_pawn(lost[0]["rank"], lost[0]["file"])
			return "You pull out a very wet Short Pawn."})
	return out


# --- Curses ---

# A random curse that makes sense on this piece with this upgrade ("" if none).
static func curse_for(upgrade, piece, mods) -> String:
	var ok = Globals.CURSES.filter(func(c): return Globals.curse_fits(c, upgrade, piece, mods))
	return "" if ok.is_empty() else ok.pick_random()


# Shuffled {"slot", "gain", "curse", "apply"}: one real deal for each piece that has any.
static func _deals() -> Array:
	var out = []
	for s in _pieces(func(_s): return true):
		var mods = _mods(s)
		var offers = []
		for key in ["knight", "bishop", "rook", "queen", "rider"]:
			var to = Globals.MOVEMENT_UPGRADES[key].get(s["piece"])
			if to != null and not Globals.is_royal(to):
				offers.append({"to": to, "upgrade": key, "gain": "becomes %s" % _a(to)})
		for m in ["double", "vampiric", "phoenix", "avenger"]:
			if Globals.trait_fits(m, mods):
				offers.append({"to": s["piece"], "upgrade": m, "gain": "%s (%s)" % [m.capitalize(), Globals.MODIFIERS[m]["desc"]]})
		offers.shuffle()
		for o in offers:
			var c = curse_for(o["upgrade"], o["to"], mods)
			if c == "":
				continue
			out.append({"slot": s, "gain": o["gain"], "curse": c, "apply": func():
				if o["to"] != s["piece"]:
					RunState.transform(s["rank"], s["file"], o["to"])
				else:
					RunState.add_modifier(s["rank"], s["file"], o["upgrade"])})
			break
	return out


# --- Bigger outcomes ---

static func _curse(s) -> String:
	var c = curse_for("", s["piece"], _mods(s))
	if c == "":
		return "Your %s shrugs it off." % _type(s["piece"])
	RunState.add_modifier(s["rank"], s["file"], c)
	return "Your %s is now %s." % [_name(s), _curse_text(c)]


# A random fighting upgrade this piece could use ("" if none).
static func _gift(s) -> String:
	var mods = _mods(s)
	var ok = GIFTS.filter(func(g): return Globals.trait_fits(g, mods) and mods.all(func(m):
		return m not in Globals.CURSES or Globals.curse_fits(m, g, s["piece"], mods.filter(func(x): return x != m))))
	return "" if ok.is_empty() else ok.pick_random()


static func _spin() -> String:
	match randi() % 5:
		0:
			RunState.add_gold(100, "wheel")
			return "Clack, clack, clack... GOLD! 100 of it."
		1:
			var left = Progress.relics().filter(func(r): return not RunState.has_relic(r))
			if not left.is_empty():
				var r = left.pick_random()
				RunState.add_relic(r)
				return "Clack, clack, clack... a relic! %s: %s." % [Globals.RELICS[r]["name"], Globals.RELICS[r]["desc"]]
		2:
			var short = _pieces(func(s): return Globals.BIG_UPGRADES.has(s["piece"]))
			if not short.is_empty():
				var s = short[0]
				RunState.transform(s["rank"], s["file"], Globals.BIG_UPGRADES[s["piece"]])
				return "Clack, clack, clack... a promotion! Your %s is now a %s." % [_name(s), _type(Globals.BIG_UPGRADES[s["piece"]])]
		3:
			return "Clack, clack, clack... uh oh. " + _curse(_pieces(func(_s): return true)[0])
	var bill = mini(30, RunState.gold)
	RunState.add_gold(-bill, "wheel")
	return "Clack, clack, clack... it's a bill for the wheel. You pay %d gold." % bill


static func _potion(s) -> String:
	match randi() % 4:
		0:
			return "It tastes like regret. " + _curse(s)
		1:
			if Globals.BIG_UPGRADES.has(s["piece"]):
				RunState.transform(s["rank"], s["file"], Globals.BIG_UPGRADES[s["piece"]])
				return "It shoots up! Your %s is a %s now." % [_type(s["piece"]), _type(Globals.BIG_UPGRADES[s["piece"]])]
		2:
			var pool = _mirror_pool(s["piece"])
			if not pool.is_empty():
				var to = pool.pick_random()
				RunState.transform(s["rank"], s["file"], to)
				return "Its bones make a noise. Your %s is %s now." % [_type(s["piece"]), _a(to)]
	var g = _gift(s)
	if g == "":
		return "It burps. Nothing else happens."
	RunState.add_modifier(s["rank"], s["file"], g)
	return "Strong stuff! Your %s now has %s." % [_name(s), _curse_text(g)]


# Every {"keep", "used", "to"}: a full-size piece absorbing another's moves.
static func _fusions() -> Array:
	var E = Globals.Piece_Type_ENUMs
	var key = {E.KNIGHT: "knight", E.BISHOP: "bishop", E.ROOK: "rook"}
	var out = []
	var big = _pieces(func(s): return not Globals.is_pawn_type(s["piece"]) and not Globals.BIG_UPGRADES.has(s["piece"]))
	for used in big:
		if not key.has(used["piece"]):
			continue
		for keep in big:
			var to = Globals.MOVEMENT_UPGRADES[key[used["piece"]]].get(keep["piece"])
			if keep != used and to != null and not Globals.is_royal(to):
				out.append({"keep": keep, "used": used, "to": to})
	out.shuffle()
	return out


# --- Helpers ---

# Your non-royal pieces that pass `test`, shuffled.
static func _pieces(test: Callable) -> Array:
	var out = RunState.army_slots().filter(func(s): return not Globals.is_royal(s["piece"]) and test.call(s))
	out.shuffle()
	return out


static func _mirror_pool(piece) -> Array:
	var v = Globals.piece_value(piece)
	if Globals.is_pawn_type(piece):
		return []
	return Globals.WHEEL_PIECES.filter(func(t): return t != piece and absf(Globals.piece_value(t) - v) <= 2)


static func _cell(s) -> Dictionary:
	var cell = RunState.army[s["rank"]][s["file"]]
	return cell if cell is Dictionary else {}


static func _mods(s) -> Array:
	return _cell(s).get("modifiers", [])


static func _origin(s) -> String:
	return "%s%d" % [String.chr(97 + s["file"]), s["rank"]]


static func _type(piece) -> String:
	var n = Globals.give_piece_name_from_piece_type(piece)
	return "Short " + n.substr(5).capitalize() if n.begins_with("short") else n.capitalize()


static func _a(piece) -> String:
	var t = _type(piece)
	return ("an " if t[0] in "AEIOU" else "a ") + t


static func _name(s) -> String:
	return "%s on %s" % [_type(s["piece"]), _origin(s)]


static func _curse_text(c) -> String:
	return "%s (%s)" % [c.capitalize(), Globals.MODIFIERS[c]["desc"]]
