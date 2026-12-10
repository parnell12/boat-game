extends Merchant_Port

@onready var mil_dock:dockyard = $"Military Dockyard"
@export var defences_radius = 30.0

func _ready():
	super()	
	var region := NavigationRegion2D.new()
	region.navigation_polygon = make_circle_polygon(500)
	region.navigation_layers = 1
	region.travel_cost = 5.0   # Higher = avoided unless necessary
	add_child(region)
	ThreatZoneManager.add_zone(global_position, defences_radius, 0.3)
	
func _draw():
	draw_circle(Vector2.ZERO, defences_radius, Color(1,0,0,0.5), 3.0)

func make_circle_polygon(radius: float, segments := 32) -> NavigationPolygon:
	var poly := NavigationPolygon.new()
	var pts := PackedVector2Array()
	for i in segments:
		var ang = TAU * i / segments
		pts.append(Vector2(cos(ang), sin(ang)) * radius)
	poly.add_outline(pts)
	poly.make_polygons_from_outlines()
	return poly
