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
	var bonuses: Array[Dictionary] = []


class RoundResult extends RefCounted:
	var hands: Array[HandResult] = []
	var wins := 0
	var first_win_multiplier := 1.0  # усиливает доп. ставки
	var dealer_total := 0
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
var night_reward := 0
var night_closed := false  # квота взята, звонок ведёт в следующую ночь

var _shoe: Array[Blackjack.Card] = []
var _rope_used := false
var _cut_used := false
var _swap_used := false
var _sleeve_used := false
var _sleeve_fresh := false  # спрятана в этой раздаче, доставать рано
var _rerolls := 0


func has_talisman(id: String) -> bool:
	return talismans.has(id)


func side_slots() -> int:
	return GameData.MAX_SIDE_SLOTS if has_talisman("pocket") else GameData.SIDE_SLOTS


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
	shop_is_open = false
	_start_night()
	start_night_call()


func _start_night() -> void:
	phase = Phase.BET
	night_closed = false
	var terms := _night_terms(night, chips)
	quota = terms.x
	min_bet = terms.y
	hands_left = GameData.HANDS_PER_NIGHT
	night_done = false
	_rope_used = false
	_swap_used = false
	_sleeve_used = false
	sleeve_card = null
	peeks_left = GameData.PEEKS_PER_NIGHT
	echo_used = false
	hands.clear()
	dealer_cards.clear()
	_clamp_bet()
	_roll_shop()


## x — квота, y — минимальная ставка.
func _night_terms(for_night: int, with_chips: int) -> Vector2i:
	var plan := GameData.QUOTAS[for_night - 1]
	var low := GameData.MIN_BETS[for_night - 1]
	if for_night < 3:
		return Vector2i(plan, low)
	var q := maxi(plan, roundi(with_chips * 1.5))
	return Vector2i(q, maxi(low, roundi(q * 0.05)))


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


func end_night_call() -> void:
	if phase != Phase.CALL:
		return
	if night_closed:
		night += 1
		_start_night()
	phase = Phase.BET
	night_call_ended.emit()
	changed.emit()


func can_finish_night() -> bool:
	return phase == Phase.BET and not shop_is_open and (chips >= quota or night_done)


## Закрывает ночь: с квотой — награда и звонок, без неё — конец забега.
func finish_night() -> void:
	if not can_finish_night():
		return
	if chips < quota or night == GameData.NIGHTS:
		var won := chips >= quota
		phase = Phase.WIN if won else Phase.OVER
		run_ended.emit(won)
		changed.emit()
		return
	night_reward = 5 + hands_left + TalismanEffects.night_gold(self)
	gold += night_reward
	night_closed = true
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
	return not hand.doubled and hand.cards.size() == 2 and chips >= hand.bet


## Делится одна пара одного ранга, один раз за раздачу.
func can_split() -> bool:
	if phase != Phase.PLAY or hands.size() > 1:
		return false
	var hand := current_hand()
	return hand.cards.size() == 2 and hand.cards[0].rank == hand.cards[1].rank and chips >= hand.bet


func current_hand() -> Hand:
	return hands[active_hand]


func total_of(hand: Hand) -> int:
	return Blackjack.total(hand.cards, has_talisman("rubber"))


## Живой стрит выше лимита — не перебор.
func is_bust(hand: Hand) -> bool:
	return total_of(hand) > Blackjack.LIMIT and hand.straight() == 0


func deal() -> void:
	if not can_deal():
		return
	base_bet = bet
	chips -= bet
	hands_left -= 1
	_shoe = _build_shoe()
	if sleeve_card:
		Blackjack.erase_match(_shoe, sleeve_card)
	_sleeve_fresh = false
	_cut_used = false
	dealer_cards.clear()
	var hand := Hand.new()
	hand.bet = bet
	hands = [hand]
	active_hand = 0
	for i in 2:
		_draw_to(hand)
		dealer_cards.append(_shoe.pop_back())
	hand.pair = hand.cards[0].rank == hand.cards[1].rank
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
	var aces := first.cards[0].rank == 1
	hands.append(second)
	for hand in hands:
		hand.pair = true
		hand.from_split = true
		hand.split_aces = aces
		_draw_to(hand)
	if aces:
		active_hand = hands.size() - 1
		_finish_round()
	changed.emit()


