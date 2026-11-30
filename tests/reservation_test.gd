extends SceneTree

const Sim = preload("res://scripts/core/simulation.gd")
const Catalog = preload("res://scripts/core/catalog.gd")
const Grid = preload("res://scripts/core/layout.gd")
const Rules = preload("res://scripts/core/rules.gd")
const Store = preload("res://scripts/core/save_store.gd")

var failed := 0
var checks := 0

func _initialize() -> void:
	call_deferred("_run")

func expect(value: bool, message: String) -> void:
	checks += 1
	if value:
		print("PASS: ", message)
	else:
		failed += 1
		push_error("预约测试失败 · " + message)

func fresh(date := 8, east := false) -> Sim:
	var sim = Sim.new(Catalog.load_all("courtyard_dinner"))
	sim.day = date
	sim.stars = 5
	var opened = sim._open_scheduled_plots()
	if date >= 4: expect(opened.size() == (3 if date >= 7 else 2), "按日开放采购、后翼和展廊")
	if east: expect(sim.unlock_land_plot("second_private_dining").ok, "第 8 天能消耗闪星扩建东翼包间")
	return sim

func run_until_report(sim: Sim) -> void:
	var limit = sim.midnight_ticks + Rules.ticks(90.0, sim.tick_ms)
	while sim.phase == "DAY" and sim.tick < limit:
		sim.step()
	expect(sim.phase == "REPORT", "预约和散客经营整日能够正常结算")

func verify_planning() -> void:
	var sim = fresh(4)
	var book = sim.reservations
	expect(book.plan(sim, "4/anniversary", 4, "rear", "early").error == "房型或人数不符", "预约按人数和房型校验")
	expect(not book.plan(sim, "4/business", 4, "east", "early").ok and book.orders_on(4).is_empty(), "未扩建的包间不接受预约")
	expect(not book.plan(sim, "4/anniversary", 3, "garden", "early").ok and not book.plan(sim, "4/anniversary", 11, "garden", "early").ok, "拒绝过期和超出可预约日期的场次")
	expect(book.plan(sim, "4/anniversary", 4, "garden", "early").ok, "确认预约占用日期和场次")
	expect(not book.plan(sim, "4/business", 4, "rear", "late").ok, "第 8 天之前每天只收一张预约")
	expect(not book.plan(sim, "4/anniversary", 4, "rear", "late").ok and book.records["4/anniversary"].slot == "early", "改约失败保留原安排")
	expect(book.plan(sim, "4/anniversary", 6, "garden", "late").ok and book.orders_on(4).is_empty() and book.orders_on(6).size() == 1, "跨日改约一次性释放原场次")
	expect(book.set_walk_ins(sim, 6, "garden", "early", false).ok and not book.set_walk_ins(sim, 6, "garden", "late", true).ok, "空档可保留，已预约时锁定接待策略")
	var file = "res://.local/test_checkpoints/reservation_test.json"
	expect(Store.write_checkpoint(sim.export_state(), file).is_empty(), "预约和空档策略写入夜晚检查点")
	var restored = fresh(1)
	expect(restored.restore_state(Store.read_checkpoint(file)).ok, "读取真实的 JSON 检查点")
	expect(restored.reservations.booked_slot(6, "garden", "late").get("key") == "4/anniversary" and not restored.reservations.walk_ins_allowed(6, "garden", "early"), "恢复跨日预约和空档策略")
	expect(restored.reservations.cancel(restored, "4/anniversary").ok and restored.reservations.orders_on(6).is_empty(), "撤单立即释放房间和预约名额")
	expect(Store.write_checkpoint(restored.export_state(), file).is_empty(), "撤单保存")
	var again = fresh(1)
	expect(again.restore_state(Store.read_checkpoint(file)).ok and again.reservations.records["4/anniversary"].state == "cancelled" and again.reservations.orders_on(6).is_empty(), "读档不会恢复已撤单的预约")

