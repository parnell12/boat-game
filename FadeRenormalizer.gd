# FadeRenormalizer.gd
extends Node
class_name FadeRenormalizer

var rd: RenderingDevice
var shader_rid: RID
var pipeline: RID

# Called once at startup
func _init():
	rd = RenderingServer.get_rendering_device()
	_load_shader()


# ---------------------------------------------------------
#  SHADER LOADING
# ---------------------------------------------------------
func _load_shader():
	var shader := load("res://shaders/fade_reduce.glsl")
	var spirv = shader.get_spirv()
	shader_rid = rd.shader_create_from_spirv(spirv)
	pipeline = rd.compute_pipeline_create(shader_rid)


# ---------------------------------------------------------
#  PUBLIC API
# ---------------------------------------------------------
# Convert a Texture2D into a storage-capable RID (only once)
func create_storage_image(texture: Texture2D) -> RID:
	var img := texture.get_image()
	var w := img.get_width()
	var h := img.get_height()

	var format := RenderingDevice.DATA_FORMAT_R8G8B8A8_UNORM
	var usage = RenderingDevice.TEXTURE_USAGE_STORAGE_BIT | RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT

	var tex_rid := rd.texture_create(
		format,
		usage,
		img.get_data()
	)

	return tex_rid


# Subtract `offset` from the red channel of the entire texture
func renormalize(tex_rid: RID, width: int, height: int, offset: float):
	# --- Uniform: offset ---
	var u_offset := RDUniform.new()
	u_offset.uniform_type = RenderingDevice.UNIFORM_TYPE_FLOAT
	u_offset.binding = 0
	u_offset.add_value(offset)

	# --- Uniform: image ---
	var u_image := RDUniform.new()
	u_image.uniform_type = RenderingDevice.UNIFORM_TYPE_IMAGE
	u_image.binding = 1
	u_image.add_id(tex_rid)

	var uniform_set := rd.uniform_set_create([u_offset, u_image], shader_rid, 0)

	# --- Dispatch ---
	var cl := rd.compute_list_begin()
	rd.compute_list_bind_compute_pipeline(cl, pipeline)
	rd.compute_list_bind_uniform_set(cl, uniform_set, 0)

	var wg_x := int(ceil(width / 8.0))
	var wg_y := int(ceil(height / 8.0))

	rd.compute_list_dispatch(cl, wg_x, wg_y, 1)
	rd.compute_list_end()
