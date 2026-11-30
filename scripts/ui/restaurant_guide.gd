extends Node

const Grid = preload("res://scripts/core/layout.gd")
const Store = preload("res://scripts/core/save_store.gd")
const Bubble = preload("res://scripts/ui/speech_bubble.gd")
const Style = preload("res://scripts/ui/style.gd")
const NAME = "阿禾 · 前厅"
const MERGE = "夜晚左键按住餐桌，抬起后拖到同规格桌上松手。两张单人桌合成双人桌，两张双人桌合成四人桌。"
const EVENT_ENTRY = "新事件会列在日报的「明日预告」。首晚会弹出公告，活动期间可点右上角「重大事件」。"
const HOURS = "21:00 停止来客，00:00 解散店外队伍。店内继续服务，最后一位客人离店后出日报。"
const REPORT_LINES = {
	"ordering": "到「总览」点「在餐厅定位」，看点单积压的桌位。",
	"kitchen": "等餐卡在出餐前。去「总览」定位厨房。",
	"delivery": "菜已到出餐口。去「总览」定位送餐路线。",
	"queue": "有人没能入座。去「总览」定位入口。",
	"": "「总览」的圆环看客人去向，右侧看营业指标。",
}

var app
var profile_path: String
var mode := "ask"
var seen: Dictionary = {}
var stage := ""
var blocks_clock := false
var bubble
var order_id := 0
var guest_id := 0
var highlighted: Control
var original_tint := Color.WHITE
var last_night := -1
var opens_after_tables := false
var report_day := -1
var report_lines: Array[String] = []

func setup(game, path: String) -> void:
	app = game
	profile_path = path
	var saved = Store.read_checkpoint(path)
	mode = str(saved.get("mode", "ask"))
	if saved.get("seen") is Dictionary: seen = saved.seen

func _persist() -> void:
	var error = Store.write_checkpoint({"mode": mode, "seen": seen}, profile_path)
	if not error.is_empty(): app._notice(error, true)

func _mark(key: String) -> void:
	if not seen.has(key):
		seen[key] = true
		_persist()

func start_visit() -> void:
	clear_line()
	last_night = -1
	order_id = 0
	guest_id = 0
	report_day = -1
	report_lines.clear()
	app.world.guide_camera_manual = false
	if app.sim.phase == "NIGHT":
		if app.sim.reservations.enabled():
			night()
		elif not seen.has("tour") and (mode == "on" or (mode == "ask" and app.sim.day == 1)):
			_intro()
		else:
			night()

func skip() -> void:
	clear_line()
	mode = "off"
	_persist()

func replay() -> void:
	clear_line()
	mode = "on"
	seen = {}
	last_night = -1
	order_id = 0
	guest_id = 0
	report_day = -1
	report_lines.clear()
	app.world.guide_camera_manual = false
	_persist()
	if app.sim.phase == "REPORT": app._show_report()
	elif app.sim.reservations.enabled(): _courtyard_welcome()
	else: _intro(true)

func _speaker() -> String:
	if app.sim.phase == "NIGHT": return "preview_waiter_0"
	for worker in app.sim.staff:
		if worker.role == "waiter": return "s_%d" % worker.id
	return ""

func _speaker_cell() -> Vector2:
	if app.sim.phase == "NIGHT":
		var starts = app.sim.layout.get("waiter_starts", [])
		return Grid.vec(starts[0] if not starts.is_empty() else app.sim.layout.waiter_spawn)
	for worker in app.sim.staff:
		if worker.role == "waiter": return worker.pos
	return Grid.vec(app.sim.layout.entrance)

func _fixture(id: String) -> Vector2:
	return Grid.vec(Grid.find(app.sim.layout, id).pos)

func _line(key: String, message: String, seconds := -1.0) -> void:
	if is_instance_valid(bubble): bubble.dismiss()
	stage = key
	bubble = app.world.say(_speaker(), NAME, message, seconds, true)

func clear_line() -> void:
	if is_instance_valid(bubble): bubble.dismiss()
	bubble = null
	stage = ""
	opens_after_tables = false
	blocks_clock = false
	if is_instance_valid(highlighted):
		highlighted.self_modulate = original_tint
	highlighted = null
	app.world.greeting_actor = ""
	app.world.end_guide_shot()