func verify_walk_in_policy() -> void:
	var sim = fresh(1)
	var book = sim.reservations
	expect(book.set_walk_ins(sim, 1, "garden", "late", false).ok and sim.start_day().ok, "可按场次设置空档是否接散客")
	var table_id = "table_5"
	sim.tick = sim.tick_at_clock(1080)
	expect(book.table_open_for_walk_ins(sim, table_id), "早席空档照常接散客")
	sim.tick = sim.tick_at_clock(1200)
	expect(not book.table_open_for_walk_ins(sim, table_id), "晚席保留时，即使是空桌也不接散客")

func verify_staggered() -> void:
	var sim = fresh()
	var book = sim.reservations
	expect(book.plan(sim, "8/business", 8, "rear", "early").ok, "单个四人包间能约早席")
	expect(not book.plan(sim, "8/private_evening", 8, "rear", "early").ok, "拒绝同房同档重复预约")
	expect(book.plan(sim, "8/private_evening", 8, "rear", "late").ok, "同一个四人包间能约晚席")
	expect(book.forecast(sim, "8/business", "early", "rear").clear < 1200, "显示预计离席和清台时间供错峰参考")
	var started = sim.start_day()
	expect(started.ok, "两场错峰预约可正常开店 " + str(started.get("errors", [])))
	if not started.ok: return
	var table_id = "courtyard_private_table"
	var early = book.live["8/business"]
	var late = book.live["8/private_evening"]
	expect(early.table == table_id and late.table == table_id and late.arrival > early.arrival, "同房早晚档使用同一张桌，按约定时间到店")
	expect(sim.minute_at_tick(early.arrival) == 1080 and sim.minute_at_tick(late.arrival) == 1200, "预约到场和钟面的 18:00、20:00 一致")
	run_until_report(sim)
	print("STAGGERED: ", sim.last_report.get("reservations", []))
	expect(sim.last_report.reservations.size() == 2 and sim.last_report.reservations.all(func(order): return order.outcome == "served"), "单个四人包间实际按时接待早晚两轮")
	var restored = fresh(1)
	expect(restored.restore_state(sim.export_state()).ok and restored.last_report.get("reservations", []).size() == 2 and restored.reservations.records["8/business"].state == "settled", "日结读档可追溯已完成的预约")

func verify_parallel() -> void:
	var sim = fresh(8, true)
	var book = sim.reservations
	expect(book.plan(sim, "8/business", 8, "rear", "early").ok and book.plan(sim, "8/private_evening", 8, "east", "early").ok, "两间四人包间可以同时确认早席")
	expect(not book.plan(sim, "8/anniversary", 8, "garden", "late").ok, "第 8 天起每日上限两桌")
	expect("超过" in book.timing_warning(sim, "8/business", 8, "east", "late"), "同房预计清台超过晚席时提示风险")
	var started = sim.start_day()
	expect(started.ok, "两间同档可以开店 " + str(started.get("errors", [])))
	if not started.ok: return
	var east_table = Grid.find(sim.layout, "courtyard_east_table")
	var west_table = Grid.find(sim.layout, "courtyard_private_table")
	var east = sim.guest_routes.path(Grid.vec(sim.layout.entrance), Grid.interaction_cells(east_table)[0])
	var west = sim.guest_routes.path(Grid.vec(sim.layout.entrance), Grid.interaction_cells(west_table)[0])
	expect(east.has(Vector2(27, 7)) and not west.has(Vector2(27, 7)) and not east.has(Vector2(27, 2)), "两间包间的客人使用独立的进房口")
	var first = book.live["8/business"]
	var second = book.live["8/private_evening"]
	expect(first.arrival == second.arrival and first.table != second.table, "同档两组同时到达，各自绑定四人桌")
	run_until_report(sim)
	print("PARALLEL: ", sim.last_report.get("reservations", []))
	expect(first.seated == second.seated and first.seated >= first.arrival and sim.last_report.reservations.all(func(order): return order.outcome == "served"), "同档两张四人桌实际同时入座并完成营业")

