extends Control
## MVP-плашки поверх стола: звонок, продажа своих вещей, итог забега.
## Покупка — на витрине в комнате (shop_wall.gd).
## Только показывает GameState и вызывает его методы; заменяется 3D-сценами без правки логики.

signal new_run_pressed

const CARD_SIZE := Vector2(272, 190)
const CARDS_FADE := 0.6

var game: GameState
var first_choice: Button  # получает фокус на звонке, чтобы Enter не тратил золото
var shop_outside := false  # игрок у витрины: плашка продажи на экране не нужна
var call_outside := false  # телефон в комнате ещё не сняли: бонусов на экране нет
var spraying := false
var picked: Array[Blackjack.Card] = []  # карты под «Баллончик»

@onready var center: Control = $Center
@onready var title: Label = $Center/Panel/Box/Title
@onready var body: Label = $Center/Panel/Box/Body
@onready var cards: VBoxContainer = $Center/Panel/Box/Cards
@onready var goods: HBoxContainer = $Center/Panel/Box/Goods
@onready var terms: Label = $Center/Panel/Box/Terms
@onready var owned_title: Label = $Center/Panel/Box/OwnedTitle
@onready var owned: HBoxContainer = $Center/Panel/Box/Owned
@onready var owned_bets_title: Label = $Center/Panel/Box/OwnedBetsTitle
@onready var owned_bets: HBoxContainer = $Center/Panel/Box/OwnedBets
@onready var buttons: HBoxContainer = $Center/Panel/Box/Buttons


func refresh() -> void:
	first_choice = null
	for box: Container in [cards, goods, owned, owned_bets, buttons]:
		for child in box.get_children():
			box.remove_child(child)
			child.queue_free()
	visible = true
	terms.text = ""
	$Dim.visible = game.phase != GameState.Phase.CALL  # на звонке экран и так чёрный
	spraying = spraying and game.can_spray()
	var selling := game.shop_is_open and not shop_outside
	if spraying:
		_show_spray()
	elif selling:
		_show_shop()
	elif game.call_pick != "":
		_show_pick()
	elif game.phase == GameState.Phase.CALL and not call_outside:
		_show_call()
	elif game.phase in [GameState.Phase.WIN, GameState.Phase.OVER]:
		_show_end()
	else:
		visible = false
	body.visible = body.text != ""
	terms.visible = terms.text != ""
	cards.visible = cards.get_child_count() > 0
	goods.visible = goods.get_child_count() > 0
	owned.visible = owned.get_child_count() > 0
	owned_title.visible = selling
	owned_bets.visible = owned_bets.get_child_count() > 0
	owned_bets_title.visible = selling
	if visible:
		(first_choice if first_choice else buttons.get_child(-1) as Button).grab_focus()


## Трубку сняли: на тёмном экране проступают бонусы.
func open_call() -> void:
	call_outside = false
	refresh()
	center.modulate.a = 0.0
	center.create_tween().tween_property(center, "modulate:a", 1.0, CARDS_FADE)


## Кто звонит и что говорит, показывает комната; здесь только выбор.
func _show_call() -> void:
	title.text = "Выбери одно"
	body.text = ""
	for id in game.call_options:
		var card := _bonus_card(game.call_title(id), GameData.CALL_BONUSES[id]["text"], game.take_call.bind(id))
		if not first_choice:
			first_choice = card
	terms.text = _call_terms()
	var caption := "Варианты уже заменены" if game.call_rerolled else "Другие варианты (%d зол.)" % GameData.CALL_REROLL_COST
	_button(caption, game.reroll_call, game.can_reroll_call())


## Мелкие строки под бонусами: условия следующей ночи и награда за прошлую.
func _call_terms() -> String:
	var next := game.call_terms()
	var parts: Array[String] = [
		"Ночь %d из %d" % [game.call_night(), GameData.NIGHTS],
		"Квота: %s" % GameData.fmt(next.x),
		"Мин. ставка: %s" % GameData.fmt(next.y),
		"Раздач: %d" % game.night_hands()]
	if game.call_night() in GameData.BOSS_NIGHTS:
		parts.append("За столом будет босс")
	var reward := "За прошлую ночь: +%d зол., всего %d" % [game.night_reward, game.gold]
	if game.debt_paid > 0:
		reward += " · Долг %s списан" % GameData.fmt(game.debt_paid)
	return " · ".join(parts) + "\n" + reward