func _highlight(control: Control) -> void:
	highlighted = control
	original_tint = control.self_modulate
	control.self_modulate = Color("ffe19a")

func _process(_delta: float) -> void:
	if not stage.is_empty() and not is_instance_valid(bubble):
		clear_line()

func _intro(from_beginning := false) -> void:
	app.world.greeting_actor = _speaker()
	app.world.guide_shot(_speaker_cell(), 1.55)
	blocks_clock = true
	if mode == "ask" or from_beginning:
		_line("welcome", "老板，我是阿禾。开店后员工会自动接单上菜。先认柜台，再练合桌。")
		bubble.add_choice("跟你看看", _accept, true)
		bubble.add_choice("我自己逛", skip)
	else:
		_counter(seen.has("order_counter"))

func _accept() -> void:
	mode = "on"
	_persist()
	_counter(false)

func _counter(at_pass: bool) -> void:
	app.world.greeting_actor = ""
	var order = _fixture("order")
	var counter = _fixture("pass")
	var target = counter if at_pass else order
	app.world.guide_shot((order + counter) * 0.5, 1.4, [target])
	if at_pass:
		_line("pass_counter", "这是出餐口。厨师在这里放菜，服务员取菜上桌。")
		bubble.add_choice("记住了", _finish_tour, true)
	else:
		_line("order_counter", "这是订单口。服务员送单过来，厨师在这里接单。")
		bubble.add_choice("再看出餐口", _next_counter, true)
	bubble.add_choice("跳过引导", skip)

func _next_counter() -> void:
	_mark("order_counter")
	_counter(true)

func _finish_tour() -> void:
	clear_line()
	_mark("tour")
	if app.sim.phase != "NIGHT": return
	if not seen.has("tables"):
		teach_tables(true)
	else:
		_show_open_prompt()

func _show_open_prompt() -> void:
	var dish = app.sim.recipes[app.sim.menu[0]]
	_line("open", "菜单有%s，一锅 %d 份。点下方「开店」。" % [dish.name, dish.batch_yield], 12)
	_highlight(app.ui.open)

func _practice_pair() -> Array:
	var tables = Grid.facilities(app.sim.layout, "table")
	for seats in [1, 2]:
		for target in tables:
			if Grid.table_size(target) != seats: continue
			for source in tables:
				if source.id == target.id or Grid.table_size(source) != seats: continue
				if app.sim.preview_table_merge(source, target).ok: return [source, target]
	return []

func teach_tables(before_open := false) -> void:
	if app.sim.phase != "NIGHT": return
	clear_line()
	app.world.guide_camera_manual = false
	app.world.cancel_placement()
	app._clear_inspector()
	opens_after_tables = before_open
	var pair = _practice_pair()
	if pair.is_empty():
		_line("tables", MERGE + "\n给合成后的桌椅留出通道。")
	else:
		var start = Grid.vec(pair[0].pos)
		var target = Grid.vec(pair[1].pos)
		app.world.guide_shot((start + target) * .5, 1.18, [start, target])
		var delta = start - target
		var side = "右边" if delta.x > 0 else "左边"
		if absf(delta.y) > absf(delta.x): side = "下方" if delta.y > 0 else "上方"
		_line("tables", "左键按住%s亮起的%s，抬起后拖到另一张亮桌上松手。几人一组就坐几人桌。" % [side, Grid.table_label(Grid.table_size(pair[0]))])
	bubble.add_choice("稍后再试", _finish_tables)

func table_merged(seats: int) -> void:
	if stage != "tables": return
	_mark("tables")
	app.world.end_guide_shot()
	var next = "两张双人桌还能合成四人桌。" if seats == 2 else "记得留几张单人桌和双人桌。"
	_line("tables_done", "合成成功。%s 选中多人桌，点右下角拆分图标或按 %s。" % [next, app.keys.text("split")])
	bubble.add_choice("继续", _finish_tables, true)

func _finish_tables() -> void:
	var before_open = opens_after_tables
	_mark("tables")
	clear_line()
	if before_open: _show_open_prompt()

func opened() -> void:
	if app.sim.reservations.enabled():
		clear_line()
		return
	if mode == "ask" and stage == "welcome":
		skip()
	else:
		clear_line()
		if mode == "on": _mark("tour")
	order_id = 0

