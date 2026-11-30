extends RefCounted

const Grid = preload("res://scripts/core/layout.gd")
const Rules = preload("res://scripts/core/rules.gd")
const Story = preload("res://scripts/core/courtyard_story.gd")

var config: Dictionary
var chapter_days: int
var story: Story
var records: Dictionary = {}
var closed_slots: Dictionary = {}
var live: Dictionary = {}
var table_rooms: Dictionary = {}
var room_tables: Dictionary = {}
var clear_at: Dictionary = {}
var walk_in_periods: Array = []

func _init(chapter: Dictionary) -> void:
	config = chapter.get("reservations", {})
	chapter_days = int(chapter.get("chapter_days", 0))
	story = Story.new(config.get("story", {}), chapter_days)

func enabled() -> bool:
	return not config.is_empty()

func rooms() -> Array:
	return config.get("rooms", [])

func slots() -> Array:
	return config.get("slots", [])

func _item(items: Array, id: String) -> Dictionary:
	for item in items:
		if item.id == id: return item
	return {}

func room_for(id: String) -> Dictionary:
	return _item(rooms(), id)

func slot_for(id: String) -> Dictionary:
	return _item(slots(), id)

func latest_date(today: int) -> int:
	return mini(chapter_days, today + int(config.advance_days))

func daily_limit(date: int) -> int:
	return 1 if date < int(config.second_booking_day) else 2

func offers_on(date: int, today := -1) -> Array:
	var offers = story.offers_on(date if today < 0 else today, date)
	for offer in config.get("offers", []):
		if date >= int(offer.from_day):
			offers.append(offer.merged({"key": "%d/%s" % [date, offer.id]}))
	return offers

func offer_for(key: String, saved_story: Dictionary = {}) -> Dictionary:
	if Story.is_story_key(key): return story.offer_for(key, saved_story)
	var parts = key.split("/")
	if parts.size() != 2 or not parts[0].is_valid_int(): return {}
	var date = int(parts[0])
	var offer = _item(config.get("offers", []), parts[1])
	if offer.is_empty() or date < int(offer.from_day) or date > chapter_days or key != "%d/%s" % [date, offer.id]:
		return {}
	return offer

func orders_on(date: int, draft: Array = [], replacing: Array = []) -> Array:
	var scheduled = records.values().filter(func(order): return int(order.day) == date and order.state == "confirmed" and order.key not in replacing)
	scheduled.append_array(draft.filter(func(order): return int(order.day) == date))
	return scheduled

func booked_slot(date: int, room_id: String, slot_id: String) -> Dictionary:
	for order in orders_on(date):
		if order.room == room_id and order.slot == slot_id: return order
	return {}

func room_open(layout: Dictionary, room: Dictionary) -> bool:
	return not room.has("plot") or room.plot in layout.unlocked_plots

func table_room_type(table: String) -> String:
	return str(room_for(str(table_rooms.get(table, ""))).get("type", ""))

func room_matches(offer: Dictionary, room: Dictionary) -> bool:
	return int(room.capacity) == int(offer.size) and (room.type == offer.room_type or room.type in offer.get("other_room_types", []))

func _table_in_room(table: Dictionary, room: Dictionary) -> bool:
	return Grid.bounds_rect(room.bounds).encloses(Grid.footprint(table))

func room_table(layout: Dictionary, room: Dictionary) -> String:
	if not room_open(layout, room): return ""
	var area = Grid.bounds_rect(room.bounds)
	for table in Grid.facilities(layout, "table"):
		if Grid.table_size(table) != int(room.capacity) or not _table_in_room(table, room): continue
		if Grid.interaction_cells(table).all(func(cell): return area.has_point(cell)):
			return str(table.id)
	return ""

func room_issue(layout: Dictionary, room: Dictionary) -> String:
	if not room_open(layout, room): return "包间尚未开放"
	if room_table(layout, room).is_empty():
		return "需在包间内放置可用%s" % Grid.table_label(int(room.capacity))
	return ""

