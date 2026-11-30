extends RefCounted

# Keep expired offers so reports and checkpoints retain the terms originally accepted.
const RETRY_TEMPLATES = {"trial": "theater_trial", "formal": "theater_single", "review": "writer_visit"}
const REQUIRED_STAGES = ["trial", "formal", "renewal", "review", "tasting"]

var config: Dictionary
var chapter_days: int
var templates := {}
var state := {}

func _init(rules: Dictionary, days: int) -> void:
	config = rules
	chapter_days = days
	for template in config.get("templates", []):
		templates[template.id] = template
	reset()

func enabled() -> bool:
	return not templates.is_empty()

func reset() -> void:
	state = {"quotes": {}, "retry": {}, "recommendation": {}, "storm": {}, "last_night": 0,
		"regular_from": 0, "regular_success": false, "introduction": 0, "finale": "", "finale_grade": ""}

func export_state() -> Dictionary:
	return state.duplicate(true)

func load_state(saved: Dictionary) -> void:
	reset()
	if enabled() and not saved.is_empty(): state = saved.duplicate(true)

static func is_story_key(key: String) -> bool:
	return key.begins_with("banquet-")

static func parent_key(key: String) -> String:
	return key.get_slice(":", 0)

static func part_key(parent: String, index: int, tables: int) -> String:
	return parent if tables == 1 else "%s:%d" % [parent, index + 1]

func offer_for(key: String, snapshot: Dictionary = {}) -> Dictionary:
	var source = state if snapshot.is_empty() else snapshot
	var parent = parent_key(key)
	var quote = source.quotes.get(parent, {})
	if quote.is_empty(): return {}
	var template = templates.get(quote.template, {})
	if template.is_empty(): return {}
	var count = int(template.get("tables", 1))
	if key not in [parent, part_key(parent, 0, count), part_key(parent, 1, count)]: return {}
	var offer = template.merged(quote)
	offer.key = key
	if not str(quote.recipe).is_empty(): offer.recipes = [quote.recipe]
	if offer.stage in ["review", "tasting", "recommended"] or offer.id == "menu_finale":
		offer.terms = offer.terms.duplicate(true)
		offer.terms.quality_min = config.review_recommended
	return offer

func offers_on(today: int, date: int) -> Array:
	var offers = []
	for key in state.quotes:
		var quote = state.quotes[key]
		if quote.state != "open" or today < int(quote.available) or today > int(quote.confirm_by): continue
		if date < int(quote.from_day) or date > int(quote.until_day): continue
		offers.append(offer_for(key))
	return offers

func upcoming_date(today: int, shown: int, latest: int) -> int:
	var first = 0
	for quote in state.quotes.values():
		if quote.state != "open" or today < int(quote.available) or today > int(quote.confirm_by): continue
		var date = maxi(today, int(quote.from_day))
		if (shown >= date and shown <= int(quote.until_day)) or date > latest: continue
		first = date if first == 0 else mini(first, date)
	return first

func plan_issue(key: String, today: int, date: int, slot: String, editing: bool) -> String:
	var offer = offer_for(key)
	if date < int(offer.from_day) or date > int(offer.until_day): return "请选择这张预约接受的日期"
	if not editing and (offer.state != "open" or today < int(offer.available) or today > int(offer.confirm_by)): return "报价已经截止"
	if not offer.get("slots", []).is_empty() and slot not in offer.slots: return "这张预约只接晚席"
	if offer.stage == "formal" and date == storm_day() and slot == "early": return "剧院取消了这天的早席，请改晚席或顺延"
	return ""

func schedule_issue(offer: Dictionary, tables: Array) -> String:
	if tables.size() != int(offer.get("tables", 1)): return "请先排齐这份订单的餐桌"
	if tables.size() == 1: return ""
	var first = tables[0]
	var second = tables[1]
	if offer.get("same_day", false) and int(first.day) != int(second.day): return "这两桌需要安排在同一天"
	if offer.get("split_room", false) and (first.room != second.room or first.slot == second.slot):
		return "请在庭院隔间安排一早一晚两桌"
	return ""

