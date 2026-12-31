extends Node3D
## Витрина за спиной: четыре крюка, ценники и красная кнопка.
## Правил здесь нет: читает GameState и вызывает его методы.

## Что рассказать о предмете под мышью; пустой словарь прячет подсказку.
signal hint_changed(data: Dictionary, spot: Vector3)

const REROLL := 4  # номер зоны красной кнопки, до неё идут крюки
const TICKET_INK := Color("0c0805")
const BOX_INK := Color("d8c7a0")
const LIFT := 0.05
const DIM := 0.4  # ценник, который сейчас не по карману

var game: GameState:
	set(value):
		game = value
		game.changed.connect(refresh)
		refresh()
var active := false:  # игрок смотрит на витрину
	set(value):
		active = value
		_hover(hovered if active else -1)
var hovered := -1

@onready var slots: Array[Node] = [$shop_slot_0, $shop_slot_1, $shop_slot_2, $shop_slot_3]
@onready var titles: Array[Node] = $Titles.get_children()
@onready var displays: Array[Node] = $Displays.get_children()  # последнее табло — цена обновления
@onready var zones: Array[Node] = $Zones.get_children()
@onready var cap: Node3D = $shop_button_root/Cap
@onready var cap_height := cap.position.y


func _ready() -> void:
	for i in zones.size():
		var zone: Area3D = zones[i]
		zone.mouse_entered.connect(_on_zone_hover.bind(i, true))
		zone.mouse_exited.connect(_on_zone_hover.bind(i, false))
		zone.input_event.connect(_on_zone_input.bind(i))


func refresh() -> void:
	for i in slots.size():
		var id := _item_id(i)
		var side := GameData.is_side_bet(id)
		slots[i].get_node("Item").visible = id != ""
		slots[i].get_node("Item/Ticket").visible = side
		slots[i].get_node("Item/Box").visible = not side
		titles[i].visible = id != ""
		if id != "":
			titles[i].text = GameData.item(id)["name"]
			titles[i].modulate = TICKET_INK if side else BOX_INK
		_show_number(displays[i], game.price(id) if id != "" else -1, not game.shop_is_open or game.can_buy(i))
	_show_number(displays[REROLL], game.reroll_cost(), not game.shop_is_open or game.can_reroll())
	_send_hint()


func _item_id(index: int) -> String:
	return game.shop_items[index] if index < game.shop_items.size() else ""


func _show_number(display: MeshInstance3D, value: int, bright: bool) -> void:
	display.set_instance_shader_parameter("value", value)
	display.set_instance_shader_parameter("power", 1.0 if bright else DIM)


func _on_zone_hover(index: int, inside: bool) -> void:
	if inside:
		_hover(index)
	elif hovered == index:
		_hover(-1)


func _hover(index: int) -> void:
	hovered = index
	for i in slots.size():
		var lift := LIFT if active and i == hovered else 0.0
		for node: Node3D in [slots[i].get_node("Item"), titles[i]]:
			if not node.has_meta("rest"):
				node.set_meta("rest", node.position)
			var rest: Vector3 = node.get_meta("rest")
			create_tween().tween_property(node, "position", rest + Vector3(0.0, 0.0, lift), 0.12)
	_send_hint()


func _on_zone_input(_camera: Node, event: InputEvent, _position: Vector3, _normal: Vector3, _shape: int, index: int) -> void:
	if not active or event is not InputEventMouseButton:
		return
	if not event.pressed or event.button_index != MOUSE_BUTTON_LEFT:
		return
	if index == REROLL:
		_press_cap()
		game.reroll()
	else:
		game.buy(index)


func _press_cap() -> void:
	var tween := create_tween()
	tween.tween_property(cap, "position:y", cap_height - 0.035, 0.06)
	tween.tween_property(cap, "position:y", cap_height, 0.16)


# --- Подсказка ---

func _send_hint() -> void:
	if not active or hovered < 0:
		hint_changed.emit({}, Vector3.ZERO)
	elif hovered == REROLL:
		hint_changed.emit(_reroll_hint(), zones[hovered].global_position)
	else:
		hint_changed.emit(_item_hint(hovered), zones[hovered].global_position)


func _item_hint(index: int) -> Dictionary:
	var id := _item_id(index)
	if id == "":
		return {}
	var price := game.price(id)
	var status := "Клик — купить за %d зол." % price
	if not game.shop_is_open:
		status = _closed_reason()
	elif not game.has_room(id):
		status = "Нет места. Продать лишнее можно в мониторе, кнопка «Лавка»."
	elif game.gold < price:
		status = "Не хватает золотых: цена %d, у тебя %d." % [price, game.gold]
	return {
		"kind": "доп. ставка" if GameData.is_side_bet(id) else "талисман",
		"name": GameData.item(id)["name"], "text": GameData.item(id)["text"],
		"status": status, "ok": game.can_buy(index),
	}


func _reroll_hint() -> Dictionary:
	var cost := game.reroll_cost()
	var status := "Клик — обновить за %s фишек." % GameData.fmt(cost)
	if not game.shop_is_open:
		status = _closed_reason()
	elif not game.can_reroll():
		status = "Не хватает фишек: после обновления должно остаться на %s." % ("квоту" if game.night_done else "минимальную ставку")
	return {
		"kind": "красная кнопка", "name": "Обновить товары",
		"text": "Каждое следующее обновление за ночь дороже.",
		"status": status, "ok": game.can_reroll(),
	}


func _closed_reason() -> String:
	if game.phase == GameState.Phase.CALL:
		return "Сначала ответь на звонок в мониторе."
	return "Забег окончен." if game.phase in [GameState.Phase.WIN, GameState.Phase.OVER] else "Сейчас не продаётся."
