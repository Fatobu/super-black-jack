extends Node3D
## Вид стола: показывает GameState картами, подписями и кнопками.
## Правил здесь нет, они в game_state.gd.

const CARD_SIZE := Vector3(0.5, 0.012, 0.7)
const CARD_STEP := 0.56
const HAND_WIDTH := 1.36
const FLAT := Vector3(-PI / 2.0, 0.0, 0.0)
const FACE_COLOR := Color("f7f1e1")
const BACK_COLOR := Color("6d2f4f")
const DEALER_DELAY := 0.45
const BET_SLOT_STEP := 1.1

var showing_result := false  # идёт показ расчёта, кнопки заблокированы
var shown_chips := 0
var dealer_shown := 2
var hole_open := false
var pinned_slot := -1
var shown_bet_slots := 0

@onready var game: GameState = %Game
@onready var plaques: Control = %Plaques
@onready var camera: Camera3D = $Camera3D
@onready var player_zone: Node3D = $Table/PlayerZone/Cards
@onready var dealer_zone: Node3D = $Table/DealerZone/Cards
@onready var deck_spot: Node3D = $Table/Deck
@onready var player_info: Label3D = $Table/PlayerZone/Info
@onready var dealer_info: Label3D = $Table/DealerZone/Info
@onready var message: Label3D = $Table/Message
@onready var details: Label3D = $Table/Details
@onready var slots: Array[Node] = $Table/TalismanTray.find_children("Slot*", "Node3D", false)
@onready var bet_slots: Array[Node] = $Table/SideBets.find_children("Slot*", "Node3D", false)
@onready var info_panel: PanelContainer = %TalismanInfo


func _ready() -> void:
	%DealButton.pressed.connect(game.deal)
	%HitButton.pressed.connect(game.hit)
	%StandButton.pressed.connect(game.stand)
	%DoubleButton.pressed.connect(game.double_down)
	%FinishButton.pressed.connect(game.finish_night)
	%ShopButton.pressed.connect(game.open_shop)
	%BetDownButton.pressed.connect(func() -> void: game.set_bet(game.bet - game.min_bet))
	%BetUpButton.pressed.connect(func() -> void: game.set_bet(game.bet + game.min_bet))
	%BetHalfButton.pressed.connect(func() -> void: game.set_bet(floori(game.chips / 2.0)))
	%BetAllButton.pressed.connect(func() -> void: game.set_bet(game.chips))
	# Подсказки общие: сначала слоты талисманов, за ними доп. ставки.
	var hint_slots := slots + bet_slots
	for i in hint_slots.size():
		var area: Area3D = hint_slots[i].get_node("Area")
		area.mouse_entered.connect(_show_hint.bind(i))
		area.mouse_exited.connect(_on_slot_exited)
		area.input_event.connect(_on_slot_input.bind(i))

	game.round_started.connect(_on_round_started)
	game.card_dropped.connect(_on_card_dropped)
	game.round_finished.connect(_on_round_finished)
	game.night_call_started.connect(func(_call: Dictionary) -> void: _say("", ""))
	game.changed.connect(_refresh)
	plaques.game = game
	game.new_run()


func _refresh() -> void:
	_refresh_hud()
	_refresh_buttons()
	_refresh_tray()
	_refresh_side_bets()
	_sync_hand(player_zone, game.player_cards, game.player_cards.size(), true)
	_sync_hand(dealer_zone, game.dealer_cards, dealer_shown, hole_open)
	_refresh_totals()
	plaques.refresh()
	if plaques.visible:
		pinned_slot = -1
		info_panel.hide()


func _refresh_hud() -> void:
	if not showing_result:
		shown_chips = game.chips
	%NightLabel.text = "НОЧЬ %d из %d" % [game.night, GameData.NIGHTS]
	%ChipsLabel.text = "ФИШКИ: %s / %s" % [GameData.fmt(shown_chips), GameData.fmt(game.quota)]
	%QuotaBar.max_value = game.quota
	%QuotaBar.value = shown_chips
	%HandsLabel.text = "РАЗДАЧ: %d" % game.hands_left
	%MinBetLabel.text = "МИН. СТАВКА: %s" % GameData.fmt(game.min_bet)