func price(offer: Dictionary, tables: Array) -> int:
	if tables.size() == 2 and tables[0].day == tables[1].day and tables[0].slot == tables[1].slot:
		return int(offer.get("same_slot_bonus", offer.terms.bonus))
	return int(offer.terms.bonus)

func reprice(key: String, tables: Array) -> void:
	state.quotes[parent_key(key)].reward = price(offer_for(key), tables)

func storm_day() -> int:
	return int(state.storm.get("day", 0))

func storm_proposal(offer: Dictionary, tables: Array) -> bool:
	if not state.storm.is_empty() or offer.id != "theater_double" or tables.size() != 2: return false
	var first = tables[0]
	var second = tables[1]
	return first.day == second.day and first.slot != second.slot and int(first.day) >= int(config.formal_day) and int(first.day) < int(config.formal_day) + 7

func start_storm(key: String, tables: Array) -> void:
	state.storm = {"key": key, "day": int(tables[0].day), "tables": tables.duplicate(true)}

func accept(key: String, tables: Array) -> void:
	var offer = offer_for(key)
	var quote = state.quotes[parent_key(key)]
	quote.state = "booked"
	reprice(key, tables)
	if offer.stage == "finale": state.finale = parent_key(key)
	_close_alternatives(offer, "dismissed")

func _close_alternatives(offer: Dictionary, status: String) -> void:
	if offer.stage not in ["formal", "finale"]: return
	for other in state.quotes.values():
		if other.state == "open" and templates[other.template].stage == offer.stage:
			other.state = status

func _publish(template: String, available: int, from_day: int, until_day := -1, recipe := "") -> bool:
	if from_day > chapter_days: return false
	var last = chapter_days if until_day < 0 else mini(until_day, chapter_days)
	var key = "banquet-%d" % (state.quotes.size() + 1)
	state.quotes[key] = {"template": template, "available": available, "from_day": from_day, "until_day": last,
		"confirm_by": mini(last, from_day + int(config.quote_days) - 1), "recipe": recipe, "state": "open", "reward": 0}
	return true

func open_day(day: int) -> void:
	if not enabled() or day <= int(state.last_night): return
	state.last_night = day
	var regular_from = int(state.regular_from)
	if regular_from > 0 and day >= regular_from and (day - regular_from) % int(config.regular_interval) == 0:
		_publish("theater_regular", day, day, day + int(config.regular_interval) - 1)
	var recommendation = state.recommendation
	if not recommendation.is_empty() and day >= int(recommendation.first) and day <= int(recommendation.last):
		_publish("writer_recommendation", day, day, day, recommendation.recipe)
	if day >= int(config.final_quote_day) and str(state.finale).is_empty():
		var first = maxi(day, int(config.final_service_day))
		_finale_offer("regular_finale", day, first)
		if state.regular_success: _finale_offer("theater_finale", day, first)
		if state.recommendation.get("qualified", false):
			_finale_offer("menu_finale", day, first, state.recommendation.recipe)

func _finale_offer(template: String, available: int, from_day: int, recipe := "") -> void:
	if not state.quotes.values().any(func(quote): return quote.template == template):
		if _publish(template, available, from_day, chapter_days, recipe):
			state.quotes.values().back().confirm_by = chapter_days