func _booking_with_occupied_room() -> Sim:
	var sim = fresh(1)
	expect(sim.reservations.plan(sim, "1/anniversary", 1, "garden", "early").ok, "等位场景可预约庭院隔间")
	var started = sim.start_day()
	expect(started.ok, "等位场景可以开店")
	if not started.ok: return null
	var book = sim.reservations
	var booking = book.live["1/anniversary"]
	sim.arrival_plan = sim.arrival_plan.filter(func(visit): return visit.get("booking", "") == "1/anniversary")
	sim.tables_by_size[2] = [booking.table]
	sim.tick = int(booking.hold) - 1
	expect(book.table_open_for_walk_ins(sim, booking.table), "留位开始前，空着的包间可以接散客")
	sim.tick += 1
	expect(not book.table_open_for_walk_ins(sim, booking.table), "留位窗口开始后，空着的包间让给预约")
	sim.tick = int(booking.hold) - Rules.ticks(2.0, sim.tick_ms)
	var ordinary = []
	for id in [1001, 1002]:
		ordinary.append({"id": id, "type": "courtyard_anniversary", "tick": sim.tick, "party_id": 1001, "party_size": 2})
	sim._spawn_party(ordinary)
	sim.tick = sim.parties[1001].ready_tick
	sim._assign_seats()
	expect(sim.customers[1001].seat == booking.table, "散客实际入座")
	sim.tick = int(booking.arrival) - 1
	sim.step()
	expect(booking.state == "waiting" and sim.queued_people == 2, "上一桌未离席时，预约一组两人在入口等位")
	return sim

func verify_wait_and_cleanup() -> void:
	var sim = _booking_with_occupied_room()
	if sim == null: return
	var book = sim.reservations
	var booking = book.live["1/anniversary"]
	var release = int(booking.arrival) + Rules.ticks(7.0, sim.tick_ms)
	sim.tick = release
	sim._terminal(sim.customers[1001], "S")
	sim._terminal(sim.customers[1002], "S")
	var clear = int(book.clear_at.garden)
	expect(clear == release + Rules.ticks(3.0, sim.tick_ms), "上一桌离席后开始完整清台缓冲")
	sim.tick = clear - 1
	sim._assign_seats()
	expect(booking.state == "waiting" and not book.table_open_for_walk_ins(sim, booking.table), "清台完成前预约和散客都不能进房")
	sim.tick += 1
	sim._assign_seats()
	expect(booking.state == "seated" and booking.seated == clear and sim.queued_people == 0, "清台结束后先带预约入座")
	run_until_report(sim)
	expect(sim.last_report.reservations[0].outcome == "late", "超入座宽限但仍完成用餐，日报标记晚带位")

	var timeout = _booking_with_occupied_room()
	if timeout == null: return
	var waiting = timeout.reservations.live["1/anniversary"]
	timeout.tick = int(waiting.deadline) - 1
	timeout._assign_seats()
	expect(waiting.state == "waiting", "未到最长等位时间时继续等待")
	timeout.tick += 1
	timeout._assign_seats()
	expect(waiting.state == "timeout" and timeout.queued_people == 0 and waiting.members.all(func(id): return timeout.customers[id].terminal == "Q"), "达到最长等位时间后整桌离店")
	run_until_report(timeout)
	expect(timeout.last_report.reservations[0].outcome == "timeout", "等位超时逐桌写入日报")

func verify_renovation() -> void:
	var sim = fresh(8, true)
	var book = sim.reservations
	expect(book.plan(sim, "8/business", 8, "rear", "early").ok and book.plan(sim, "9/business", 9, "rear", "late").ok, "改建前有当天和未来预约")
	expect(sim.store_facility("courtyard_private_table").ok, "可收起包间原有餐桌")
	var issues = sim.opening_errors()
	expect(issues.any(func(issue): return "预约冲突" in issue and "后翼包间" in issue and "早席" in issue), "改建冲突提示定位到房间和场次")
	expect(not sim.start_day().ok, "受影响的已约订单需要先处理才能开店")
	var restored = fresh(1)
	expect(restored.restore_state(sim.export_state()).ok and not restored.opening_errors().is_empty(), "读档保留改建冲突，订单没有被吞掉")
	expect(restored.reservations.plan(restored, "8/business", 8, "east", "early").ok and restored.opening_errors().is_empty(), "改约至同房型的另一间后可开店")
	var future = restored.reservations.conflicts(restored)
	expect(future.size() == 1 and future[0].day == 9 and "晚席" in future[0].message, "未来改建冲突保留日期和场次，允许当天正常营业")
	expect(sim.move_facility("courtyard_private_table", Vector2i(19, 4)).ok and sim.opening_errors().is_empty(), "包间重新配置正确餐桌后原约仍有效")

