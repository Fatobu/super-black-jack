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
# Три и четыре руки стоят колонками: карты ложатся внахлёст к игроку, ранг виден сверху.
const COLUMN_SCALE := 0.58
const COLUMN_DEPTH := 0.84
const COLUMN_CARD_STEP := 0.42
const COLUMN_HAND_STEPS := {3: 0.62, 4: 0.47}
const TRAY_TOP_STEP := 0.48  # верхний ряд лотка
const JOKER_COLOR := Color("6d2f8f")
const FLAT := Vector3(-PI / 2.0, 0.0, 0.0)
const FACE_COLOR := Color("f7f1e1")
const BACK_COLOR := Color("6d2f4f")
const PICK_COLOR := Color("ffd45e")
const CUT_NAME := "Ножницы"
const SWAP_NAME := "Подмена"
# Темп вскрытия дилера и подсчёта, в секундах.
const DEALER_DELAY := 0.4
const FOCUS_TIME := 0.7
const FOCUS_FOV := 46.0
const FLIP_TIME := 0.5
const SHORT_FLIP_TIME := 0.25  # раздача решена без дилера
const FLIP_LIFT := 0.3
const COUNT_STEPS := 16
const COUNT_DELAY := 0.06
const HURRY_SPEED := 5.0  # после клика показ идёт быстрее
const BEAM_DOT := 0.006  # ширина полосы, сжатой в точку, в долях экрана
const SHAKE := 0.03
const SHAKE_TIME := 0.25
const POWER_OFF_TIME := 1.6  # столько же отъезжает камера комнаты
const BET_SLOT_STEP := 1.1

var showing_result := false  # идёт показ расчёта, кнопки заблокированы
var shown_chips := 0
var dealer_shown := 2
var hole_open := false  # видна вторая карта дилера
var dealer_extra: Blackjack.Card  # карта, которую дилер возьмёт и сбросит
var dealer_closed: Blackjack.Card  # только что взята и ещё не перевёрнута
var hurry := false  # игрок кликнул, чтобы не ждать
var show_tween: Tween  # шаг показа, который сейчас идёт
var darkness := 0.0  # насколько погасло стекло монитора: 0 — работает, 1 — чёрное
var up_open := true  # видна первая, закрывает её бонус «Вслепую»
var pinned_slot := -1
var shown_bet_slots := 0
var shown_tray_slots := 0
var drop_note := ""  # что сбросил «Трос» в этой раздаче
var card_action := Callable()  # что сделать с картой, по которой кликнут
var card_action_name := ""

@onready var game: GameState = %Game
@onready var plaques: Control = %Plaques
@onready var camera: Camera3D = $Camera3D
@onready var camera_home := camera.transform
@onready var camera_fov := camera.fov
@onready var blackout: Control = %Blackout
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
	%CutButton.pressed.connect(_toggle_card_action.bind(CUT_NAME, game.cut_card))
	%SwapButton.pressed.connect(_toggle_card_action.bind(SWAP_NAME, game.swap_card))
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
	game.night_call_started.connect(_on_night_call_started)
	game.night_call_ended.connect(_on_night_call_ended)
	game.changed.connect(_on_changed)
	plaques.game = game
	plaques.new_run_pressed.connect(start_run)
	start_run()


## Забег начинается сразу за столом: звонок перед первой ночью пропускаем.
func start_run() -> void:
	game.new_run()
	game.end_night_call()


## Комната отпускает игрока от экрана только между раздачами, когда итог уже показан.
func can_leave_screen() -> bool:
	return not showing_result and game.phase != GameState.Phase.PLAY


func _input(event: InputEvent) -> void:
	if not showing_result or not event.is_pressed() or event.is_echo():
		return
	if event is InputEventKey or (event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT):
		hurry = true
		if show_tween:
			show_tween.set_speed_scale(HURRY_SPEED)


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
	# Бонусы звонков, которые действуют сейчас.
	var active: Array[String] = []
	for suit in game.cults:
		active.append("Культ %s" % Blackjack.SUITS[suit])
	for id in game.rules:
		active.append(GameData.CALL_BONUSES[id]["name"])
	if game.debt > 0:
		active.append("Долг %s в квоте" % GameData.fmt(game.debt))
	%BonusLabel.text = " · ".join(active)
	%BossPanel.visible = game.boss != ""
	if game.boss != "":
		var data: Dictionary = GameData.BOSSES[game.boss]
		%BossName.text = "БОСС: %s" % data["name"]
		%BossText.text = data["text"]
		if game.jammed != "":
			%BossText.text += " Сегодня это «%s»." % GameData.item(game.jammed)["name"]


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
	%SwapButton.text = SWAP_NAME + _fee_text()
	%SleeveButton.visible = free and game.can_sleeve()
	%SleeveButton.text = "В рукав" + _fee_text()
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


