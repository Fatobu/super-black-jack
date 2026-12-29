extends Node3D
## Вид стола: показывает GameState картами, подписями и кнопками.
## Правил здесь нет, они в game_state.gd.

const CARD_SIZE := Vector3(0.5, 0.012, 0.7)
const CARD_STEP := 0.56
const HAND_WIDTH := 1.36  # от центра первой карты до центра последней
# После сплита руки меньше и стоят рядом.
const SPLIT_SCALE := 0.8
const SPLIT_HAND_WIDTH := 0.62
const SPLIT_HAND_STEP := 1.0
const FLAT := Vector3(-PI / 2.0, 0.0, 0.0)
const FACE_COLOR := Color("f7f1e1")
const BACK_COLOR := Color("6d2f4f")
const PICK_COLOR := Color("ffd45e")
const DEALER_DELAY := 0.45
const BET_SLOT_STEP := 1.1

var showing_result := false  # идёт показ расчёта, кнопки заблокированы
var shown_chips := 0
var dealer_shown := 2
var hole_open := false
var pinned_slot := -1
var shown_bet_slots := 0
var drop_note := ""  # что сбросил «Трос» в этой раздаче
var card_action := Callable()  # что сделать с картой, по которой кликнут
var card_action_name := ""

@onready var game: GameState = %Game
@onready var plaques: Control = %Plaques
@onready var camera: Camera3D = $Camera3D
@onready var player_hands: Array[Node] = $Table/PlayerZone.find_children("Hand*", "Node3D", false)
@onready var dealer_zone: Node3D = $Table/DealerZone/Cards
@onready var deck_spot: Node3D = $Table/Deck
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
	%SplitButton.pressed.connect(game.split)
	%CutButton.pressed.connect(_toggle_card_action.bind("Ножницы", game.cut_card))
	%SwapButton.pressed.connect(_toggle_card_action.bind("Подмена", game.swap_card))
	%SleeveButton.pressed.connect(_toggle_card_action.bind("В рукав", game.sleeve_away))
	%PullButton.pressed.connect(game.pull_from_sleeve)
	%PeekButton.pressed.connect(game.peek)
	%SprayButton.pressed.connect(func() -> void: plaques.open_spray())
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
	game.changed.connect(_on_changed)
	plaques.game = game
	game.new_run()


func _on_changed() -> void:
	card_action_name = ""
	_refresh()


func _refresh() -> void:
	_refresh_hud()
	_refresh_buttons()
	_refresh_tray()
	_refresh_side_bets()
	_refresh_cards()
	_refresh_totals()
	if game.phase == GameState.Phase.PLAY:
		_refresh_play_message()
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
	%SplitButton.visible = free and game.can_split()
	if %SplitButton.visible:
		%SplitButton.text = "Сплит (−%s)" % GameData.fmt(game.current_hand().bet)
	%CutButton.visible = free and game.can_cut()
	%SwapButton.visible = free and game.can_swap()
	%SleeveButton.visible = free and game.can_sleeve()
	%PullButton.visible = free and game.can_pull()
	if %PullButton.visible:
		%PullButton.text = "Из рукава: %s" % game.sleeve_card.title()
	%PeekButton.visible = free and game.can_peek()
	%PeekButton.text = "Зеркальце (%d)" % game.peeks_left
	%SprayButton.visible = free and game.can_spray()
	_refresh_stand_button(free)
	%FinishButton.disabled = not (free and game.can_finish_night())
	%ShopButton.disabled = not (free and game.can_open_shop())
	%BetDownButton.disabled = not betting or game.bet <= game.min_bet
	for button: Button in [%BetUpButton, %BetHalfButton, %BetAllButton]:
		button.disabled = not betting or game.bet >= game.chips
	%BetHalfButton.disabled = not betting
	var in_round := showing_result or game.phase == GameState.Phase.PLAY
	var staked := 0
	for hand in game.hands:
		staked += hand.bet
	%BetLabel.text = "СТАВКА: %s" % GameData.fmt(staked if in_round else game.bet)
	%ShopButton.text = "Лавка · %d зол." % game.gold
	var lost := free and game.night_done and game.chips < game.quota
	%FinishButton.text = "Итоги забега" if lost else "Закрыть ночь"


