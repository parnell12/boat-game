extends Node2D
class_name FlightDeck

# Designer-tweakable parameters
var plane_routes: Array[Path2D] = []
@export var catapult_required: bool = false
@export var catapult_cooldown: float = 3.0 # seconds
@export var time_between_launches: float = 1.5 # seconds
@export var squadron_coordinator_template: PackedScene
# Internal state
var squadron_plane_resources
var squadrons_on_deck: Array = []      # array of arrays nodes,'squadrons' of references to actual plane objects - only counts the ones on deck
var this_ship_squadrons: Array = []    # array of arrays, 'squadrons' of references to actual plane objects
var deck_sprites = {}
var sprite_routes = {}
var catapult_ready: bool = true

func _ready() -> void:
	#get all path2ds and make them the plane routes
	for child in get_children():
		if child is Path2D:
			plane_routes.append(child)
	#get the planes from the resource and create them 
	var planes_for_deck_sprites = []
	print(squadron_plane_resources)
	for squadron in squadron_plane_resources:
		var coordinator = squadron_coordinator_template.instantiate()
		var obj_squadron = []
		for planeRes in squadron:
			var newPlane = planeRes.template.instantiate()
			for weapon in planeRes.weapons:
				var newWeapon = weapon.instantiate()
				newPlane.add_child(newWeapon)
				newPlane.weapons.append(newWeapon)
			obj_squadron.append(newPlane)
			coordinator.planes.append(newPlane)
			newPlane.Plane_Destroyed.connect(coordinator.on_plane_destroyed)
			newPlane.squadron_coodinator = coordinator
			planes_for_deck_sprites.append(newPlane)
		squadrons_on_deck.append(obj_squadron)
		this_ship_squadrons.append(obj_squadron)
	# Place each plane's Sprite2D at the start of its path
	for i in range(min(planes_for_deck_sprites.size(), plane_routes.size())):
		var plane_node = planes_for_deck_sprites[i]
		var sprite: Sprite2D = plane_node.get_node("Sprite2D")
		var path = plane_routes[i]
		if path and sprite:
			# Make a copy of the sprite to place on deck
			var deck_sprite: Sprite2D = sprite.duplicate()
			sprite_routes[deck_sprite] = i
			add_child(deck_sprite)  # add to FlightDeck scene so it's visible
			
			var start_pos = path.curve.get_point_position(0)
			deck_sprite.position = start_pos
			deck_sprite.scale = sprite.scale * 0.25
			deck_sprite.z_index = 3
			# Orient sprite along path tangent
			if path.curve.get_point_count() > 1:
				var tangent = path.curve.get_point_position(1) - start_pos
				deck_sprite.rotation = tangent.angle()
			deck_sprites[planes_for_deck_sprites[i]] = deck_sprite
	if squadrons_on_deck.size() != 0:
		launch_next_squadron()

# -------------------------
# Launch logic
# -------------------------
func launch_next_squadron() -> void:
	var squadron_coord = squadrons_on_deck[0][0].squadron_coodinator
	for i in range(squadrons_on_deck[0].size()):
		launch_one_plane(squadrons_on_deck[0][i])
		await get_tree().create_timer(time_between_launches).timeout
	squadrons_on_deck.pop_at(0)
	add_child(squadron_coord)
	
func launch_one_plane(plane_node: plane) -> void:
	var sprite = deck_sprites[plane_node]
	var route_index = sprite_routes[sprite]
	
	var path = plane_routes[route_index] if route_index >= 0 else null
	
	if not path or not sprite:
		return
	
	# Animate sprite along path
	var tween := create_tween()
	var start_pos = path.curve.get_point_position(0)
	var end_pos = path.curve.get_point_position(path.curve.get_point_count() - 1)
	
	sprite.position = start_pos
	var distance = start_pos.distance_to(end_pos)
	var accel = plane_node.land_acceleration          # units per second^2
	var target_speed = plane_node.required_takeoff_speed  # units per second

	# Distance needed to reach target speed
	var accel_distance = (target_speed * target_speed) / (2.0 * accel)

	var duration: float
	if distance <= accel_distance:
		# Plane never reaches target speed, stays in acceleration phase
		duration = sqrt((2.0 * distance) / accel)
	else:
		# Plane accelerates to target speed, then cruises remainder
		var accel_time = target_speed / accel
		var cruise_distance = distance - accel_distance
		var cruise_time = cruise_distance / target_speed
		duration = accel_time + cruise_time

	tween.tween_property(sprite, "position", end_pos, duration)
	await tween.finished

	var final_scale = plane_node.get_node("Sprite2D").scale
	var forward_dir = (end_pos - start_pos).normalized()
	var thrust_pos = end_pos + forward_dir * plane_node.required_takeoff_speed*2

	var tween2 := create_tween()
	tween2.set_parallel(true)
	tween2.tween_property(sprite, "position", thrust_pos, 2.0)
	tween2.tween_property(sprite, "scale", final_scale, 2.0)

	await tween2.finished
	# Replace sprite with actual plane object
	plane_node.base = self
	add_child(plane_node)
	plane_node.top_level = true
	plane_node.global_position = to_global(thrust_pos)
	sprite.queue_free()
	var admiral = get_parent().admiral
	admiral.friendlyPlanes.append(plane_node)
	plane_node.team = admiral.team
	plane_node.Plane_Selected.connect(admiral.on_plane_selected)
	plane_node.Plane_Destroyed.connect(admiral.on_plane_destroyed)
	# Handle catapult cooldown
	if catapult_required:
		catapult_ready = false
		await get_tree().create_timer(catapult_cooldown).timeout
		catapult_ready = true

# -------------------------
# Recovery logic
# -------------------------
func recover_sea_plane(sea_plane: Node2D) -> void:
	# Example condition: speed ~0, y ~ sea level
	if sea_plane.has_method("linear_velocity") and abs(sea_plane.linear_velocity.length()) < 5 and sea_plane.global_position.y > 500:
		pass
		#add_plane(sea_plane)

func land_plane(plane: Node2D) -> void:
	var sprite: Sprite2D = plane.get_node("Sprite2D")
	var tween := create_tween()
	var deck_pos = plane_routes[0].curve.get_point_position(0)
	tween.tween_property(sprite, "global_position", deck_pos, 2.0)
	await tween.finished
	#add_plane(plane)

# -------------------------
# Internal: Catapult cooldown
# -------------------------
func _start_catapult_cooldown() -> void:
	catapult_ready = false
	await get_tree().create_timer(catapult_cooldown).timeout
	catapult_ready = true
