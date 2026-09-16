@tool
extends EditorScript
class_name ShipBodyImporter

@export var csv_path: String = "res://tables/ships/Imports/shipbodies.csv"
@export var output_folder: String = "C:/Users/peter/OneDrive/Documents/new-game-project/premade scenes/Ship bodies/Bodyresources/"

func _run() -> void:
	import_ship_bodies()

func _safe_load(path: String) -> Resource:
	if path == null or path.strip_edges() == "":
		return null
	if ResourceLoader.exists(path):
		return load(path)
	push_warning("Missing resource: %s" % path)
	return null

func import_ship_bodies():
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

	for row in rows:
		_process_body(row)

	print("Ship body import complete.")

func _process_body(row: Dictionary):
	if not row.has("name"):
		push_warning("Row missing 'name', skipping")
		return

	var name = row["name"]
	print("Generating ship body:", name)

	var body := ship_body_res.new()
	# Assign fields dynamically based on spreadsheet headings
	for key in row.keys():
		var value = row[key]
		
		if key == "name":
			continue

		# Try to load as resource if it looks like a path
		if value.ends_with(".png") or value.ends_with(".tres") or value.begins_with("res://"):
			body.set(key, _safe_load(value))
			continue

		# Try numeric conversion
		if value.is_valid_float():
			body.set(key, value.to_float())
			continue
		if value.is_valid_int():
			body.set(key, value.to_int())
			continue

		# Otherwise treat as string
		body.set(key, value)

	# Save resource
	print("saving")
	var out_path = "%s%s.tres" % [output_folder, name]
	var err = ResourceSaver.save(body,out_path)
	if err != OK:
		push_error("Failed to save %s: %s" % [out_path, err])
	else:
		print("Saved:", out_path)
