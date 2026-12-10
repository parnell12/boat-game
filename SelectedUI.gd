extends Control

@onready var shipImage = $VBoxContainer/HBoxContainer2/MarginContainer/ShipImage
@onready var speedControl = $VBoxContainer/HBoxContainer/SpeedControl

var currentShip:RigidBody2D = null
# Called when the node enters the scene tree for the first time.
func _ready() -> void:
	pass # Replace with function


# Called every frame. 'delta' is the elapsed time since the previous frame.
func _process(delta: float) -> void:
	if currentShip != null:
		speedControl.value = currentShip.power 
	
func _on_new_ship_selection(ships: Array[Ship]):
	pass
"""	if currentShip != ship:
		currentShip = ship
		shipImage.texture = ship.ShipSimpleDrawing
		speedControl.max_value = ship.maxPower
		speedControl.value = ship.power
		#speedControl.value_changed.connect(ship._on_power_set)"""