func _refresh_buttons() -> void:
	var free := not showing_result
	var betting := free and game.phase == GameState.Phase.BET and not game.night_done
	%DealButton.disabled = not (free and game.can_deal())
	%HitButton.disabled = not (free and game.can_hit())
	%StandButton.disabled = not (free and game.can_stand())
	%DoubleButton.disabled = not (free and game.can_double())
	%FinishButton.disabled = not (free and game.can_finish_night())
	%ShopButton.disabled = not (free and game.can_open_shop())
	%BetDownButton.disabled = not betting or game.bet <= game.min_bet
	for button: Button in [%BetUpButton, %BetHalfButton, %BetAllButton]:
		button.disabled = not betting or game.bet >= game.chips
	%BetHalfButton.disabled = not betting
	var in_round := showing_result or game.phase == GameState.Phase.PLAY
	%BetLabel.text = "СТАВКА: %s" % GameData.fmt(game.hand_bet if in_round else game.bet)
	%ShopButton.text = "Лавка · %d зол." % game.gold
	var lost := free and game.night_done and game.chips < game.quota
	%FinishButton.text = "Итоги забега" if lost else "Закрыть ночь"


func _refresh_totals() -> void:
	if game.player_cards.is_empty():
		player_info.text = "ТВОИ КАРТЫ"
		dealer_info.text = "ДИЛЕР"
		return
	var total := game.player_total()
	player_info.text = "СУММА: %d · СТАВКА: %s" % [total, GameData.fmt(game.hand_bet)]
	if total > Blackjack.LIMIT:
		player_info.text = "СУММА: %d · ПЕРЕБОР" % total
	var seen := game.dealer_cards.slice(0, dealer_shown if hole_open else 1)
	dealer_info.text = "ДИЛЕР: %d" % Blackjack.total(seen)


func _say(text: String, more: String, color := Color("ffd45e")) -> void:
	message.text = text
	message.modulate = color
	details.text = more


# --- Раздача ---

func _on_round_started() -> void:
	dealer_shown = 2
	hole_open = game.hole_visible
	_say("", "")


func _on_card_dropped(card: Blackjack.Card) -> void:
	var node := _make_card(card, true)
	$Table/PlayerZone.add_child(node)
	node.position = Vector3(0.0, 0.2, 0.0)
	var tween := node.create_tween()
	tween.tween_interval(0.5)
	tween.tween_property(node, "position", Vector3(0.0, 0.3, 1.6), 0.4)
	tween.tween_callback(node.queue_free)
	_say("Трос сбросил %s" % card.title(), "")


## Деньги уже посчитаны; здесь только вскрытие дилера и показ итога.
func _on_round_finished(result: GameState.RoundResult) -> void:
	showing_result = true
	shown_chips = result.chips_before
	await get_tree().create_timer(DEALER_DELAY).timeout
	hole_open = true
	_refresh()
	while dealer_shown < game.dealer_cards.size():
		await get_tree().create_timer(DEALER_DELAY).timeout
		dealer_shown += 1
		_refresh()
	await get_tree().create_timer(DEALER_DELAY).timeout
	showing_result = false
	_show_result(result)
	_refresh()


