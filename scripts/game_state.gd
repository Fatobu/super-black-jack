class_name GameState
extends Node
## Состояние забега и все правила. Про сцену и UI ничего не знает:
## вид вызывает методы и слушает сигналы.
##
## Ход ночи: BET ⇄ PLAY → CALL → следующая ночь; первая ночь тоже начинается со звонка. Конец забега: WIN или OVER.

## Что-то изменилось, пора перерисовать.
signal changed
signal round_started
## Расчёт уже сделан; вид показывает result в своём темпе.
signal round_finished(result: RoundResult)
## «Страховочный трос» убрал карту из руки.
signal card_dropped(card: Blackjack.Card)
## Точки для будущих поворотов камеры и 3D-моделей.
signal night_call_started(call: Dictionary)
signal night_call_ended
signal shop_opened
signal shop_closed
signal run_ended(won: bool)

enum Phase { CALL, BET, PLAY, WIN, OVER }
enum Outcome { WIN, LOSE, BUST, PUSH }


## Рука игрока. После сплита их несколько.
class Hand extends RefCounted:
	var cards: Array[Blackjack.Card] = []
	var bet := 0
	var doubled := false
	var pair := false  # началась с пары
	var from_split := false
	var split_aces := false  # разделённым тузам больше не сдают
	var straight_alive := false
	var straight_broken := false  # сорванный стрит в этой руке не возвращается

	## Длина живого стрита, 0 — стрита нет.
	func straight() -> int:
		return cards.size() if not straight_broken and Blackjack.is_straight(cards) else 0

	func is_blackjack() -> bool:
		return not from_split and Blackjack.is_blackjack(cards)


class HandResult extends RefCounted:
	var outcome := Outcome.LOSE
	var blackjack := false
	var straight := 0
	var total := 0
	var amount := 0  # выигрыш или потеря
	var multiplier := 1.0
	var blackjack_rate := 1.0
	var bonuses: Array[Dictionary] = []


class RoundResult extends RefCounted:
	var hands: Array[HandResult] = []
	var wins := 0
	var first_win_multiplier := 1.0  # усиливает доп. ставки, без штрафа «Живу пассивом»
	var dealer_total := 0
	var dealer_dropped: Blackjack.Card  # что сбросил «Крупье с тросом»
	var dealer_dropped_at := 0  # сколько карт было у дилера без неё
	var chips_before := 0  # фишки до расчёта, ставки уже списаны
	var fired: Array[String] = []  # сработавшие талисманы
	var notes: Array[String] = []
	var side_payouts: Array[Dictionary] = []  # {id, amount, echo}


var phase := Phase.CALL
var shop_is_open := false

var night := 1
var chips := 0
var gold := 0
var quota := 0
var min_bet := 0
var hands_left := 0
var bet := 0
var night_done := false  # раздачи кончились или не на что ставить

var deck: Array[Blackjack.Card] = []  # колода забега, талисманы её меняют
var hands: Array[Hand] = []
var active_hand := 0
var dealer_cards: Array[Blackjack.Card] = []
var base_bet := 0  # начальная ставка, от неё считаются доп. ставки
var first_cards: Array[Blackjack.Card] = []  # две карты игрока и открытая карта дилера
var dealer_had_blackjack := false
var hole_visible := false  # закрытая карта дилера видна до конца раздачи

var talismans: Array[String] = []
var side_bets: Array[String] = []
var echo_used := false
var streak := 0
var losses := 0
var snow := 0
var shop_items: Array[String] = []  # "" — товар куплен
var peeks_left := 0
var peeked_card: Blackjack.Card  # что показало «Зеркальце», до следующей карты
var sleeve_card: Blackjack.Card  # лежит в «Рукаве»
var hands_per_night := GameData.HANDS_PER_NIGHT
var cults: Array[int] = []  # масти, дающие прибавку к множителю
var boss := ""  # босс этой ночи, "" — обычная ночь
var jammed := ""  # талисман, который выключил «Фокусник»
var boss_order: Array[String] = []
var rules: Array[String] = []  # взятые бонусы, меняющие правила (GameData.RULES)
var mastered: Array[String] = []  # талисманы, усиленные «Мастером»
var debt := 0  # долг ростовщику: входит в квоту, списывается после ночи
var call_options: Array[String] = []  # бонусы звонка на выбор
var call_cult_suit := 0  # масть, которую предлагает «Культ»
var call_purge_rank := 0  # ранг, который предлагает убрать «Долой»
var call_pick := ""  # бонус, ждущий второго выбора: master или alch
var call_rerolled := false
var call_note := ""  # что дал последний звонок
var night_reward := 0
var debt_paid := 0
var night_closed := false  # квота взята, звонок ведёт в следующую ночь