func conflicts(sim, date := 0) -> Array:
	var issues = []
	var orders = orders_on(date) if date > 0 else records.values()
	for order in orders:
		if order.state != "confirmed": continue
		var room = room_for(str(order.room))
		var issue = room_issue(sim.layout, room)
		if not issue.is_empty():
			var caption = "预约冲突 · 第 %d 天 %s %s，%s" % [int(order.day), room.name, slot_for(str(order.slot)).name, issue]
			issues.append({"day": int(order.day), "message": caption})
	issues.sort_custom(func(a, b): return a.day < b.day)
	return issues

func opening_errors(sim) -> Array:
	return conflicts(sim, sim.day).map(func(issue): return issue.message)

func main_choices(sim, key: String) -> Array:
	var offer = offer_for(key)
	if offer.is_empty(): return []
	var accepted = offer.get("recipes", [])
	return sim.menu.filter(func(id): return sim.recipes[id].get("course", "main") != "dessert" and (accepted.is_empty() or id in accepted))

func _main_for(sim, key: String, requested: String) -> String:
	if not requested.is_empty(): return requested
	var previous = str(records.get(key, {}).get("recipe", ""))
	if not previous.is_empty(): return previous
	var choices = main_choices(sim, key)
	return "" if choices.is_empty() else str(choices[0])

func locked_orders(recipe: String) -> Array:
	return records.values().filter(func(order): return order.state == "confirmed" and order.recipe == recipe)

func lock_issue(recipe: String, recipe_name: String) -> String:
	var locked = locked_orders(recipe)
	if locked.is_empty(): return ""
	return "%s 已约给第 %d 天的%s。请先换预约主菜、改约或撤单。" % [recipe_name, int(locked[0].day), offer_for(str(locked[0].key)).name]

func contract_tables(key: String) -> Array:
	var parent = Story.parent_key(key)
	var offer = story.offer_for(parent)
	if int(offer.get("tables", 0)) != 2: return []
	var first = records.get(Story.part_key(parent, 0, 2), {})
	var second = records.get(Story.part_key(parent, 1, 2), {})
	return [] if first.is_empty() or second.is_empty() else [first, second]

func editable_contract_keys(key: String) -> Array:
	var tables = contract_tables(key)
	if tables.size() != 2 or not tables.all(func(row): return row.state == "confirmed"): return []
	return tables.map(func(row): return row.key)

func plan_issue(sim, key: String, date: int, room_id: String, slot_id: String, recipe := "", draft: Array = [], replacing: Array = []) -> String:
	if not enabled() or sim.phase != "NIGHT": return "开店前才能安排预约"
	var offer = offer_for(key)
	var existing = records.get(key, {})
	if offer.is_empty() or (not existing.is_empty() and existing.state != "confirmed"):
		return "这张预约已结束"
	if Story.is_story_key(key):
		var constraint = story.plan_issue(key, sim.day, date, slot_id, not existing.is_empty() or not replacing.is_empty())
		if not constraint.is_empty(): return constraint
	elif existing.is_empty():
		var quote_date = int(key.get_slice("/", 0))
		if quote_date < sim.day: return "预约报价已过期"
		if quote_date > latest_date(sim.day): return "报价尚未开放"
	if date < maxi(sim.day, int(offer.from_day)) or date > latest_date(sim.day):
		return "请选择可预约日期"
	var room = room_for(room_id)
	if room.is_empty() or slot_for(slot_id).is_empty(): return "请选择房间和场次"
	if date < int(room.get("from_day", 1)): return "这间房尚未开放预约"
	if not room_matches(offer, room): return "房型或人数不符"
	var issue = room_issue(sim.layout, room)
	if not issue.is_empty(): return issue
	var occupied = 0
	for order in orders_on(date, draft, replacing):
		if order.key == key: continue
		if order.room == room_id and order.slot == slot_id: return "同一包间的这个场次已有预约"
		occupied += 1
	if occupied >= daily_limit(date): return "第 %d 天的预约名额已满" % date
	if _main_for(sim, key, recipe) not in main_choices(sim, key): return "请选择这张预约接受的上架主菜"
	return ""

func _new_order(sim, key: String, date: int, room: String, slot: String, recipe: String) -> Dictionary:
	return {"key": key, "day": date, "room": room, "slot": slot, "state": "confirmed",
		"recipe": _main_for(sim, key, recipe), "terms": offer_for(key).terms.duplicate(true)}

