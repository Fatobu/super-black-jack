extends Node3D
## Первый срез стола: HUD с заглушками и пробная выкладка карт-прямоугольников.
## Настоящих правил, выплат и талисманов здесь пока нет.

const SUITS: Array[String] = ["♠", "♥", "♦", "♣"]
const RANKS: Array[String] = ["A", "2", "3", "4", "5", "6", "7", "8", "9", "10", "J", "Q", "K"]
const CARD_SIZE := Vector3(0.5, 0.012, 0.7)
const CARD_STEP := 0.56
const FLAT := Vector3(-PI / 2.0, 0.0, 0.0)

# Стартовые значения из демки V 1.0.3.
var night := 1
var chips := 500
var quota := 650
var hands_left := 5
var min_bet := 10
var bet := 100

var deck: Array[Vector2i] = []  # x — ранг 0..12, y — масть 0..3
var player_cards: Array[Vector2i] = []
var dealer_cards: Array[Vector2i] = []
var hole_label: Label3D
var hole_mesh: MeshInstance3D

@onready var player_zone: Node3D = $Table/PlayerZone/Cards
@onready var dealer_zone: Node3D = $Table/DealerZone/Cards
@onready var deck_spot: Node3D = $Table/Deck
@onready var player_info: Label3D = $Table/PlayerZone/Info
@onready var dealer_info: Label3D = $Table/DealerZone/Info
@onready var deal_button: Button = %DealButton
@onready var hit_button: Button = %HitButton
@onready var stand_button: Button = %StandButton
@onready var double_button: Button = %DoubleButton


func _ready() -> void:
	deal_button.pressed.connect(_on_deal)
	hit_button.pressed.connect(_on_hit)
	stand_button.pressed.connect(_on_stand)
	double_button.pressed.connect(_on_double)
	_update_hud()
	_set_playing(false)


func _update_hud() -> void:
	%NightLabel.text = "НОЧЬ %d из 8" % night
	%ChipsLabel.text = "ФИШКИ: %d / %d" % [chips, quota]
	%QuotaBar.max_value = quota
	%QuotaBar.value = chips
	%HandsLabel.text = "РАЗДАЧ: %d" % hands_left
	%MinBetLabel.text = "МИН. СТАВКА: %d" % min_bet


func _set_playing(playing: bool) -> void:
	deal_button.disabled = playing
	hit_button.disabled = not playing
	stand_button.disabled = not playing
	double_button.disabled = not playing


func _on_deal() -> void:
	print("Раздать")
	for zone: Node3D in [player_zone, dealer_zone]:
		for card in zone.get_children():
			zone.remove_child(card)
			card.queue_free()
	player_cards.clear()
	dealer_cards.clear()
	deck.clear()
	for rank in RANKS.size():
		for suit in SUITS.size():
			deck.append(Vector2i(rank, suit))
	deck.shuffle()

	for i in 2:
		_draw_card(player_cards, player_zone, true)
		_draw_card(dealer_cards, dealer_zone, i == 0)
	player_info.text = "СУММА: %d · СТАВКА: %d" % [_total(player_cards), bet]
	dealer_info.text = "ДИЛЕР: %d" % _total(dealer_cards.slice(0, 1))
	_set_playing(true)


func _on_hit() -> void:
	print("Взять")
	_player_draw(bet)
	double_button.disabled = true
	if _total(player_cards) > 21:
		player_info.text = "СУММА: %d · ПЕРЕБОР" % _total(player_cards)
		_end_round()


func _on_stand() -> void:
	print("Хватит")
	_end_round()


func _on_double() -> void:
	print("Удвоить")
	_player_draw(bet * 2)
	_end_round()


func _player_draw(shown_bet: int) -> void:
	_draw_card(player_cards, player_zone, true)
	player_info.text = "СУММА: %d · СТАВКА: %d" % [_total(player_cards), shown_bet]


## Заглушка конца раздачи: только открывает карту дилера, без добора и выплат.
func _end_round() -> void:
	hole_label.visible = true
	hole_mesh.material_override = _material(Color("f7f1e1"))
	dealer_info.text = "ДИЛЕР: %d" % _total(dealer_cards)
	_set_playing(false)


func _draw_card(hand: Array[Vector2i], zone: Node3D, face_up: bool) -> void:
	var data: Vector2i = deck.pop_back()
	hand.append(data)

	var card := Node3D.new()
	var mesh := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = CARD_SIZE
	mesh.mesh = box
	mesh.material_override = _material(Color("f7f1e1") if face_up else Color("6d2f4f"))
	card.add_child(mesh)

	# Тёмная кромка, чтобы карты внахлёст не сливались.
	var edge := MeshInstance3D.new()
	var edge_box := BoxMesh.new()
	edge_box.size = CARD_SIZE + Vector3(0.02, -0.004, 0.02)
	edge.mesh = edge_box
	edge.material_override = _material(Color("1c1822"))
	card.add_child(edge)

	var face := Label3D.new()
	face.text = RANKS[data.x] + "\n" + SUITS[data.y]
	face.font_size = 96
	face.pixel_size = 0.0025
	face.line_spacing = -30.0
	face.outline_size = 0
	face.modulate = Color("b5251c") if data.y in [1, 2] else Color("1c1822")
	face.rotation = FLAT
	face.position.y = CARD_SIZE.y
	face.visible = face_up
	card.add_child(face)

	if not face_up:
		hole_label = face
		hole_mesh = mesh

	zone.add_child(card)
	card.global_position = deck_spot.global_position + Vector3.UP * 0.3
	_layout(zone)


## Держит карты по центру зоны; длинная рука ложится внахлёст.
func _layout(zone: Node3D) -> void:
	var count := zone.get_child_count()
	var step := minf(CARD_STEP, 1.12 / maxf(count - 1, 1))
	for i in count:
		var target := Vector3((i - (count - 1) / 2.0) * step, 0.012 + i * 0.014, 0.0)
		var tween := zone.get_child(i).create_tween()
		tween.tween_property(zone.get_child(i), "position", target, 0.25).set_ease(Tween.EASE_OUT).set_trans(Tween.TRANS_CUBIC)


func _total(cards: Array[Vector2i]) -> int:
	var sum := 0
	var aces := 0
	for card in cards:
		sum += 11 if card.x == 0 else mini(card.x + 1, 10)
		aces += int(card.x == 0)
	while sum > 21 and aces > 0:
		sum -= 10
		aces -= 1
	return sum


func _material(color: Color) -> StandardMaterial3D:
	var material := StandardMaterial3D.new()
	material.albedo_color = color
	material.roughness = 0.8
	return material