## Выше лимита «Хватит» значит другое: забрать стрит или оставить перебор.
func _refresh_stand_button(free: bool) -> void:
	var text := "Хватит"
	if free and game.can_stand() and game.total_of(game.current_hand()) > Blackjack.LIMIT:
		text = "Оставить" if game.is_bust(game.current_hand()) else "Забрать стрит"
	%StandButton.text = text
	%StandButton.add_theme_font_size_override("font_size", 14 if text == "Забрать стрит" else 18)


func _refresh_totals() -> void:
	if game.hands.is_empty():
		player_hands[0].get_node("Info").text = "ТВОИ КАРТЫ"
		dealer_info.text = "ДИЛЕР"
		return
	var is_split := game.hands.size() > 1
	for i in game.hands.size():
		var hand := game.hands[i]
		var info: Label3D = player_hands[i].get_node("Info")
		var total := game.total_of(hand)
		if is_split:
			# Две подписи стоят рядом, поэтому короткие; общая ставка видна внизу.
			info.text = ("ПЕРЕБОР: %d" if game.is_bust(hand) else "СУММА: %d") % total
			if hand.bet > game.base_bet:
				info.text += " · ×2"
		else:
			var status := "ПЕРЕБОР" if game.is_bust(hand) else "СТАВКА: %s" % GameData.fmt(hand.bet)
			info.text = "СУММА: %d · %s" % [total, status]
		# Золотая подпись — рука, которой сейчас ходят.
		var playing := is_split and game.phase == GameState.Phase.PLAY and i == game.active_hand
		info.modulate = Color("ffd45e") if playing else Color("efe6d2")
	var seen := game.dealer_cards.slice(0, dealer_shown if hole_open else 1)
	dealer_info.text = "ДИЛЕР: %d" % Blackjack.total(seen)


func _say(text: String, more: String, color := Color("ffd45e")) -> void:
	message.text = text
	message.modulate = color
	details.text = more


## Подсказка в центре стола, пока идёт раздача.
func _refresh_play_message() -> void:
	var hand := game.current_hand()
	var length := hand.straight()
	var title := drop_note
	var lines: Array[String] = []
	var color := Color("ffd45e")
	if card_action_name != "":
		title = card_action_name.to_upper()
		lines.append("Нажми на свою карту")
	elif game.is_bust(hand):
		title = "ПЕРЕБОР"
		color = Color("ff8b7a")
		lines.append("Спаси руку кнопкой справа или нажми «Оставить»")
	elif length > 0:
		title = "СТРИТ %d: +%s к множителю" % [length, GameData.num(Blackjack.straight_bonus(length))]
		var next := GameData.num(Blackjack.straight_bonus(length + 1))
		if game.total_of(hand) > Blackjack.LIMIT:
			lines.append("Больше 21, но стрит побеждает сразу. Следующая по порядку: +%s, не по порядку — перебор" % next)
		else:
			lines.append("Следующая карта по порядку: +%s. Не по порядку — стрит сорван" % next)
	elif hand.straight_broken:
		lines.append("Стрит сорван")
	if game.peeked_card:
		lines.append("Следующая карта: %s" % game.peeked_card.title())
	_say(title, " · ".join(lines), color)


## Повторное нажатие кнопки отменяет выбор карты.
func _toggle_card_action(action_name: String, action: Callable) -> void:
	card_action_name = "" if card_action_name == action_name else action_name
	card_action = action
	_refresh()


func _on_card_input(_camera: Node, event: InputEvent, _position: Vector3, _normal: Vector3, _shape: int, node: Node3D) -> void:
	if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
		var index := _pickable_index(node)
		if index >= 0:
			card_action.call(index)


## Номер карты в текущей руке или -1, если её сейчас нельзя выбрать.
func _pickable_index(node: Node3D) -> int:
	if card_action_name == "" or showing_result or game.phase != GameState.Phase.PLAY:
		return -1
	return game.current_hand().cards.find(node.get_meta("card"))


