class_name SlopeRace
extends RefCounted
## F3F contest: pilots, rounds and scores.

const RULES_FILE := "res://competitions/f3f.json"

var rules: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(RULES_FILE))
var pilots: Array[String] = []
var rounds := 4
var results: Array[Dictionary] = []  # per round: pilot -> {"time": s, or -1 for a flight that scores zero, "failure", "penalty"}


func _init(pilot_names: Array[String], round_count: int) -> void:
	pilots = pilot_names
	rounds = round_count


func record(round_index: int, pilot: String, time: float, failure := "", penalty := 0) -> void:
	while results.size() <= round_index:
		results.append({})
	results[round_index][pilot] = {"time": time if failure == "" else -1.0, "failure": failure, "penalty": penalty}


func is_round_complete(round_index: int) -> bool:
	return round_index < results.size() and results[round_index].size() == pilots.size()


func complete_rounds() -> int:
	return range(results.size()).filter(is_round_complete).size()


## 1000 points for the fastest, the others in proportion: 1000 Tw / Ti.
func points(round_index: int, pilot: String) -> float:
	if round_index >= results.size() or not results[round_index].has(pilot):
		return 0.0
	var time: float = results[round_index][pilot].time
	if time <= 0.0:
		return 0.0
	var fastest := time
	for other: Dictionary in results[round_index].values():
		if other.time > 0.0:
			fastest = minf(fastest, other.time)
	return rules.scoring.winner_points * fastest / time


func discards() -> int:
	var count := complete_rounds()
	return 0 if count < int(rules.rounds.fewest_valid) else 2 if count > int(rules.rounds.two_discards_above) else 1


## Sorted by total. The lowest rounds are discarded, penalties stay.
func standings() -> Array[Dictionary]:
	var table: Array[Dictionary] = []
	for pilot in pilots:
		var scores: Array[float] = []
		var penalty := 0
		for index in results.size():
			if is_round_complete(index):
				scores.append(points(index, pilot))
				penalty += int(results[index][pilot].penalty)
		var counted := scores.duplicate()
		counted.sort()
		counted = counted.slice(discards())
		table.append({"pilot": pilot, "scores": scores, "penalty": penalty, "total": counted.reduce(func(sum: float, score: float) -> float: return sum + score, 0.0) - penalty})
	table.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a.total > b.total)
	return table


## Why the aircraft would not be admitted, empty if it is.
func objection(aircraft: Dictionary) -> String:
	var area_dm2: float = aircraft.reference.area_m2 * 100.0
	var limits: Dictionary = rules.model
	if aircraft.mass_kg > limits.largest_mass_kg:
		return "schwerer als %.0f kg" % limits.largest_mass_kg
	if area_dm2 > limits.largest_area_dm2:
		return "Fläche über %.0f dm²" % limits.largest_area_dm2
	if aircraft.mass_kg * 1000.0 / area_dm2 >= limits.loading_below_g_dm2:
		return "Flächenbelastung nicht unter %.0f g/dm²" % limits.loading_below_g_dm2
	return ""


## Heaviest ballast the class allows, in kg.
func largest_ballast(aircraft: Dictionary) -> float:
	var limits: Dictionary = rules.model
	var heaviest := minf(limits.largest_mass_kg, (limits.loading_below_g_dm2 - 0.5) * aircraft.reference.area_m2 * 0.1)
	return maxf(0.0, heaviest - aircraft.mass_kg)


## What a computer pilot carries, and what the menu suggests: enough to fly well faster than the wind.
func sensible_ballast(aircraft: Dictionary, wind_speed: float) -> float:
	var wanted_cruise := 1.25 * wind_speed + 1.0
	var wanted_mass: float = aircraft.mass_kg * pow(wanted_cruise / aircraft.cruise_speed_m_s, 2.0)
	var has_ailerons := (aircraft.strips as Array).any(func(strip: Dictionary) -> bool: return strip.mix.get("aileron", 0.0) != 0.0)
	return clampf(wanted_mass - aircraft.mass_kg, 0.0, minf(largest_ballast(aircraft), aircraft.mass_kg * (1.0 if has_ailerons else 0.4)))


## The same aircraft with ballast at its centre of gravity.
static func with_ballast(aircraft: Dictionary, ballast_kg: float) -> Dictionary:
	var loaded := aircraft.duplicate()
	loaded.mass_kg = aircraft.mass_kg + ballast_kg
	loaded.cruise_speed_m_s = aircraft.cruise_speed_m_s * sqrt(loaded.mass_kg / aircraft.mass_kg)
	return loaded