func _fee_text() -> String:
	return " (−%s)" % GameData.fmt(game.trick_fee()) if game.trick_fee() > 0 else ""


## Выше лимита «Хватит» значит другое: забрать стрит или оставить перебор.
func _refresh_stand_button(free: bool) -> void:
	var text := "Хватит"
	if free and game.can_stand() and game.total_of(game.current_hand()) > game.limit():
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
		var bust := game.is_bust(hand)
		if game.hands.size() > 2:
			# В узкой колонке помещается только сумма, перебор виден по цвету.
			info.text = "%d%s" % [total, " · ×2" if hand.doubled else ""]
		elif is_split:
			# Две подписи стоят рядом, поэтому короткие; общая ставка видна внизу.
			info.text = ("ПЕРЕБОР: %d" if bust else "СУММА: %d") % total
			if hand.doubled:
				info.text += " · ×2"
		else:
			var status := "ПЕРЕБОР" if bust else "СТАВКА: %s" % GameData.fmt(hand.bet)
			info.text = "СУММА: %d · %s" % [total, status]
		# Золотая подпись — рука, которой сейчас ходят.
		var playing := is_split and game.phase == GameState.Phase.PLAY and i == game.active_hand
		info.modulate = Color("ffd45e") if playing else Color("efe6d2")
		if bust and game.hands.size() > 2:
			info.modulate = Color("ff8b7a")
	if up_open:
		var seen := _dealer_cards() if hole_open else game.dealer_cards.slice(0, 1)
		seen.erase(dealer_closed)
		dealer_info.text = "ДИЛЕР: %d" % Blackjack.total(seen)
	else:
		dealer_info.text = "ДИЛЕР: ? + %d" % game.dealer_cards[1].value() if hole_open else "ДИЛЕР: ?"


## Карты дилера, до которых уже дошёл показ.
func _dealer_cards() -> Array[Blackjack.Card]:
	var cards := game.dealer_cards.slice(0, dealer_shown)
	if dealer_extra:
		cards.append(dealer_extra)
	return cards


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
		if game.total_of(hand) > game.limit():
			lines.append("Больше %d, но стрит побеждает сразу. Следующая по порядку: +%s, не по порядку — перебор" % [game.limit(), next])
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
	var card: Blackjack.Card = node.get_meta("card")
	if (card_action_name == CUT_NAME and not game.is_cuttable(card)) or (card_action_name == SWAP_NAME and not game.is_swappable(card)):
		return -1
	return game.current_hand().cards.find(card)


func _on_card_hover(node: Node3D, inside: bool) -> void:
	if node.get_node("Face").visible:
		_paint_body(node, PICK_COLOR if inside and _pickable_index(node) >= 0 else FACE_COLOR)


# --- Раздача ---

func _on_round_started() -> void:
	dealer_shown = 2
	hole_open = game.hole_visible
	up_open = not game.has_rule("blind")
	drop_note = ""
	_say("", "")


func _on_card_dropped(card: Blackjack.Card) -> void:
	var node := _make_card(card)
	_turn(node, true)
	var hand: Node3D = player_hands[game.active_hand]
	$Table/PlayerZone.add_child(node)
	node.scale = hand.get_node("Cards").scale
	node.position = Vector3(hand.position.x, 0.2, 0.0)
	var tween := node.create_tween()
	tween.tween_interval(0.5)
	tween.tween_property(node, "position", Vector3(node.position.x, 0.3, 1.6), 0.4)
	tween.tween_callback(node.queue_free)
	drop_note = (drop_note + ", %s" if drop_note != "" else "Трос сбросил %s") % card.title()