var _shoe: Array[Blackjack.Card] = []
var _rope_uses := 0
var _cut_uses := 0
var _swap_uses := 0
var _sleeve_uses := 0
var _alchemy_from := 0
var _sleeve_fresh := false  # спрятана в этой раздаче, доставать рано
var _rerolls := 0
var _bonus_chips := 0  # фишки звонка не поднимают следующую квоту


## Талисман есть и работает: «Фокусник» может выключить один на ночь.
func has_talisman(id: String) -> bool:
	return talismans.has(id) and jammed != id


func has_rule(id: String) -> bool:
	return rules.has(id)


## Во сколько раз сильнее действует талисман.
func uses(id: String) -> int:
	return 2 if mastered.has(id) else 1


## Больше этого — перебор. У дилера всегда 21.
func limit() -> int:
	return Blackjack.BLOOD_LIMIT if has_rule("blood") else Blackjack.LIMIT


func talisman_slots() -> int:
	return GameData.DEVIL_SLOTS if has_rule("devil") else GameData.TALISMAN_SLOTS


func night_hands() -> int:
	return hands_per_night - (GameData.SHORT_NIGHT_CUT if has_rule("short") else 0)


func side_slots() -> int:
	return GameData.MAX_SIDE_SLOTS if talismans.has("pocket") else GameData.SIDE_SLOTS


# --- Забег и ночь ---

func new_run() -> void:
	night = 1
	chips = GameData.START_CHIPS
	gold = GameData.START_GOLD
	bet = GameData.START_BET
	deck = Blackjack.new_deck()
	talismans.clear()
	side_bets.clear()
	streak = 0
	losses = 0
	snow = 0
	hands_per_night = GameData.HANDS_PER_NIGHT
	cults.clear()
	rules.clear()
	mastered.clear()
	boss_order.assign(GameData.BOSSES.keys())
	boss_order.shuffle()
	call_pick = ""
	debt = 0
	call_options.clear()
	call_note = ""
	_bonus_chips = 0
	shop_is_open = false
	_start_night()
	start_night_call()


func _start_night() -> void:
	phase = Phase.BET
	night_closed = false
	var terms := _night_terms(night, chips - _bonus_chips)
	_bonus_chips = 0
	quota = terms.x
	min_bet = terms.y
	hands_left = night_hands()
	night_done = false
	_choose_boss()
	_rope_uses = 0
	_swap_uses = 0
	_sleeve_uses = 0
	sleeve_card = null
	peeks_left = GameData.PEEKS_PER_NIGHT * uses("mirror")
	echo_used = false
	hands.clear()
	dealer_cards.clear()
	_clamp_bet()
	_roll_shop()


func _choose_boss() -> void:
	boss = ""
	jammed = ""
	var index := GameData.BOSS_NIGHTS.find(night)
	if index < 0:
		return
	boss = boss_order[index]
	if boss == "jam" and not talismans.is_empty():
		jammed = talismans.pick_random()


## x — квота, y — минимальная ставка.
func _night_terms(for_night: int, with_chips: int) -> Vector2i:
	var plan := GameData.QUOTAS[for_night - 1]
	var low := GameData.MIN_BETS[for_night - 1]
	# С третьей ночи квота растёт вместе с фишками.
	var q := plan if for_night < 3 else maxi(plan, roundi(with_chips * 1.5))
	if has_rule("devil"):
		q = roundi(q * 1.2)
	return Vector2i(q + debt, low if for_night < 3 else maxi(low, roundi(q * 0.05)))


