class_name SlopeRace
extends ContestScores
## F3F: the time over the course counts, less is better.

const RULES_FILE := "res://competitions/f3f.json"

var rules: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(RULES_FILE))


## 1000 points for the fastest, the others in proportion: 1000 Tw / Ti.
func _points_for(own: float, valid: Array) -> float:
	return rules.scoring.winner_points * valid.min() / own


func discards() -> int:
	var count := complete_rounds()
	return 0 if count < int(rules.rounds.fewest_valid) else 2 if count > int(rules.rounds.two_discards_above) else 1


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