func plan(sim, key: String, date: int, room_id: String, slot_id: String, recipe := "") -> Dictionary:
	var issue = plan_issue(sim, key, date, room_id, slot_id, recipe)
	if not issue.is_empty(): return {"ok": false, "error": issue}
	var next = _new_order(sim, key, date, room_id, slot_id, recipe)
	var offer = offer_for(key)
	var editing = records.has(key)
	var count = int(offer.get("tables", 1))
	if count > 1:
		if not editing: return {"ok": false, "error": "请一起确认两桌"}
		var tables = contract_tables(key).map(func(row): return next if row.key == key else row)
		issue = story.schedule_issue(offer, tables)
		if not issue.is_empty(): return {"ok": false, "error": issue}
		story.reprice(key, tables)
	records[key] = next
	if Story.is_story_key(key) and not editing: story.accept(key, [next])
	sim.revision += 1
	return {"ok": true}

func confirm_contract(sim, key: String, draft: Array) -> Dictionary:
	var offer = story.offer_for(key)
	if offer.is_empty() or key != Story.parent_key(key) or int(offer.get("tables", 1)) != 2 or offer.state not in ["open", "booked"]:
		return {"ok": false, "error": "这份双桌报价已经结束"}
	if draft.any(func(choice): return not choice is Dictionary or not choice.has_all(["day", "room", "slot", "recipe"])):
		return {"ok": false, "error": "请为两桌分别选择日期、场次和主菜"}
	var editing = offer.state == "booked"
	var replacing = editable_contract_keys(key) if editing else []
	if editing and replacing.is_empty():
		return {"ok": false, "error": "整单已开始接待，请单独调整未开席的一桌"}
	var issue = story.schedule_issue(offer, draft)
	if not issue.is_empty(): return {"ok": false, "error": issue}
	var tables = []
	for choice in draft:
		var part = Story.part_key(key, tables.size(), 2)
		issue = plan_issue(sim, part if editing else key, int(choice.day), str(choice.room), str(choice.slot), str(choice.recipe), tables, replacing)
		if not issue.is_empty(): return {"ok": false, "error": issue}
		tables.append(_new_order(sim, part, int(choice.day), str(choice.room), str(choice.slot), str(choice.recipe)))
	if not editing and story.storm_proposal(offer, tables):
		story.start_storm(key, draft)
		sim.revision += 1
		return {"ok": true, "negotiation": true}
	for row in tables: records[row.key] = row
	if editing: story.reprice(key, tables)
	else: story.accept(key, tables)
	sim.revision += 1
	return {"ok": true}

func cancel(sim, key: String) -> Dictionary:
	var order = records.get(key, {})
	if sim.phase != "NIGHT" or order.is_empty() or order.state != "confirmed" or int(order.day) < sim.day:
		return {"ok": false, "error": "这张预约无法撤单"}
	var tables = contract_tables(key)
	if tables.is_empty(): tables.append(order)
	for row in tables:
		if row.state == "confirmed": row.state = "cancelled"
	sim.revision += 1
	return {"ok": true}

func _walk_key(date: int, room_id: String, slot_id: String) -> String:
	return "%d/%s/%s" % [date, room_id, slot_id]

func walk_ins_allowed(date: int, room_id: String, slot_id: String) -> bool:
	return not closed_slots.has(_walk_key(date, room_id, slot_id))

func set_walk_ins(sim, date: int, room_id: String, slot_id: String, allowed: bool) -> Dictionary:
	var room = room_for(room_id)
	if not enabled() or sim.phase != "NIGHT" or date < sim.day or date > latest_date(sim.day) or room.is_empty() or not room_open(sim.layout, room) or slot_for(slot_id).is_empty():
		return {"ok": false, "error": "这个空档无法调整"}
	if date < int(room.get("from_day", 1)): return {"ok": false, "error": "此房态尚未开放"}
	if not booked_slot(date, room_id, slot_id).is_empty():
		return {"ok": false, "error": "已有预约的场次优先留座"}
	var key = _walk_key(date, room_id, slot_id)
	if allowed: closed_slots.erase(key)
	else: closed_slots[key] = true
	sim.revision += 1
	return {"ok": true}

