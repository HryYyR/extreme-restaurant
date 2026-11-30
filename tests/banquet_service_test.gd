extends SceneTree

const Sim = preload("res://scripts/core/simulation.gd")
const Catalog = preload("res://scripts/core/catalog.gd")
const SEA := "courtyard_seabass"
const RICE := "courtyard_risotto"
const BEEF := "courtyard_beef"
const WELLINGTON := "courtyard_wellington"
const DESSERT := "courtyard_brulee"

var failures := 0
var checks := 0

func _initialize() -> void:
	call_deferred("_run")

func expect(value: bool, message: String) -> void:
	checks += 1
	if value: print("PASS ", message)
	else:
		failures += 1
		push_error(message)

func fixture(date: int, menu: Array) -> Sim:
	var sim = Sim.new(Catalog.load_all("courtyard_dinner"))
	sim.day = date
	sim.attributes.menu_slots = maxi(2, menu.size())
	sim._open_scheduled_plots()
	sim.menu = menu
	for dish in menu:
		if dish not in sim.owned_recipes: sim.owned_recipes.append(dish)
	sim._refresh_shop()
	return sim

func verify_menu() -> void:
	var sim = fixture(15, [SEA, RICE, DESSERT])
	var book = sim.reservations
	expect(not book.plan(sim, "15/anniversary", 15, "garden", "early", DESSERT).ok, "甜点不能当作约定主菜")
	expect(book.plan(sim, "15/anniversary", 15, "garden", "early", RICE).ok and book.plan(sim, "16/anniversary", 16, "garden", "early", RICE).ok, "两天预约可共用同一主菜槽")
	expect(book.locked_orders(RICE).size() == 2 and not sim.remove_menu(1).ok, "已确认的未来主菜也受保护")
	var gold_before = sim.gold
	expect(sim.shop[0].id == WELLINGTON and not sim.buy_offer(0, 1).ok and sim.gold == gold_before, "采购替换锁定主菜失败时不扣款")
	expect(sim.buy_offer(0, -1, true).ok and WELLINGTON not in sim.menu and RICE in sim.menu, "可以将新菜收入收藏，同时保留锁菜")
	expect(book.plan(sim, "15/anniversary", 15, "garden", "early", SEA).ok and not sim.change_menu(1, WELLINGTON).ok, "改掉一张预约仍保留另一张的锁定")
	expect(book.cancel(sim, "16/anniversary").ok and sim.change_menu(1, WELLINGTON).ok, "其余预约释放后可换入慢菜")
	var counts = {}
	for id in range(1, 101):
		var dish = sim._choose_main({"type": "courtyard_theater", "id": id})
		counts[dish] = int(counts.get(dish, 0)) + 1
	expect(int(counts.get(SEA, 0)) > 80 and not counts.has(DESSERT), "散场客倾向海鲈，主菜选择不会选甜点")
	expect(book.cancel(sim, "15/anniversary").ok and sim.remove_menu(1).ok and not sim.remove_menu(0).ok, "菜单必须保留至少一道主菜")

func verify_arrival_wave() -> void:
	var sim = fixture(22, [SEA, RICE])
	expect(sim.start_day().ok, "第 4 周可预览散场客流")
	var theater = sim.arrival_plan.filter(func(visit): return visit.type == "courtyard_theater")
	var from = sim.tick_at_clock(840)
	var until = sim.tick_at_clock(1050)
	var wave = theater.filter(func(visit): return int(visit.tick) >= from and int(visit.tick) <= until)
	expect(not theater.is_empty() and wave.size() * 2 > theater.size() and "14:00–17:30" in sim.courtyard_outlook(22), "多数散场客在预约板预报的时段到达")

