extends RefCounted

const UNLOCK_DAY := 2
const NEUTRAL := 50.0
const DIMENSIONS := ["price", "speed", "quality", "taste"]
const DECLINE_WEIGHT := 0.22
const FULL_SAMPLE := 6.0

var groups: Dictionary = {}
var member_groups: Dictionary = {}
var rare_groups: Dictionary = {}
var growth_curve: Array

func _init(definitions: Array, growth: Array) -> void:
	growth_curve = growth
	for group in definitions:
		groups[group.id] = group
		for type in group.members:
			member_groups[type] = group.id
		for type in group.rare_guests:
			rare_groups[type] = group.id

func menu_candidates(group_id: String, menu: Array, recipes: Dictionary) -> Array:
	if not groups.has(group_id): return menu
	var group: Dictionary = groups[group_id]
	var affordable = menu.filter(func(id): return price_fits(group, int(recipes[id].base_value)))
	if affordable.is_empty(): affordable = menu
	var preferred = affordable.filter(func(id): return id in group.favorite_dishes)
	return affordable if preferred.is_empty() else preferred

static func price_fits(group: Dictionary, price: int) -> bool:
	return price >= int(group.budget_min) and price <= int(group.budget_max)

func overall(group_id: String, records: Dictionary) -> float:
	var scores: Dictionary = records.get(group_id, {}).get("scores", {})
	var weights: Dictionary = groups[group_id].weights
	var total := 0.0
	var weight_sum := 0.0
	for dimension in DIMENSIONS:
		var weight = float(weights[dimension])
		total += float(scores.get(dimension, NEUTRAL)) * weight
		weight_sum += weight
	return total / weight_sum

func arrival_multiplier(group_id: String, records: Dictionary) -> float:
	return 0.5 + overall(group_id, records) / 100.0

func scale_visits(visits: Array, records: Dictionary, rng: RandomNumberGenerator) -> Array:
	if records.is_empty(): return visits
	var multipliers: Dictionary = {}
	for group_id in groups:
		multipliers[group_id] = arrival_multiplier(group_id, records)
	var batches: Dictionary = {}
	var scaled: Array = []
	for visit in visits:
		var type = str(visit[0])
		var group_id = str(rare_groups.get(type, member_groups.get(type, "")))
		var multiplier = float(multipliers.get(group_id, 1.0))
		if is_equal_approx(multiplier, 1.0):
			scaled.append(visit)
			continue
		# A group arrives together. Round visit counts, keeping each table size intact.
		var key = "rare/%s" % type if rare_groups.has(type) else "%s/%d" % [group_id, visit.size()]
		if not batches.has(key): batches[key] = {"multiplier": multiplier, "visits": []}
		batches[key].visits.append(visit)
	for batch in batches.values():
		var pool: Array = batch.visits
		var expected = pool.size() * float(batch.multiplier)
		var count = floori(expected)
		if rng.randf() < expected - count: count += 1
		for index in range(count):
			scaled.append(pool[index % pool.size()])
	return scaled

func _growth_rate(day: int) -> float:
	var rate = float(growth_curve[0].rate)
	for stage in growth_curve:
		if day < int(stage.from_day): break
		rate = float(stage.rate)
	return rate

func settle(arrivals: Array, customers: Dictionary, recipes: Dictionary, tick_ms: int, previous: Dictionary, day: int) -> Dictionary:
	var records: Dictionary = {}
	for group_id in groups:
		records[group_id] = {
			"scores": {},
			"samples": {
				"price": {"hits": 0, "total": 0, "above": 0},
				"speed": {"hits": 0, "total": 0},
				"quality": {"hits": 0, "total": 0},
				"taste": {"hits": 0, "total": 0},
			},
		}
	for arrival in arrivals:
		var group_id = str(member_groups.get(arrival.type, ""))
		if group_id.is_empty(): continue
		var group: Dictionary = groups[group_id]
		var samples: Dictionary = records[group_id].samples
		samples.speed.total += 1
		var customer: Dictionary = customers.get(arrival.id, {})
		if not customer.has("served_tick"): continue
		var seconds = (int(customer.served_tick) - int(customer.arrival_tick)) * tick_ms / 1000.0
		if seconds <= float(group.service_seconds): samples.speed.hits += 1
		var price = int(recipes[customer.recipe].base_value)
		samples.price.total += 1
		if price_fits(group, price): samples.price.hits += 1
		if price > int(group.budget_max): samples.price.above += 1
		samples.quality.total += 1
		if float(customer.served_quality) + 0.000001 >= float(group.quality_target):
			samples.quality.hits += 1
		if not group.favorite_dishes.is_empty():
			samples.taste.total += 1
			if customer.recipe in group.favorite_dishes: samples.taste.hits += 1
	var growth_rate = _growth_rate(day)
	for group_id in groups:
		var record: Dictionary = records[group_id]
		var prior: Dictionary = previous.get(group_id, {}).get("scores", {})
		for dimension in DIMENSIONS:
			var score = float(prior.get(dimension, NEUTRAL))
			var sample: Dictionary = record.samples[dimension]
			if int(sample.total) > 0:
				var hit_rate = 100.0 * int(sample.hits) / int(sample.total)
				var weight = growth_rate if hit_rate > score else DECLINE_WEIGHT
				score = lerpf(score, hit_rate, weight * minf(1.0, int(sample.total) / FULL_SAMPLE))
			record.scores[dimension] = score
	return records

func records_valid(records: Variant) -> bool:
	if not records is Dictionary or records.size() != groups.size(): return false
	for group_id in groups:
		var entry = records.get(group_id)
		if not entry is Dictionary or not entry.get("scores") is Dictionary or not entry.get("samples") is Dictionary:
			return false
		for dimension in DIMENSIONS:
			var score = entry.scores.get(dimension)
			var sample = entry.samples.get(dimension)
			if not (score is float or score is int) or not is_finite(float(score)) or score < 0 or score > 100:
				return false
			if not sample is Dictionary or not _whole_count(sample.get("hits")) or not _whole_count(sample.get("total")) or sample.hits > sample.total:
				return false
		var price = entry.samples.price
		if not _whole_count(price.get("above")) or price.above + price.hits > price.total:
			return false
	return true

static func _whole_count(value: Variant) -> bool:
	return (value is int or value is float) and is_finite(float(value)) and value >= 0 and floorf(float(value)) == float(value)