func start_night_call() -> void:
	phase = Phase.CALL
	night_call_started.emit(current_call())
	changed.emit()


## Номер ночи, перед которой звонят.
func call_night() -> int:
	return night + 1 if night_closed else night


func current_call() -> Dictionary:
	return GameData.NIGHT_CALLS[call_night() - 1]


## Условия ночи, перед которой звонят: x — квота, y — минимальная ставка.
func call_terms() -> Vector2i:
	return _night_terms(call_night(), chips)


## Звонок без выбора (перед первой ночью) просто заканчивается.
func end_night_call() -> void:
	if phase == Phase.CALL and call_options.is_empty() and call_pick == "":
		_leave_call()


## Берёт один из предложенных бонусов и начинает следующую ночь.
func take_call(id: String) -> void:
	if phase != Phase.CALL or not call_options.has(id):
		return
	call_note = call_title(id)
	call_options.clear()
	if id in ["master", "alch"]:
		call_pick = id
		_alchemy_from = 0
		changed.emit()
		return
	_apply_call(id)
	_leave_call()


## Варианты второго выбора: id талисманов для «Мастера», ранги для «Алхимии».
func pick_options() -> Array:
	if call_pick == "master":
		return _masterable()
	if call_pick != "alch":
		return []
	if _alchemy_from == 0:
		return _deck_ranks()
	return range(2, 14).filter(func(rank: int) -> bool: return rank != _alchemy_from)


## Ранг, который «Алхимия» превращает; 0 — ещё не выбран.
func alchemy_from() -> int:
	return _alchemy_from


func choose_pick(value: Variant) -> void:
	if not pick_options().has(value):
		return
	if call_pick == "master":
		mastered.append(value)
		call_note += ": %s" % GameData.item(value)["name"]
	elif _alchemy_from == 0:
		_alchemy_from = value
		changed.emit()
		return
	else:
		for card in deck:
			if card.rank == _alchemy_from:
				card.rank = value
		call_note += ": %s → %s" % [Blackjack.RANKS[_alchemy_from], Blackjack.RANKS[value]]
	call_pick = ""
	_leave_call()


func can_reroll_call() -> bool:
	return phase == Phase.CALL and not call_options.is_empty() and not call_rerolled \
			and gold >= GameData.CALL_REROLL_COST


func reroll_call() -> void:
	if not can_reroll_call():
		return
	gold -= GameData.CALL_REROLL_COST
	_roll_call(call_options.duplicate())
	call_rerolled = true
	changed.emit()


func call_title(id: String) -> String:
	var bonus_name: String = GameData.CALL_BONUSES[id]["name"]
	match id:
		"cult":
			return "%s %s" % [bonus_name, Blackjack.SUITS[call_cult_suit]]
		"purge":
			return "%s %s" % [bonus_name, GameData.PURGE_NAMES[call_purge_rank]]
	return bonus_name


## Предлагает три бонуса; при замене прежние не повторяются.
func _roll_call(skip: Array[String] = []) -> void:
	call_rerolled = false
	var free_suits: Array[int] = [0, 1, 2, 3]
	free_suits = free_suits.filter(func(suit: int) -> bool: return not cults.has(suit))
	if not free_suits.is_empty():
		call_cult_suit = free_suits.pick_random()
	# Ранг берётся только из тех, что ещё есть в колоде.
	call_purge_rank = _deck_ranks().pick_random()
	var pool := _call_pool().filter(func(id: String) -> bool: return not skip.has(id))
	pool.shuffle()
	call_options.assign(pool.slice(0, GameData.CALL_CHOICES))


## Бонусы, которые сейчас имеют смысл.
func _call_pool() -> Array[String]:
	var pool: Array[String] = []
	for id: String in GameData.CALL_BONUSES:
		var fits := true
		match id:
			"purge":
				fits = _deck_ranks().size() > 1
			"master":
				fits = not _masterable().is_empty()
			"blood":
				fits = not talismans.has("rubber")
			"gift":
				fits = has_room("rope")
			"cult":
				fits = cults.size() < Blackjack.SUITS.size()
		if fits and not has_rule(id):
			pool.append(id)
	return pool