func _on_card_hover(node: Node3D, inside: bool) -> void:
	if node.get_node("Face").visible:
		_paint_body(node, PICK_COLOR if inside and _pickable_index(node) >= 0 else FACE_COLOR)


# --- Раздача ---

func _on_round_started() -> void:
	dealer_shown = 2
	hole_open = game.hole_visible
	drop_note = ""
	_say("", "")


func _on_card_dropped(card: Blackjack.Card) -> void:
	var node := _make_card(card)
	_turn(node, true)
	$Table/PlayerZone.add_child(node)
	node.position = Vector3(player_hands[game.active_hand].position.x, 0.2, 0.0)
	var tween := node.create_tween()
	tween.tween_interval(0.5)
	tween.tween_property(node, "position", Vector3(node.position.x, 0.3, 1.6), 0.4)
	tween.tween_callback(node.queue_free)
	drop_note = "Трос сбросил %s" % card.title()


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
	var net := 0
	for out in result.hands:
		net += out.amount
	for payout in result.side_payouts:
		net += payout["amount"]
	var lines: Array[String] = []
	if result.hands.size() > 1:
		for i in result.hands.size():
			var out := result.hands[i]
			var steps := ", множитель %s" % GameData.num(out.multiplier) if out.multiplier != 1.0 else ""
			lines.append("рука %d: %s%s" % [i + 1, _signed(out.amount), steps])
	else:
		var steps := _steps(result.hands[0])
		if steps != "" and result.side_payouts:
			steps = "рука %s, %s" % [_signed(result.hands[0].amount), steps]
		if steps != "":
			lines.append(steps)
	lines.append_array(_side_lines(result))
	lines.append_array(result.notes)
	_say(_result_title(result, net), " · ".join(lines), _result_color(result, net))

	for i in game.talismans.size():
		if game.talismans[i] in result.fired:
			_hop(slots[i].get_node("Card"), 0.13)
	for i in game.side_bets.size():
		if game.side_bets[i] in result.fired:
			_hop(bet_slots[i].get_node("Card"), 0.02)


func _result_title(result: GameState.RoundResult, net: int) -> String:
	if result.hands.size() > 1:
		return "СПЛИТ %d/%d · %s" % [result.wins, result.hands.size(), _signed(net)]
	var out := result.hands[0]
	match out.outcome:
		GameState.Outcome.WIN:
			var word := "СТРИТ!" if out.straight else "БЛЭКДЖЕК!" if out.blackjack else "ПОБЕДА"
			return "%s %s" % [word, _signed(net)]
		GameState.Outcome.PUSH:
			return "НИЧЬЯ"
		GameState.Outcome.BUST:
			return "ПЕРЕБОР %s" % _signed(out.amount)
	return "ПРОИГРЫШ %s" % _signed(out.amount)


func _result_color(result: GameState.RoundResult, net: int) -> Color:
	if result.hands[0].outcome == GameState.Outcome.PUSH and result.hands.size() == 1:
		return Color("efe6d2")
	var good := net >= 0 if result.hands.size() > 1 else result.wins > 0
	return Color("ffd45e") if good else Color("ff8b7a")


## Из чего сложился итог одной руки.
func _steps(out: GameState.HandResult) -> String:
	if out.outcome == GameState.Outcome.PUSH:
		return "ставка вернулась"
	if out.outcome != GameState.Outcome.WIN:
		return ""
	var steps := "множитель %s" % GameData.num(out.multiplier)
	if not out.bonuses.is_empty():
		var parts: Array[String] = []
		for bonus in out.bonuses:
			parts.append("%s +%s" % [bonus["label"], GameData.num(bonus["delta"])])
		steps += " (%s)" % ", ".join(parts)
	if out.blackjack:
		steps += " × 1,5 за блэкджек"
	return steps


func _signed(amount: int) -> String:
	if amount == 0:
		return "0"
	return ("+%s" if amount > 0 else "−%s") % GameData.fmt(absi(amount))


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

