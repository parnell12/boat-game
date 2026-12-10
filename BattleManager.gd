extends Node2D

var UIcontroller: CanvasLayer
var ships: = []
@export var debug: bool 
@export var debugShips: Array[Node2D]
signal start(ships)
# Called when the node enters the scene tree for the first time.
func _ready() -> void:
	if debug:
		setup(debugShips)
	pass # Replace with function body.

func setup(ships):
	self.ships=ships
	start.emit(ships)

# Called every frame. 'delta' is the elapsed time since the previous frame.
func _process(delta: float) -> void:
	pass


func _on_timescale_tab_changed(tab: int) -> void:
	match tab:
		0:
			Engine.time_scale =1
			Engine.physics_ticks_per_second = 60
		1:
			Engine.time_scale = 3
			Engine.physics_ticks_per_second = 60
		2:
			Engine.time_scale = 60
			Engine.physics_ticks_per_second = 1200
	pass # Replace with function body.