func _apply_call(id: String) -> void:
	match id:
		"gold":
			gold += 5
		"hand":
			hands_per_night += 1
		"purge":
			_remove_rank(call_purge_rank)
		"k4":
			_add_rank(13)
		"a4":
			_add_rank(1)
		"seven4":
			_add_rank(7)
		"chips":
			_give_chips(0.2)
		"loan":
			_give_chips(0.5)
			debt = roundi(_bonus_chips * 1.6)
			call_note += ", долг %s" % GameData.fmt(debt)
		"gift":
			var gift: String = _pick_new(GameData.TALISMANS, talismans, 1)[0]
			talismans.append(gift)
			call_note += ": %s" % GameData.item(gift)["name"]
		"cult":
			cults.append(call_cult_suit)
		_:
			rules.append(id)
			if id == "joker":
				for i in GameData.JOKERS:
					deck.append(Blackjack.new_joker())


func _give_chips(part: float) -> void:
	_bonus_chips = roundi(chips * part)
	chips += _bonus_chips
	call_note += ": +%s фишек" % GameData.fmt(_bonus_chips)


func _masterable() -> Array[String]:
	return talismans.filter(func(id: String) -> bool: return id in GameData.MASTERABLE and not mastered.has(id))


## Ранги, которые есть в колоде, без джокера.
func _deck_ranks() -> Array[int]:
	var ranks: Array[int] = []
	for card in deck:
		if not card.is_joker() and not ranks.has(card.rank):
			ranks.append(card.rank)
	ranks.sort()
	return ranks


func _remove_rank(rank: int) -> void:
	deck = deck.filter(func(card: Blackjack.Card) -> bool: return card.rank != rank)


func _add_rank(rank: int) -> void:
	for suit in Blackjack.SUITS.size():
		deck.append(Blackjack.Card.new(rank, suit))


func _leave_call() -> void:
	if night_closed:
		night += 1
		_start_night()
	phase = Phase.BET
	night_call_ended.emit()
	changed.emit()


func can_finish_night() -> bool:
	if phase != Phase.BET or shop_is_open:
		return false
	return night_done or (chips >= quota and boss != "tempo")


## Закрывает ночь: с квотой — награда и звонок, без неё — конец забега.
func finish_night() -> void:
	if not can_finish_night():
		return
	var won := chips >= quota
	if won:
		debt_paid = debt
		chips -= debt
		debt = 0
	if not won or night == GameData.NIGHTS:
		phase = Phase.WIN if won else Phase.OVER
		run_ended.emit(won)
		changed.emit()
		return
	night_reward = 5 + hands_left + TalismanEffects.night_gold(self)
	gold += night_reward
	night_closed = true
	_roll_call()
	start_night_call()


# --- Ставка и раздача ---

func set_bet(value: int) -> void:
	if phase != Phase.BET:
		return
	bet = value
	_clamp_bet()
	changed.emit()


func _clamp_bet() -> void:
	bet = clampi(bet, mini(min_bet, chips), chips)


func can_deal() -> bool:
	return phase == Phase.BET and not shop_is_open and not night_done and bet > 0


func can_hit() -> bool:
	return phase == Phase.PLAY and not is_bust(current_hand())


func can_stand() -> bool:
	return phase == Phase.PLAY


func can_double() -> bool:
	if not can_hit():
		return false
	var hand := current_hand()
	var size_fits := hand.cards.size() == 2 or (has_rule("nerves") and hand.cards.size() > 2)
	return not hand.doubled and size_fits and chips >= hand.bet and total_of(hand) <= limit()


## Делится одна пара одного ранга, один раз за раздачу.
## «Без границ»: любые карты равной стоимости, до четырёх рук.
func can_split() -> bool:
	if phase != Phase.PLAY:
		return false
	var hand := current_hand()
	if hand.cards.size() != 2 or chips < hand.bet:
		return false
	var a := hand.cards[0]
	var b := hand.cards[1]
	if a.is_joker() or b.is_joker():
		return false
	if not has_rule("split4"):
		return hands.size() == 1 and a.rank == b.rank
	if hands.size() >= GameData.MAX_HANDS:
		return false
	var blood := has_rule("blood")
	return a.rank == b.rank or (a.rank > 1 and b.rank > 1 and a.player_value(blood) == b.player_value(blood))


