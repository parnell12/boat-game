extends Node

#Theory: one image per detection type to allow different parameters without overwriting.
#two images per detection type so that timestamps can be cycled. a cycle is 75% of the max timestamp the image channel can hold
#in cycle 1, fill in the first image. For the last reveal_time seconds of cycle 1 fill in both images. At the end of the cycle, swap the images around so use image 2. clear image 1. 
#repeat but with image 2 instead of image 1

@export var fog_resolution := Vector2i(1024, 1024)   # 1024 is a sweet spot
@export var fade_speed := 0.2
var reveal_duration

var perm_image : Image
var perm_texture : ImageTexture

var fade_radar_image : Image
var fade_radar_image2 : Image
var fade_radar_tex_a: ImageTexture
var fade_radar_tex_b: ImageTexture

var fade_visual_image : Image
var fade_visual_image2 : Image
var fade_visual_tex_a: ImageTexture
var fade_visual_tex_b: ImageTexture

var mask_cache := {}
var mat: ShaderMaterial
@export var fog_rect: ColorRect

var stamp1
var stamp2

var view_teams = [1]

func _ready():
	if Engine.is_editor_hint():
		fog_rect.visible = false
	else:
		fog_rect.visible = true
	# Radar fade masks
	fade_radar_image = Image.create(
		fog_resolution.x,
		fog_resolution.y,
		false,
		Image.FORMAT_RGBA8
	)
	fade_radar_image.fill(Color(0.0, 1.0, 0, 0))
	fade_radar_image2 = Image.create(
		fog_resolution.x,
		fog_resolution.y,
		false,
		Image.FORMAT_RGBA8
	)
	fade_radar_image2.fill(Color(0.0, 1.0, 0, 0))
	fade_radar_tex_a = ImageTexture.create_from_image(fade_radar_image)

	fade_radar_tex_b = ImageTexture.create_from_image(fade_radar_image2)

	# Visual fade mask
	fade_visual_image = Image.create(
		fog_resolution.x,
		fog_resolution.y,
		false,
		Image.FORMAT_RGBA8
	)
	fade_visual_image.fill(Color(0.0, 1.0, 0, 0))
	fade_visual_image2 = Image.create(
		fog_resolution.x,
		fog_resolution.y,
		false,
		Image.FORMAT_RGBA8
	)
	fade_visual_image2.fill(Color(0.0, 1.0, 0, 0))
	fade_visual_tex_a = ImageTexture.create_from_image(fade_visual_image)

	fade_visual_tex_b = ImageTexture.create_from_image(fade_visual_image2)
	
	# Assign textures to shader
	mat = fog_rect.material as ShaderMaterial
	reveal_duration = mat.get_shader_parameter("reveal_duration")
	mat.set_shader_parameter("fade_radar", fade_radar_tex_a)
	mat.set_shader_parameter("fade_visual", fade_visual_tex_a)
	stamp1 = Image.create(500, 500, false, Image.FORMAT_RGBA8)
	stamp2 = Image.create(500, 500, false, Image.FORMAT_RGBA8)



# -------------------------
# Mask generation / caching
# -------------------------

func get_mask_for_radius(radius_px: int) -> Image:
	if radius_px <= 0:
		return Image.create(1,1,false,Image.FORMAT_RGBA8)
	if mask_cache.has(radius_px):
		return mask_cache[radius_px]
	var size = radius_px * 2
	var base = generate_circle_mask(size)
	mask_cache[radius_px] = base
	return base


func generate_circle_mask(size: int) -> Image:
	var img := Image.create(size, size, false, Image.FORMAT_RGBA8)
	var center := Vector2(size * 0.5, size * 0.5)
	var radius := size * 0.5

	for x in range(size):
		for y in range(size):
			var dist := center.distance_to(Vector2(x, y))
			var t = clamp(dist / radius, 0.0, 1.0)
			var edge := smoothstep(0.2, 1.0, t)
			var v := 1.0 - edge  # inside=1, outside=0

			img.set_pixel(x, y, Color(0, 0, 0, v))
	return img


# -------------------------
# Reveal logic
# -------------------------

var quartercycle = 1
 
func _process(_delta: float) -> void:
	var now = Time.get_ticks_msec() / 1000.0
	var cycle_len = reveal_duration / 4.0
	var new_quarter = int(floor(now / cycle_len)) % 12 + 1
	var norm_time = fmod(now,(reveal_duration*3.0))/(reveal_duration*3.0)

	mat.set_shader_parameter("cycleTime", 0.25 + norm_time * 0.75)
	if new_quarter != quartercycle:
		quartercycle = new_quarter
		match quartercycle: #quartercycle just entered
			2:
				fade_visual_image2.fill(Color(0.0, 1.0, 0, 0))
				fade_radar_image2.fill(Color(0.0, 1.0, 0, 0))
			8:
				fade_visual_image.fill(Color(0.0, 1.0, 0, 0))
				fade_radar_image.fill(Color(0.0, 1.0, 0, 0))
			1:
				fade_radar_tex_a.update(fade_radar_image)
				fade_visual_tex_a.update(fade_visual_image)
				mat.set_shader_parameter("fade_visual", fade_visual_tex_a)
				mat.set_shader_parameter("fade_radar", fade_radar_tex_a)
			7:
				fade_radar_tex_b.update(fade_radar_image2)
				fade_visual_tex_b.update(fade_visual_image2)
				mat.set_shader_parameter("fade_radar", fade_radar_tex_b)
				mat.set_shader_parameter("fade_visual", fade_visual_tex_b)
			_:
				pass
	update_image()


