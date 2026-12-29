class_name SideBets
extends RefCounted
## Доп. ставки: пассивные бонусы из слотов на столе. Правила и коэффициенты из демки V 1.0.3.
## Отдельных фишек не требуют, считаются от начальной ставки (без удвоения).


## Платит все сработавшие доп. ставки и записывает их в result.side_payouts.
static func pay(game: GameState, result: GameState.RoundResult) -> void:
	var won := result.wins > 0
	var share := float(result.wins) / result.hands.size()
	var cut := _boss_cut(game)
	for id in game.side_bets:
		# Без победы платит только «Страховка».
		if not won and id != "insur":
			continue
		var rate := _charlie(game, result) if id == "charlie" else multiplier(game, id)
		if rate == 0.0:
			continue
		var echoed := game.has_talisman("echo") and not game.echo_used
		if echoed:
			rate *= 2.0
			game.echo_used = true
			result.fired.append("echo")
		# Прибавки первой выигравшей руки усиливают и доп. ставку; после сплита платит доля побед.
		var hand_multiplier := result.first_win_multiplier if won else 1.0
		var payout := game.base_bet * (rate + hand_multiplier - 1.0) * (1.0 if id == "insur" else share) * cut
		if game.has_rule("passive"):
			payout *= 1.5
		var amount := roundi(payout)
		game.chips += amount
		result.fired.append(id)
		result.side_payouts.append({"id": id, "amount": amount, "echo": echoed})
	if cut < 1.0 and not result.side_payouts.is_empty():
		result.notes.append("%s: доп. ставки ×0,5" % GameData.BOSSES[game.boss]["name"])


## Боссы, которые урезают доп. ставки вдвое.
static func _boss_cut(game: GameState) -> float:
	var cut := false
	match game.boss:
		"half":
			cut = true
		"cold":
			cut = game.hands.size() > 1
		"air":
			cut = game.hands.any(func(hand: GameState.Hand) -> bool: return hand.cards.size() >= 4)
	return 0.5 if cut else 1.0


## Сколько начальных ставок платит бонус; 0 — не сработал.
static func multiplier(game: GameState, id: String) -> float:
	var a := game.first_cards[0]
	var b := game.first_cards[1]
	var up := game.first_cards[2]  # открытая карта дилера
	# Джокер не собирает пар, мастей и сумм.
	if (a.is_joker() or b.is_joker()) and not id in ["buster", "insur"]:
		return 0.0
	var pair := a.rank == b.rank
	var suited := a.suit == b.suit
	var flush := suited and b.suit == up.suit
	var trips := pair and b.rank == up.rank
	var ranks: Array[int] = [a.rank, b.rank, up.rank]
	ranks.sort()
	var straight := (ranks[1] == ranks[0] + 1 and ranks[2] == ranks[1] + 1) or ranks == [1, 12, 13]
	var low := mini(a.rank, 10) + mini(b.rank, 10)  # туз = 1

	match id:
		"pp":
			if pair:
				return 10.0 if suited else 5.0 if a.is_red() == b.is_red() else 3.0
		"ladies":
			if Blackjack.total([a, b] as Array[Blackjack.Card]) == 20:
				if pair and suited:
					return 50.0 if a.rank == 12 and a.suit == 1 else 8.0
				return 4.0 if suited else 2.0
		"royal":
			if suited:
				return 8.0 if mini(a.rank, b.rank) == 12 and maxi(a.rank, b.rank) == 13 else 1.0
		"under":
			return 0.5 if low < 13 else 0.0
		"over":
			return 0.5 if low > 13 else 0.0
		"three":
			if trips:
				return 30.0 if flush else 10.0
			if straight:
				return 15.0 if flush else 3.0
			return 2.0 if flush else 0.0
		"rummy":
			return 3.0 if straight or trips or flush else 0.0
		"lucky":
			return _lucky(Blackjack.total([a, b, up] as Array[Blackjack.Card]), ranks, flush)
		"sevens":
			return _sevens(game, a, b)
		"match":
			var sum := 0.0
			for card: Blackjack.Card in [a, b]:
				if card.rank == up.rank:
					sum += 5.0 if card.suit == up.suit else 2.0
			return sum
		"buster":
			if Blackjack.total(game.dealer_cards) > Blackjack.LIMIT:
				return {3: 1.0, 4: 1.0, 5: 2.0, 6: 4.0}.get(game.dealer_cards.size(), 10.0)
		"insur":
			return 3.0 if game.dealer_had_blackjack else 0.0
	return 0.0


## Пять карт без перебора в выигравшей руке; стрит выше лимита не считается.
static func _charlie(game: GameState, result: GameState.RoundResult) -> float:
	for i in game.hands.size():
		var out := result.hands[i]
		if out.outcome == GameState.Outcome.WIN and game.hands[i].cards.size() >= 5 and out.total <= game.limit():
			return 4.0 if game.boss == "fuse" else 8.0
	return 0.0


static func _lucky(total: int, ranks: Array[int], flush: bool) -> float:
	if ranks == [7, 7, 7]:
		return 50.0 if flush else 15.0
	if ranks == [6, 7, 8]:
		return 20.0 if flush else 8.0
	if total == 21:
		return 5.0 if flush else 2.0
	return 1.0 if total in [19, 20] else 0.0


static func _sevens(game: GameState, a: Blackjack.Card, b: Blackjack.Card) -> float:
	if a.rank != 7:
		return 0.0
	if b.rank != 7:
		return 3.0
	# Третья семёрка — первая карта, добранная в первую руку.
	var hand := game.hands[0]
	var third := 1 if hand.from_split else 2
	if hand.cards.size() > third and hand.cards[third].rank == 7:
		return 200.0 if a.suit == b.suit and b.suit == hand.cards[third].suit else 50.0
	return 20.0 if a.suit == b.suit else 10.0
