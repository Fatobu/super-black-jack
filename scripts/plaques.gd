extends Control
## MVP-плашки поверх стола: звонок, лавка, итог забега.
## Только показывает GameState и вызывает его методы; заменяется 3D-сценами без правки логики.

var game: GameState
var first_choice: Button  # получает фокус на звонке, чтобы Enter не тратил золото
var spraying := false
var picked: Array[Blackjack.Card] = []  # карты под «Баллончик»

@onready var title: Label = $Center/Panel/Box/Title
@onready var body: Label = $Center/Panel/Box/Body
@onready var cards: VBoxContainer = $Center/Panel/Box/Cards
@onready var goods: HBoxContainer = $Center/Panel/Box/Goods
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
	spraying = spraying and game.can_spray()
	if spraying:
		_show_spray()
	elif game.shop_is_open:
		_show_shop()
	elif game.call_pick != "":
		_show_pick()
	elif game.phase == GameState.Phase.CALL:
		_show_call()
	elif game.phase in [GameState.Phase.WIN, GameState.Phase.OVER]:
		_show_end()
	else:
		visible = false
	cards.visible = cards.get_child_count() > 0
	goods.visible = goods.get_child_count() > 0
	owned.visible = owned.get_child_count() > 0
	owned_title.visible = game.shop_is_open
	owned_bets.visible = owned_bets.get_child_count() > 0
	owned_bets_title.visible = game.shop_is_open
	if visible:
		(first_choice if first_choice else buttons.get_child(-1) as Button).grab_focus()


func _show_call() -> void:
	var call := game.current_call()
	var terms := game.call_terms()
	title.text = "Звонит телефон… %s" % call["caller"]
	var reward := ""
	if game.night_closed:
		reward = "Ночь %d пройдена: +%d зол., всего %d." % [game.night, game.night_reward, game.gold]
		if game.debt_paid > 0:
			reward += " Долг %s списан." % GameData.fmt(game.debt_paid)
		reward += "\n\n"
	body.text = "%s«%s»\n\nНочь %d из %d. Квота: %s. Мин. ставка: %s. Раздач: %d." % [
		reward, call["line"], game.call_night(), GameData.NIGHTS,
		GameData.fmt(terms.x), GameData.fmt(terms.y), game.night_hands()]
	if game.call_options.is_empty():
		_button("Сесть за стол", game.end_night_call)
		return
	var boss_ahead := game.call_night() in GameData.BOSS_NIGHTS
	body.text += "\n%sВыбери одно:" % ("За столом будет босс. " if boss_ahead else "")
	for id in game.call_options:
		var take := _card("бонус", game.call_title(id), GameData.CALL_BONUSES[id]["text"], "Взять", game.take_call.bind(id))
		if not first_choice:
			first_choice = take
	var caption := "Варианты уже заменены" if game.call_rerolled else "Другие варианты (%d зол.)" % GameData.CALL_REROLL_COST
	_button(caption, game.reroll_call, game.can_reroll_call())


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
	body.text = "Купить и продать можно только между раздачами."
	for i in game.shop_items.size():
		_good(i)

	owned_title.text = "Твои талисманы: %d / %d" % [game.talismans.size(), game.talisman_slots()]
	_fill_owned(owned, game.talismans)
	owned_bets_title.text = "Твои доп. ставки: %d / %d" % [game.side_bets.size(), game.side_slots()]
	_fill_owned(owned_bets, game.side_bets)

	_button("Обновить товары (%s фишек)" % GameData.fmt(game.reroll_cost()), game.reroll, game.can_reroll())
	_button("Закрыть", game.close_shop)


func _fill_owned(box: HBoxContainer, ids: Array[String]) -> void:
	for id in ids:
		var data := GameData.item(id)
		var button := _make_button("%s\nпродать за %d" % [data["name"], game.sell_price(id)], game.sell.bind(id), game.can_sell(id))
		button.add_theme_font_size_override("font_size", 14)
		button.tooltip_text = data["text"]
		box.add_child(button)


func _good(index: int) -> void:
	var id := game.shop_items[index]
	if id == "":
		var box := _card_box()
		box.alignment = BoxContainer.ALIGNMENT_CENTER
		box.add_child(_label("куплено", 16, Color("a99bbd")))
		return
	var data := GameData.item(id)
	var kind := "доп. ставка" if GameData.is_side_bet(id) else "талисман"
	var caption := "Купить за %d зол." % game.price(id) if game.has_room(id) else "Нет места"
	_card(kind, data["name"], data["text"], caption, game.buy.bind(index), game.can_buy(index))


func _card_box() -> VBoxContainer:
	var panel := PanelContainer.new()
	panel.custom_minimum_size = Vector2(212, 200)
	goods.add_child(panel)
	var box := VBoxContainer.new()
	panel.add_child(box)
	return box


## Карточка товара или бонуса; возвращает её кнопку.
func _card(kind: String, heading: String, text: String, caption: String, action: Callable, enabled := true) -> Button:
	var box := _card_box()
	box.add_child(_label(kind, 13, Color("a99bbd")))
	box.add_child(_label(heading, 18, Color("ffd45e")))
	var description := _label(text, 14, Color("efe6d2"))
	description.size_flags_vertical = Control.SIZE_EXPAND_FILL
	box.add_child(description)
	var button := _make_button(caption, action, enabled)
	button.add_theme_font_size_override("font_size", 16)
	box.add_child(button)
	return button


func _show_end() -> void:
	var won := game.phase == GameState.Phase.WIN
	title.text = "Ты обыграл все восемь ночей" if won else "Забег окончен"
	body.text = "Ночь %d из %d. Фишки: %s, квота: %s." % [
		game.night, GameData.NIGHTS, GameData.fmt(game.chips), GameData.fmt(game.quota)]
	_button("Новый забег", game.new_run)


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
