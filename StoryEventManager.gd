# story_event_manager.gd (autoload)
extends Node

signal event_triggered(event: StoryEvent)
signal objective_started(event: StoryEvent)
signal objective_succeeded(event: StoryEvent)
signal objective_failed(event: StoryEvent)


var events: Array[StoryEvent] = []
var active_objectives: Dictionary = {}   # event_id -> { "event": StoryEvent, "elapsed": float, "check": Callable }
var completed_events: Dictionary = {}    # event_id -> true
var game_clock: float = 0.0

# story_event_manager.gd
var _watchers: Dictionary = {}     # fact key -> Array[StoryEvent]

var FleetManager: Node2D
var AI: Node
var DetectionManager: Node
var ShipSpawner: Node2D

func setup(fleet_manager: Node2D, ai: Node, detection_manager: Node, ship_spawner: Node2D) -> void:
	FleetManager = fleet_manager
	AI = ai
	DetectionManager = detection_manager
	ShipSpawner = ship_spawner
	game_clock = 0.0 

func register_event(path: String) -> void:
	var event: StoryEvent = load(path).duplicate(true)
	print("event registered", event)
	events.append(event)
	if event.trigger == null:
		return
	for key in event.trigger.depends_on():
		print("new key", key)
		if not _watchers.has(key):
			_watchers[key] = []
		_watchers[key].append(event)

func _ready() -> void:
	WorldState.fact_changed.connect(_on_fact_changed)
	var t := Timer.new()
	t.wait_time = 1.0
	t.autostart = true
	t.timeout.connect(func(): WorldState.set_fact("clock", game_clock))
	add_child(t)

func _on_fact_changed(key: String, _value) -> void:
	print("fact changed", key, _value)
	for event in _watchers.get(key, []):
		print(event, " checked")
		if event.fired and not event.repeatable:
			continue
		if event.trigger.is_met():
			print(event, " fired")
			_fire(event)

func _process(delta):
	game_clock += delta
	_update_objectives(delta)

func _fire(event: StoryEvent):
	event.fired = true
	event_triggered.emit(event)
	_run_effects(event)
	PopupManager.show_message(event.message_on_fire)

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
	WorldState.set_fact("event.%s.result" % event.id, "success" if success else "failed")
	PopupManager.show_message(event.message_on_success if success else event.message_on_failure)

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