func verify_dessert() -> void:
	var sim = fixture(15, [RICE, DESSERT])
	sim.guest_defs.courtyard_anniversary.dessert_chance = 1.0
	var book = sim.reservations
	book.set_walk_ins(sim, 15, "garden", "early", false)
	expect(book.plan(sim, "15/anniversary", 15, "garden", "early", RICE).ok and sim.start_day().ok, "营业使用配有布蕾的菜单")
	var still_seated = false
	while sim.phase == "DAY" and sim.tick < sim.midnight_ticks + 4000:
		sim.step()
		for id in book.live["15/anniversary"].members:
			var guest = sim.customers[id]
			if guest.get("course") == "dessert" and guest.terminal.is_empty():
				still_seated = still_seated or int(sim.seats[guest.seat_key]) == guest.id
	expect(still_seated and sim.last_report.desserts_sold > 0, "纪念日客实际点甜点、占住桌位并支付加点餐费")
	expect(sim.last_report.reservations[0].recipe == "奶油菌菇烩饭" and sim.last_report.reservations[0].completed_servings == 2, "甜点未覆盖主菜履约信息")
	expect(int(sim.last_report.income) == int(sim.last_report.base_meals) + int(sim.last_report.quality_premiums) + int(sim.last_report.fulfillment_bonus), "餐费、品质与履约收入可加回当日总额")
	expect(sim.invariant_errors().is_empty(), "加点后的批量食物仍守恒")

func pressure(slot: String, main: String) -> Dictionary:
	var sim = fixture(15, [BEEF, SEA, WELLINGTON])
	var book = sim.reservations
	expect(book.set_walk_ins(sim, 15, "rear", "early", false).ok and book.set_walk_ins(sim, 15, "garden", "early", false).ok, "两间房均预留，比较厨房排程造成的差异")
	expect(book.plan(sim, "15/business", 15, "rear", "early", BEEF).ok, "四人桌确认牛颊")
	var warning = book.kitchen_warning(sim, "15/anniversary", 15, slot, main)
	expect(book.plan(sim, "15/anniversary", 15, "garden", slot, main).ok and sim.start_day().ok, "双人桌和牛颊桌可开店")
	var gated = false
	var premature = false
	while sim.phase == "DAY" and sim.tick < sim.midnight_ticks + 4000:
		sim.step()
		var mains = sim.orders.values().filter(func(meal): return meal.get("booking_main") == "15/business")
		if mains.size() == 4:
			var not_ready = mains.any(func(meal): return meal.supply in ["NONE", "COOKING", "IN_TRANSIT"])
			var first_ready = mains.any(func(meal): return meal.supply == "AT_PASS")
			if not_ready and first_ready:
				gated = true
				premature = premature or mains.any(func(meal): return int(meal.delivery_owner) > 0)
	expect(gated and not premature, "四人桌全部主菜到出餐口前不会开始取餐")
	expect(sim.phase == "REPORT" and sim.invariant_errors().is_empty(), "同档批量菜全部结算且守恒")
	return {"report": sim.last_report, "warning": warning}

func _run() -> void:
	var content = Catalog.load_all("courtyard_dinner")
	if not content.errors.is_empty():
		push_error(str(content.errors))
		quit(1)
		return
	verify_menu()
	verify_arrival_wave()
	verify_dessert()
	var clash = pressure("early", WELLINGTON)
	var staggered = pressure("late", WELLINGTON)
	var quick = pressure("early", SEA)
	expect(not clash.warning.is_empty() and staggered.warning.is_empty() and quick.warning.is_empty(), "相同灶台下给同档慢菜提示压力")
	expect(clash.report.reservations.all(func(order): return order.grade == "partial" and order.reason.contains("晚到")), "同档慢菜实际造成两桌晚到")
	expect(staggered.report.reservations[0].grade == "full" and quick.report.reservations.all(func(order): return order.grade == "full"), "错峰改善牛颊桌，换快菜能让两桌同时达标")
	expect(int(quick.report.fulfillment_bonus) > int(clash.report.fulfillment_bonus), "履约改善带来实收加价")
	print("菜单与履约 %d/%d" % [checks - failures, checks])
	quit(0 if failures == 0 else 1)
