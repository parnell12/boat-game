# story_event.gd
extends Resource
class_name StoryEvent

@export var id: String
@export var display_name: String
@export var description: String

# Trigger: when does this fire?
@export var trigger_type: String = "time"   # "time", "condition", "chained"
@export var trigger_time: float = 0.0       # game-clock seconds/turns
@export var trigger_after_event: String = "" # id of prerequisite event
@export var repeatable: bool = false

# Objective (optional): does the player need to DO something?
@export var has_objective: bool = false
@export var objective_time_limit: float = 0.0
@export var objective_description: String = ""

var fired := false
var completed := false
