extends Node

var mat
var ships := []

func _ready() -> void:
	mat = $Fog.material as ShaderMaterial
# Define hole positions and radii

func setup(newships):
	self.ships = newships
	
# Assign to shader
func _process(delta: float) -> void:
	mat.set_shader_parameter("holeCenters", ships.map(func(element): return (element).position))
	mat.set_shader_parameter("holeRadii", ships.map(func(element): return (element).revealRadius))
	mat.set_shader_parameter("holeCount", ships.size())
