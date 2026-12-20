extends Node

@export var sea_rect: ColorRect
@export var canvas_modulate: CanvasModulate
@export var transition_speed := 2.0

var _presets := {
	"clear_day": {
		"modulate": Color(1.0, 1.0, 1.0, 1.0),
		"deep_color": Color(0.11, 0.22, 0.30),
		"shallow_color": Color(0.10, 0.34, 0.44),
		"_grid_alpha_multiple": 1,
		"spec_strength": 0.45,
		"fog_mix": 0.01, # Optional: tiny atmospheric haze lifts crushed blacks
	},
	"fog": {
		"modulate": Color(0.72, 0.78, 0.82, 1.0),
		"deep_color": Color(0.10, 0.15, 0.18),
		"shallow_color": Color(0.22, 0.29, 0.33),
		"_grid_alpha_multiple": 0.75,
		"spec_strength": 0.05,
		"fog_mix": 0.45,
	},
	"night": {
		"modulate": Color(0.26, 0.34, 0.50, 1.0),
		"deep_color": Color(0.015, 0.03, 0.06),
		"shallow_color": Color(0.04, 0.08, 0.14),
		"_grid_alpha_multiple": 1.50, # Slightly higher contrast so plotting lines survive low light
		"spec_strength": 0.08,
		"fog_mix": 0.10,
	},
}

var _current_state := "clear_day"
var _fog_mix := 0.0
var _grid_alpha_multiple := 1.0
var _spec_strength := 0.25

func set_lighting_state(state_name: String) -> void:
	if _presets.has(state_name):
		_current_state = state_name

func _ready() -> void:
	set_lighting_state("night")

func _process(delta: float) -> void:
	var target: Dictionary = _presets.get(_current_state, _presets["clear_day"])
	var t := clampf(delta * transition_speed, 0.0, 1.0)

	if canvas_modulate != null:
		canvas_modulate.color = canvas_modulate.color.lerp(target["modulate"], t)

	_fog_mix = lerpf(_fog_mix, target["fog_mix"], t)
	_grid_alpha_multiple = lerpf(_grid_alpha_multiple, target["_grid_alpha_multiple"], t)
	_spec_strength = lerpf(_spec_strength, target["spec_strength"], t)

	if sea_rect != null and sea_rect.material is ShaderMaterial:
		var mat := sea_rect.material as ShaderMaterial
		var deep: Color = mat.get_shader_parameter("deep_color")
		var shallow: Color = mat.get_shader_parameter("shallow_color")
		mat.set_shader_parameter("deep_color", deep.lerp(target["deep_color"], t))
		mat.set_shader_parameter("shallow_color", shallow.lerp(target["shallow_color"], t))
		mat.set_shader_parameter("_grid_alpha_multiple", _grid_alpha_multiple)
		mat.set_shader_parameter("spec_strength", _spec_strength)
		mat.set_shader_parameter("fog_mix", _fog_mix)