func verify_walk_in_preference() -> void:
	var sim = fresh(1)
	expect(sim.start_day().ok, "偏好房型场景可开店")
	for leader in [1001, 1003]:
		var party = []
		for member in [leader, leader + 1]:
			party.append({"id": member, "type": "courtyard_anniversary", "tick": sim.tick, "party_id": leader, "party_size": 2})
		sim._spawn_party(party)
		sim.tick = sim.parties[leader].ready_tick
		sim._assign_seats()
	expect(sim.customers[1001].seat == "table_5", "纪念日散客优先进入空着的庭院隔间")
	expect(sim.customers[1003].seat == "table_4", "偏好房间已满时仍会坐可用的前厅餐桌")

func verify_gallery() -> void:
	var sim = fresh(6)
	expect(not sim.trophy_shop_unlocked() and not sim.draw_trophy().ok, "第 7 天前展廊与盲盒均锁定")
	sim.day = 7
	var old_stars = sim.stars
	var opened = sim._open_scheduled_plots()
	expect(opened == ["奖杯展廊"] and sim.trophy_shop_unlocked() and sim.stars == old_stars, "第 7 天展廊自动开放，不占东翼的闪星预算")
	expect(sim.trophy_shop_cell() == Vector2i(6, 7) and sim.next_land_plot().id == "second_private_dining", "独立盲盒和东翼入口都可用")
	sim.gold = 10000
	var drawn = sim.draw_trophy()
	expect(drawn.ok, "庭院实际能抽取奖杯")
	if not drawn.ok: return
	var cells = sim.trophy_placement_cells(str(drawn.facility_id))
	expect(cells.size() == 6 and sim.move_facility(str(drawn.facility_id), cells.keys().front()).ok, "长廊有六个可展示格，奖杯可实际摆放")
	expect(not sim.displayed_trophy_effects().is_empty() and sim.opening_errors().is_empty(), "奖杯增益生效且不阻断长廊")
	var restored = fresh(1)
	expect(restored.restore_state(sim.export_state()).ok and not restored.displayed_trophy_effects().is_empty(), "读档保留庭院展位和奖杯增益")

func booking_table(date: int, room: String, slot: String) -> Dictionary:
	return {"day": date, "room": room, "slot": slot, "recipe": "courtyard_risotto"}

func verify_group_move() -> void:
	var sim = fresh(22, true)
	var book = sim.reservations
	book.story.state.regular_success = true
	book.story.open_day(22)
	var offer = book.offers_on(24, 22).filter(func(row): return row.id == "theater_finale")[0]
	var key = str(offer.key)
	var original = [booking_table(24, "rear", "early"), booking_table(24, "east", "early")]
	expect(book.confirm_contract(sim, key, original).ok and int(book.offer_for(key).reward) == 680, "闭幕宴可预订双包间同档报价")
	var original_keys = book.editable_contract_keys(key)
	var moved = [booking_table(25, "rear", "early"), booking_table(25, "rear", "late")]
	var invalid = [booking_table(25, "rear", "early"), booking_table(26, "east", "late")]
	expect(not book.confirm_contract(sim, key, invalid).ok and book.orders_on(24).size() == 2, "闭幕宴跨日冲突时两桌均留在原排期")
	expect(book.confirm_contract(sim, key, moved).ok and book.orders_on(24).is_empty() and book.orders_on(25).size() == 2, "一次把同日合同的两桌都改期")
	expect(book.editable_contract_keys(key) == original_keys and int(book.offer_for(key).reward) == 520, "两桌身份保留，改为错峰后按错峰价结算")
	var restored = fresh(1)
	expect(restored.restore_state(sim.export_state()).ok and restored.reservations.orders_on(25).size() == 2, "读档恢复改期后的整单")
	expect(not restored.reservations.plan(restored, original_keys[0], 26, "rear", "early").ok, "单改一桌无法破坏闭幕宴的同日限制")
	expect(restored.reservations.plan(restored, original_keys[0], 25, "east", "late").ok and int(restored.reservations.offer_for(key).reward) == 680, "单改一桌后的新同档报价也同步保存")
	expect(restored.reservations.cancel(restored, original_keys[0]).ok and restored.reservations.orders_on(25).is_empty() and restored.reservations.locked_orders("courtyard_risotto").is_empty(), "整单撤销释放两桌、名额和主菜")