static func time_text(minute: int) -> String:
	return "%02d:%02d" % [floori(float(minute) / 60.0), minute % 60]

func forecast(sim, key: String, slot_id: String, room_id: String, recipe := "") -> Dictionary:
	var arrival = sim.tick_at_clock(float(slot_for(slot_id).minute))
	var offer = offer_for(key)
	var stay = float(offer.stay_seconds) + float(room_for(room_id).get("extra_service_seconds", 0))
	var main = sim.recipes.get(_main_for(sim, key, recipe), {})
	stay += maxf(0.0, float(main.get("cook_seconds", 0.0)) - 7.5)
	if sim.menu.any(func(id): return sim.recipes[id].get("course", "") == "dessert") and float(sim.guest_defs[offer.guest].get("dessert_chance", 0.0)) > 0.0:
		stay += 9.0
	var release = arrival + Rules.ticks(stay, sim.tick_ms)
	return {"leave": sim.minute_at_tick(release),
		"clear": sim.minute_at_tick(release + Rules.ticks(float(config.cleanup_seconds), sim.tick_ms))}

func timing_warning(sim, key: String, date: int, room_id: String, slot_id: String, recipe := "", draft: Array = [], replacing: Array = []) -> String:
	var minute = int(slot_for(slot_id).minute)
	for other in orders_on(date, draft, replacing):
		if other.key == key or other.room != room_id or other.slot == slot_id: continue
		var other_minute = int(slot_for(str(other.slot)).minute)
		var other_key = key if str(other.key).is_empty() else str(other.key)
		var release = forecast(sim, key, slot_id, room_id, recipe).clear if minute < other_minute else forecast(sim, other_key, str(other.slot), room_id, str(other.recipe)).clear
		var start = maxi(minute, other_minute)
		if int(release) > start: return "预计清台会超过晚席开席"
		if int(release) >= start - 10: return "预计清台时间接近晚席"
	return ""

func kitchen_warning(sim, key: String, date: int, slot_id: String, recipe: String, draft: Array = [], replacing: Array = []) -> String:
	var offer = offer_for(key)
	var dish = sim.recipes.get(_main_for(sim, key, recipe), {})
	if dish.is_empty(): return ""
	var work = _batch_seconds(dish, int(offer.size))
	var available = maxi(1, mini(int(sim.attributes.chefs), Grid.facilities(sim.layout, "stove").size()))
	for order in orders_on(date, draft, replacing):
		if order.key == key or order.slot != slot_id: continue
		var other = offer if str(order.key).is_empty() else offer_for(str(order.key))
		var combined = work + _batch_seconds(sim.recipes[order.recipe], int(other.size))
		if combined / available > minf(float(offer.terms.serve_seconds), float(other.terms.serve_seconds)) * 0.52:
			return "同档灶台偏紧，错峰或换快菜"
	return ""

func _batch_seconds(dish: Dictionary, servings: int) -> float:
	return ceilf(float(servings) / float(dish.batch_yield)) * float(dish.cook_seconds)

func hold_minute(sim, slot: Dictionary) -> int:
	var hold = sim.tick_at_clock(float(slot.minute)) - Rules.ticks(float(config.hold_seconds), sim.tick_ms)
	return sim.minute_at_tick(hold)

func service_status(sim, room: Dictionary, slot: Dictionary, order: Dictionary) -> Dictionary:
	var is_current_slot = (sim.tick < int(walk_in_periods[1].start)) == (str(slot.id) == str(walk_in_periods[0].id))
	var clearing = sim.tick < int(clear_at.get(room.id, 0))
	if order.is_empty():
		if is_current_slot and clearing: return {"text": "清台中", "tone": "active"}
		if is_current_slot and not _room_empty(sim, room.id): return {"text": "散客接待中", "tone": "active"}
		var text = "可接散客" if walk_ins_allowed(sim.day, room.id, slot.id) else "保留空档"
		return {"text": text, "tone": "open"}
	var booking = live[order.key]
	match booking.state:
		"expected":
			if sim.tick >= int(booking.hold): return {"text": "留位中", "tone": "active"}
			return {"text": "%s 起留位" % time_text(hold_minute(sim, slot)), "tone": "open"}
		"waiting":
			var remaining = ceili((int(booking.deadline) - sim.tick) * sim.tick_ms / 1000.0)
			var text = "等候清台" if clearing else "入口等位"
			return {"text": "%s · 剩 %d 秒" % [text, remaining], "tone": "risk"}
		"timeout":
			return {"text": "等位超时 · 已离店", "tone": "risk"}
		"seated":
			for id in booking.members:
				if str(sim.customers[id].terminal).is_empty(): return {"text": "接待中", "tone": "active"}
			if is_current_slot and clearing: return {"text": "清台中", "tone": "active"}
			return {"text": "已离席", "tone": "open"}
	return {"text": "", "tone": "open"}

