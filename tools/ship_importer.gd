@tool
extends EditorScript
class_name ShipImporter

@export var csv_path: String = "res://tables/ships/Imports/ship_hardpoints.csv"
@export var output_folder: String = "res://premade scenes/Premade_ships/Royal Navy/"
var turretTemplate =preload("res://premade scenes/turret.tscn")


func _run() -> void:
	import_ships()
# Utility to load a resource or return null
func _safe_load(path: String) -> Resource:
	if path == null or path.strip_edges() == "":
		return null
	if ResourceLoader.exists(path):
		return load(path)
	push_warning("Missing resource: %s" % path)
	return null

func import_ships():
	var file := FileAccess.open(csv_path, FileAccess.READ)
	if file == null:
		push_error("Cannot open CSV at %s" % csv_path)
		return

	var lines = file.get_as_text().split("\n")
	if lines.size() < 2:
		push_error("CSV is empty or missing header")
		return

	var header = lines[0].split(",")
	var rows = []

	for i in range(1, lines.size()):
		var line = lines[i].strip_edges()
		if line == "":
			continue
		var cols = line.split(",")
		if cols.size() != header.size():
			push_warning("Skipping malformed row %d" % i)
			continue

		var row = {}
		for j in range(header.size()):
			row[header[j]] = cols[j]
		rows.append(row)

	# Group rows by ship_name
	var ships := {}
	for row in rows:
		var name = row["ship_name"]
		if not ships.has(name):
			ships[name] = []
		ships[name].append(row)

	# Process each ship
	for ship_name in ships.keys():
		_process_ship(ship_name, ships[ship_name])

	print("Ship import complete.")

func _process_ship(ship_name: String, rows: Array):
	print("Generating ship:", ship_name)

	var ship_res := ShipCharacteristics.new()

	# Body resource
	var body_path = rows[0]["ship_body_resource"]
	ship_res.body = _safe_load(body_path)
	if ship_res.body is submarine_body_res:
		ship_res.shipType = "SS"

	# Extract ship class from body path
	var ship_class := _extract_folder(body_path, "Bodyresources")

	# Extract nation from first gun resource found
	var nation = "Unknown"
	for row in rows:
		for key in ["gun_resource_1", "gun_resource_2", "gun_resource_3", "gun_resource_4"]:
			if row.has(key) and row[key] != "":
				nation = _extract_folder(row[key], "GunResources")
				break
		if nation != "Unknown":
			break

	ship_res.name = ship_name
	ship_res.shipType = ship_class.left(len(ship_class)-1)   
	ship_res.team = 0 if nation == "Regia Marina" else 1     

	ship_res.gunTurrets = []
	ship_res.aaguns = []
	ship_res.torpedoTubes = []
	ship_res.startingPlanes = []

	for row in rows:
		var type = row["type"].to_lower()

		match type:
			"turret":
				var turret = _build_turret(row)
				if turret:
					print(turret, ship_name)
					ship_res.gunTurrets.append(turret)
			"aa":
				var aa = _build_aa(row)
				if aa:
					ship_res.aaguns.append(aa)

			"torpedo":
				var torp = _build_torpedo(row)
				if torp:
					ship_res.torpedoTubes.append(torp)

			"plane":
				var plane = _build_plane(row)
				if plane:
					ship_res.startingPlanes.append(plane)
			
			"depthcharge":
				var dc = _build_depth_charge(row)
				if dc:
					ship_res.depthCharges.append(dc)

	# Save the resource
	var base = "res://premade scenes/Premade_ships"
	var out_dir = "%s/%s/%s" % [base, nation, ship_class]

	# Ensure directories exist
	DirAccess.make_dir_recursive_absolute(out_dir)

	# Save resource
	var out_path = "%s/%s.tres" % [out_dir, ship_name]
	ResourceSaver.save(ship_res, out_path)
	print("Saved:", out_path)



# ---------------------------------------------------------
# BUILDERS FOR EACH RESOURCE TYPE
# ---------------------------------------------------------

func _build_turret(row: Dictionary) -> Resource:
	var turret := gun_turret_res.new()

	turret.position = Vector2(row["pos_x"].to_float(), row["pos_y"].to_float())
	turret.min_rotation = row["min_rot"].to_int()
	turret.max_rotation = row["max_rot"].to_int()
	turret.rotationChangeSpeed = 10.0  # default or add a column later

	# Load guns
	var guns:Array[Gun_resource] = []
	for key in ["gun_resource_1", "gun_resource_2", "gun_resource_3", "gun_resource_4"]:
		var path = row.get(key, "")
		var gun = _safe_load(path)
		print(key)
		if gun:
			print(gun)
			guns.append(gun)
	print(guns)
	turret.guns = guns
	

	# Template can be added later as a column
	turret.template = turretTemplate
	return turret


func _build_aa(row: Dictionary) -> Resource:
	var aa := aa_gun_resource.new()
	aa.template = null
	aa.effective_range = 0
	aa.max_range = 0
	aa.rate_of_fire = 0
	aa.damage = 0
	aa.accuracy = 0
	aa.shell = null

	var aa_res = _safe_load(row["aa_resource"])
	if aa_res:
		aa = aa_res.duplicate(true)

	aa.position = Vector2(row["pos_x"].to_float(), row["pos_y"].to_float())
	return aa


func _build_torpedo(row: Dictionary) -> Resource:
	var torp := torpedo_tube_res.new()
	var torp_res = _safe_load(row["torpedo_resource"])
	if torp_res:
		torp = torp_res.duplicate(true)

	torp.position = Vector2(row["pos_x"].to_float(), row["pos_y"].to_float())
	return torp


func _build_plane(row: Dictionary) -> Resource:
	var squad := squadron_res.new()
	var plane_res = _safe_load(row["plane_resource"])
	if plane_res:
		squad = plane_res.duplicate(true)

	squad.position = Vector2(row["pos_x"].to_float(), row["pos_y"].to_float())
	return squad

func _build_depth_charge(row: Dictionary) -> Resource:
	var dc := depthcharge_launcher_res.new()

	var dc_res = _safe_load(row["depthcharge_resource"])
	if dc_res:
		dc = dc_res.duplicate(true)

	dc.position = Vector2(row["pos_x"].to_float(), row["pos_y"].to_float())
	return dc


func _extract_folder(path: String, parent_folder: String) -> String:
	# Example: parent_folder = "Bodyresources" or "GunResources"
	var parts = path.split("/")
	for i in range(parts.size()):
		if parts[i] == parent_folder and i + 1 < parts.size():
			return parts[i + 1]  # the folder immediately inside
	return "Unknown"