func verify_cancel_after_first_table() -> void:
	var sim = fresh(8, true)
	var book = sim.reservations
	book.story._publish("theater_double", 8, 8)
	var offer = book.offers_on(8, 8).filter(func(row): return row.id == "theater_double")[0]
	var key = str(offer.key)
	book.set_walk_ins(sim, 8, "rear", "early", false)
	expect(book.confirm_contract(sim, key, [booking_table(8, "rear", "late"), booking_table(9, "rear", "late")]).ok and sim.start_day().ok, "跨日剧院合同可实际接待第一桌")
	run_until_report(sim)
	expect(int(sim.last_report.reservations[0].base) > 0 and sim.last_report.fulfillment_bonus == 0, "第一天已完成的餐费入账，加价等整单")
	expect(sim.continue_night().ok and book.cancel(sim, key + ":2").ok and sim.start_day().ok, "次夜允许撤掉尚未接待的桌次")
	run_until_report(sim)
	var contract = sim.last_report.contracts[0]
	expect(contract.grade == "failed" and contract.reason == "已撤单" and contract.bonus == 0, "取消余桌使整单进入未完成，已入账餐费不受影响")
	expect(book.story.state.retry.get("stage") == "formal" and not book.story.state.regular_success, "撤单后进入补试，未误发基础完成的续约")

func verify_chapter_cutoff() -> void:
	var sim = fresh(27)
	var book = sim.reservations
	var story = book.story
	story._publish("theater_trial", 27, 27)
	var trial = story.offers_on(27, 27)[0]
	expect(book.plan(sim, trial.key, 27, "garden", "early").ok, "章末仍可接可履约的试席")
	book.records[trial.key].merge({"state": "settled", "grade": "full"}, true)
	sim.stats = {"contracts": [], "income": 0, "fulfillment_bonus": 0}
	expect(story.finish_day(sim, book.records, []).is_empty() and story.state.quotes.size() == 1, "第 27 天试席成功时不会预告无有效日期的正式宴席")
	var notices: Array[String] = []
	story._start_recommendation(27, "courtyard_risotto", notices)
	expect(story.state.recommendation.first == 28 and story.state.recommendation.last == 28 and "1 天" in notices[0], "章末专栏推荐会按剩余天数预告")
	story.open_day(28)
	sim.day = 28
	expect(story.finish_day(sim, book.records, []).is_empty() and story.state.retry.is_empty(), "最后一晚推荐截止不会发出超出章节的补试")

func _run() -> void:
	var content = Catalog.load_all("courtyard_dinner")
	expect(content.errors.is_empty(), "庭院晚宴目录可加载 " + str(content.errors))
	if not content.errors.is_empty():
		quit(1)
		return
	verify_planning()
	verify_walk_in_policy()
	verify_walk_in_preference()
	verify_gallery()
	verify_group_move()
	verify_cancel_after_first_table()
	verify_chapter_cutoff()
	verify_staggered()
	verify_parallel()
	verify_wait_and_cleanup()
	verify_renovation()
	print("预约测试通过 %d/%d" % [checks - failed, checks])
	quit(0 if failed == 0 else 1)
