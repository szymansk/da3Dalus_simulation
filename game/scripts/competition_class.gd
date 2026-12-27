class_name CompetitionClass
extends RefCounted
## One class of the table that da3Dalus keeps: aero_kernel/evaluation/mission_classes.json, taken at commit 2f439ac1.

const TABLE := "res://competitions/mission_classes.json"

var id := ""
var task := {}
var launch := {}
var scoring := {}

var _limits := {}  # id -> limit


func _init(class_id: String) -> void:
	id = class_id
	for entry: Dictionary in JSON.parse_string(FileAccess.get_file_as_string(TABLE)).classes:
		if entry.id == class_id:
			task = entry.task
			launch = entry.launch
			scoring = entry.scoring
			for limit: Dictionary in entry.limits:
				_limits[limit.id] = limit


## Why the aircraft would not be admitted, empty if it is. The surface is that of the wing; the FAI also counts the tail.
func objection(aircraft: Dictionary) -> String:
	var values := {"surface-area": [aircraft.reference.area_m2 * 100.0, "Fläche", "dm²"], "mass": [aircraft.mass_kg, "Masse", "kg"],
			"wingspan": [aircraft.reference.span_m, "Spannweite", "m"], "loading": [aircraft.mass_kg * 10.0 / aircraft.reference.area_m2, "Flächenbelastung", "g/dm²"]}
	for name: String in values:
		var limit: Dictionary = _limits.get(name, {})
		if not limit.get("stated", false):
			continue
		var value: float = values[name][0]
		var most: float = limit.get("max", limit.get("value", INF))
		if value > most or (limit.comparator == "<" and value >= most):
			return "%s über %.0f %s" % [values[name][1], most, values[name][2]]
		if value < limit.get("min", 0.0):
			return "%s unter %.0f %s" % [values[name][1], limit.min, values[name][2]]
	return ""


## Heaviest ballast the class allows, in kg.
func largest_ballast(aircraft: Dictionary) -> float:
	var loading: Dictionary = _limits.loading
	var heaviest := minf(_limits.mass.value, (loading.get("max", loading.get("value", INF)) - 0.5) * aircraft.reference.area_m2 * 0.1)
	return maxf(0.0, heaviest - aircraft.mass_kg)