## Раскладывает карты по зонам. Карта, сменившая место, переезжает, новая приходит из колоды.
func _refresh_cards() -> void:
	var spare := {}  # карта -> её узел, пока не занявший место
	var zones: Array[Node3D] = [dealer_zone]
	for hand in player_hands:
		zones.append(hand.get_node("Cards"))
	for zone in zones:
		for node in zone.get_children():
			spare[node.get_meta("card")] = node

	_place_cards(dealer_zone, game.dealer_cards.slice(0, dealer_shown), spare)
	var count := game.hands.size()
	var is_split := count > 1
	for i in player_hands.size():
		var hand: Node3D = player_hands[i]
		hand.visible = i < maxi(count, 1)
		hand.position.x = (i - (count - 1) / 2.0) * SPLIT_HAND_STEP if is_split else 0.0
		hand.get_node("Cards").scale = Vector3.ONE * (SPLIT_SCALE if is_split else 1.0)
		var cards: Array[Blackjack.Card] = []
		if i < count:
			cards = game.hands[i].cards
		_place_cards(hand.get_node("Cards"), cards, spare)

	for node: Node3D in spare.values():
		node.get_parent().remove_child(node)
		node.queue_free()
	for zone in zones:
		for i in zone.get_child_count():
			_turn(zone.get_child(i), zone != dealer_zone or i != 1 or hole_open)
		_layout(zone, SPLIT_HAND_WIDTH if is_split and zone != dealer_zone else HAND_WIDTH)


func _place_cards(zone: Node3D, cards: Array[Blackjack.Card], spare: Dictionary) -> void:
	for i in cards.size():
		var node: Node3D = spare.get(cards[i])
		if node:
			spare.erase(cards[i])
			if node.get_parent() != zone:
				node.reparent(zone)
		else:
			node = _make_card(cards[i])
			zone.add_child(node)
			node.global_position = deck_spot.global_position + Vector3.UP * 0.3
		zone.move_child(node, i)


func _make_card(card: Blackjack.Card) -> Node3D:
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

	# Метка «Ножниц»: сколько теперь стоит карта.
	var cut: Label3D = face.duplicate()
	cut.name = "Cut"
	cut.font_size = 44
	cut.modulate = Color("6d2f8f")
	cut.position = Vector3(-0.1, CARD_SIZE.y, 0.27)
	node.add_child(cut)

	var area := Area3D.new()
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = CARD_SIZE
	shape.shape = box
	area.add_child(shape)
	area.monitoring = false
	area.collision_mask = 0
	area.input_event.connect(_on_card_input.bind(node))
	area.mouse_entered.connect(_on_card_hover.bind(node, true))
	area.mouse_exited.connect(_on_card_hover.bind(node, false))
	node.add_child(area)
	return node


func _turn(node: Node3D, face_up: bool) -> void:
	var card: Blackjack.Card = node.get_meta("card")
	node.get_node("Face").visible = face_up
	node.get_node("Cut").visible = face_up and card.is_cut()
	node.get_node("Cut").text = "½ = %d" % card.cut_value
	_paint_body(node, FACE_COLOR if face_up else BACK_COLOR)


func _paint_body(node: Node3D, color: Color) -> void:
	var body: MeshInstance3D = node.get_node("Body")
	(body.material_override as StandardMaterial3D).albedo_color = color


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
func _layout(zone: Node3D, width: float) -> void:
	var count := zone.get_child_count()
	var layout := [width, zone.get_children()]
	if zone.get_meta("layout", []) == layout:
		return
	zone.set_meta("layout", layout)
	var step := minf(CARD_STEP, width / maxf(count - 1, 1))
	for i in count:
		var card: Node3D = zone.get_child(i)
		var target := Vector3((i - (count - 1) / 2.0) * step, 0.012 + i * 0.014, 0.0)
		var tween := card.create_tween()
		tween.tween_property(card, "position", target, 0.25).set_ease(Tween.EASE_OUT).set_trans(Tween.TRANS_CUBIC)
		tween.parallel().tween_property(card, "scale", Vector3.ONE, 0.25)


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