## Рука изменилась: перебор ждёт спасения, если есть чем; удвоенная рука на этом закончена.
func _after_change(hand: Hand) -> void:
	_check_hand(hand)
	if is_bust(hand):
		if not can_rescue():
			_next_hand()
	elif hand.doubled:
		_next_hand()


func _next_hand() -> void:
	if active_hand < hands.size() - 1:
		active_hand += 1
	else:
		_finish_round()


## Каждая раздача идёт из заново перетасованной копии колоды.
func _build_shoe() -> Array[Blackjack.Card]:
	var shoe: Array[Blackjack.Card] = []
	for card in deck:
		shoe.append(card.copy())
	shoe.shuffle()
	return shoe


func _draw_to(hand: Hand) -> void:
	peeked_card = null
	_add_card(hand, _shoe.pop_back())


func _add_card(hand: Hand, card: Blackjack.Card) -> void:
	if has_talisman("frame") and card.rank >= 12 and randf() < 0.2:
		card.golden = true
	hand.cards.append(card)


## После каждой новой карты: сначала стрит, потом перебор и «Трос».
func _check_hand(hand: Hand) -> void:
	_track_straight(hand)
	if not is_bust(hand) or _rope_used or not has_talisman("rope"):
		return
	# Трос не оживляет стрит: если без последней карты всё равно перебор, он не тратится.
	if hand.straight_broken:
		var rest: Array[Blackjack.Card] = hand.cards.slice(0, -1)
		if Blackjack.total(rest, has_talisman("rubber")) > Blackjack.LIMIT:
			return
	_rope_used = true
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
		in_play = in_play or (total_of(hand) <= Blackjack.LIMIT and not hand.is_blackjack())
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
	while Blackjack.total(dealer_cards) < stop_at:
		dealer_cards.append(_shoe.pop_back())


func _settle(hand: Hand, result: RoundResult) -> void:
	var out := HandResult.new()
	out.blackjack = hand.is_blackjack()
	out.straight = hand.straight()
	out.total = total_of(hand)
	out.outcome = _judge(out, result.dealer_total)
	if out.outcome == Outcome.PUSH and has_talisman("tie"):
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
	if out.total > Blackjack.LIMIT:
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
		out.bonuses.append({"id": "straight", "label": "стрит %d" % out.straight, "delta": Blackjack.straight_bonus(out.straight)})
	out.bonuses.append_array(TalismanEffects.win_bonuses(self, hand))
	for bonus in out.bonuses:
		out.multiplier += bonus["delta"]
		result.fired.append(bonus["id"])
	out.amount = roundi(hand.bet * out.multiplier * (1.5 if out.blackjack else 1.0))
	chips += hand.bet + out.amount
	if result.wins == 0:
		result.first_win_multiplier = out.multiplier
	result.wins += 1
	streak += 1
	losses = 0
	TalismanEffects.after_win(self, hand, out, result)


# --- Талисманы, которыми ходят ---

func can_cut() -> bool:
	return phase == Phase.PLAY and has_talisman("scissors") and not _cut_used


func can_swap() -> bool:
	return phase == Phase.PLAY and has_talisman("swap") and not _swap_used


func can_sleeve() -> bool:
	return phase == Phase.PLAY and has_talisman("sleeve") and not _sleeve_used \
			and sleeve_card == null and current_hand().cards.size() > 1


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
	if not can_cut():
		return
	var card := current_hand().cards[index]
	card.cut_value = floori(card.value() / 2.0)
	_cut_used = true
	_after_change(current_hand())
	changed.emit()


## «Подмена»: своя карта меняется на открытую карту дилера.
func swap_card(index: int) -> void:
	if not can_swap():
		return
	var cards := current_hand().cards
	var mine := cards[index]
	mine.golden = false
	cards[index] = dealer_cards[0]
	dealer_cards[0] = mine
	_swap_used = true
	_after_change(current_hand())
	changed.emit()


## «Рукав»: карта уходит из руки до одной из следующих раздач этой ночи.
func sleeve_away(index: int) -> void:
	if not can_sleeve():
		return
	sleeve_card = current_hand().cards.pop_at(index).copy()
	_sleeve_used = true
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
	return talismans.size() < GameData.TALISMAN_SLOTS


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
		if not owned.has(id):
			pool.append(id)
	pool.shuffle()
	return pool.slice(0, count)