## Деньги уже посчитаны; здесь только вскрытие дилера и показ итога.
func _on_round_finished(result: GameState.RoundResult) -> void:
	showing_result = true
	hurry = false
	shown_chips = result.chips_before
	await _pause(DEALER_DELAY)
	var tense := _is_tense(result)
	if tense:
		await _move_camera($DealerView.transform, FOCUS_FOV)
	var flip_time := FLIP_TIME if tense else SHORT_FLIP_TIME
	if not up_open:
		await _flip(dealer_zone.get_child(0), flip_time)
		up_open = true
		_refresh()
	if not hole_open:
		await _flip(dealer_zone.get_child(1), flip_time)
		hole_open = true
		_refresh()
	if tense:
		await _pause(DEALER_DELAY)
	if result.dealer_dropped:
		await _show_dealer_cards(result.dealer_dropped_at)
		await _show_dealer_drop(result.dealer_dropped)
	await _show_dealer_cards(game.dealer_cards.size())
	if tense:
		await _move_camera(camera_home, camera_fov)
	await _show_result(result)
	showing_result = false
	_refresh()


## Ждёт ли игрок карт дилера. После перебора и блэкджека вскрытие короткое.
func _is_tense(result: GameState.RoundResult) -> bool:
	if game.dealer_cards.size() > 2 or result.dealer_dropped:
		return true
	return not game.dealer_had_blackjack and result.hands.any(
		func(out: GameState.HandResult) -> bool: return out.total <= game.limit() and not out.blackjack)


func _show_dealer_cards(count: int) -> void:
	while dealer_shown < count:
		dealer_closed = game.dealer_cards[dealer_shown]
		dealer_shown += 1
		await _open_drawn_card()


## «Крупье с тросом»: карта ложится, дилер перебирает и убирает её.
func _show_dealer_drop(card: Blackjack.Card) -> void:
	dealer_extra = card
	dealer_closed = card
	await _open_drawn_card()
	await _pause(DEALER_DELAY)
	_say("Дилер сбросил %s" % card.title(), "", Color("ff8b7a"))
	dealer_extra = null
	_refresh()
	await _pause(DEALER_DELAY)


## Новая карта дилера ложится рубашкой вверх и только потом переворачивается.
func _open_drawn_card() -> void:
	_refresh()
	await _pause(DEALER_DELAY)
	await _flip(dealer_zone.get_child(-1), FLIP_TIME)
	dealer_closed = null
	_refresh()
	await _pause(DEALER_DELAY)


# --- Темп показа ---

## Все шаги показа идут через эту функцию, поэтому клик ускоряет любой из них.
func _play(tween: Tween) -> void:
	show_tween = tween
	if hurry:
		tween.set_speed_scale(HURRY_SPEED)
	await tween.finished


func _pause(time: float) -> void:
	var tween := create_tween()
	tween.tween_interval(time)
	await _play(tween)


func _move_camera(target: Transform3D, fov: float) -> void:
	var tween := create_tween().set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT).set_parallel()
	tween.tween_property(camera, "transform", target, FOCUS_TIME)
	tween.tween_property(camera, "fov", fov, FOCUS_TIME)
	await _play(tween)


## Медленный переворот лицом вверх; в конце карта хлопает по столу.
func _flip(node: Node3D, time: float) -> void:
	var ground := node.position.y
	var tween := create_tween().set_trans(Tween.TRANS_SINE)
	tween.tween_property(node, "rotation:z", PI / 2.0, time / 2.0).set_ease(Tween.EASE_IN)
	tween.parallel().tween_property(node, "position:y", ground + FLIP_LIFT, time / 2.0).set_ease(Tween.EASE_OUT)
	tween.tween_callback(func() -> void:
		_turn(node, true)
		node.rotation.z = -PI / 2.0)
	tween.tween_property(node, "rotation:z", 0.0, time / 2.0).set_ease(Tween.EASE_OUT)
	tween.parallel().tween_property(node, "position:y", ground, time / 2.0).set_ease(Tween.EASE_IN)
	await _play(tween)
	_shake()


## Дрожит только стол: панели с цифрами остаются на месте.
func _shake() -> void:
	create_tween().tween_method(func(power: float) -> void:
		camera.h_offset = randf_range(-power, power)
		camera.v_offset = randf_range(-power, power), SHAKE, 0.0, SHAKE_TIME)


