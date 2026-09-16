# story_event_manager.gd (autoload)
extends Node

signal event_triggered(event: StoryEvent)
signal objective_started(event: StoryEvent)
signal objective_succeeded(event: StoryEvent)
signal objective_failed(event: StoryEvent)

@export var FleetManager: Node2D
@export var DetectionManager: Node
@export var AI: Node

var events: Array[StoryEvent] = []
var active_objectives: Dictionary = {}   # event_id -> { "event": StoryEvent, "elapsed": float, "check": Callable }
var completed_events: Dictionary = {}    # event_id -> true
var game_clock: float = 0.0

func _process(delta):
	game_clock += delta
	_check_triggers()
	_update_objectives(delta)

func _check_triggers():
	for event in events:
		if event.fired and not event.repeatable:
			continue
		match event.trigger_type:
			"time":
				if game_clock >= event.trigger_time:
					_fire(event)
			"chained":
				if completed_events.has(event.trigger_after_event):
					_fire(event)
			"condition":
				if event._evaluate_condition():
					_fire(event)

func _fire(event: StoryEvent):
	event.fired = true
	event_triggered.emit(event)
	_run_effects(event)

func _run_effects(event: StoryEvent):
	event._on_fire(self)
	if event.has_objective:
		active_objectives[event.id] = {
			"event": event,
			"elapsed": 0.0
		}
		objective_started.emit(event)
		
func complete_objective(event: StoryEvent, success: bool):
	active_objectives.erase(event.id)
	completed_events[event.id] = success
	if event is PortRaidEvent and event.raid_fleet:
		AI.release_fleet(event.raid_fleet)
		OrderDispatcher.dispatch(event.raid_fleet, OrderFactory.repair(AI.myPorts))  # send it home
	if success:
		objective_succeeded.emit(event)
	else:
		objective_failed.emit(event)

func _update_objectives(delta: float):
	var to_resolve := []
	for id in active_objectives.keys():
		var entry = active_objectives[id]
		entry["elapsed"] += delta
		var event: StoryEvent = entry["event"]
		var result = event._on_tick(self, entry["elapsed"], delta)
		if result != -1:
			to_resolve.append([event, result == 1])
	for pair in to_resolve:
		complete_objective(pair[0], pair[1])


func get_elapsed(event: StoryEvent) -> float:
	if active_objectives.has(event.id):
		return active_objectives[event.id]["elapsed"]
	return 0.0
