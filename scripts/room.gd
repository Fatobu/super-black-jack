extends Node3D
## Комната: где сейчас камера и куда из этого места можно повернуться.
## Описание состояний — ROOM_AND_CAMERA.md.

enum RoomState { IN_TV, PULLED_BACK, SHOP, EXIT_DOOR }
enum CallStep { NONE, RINGING, TALKING }  # NONE — трубка лежит и молчит

const VIEW_FOV := 45.0  # кадры маркеров рассчитаны на 4:3, шире видно только больше темноты
const BASE_ASPECT := 4.0 / 3.0
const LEAN_TIME := 0.9
const TURN_TIME := 1.1
const EDGE := 0.1  # доля ширины окна, клик по которой поворачивает кресло
const NOTICE_TIME := 1.6
const DIALOG_LEFT := 0.05  # доля ширины окна
const DIALOG_BOTTOM := 0.05  # доля высоты окна
const DIALOG_GAP := 20.0

var room_state := RoomState.IN_TV
var call_step := CallStep.NONE
var moving := false
var _notice_id := 0

@onready var camera: Camera3D = $Camera
@onready var tv: Node3D = $Tv
@onready var shop: Node3D = $Shop
@onready var phone: Node3D = $Phone
@onready var dialog: PanelContainer = %CallDialog
@onready var game: GameState = tv.game_view.game
@onready var markers := {
	RoomState.IN_TV: $Markers/cam_in_tv,
	RoomState.PULLED_BACK: $Markers/cam_pulled_back,
	RoomState.SHOP: $Markers/cam_shop,
	RoomState.EXIT_DOOR: $Markers/cam_exit_door,  # финал забега, перехода пока нет
}


func _ready() -> void:
	shop.game = game
	shop.hint_changed.connect(_show_item_info)
	$Tv/screen_zone.input_event.connect(_on_screen_input)
	phone.answered.connect(_answer_call)
	game.night_call_started.connect(_on_night_call)
	game.changed.connect(_on_game_changed)
	get_viewport().size_changed.connect(_fit_window)
	camera.global_transform = markers[RoomState.IN_TV].global_transform
	tv.case_light = 0.0
	phone.hide()
	_fit_window()
	_refresh_hints()


## В окне уже 4:3 угол обзора растёт, чтобы кадр не обрезало по бокам.
func _fit_window() -> void:
	var window := get_viewport().get_visible_rect().size
	var squeeze := maxf(1.0, BASE_ASPECT / window.aspect())
	camera.fov = rad_to_deg(2.0 * atan(tan(deg_to_rad(VIEW_FOV / 2.0)) * squeeze))
	tv.set_pixel_height(get_window().size.y / squeeze)
	if dialog.visible:
		_place_dialog()


func _input(event: InputEvent) -> void:
	if moving:
		if event is InputEventKey or event is InputEventMouseButton:
			get_viewport().set_input_as_handled()
		return
	if call_step == CallStep.TALKING:
		_on_talk_input(event)
		return
	if event is InputEventKey and event.pressed and not event.echo and _on_key(event.physical_keycode):
		get_viewport().set_input_as_handled()
	elif room_state == RoomState.IN_TV:
		tv.send_input(event, camera)
		get_viewport().set_input_as_handled()
	elif event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
		var side := _edge_at(event.position)
		if side != 0:
			get_viewport().set_input_as_handled()
			_turn(side)


func _on_key(key: Key) -> bool:
	if room_state == RoomState.IN_TV:
		if key in [KEY_ESCAPE, KEY_S]:
			_lean_back()
			return true
		return false
	if key in [KEY_A, KEY_LEFT]:
		_turn(1)
		return true
	if key in [KEY_D, KEY_RIGHT]:
		_turn(-1)
		return true
	return false


## 1 — левый край окна, −1 — правый, 0 — не край. Знак совпадает с поворотом камеры.
func _edge_at(point: Vector2) -> int:
	var part := point.x / get_viewport().get_visible_rect().size.x
	return 1 if part < EDGE else -1 if part > 1.0 - EDGE else 0


func _on_screen_input(_camera: Node, event: InputEvent, _position: Vector3, _normal: Vector3, _shape: int) -> void:
	if room_state != RoomState.PULLED_BACK or moving:
		return
	if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
		if call_step == CallStep.RINGING:
			_notice("Сначала ответь на звонок")
		else:
			_lean_in()


# --- Звонок между ночами ---

## Ночь закрыта: кресло само отъезжает от гаснущего экрана, и звонит телефон.
func _on_night_call(_call: Dictionary) -> void:
	if not game.night_closed:
		return  # перед первой ночью не звонят
	call_step = CallStep.RINGING
	tv.game_view.plaques.call_outside = true
	tv.release_mouse()
	await _move_to(RoomState.PULLED_BACK, tv.game_view.POWER_OFF_TIME)  # в такт с гаснущим экраном
	phone.ring()


func _answer_call() -> void:
	if room_state != RoomState.PULLED_BACK or moving or call_step != CallStep.RINGING:
		return
	call_step = CallStep.TALKING
	_refresh_hints()
	phone.lift()
	tv.game_view.plaques.open_call()
	var call := game.current_call()
	dialog.play(call["caller"], call["line"])
	_place_dialog()
	await dialog.finished
	phone.hang_up()
	call_step = CallStep.NONE
	_refresh_hints()