func _reset_live() -> void:
	live.clear()
	table_rooms.clear()
	room_tables.clear()
	clear_at.clear()
	walk_in_periods.clear()

func begin_day(sim) -> void:
	_reset_live()
	if not enabled(): return
	for room in rooms():
		if sim.day < int(room.get("from_day", 1)) or not room_open(sim.layout, room): continue
		room_tables[room.id] = []
		for table in Grid.facilities(sim.layout, "table"):
			if _table_in_room(table, room):
				table_rooms[table.id] = room.id
				room_tables[room.id].append(table.id)
	var hold_ticks = Rules.ticks(float(config.hold_seconds), sim.tick_ms)
	for slot in slots():
		walk_in_periods.append({"id": slot.id, "start": sim.tick_at_clock(float(slot.minute)) - hold_ticks})
	for order in orders_on(sim.day):
		var slot = slot_for(str(order.slot))
		var arrival = sim.tick_at_clock(float(slot.minute))
		live[order.key] = {
			"state": "expected", "room": order.room, "table": room_table(sim.layout, room_for(str(order.room))),
			"arrival": arrival, "hold": arrival - hold_ticks, "members": [], "seated": -1,
			"recipe": order.recipe, "sync_seconds": float(order.terms.sync_seconds),
			"serve_by": arrival + Rules.ticks(float(order.terms.serve_seconds), sim.tick_ms),
			"grace": arrival + Rules.ticks(float(config.seat_grace_seconds), sim.tick_ms),
			"deadline": arrival + Rules.ticks(float(config.max_wait_seconds), sim.tick_ms)
		}

func use_regular_visits(visits: Array) -> void:
	for key in live:
		var offer = offer_for(key)
		var guest = str(offer.guest)
		var size = int(offer.size)
		var index = visits.find_custom(func(group): return group.size() == size and group.all(func(kind): return kind == guest))
		if index >= 0: visits.remove_at(index)

func append_arrivals(plan: Array) -> void:
	for key in live:
		var offer = offer_for(key)
		var leader = plan.size() + 1
		for index in range(int(offer.size)):
			var guest = offer.get("lead_guest", offer.guest) if index == 0 else offer.guest
			plan.append({"id": leader + index, "type": guest, "tick": live[key].arrival,
				"party_id": leader, "party_size": int(offer.size), "booking": key})

func party_arrived(key: String, members: Array) -> void:
	live[key].members = members
	live[key].state = "waiting"

func _room_empty(sim, room_id: String) -> bool:
	for table in room_tables.get(room_id, []):
		for seat in sim.table_slots[table]:
			if int(sim.seats[seat]) != 0: return false
	return true

func table_has_room(table: String) -> bool:
	return table_rooms.has(table)

func table_open_for_walk_ins(sim, table: String) -> bool:
	if not table_has_room(table): return true
	var room_id = str(table_rooms[table])
	if sim.tick < int(clear_at.get(room_id, 0)) or not _room_empty(sim, room_id): return false
	var period = str(walk_in_periods[0].id)
	for slot in walk_in_periods:
		if sim.tick >= int(slot.start): period = str(slot.id)
	if not walk_ins_allowed(sim.day, room_id, period): return false
	for booking in live.values():
		if booking.room == room_id and booking.state in ["expected", "waiting"] and sim.tick >= int(booking.hold):
			return false
	return true

func on_seat_released(sim, table: String) -> void:
	if not table_has_room(table): return
	var room_id = str(table_rooms[table])
	if _room_empty(sim, room_id):
		clear_at[room_id] = sim.tick + Rules.ticks(float(config.cleanup_seconds), sim.tick_ms)

