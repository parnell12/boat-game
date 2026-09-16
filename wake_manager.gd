# WakeManager.gd
extends Node2D
class_name WakeManager

@export var foam_texture: Texture2D
@export var noise_texture: Texture2D
@export var shader_noise_scale: float = 2.0
@export var shader_noise_strength: float = 6.0
@export var shader_noise_speed: float = 0.6
@export var shader_uv_scroll_speed: float = -0.6
@export var shader_brightness: float = 1.0

@export var segment_spacing: float = 8.0           # pixels between sampled points
@export var max_points: int = 120                  # max center points per wake
@export var ttl: float = 6.0                       # seconds for a segment to fade out
@export var base_width: float = 24.0               # base wake width in pixels
@export var speed_width_factor: float = 0.25       # extra width per unit speed
@export var uv_tile_length: float = 32.0           # how many pixels per UV tile
@export var resample_threshold: int = 300          # safety cap for vertices before resample
var sim_time = 0
# Internal per-ship structure
class ShipWake:
	var points := []            # array of dictionaries: {pos:Vector2, time:float, speed:float}
	var mesh_instance: MeshInstance2D = null

var wakes := {} # Dictionary ship_id -> ShipWake
var shader_material: ShaderMaterial

func _ready():
	_init_material()

func _init_material():
	# Load shader resource from file or construct inline
	var shader_code := preload("res://WakeFoam.gdshader")
	var shader := shader_code if shader_code is Shader else Shader.new()
	if not (shader is Shader):
		# Fallback: create shader from string if you didn't preload a .shader file
		var shader_str := """shader_type canvas_item;
uniform sampler2D foam_tex : hint_albedo;
uniform sampler2D noise_tex : hint_black_white;
uniform float noise_scale = 2.0;
uniform float noise_strength = 6.0;
uniform float noise_speed = 0.6;
uniform float uv_scroll_speed = -0.6;
uniform float brightness = 1.0;
uniform float u_sim_time = 0.0;
void fragment() {
	vec2 base_uv = UV;
	base_uv.y += u_sim_time * uv_scroll_speed;
	vec2 noise_uv = base_uv * noise_scale;
	float n = texture(noise_tex, noise_uv + vec2(u_sim_time * noise_speed, u_sim_time * noise_speed * 0.3)).r;
	float n_signed = n - 0.5;
	base_uv.x += n_signed * (noise_strength / 100.0);
	vec4 foam = texture(foam_tex, base_uv);
	float va = COLOR.a;
	float final_alpha = foam.a * va;
	float flick = 0.9 + 0.15 * sin(u_sim_time * 2.0 + n * 10.0);
	vec3 vc_rgb = COLOR.rgb;
	vec3 out_rgb = foam.rgb * vc_rgb * brightness * flick;
	COLOR = vec4(out_rgb, final_alpha);
}"""
		shader = Shader.new()
		shader.code = shader_str
	shader_material = ShaderMaterial.new()
	shader_material.shader = shader
	# assign textures if provided
	if foam_texture:
		shader_material.set_shader_parameter("foam_tex", foam_texture)
	if noise_texture:
		shader_material.set_shader_parameter("noise_tex", noise_texture)
	# assign tunables
	shader_material.set_shader_parameter("noise_scale", shader_noise_scale)
	shader_material.set_shader_parameter("noise_strength", shader_noise_strength)
	shader_material.set_shader_parameter("noise_speed", shader_noise_speed)
	shader_material.set_shader_parameter("uv_scroll_speed", shader_uv_scroll_speed)
	shader_material.set_shader_parameter("brightness", shader_brightness)

# Public API: called by ships
func add_point(ship_id: String, global_pos: Vector2, velocity: Vector2) -> void:
	var now = sim_time
	var s = wakes.get(ship_id, null)
	if s == null:
		s = ShipWake.new()
		wakes[ship_id] = s
		_create_mesh_instance_for(s)
	# throttling by distance
	if s.points.size() > 0:
		var last = s.points[s.points.size()-1].pos
		if last.distance_to(global_pos) < segment_spacing:
			return
	# record
	var speed = velocity.length()
	s.points.append({ "pos": global_pos, "time": now, "speed": speed })
	if s.points.size() > max_points:
		s.points.pop_front()
	# mark for rebuild next frame (we rebuild every _process)

func clear_wake(ship_id: String) -> void:
	var s = wakes.get(ship_id, null)
	if s:
		s.points.clear()
		_update_mesh(s, true)