## Во время разговора любое нажатие только листает реплики.
func _on_talk_input(event: InputEvent) -> void:
	if event is not InputEventKey and event is not InputEventMouseButton:
		return
	get_viewport().set_input_as_handled()
	var click: bool = event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT
	if event.is_pressed() and not event.is_echo() and (click or event is InputEventKey):
		dialog.advance()


## Плашка занимает низ окна слева от телефона, чтобы его не закрывать. Растёт вверх от нижнего края.
func _place_dialog() -> void:
	var window := get_viewport().get_visible_rect().size
	var left := window.x * DIALOG_LEFT
	var right := camera.unproject_position($Phone/dialog_edge.global_position).x - DIALOG_GAP
	dialog.offset_left = left
	dialog.offset_right = right
	dialog.offset_bottom = -window.y * DIALOG_BOTTOM
	dialog.offset_top = dialog.offset_bottom


# --- Переходы ---

func _lean_back() -> void:
	if not tv.game_view.can_leave_screen():
		_notice("Сначала доиграй раздачу")
		return
	game.close_shop()  # плашка продажи не остаётся висеть на застывшем экране
	if game.phase == GameState.Phase.CALL:
		tv.release_mouse()  # экран с бонусами остаётся живым
	else:
		tv.freeze()
	await _move_to(RoomState.PULLED_BACK, LEAN_TIME)


func _lean_in() -> void:
	await _move_to(RoomState.IN_TV, LEAN_TIME)
	tv.unfreeze()


## Поворот кресла в любую сторону: спереди монитор, сзади лавка.
func _turn(side: int) -> void:
	if room_state == RoomState.PULLED_BACK:
		tv.game_view.plaques.shop_outside = true
		game.open_shop()  # на звонке и после забега не откроется, товары просто видны
		await _move_to(RoomState.SHOP, TURN_TIME, side)
		shop.active = true
	elif room_state == RoomState.SHOP:
		shop.active = false
		game.close_shop()
		tv.game_view.plaques.shop_outside = false
		await _move_to(RoomState.PULLED_BACK, TURN_TIME, side)


## side задаёт, через какое плечо поворачиваться; 0 — кратчайшим путём.
func _move_to(state: RoomState, time: float, side := 0) -> void:
	room_state = state
	moving = true
	_refresh_hints()
	var marker: Marker3D = markers[state]
	var from := camera.global_position
	var angles := camera.global_rotation
	var turn := Vector3(
		angle_difference(angles.x, marker.global_rotation.x),
		angle_difference(angles.y, marker.global_rotation.y), 0.0)
	if side != 0 and signf(turn.y) != side:
		turn.y += side * TAU
	# За столом виден только экран, корпус проступает из темноты по мере отъезда.
	var light: float = tv.case_light
	var target_light := 0.0 if state == RoomState.IN_TV else 1.0
	var tween := create_tween().set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
	tween.tween_method(func(t: float) -> void:
		camera.global_position = from.lerp(marker.global_position, t)
		tv.case_light = lerpf(light, target_light, t)
		phone.visible = tv.case_light > 0.0
		camera.global_rotation = angles + turn * t, 0.0, 1.0, time)
	await tween.finished
	camera.global_transform = marker.global_transform
	moving = false
	_refresh_hints()


# --- Подсказки поверх комнаты ---

func _on_game_changed() -> void:
	if room_state == RoomState.SHOP and game.shop_is_open:
		tv.redraw()  # лоток на застывшем экране совпадает с покупками
	_refresh_hints()


func _refresh_hints() -> void:
	_notice_id += 1
	var turning := not moving and call_step != CallStep.TALKING and room_state in [RoomState.PULLED_BACK, RoomState.SHOP]
	%EdgeLeft.visible = turning
	%EdgeRight.visible = turning
	%HintLabel.visible = turning
	if room_state == RoomState.PULLED_BACK:
		if call_step == CallStep.RINGING:
			%HintLabel.text = "Клик по телефону — ответить   ·   A / D — к лавке"
		elif game.phase == GameState.Phase.CALL:
			%HintLabel.text = "Клик по экрану — выбрать бонус   ·   A / D — к лавке"
		else:
			%HintLabel.text = "Клик по экрану — к столу   ·   A / D — к лавке"
	elif room_state == RoomState.SHOP:
		%HintLabel.text = "Золотых: %d   ·   Фишек: %s   ·   A / D — отвернуться" % [game.gold, GameData.fmt(game.chips)]


func _notice(text: String) -> void:
	_refresh_hints()
	var id := _notice_id
	%HintLabel.text = text
	%HintLabel.show()
	await get_tree().create_timer(NOTICE_TIME).timeout
	if id == _notice_id:
		_refresh_hints()


## Описание товара встаёт рядом с крюком, со стороны центра окна.
func _show_item_info(data: Dictionary, spot: Vector3) -> void:
	var panel: PanelContainer = %ItemInfo
	panel.visible = not data.is_empty()
	if data.is_empty():
		return
	%ItemKind.text = data["kind"]
	%ItemName.text = data["name"]
	%ItemText.text = data["text"]
	%ItemStatus.text = data["status"]
	%ItemStatus.modulate = Color("ffd45e") if data["ok"] else Color("ff8b7a")
	panel.reset_size()
	var window := get_viewport().get_visible_rect().size
	var point := camera.unproject_position(spot)
	var gap := window.y * 0.12
	var x := point.x + gap if point.x < window.x / 2.0 else point.x - gap - panel.size.x
	var place := Vector2(x, point.y - panel.size.y / 2.0)
	panel.position = place.clamp(Vector2(16.0, 16.0), window - panel.size - Vector2(16.0, 48.0))
