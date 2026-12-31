extends Node3D
## Телефон рядом с монитором: звонит, снимается и кладётся. О правилах и репликах не знает.

signal answered

const RING_TIME := 1.1  # звонок
const RING_GAP := 0.9  # тишина между звонками
const BLINK := 14.0
const SHAKE := 0.012
const LIFT := Vector3(0.0, 0.3, 0.12)
const LIFT_TILT := 1.1
const LIFT_TIME := 0.35

var ringing := false
var _time := 0.0

@onready var handset: Node3D = $phone_mesh_root/Handset
@onready var lamp: MeshInstance3D = $phone_mesh_root/Lamp
@onready var ring_light: OmniLight3D = $RingLight
@onready var rest := handset.position
@onready var _full_light := ring_light.light_energy


func _ready() -> void:
	$phone_zone.input_event.connect(_on_zone_input)
	_glow(0.0)


func _process(delta: float) -> void:
	if not ringing:
		return
	_time = fmod(_time + delta, RING_TIME + RING_GAP)
	var loud := _time < RING_TIME
	_glow(0.55 + 0.45 * sin(_time * BLINK) if loud else 0.0)
	handset.position = rest
	if loud:
		handset.position += Vector3(randf_range(-SHAKE, SHAKE), randf_range(0.0, SHAKE), 0.0)


func ring() -> void:
	_time = 0.0
	ringing = true


## Трубка поднята, индикатор горит ровно, пока идёт разговор.
func lift() -> void:
	ringing = false
	_glow(0.6)
	_move_handset(rest + LIFT, LIFT_TILT)


func hang_up() -> void:
	_glow(0.0)
	_move_handset(rest, 0.0)


func _move_handset(place: Vector3, tilt: float) -> void:
	var tween := create_tween().set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT).set_parallel()
	tween.tween_property(handset, "position", place, LIFT_TIME)
	tween.tween_property(handset, "rotation:z", tilt, LIFT_TIME)


func _glow(power: float) -> void:
	ring_light.light_energy = _full_light * power
	(lamp.material_override as StandardMaterial3D).emission_energy_multiplier = 3.0 * power


func _on_zone_input(_camera: Node, event: InputEvent, _position: Vector3, _normal: Vector3, _shape: int) -> void:
	if ringing and event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
		answered.emit()
