extends VBoxContainer


@export var ship:Ship:
	set(value):
		ship = value
		set_components(value)
# Called when the node enters the scene tree for the first time.
func _ready() -> void:
	pass # Replace with function body.


# Called every frame. 'delta' is the elapsed time since the previous frame.
func _process(delta: float) -> void:
	pass

func set_components(ship):
	$HBoxContainer/ShipSideImage.texture = ship.shipSideDrawing
	$HBoxContainer/ShipClass.text = ship.shipClass
	$HBoxContainer/ShipName.text = ship.name
	
