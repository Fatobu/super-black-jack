class_name TalismanEffects
extends RefCounted
## Эффекты талисманов на расчёт руки. Мелкие правила («Трос», «Полис», «Купон» и т. п.)
## срабатывают по месту в game_state.gd.


## Прибавки к множителю выигравшей руки: массив {id, label, delta}.
static func win_bonuses(game: GameState, hand: GameState.Hand) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var cards := hand.cards
	var suit_counts: Array[int] = [0, 0, 0, 0]
	var aces := 0
	var reds := 0
	var golden := false
	var real := 0  # карты без джокеров
	for card in cards:
		if card.is_joker():
			continue
		real += 1
		suit_counts[card.suit] += 1
		aces += int(card.rank == 1)
		reds += int(card.is_red())
		golden = golden or card.golden

	if game.has_talisman("hot") and game.streak > 0:
		_add(out, "hot", "серия", 0.2 * game.streak)
	if game.has_talisman("crowd") and cards.size() > 3:
		_add(out, "crowd", "толпа", (0.25 if game.boss == "fuse" else 0.5) * (cards.size() - 3))
	if game.has_talisman("ladder") and _has_ladder(cards):
		_add(out, "ladder", "лестница", 1.5)
	if game.has_talisman("lead") and aces > 0:
		_add(out, "lead", "тузы", aces)
	if game.has_talisman("snow") and game.snow > 0:
		_add(out, "snow", "снежный ком", 0.1 * game.snow)
	if game.has_talisman("brand") and cards.size() > 1 and real > 0:
		var lead: int = suit_counts.max()
		if lead >= real * 0.6:
			var tail := clampi(lead - 2, 0, 3)
			var pure := 0.5 if lead == real and game.boss != "motley" else 0.0
			_add(out, "brand", "клеймо", 0.5 + 0.25 * tail + pure)
			if tail > 0 and game.boss == "wash":
				_add(out, "wash", "смывка", -0.5 * tail)
	if game.has_talisman("frame") and golden:
		_add(out, "frame", "золото", 0.5)
	if game.has_talisman("twins") and hand.pair:
		_add(out, "twins", "близнецы", 0.5 if game.boss == "dupes" else 1.0)
	if game.has_talisman("rainbow") and not suit_counts.has(0):
		_add(out, "rainbow", "радуга", 2.0)
	if game.has_talisman("mono") and real > 1 and real == cards.size() and (reds == 0 or reds == real):
		_add(out, "mono", "один цвет", 1.0)
	if game.has_talisman("allin") and game.hands_left == 0:
		_add(out, "allin", "ва-банк", 2.0)
	for suit in game.cults:
		if suit_counts[suit] > 0:
			_add(out, "cult", "культ %s" % Blackjack.SUITS[suit], 0.5)
	if game.has_rule("short"):
		_add(out, "short", "короткая ночь", 1.0)
	if game.has_rule("blind"):
		_add(out, "blind", "вслепую", 0.75)
	for bonus in out:
		bonus["delta"] *= game.uses(bonus["id"])
	return out


## Награды после победы: золото и изменения колоды.
static func after_win(game: GameState, hand: GameState.Hand, out: GameState.HandResult, result: GameState.RoundResult) -> void:
	var cards := hand.cards
	if out.blackjack:
		if game.has_talisman("bank"):
			_gold(game, result, "bank", 1)
		if game.has_talisman("snow"):
			game.snow += 1
			result.fired.append("snow")
	if game.has_talisman("humble") and out.total <= 17:
		_gold(game, result, "humble", 2)
	var sevens := 0
	for card in cards:
		sevens += int(card.rank == 7)
	if game.has_talisman("seven") and sevens > 0:
		_gold(game, result, "seven", sevens)
	if game.has_talisman("xerox"):
		var real := cards.filter(func(card: Blackjack.Card) -> bool: return not card.is_joker())
		if not real.is_empty():
			var copied: Blackjack.Card = real.pick_random()
			game.deck.append(copied.copy())
			result.fired.append("xerox")
			result.notes.append("Ксерокс: в колоду %s" % copied.title())
	if game.has_talisman("brush"):
		for i in game.uses("brush"):
			_paint(game, hand, result)


## Последствия проигрыша. Ставка к этому моменту уже списана.
static func after_loss(game: GameState, hand: GameState.Hand, out: GameState.HandResult, result: GameState.RoundResult) -> void:
	if game.has_talisman("allin") and game.hands_left == 0:
		var extra := mini(hand.bet, game.chips)
		game.chips -= extra
		out.amount -= extra
		result.fired.append("allin")
	if game.has_talisman("policy"):
		var back := floori(hand.bet / 2.0)
		game.chips += back
		out.amount += back
		result.fired.append("policy")
	if game.has_talisman("consol") and out.outcome == GameState.Outcome.BUST:
		_gold(game, result, "consol", 1)


static func night_gold(game: GameState) -> int:
	return mini(5, floori(game.gold / 5.0)) * game.uses("interest") if game.has_talisman("interest") else 0


static func _add(out: Array[Dictionary], id: String, label: String, delta: float) -> void:
	out.append({"id": id, "label": label, "delta": delta})


static func _gold(game: GameState, result: GameState.RoundResult, id: String, amount: int) -> void:
	amount *= game.uses(id)
	game.gold += amount
	result.fired.append(id)
	result.notes.append("%s: +%d зол." % [GameData.TALISMANS[id]["name"], amount])


## Три ранга подряд; туз стоит и перед двойкой, и после короля.
static func _has_ladder(cards: Array[Blackjack.Card]) -> bool:
	var ranks := {}
	for card in cards:
		if card.is_joker():
			continue
		ranks[card.rank] = true
		if card.rank == 1:
			ranks[14] = true
	for rank in range(1, 13):
		if ranks.has(rank) and ranks.has(rank + 1) and ranks.has(rank + 2):
			return true
	return false


## «Кисть»: карта колоды получает масть, которой больше всего в выигравшей руке.
static func _paint(game: GameState, hand: GameState.Hand, result: GameState.RoundResult) -> void:
	var counts: Array[int] = [0, 0, 0, 0]
	for card in hand.cards:
		if not card.is_joker():
			counts[card.suit] += 1
	var top: int = counts.max()
	if top == 0:
		return
	var leaders: Array[int] = []
	for suit in 4:
		if counts[suit] == top:
			leaders.append(suit)
	var target: int = leaders.pick_random()
	var pool: Array[Blackjack.Card] = []
	for card in game.deck:
		if card.suit != target and not card.is_joker():
			pool.append(card)
	# Карта, спрятанная в рукаве, не перекрашивается.
	if game.sleeve_card:
		Blackjack.erase_match(pool, game.sleeve_card)
	if pool.is_empty():
		return
	var painted: Blackjack.Card = pool.pick_random()
	var before := painted.title()
	painted.suit = target
	result.fired.append("brush")
	result.notes.append("Кисть: %s → %s" % [before, painted.title()])
