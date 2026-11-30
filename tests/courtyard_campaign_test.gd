extends SceneTree

const Sim = preload("res://scripts/core/simulation.gd")
const Catalog = preload("res://scripts/core/catalog.gd")
const Store = preload("res://scripts/core/save_store.gd")
const SEA := "courtyard_seabass"
const RICE := "courtyard_risotto"
const BEEF := "courtyard_beef"
const WELLINGTON := "courtyard_wellington"

var route := "recommend"
var checks := 0
var failures := 0

func _initialize() -> void:
	call_deferred("_run")

func expect(value: bool, message: String) -> void:
	checks += 1
	if not value:
		failures += 1
		push_error(route + " · " + message)

func content() -> Dictionary:
	var data = Catalog.load_all("courtyard_dinner")
	if route == "renewal":
		# A deliberately tighter promise allows the real kitchen to produce a
		# basic completion while still serving every guest.
		for offer in data.chapter.reservations.story.templates:
			if offer.id in ["theater_trial", "theater_single"]:
				offer.terms.serve_seconds = 23
	return data

func quote(sim: Sim, id: String, date: int) -> Dictionary:
	for offer in sim.reservations.offers_on(date, sim.day):
		if offer.id == id: return offer
	return {}

func protect(sim: Sim, room: String) -> void:
	if sim.reservations.booked_slot(sim.day, room, "early").is_empty():
		sim.reservations.set_walk_ins(sim, sim.day, room, "early", false)

func reserve(sim: Sim, id: String, room: String, slot: String, dish: String) -> String:
	var offer = quote(sim, id, sim.day)
	if offer.is_empty():
		expect(false, "第 %d 天开放 %s" % [sim.day, id])
		return ""
	protect(sim, room)
	var result = sim.reservations.plan(sim, offer.key, sim.day, room, slot, dish)
	expect(result.ok, "确认 %s: %s" % [id, result.get("error", "")])
	return str(offer.key) if result.ok else ""

func table(date: int, room: String, slot: String, dish: String) -> Dictionary:
	return {"day": date, "room": room, "slot": slot, "recipe": dish}

func reload(sim: Sim) -> Sim:
	var file = "res://.local/test_checkpoints/courtyard_%s.json" % route
	expect(Store.write_checkpoint(sim.export_state(), file).is_empty(), "写入第 %d 天检查点" % sim.day)
	var restored = Sim.new(content())
	var result = restored.restore_state(Store.read_checkpoint(file))
	expect(result.ok, "读取第 %d 天检查点: %s" % [sim.day, result.get("error", "")])
	if not result.ok: return sim
	var expected = JSON.parse_string(JSON.stringify(sim.reservations.story.state))
	expect(restored.gold == sim.gold and restored.reservations.story.state == expected, "读档保留金币、引荐和报价状态")
	return restored

func manage(sim: Sim) -> void:
	var day = sim.day
	if day in [3, 7] or (route != "regular" and day in [11, 15]):
		expect(sim.upgrade("waiters").ok, "使用正常资源招聘服务员")
	if day == 8:
		expect(sim.upgrade("menu_slots").ok, "第 8 天使用金币和声望开启第 3 槽")
		if route != "regular":
			expect(sim.unlock_land_plot("second_private_dining").ok, "第 8 天用闪星开放第二包间")
	if (route != "regular" and day in [8, 16]) or (route == "regular" and day == 18):
		var result = sim.upgrade("chefs")
		expect(result.ok, "使用正常资源招聘厨师")
		if result.ok:
			var cell = Vector2i(12 if sim.attributes.chefs == 3 else 14, 2)
			expect(sim.move_facility(result.facility_id, cell).ok, "厨房可摆放新增灶台")
	if day == 3: expect(sim.purchase_unlocked(), "第 3 天采购处开放")
	if day in [4, 15, 16]:
		var dish = {4: BEEF, 15: WELLINGTON, 16: "courtyard_brulee"}[day]
		expect(sim.shop[0].id == dish and sim.buy_offer(0, -1, true).ok, "第 %d 天可购 %s" % [day, dish])
		if day == 15:
			expect(sim.change_menu(2, BEEF if route in ["regular", "renewal"] else WELLINGTON).ok, "安排作家试菜菜单")

