class_name Blackjack
extends RefCounted
## Чистые правила блэкджека: карты, колода, подсчёт очков.

const LIMIT := 21
const BLOOD_LIMIT := 23  # «Малая кровь»: лимит игрока
const JOKER := 0  # ранг джокера; масти у него нет
const SUITS: Array[String] = ["♠", "♥", "♦", "♣"]
const RANKS: Array[String] = ["", "A", "2", "3", "4", "5", "6", "7", "8", "9", "10", "J", "Q", "K"]


class Card extends RefCounted:
	var rank: int  # 0 — джокер, 1 — туз, 11..13 — J, Q, K
	var suit: int  # индекс в SUITS
	var golden := false
	var cut_value := -1  # после «Ножниц» карта стоит столько, ранг не меняется

	func _init(p_rank: int, p_suit: int) -> void:
		rank = p_rank
		suit = p_suit

	func is_red() -> bool:
		return suit == 1 or suit == 2

	func is_joker() -> bool:
		return rank == JOKER

	func is_cut() -> bool:
		return cut_value >= 0

	func value() -> int:
		if is_cut():
			return cut_value
		return 11 if rank == 1 else mini(rank, 10)

	## При «Малой крови» J, Q, K игрока стоят 11.
	func player_value(blood: bool) -> int:
		return 11 if blood and rank > 10 and not is_cut() else value()

	func copy() -> Card:
		return Card.new(rank, suit)

	func title() -> String:
		return "джокер" if is_joker() else RANKS[rank] + SUITS[suit]


static func new_deck() -> Array[Card]:
	var deck: Array[Card] = []
	for suit in SUITS.size():
		for rank in range(1, 14):
			deck.append(Card.new(rank, suit))
	return deck


static func new_joker() -> Card:
	return Card.new(JOKER, SUITS.size())


## rubber — «Резиновое очко»: 22 считается как 21. blood — «Малая кровь»: до 23, картинки по 11.
static func total(cards: Array[Card], rubber := false, blood := false) -> int:
	var limit := BLOOD_LIMIT if blood else LIMIT
	var sum := 0
	var aces := 0
	var jokers := 0
	for card in cards:
		sum += card.player_value(blood)
		aces += int(card.rank == 1 and not card.is_cut())
		jokers += int(card.is_joker())
	if jokers > 0:
		# Джокер сам берёт лучшее значение от 1 до 11.
		var low := sum - 10 * aces + jokers
		return low if low > limit else mini(limit, sum + 11 * jokers)
	while sum > limit and aces > 0 and not (rubber and sum == 22):
		sum -= 10
		aces -= 1
	return LIMIT if rubber and sum == 22 else sum


static func is_blackjack(cards: Array[Card]) -> bool:
	return cards.size() == 2 and cards[0].value() + cards[1].value() == LIMIT


## Убирает из стопки одну карту того же ранга и масти.
static func erase_match(cards: Array[Card], like: Card) -> void:
	for i in cards.size():
		if cards[i].rank == like.rank and cards[i].suit == like.suit:
			cards.remove_at(i)
			return


## Все карты руки подряд, от трёх; туз снизу или сверху, без перехода K-A-2.
static func is_straight(cards: Array[Card]) -> bool:
	if cards.any(func(card: Card) -> bool: return card.is_joker()):
		return false
	return cards.size() >= 3 and (_is_run(cards, 1) or _is_run(cards, 14))


static func _is_run(cards: Array[Card], ace: int) -> bool:
	var ranks: Array[int] = []
	for card in cards:
		var rank := ace if card.rank == 1 else card.rank
		if ranks.has(rank):
			return false
		ranks.append(rank)
	return ranks.max() - ranks.min() == ranks.size() - 1


## Прибавка к множителю: 3 карты +1, 4 +9, 5 +50, дальше ×5 за карту.
static func straight_bonus(length: int) -> float:
	match length:
		0, 1, 2:
			return 0.0
		3:
			return 1.0
		4:
			return 9.0
	return 50.0 * pow(5, length - 5)