func _show_result(result: GameState.RoundResult) -> void:
	var lines: Array[String] = []
	var amount := GameData.fmt(absi(result.amount))
	match result.outcome:
		GameState.Outcome.WIN:
			var steps := "множитель %s" % GameData.num(result.multiplier)
			if not result.bonuses.is_empty():
				var parts: Array[String] = []
				for bonus in result.bonuses:
					parts.append("%s +%s" % [bonus["label"], GameData.num(bonus["delta"])])
				steps += " (%s)" % ", ".join(parts)
			if result.blackjack:
				steps += " × 1,5 за блэкджек"
			lines.append(("рука +%s, " % amount if result.side_payouts else "") + steps)
			lines.append_array(_side_lines(result))
			lines.append_array(result.notes)
			var all := result.amount
			for payout in result.side_payouts:
				all += payout["amount"]
			_say(("БЛЭКДЖЕК! +%s" if result.blackjack else "ПОБЕДА +%s") % GameData.fmt(all), " · ".join(lines))
		GameState.Outcome.PUSH:
			lines.append("ставка вернулась")
			lines.append_array(_side_lines(result))
			_say("НИЧЬЯ", " · ".join(lines), Color("efe6d2"))
		_:
			lines.append_array(_side_lines(result))
			lines.append_array(result.notes)
			var title := "ПЕРЕБОР" if result.outcome == GameState.Outcome.BUST else "ПРОИГРЫШ"
			_say("%s −%s" % [title, amount], " · ".join(lines), Color("ff8b7a"))
	for i in game.talismans.size():
		if game.talismans[i] in result.fired:
			_hop(slots[i].get_node("Card"), 0.13)
	for i in game.side_bets.size():
		if game.side_bets[i] in result.fired:
			_hop(bet_slots[i].get_node("Card"), 0.02)


func _side_lines(result: GameState.RoundResult) -> Array[String]:
	var lines: Array[String] = []
	for payout in result.side_payouts:
		var echo := " (эхо)" if payout["echo"] else ""
		lines.append("%s%s +%s" % [GameData.item(payout["id"])["name"], echo, GameData.fmt(payout["amount"])])
	return lines


func _hop(node: Node3D, base: float) -> void:
	var tween := node.create_tween().set_loops(2)
	tween.tween_property(node, "position:y", base + 0.15, 0.15)
	tween.tween_property(node, "position:y", base, 0.2)


# --- Карты ---

## Приводит карты зоны к руке: лишние убирает, недостающие сдаёт из колоды.
func _sync_hand(zone: Node3D, cards: Array[Blackjack.Card], shown: int, hole_up: bool) -> void:
	var count := mini(shown, cards.size())
	var same := 0
	for node in zone.get_children():
		if same < count and node.get_meta("card") == cards[same]:
			same += 1
			continue
		zone.remove_child(node)
		node.queue_free()
	var is_dealer := zone == dealer_zone
	for i in range(same, count):
		var node := _make_card(cards[i], true)
		zone.add_child(node)
		node.global_position = deck_spot.global_position + Vector3.UP * 0.3
	if is_dealer and count > 1:
		_turn(zone.get_child(1), hole_up)
	if same != count or zone.get_meta("count", 0) != count:
		_layout(zone)
	zone.set_meta("count", count)


func _make_card(card: Blackjack.Card, face_up: bool) -> Node3D:
	var node := Node3D.new()
	node.set_meta("card", card)
	node.add_child(_box("Body", CARD_SIZE, FACE_COLOR))
	# Тёмная кромка, чтобы карты внахлёст не сливались; у золотых она золотая.
	var edge_size := 0.05 if card.golden else 0.02
	node.add_child(_box("Edge", CARD_SIZE + Vector3(edge_size, -0.004, edge_size), Color("ffc02e") if card.golden else Color("1c1822")))

	var face := Label3D.new()
	face.name = "Face"
	face.text = Blackjack.RANKS[card.rank] + "\n" + Blackjack.SUITS[card.suit]
	face.font_size = 96
	face.pixel_size = 0.0025
	face.line_spacing = -30.0
	face.outline_size = 0
	face.modulate = Color("b5251c") if card.is_red() else Color("1c1822")
	face.rotation = FLAT
	# Индекс сдвинут влево, чтобы его было видно в руке внахлёст.
	face.position = Vector3(-0.1, CARD_SIZE.y, 0.0)
	node.add_child(face)
	_turn(node, face_up)
	return node


func _turn(node: Node3D, face_up: bool) -> void:
	node.get_node("Face").visible = face_up
	var body: MeshInstance3D = node.get_node("Body")
	(body.material_override as StandardMaterial3D).albedo_color = FACE_COLOR if face_up else BACK_COLOR