func play_recommend(sim: Sim) -> Sim:
	var book = sim.reservations
	match sim.day:
		6: reserve(sim, "theater_trial", "garden", "early", RICE)
		8:
			var offer = quote(sim, "theater_double", 8)
			expect(not offer.is_empty(), "试席达标后有双桌正式报价")
			if offer.is_empty(): return sim
			var before = table(8, "rear", "early", RICE)
			var after = table(8, "rear", "late", RICE)
			var proposal = book.confirm_contract(sim, str(offer.key), [before, after])
			expect(proposal.ok and proposal.get("negotiation", false) and book.orders_on(8).is_empty() and sim.weather_for().id == "thunderstorm", "早晚双桌正式确认前触发雷雨改期")
			sim = reload(sim)
			book = sim.reservations
			expect(not book.confirm_contract(sim, str(offer.key), [before, after]).ok and book.orders_on(8).is_empty(), "雷雨读档后仍不能确认被取消的早席")
			protect(sim, "rear")
			var moved = table(9, "rear", "late", RICE)
			expect(book.confirm_contract(sim, str(offer.key), [after, moved]).ok, "一桌顺延，两桌合同原子确认")
		9: protect(sim, "rear")
		10:
			var offer = quote(sim, "theater_regular", 10)
			expect(not offer.is_empty() and not book.plan(sim, str(offer.key), 10, "rear", "early", RICE).ok, "剧院常约次日开放且仅接受晚席")
			reserve(sim, "theater_regular", "rear", "late", RICE)
		15: reserve(sim, "writer_visit", "garden", "early", WELLINGTON)
		16, 17, 18:
			var planned = reserve(sim, "writer_recommendation", "garden", "early", WELLINGTON)
			expect(not planned.is_empty() and not sim.remove_menu(2).ok, "三天推荐各有一张指定菜，该菜占用菜单槽")
		22:
			expect(not quote(sim, "theater_finale", 24).is_empty() and not quote(sim, "menu_finale", 24).is_empty(), "两条高价压轴选项都能解锁")
			expect(quote(sim, "menu_finale", 23).is_empty(), "压轴只能排第 24 天起")
		24:
			var offer = quote(sim, "menu_finale", 24)
			if not offer.is_empty():
				protect(sim, "garden")
				var early = table(24, "garden", "early", WELLINGTON)
				var late = table(24, "garden", "late", WELLINGTON)
				expect(not book.confirm_contract(sim, str(offer.key), [early, early]).ok, "同一隔间的两桌不能重复同档")
				expect(book.confirm_contract(sim, str(offer.key), [early, late]).ok, "同一菜槽供两桌压轴品鉴")
				expect(quote(sim, "regular_finale", 24).is_empty() and quote(sim, "theater_finale", 24).is_empty(), "只可确认一种压轴")
	return sim

func play_renewal(sim: Sim) -> void:
	var book = sim.reservations
	match sim.day:
		6: reserve(sim, "theater_trial", "garden", "early", RICE)
		8:
			expect(quote(sim, "theater_double", 8).is_empty(), "试席基础完成只给单桌报价")
			reserve(sim, "theater_single", "rear", "early", RICE)
		9: reserve(sim, "theater_renewal", "rear", "late", RICE)
		10: reserve(sim, "theater_regular", "rear", "late", RICE)
		15: reserve(sim, "writer_visit", "garden", "early", BEEF)
		16:
			var offer = quote(sim, "writer_tasting", 16)
			expect(not offer.is_empty() and book.main_choices(sim, str(offer.key)) == [BEEF], "作家基础品质只发同菜单桌试吃")
			expect(sim.grant_buff("great_value", 1).ok, "用已有品质增益模拟提升同一道菜")
			reserve(sim, "writer_tasting", "garden", "early", BEEF)
		17, 18:
			expect(sim.grant_buff("great_value", 1).ok, "提高指定菜的到桌品质")
			reserve(sim, "writer_recommendation", "garden", "early", BEEF)
		24:
			var closing = quote(sim, "theater_finale", 24)
			expect(not closing.is_empty(), "完成续约和常约仍能开剧院闭幕宴")
			if closing.is_empty(): return
			protect(sim, "rear")
			protect(sim, "east")
			var first = table(24, "rear", "early", RICE)
			var second = table(24, "east", "early", RICE)
			expect(book.confirm_contract(sim, str(closing.key), [first, second]).ok, "闭幕宴用两个包间同时开席")