func after_step() -> void:
	if app.sim.reservations.enabled(): return
	if mode != "on" or blocks_clock or app.modal_layer != null or seen.has("payment") or app.sim.phase != "DAY": return
	var sim = app.sim
	if not seen.has("guest"):
		for guest in sim.active_customers.values():
			if guest.state in ["READY", "TAKING"]:
				guest_id = guest.id
				app.world.guide_shot(guest.pos, 1.38, [_fixture(guest.seat)])
				_line("guest", "这桌选好菜了，正在等点单。营业已暂停，可以点「查看客人」。")
				blocks_clock = true
				bubble.add_choice("查看客人", _inspect_guest, true)
				bubble.add_choice("继续营业", finish_guest)
				return
	elif not seen.has("delivery"):
		if order_id == 0:
			for order in sim.orders.values():
				if order.supply == "WITH_WAITER" and order.status == "ACTIVE":
					order_id = order.id
					var worker = sim.staff[int(order.delivery_owner) - 1]
					app.world.guide_shot(worker.pos, 1.36, [_fixture(order.seat)])
					_line("delivery", "服务员从出餐口取到菜了，正要送上桌。")
					break
		else:
			var order = sim.orders[order_id]
			if int(order.get("served_tick", -1)) >= 0:
				_mark("delivery")
				clear_line()
			elif order.status != "ACTIVE" or order.supply != "WITH_WAITER":
				order_id = 0
				clear_line()
			elif int(order.delivery_owner) > 0 and app.world.guide_camera_active:
				app.world.guide_target = sim.staff[int(order.delivery_owner) - 1].pos
	if sim.stats.payer_count > 0:
		clear_line()
		_mark("delivery")
		_mark("payment")
		_line("payment", "饭钱到账！顶栏的「今日收入」是当天进账，「持有金币」是可用余额。按 %s 暂停。" % app.keys.text("pause"), 10)
		_highlight(app.ui.income_label)

func _inspect_guest() -> void:
	app._inspect("customer", str(guest_id))
	_line("guest", "右侧能看菜名和状态，等餐时还能看耐心。")
	bubble.add_choice("继续营业", finish_guest, true)

func finish_guest() -> void:
	if stage == "guest":
		_mark("guest")
		clear_line()

func night() -> void:
	if app.sim.reservations.enabled():
		_courtyard_night()
		return
	if mode != "on" or app.sim.phase != "NIGHT" or last_night == app.sim.day: return
	last_night = app.sim.day
	clear_line()
	var sim = app.sim
	if not seen.has("tour"):
		_intro()
		return
	var rent = sim.next_rent()
	var plot = sim.next_land_plot()
	if not seen.has("rent") and int(rent.get("day", -1)) == sim.day:
		_mark("rent")
		_line("rent", "营业结束要交 %d 金币房租。左上角可查，记得留足。" % int(rent.amount), 9)
		_highlight(app.ui.rent_card)
	elif not seen.has("major_event") and not app.major_notice.is_empty():
		_line("major_event", "右上角可看「%s」。有奖励就点「确定并领取」。" % str(app.major_notice.name))
		_highlight(app.ui.major_event)
		bubble.add_choice("查看公告", app._show_major_event, true)
		bubble.add_choice("稍后查看", clear_line)
	elif not seen.has("tables"):
		teach_tables()
	elif sim.decoration_shop_unlocked() and not seen.has("decor_shop"):
		show_new_shop("decor_shop")
	elif sim.trophy_shop_unlocked() and not seen.has("gallery_shop"):
		show_gallery()
	elif sim.purchase_unlocked() and not seen.has("shop_slot"):
		show_new_shop("slot")
	elif plot.get("id") == "kitchen_extension" and sim.day >= int(plot.unlock_day) and not seen.has("plot_kitchen_extension"):
		_mark("plot_kitchen_extension")
		var bounds = plot.bounds
		var cell = Vector2((bounds.left + bounds.right) * 0.5, (bounds.top + bounds.bottom) * 0.5)
		app.world.guide_shot(cell, 1.25, [cell])
		_line("kitchen", _plot_text(plot), 10)
	elif not seen.has("reputation"):
		for key in sim.chapter.upgrade_rules:
			if sim.upgrade_status(key).ok:
				_mark("reputation")
				var cell = _fixture("cashier")
				app.world.guide_shot(cell, 1.25, [cell])
				_line("reputation", "收银台的「招聘与改造」花金币和声望。带锁的灰卡是下一项。", 9)
				break