func finish_day(sim, records: Dictionary, results: Array) -> Array[String]:
	var notices: Array[String] = []
	if not enabled(): return notices
	var day = int(sim.day)
	if day + 1 == int(config.trial_day):
		_publish("theater_trial", day + 1, day + 1)
		notices.append("剧院订席人明天发来一张双人试席。")
	for key in state.quotes.keys():
		var quote = state.quotes[key]
		var offer = offer_for(key)
		if quote.state == "open" and day >= int(quote.confirm_by):
			quote.state = "expired"
			_close_alternatives(offer, "expired")
			if offer.stage in REQUIRED_STAGES: _retry_for(offer.stage, day, notices)
		elif quote.state == "booked":
			var tables = []
			var count = int(offer.get("tables", 1))
			for index in range(count):
				tables.append(records[part_key(key, index, count)])
			if tables.all(func(row): return row.state in ["settled", "cancelled"]):
				_settle_quote(sim, offer, quote, tables, results, notices)
	_check_recommendation(day, notices)
	_tally_retry(day, results, notices)
	if day + 1 == int(config.final_quote_day):
		notices.append("明天开放压轴邀约。本章可选一项。")
	return notices

func _settle_quote(sim, offer: Dictionary, quote: Dictionary, tables: Array, results: Array, notices: Array[String]) -> void:
	var day = int(sim.day)
	var passes = 0
	var basic = 0
	var cancelled = false
	for table in tables:
		if table.state == "cancelled":
			cancelled = true
			continue
		if table.grade == "full": passes += 1
		if table.grade != "failed": basic += 1
	var grade = "full" if passes == tables.size() else ("partial" if basic > 0 and not cancelled else "failed")
	quote.state = "resolved"
	quote.grade = grade
	var reward = int(quote.reward) if grade == "full" else 0
	if reward > 0:
		sim.credit_fulfillment(reward)
		if tables.size() == 1:
			for result in results:
				if str(result.key) == str(offer.key):
					result.bonus = reward
					break
	sim.stats.contracts.append({"name": offer.name, "grade": grade, "bonus": reward, "tables": tables.size(),
		"reason": "已撤单" if cancelled else ""})
	match str(offer.stage):
		"trial":
			if grade == "failed":
				_retry_for("trial", day, notices)
			else:
				var from_day = maxi(int(config.formal_day), day + int(config.lead_days))
				if _publish("theater_single", day + 1, from_day):
					if grade == "full": _publish("theater_double", day + 1, from_day)
					notices.append("剧院发来了庆功宴报价，最早第 %d 天开席。" % from_day)
		"formal", "renewal":
			if grade == "full":
				state.regular_from = day + 1
				state.introduction = day
				var from_day = maxi(int(config.writer_day), day + int(config.lead_days))
				if _publish("writer_visit", day + 1, from_day):
					notices.append("剧院开放常约，并引荐了专栏作家。最早第 %d 天可约她来试菜。" % from_day)
			elif grade == "partial" and offer.stage == "formal":
				if _publish("theater_renewal", day + 1, day + 1):
					notices.append("剧院希望先办好一桌续约。")
			else:
				_retry_for("formal", day, notices)
		"regular":
			if grade == "full": state.regular_success = true
		"review", "tasting":
			var table = tables[0]
			if grade == "full":
				_start_recommendation(day, str(table.recipe), notices)
			elif offer.stage == "review" and table.state == "settled" and table.get("lead_finished", false) and float(table.quality) >= float(config.review_basic):
				if _publish("writer_tasting", day + 1, day + 1, -1, str(table.recipe)):
					notices.append("作家想先办一桌指定菜试吃。")
			else:
				_retry_for("review", day, notices)
		"recommended":
			if grade == "full": state.recommendation.success += 1
		"finale":
			state.finale_grade = grade

func _start_recommendation(day: int, recipe: String, notices: Array[String]) -> void:
	if day >= chapter_days: return
	var last = mini(chapter_days, day + int(config.recommendation_days))
	state.recommendation = {"recipe": recipe, "first": day + 1, "last": last, "success": 0, "qualified": false, "done": false}
	notices.append("专栏刊出推荐。接下来 %d 天每天有一张指定菜预约。" % (last - day))

