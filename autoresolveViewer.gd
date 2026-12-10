extends Control

@export var rich_text_label_path: NodePath = ^"ScrollContainer/RichTextLabel"
@export var scroll_container_path: NodePath = ^"ScrollContainer"
@export var skip_button_path: NodePath = ^"HBoxContainer/SkipButton"
@export var pause_button_path: NodePath = ^"HBoxContainer/PauseButton"

# Seconds between revealing each line. Lower = faster log.
@export var line_delay: float = 0.35
# If true, waits an extra beat on "sunk"/"destroyed" lines for emphasis.
@export var pause_on_sinking: bool = true
@export var sinking_extra_delay: float = 0.6

signal log_finished
signal line_revealed(line_index: int, text: String)

@export var _label: RichTextLabel
@export var _scroll: ScrollContainer
var _lines: Array = []
var _current_index: int = 0
var _timer: Timer
var _paused: bool = false
var _skipped: bool = false

func _ready() -> void:
	Autoresolver.battle_resolved.connect(_on_battle_resolved)

	if _label == null:
		push_error("battle_log_viewer: RichTextLabel not found at %s" % rich_text_label_path)
		return

	_label.bbcode_enabled = true
	_label.scroll_active = false # let the parent ScrollContainer own scrolling
	_label.clear()

	var skip_button = get_node_or_null(skip_button_path)
	if skip_button:
		skip_button.pressed.connect(_on_skip_pressed)

	var pause_button = get_node_or_null(pause_button_path)
	if pause_button:
		pause_button.pressed.connect(_on_pause_pressed)

	_timer = Timer.new()
	_timer.process_mode = Node.PROCESS_MODE_ALWAYS
	_timer.one_shot = true
	_timer.timeout.connect(_reveal_next_line)
	add_child(_timer)


func _on_battle_resolved(battleSummary):
	print("battle over recieved")
	play_log(battleSummary.log)
	
# Call this with the array of strings from summary["log"].
func play_log(lines: Array) -> void:
	get_tree().paused = true
	visible = true
	_lines = lines
	_current_index = 0
	_skipped = false
	_paused = false
	_label.clear()
	if _lines.is_empty():
		print("finished")
		emit_signal("log_finished")
		get_tree().paused = false
		return
	_reveal_next_line()

func _reveal_next_line() -> void:
	print("line")
	if _skipped:
		_dump_remaining()
		return
	if _current_index >= _lines.size():
		print("finished")
		emit_signal("log_finished")
		get_tree().paused = false
		return

	var raw_line: String = _lines[_current_index]
	var formatted := _format_line(raw_line)
	_label.append_text(formatted + "\n")
	emit_signal("line_revealed", _current_index, raw_line)
	_current_index += 1
	_scroll_to_bottom()

	if _paused:
		return

	var delay = line_delay
	if pause_on_sinking and _is_emphasis_line(raw_line):
		delay += sinking_extra_delay

	if _current_index < _lines.size():
		_timer.start(delay)
		print("timer")
	else:
		print("finished")
		emit_signal("log_finished")
		get_tree().paused = false

func _dump_remaining() -> void:
	while _current_index < _lines.size():
		var raw_line: String = _lines[_current_index]
		_label.append_text(_format_line(raw_line) + "\n")
		emit_signal("line_revealed", _current_index, raw_line)
		_current_index += 1
	_scroll_to_bottom()
	emit_signal("log_finished")
	get_tree().paused = false

func _scroll_to_bottom() -> void:
	if _scroll == null:
		return
	# Wait a frame so the label's content_size updates before we scroll.
	await get_tree().process_frame
	_scroll.scroll_vertical = int(_scroll.get_v_scroll_bar().max_value)

func _is_emphasis_line(line: String) -> bool:
	return "is sunk" in line or "is destroyed" in line or "retreats" in line

# Basic BBCode color-coding by event type. Tune colors to your UI theme.
func _format_line(line: String) -> String:
	if "is sunk" in line or "is destroyed" in line:
		return "[color=#ff5555][b]%s[/b][/color]" % line
	elif "retreats" in line:
		return "[color=#ffaa00][b]%s[/b][/color]" % line
	elif "misses" in line or "finds no valid target" in line:
		return "[color=#888888]%s[/color]" % line
	elif "hits" in line or "damages" in line or "torpedo hits" in line or "intercepts" in line:
		return "[color=#dddddd]%s[/color]" % line
	elif "launches torpedo" in line:
		return "[color=#66aaff]%s[/color]" % line
	else:
		return line

func _on_skip_pressed() -> void:
	_skipped = true
	_timer.stop()
	_dump_remaining()

func _on_pause_pressed() -> void:
	_paused = not _paused
	if not _paused and _current_index < _lines.size():
		_reveal_next_line()
