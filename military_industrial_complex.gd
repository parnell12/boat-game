extends Node
class_name military_industrial_complex

## Handles per-team tech trees (one tree per manufacturer): unlocking
## existing component resources, applying stat modifiers on top of them
## without touching the shared/authored resource, and combining unlocked
## components into ShipTemplate resources ready for spawning.
##
## Companion resource classes: tech_node.gd (a single upgrade),
## ship_template.gd (the constructed result).

signal tech_unlocked(team: int, manufacturer: String, tech_id: String)
signal tech_unlock_failed(team: int, tech_id: String, reason: String)
signal ship_template_created(team: int, template: ShipCharacteristics)

# Assign ManufacturerTechTree resources here in the Inspector — one per
# manufacturer. Unpacked into manufacturer_trees (String -> Array[TechNode])
# below at _ready(), which is what the rest of this script actually uses.
@export var manufacturer_tree_resources: Array[ManufacturerTechTree] = []

@export var starting_research_points: int = 111

# manufacturer name -> Array[TechNode]. Built from manufacturer_tree_resources;
# don't edit directly unless you're loading trees dynamically (e.g. from a
# folder of .tres files at runtime) instead of via the Inspector array above.
var manufacturer_trees: Dictionary = {}

# Per-team state
var research_points := {}          # team -> int
var unlocked_tech_ids := {}        # team -> { tech_id: true }
var unlocked_resources := {}       # team -> { tech_id: Resource }   (post-modifier result)


func _ready() -> void:
	_rebuild_manufacturer_trees()
	init_team(1,150)

func _rebuild_manufacturer_trees() -> void:
	manufacturer_trees.clear()
	for tree in manufacturer_tree_resources:
		manufacturer_trees[tree.manufacturer_name] = tree.nodes
		print(tree.manufacturer_name)
	print(manufacturer_trees)


func init_team(team: int, points := starting_research_points) -> void:
	research_points[team] = points
	unlocked_tech_ids[team] = {}
	unlocked_resources[team] = {}

func add_research_points(team: int, amount: int) -> void:
	research_points[team] = research_points.get(team, 0) + amount
# ---------------------------------------------------------
# Lookup
# ---------------------------------------------------------

func get_tech_node(manufacturer: String, tech_id: String) -> TechNode:
	for node in manufacturer_trees.get(manufacturer, []):
		if node.id == tech_id:
			return node
	return null

# Every node across every manufacturer the player can currently act on in
# the UI: already unlocked, or all prerequisites already met (shown as
# "available next"). Locked-and-not-yet-reachable nodes are omitted so the
# caller can render them greyed out / hidden as they prefer.
func get_visible_nodes(team: int) -> Array[TechNode]:
	var visible: Array[TechNode] = []
	var team_unlocked = unlocked_tech_ids.get(team, {})
	for manufacturer in manufacturer_trees.keys():
		for node in manufacturer_trees[manufacturer]:
			if team_unlocked.has(node.id):
				visible.append(node)
				continue
			var prereqs_met = true
			for prereq in node.prerequisites:
				if not team_unlocked.has(prereq):
					prereqs_met = false
					break
			if prereqs_met:
				visible.append(node)
	return visible


# ---------------------------------------------------------
# Unlocking
# ---------------------------------------------------------

func can_unlock(team: int, tech_id: String) -> bool:
	var node = _find_node_anywhere(tech_id)
	if node == null:
		print("node not found")
		return false
	if unlocked_tech_ids.get(team, {}).has(tech_id):
		print("already unlocked")
		return false
	if research_points.get(team, 0) < node.cost:
		print("not enough points", research_points.get(team, 0), "/", node.cost )
		return false
	for prereq in node.prerequisites:
		if not unlocked_tech_ids.get(team, {}).has(prereq):
			print("missing preqs")
			return false
	return true

func unlock_tech(team: int, tech_id: String) -> bool:
	var node = _find_node_anywhere(tech_id)
	if node == null:
		tech_unlock_failed.emit(team, tech_id, "not_found")
		return false
	if not can_unlock(team, tech_id):
		tech_unlock_failed.emit(team, tech_id, "requirements_not_met")
		return false

	research_points[team] -= node.cost
	unlocked_tech_ids[team][tech_id] = true

	var result_resource = node.base_resource
	if node.base_resource != null and node.modifiers.size() > 0:
		result_resource = _apply_modifiers(node.base_resource, node.modifiers, node.modifier_mode)
	unlocked_resources[team][tech_id] = result_resource

	tech_unlocked.emit(team, node.manufacturer, tech_id)
	return true

func _find_node_anywhere(tech_id: String) -> TechNode:
	for manufacturer in manufacturer_trees.keys():
		var node = get_tech_node(manufacturer, tech_id)
		if node:
			return node
	return null

# Duplicates base_resource and applies modifiers on top, rather than
# mutating the shared authored resource (so the same base gun/hull/shell
# can back multiple differently-modified unlocks, and unlocking for one
# team never leaks into another team's copy).
func _apply_modifiers(base_resource: Resource, modifiers: Dictionary, mode: String) -> Resource:
	var new_resource = base_resource.duplicate(true)
	for property in modifiers.keys():
		if not property in new_resource:
			push_warning("TechManager: modifier property '%s' not found on %s" % [property, new_resource])
			continue
		var change = modifiers[property]
		match mode:
			"add":
				new_resource.set(property, new_resource.get(property) + change)
			"multiply":
				new_resource.set(property, new_resource.get(property) * change)
			"override":
				new_resource.set(property, change)
			_:
				new_resource.set(property, change)
	return new_resource


# ---------------------------------------------------------
# Querying unlocked components (for building tech tree / ship designer UI)
# ---------------------------------------------------------

func get_unlocked_resource(team: int, tech_id: String) -> Resource:
	return unlocked_resources.get(team, {}).get(tech_id, null)

# All unlocked components of one category, e.g. "hull", "gun", "shell" -
# feed this straight into a ship designer's dropdown/list for that slot.
func get_available_components(team: int, category: String) -> Array:
	var results := []
	var team_unlocked = unlocked_tech_ids.get(team, {})
	for manufacturer in manufacturer_trees.keys():
		for node in manufacturer_trees[manufacturer]:
			if node.category == category and team_unlocked.has(node.id):
				results.append(unlocked_resources[team][node.id])
	return results


# ---------------------------------------------------------
# Ship template construction
# ---------------------------------------------------------

# component_ids: { slot_name: tech_id }, e.g.
#   { "hull": "vickers_hull_light_1", "main_guns": "krupp_gun_15cm",
#     "shells": "krupp_shell_ap_2" }
# Slot names must match ShipTemplate's exported properties (see
# ship_template.gd / get_slot_names()). Missing/locked components abort
# construction and return null rather than a half-built template.
func construct_ship_template(team: int, template_name: String, shipClass: String, component_ids: Dictionary) -> ShipCharacteristics:
	var template := ShipCharacteristics.new()
	template.template_name = template_name
	template.shipClass = shipClass

	for slot in component_ids.keys():
		if not slot in template:
			push_warning("TechManager: ShipTemplate has no slot '%s'" % slot)
			return null

		var tech_id = component_ids[slot]
		var resource = get_unlocked_resource(team, tech_id)
		if resource == null:
			push_warning("TechManager: component '%s' for slot '%s' is locked or missing" % [tech_id, slot])
			return null

		template.set(slot, resource)

	ship_template_created.emit(team, template)
	return template