func play_retry(sim: Sim) -> void:
	var book = sim.reservations
	match sim.day:
		6, 9:
			var trial = reserve(sim, "theater_trial", "garden", "early", RICE)
			if sim.day == 6 and not trial.is_empty(): expect(book.cancel(sim, trial).ok, "撤掉首场试席")
		11, 14:
			var formal = reserve(sim, "theater_single", "rear", "early", RICE)
			if sim.day == 11 and not formal.is_empty(): expect(book.cancel(sim, formal).ok, "正式宴席未完成走补试")
		15: expect(quote(sim, "writer_visit", 15).is_empty(), "第 14 天收到引荐须等到第 16 天")
		16: reserve(sim, "writer_visit", "garden", "early", SEA)
		19, 25: reserve(sim, "writer_visit", "garden", "early", WELLINGTON)
		20, 26, 27: reserve(sim, "writer_recommendation", "garden", "early", WELLINGTON)
		24:
			reserve(sim, "regular_finale", "garden", "early", RICE)
			reserve(sim, "business", "rear", "late", RICE)

func verify_report(sim: Sim) -> void:
	var report = sim.last_report
	var day = sim.day
	var story = sim.reservations.story.state
	if day == 5: expect(report.story_notices.any(func(line): return "双人试席" in line), "第 5 天日报预告试席")
	if route == "recommend":
		if day == 8:
			expect(report.reservations[0].grade == "full" and report.fulfillment_bonus == 0 and int(story.introduction) == 0, "跨日首桌只有餐费和品质，未重复发合同加价")
		if day == 9:
			expect(report.fulfillment_bonus == 360 and int(story.introduction) == 9 and report.contracts.size() == 1, "跨日末桌结算一次并产生引荐")
		if day == 15:
			expect(report.reservations[0].quality >= 1.65 and not story.recommendation.is_empty(), "作家实吃招牌菜达到推荐品质")
	if route == "renewal":
		if day in [6, 8, 15]:
			expect(report.reservations[0].grade == "partial" and report.fulfillment_bonus == 0, "基础完成只收餐费和品质溢价")
		if day == 16: expect(report.reservations[0].grade == "full" and not story.recommendation.is_empty(), "指定菜试吃成功后开启推荐")
	if route == "retry" and day in [6, 11, 16, 22]:
		expect(story.retry.get("count", -1) == 0 and int(story.retry.get("from_day", 0)) == day + 1, "失败当日不计补试进度")
	if route == "retry" and day == 16:
		expect(report.reservations[0].grade == "failed" and report.reservations[0].completed_servings == 2, "作家吃完了菜，低于基础品质仍进入补试")
	if route == "retry" and day == 27:
		expect(bool(story.recommendation.get("qualified", false)), "推荐不足后复访，可重新累计并达标")
	if route == "retry" and day in [7, 12, 17]:
		expect(story.retry.count == 1, "第一张日常订单增加一次补试进度")
	if route == "retry" and day in [8, 13, 18]:
		expect(story.retry.is_empty() and report.story_notices.any(func(line): return "已收到补试" in line), "第二张日常订单开放补试")
	if day == 15:
		expect(sim.arrival_plan.any(func(visit): return visit.type == "courtyard_connoisseur"), "第 15 天首批品鉴熟客到店")
	if day == (28 if route == "regular" else 24):
		expect(str(story.finale_grade) == "full", "选择的压轴宴席实际完成")
		if route == "regular": expect(report.reservations[0].room == "前厅双人席", "常客答谢席可选前厅双人席，并可排在最后一天")
		if route == "renewal":
			expect(report.fulfillment_bonus == 680 and report.reservations.size() == 2, "两个独立包间完成高额同档合同")
	if day >= 7 and day % 7 == 0:
		expect(report.rent_ok and int(report.rent_amount) > 0 and sim.gold > 0, "房租后仍有现金")
		print(route, " day=", day, " rent=", report.rent_amount, " cash=", sim.gold)