func _courtyard_welcome() -> void:
	_line("courtyard_booking", "点「预约」选早晚席，再选一道主菜。", 12)
	_highlight(app.ui.reservations)
	bubble.add_choice("安排预约", app._show_reservations, true)

func _courtyard_night() -> void:
	var sim = app.sim
	if mode == "off" or sim.phase != "NIGHT" or last_night == sim.day: return
	last_night = sim.day
	clear_line()
	if sim.day == 1 and not seen.has("courtyard_booking"):
		_courtyard_welcome()
		return
	var tips = {
		3: ["courtyard_supplies", "采购处已开。菜谱可先买进收藏，每晚限购一件。"],
		4: ["courtyard_rear", "后翼包间可接四人桌。排宴席时，记得给员工留送餐通道。"],
		7: ["courtyard_gallery", "展廊已开，默认可摆 %d 件。盲盒花金币，记得留房租。" % int(sim.chapter.initial_attributes.relic_slots)],
		8: ["courtyard_dual", "今天可约两桌。收银台能加一个菜槽，东翼可用闪星扩建。"],
		15: ["courtyard_menu", "采购处新到惠灵顿和布蕾。慢菜宜错峰，甜点会多占一会儿桌。"],
		22: ["courtyard_finale", "压轴邀约已开放。第 24 天起可办，本章选一项。"],
	}
	if tips.has(sim.day) and courtyard_once(tips[sim.day][0]):
		_line(tips[sim.day][0], tips[sim.day][1], 10)

func courtyard_once(key: String) -> bool:
	if mode == "off" or seen.has(key): return false
	_mark(key)
	return true

func courtyard_booking_opened() -> bool:
	if stage == "courtyard_booking": clear_line()
	return courtyard_once("courtyard_booking")

func _plot_text(plot: Dictionary) -> String:
	match str(plot.kind):
		"purchase": return "解锁后可买菜谱和增益。"
		"trophy": return "展廊开放后可用金币开盲盒。"
		"decor": return "用闪星买装饰，摆放时会标出作用范围。"
		"kitchen":
			var stoves = plot.fixtures.filter(func(fixture): return fixture.type == "stove").size()
			return "扩建厨房可添 %d 位厨师、%d 口灶。" % [int(plot.grant_chefs), stoves]
		"tables": return "扩建客席后，给新桌留出送餐通道。"
		_: return "扩建后可在新区域布置设施。"

func plot_note(parent: Control, selected: String) -> void:
	var plot = app.sim.next_land_plot()
	if app.sim.phase != "NIGHT" or plot.is_empty() or app.sim.day < int(plot.unlock_day): return
	if not selected.is_empty() and selected != str(plot.id): return
	inline_note(parent, "plot_" + str(plot.id), _plot_text(plot))

func show_gallery() -> void:
	if mode != "on" or seen.has("gallery_shop") or not app.sim.trophy_shop_unlocked(): return
	clear_line()
	app.world.guide_camera_manual = false
	var shop = Vector2(app.sim.trophy_shop_cell())
	app.world.guide_shot(shop, 1.25, [shop])
	_line("gallery_gift", "展廊默认可摆 %d 个奖杯，摆上才生效。" % int(app.sim.chapter.initial_attributes.relic_slots))
	bubble.add_choice("查看奖杯盲盒", app._show_trophy_shop, true)
	bubble.add_choice("稍后再看", clear_line)

func trophy_shop_opened() -> void:
	if stage == "gallery_gift": clear_line()
	if mode == "on": _mark("gallery_shop")

func show_new_shop(id: String) -> void:
	var flag = "shop_slot" if id == "slot" else "decor_shop"
	if mode != "on" or seen.has(flag): return
	clear_line()
	var cell = _fixture(id)
	app.world.guide_shot(cell, 1.25, [cell])
	var message = "采购处开了，点柜台看今晚商品。" if id == "slot" else "装饰用闪星买。建造背包里可摆放，亮格标出范围。"
	_line(flag, message)
	if id == "slot":
		bubble.add_choice("查看采购处", func(): app._show_purchase_page(), true)
	else:
		bubble.add_choice("查看装饰商店", app._show_decoration_shop, true)
	bubble.add_choice("稍后再看", clear_line)

func shop_opened(id: String) -> void:
	var flag = "shop_slot" if id == "slot" else "decor_shop"
	if stage == flag: clear_line()
	if mode == "on": _mark(flag)

