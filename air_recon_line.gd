extends Button

signal cancel_requested(order)
signal frequency_changed(order, new_frequency)
signal info_pressed(order)

var order: PatrolOrder = null

@onready var frequency_dropdown: OptionButton = $MarginContainer/VBoxContainer/HBoxContainer2/OptionButton
 

func setup(p_order: PatrolOrder) -> void:
	order = p_order
	frequency_dropdown.selected = order.frequency
	order.changed.connect(queue_free)

func _ready() -> void:
	pressed.connect(func(): info_pressed.emit(order))


func _on_cancel_pressed() -> void:
	cancel_requested.emit(order)
	queue_free()

func _on_frequency_selected(index: int) -> void:
	frequency_changed.emit(order, index)
