extends Resource
class_name TechNode

## A single unlockable node in a manufacturer's tech tree.
## Author these as individual .tres files, one per upgrade
## (e.g. "krupp_15cm_shell.tres", "vickers_mk3_hull.tres").

@export var id: String                     # unique across ALL manufacturers, e.g. "krupp_shell_ap_2"
@export var display_name: String
@export var manufacturer: String            # e.g. "Krupp", "Vickers", "Ansaldo"
@export var description: String = ""

@export var prerequisites: Array[String] = []   # tech ids that must already be unlocked
@export var cost: int = 100

# What this node unlocks. category is used for UI grouping and for
# construct_ship_template() slot matching (see tech_manager.gd).
@export_enum("hull", "gun", "shell", "torpedo", "aircraft", "radar", "sonar", "engine", "misc")
var category: String = "misc"

# The resource this node is based on. If modifiers is empty, unlocking
# this node just makes base_resource itself available. If modifiers is
# populated, unlocking produces a duplicated + modified variant instead
# (base_resource is never mutated).
@export var base_resource: Resource

# property_name -> value. Interpreted according to modifier_mode.
@export var modifiers: Dictionary = {}
@export_enum("add", "multiply", "override") var modifier_mode: String = "add"

# For drawing the tree in the tech UI.
@export var tree_position: Vector2 = Vector2.ZERO
