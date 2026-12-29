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


class RoundResult extends RefCounted:
	var outcome := Outcome.LOSE
	var blackjack := false
	var player_total := 0
	var dealer_total := 0
	var chips_before := 0  # фишки до расчёта, ставка уже списана
	var amount := 0  # выигрыш или потеря
	var multiplier := 1.0
	var bonuses: Array[Dictionary] = []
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
var player_cards: Array[Blackjack.Card] = []
var dealer_cards: Array[Blackjack.Card] = []
var hand_bet := 0
var base_bet := 0  # начальная ставка, от неё считаются доп. ставки
var first_cards: Array[Blackjack.Card] = []  # две карты игрока и открытая карта дилера
var dealer_had_blackjack := false
var started_with_pair := false
var hole_visible := false  # закрытая карта дилера видна до конца раздачи

var talismans: Array[String] = []
var side_bets: Array[String] = []
var echo_used := false
var streak := 0
var losses := 0
var snow := 0
var shop_items: Array[String] = []  # "" — товар куплен
var night_reward := 0
var night_closed := false  # квота взята, звонок ведёт в следующую ночь

var _shoe: Array[Blackjack.Card] = []
var _rope_used := false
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
	echo_used = false
	player_cards.clear()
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
	return phase == Phase.PLAY


func can_stand() -> bool:
	return phase == Phase.PLAY


func can_double() -> bool:
	return phase == Phase.PLAY and player_cards.size() == 2 and chips >= hand_bet


func deal() -> void:
	if not can_deal():
		return
	hand_bet = bet
	base_bet = bet
	chips -= bet
	hands_left -= 1
	_shoe = _build_shoe()
	player_cards.clear()
	dealer_cards.clear()
	for i in 2:
		_draw_for_player()
		dealer_cards.append(_shoe.pop_back())
	started_with_pair = player_cards[0].rank == player_cards[1].rank
	first_cards = [player_cards[0], player_cards[1], dealer_cards[0]]
	dealer_had_blackjack = Blackjack.is_blackjack(dealer_cards)
	hole_visible = has_talisman("black") and losses >= 2
	phase = Phase.PLAY
	round_started.emit()
	if Blackjack.is_blackjack(player_cards) or Blackjack.is_blackjack(dealer_cards):
		_finish_round()
	changed.emit()


func hit() -> void:
	if not can_hit():
		return
	_draw_for_player()
	_rescue_with_rope()
	if player_total() > Blackjack.LIMIT:
		_finish_round()
	changed.emit()


func stand() -> void:
	if not can_stand():
		return
	_finish_round()
	changed.emit()


func double_down() -> void:
	if not can_double():
		return
	chips -= hand_bet
	hand_bet *= 2
	_draw_for_player()
	_rescue_with_rope()
	_finish_round()
	changed.emit()


func player_total() -> int:
	return Blackjack.total(player_cards, has_talisman("rubber"))


## Каждая раздача идёт из заново перетасованной копии колоды.
func _build_shoe() -> Array[Blackjack.Card]:
	var shoe: Array[Blackjack.Card] = []
	for card in deck:
		shoe.append(card.copy())
	shoe.shuffle()
	return shoe


func _draw_for_player() -> void:
	var card: Blackjack.Card = _shoe.pop_back()
	if has_talisman("frame") and card.rank >= 12 and randf() < 0.2:
		card.golden = true
	player_cards.append(card)


func _rescue_with_rope() -> void:
	if _rope_used or not has_talisman("rope") or player_total() <= Blackjack.LIMIT:
		return
	_rope_used = true
	card_dropped.emit(player_cards.pop_back())


func _finish_round() -> void:
	var result := RoundResult.new()
	result.chips_before = chips
	result.blackjack = Blackjack.is_blackjack(player_cards)
	result.player_total = player_total()
	var in_play := not result.blackjack and result.player_total <= Blackjack.LIMIT
	# С Buster дилер добирает всегда: ставка зависит от его карт.
	if not dealer_had_blackjack and (in_play or side_bets.has("buster")):
		_dealer_draw(result)
	result.dealer_total = Blackjack.total(dealer_cards)
	result.outcome = _judge(result)
	if result.outcome == Outcome.PUSH and has_talisman("tie"):
		result.outcome = Outcome.WIN
		result.fired.append("tie")

	match result.outcome:
		Outcome.WIN:
			_pay_win(result)
		Outcome.PUSH:
			chips += hand_bet
		_:
			result.amount = -hand_bet
			streak = 0
			losses += 1
			TalismanEffects.after_loss(self, result)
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


func _judge(result: RoundResult) -> Outcome:
	if result.player_total > Blackjack.LIMIT:
		return Outcome.BUST
	if dealer_had_blackjack:
		return Outcome.PUSH if result.blackjack else Outcome.LOSE
	if result.blackjack or result.dealer_total > Blackjack.LIMIT:
		return Outcome.WIN
	if result.player_total == result.dealer_total:
		return Outcome.PUSH
	return Outcome.WIN if result.player_total > result.dealer_total else Outcome.LOSE


## Прибыль = ставка × (1 + прибавки) × 1,5 за блэкджек.
func _pay_win(result: RoundResult) -> void:
	result.bonuses = TalismanEffects.win_bonuses(self)
	for bonus in result.bonuses:
		result.multiplier += bonus["delta"]
		result.fired.append(bonus["id"])
	result.amount = roundi(hand_bet * result.multiplier * (1.5 if result.blackjack else 1.0))
	chips += hand_bet + result.amount
	streak += 1
	losses = 0
	TalismanEffects.after_win(self, result)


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