func current_hand() -> Hand:
	return hands[active_hand]


func total_of(hand: Hand) -> int:
	return _total(hand.cards)


func _total(cards: Array[Blackjack.Card]) -> int:
	return Blackjack.total(cards, has_talisman("rubber"), has_rule("blood"))


## Живой стрит выше лимита — не перебор.
func is_bust(hand: Hand) -> bool:
	return total_of(hand) > limit() and hand.straight() == 0


func deal() -> void:
	if not can_deal():
		return
	base_bet = bet
	chips -= bet
	hands_left -= 1
	_fill_shoe()
	_sleeve_fresh = false
	_cut_uses = 0
	dealer_cards.clear()
	var hand := Hand.new()
	hand.bet = bet
	hands = [hand]
	active_hand = 0
	for i in 2:
		_draw_to(hand)
		dealer_cards.append(_draw_for_dealer())
	hand.pair = hand.cards[0].rank == hand.cards[1].rank and not hand.cards[0].is_joker()
	# Копии: «Ножницы» и «Подмена» не меняют условия доп. ставок.
	first_cards = [hand.cards[0].copy(), hand.cards[1].copy(), dealer_cards[0].copy()]
	dealer_had_blackjack = Blackjack.is_blackjack(dealer_cards)
	hole_visible = has_talisman("black") and losses >= 2
	phase = Phase.PLAY
	round_started.emit()
	if hand.is_blackjack() or dealer_had_blackjack:
		_finish_round()
	changed.emit()


func hit() -> void:
	if not can_hit():
		return
	_draw_to(current_hand())
	_after_change(current_hand())
	changed.emit()


func stand() -> void:
	if not can_stand():
		return
	_next_hand()
	changed.emit()


func double_down() -> void:
	if not can_double():
		return
	var hand := current_hand()
	chips -= hand.bet
	hand.bet *= 2
	hand.doubled = true
	_draw_to(hand)
	_after_change(hand)
	changed.emit()


func split() -> void:
	if not can_split():
		return
	var first := current_hand()
	var second := Hand.new()
	chips -= first.bet
	second.bet = first.bet
	second.cards.append(first.cards.pop_back())
	var same_rank := first.cards[0].rank == second.cards[0].rank
	var aces := second.cards[0].rank == 1
	hands.insert(active_hand + 1, second)
	for hand: Hand in [first, second]:
		hand.pair = same_rank
		hand.from_split = true
		hand.split_aces = aces
		_draw_to(hand)
	if aces:
		_next_hand()
	changed.emit()


## Рука изменилась: перебор ждёт спасения, если есть чем; удвоенная рука на этом закончена,
## если нет «Стальных нервов».
func _after_change(hand: Hand) -> void:
	_check_hand(hand)
	if is_bust(hand):
		if not can_rescue():
			_next_hand()
	elif hand.doubled and not has_rule("nerves"):
		_next_hand()


func _next_hand() -> void:
	while active_hand < hands.size() - 1:
		active_hand += 1
		if not current_hand().split_aces:
			return
	_finish_round()


## Каждая раздача идёт из заново перетасованной копии колоды.
func _build_shoe() -> Array[Blackjack.Card]:
	var shoe: Array[Blackjack.Card] = []
	for card in deck:
		shoe.append(card.copy())
	shoe.shuffle()
	return shoe


## Спрятанной в рукаве карты в раздаче нет.
func _fill_shoe() -> void:
	_shoe = _build_shoe()
	if sleeve_card:
		Blackjack.erase_match(_shoe, sleeve_card)


func _draw_card() -> Blackjack.Card:
	if _shoe.is_empty():
		_fill_shoe()
	return _shoe.pop_back()


## Джокеры дилеру не достаются, он берёт следующую карту.
func _draw_for_dealer() -> Blackjack.Card:
	var card := _draw_card()
	while card.is_joker():
		card = _draw_card()
	return card


