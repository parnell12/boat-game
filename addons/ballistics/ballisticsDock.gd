@tool
extends VBoxContainer

var plugin: EditorPlugin
@onready var gun_list = $GunList
@onready var shell_list = $ShellList
@onready var pair_list = $PairList
@onready var add_button = $AddPairButton
@onready var generate_button = $GenerateButton

var gun_highlight = false
var shell_highlight = false
var pairs = []

func _ready():
	add_button.pressed.connect(_on_add_pair)
	generate_button.pressed.connect(_on_generate)

# Custom drawing for highlights
func _process(_delta):
	# Force redraw each frame if highlight flags are active
	if gun_highlight:
		gun_list.queue_redraw()
	if shell_highlight:
		shell_list.queue_redraw()
		
func _notification(what):
	if what == NOTIFICATION_DRAW:
		if gun_highlight:
			gun_list.draw_rect(Rect2(Vector2.ZERO, gun_list.size), Color(0.2, 0.6, 1.0, 0.2))
		if shell_highlight:
			shell_list.draw_rect(Rect2(Vector2.ZERO, shell_list.size), Color(0.2, 0.6, 1.0, 0.2))

func _on_add_pair():
	var gun_idx = gun_list.get_selected_items()
	var shell_idx = shell_list.get_selected_items()
	if gun_idx.size() > 0 and shell_idx.size() > 0:
		var gun = gun_list.guns[gun_idx[0]]
		var shell = shell_list.shells[shell_idx[0]]
		pairs.append({ "gun": gun, "shell": shell })
		pair_list.add_item("%s + %s" % [gun.resource_path.get_file(), shell.resource_path.get_file()])


func _on_generate():
	for pair in pairs:
		var gun = pair["gun"]
		var shell = pair["shell"]
		var table = build_range_table(gun.muzzleVeloity, shell.drag_coeff, gun.maxElevation)
		var filename = "res://tables/%s_%s.json" % [gun.resource_path.get_file(), shell.resource_path.get_file()]
		save_range_table(table, filename)
		print("Generated table for %s + %s" % [gun.resource_path.get_file(), shell.resource_path.get_file()])
		
func build_range_table(shell_speed: float, drag_coeff: float, max_angle: float, step: float = 0.5) -> Array:
	var table = []
	print(drag_coeff)
	for angle_deg in range(0, int(max_angle / step)):
		var angle = deg_to_rad(angle_deg * step)
		
		# Initial velocities
		var h_vel = Vector2(cos(angle), 0) * shell_speed
		var v_vel = sin(angle) * shell_speed
		var pos = Vector2.ZERO
		var v_pos = 0.0
		var time = 0.0
		
		while true:
			time += 0.05
			
			# Apply drag to horizontal velocity
			var speed = h_vel.length()
			if speed > 0:
				var drag_force = drag_coeff * speed * speed
				h_vel -= h_vel.normalized() * drag_force * 0.05
			
			# Apply gravity + vertical drag
			v_vel -= 9.8 * 0.05
			var v_drag = drag_coeff * v_vel * abs(v_vel)
			v_vel -= v_drag * 0.05
			
			# Update positions
			pos += h_vel * 0.05
			v_pos += v_vel * 0.05
			# Stop when shell hits water
			if v_pos <= 0:
				table.append({
					"range": pos.x,
					"angle": angle,
					"time": time
				})
				break
	
	return table
	
func save_range_table(table: Array, filename: String) -> void:
	var file = FileAccess.open(filename, FileAccess.WRITE)
	file.store_string(JSON.stringify(table))
	file.close()
