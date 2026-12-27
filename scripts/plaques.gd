extends Control
## MVP-плашки поверх стола: звонок, лавка, итог забега.
## Только показывает GameState и вызывает его методы; заменяется 3D-сценами без правки логики.

var game: GameState

@onready var title: Label = $Center/Panel/Box/Title
@onready var body: Label = $Center/Panel/Box/Body
@onready var goods: HBoxContainer = $Center/Panel/Box/Goods
@onready var owned_title: Label = $Center/Panel/Box/OwnedTitle
@onready var owned: HBoxContainer = $Center/Panel/Box/Owned
@onready var owned_bets_title: Label = $Center/Panel/Box/OwnedBetsTitle
@onready var owned_bets: HBoxContainer = $Center/Panel/Box/OwnedBets
@onready var buttons: HBoxContainer = $Center/Panel/Box/Buttons


func refresh() -> void:
	for box: Container in [goods, owned, owned_bets, buttons]:
		for child in box.get_children():
			box.remove_child(child)
			child.queue_free()
	visible = true
	if game.shop_is_open:
		_show_shop()
	elif game.phase == GameState.Phase.CALL:
		_show_call()
	elif game.phase in [GameState.Phase.WIN, GameState.Phase.OVER]:
		_show_end()
	else:
		visible = false
	goods.visible = goods.get_child_count() > 0
	owned.visible = owned.get_child_count() > 0
	owned_title.visible = game.shop_is_open
	owned_bets.visible = owned_bets.get_child_count() > 0
	owned_bets_title.visible = game.shop_is_open
	if visible:
		(buttons.get_child(-1) as Button).grab_focus()


func _show_call() -> void:
	var call := game.current_call()
	title.text = "Звонит телефон… %s" % call["caller"]
	body.text = "«%s»\n\nНочь %d из %d. Квота: %s. Мин. ставка: %s. Раздач: %d." % [
		call["line"], game.night, GameData.NIGHTS,
		GameData.fmt(game.quota), GameData.fmt(game.min_bet), game.hands_left]
	_button("Сесть за стол", game.end_night_call)


func _show_shop() -> void:
	var between_nights := game.phase == GameState.Phase.SHOP
	title.text = "Лавка · %d зол." % game.gold
	body.text = "Купить и продать можно только между раздачами."
	if between_nights:
		body.text = "Ночь %d пройдена, награда: %d зол. Фишки остаются у тебя: %s." % [
			game.night, game.night_reward, GameData.fmt(game.chips)]
	for i in game.shop_items.size():
		_good(i)

	owned_title.text = "Твои талисманы: %d / %d" % [game.talismans.size(), GameData.TALISMAN_SLOTS]
	_fill_owned(owned, game.talismans)
	owned_bets_title.text = "Твои доп. ставки: %d / %d" % [game.side_bets.size(), game.side_slots()]
	_fill_owned(owned_bets, game.side_bets)

	_button("Обновить товары (%s фишек)" % GameData.fmt(game.reroll_cost()), game.reroll, game.can_reroll())
	_button("Следующая ночь" if between_nights else "Закрыть", game.close_shop)


func _fill_owned(box: HBoxContainer, ids: Array[String]) -> void:
	for id in ids:
		var data := GameData.item(id)
		var button := _make_button("%s\nпродать за %d" % [data["name"], game.sell_price(id)], game.sell.bind(id), game.can_sell(id))
		button.add_theme_font_size_override("font_size", 14)
		button.tooltip_text = data["text"]
		box.add_child(button)


func _good(index: int) -> void:
	var id := game.shop_items[index]
	var panel := PanelContainer.new()
	panel.custom_minimum_size = Vector2(212, 200)
	goods.add_child(panel)
	var box := VBoxContainer.new()
	panel.add_child(box)
	if id == "":
		box.alignment = BoxContainer.ALIGNMENT_CENTER
		box.add_child(_label("куплено", 16, Color("a99bbd")))
		return
	var data := GameData.item(id)
	box.add_child(_label("доп. ставка" if GameData.is_side_bet(id) else "талисман", 13, Color("a99bbd")))
	box.add_child(_label(data["name"], 18, Color("ffd45e")))
	var text := _label(data["text"], 14, Color("efe6d2"))
	text.size_flags_vertical = Control.SIZE_EXPAND_FILL
	box.add_child(text)
	var caption := "Купить за %d зол." % game.price(id)
	if not game.has_room(id):
		caption = "Нет места"
	var button := _make_button(caption, game.buy.bind(index), game.can_buy(index))
	button.add_theme_font_size_override("font_size", 16)
	box.add_child(button)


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