func verify_tasting_miss() -> void:
	var sim = Sim.new(content())
	sim.day = 16
	sim._open_scheduled_plots()
	sim.owned_recipes.append(BEEF)
	sim.change_menu(0, BEEF)
	sim.reservations.story._publish("writer_tasting", 16, 16, -1, BEEF)
	reserve(sim, "writer_tasting", "garden", "early", BEEF)
	expect(sim.start_day().ok, "可以用指定菜开店")
	while sim.phase == "DAY" and sim.tick < sim.midnight_ticks + 4000: sim.step()
	expect(sim.phase == "REPORT" and sim.reservations.story.state.retry.get("stage", "") == "review" and sim.last_report.get("fulfillment_bonus", -1) == 0, "单桌试吃未达标，转入作家复访补试")

func verify_failed_finale() -> void:
	var sim = Sim.new(content())
	sim.day = 28
	sim.gold = 50000
	sim._open_scheduled_plots()
	sim.reservations.story.open_day(28)
	var key = reserve(sim, "regular_finale", "garden", "early", RICE)
	expect(not key.is_empty() and sim.reservations.cancel(sim, key).ok and sim.start_day().ok, "章末撤掉压轴后仍可开店")
	while sim.phase == "DAY" and sim.tick < sim.midnight_ticks + 4000: sim.step()
	expect(sim.last_report.get("result") == "WIN" and sim.last_report.get("chapter_review", {}).get("grade") == "failed" and sim.last_report.get("fulfillment_bonus", -1) == 0, "付清房租后通关，失败的压轴仍影响章末评价且不奖励")

func _run() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--route="): route = arg.get_slice("=", 1)
	var data = content()
	expect(data.errors.is_empty(), "目录配置可加载")
	if not data.errors.is_empty():
		quit(1)
		return
	if route == "renewal": verify_tasting_miss()
	if route == "regular": verify_failed_finale()
	var sim = Sim.new(data)
	for day in range(1, 29):
		manage(sim)
		match route:
			"recommend": sim = play_recommend(sim)
			"renewal": play_renewal(sim)
			"retry": play_retry(sim)
			"regular":
				if day == 28: reserve(sim, "regular_finale", "front_pair", "early", RICE)
		if sim.reservations.orders_on(day).is_empty():
			reserve(sim, "anniversary", "garden", "early", RICE)
		var result = sim.start_day()
		expect(result.ok, "第 %d 天可正常开店: %s" % [day, result.get("error", "")])
		if not result.ok: break
		while sim.phase == "DAY" and sim.tick < sim.midnight_ticks + 4000: sim.step()
		expect(sim.phase == "REPORT" and sim.invariant_errors().is_empty(), "第 %d 天正常结算且食物守恒" % day)
		if sim.phase != "REPORT": break
		verify_report(sim)
		if failures > 0:
			print("DAY ", day, " tables=", sim.last_report.reservations, " notices=", sim.last_report.story_notices)
		if day in [8, 9, 15, 17, 24, 28]: sim = reload(sim)
		if day < 28:
			var next = sim.continue_night()
			expect(next.ok, "进入下一营业日")
			if not next.ok: break
	expect(sim.day == 28 and sim.last_report.get("result") == "WIN" and sim.last_report.get("chapter_review", {}).get("grade") == "full", "第 28 天通关并显示压轴评价")
	print("%s %d/%d final=%s" % [route, checks - failures, checks, sim.last_report.get("chapter_review", {})])
	quit(0 if failures == 0 else 1)
