extends PanelContainer
## Плашка разговора внизу окна: имя и реплики, текст печатается по буквам.

signal finished

const LETTERS_PER_SECOND := 32.0

var _lines: Array[String] = []
var _typed := 0.0

@onready var caller_label: Label = $Box/Caller
@onready var line_label: Label = $Box/Line
@onready var next_label: Label = $Box/Next


func _process(delta: float) -> void:
	if not visible or not _typing():
		return
	_typed += delta * LETTERS_PER_SECOND
	line_label.visible_characters = mini(int(_typed), line_label.text.length())
	next_label.modulate.a = 0.0 if _typing() else 1.0


## Каждое предложение — отдельная реплика.
func play(caller: String, text: String) -> void:
	_lines.clear()
	for found in RegEx.create_from_string("(\\.{3})?[^.!?]+[.!?]*").search_all(text):
		_lines.append(found.get_string().strip_edges())
	caller_label.text = caller.to_upper()
	show()
	_next_line()


## Первое нажатие допечатывает реплику, второе ведёт к следующей.
func advance() -> void:
	if _typing():
		_typed = line_label.text.length()
		line_label.visible_characters = -1
		next_label.modulate.a = 1.0
	else:
		_next_line()


func _typing() -> bool:
	return line_label.visible_characters >= 0 and line_label.visible_characters < line_label.text.length()


func _next_line() -> void:
	if _lines.is_empty():
		hide()
		finished.emit()
		return
	line_label.text = _lines.pop_front()
	line_label.visible_characters = 0
	next_label.modulate.a = 0.0
	_typed = 0.0