func _draw_to(hand: Hand) -> void:
	peeked_card = null
	_add_card(hand, _draw_card())


func _add_card(hand: Hand, card: Blackjack.Card) -> void:
	if has_talisman("frame") and card.rank >= 12 and randf() < 0.2:
		card.golden = true
	hand.cards.append(card)


## После каждой новой карты: сначала стрит, потом перебор и «Трос».
func _check_hand(hand: Hand) -> void:
	_track_straight(hand)
	while is_bust(hand) and has_talisman("rope") and _rope_uses < uses("rope") and hand.cards.size() > 1:
		# Трос не оживляет стрит: если без последней карты всё равно перебор, он не тратится.
		if hand.straight_broken and _total(hand.cards.slice(0, -1)) > limit():
			return
		_rope_uses += 1
		var dropped: Blackjack.Card = hand.cards.pop_back()
		_track_straight(hand)
		card_dropped.emit(dropped)


func _track_straight(hand: Hand) -> void:
	var run := Blackjack.is_straight(hand.cards)
	if hand.straight_alive and not run:
		hand.straight_broken = true
	hand.straight_alive = run and not hand.straight_broken


func _finish_round() -> void:
	peeked_card = null
	var result := RoundResult.new()
	result.chips_before = chips
	var in_play := false
	for hand in hands:
		in_play = in_play or (total_of(hand) <= limit() and not hand.is_blackjack())
	# С Buster дилер добирает всегда: ставка зависит от его карт.
	if not dealer_had_blackjack and (in_play or side_bets.has("buster")):
		_dealer_draw(result)
	result.dealer_total = Blackjack.total(dealer_cards)
	for hand in hands:
		_settle(hand, result)
	SideBets.pay(self, result)

	phase = Phase.BET
	night_done = hands_left <= 0 or (chips < min_bet and chips < quota)
	_clamp_bet()
	round_finished.emit(result)


## Дилер берёт до 17, с «Жадным дилером» и на 17.
func _dealer_draw(result: RoundResult) -> void:
	var stop_at := 17
	if has_talisman("greedy"):
		stop_at = 18
		result.fired.append("greedy")
	while true:
		var total := Blackjack.total(dealer_cards)
		if total < stop_at:
			dealer_cards.append(_draw_for_dealer())
		elif boss == "dtrope" and not result.dealer_dropped and total in [22, 23]:
			result.dealer_dropped = dealer_cards.pop_back()
			result.dealer_dropped_at = dealer_cards.size()
			result.notes.append("Дилер сбросил %s" % result.dealer_dropped.title())
		else:
			return


func _settle(hand: Hand, result: RoundResult) -> void:
	var out := HandResult.new()
	out.blackjack = hand.is_blackjack()
	out.straight = hand.straight()
	out.total = total_of(hand)
	out.outcome = _judge(out, result.dealer_total)
	if out.outcome == Outcome.PUSH:
		if boss == "ties":
			out.outcome = Outcome.LOSE
			result.notes.append("Ничью забрал дилер")
		elif has_talisman("tie"):
			out.outcome = Outcome.WIN
			result.fired.append("tie")
	result.hands.append(out)

	match out.outcome:
		Outcome.WIN:
			_pay_win(hand, out, result)
		Outcome.PUSH:
			chips += hand.bet
		_:
			out.amount = -hand.bet
			streak = 0
			losses += 1
			TalismanEffects.after_loss(self, hand, out, result)


func _judge(out: HandResult, dealer_total: int) -> Outcome:
	if out.total > limit():
		return Outcome.WIN if out.straight > 0 else Outcome.BUST
	if dealer_had_blackjack:
		return Outcome.PUSH if out.blackjack else Outcome.LOSE
	if out.blackjack or dealer_total > Blackjack.LIMIT:
		return Outcome.WIN
	if out.total == dealer_total:
		return Outcome.PUSH
	return Outcome.WIN if out.total > dealer_total else Outcome.LOSE