## Второй выбор после «Мастера» и «Алхимии».
func _show_pick() -> void:
	var master := game.call_pick == "master"
	if master:
		title.text = "Мастер: какой талисман усилить?"
		body.text = "Он будет действовать вдвое сильнее, пока ты его не продашь."
	elif game.alchemy_from() == 0:
		title.text = "Алхимия: какой ранг превратить?"
		body.text = "Изменятся все карты этого ранга в твоей колоде."
	else:
		title.text = "Алхимия: во что превратить %s?" % Blackjack.RANKS[game.alchemy_from()]
		body.text = "В туза превратить нельзя."
	for value: Variant in game.pick_options():
		_button(GameData.item(value)["name"] if master else Blackjack.RANKS[value], game.choose_pick.bind(value))
		var button: Button = buttons.get_child(-1)
		button.custom_minimum_size.x = 50
		if master:
			button.tooltip_text = GameData.item(value)["text"]
	first_choice = buttons.get_child(0)


func open_spray() -> void:
	picked.clear()
	spraying = true
	refresh()


func _show_spray() -> void:
	title.text = "Баллончик"
	body.text = "Выбери до %d карт колоды и новую масть. Выбрано: %d. Карт в колоде: %d." % [
		GameData.SPRAY_CARDS, picked.size(), game.deck.size()]
	for suit in Blackjack.SUITS.size():
		var row := HFlowContainer.new()
		row.alignment = FlowContainer.ALIGNMENT_CENTER
		row.custom_minimum_size.x = 860
		cards.add_child(row)
		var in_suit := game.deck.filter(func(card: Blackjack.Card) -> bool: return card.suit == suit)
		in_suit.sort_custom(func(a: Blackjack.Card, b: Blackjack.Card) -> bool: return a.rank < b.rank)
		for card: Blackjack.Card in in_suit:
			var button := _make_button(card.title(), _toggle_pick.bind(card))
			button.toggle_mode = true
			button.set_pressed_no_signal(card in picked)
			button.disabled = picked.size() >= GameData.SPRAY_CARDS and not card in picked
			button.custom_minimum_size.x = 50
			if card.is_red():
				button.add_theme_color_override("font_color", Color("ff8b7a"))
			row.add_child(button)
	for suit in Blackjack.SUITS.size():
		_button("В %s" % Blackjack.SUITS[suit], _spray_to.bind(suit), not picked.is_empty())
	_button("Закрыть", _close_spray)


func _toggle_pick(card: Blackjack.Card) -> void:
	if card in picked:
		picked.erase(card)
	else:
		picked.append(card)
	refresh()


func _spray_to(suit: int) -> void:
	spraying = false
	game.spray(picked, suit)


func _close_spray() -> void:
	spraying = false
	refresh()


func _show_shop() -> void:
	title.text = "Лавка · %d зол." % game.gold
	body.text = "Здесь можно продать свои вещи. Новые товары — на витрине за спиной: отойди от экрана (Esc или S) и повернись (A или D)."
	owned_title.text = "Твои талисманы: %d / %d" % [game.talismans.size(), game.talisman_slots()]
	_fill_owned(owned, game.talismans)
	owned_bets_title.text = "Твои доп. ставки: %d / %d" % [game.side_bets.size(), game.side_slots()]
	_fill_owned(owned_bets, game.side_bets)

	_button("Закрыть", game.close_shop)


func _fill_owned(box: HBoxContainer, ids: Array[String]) -> void:
	for id in ids:
		var data := GameData.item(id)
		var button := _make_button("%s\nпродать за %d" % [data["name"], game.sell_price(id)], game.sell.bind(id), game.can_sell(id))
		button.add_theme_font_size_override("font_size", 14)
		button.tooltip_text = data["text"]
		box.add_child(button)


## Карточка бонуса нажимается целиком.
func _bonus_card(heading: String, text: String, action: Callable) -> Button:
	var card := _make_button("", action)
	card.custom_minimum_size = CARD_SIZE
	goods.add_child(card)
	var box := VBoxContainer.new()
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.alignment = BoxContainer.ALIGNMENT_CENTER
	box.add_theme_constant_override("separation", 10)
	card.add_child(box)
	box.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT, Control.PRESET_MODE_MINSIZE, 14)
	box.add_child(_label(heading, 22, Color("ffd45e")))
	box.add_child(_label(text, 16, Color("efe6d2")))
	return card


func _show_end() -> void:
	var won := game.phase == GameState.Phase.WIN
	title.text = "Ты обыграл все восемь ночей" if won else "Забег окончен"
	body.text = "Ночь %d из %d. Фишки: %s, квота: %s." % [
		game.night, GameData.NIGHTS, GameData.fmt(game.chips), GameData.fmt(game.quota)]
	_button("Новый забег", new_run_pressed.emit)


func _label(text: String, font_size: int, color: Color) -> Label:
	var label := Label.new()
	label.text = text
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.add_theme_font_size_override("font_size", font_size)
	label.add_theme_color_override("font_color", color)
	return label


func _button(text: String, action: Callable, enabled := true) -> void:
	buttons.add_child(_make_button(text, action, enabled))


func _make_button(text: String, action: Callable, enabled := true) -> Button:
	var button := Button.new()
	button.text = text
	button.disabled = not enabled
	button.pressed.connect(action)
	return button