## Фишки и выигрыш набегают шагами, на каждом шаге счётчик вспыхивает.
func _count_up(result: GameState.RoundResult, net: int) -> void:
	var gain := game.chips - result.chips_before
	if gain == 0:
		return
	for step in range(1, COUNT_STEPS + 1):
		var part := float(step) / COUNT_STEPS
		shown_chips = result.chips_before + roundi(gain * part)
		_refresh_hud()
		if net > 0:
			message.text = _result_title(result, roundi(net * part))
		%ChipsLabel.modulate = Color("ffd45e") if step % 2 else Color.WHITE
		await _pause(COUNT_DELAY)
	%ChipsLabel.modulate = Color.WHITE


# --- Экран гаснет на звонок и включается с новой ночью ---

func _on_night_call_started(_call: Dictionary) -> void:
	_say("", "")
	if not game.night_closed:
		return
	_power_off()


func _on_night_call_ended() -> void:
	_say(game.call_note, "")
	if blackout.visible:
		_power_on()


## Картинка схлопывается в полосу, полоса — в точку, точка гаснет.
func _power_off() -> void:
	_open_shutters(1.0)
	_stretch_beam(1.0)
	%Beam.modulate.a = 0.0
	blackout.show()
	var tween := blackout.create_tween().set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_IN)
	tween.tween_method(_open_shutters, 1.0, 0.0, POWER_OFF_TIME * 0.5)
	tween.parallel().tween_property(%Beam, "modulate:a", 1.0, POWER_OFF_TIME * 0.5)
	tween.tween_method(_stretch_beam, 1.0, BEAM_DOT, POWER_OFF_TIME * 0.3).set_ease(Tween.EASE_IN_OUT)
	tween.tween_property(%Beam, "modulate:a", 0.0, POWER_OFF_TIME * 0.2)
	tween.parallel().tween_property(self, "darkness", 1.0, POWER_OFF_TIME * 0.2)


## Обратный путь: из точки в полосу, из полосы — картинка новой ночи.
func _power_on() -> void:
	darkness = 0.0
	%Beam.modulate.a = 1.0
	var tween := blackout.create_tween().set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	tween.tween_method(_stretch_beam, BEAM_DOT, 1.0, 0.25)
	tween.tween_method(_open_shutters, 0.0, 1.0, 0.45)
	tween.parallel().tween_property(%Beam, "modulate:a", 0.0, 0.3)
	tween.tween_callback(blackout.hide)


func _stretch_beam(part: float) -> void:
	%Beam.anchor_left = 0.5 - part / 2.0
	%Beam.anchor_right = 0.5 + part / 2.0


## Чёрные створки: 0 — закрывают весь экран, 1 — разошлись к краям.
func _open_shutters(part: float) -> void:
	%ShutterTop.anchor_bottom = 0.5 - part / 2.0
	%ShutterBottom.anchor_top = 0.5 + part / 2.0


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
			var steps := " (×%s)" % GameData.num(out.multiplier) if out.multiplier != 1.0 else ""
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
	await _count_up(result, net)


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
			var delta: float = bonus["delta"]
			parts.append("%s %s%s" % [bonus["label"], "+" if delta >= 0.0 else "−", GameData.num(absf(delta))])
		steps += " (%s)" % ", ".join(parts)
	if out.blackjack_rate > 1.0:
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

	_place_cards(dealer_zone, _dealer_cards(), spare)
	var count := game.hands.size()
	var is_split := count > 1
	var columns := count > 2
	var hand_step: float = COLUMN_HAND_STEPS.get(count, SPLIT_HAND_STEP)
	var hand_scale := COLUMN_SCALE if columns else SPLIT_SCALE if is_split else 1.0
	for i in player_hands.size():
		var hand: Node3D = player_hands[i]
		hand.visible = i < maxi(count, 1)
		hand.position.x = (i - (count - 1) / 2.0) * hand_step if is_split else 0.0
		hand.get_node("Cards").scale = Vector3.ONE * hand_scale
		var cards: Array[Blackjack.Card] = []
		if i < count:
			cards = game.hands[i].cards
		_place_cards(hand.get_node("Cards"), cards, spare)

	for node: Node3D in spare.values():
		node.get_parent().remove_child(node)
		node.queue_free()
	for zone in zones:
		for i in zone.get_child_count():
			var node: Node3D = zone.get_child(i)
			var hidden: bool = zone == dealer_zone and ((i == 0 and not up_open) or (i == 1 and not hole_open) \
					or node.get_meta("card") == dealer_closed)
			_turn(node, not hidden)
		if zone == dealer_zone:
			_layout(zone, HAND_WIDTH)
		else:
			_layout(zone, SPLIT_HAND_WIDTH if is_split else HAND_WIDTH, columns)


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
	face.text = "★" if card.is_joker() else Blackjack.RANKS[card.rank] + "\n" + Blackjack.SUITS[card.suit]
	face.font_size = 96
	face.pixel_size = 0.0025
	face.line_spacing = -30.0
	face.outline_size = 0
	face.modulate = Color("b5251c") if card.is_red() else Color("1c1822")
	face.rotation = FLAT
	# Индекс сдвинут влево, чтобы его было видно в руке внахлёст.
	face.position = Vector3(-0.1, CARD_SIZE.y, 0.0)
	node.add_child(face)
	if card.is_joker():
		face.modulate = JOKER_COLOR
		face.position = Vector3(0.0, CARD_SIZE.y, -0.16)  # выше центра, чтобы читалась в колонке

	# Метка «Ножниц»: сколько теперь стоит карта. У джокера — его название.
	var cut: Label3D = face.duplicate()
	cut.name = "Cut"
	cut.font_size = 44
	cut.modulate = JOKER_COLOR
	cut.position = Vector3(face.position.x, CARD_SIZE.y, 0.27)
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
	node.get_node("Cut").visible = face_up and (card.is_cut() or card.is_joker())
	node.get_node("Cut").text = card.title() if card.is_joker() else "½ = %d" % card.cut_value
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