## Прибыль = ставка × (1 + прибавки) × 1,5 за блэкджек.
func _pay_win(hand: Hand, out: HandResult, result: RoundResult) -> void:
	if out.straight > 0:
		out.bonuses.append({"id": "straight", "label": "стрит %d" % out.straight, "delta": straight_bonus(out)})
	if boss == "rhythm" and hand.straight_broken:
		out.bonuses.append({"id": "rhythm", "label": "рваный ритм", "delta": -0.5})
	out.bonuses.append_array(TalismanEffects.win_bonuses(self, hand))
	for bonus in out.bonuses:
		out.multiplier += bonus["delta"]
		result.fired.append(bonus["id"])
	if result.wins == 0:
		result.first_win_multiplier = out.multiplier
	if has_rule("passive"):
		out.bonuses.append({"id": "passive", "label": "живу пассивом", "delta": -0.5})
		out.multiplier = maxf(0.0, out.multiplier - 0.5)
	if out.blackjack and boss != "bj":
		out.blackjack_rate = 1.5
	out.amount = roundi(hand.bet * out.multiplier * out.blackjack_rate)
	var lead := out.total - result.dealer_total
	if boss == "margin" and out.total <= limit() and result.dealer_total <= Blackjack.LIMIT and lead in [1, 2]:
		out.amount = roundi(out.amount * 0.75)
		result.notes.append("Двойной счёт: выигрыш −25%")
	chips += hand.bet + out.amount
	result.wins += 1
	streak += 1
	losses = 0
	TalismanEffects.after_win(self, hand, out, result)


## «Рваный ритм» вдвое урезает стрит выше лимита.
func straight_bonus(out: HandResult) -> float:
	var bonus := Blackjack.straight_bonus(out.straight)
	return bonus * 0.5 if boss == "rhythm" and out.total > limit() else bonus


# --- Талисманы, которыми ходят ---

## «Ревизор колоды» берёт плату за «Подмену» и «Рукав».
func trick_fee() -> int:
	return roundi(base_bet / 2.0) if boss == "audit" else 0



func can_cut() -> bool:
	return phase == Phase.PLAY and has_talisman("scissors") and _cut_uses < uses("scissors") \
			and current_hand().cards.any(is_cuttable)


func is_cuttable(card: Blackjack.Card) -> bool:
	return not card.is_joker() and not card.is_cut()


func can_swap() -> bool:
	return phase == Phase.PLAY and has_talisman("swap") and _swap_uses < uses("swap") \
			and chips >= trick_fee() and current_hand().cards.any(is_swappable)


func is_swappable(card: Blackjack.Card) -> bool:
	return not card.is_joker()


func can_sleeve() -> bool:
	return phase == Phase.PLAY and has_talisman("sleeve") and _sleeve_uses < uses("sleeve") \
			and chips >= trick_fee() and sleeve_card == null and current_hand().cards.size() > 1


func can_pull() -> bool:
	return can_hit() and has_talisman("sleeve") and sleeve_card != null and not _sleeve_fresh


func can_peek() -> bool:
	return phase == Phase.PLAY and has_talisman("mirror") and peeks_left > 0 \
			and peeked_card == null and not _shoe.is_empty()


## Чем спасти руку при переборе. «Трос» срабатывает раньше и сам.
func can_rescue() -> bool:
	return can_cut() or can_swap() or can_sleeve()


## «Ножницы»: карта считается вполовину, вниз.
func cut_card(index: int) -> void:
	if not can_cut() or not is_cuttable(current_hand().cards[index]):
		return
	var card := current_hand().cards[index]
	card.cut_value = floori(card.player_value(has_rule("blood")) / 2.0)
	_cut_uses += 1
	_after_change(current_hand())
	changed.emit()


## «Подмена»: своя карта меняется на открытую карту дилера.
func swap_card(index: int) -> void:
	if not can_swap() or not is_swappable(current_hand().cards[index]):
		return
	var cards := current_hand().cards
	var mine := cards[index]
	mine.golden = false
	cards[index] = dealer_cards[0]
	dealer_cards[0] = mine
	_swap_uses += 1
	chips -= trick_fee()
	_after_change(current_hand())
	changed.emit()


