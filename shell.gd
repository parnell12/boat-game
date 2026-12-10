extends Area2D
var verticalVelocity: float 
var verticalPosition: float 
var horizontalVelocity: Vector2
var time = 0
var drag_coeff # tweak for realism

@export var explosion : PackedScene
@export var line2d: Line2D
@export var max_points: int = 20
@export var point_spacing: float = 5.0
@onready var sprite = $Sprite2D

@export var calibre_mm: int
@export var shell_mass: float
@export var damage_factor: float = 1.0


var distance_accum: float = 0.0

# Called when the node enters the scene tree for the first time.
func _ready() -> void:
	verticalPosition = 10 # Replace with function body.

# Called every frame. 'delta' is the elapsed time since the previous frame.
func _process(delta: float) -> void:
	time += delta

	# Apply drag to horizontal velocity
	var speed = horizontalVelocity.length()
	var drag_force = drag_coeff * speed * speed
	var drag = horizontalVelocity.normalized() * drag_force
	horizontalVelocity -= drag * delta

	# Apply gravity + vertical drag
	verticalVelocity -= 9.8 * delta
	var v_drag = drag_coeff * verticalVelocity * abs(verticalVelocity)
	verticalVelocity -= v_drag * delta

	# Update positions
	position += horizontalVelocity * delta
	verticalPosition += verticalVelocity * delta

	# Kill shell when it hits water
	if verticalPosition <= 0:
		queue_free()

	# Rotate shell based on full velocity vector
	var vel = Vector2(horizontalVelocity.x, verticalVelocity)
	rotation = vel.angle()

	# Trail drawing (unchanged)
	var current_pos = global_position
	if line2d.get_point_count() > 0:
		var last_point = line2d.get_point_position(line2d.get_point_count() - 1)
		distance_accum += current_pos.distance_to(last_point)
	else:
		distance_accum = point_spacing

	if distance_accum >= point_spacing:
		line2d.add_point(to_local(current_pos))
		distance_accum = 0.0
		if line2d.get_point_count() > max_points:
			line2d.remove_point(0)

func _on_body_entered(body):
	if verticalPosition >10:
		return
	if !body.shellImpactable or time <0.2:
		return
	if not ("armour" in body):
		return

	var vel = Vector2(horizontalVelocity.x, verticalVelocity)
	var v = vel.length()

	# 1. Shell energy from mass and velocity
	var energy = shell_mass * v * v * 0.01

	# 2. Armour resistance
	var armour_resistance = body.armour

	# 3. Impact angle factor
	var impact_angle = abs(vel.angle())
	var angle_factor = 1.0 + 2.0 * abs(cos(impact_angle))

	# 4. Penetration score
	var penetration_score = energy / (armour_resistance * angle_factor)

	# 5. Calibre-based damage scaling
	var calibre_factor = calibre_mm / 100.0
	var base_damage = 50.0 * calibre_factor * damage_factor

	# 6. Apply outcome
	if penetration_score > 2.0:
		body.hp -= base_damage
	elif penetration_score > 0.5:
		body.hp -= base_damage * 0.4
	elif penetration_score > 0.2:
		body.hp -= base_damage * 0.2
	else:
		spawn_ricochet_effect()
		queue_free()
		return

	spawn_explosion()
	queue_free()

func spawn_explosion() -> void:
		var explo = explosion.instantiate()
		get_tree().current_scene.add_child(explo)
		explo.global_position = global_position

func spawn_ricochet_effect():
	pass