func seat_waiting(sim) -> void:
	for booking in live.values():
		if booking.state != "waiting": continue
		if sim.tick >= int(booking.deadline):
			booking.state = "timeout"
			sim._expire_booking(booking.members)
			continue
		var leader = int(booking.members[0])
		if sim.tick < int(sim.parties[leader].ready_tick): continue
		if sim.tick < int(clear_at.get(booking.room, 0)) or not _room_empty(sim, str(booking.room)): continue
		booking.state = "seated"
		booking.seated = sim.tick
		sim._seat_party(booking.members, str(booking.table))
		sim.queued_people -= booking.members.size()

func group_for_order(customer: Dictionary) -> Array:
	var key = str(customer.get("booking", ""))
	if key.is_empty() or customer.get("course", "main") != "main": return []
	return live.get(key, {}).get("members", [])

func order_deadline(customer: Dictionary) -> int:
	if customer.get("course", "main") != "main": return 2147483647
	return int(live.get(customer.get("booking", ""), {}).get("serve_by", 2147483647))

func pickup_ready(sim, order: Dictionary) -> bool:
	var key = str(order.get("booking_main", ""))
	if key.is_empty() or float(live[key].sync_seconds) <= 0: return true
	for member in live[key].members:
		var customer = sim.customers[member]
		if not customer.terminal.is_empty() or customer.get("main_served_tick", -1) >= 0: continue
		var meal = sim.orders.get(int(customer.order), {})
		if meal.get("supply", "") not in ["AT_PASS", "WITH_WAITER", "SERVED"]:
			return false
	return true

func finish_day(sim) -> Array:
	var results = []
	for key in live:
		var booking = live[key]
		var order = records[key]
		var offer = offer_for(key)
		var result = _service_result(sim, booking, order, offer)
		order.state = "settled"
		order.outcome = result.outcome
		order.grade = result.grade
		order.quality = result.quality
		order.lead_finished = not booking.members.is_empty() and sim.customers[booking.members[0]].get("main_finished", false)
		if result.grade == "full" and not Story.is_story_key(key):
			result.bonus = int(order.terms.bonus)
			sim.credit_fulfillment(result.bonus)
		results.append(result)
	return results

func _service_result(sim, booking: Dictionary, order: Dictionary, offer: Dictionary) -> Dictionary:
	var reason = ""
	var end = int(booking.seated) if booking.state == "seated" else mini(sim.midnight_ticks, int(booking.deadline))
	var main_ticks = []
	var made = 0
	var quality = 0.0
	var base = 0
	var premium = 0
	for member in booking.members:
		var customer = sim.customers[member]
		if customer.get("main_finished", false): made += 1
		var served = int(customer.get("main_served_tick", -1))
		if served >= 0: main_ticks.append(served)
		quality += float(customer.get("main_quality", 0.0))
		base += int(customer.get("base_spend", 0))
		premium += int(customer.get("premium_spend", 0))
	quality /= maxi(1, int(offer.size))
	if offer.get("quality_member", "") == "lead" and not booking.members.is_empty():
		quality = float(sim.customers[booking.members[0]].get("main_quality", 0.0))
	var complete = made == int(offer.size)
	var first = -1 if main_ticks.is_empty() else int(main_ticks.min())
	var last = -1 if main_ticks.is_empty() else int(main_ticks.max())
	var spread = (last - first) * sim.tick_ms / 1000.0
	var grade = "full" if complete else "failed"
	var outcome = "served"
	if booking.state != "seated":
		outcome = "timeout"
		reason = "等位超时"
	elif not complete:
		outcome = "incomplete"
		reason = "约定主菜未吃完"
	elif int(booking.seated) > int(booking.grace):
		outcome = "late"
		reason = "带位超时"
	elif last > int(booking.serve_by):
		reason = "最后一份主菜晚到"
	elif float(order.terms.sync_seconds) > 0.0 and spread > float(order.terms.sync_seconds):
		reason = "同桌主菜上菜间隔过长"
	elif quality + 0.00001 < float(order.terms.quality_min):
		reason = "到桌品质低于约定"
	if not reason.is_empty() and complete: grade = "partial"
	if offer.get("quality_member", "") == "lead":
		var lead_finished = not booking.members.is_empty() and sim.customers[booking.members[0]].get("main_finished", false)
		if not lead_finished or quality + 0.00001 < float(story.config.review_basic):
			grade = "failed"
			if lead_finished: reason = "作家那份主菜低于基础品质"
		elif grade == "failed":
			grade = "partial"
	return {"key": order.key, "name": offer.name, "room": room_for(str(order.room)).name,
		"slot": slot_for(str(order.slot)).name, "outcome": outcome, "grade": grade, "reason": reason,
		"recipe": sim.recipes[order.recipe].name, "quality": quality, "completed_servings": made, "servings": int(offer.size),
		"wait_seconds": maxf(0.0, (end - int(booking.arrival)) * sim.tick_ms / 1000.0),
		"serve_by": sim.minute_at_tick(int(booking.serve_by)), "last_served": -1 if last < 0 else sim.minute_at_tick(last),
		"spread_seconds": spread, "base": base, "premium": premium, "bonus": 0, "shared_reward": int(offer.get("tables", 1)) > 1}

