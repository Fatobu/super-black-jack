extends Node3D
## Экран монитора: внутри SubViewport работает main.tscn.
## Передаёт в него ввод и замораживает игру, пока игрок не за столом.

const CONTENT_SIZE := Vector2i(1152, 864)  # 4:3, под этот размер свёрстан интерфейс
const MIN_HEIGHT := 648
const MAX_HEIGHT := 1440

@export var curvature := 0.035

var frozen := false
## Насколько корпус виден вокруг экрана: 0 — чистая темнота, 1 — освещён целиком.
var case_light := 1.0:
	set(value):
		case_light = value
		case_root.visible = value > 0.0
		frame_glow.light_energy = _full_glow * value
var _hovered := false
var _last_point := Vector2.ZERO

@onready var screen: MeshInstance3D = $Screen
@onready var glass: ShaderMaterial = screen.material_override
@onready var view: SubViewport = $ScreenView
@onready var game_view: Node3D = $ScreenView/Main
@onready var case_root: Node3D = $tv_mesh_root
@onready var frame_glow: OmniLight3D = $FrameGlow
@onready var _full_glow := frame_glow.light_energy


func _ready() -> void:
	glass.set_shader_parameter("picture", view.get_texture())
	glass.set_shader_parameter("curvature", curvature)


func _process(_delta: float) -> void:
	glass.set_shader_parameter("glow", 1.0 - game_view.darkness)


## Рендерит экран с той чёткостью, с какой он виден вплотную.
func set_pixel_height(height: float) -> void:
	var rows := clampi(roundi(height), MIN_HEIGHT, MAX_HEIGHT)
	view.size = Vector2i(roundi(rows * 4.0 / 3.0), rows)
	redraw()  # после смены размера картинка пустая


## Игрок отвернулся: мышь ушла с экрана, но игра на нём ещё идёт.
func release_mouse() -> void:
	_set_hovered(false)


func freeze() -> void:
	release_mouse()
	frozen = true
	game_view.process_mode = Node.PROCESS_MODE_DISABLED
	redraw()


func unfreeze() -> void:
	frozen = false
	game_view.process_mode = Node.PROCESS_MODE_INHERIT
	view.render_target_update_mode = SubViewport.UPDATE_ALWAYS


## Один свежий кадр на замороженном экране.
func redraw() -> void:
	if frozen:
		view.render_target_update_mode = SubViewport.UPDATE_ONCE


func send_input(event: InputEvent, camera: Camera3D) -> void:
	if frozen:
		return
	if event is not InputEventMouse:
		view.push_input(event, true)
		return
	var point := _to_content(event.position, camera)
	_set_hovered(Rect2(Vector2.ZERO, CONTENT_SIZE).has_point(point))
	# Отпущенную за краем кнопку экран должен увидеть, остальное там его не касается.
	var released: bool = event is InputEventMouseButton and not event.pressed
	if not _hovered and not released:
		return
	var inner: InputEventMouse = event.duplicate()
	inner.position = point
	inner.global_position = point
	if inner is InputEventMouseMotion:
		inner.relative = point - _last_point
	_last_point = point
	view.push_input(inner, true)


## Точка окна -> точка интерфейса, с той же выпуклостью, что в crt_screen.gdshader.
func _to_content(mouse: Vector2, camera: Camera3D) -> Vector2:
	var glass := Plane(screen.global_basis.z.normalized(), screen.global_position)
	var hit: Variant = glass.intersects_ray(camera.project_ray_origin(mouse), camera.project_ray_normal(mouse))
	if hit == null:
		return -Vector2.ONE
	var local: Vector3 = screen.global_transform.affine_inverse() * (hit as Vector3)
	var size: Vector2 = (screen.mesh as QuadMesh).size
	var c := Vector2(local.x / size.x, -local.y / size.y) * 2.0
	c = Vector2(c.x * (1.0 + curvature * c.y * c.y), c.y * (1.0 + curvature * c.x * c.x))
	return (c + Vector2.ONE) / 2.0 * Vector2(CONTENT_SIZE)


func _set_hovered(value: bool) -> void:
	if _hovered != value:
		_hovered = value
		view.notification(NOTIFICATION_VP_MOUSE_ENTER if value else NOTIFICATION_VP_MOUSE_EXIT)