func _create_mesh_instance_for(s: ShipWake) -> void:
	var mi = MeshInstance2D.new()
	mi.material = shader_material
	add_child(mi)
	s.mesh_instance = mi

func _process(delta: float) -> void:
	sim_time += delta 
	shader_material.set_shader_parameter("u_sim_time", sim_time)
	for ship_id in wakes.keys():
		var s: ShipWake = wakes[ship_id]
		# cleanup old points by TTL
		while s.points.size() > 0 and (sim_time - s.points[0].time) > ttl:
			s.points.pop_front()
		_update_mesh(s, false)

# Rebuilds a mesh strip from s.points
func _update_mesh(s: ShipWake, clear=false) -> void:
	if clear or s.points.size() < 2:
		if s.mesh_instance:
			s.mesh_instance.mesh = null
		return

	var pts = s.points
	var n = pts.size()
	# Build vertex arrays: each center point becomes two vertices (left, right)
	var vertices := PackedVector2Array()
	var colors := PackedColorArray()
	var uvs := PackedVector2Array()
	var indices := PackedInt32Array()

	# compute cumulative length for UV v coordinate
	var cum_len = 0.0
	var lengths := PackedFloat32Array()
	lengths.append(0.0)
	for i in range(1, n):
		var d = pts[i-1].pos.distance_to(pts[i].pos)
		cum_len += d
		lengths.append(cum_len)

	# create left/right vertices
	for i in range(n):
		var p = pts[i].pos
		var speed = pts[i].speed
		var age = (sim_time - pts[i].time) / ttl
		age = clamp(age, 0.0, 1.0)
		var width = base_width + speed * speed_width_factor
		# taper width with age and by position along trail (older -> thinner)
		width *= (1.0 - age) * (1.0 - float(i) / float(n))
		# compute tangent
		var prev = pts[max(i-1, 0)].pos
		var nxt = pts[min(i+1, n-1)].pos
		var dir = (nxt - prev).normalized()
		if dir.length() == 0:
			dir = Vector2(0, -1)
		var perp = Vector2(-dir.y, dir.x)
		var left = p + perp * (width * 0.5)
		var right = p - perp * (width * 0.5)
		# push vertices: left then right
		vertices.append(left)
		vertices.append(right)
		# color: encode alpha from age
		var a = 1.0 - age
		colors.append(Color(1,1,1,a))
		colors.append(Color(1,1,1,a))
		# UVs: u along width (0/1), v along length (tile by uv_tile_length)
		var vcoord = lengths[i] / uv_tile_length
		uvs.append(Vector2(0, vcoord))
		uvs.append(Vector2(1, vcoord))

	# indices for triangle strip-like mesh
	for i in range(n - 1):
		var i0 = i * 2
		var i1 = i0 + 1
		var i2 = i0 + 2
		var i3 = i0 + 3
		# two triangles covering quad i..i+1
		indices.append(i0)
		indices.append(i2)
		indices.append(i1)
		indices.append(i1)
		indices.append(i2)
		indices.append(i3)

	# Safety resample if too many vertices
	if vertices.size() > resample_threshold:
		# simple decimation: keep every 2nd point (cheap)
		var rv := PackedVector2Array()
		var rc := PackedColorArray()
		var ru := PackedVector2Array()
		var ri := PackedInt32Array()
		for j in range(0, vertices.size(), 4): # every center point produced two vertices
			rv.append(vertices[j])
			if j+1 < vertices.size(): rv.append(vertices[j+1])
			rc.append(colors[j])
			if j+1 < colors.size(): rc.append(colors[j+1])
			ru.append(uvs[j])
			if j+1 < uvs.size(): ru.append(uvs[j+1])
		vertices = rv; colors = rc; uvs = ru
		# rebuild indices (cheaper path)
		indices.resize(0)
		var m = vertices.size() / 2
		for i in range(m - 1):
			var i0 = i*2
			var i2 = i0 + 2
			var i1 = i0 + 1
			var i3 = i0 + 3
			indices.append(i0); indices.append(i2); indices.append(i1)
			indices.append(i1); indices.append(i2); indices.append(i3)

	# Build ArrayMesh
	var arrays = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_COLOR] = colors
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_INDEX] = indices

	var mesh = ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	# set tangent/normal optional here if you have special shader needs
	s.mesh_instance.mesh = mesh
