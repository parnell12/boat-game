extends Control

@onready var ship_name = $shipline/shipName
@onready var ship_class = $shipline/shipClass
@onready var glow_stylebox := preload("res://UI/glow_stylebox.tres")
var ship
var selected: bool = false:
	set(value):
		selected = value
		if value:
			add_theme_stylebox_override("normal", glow_stylebox)
		else:
			remove_theme_stylebox_override("normal")


signal clicked(Control)

func setup(new_ship):
	ship_name.text = new_ship.name
	ship_class.text = new_ship.shipClass
	self.ship = new_ship


func _on_pressed() -> void:
	clicked.emit(self)