func export_state() -> Dictionary:
	return {"records": records.duplicate(true), "closed_slots": closed_slots.duplicate(true), "story": story.export_state()}

func load_state(state: Dictionary) -> void:
	if not enabled(): return
	records = state.get("records", {}).duplicate(true)
	closed_slots = state.get("closed_slots", {}).duplicate(true)
	story.load_state(state.get("story", {}))
	_reset_live()

func _same_terms(stored: Variant, expected: Dictionary) -> bool:
	if not stored is Dictionary or stored.size() != expected.size(): return false
	for field in expected:
		var value = stored.get(field)
		if not (value is int or value is float) or not is_equal_approx(float(value), float(expected[field])): return false
	return true

func saved_state_valid(state: Variant, today: int, phase: String, recipes: Dictionary, menu: Variant) -> bool:
	if not state is Dictionary or not state.get("records") is Dictionary or not state.get("closed_slots") is Dictionary or not menu is Array:
		return false
	if story.enabled() and not story.saved_state_valid(state.get("story"), state.records, recipes): return false
	var occupied = {}
	var counts = {}
	for key in state.records:
		if not key is String: return false
		var order = state.records[key]
		var offer = offer_for(key, state.get("story", {}))
		if not order is Dictionary or not order.has_all(["key", "day", "room", "slot", "state", "recipe", "terms"]) or order.key != key or offer.is_empty():
			return false
		if not order.recipe is String or not recipes.has(order.recipe) or recipes[order.recipe].get("course", "") == "dessert" or not _same_terms(order.terms, offer.terms):
			return false
		var room = room_for(str(order.room))
		var date = int(order.day)
		if room.is_empty() or slot_for(str(order.slot)).is_empty() or date < int(offer.from_day) or date > int(offer.get("until_day", chapter_days)):
			return false
		if date < int(room.get("from_day", 1)) or not room_matches(offer, room): return false
		if not offer.get("recipes", []).is_empty() and order.recipe not in offer.recipes: return false
		if not offer.get("slots", []).is_empty() and order.slot not in offer.slots: return false
		match str(order.state):
			"confirmed":
				if date < today or date > latest_date(today) or order.recipe not in menu or (date == today and phase == "REPORT"): return false
				var place = _walk_key(date, str(order.room), str(order.slot))
				counts[date] = int(counts.get(date, 0)) + 1
				if occupied.has(place) or counts[date] > daily_limit(date): return false
				occupied[place] = true
			"cancelled": pass
			"settled":
				if order.get("grade", "") not in ["full", "partial", "failed"] or not order.has_all(["quality", "lead_finished"]): return false
				if date > today or (date == today and phase != "REPORT") or order.get("outcome", "") not in ["served", "late", "incomplete", "timeout"]: return false
			_: return false
	for key in state.closed_slots:
		if not key is String: return false
		var parts = key.split("/")
		if parts.size() != 3 or not parts[0].is_valid_int() or int(parts[0]) < 1 or int(parts[0]) > chapter_days or room_for(parts[1]).is_empty() or slot_for(parts[2]).is_empty() or state.closed_slots[key] != true:
			return false
	return true
