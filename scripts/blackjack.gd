class_name Blackjack
extends RefCounted
## Чистые правила блэкджека: карты, колода, подсчёт очков.

const LIMIT := 21
const SUITS: Array[String] = ["♠", "♥", "♦", "♣"]
const RANKS: Array[String] = ["", "A", "2", "3", "4", "5", "6", "7", "8", "9", "10", "J", "Q", "K"]


class Card extends RefCounted:
	var rank: int  # 1 — туз, 11..13 — J, Q, K
	var suit: int  # индекс в SUITS
	var golden := false

	func _init(p_rank: int, p_suit: int) -> void:
		rank = p_rank
		suit = p_suit

	func is_red() -> bool:
		return suit == 1 or suit == 2

	func value() -> int:
		return 11 if rank == 1 else mini(rank, 10)

	func copy() -> Card:
		return Card.new(rank, suit)

	func title() -> String:
		return RANKS[rank] + SUITS[suit]


static func new_deck() -> Array[Card]:
	var deck: Array[Card] = []
	for suit in SUITS.size():
		for rank in range(1, 14):
			deck.append(Card.new(rank, suit))
	return deck


## rubber — «Резиновое очко»: 22 считается как 21.
static func total(cards: Array[Card], rubber := false) -> int:
	var sum := 0
	var aces := 0
	for card in cards:
		sum += card.value()
		aces += int(card.rank == 1)
	while sum > LIMIT and aces > 0 and not (rubber and sum == 22):
		sum -= 10
		aces -= 1
	return LIMIT if rubber and sum == 22 else sum


static func is_blackjack(cards: Array[Card]) -> bool:
	return cards.size() == 2 and cards[0].value() + cards[1].value() == LIMIT
