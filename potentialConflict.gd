class_name potentialConflict
extends TextureButton

var fleets = []
var ambushing: bool
var engagingTeam: int
var flagPosition: Vector2
var ongoingConflict: Node
var distance: float
var this_scene_manager

func _ready() -> void:
	connect("pressed", Callable(self, "_on_conflict_pressed"))
	this_scene_manager = get_tree().get_root().get_node("scene_manager")
	#check if any fleets have an attack order on any other fleets, 
		#if so:
			#if the engager is both, go into start battle
			#if the engager is ai, go into start battle
			#if the engager is player, check whether the ai has detected the engager
				#if not, then start battle
				#if yes, compare speeds and if the ai is faster, retreat the ai fleet

func _on_conflict_pressed() -> void:
	#assign the fastest player fleet to be the engager
	start_battle()

func start_battle():
	#Do a zoom into the battle location 
	#meanwhile, check the relative speeds of the fleets. fleets with a higher speed than the engager 
	if this_scene_manager:
		# Call load_battle and pass relevant data if needed
		this_scene_manager.loadBattle(fleets, "standard")
	else:
		push_warning("SceneManager node not found in tree!")