func _box(node_name: String, size: Vector3, color: Color) -> MeshInstance3D:
	var mesh := BoxMesh.new()
	mesh.size = size
	var material := StandardMaterial3D.new()
	material.albedo_color = color
	material.roughness = 0.8
	var node := MeshInstance3D.new()
	node.name = node_name
	node.mesh = mesh
	node.material_override = material
	return node


## Держит карты по центру зоны; длинная рука ложится внахлёст.
func _layout(zone: Node3D) -> void:
	var count := zone.get_child_count()
	var step := minf(CARD_STEP, HAND_WIDTH / maxf(count - 1, 1))
	for i in count:
		var card: Node3D = zone.get_child(i)
		var target := Vector3((i - (count - 1) / 2.0) * step, 0.012 + i * 0.014, 0.0)
		var tween := card.create_tween()
		tween.tween_property(card, "position", target, 0.25).set_ease(Tween.EASE_OUT).set_trans(Tween.TRANS_CUBIC)


# --- Талисманы и доп. ставки ---

func _refresh_tray() -> void:
	for i in slots.size():
		var filled := i < game.talismans.size()
		slots[i].get_node("Card").visible = filled
		slots[i].get_node("Name").visible = not filled
		if filled:
			slots[i].get_node("Card/Title").text = GameData.TALISMANS[game.talismans[i]]["name"]


func _refresh_side_bets() -> void:
	for i in bet_slots.size():
		var filled := i < game.side_bets.size()
		bet_slots[i].get_node("Card").visible = filled
		bet_slots[i].get_node("Empty").visible = not filled
		if filled:
			bet_slots[i].get_node("Card/Title").text = GameData.SIDE_BETS[game.side_bets[i]]["name"]
	# Пока открыта лавка, ряд не трогаем: игрок увидит сдвиг, когда закроет её.
	if shown_bet_slots != game.side_slots() and not game.shop_is_open:
		_layout_bet_slots(game.side_slots())


## Открытые слоты стоят рядом по центру стола, закрытых не видно.
func _layout_bet_slots(count: int) -> void:
	var animate := shown_bet_slots > 0
	for i in bet_slots.size():
		var slot: Node3D = bet_slots[i]
		var x := (i - (count - 1) / 2.0) * BET_SLOT_STEP
		if animate and slot.visible and i < count:
			slot.create_tween().tween_property(slot, "position:x", x, 0.35).set_ease(Tween.EASE_OUT).set_trans(Tween.TRANS_CUBIC)
		else:
			slot.position.x = x
		slot.visible = i < count
	shown_bet_slots = count


## Что рассказать о слоте. Пустой ответ — подсказки нет.
func _hint(index: int) -> Dictionary:
	if index < slots.size():
		return GameData.item(game.talismans[index]) if index < game.talismans.size() else {}
	index -= slots.size()
	if index < game.side_bets.size():
		return GameData.item(game.side_bets[index])
	if index < game.side_slots():
		return {"name": "Свободный слот", "text": "Доп. ставки продаются в лавке. Срабатывают сами, фишек за раздачу не требуют."}
	return {}


func _show_hint(index: int) -> void:
	var data := _hint(index)
	if data.is_empty() or plaques.visible:
		return
	%InfoTitle.text = data["name"]
	%InfoText.text = data["text"]
	info_panel.show()
	info_panel.reset_size()
	# Плашка встаёт над лотком у левого края, чтобы не закрывать карты.
	var tray: Vector3 = $Table/TalismanTray.global_position + Vector3(0.0, 0.0, -0.75)
	info_panel.position = Vector2(16.0, camera.unproject_position(tray).y - info_panel.size.y - 16.0)


## Уход мыши возвращает закреплённую кликом плашку или прячет описание.
func _on_slot_exited() -> void:
	info_panel.hide()
	if pinned_slot >= 0:
		_show_hint(pinned_slot)


func _on_slot_input(_camera: Node, event: InputEvent, _position: Vector3, _normal: Vector3, _shape: int, index: int) -> void:
	if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
		pinned_slot = -1 if pinned_slot == index or _hint(index).is_empty() else index
		_show_hint(index)