func reveal_circle(detector: Node2D, radius_world: float, dtype: String) -> void:
	if detector.team not in view_teams:
		return
	var world_pos = detector.global_position
	var uv = world_to_uv(world_pos)
	var size = fade_radar_image.get_size()
	var center = Vector2i(uv * Vector2(size.x, size.y))


	var cam := get_viewport().get_camera_2d()
	var world_to_fog = fog_resolution.x / fog_rect.size.x
	var radius_px = int(radius_world * world_to_fog)

	# 1. Cached circle mask
	var mask_img := get_mask_for_radius(radius_px)
	var stamp_size = mask_img.get_size()
	var src_rect = Rect2i(Vector2i.ZERO, stamp_size)
	var top_left = center - Vector2i(radius_px, radius_px)

	# 2. Build stamp (R = timestamp, G/A = reveal strength)
	stamp1.resize(stamp_size.x, stamp_size.y)
	stamp2.resize(stamp_size.x, stamp_size.y)
	var now = Time.get_ticks_msec() / 1000.0
	#time needs to be over more than 2 cycles so that the two images can overlap sufficienty;
	#1) first 0.5 cycles: update image 1 only. reset image 2 halfway
	#2) next 1.0 cycles, update both. 
	# swap to image 2
	#3) for 0.5 cycles update image 2 only. reset image 1 halfway
	#4) next 1.0 cycles update both
	#swap to image 1 and repeat.
	#resets are managed by process which sets a quartercycle int from 1-12
	
	var norm_time = fmod(now,(reveal_duration*3.0))/(reveal_duration*3.0) # normalised time in current period of three cycles
	#the times passed (and calculated in the shader) need to overlap for at least 1 reveal_duration.
	#this means the shader clock needs to go from *end* to whatever 1 cycle is (in this case 1/3)
	#so the shader clock will loop from 0.25->1 over 3 cycles.
	#so the clock here also needs to be compressed 
	#1) shader clock starts at 0.25, this clock also starts at 0.25. (cycle 1)
	#2) shader clock reaches 0.75, this clock also 0.75. (start cycle 3/ quartercycle 9 )
	#3) shader clock 0.76, this clock give 0.1 on 1 chanel and 0.76 on the other.
	#so one internal clock is going 0.25-1-0.25 and one internal clock is going 0.25-0.75-0-0.25
	#4) shader clock reaches 100.0, all clocks to 0.25, restart.
	var norm_time_img1 = 0.25 + 0.5 * (norm_time / (2.0/3.0)) if norm_time < 2.0/3.0 else 0.25 * ((norm_time - 2.0/3.0) / (1.0/3.0))
	var norm_time_img2 = 0.25 + norm_time * 0.75
	#updateimage1a
	if quartercycle in [1,2,3,4,5,6,9,10,11,12]:
		stamp1.fill(Color(norm_time_img1, 0.0, 0.25, 1.0))
		if dtype == "radar":	   
			fade_radar_image.blit_rect_mask(stamp1, mask_img, src_rect, top_left)
		else:
			fade_visual_image.blit_rect_mask(stamp1, mask_img, src_rect, top_left)
	#update image2s
	if quartercycle in [3,4,5,6,7,8,9,10,11,12]:
		stamp2.fill(Color(norm_time_img2, 0.0, 0.25, 1.0))
		if dtype == "radar":	   
			fade_radar_image2.blit_rect_mask(stamp2, mask_img, src_rect, top_left)
		else:
			fade_visual_image2.blit_rect_mask(stamp2, mask_img, src_rect, top_left)
	

func update_image():
	match quartercycle:
		1,2,3,4,5,6:
			fade_radar_tex_a.update(fade_radar_image)
			fade_visual_tex_a.update(fade_visual_image)
		7,8,9,10,11,12:	   
			fade_radar_tex_b.update(fade_radar_image2)
			fade_visual_tex_b.update(fade_visual_image2)
# -------------------------
# World → UV mapping
# -------------------------

func world_to_uv(world_pos: Vector2) -> Vector2:
	var rect_pos = fog_rect.global_position
	var rect_size = fog_rect.size
	return (world_pos - rect_pos) / rect_size
	

#func world_to_uv(world_pos: Vector2) -> Vector2:
	#var cam := get_viewport().get_camera_2d()
	#var screen_pos = cam.get_canvas_transform() * world_pos
#
	#var rect_pos = fog_rect.global_position
	#var rect_size = fog_rect.size
#
	#return (screen_pos - rect_pos) / rect_size