func _check_recommendation(day: int, notices: Array[String]) -> void:
	var round_state = state.recommendation
	if round_state.is_empty() or round_state.done: return
	if not round_state.qualified and int(round_state.success) >= int(config.recommendation_target):
		round_state.qualified = true
		notices.append("两桌推荐席达标，获得「招牌品鉴夜」资格。")
	if day >= int(round_state.last):
		round_state.done = true
		if not round_state.qualified: _retry_for("review", day, notices)

func _retry_for(stage: String, day: int, notices: Array[String]) -> void:
	if day + 1 >= chapter_days: return
	var target = "review" if stage in ["review", "tasting"] else ("trial" if stage == "trial" else "formal")
	state.retry = {"stage": target, "from_day": day + 1, "count": 0}
	notices.append("从明天起办好 %d 张日常预约，可获得补试。" % int(config.retry_bookings))

func _tally_retry(day: int, results: Array, notices: Array[String]) -> void:
	var retry = state.retry
	if retry.is_empty() or day < int(retry.from_day): return
	for result in results:
		if not is_story_key(str(result.key)) and result.grade == "full":
			retry.count += 1
	if int(retry.count) < int(config.retry_bookings): return
	var earliest = day + 1
	if retry.stage == "formal": earliest = maxi(earliest, int(config.formal_day))
	if retry.stage == "review": earliest = maxi(earliest, int(config.writer_day))
	if _publish(RETRY_TEMPLATES[retry.stage], day + 1, earliest):
		notices.append("已收到补试邀约，明天可安排。")
	state.retry = {}

func evaluation() -> Dictionary:
	var chosen = str(state.finale)
	var grade = str(state.finale_grade)
	var name = "未接压轴邀约" if chosen.is_empty() else str(offer_for(chosen).name)
	var verdict = {"full": "压轴圆满", "partial": "压轴基础完成", "failed": "压轴未完成"}.get(grade, "平稳经营" if chosen.is_empty() else "压轴未完成")
	return {"title": verdict, "finale": name, "grade": grade}

func saved_state_valid(saved: Variant, records: Dictionary, recipes: Dictionary) -> bool:
	if not saved is Dictionary or not saved.has_all(state.keys()) or not saved.quotes is Dictionary or not saved.retry is Dictionary or not saved.recommendation is Dictionary or not saved.storm is Dictionary:
		return false
	if int(saved.last_night) < 0 or int(saved.last_night) > chapter_days: return false
	if not saved.retry.is_empty() and (not saved.retry.has_all(["stage", "from_day", "count"]) or not RETRY_TEMPLATES.has(saved.retry.stage)): return false
	if not saved.recommendation.is_empty() and (not saved.recommendation.has_all(["recipe", "first", "last", "success", "done", "qualified"]) or not recipes.has(saved.recommendation.recipe)): return false
	if not saved.storm.is_empty() and (not saved.storm.has_all(["key", "day", "tables"]) or not saved.quotes.has(saved.storm.key) or not saved.storm.tables is Array or saved.storm.tables.size() != 2): return false
	if not str(saved.finale).is_empty() and not saved.quotes.has(saved.finale): return false
	for key in saved.quotes:
		var entry = saved.quotes[key]
		if not key is String or not is_story_key(key) or ":" in key or not entry is Dictionary or not entry.has_all(["template", "available", "from_day", "until_day", "confirm_by", "recipe", "state", "reward"]):
			return false
		if not templates.has(entry.template) or (not str(entry.recipe).is_empty() and not recipes.has(entry.recipe)): return false
		if int(entry.available) < 1 or int(entry.confirm_by) < int(entry.available) or int(entry.confirm_by) > int(entry.until_day) or int(entry.from_day) < int(entry.available) or int(entry.from_day) > int(entry.until_day) or int(entry.until_day) > chapter_days:
			return false
		if entry.state not in ["open", "booked", "resolved", "expired", "dismissed"]: return false
		if entry.state in ["booked", "resolved"]:
			var count = int(templates[entry.template].get("tables", 1))
			for index in range(count):
				if not records.has(part_key(key, index, count)): return false
	return true