func placement() -> void:
	if mode != "on" or seen.has("placement"): return
	_mark("placement")
	clear_line()
	_line("placement", "点地图空位放下设施，记得留通道。收起的设施可在建造背包找回。", 8)

func event_opened() -> void:
	if stage == "major_event": clear_line()
	if mode == "on": _mark("major_event")

func build_opened() -> void:
	if mode != "on" or seen.has("build_catalog"): return
	_mark("build_catalog")
	if stage.is_empty():
		_line("build", "在下方选物件，点地图放置。隔墙可用左键拖铺。", 9)

func _build_text() -> String:
	return "夜晚点锤子或按 %s 打开建造。选物件后点地图放置，隔墙可左键拖铺。Esc 取消布置或关闭目录。" % app.keys.text("build")

func populate_handbook(parent: VBoxContainer) -> void:
	var groups: Array[String] = []
	for group in app.sim.chapter.guest_groups:
		groups.append("%d 人组从第 %d 天起到店。" % [int(group.size), int(group.from_day)])
	var split = "选中多人桌，点右下角拆分图标或按 %s。" % app.keys.text("split")
	var slots = int(app.sim.chapter.initial_attributes.relic_slots)
	var sections = [
		["合桌与客人组", MERGE + "\n" + "".join(groups) + "几人一组就坐几人桌。多人组缺对应桌型会离开。" + split],
		["重大事件", EVENT_ENTRY],
		["采购处", "夜晚用金币买菜谱或增益，每天只买一件，次夜换货。"],
		["奖杯盲盒", "夜晚用金币开箱，当晚越开越贵，次夜恢复首箱价。天数和累计开箱数越高，越容易出高品质。"],
		["奖杯展廊", "右下角打开「奖杯背包」。展廊默认可摆 %d 个奖杯，摆上才生效。" % slots],
		["建造和布置", _build_text() + "\n设施工具在右下角，悬停图标看名称。采购处、奖杯盲盒和装饰商店也能长按拖动。"],
		["营业与复盘", HOURS + "\n日报「总览」的圆环显示客人去向，有瓶颈时可点「在餐厅定位」。"],
	]
	if app.sim.reservations.enabled():
		sections = [
			["预约排房", "开店前选日期、早晚席和上架主菜。空档能接散客，预约档到点留位。"],
			["菜单和履约", "换掉预约主菜前，先改约或撤单。齐上订单会等菜齐再送，慢菜同档容易排满灶台。"],
			["剧院和专栏", "日报看邀约和补试进度。第 22 天起可选压轴宴席。"],
			["采购处", "每天可购一件，菜谱能直接收入收藏。"],
			["合桌与客人组", MERGE],
			["营业与复盘", HOURS + "\n「预约」页查看逐桌履约结果。"],
		]
	for section in sections:
		var heading = Style.text(section[0], 18, Style.GOLD)
		parent.add_child(heading)
		parent.add_child(Style.text(section[1], 15, Style.INK, true))

func inline_note(parent: Control, key: String, message: String) -> void:
	if mode != "on" or seen.has(key): return
	_mark(key)
	var note = Bubble.new()
	note.name = "GuideNote_" + key
	parent.add_child(note)
	note.set_line(NAME, message, "waiter")

func report_text(report: Dictionary, forecast: String) -> String:
	clear_line()
	if app.sim.reservations.enabled():
		return "日报「预约」页能看哪桌迟到、达到什么品质，以及加了多少金币。" if courtyard_once("courtyard_report") else ""
	if mode != "on": return ""
	if report_day != int(report.day):
		report_day = int(report.day)
		report_lines.clear()
	var focus = str(report.diagnosis.focus)
	if not seen.has("report") or (not focus.is_empty() and not seen.has("report_focus")):
		report_lines.append(REPORT_LINES.get(focus, REPORT_LINES[""]))
		if not focus.is_empty(): _mark("report_focus")
	if not seen.has("report"):
		report_lines.append("零拒客、等餐无扣分且无超时、午夜前完餐达标，各得 1 颗闪星。")
		_mark("report")
	if not forecast.is_empty() and not seen.has("rush"):
		report_lines.append("「明日预告」有客流高峰，次夜左上角也能看。")
		_mark("rush")
	return "\n".join(report_lines)
