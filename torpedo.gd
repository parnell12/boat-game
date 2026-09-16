extends Area2D

var speed:float
var heading:Vector2
var altitude: float
@export var maxSpeed:float
@export var max_launch_altitude: float
@export var max_range:float
@export var max_launch_speed: float
@export var weapon_type: String
@export var required_heading_tolerance: float
@export var best_approach_altitude: float
@export var damage: float
@export var explosion: PackedScene
var launched = false
@onready var sprite:Sprite2D = $Sprite
# Called when the node enters the scene tree for the first time.
func _ready() -> void:
	sprite.visible = false
	pass # Replace with function body.


# Called every frame. 'delta' is the elapsed time since the previous frame.
func _process(delta: float) -> void:
	pass

func airLaunch():
	print("launch", self)
	launched = true
	sprite.visible = true
	var parent = get_parent()
	top_level = true
	position = parent.position
	speed = parent.velocity.length()
	altitude = parent.altitude
	heading = Vector2.RIGHT.rotated(parent.rotation)
	
func tubeLaunch(setheading: Vector2, setspeed: float):
	launched = true
	sprite.visible = true
	top_level = true
	speed=setspeed
	heading = setheading
	altitude = -5
	
func _physics_process(delta: float) -> void:

	if launched:
		position += heading*speed*delta
		if altitude > 0:
			altitude -= 0.5
			return
		if speed< maxSpeed:
			speed += 0.1
		elif speed>maxSpeed:
			speed -=0.1


func _on_body_entered(body: Node2D) -> void:
	if launched:
		var explo = explosion.instantiate()
		add_child(explo)
		explo.top_level = true
		body.hp-=damage
		queue_free()