## «Рукав»: карта уходит из руки до одной из следующих раздач этой ночи.
func sleeve_away(index: int) -> void:
	if not can_sleeve():
		return
	sleeve_card = current_hand().cards.pop_at(index).copy()
	_sleeve_uses += 1
	chips -= trick_fee()
	_sleeve_fresh = true
	_after_change(current_hand())
	changed.emit()


func pull_from_sleeve() -> void:
	if not can_pull():
		return
	_add_card(current_hand(), sleeve_card)
	sleeve_card = null
	_after_change(current_hand())
	changed.emit()


func peek() -> void:
	if not can_peek():
		return
	peeked_card = _shoe.back()
	peeks_left -= 1
	changed.emit()


func can_spray() -> bool:
	return can_open_shop() and has_talisman("spray")


## «Баллончик»: перекрашивает до трёх карт колоды и исчезает.
func spray(cards: Array[Blackjack.Card], suit: int) -> void:
	if not can_spray() or cards.is_empty() or cards.size() > GameData.SPRAY_CARDS:
		return
	for card in cards:
		card.suit = suit
	talismans.erase("spray")
	changed.emit()


# --- Лавка ---

func can_open_shop() -> bool:
	return phase == Phase.BET and not shop_is_open


## Открывается только игроком, между раздачами.
func open_shop() -> void:
	if not can_open_shop():
		return
	shop_is_open = true
	shop_opened.emit()
	changed.emit()


func close_shop() -> void:
	if not shop_is_open:
		return
	shop_is_open = false
	shop_closed.emit()
	changed.emit()


func price(id: String) -> int:
	return maxi(1, GameData.item(id)["price"] - int(has_talisman("coupon")))


func sell_price(id: String) -> int:
	return floori(GameData.item(id)["price"] / 2.0)


func has_room(id: String) -> bool:
	if GameData.is_side_bet(id):
		return side_bets.size() < side_slots()
	return talismans.size() < talisman_slots()


func can_buy(index: int) -> bool:
	var id := shop_items[index]
	return shop_is_open and id != "" and has_room(id) and gold >= price(id)


func buy(index: int) -> void:
	if not can_buy(index):
		return
	var id := shop_items[index]
	gold -= price(id)
	(side_bets if GameData.is_side_bet(id) else talismans).append(id)
	shop_items[index] = ""
	changed.emit()


## «Потайной карман» не продать, пока занят открытый им слот.
func can_sell(id: String) -> bool:
	if id == "pocket" and side_bets.size() > GameData.SIDE_SLOTS:
		return false
	return shop_is_open and (talismans.has(id) or side_bets.has(id))


func sell(id: String) -> void:
	if not can_sell(id):
		return
	(side_bets if GameData.is_side_bet(id) else talismans).erase(id)
	mastered.erase(id)
	gold += sell_price(id)
	changed.emit()


## 10% квоты, каждый следующий раз за ночь дороже на столько же.
func reroll_cost() -> int:
	var step := maxi(10, roundi(quota / 100.0) * 10)
	return step * (_rerolls + (0 if has_talisman("coupon") else 1))


func can_reroll() -> bool:
	if not shop_is_open:
		return false
	var cost := reroll_cost()
	var left := chips - cost
	var reserve := quota if night_done else min_bet
	return cost == 0 or left >= reserve


func reroll() -> void:
	if not can_reroll():
		return
	chips -= reroll_cost()
	var used := _rerolls + 1
	_roll_shop()
	_rerolls = used
	_clamp_bet()
	changed.emit()


## Первый товар всегда доп. ставка, остальные — талисманы. Уже купленное не предлагается.
func _roll_shop() -> void:
	_rerolls = 0
	shop_items.clear()
	shop_items.append_array(_pick_new(GameData.SIDE_BETS, side_bets, 1))
	shop_items.append_array(_pick_new(GameData.TALISMANS, talismans, GameData.SHOP_SIZE - shop_items.size()))


func _pick_new(table: Dictionary, owned: Array[String], count: int) -> Array[String]:
	var pool: Array[String] = []
	for id: String in table:
		# При «Малой крови» «Резиновое очко» бесполезно.
		if not owned.has(id) and not (id == "rubber" and has_rule("blood")):
			pool.append(id)
	pool.shuffle()
	return pool.slice(0, count)
