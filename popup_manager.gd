# popup_manager.gd (autoload)
extends CanvasLayer

signal message_acknowledged(message: EventMessage)

var _queue: Array[EventMessage] = []
var _current: EventMessage = null
var _paused_by_us := false

@onready var _panel: PanelContainer = $CenterContainer/PanelContainer
@onready var _title: Label = $CenterContainer/PanelContainer/MarginContainer/VBoxContainer/HeaderRow/TitleLabel
@onready var _body: RichTextLabel = $CenterContainer/PanelContainer/MarginContainer/VBoxContainer/BodyRichText
@onready var _button: Button = $CenterContainer/PanelContainer/MarginContainer/VBoxContainer/ActionRow/AckButton

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS   # keeps working while the tree is paused
	layer = 100

func show_message(msg: EventMessage) -> void:
	show()
	if msg == null:
		return
	_queue.append(msg)
	if _current == null:
		_show_next()

func _show_next() -> void:
	if _queue.is_empty():
		_current = null
		hide()
		_release_pause()
		return
	_current = _queue.pop_front()
	_title.text = _current.title
	_body.text = _current.body
	_button.text = _current.button_text
	_panel.show()
	_button.grab_focus()
	if _current.pause_game:
		_acquire_pause()
	else: 
		_release_pause()

func _on_ack() -> void:
	var done := _current
	message_acknowledged.emit(done)
	_show_next()

func _acquire_pause() -> void:
	if not get_tree().paused:
		get_tree().paused = true
		_paused_by_us = true

func _release_pause() -> void:
	# Only unpause if WE paused. If the player had paused manually
	# before the popup appeared, leave it that way.
	if _paused_by_us:
		get_tree().paused = false
		_paused_by_us = false