## Держит карты по центру зоны; длинная рука ложится внахлёст, column — колонкой к игроку.
func _layout(zone: Node3D, width: float, column := false) -> void:
	var count := zone.get_child_count()
	var layout := [width, column, zone.get_children()]
	if zone.get_meta("layout", []) == layout:
		return
	zone.set_meta("layout", layout)
	var room := COLUMN_DEPTH if column else width
	var step := minf(COLUMN_CARD_STEP if column else CARD_STEP, room / maxf(count - 1, 1))
	for i in count:
		var card: Node3D = zone.get_child(i)
		var offset := (i - (count - 1) / 2.0) * step
		var target := Vector3(0.0 if column else offset, 0.012 + i * 0.014, offset if column else 0.0)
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
			var title: Label3D = slots[i].get_node("Card/Title")
			var off := game.jammed == game.talismans[i]
			title.text = _talisman_name(game.talismans[i]) + ("\nне работает" if off else "")
			title.modulate = Color("b5251c") if off else Color("1c1822")
	if shown_tray_slots != game.talisman_slots():
		_layout_tray(game.talisman_slots())


func _talisman_name(id: String) -> String:
	return GameData.item(id)["name"] + (" ×2" if game.mastered.has(id) else "")


## Шестой слот появляется со «Сделкой с дьяволом»: два верхних сдвигаются, и в ряду ровно стоят три.
func _layout_tray(count: int) -> void:
	var top: Array[Node] = [slots[0], slots[1]]
	if count > GameData.TALISMAN_SLOTS:
		top.append(slots[5])
	for i in top.size():
		var x := (i - (top.size() - 1) / 2.0) * TRAY_TOP_STEP
		if shown_tray_slots > 0 and top[i].visible:
			_slide(top[i], x)
		else:
			top[i].position.x = x
	slots[5].visible = count > GameData.TALISMAN_SLOTS
	shown_tray_slots = count


func _slide(slot: Node3D, x: float) -> void:
	slot.create_tween().tween_property(slot, "position:x", x, 0.35).set_ease(Tween.EASE_OUT).set_trans(Tween.TRANS_CUBIC)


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
			_slide(slot, x)
		else:
			slot.position.x = x
		slot.visible = i < count
	shown_bet_slots = count


## Что рассказать о слоте. Пустой ответ — подсказки нет.
func _hint(index: int) -> Dictionary:
	if index < slots.size():
		if index >= game.talismans.size():
			return {}
		var id := game.talismans[index]
		var text: String = GameData.item(id)["text"]
		if game.mastered.has(id):
			text += " «Мастер»: действует вдвое сильнее."
		if game.jammed == id:
			text += " Сегодня не работает: его выключил Фокусник."
		return {"name": _talisman_name(id), "text": text}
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
