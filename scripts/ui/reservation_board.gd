extends VBoxContainer

const Book = preload("res://scripts/core/reservation_book.gd")
const Style = preload("res://scripts/ui/style.gd")
const Rules = preload("res://scripts/core/rules.gd")

signal command_requested(action: String, data: Dictionary)

var sim
var guide
var introductory_help := false
var selection_help := {}
var book: Book
var date: int
var guest_count := 0
var room_type := ""
var selected := ""
var main_recipe := ""
var draft: Array = []
var replacing: Array = []
var target_room := ""
var target_slot := ""
var live_rows: Array[Dictionary] = []

func populate(active_sim, focus_day: int, tutorial = null) -> void:
	sim = active_sim
	book = sim.reservations
	guide = tutorial
	introductory_help = guide != null and sim.phase == "NIGHT" and guide.courtyard_booking_opened()
	date = focus_day
	_render()

func refresh(reset_selection := false) -> void:
	if reset_selection:
		selected = ""
		draft.clear()
		replacing.clear()
		introductory_help = false
		_clear_target()
	_render()

func negotiation() -> void:
	var storm = book.story.state.storm
	selected = str(storm.key)
	replacing.clear()
	date = int(storm.day)
	var late = storm.tables.filter(func(row): return row.slot == "late")
	draft = late.duplicate(true)
	draft[0].key = ""
	main_recipe = str(draft[0].recipe)
	_clear_target()
	_render()

func _clear_target() -> void:
	target_room = ""
	target_slot = ""

func _render() -> void:
	var focus = get_viewport().gui_get_focus_owner()
	var focus_name = str(focus.name) if focus != null and is_ancestor_of(focus) else ""
	for child in get_children():
		remove_child(child)
		child.queue_free()
	live_rows.clear()
	var toolbar = HBoxContainer.new()
	add_child(toolbar)
	var dates = []
	for value in range(sim.day, book.latest_date(sim.day) + 1):
		dates.append(["第 %d 天%s" % [value, " · 今天" if value == sim.day else ""], value])
	_picker(toolbar, "ReservationDate", "营业日", dates, date, _change_date)
	var planning = sim.phase == "NIGHT"
	if planning:
		_picker(toolbar, "ReservationGuests", "人数", [["全部人数", 0], ["2 人", 2], ["4 人", 4]], guest_count, _filter_guests)
		_picker(toolbar, "ReservationRoomType", "房型", [["全部房型", ""], ["临庭院", "courtyard"], ["独立包间", "private"], ["前厅", "front"]], room_type, _filter_type)
	var spacer = Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	toolbar.add_child(spacer)
	var count = Style.text("已约 %d / %d 桌" % [book.orders_on(date).size(), book.daily_limit(date)], 15, Style.GOLD)
	count.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	toolbar.add_child(count)

	if planning:
		add_child(Style.text(sim.courtyard_outlook(date), 13, Style.MUTED))
		if introductory_help:
			add_child(Style.text("阿禾 · 选卡、定场次，再选主菜。确认后菜谱会锁在菜单上。", 13, Style.GREEN, true))
		var retry = book.story.state.retry
		if not retry.is_empty() and sim.day >= int(retry.from_day) and sim.day < book.chapter_days:
			add_child(Style.text("补试进度 · 已按约完成 %d / %d 张日常预约" % [int(retry.count), int(book.story.config.retry_bookings)], 13, Style.GOLD))
		var upcoming = book.story.upcoming_date(sim.day, date, book.latest_date(sim.day))
		if upcoming > 0:
			var jump = Style.button("查看第 %d 天的新邀约" % upcoming)
			jump.name = "UpcomingBanquet"
			jump.pressed.connect(_change_date.bind(upcoming))
			add_child(jump)
		var storm = book.story.state.storm
		if int(storm.get("day", 0)) >= sim.day and (str(storm.get("key", "")) == selected or int(storm.day) == date):
			add_child(Style.text("雷雨改期 · 剧院取消早席。可改为同晚席、顺延一桌，或改接单桌。", 14, Style.GOLD, true))
	var columns = HBoxContainer.new()
	columns.add_theme_constant_override("separation", 14)
	add_child(columns)
	var grid = _panel(columns, Style.BG, Color("51696a"), 10)
	grid.get_parent().size_flags_horizontal = Control.SIZE_EXPAND_FILL
	grid.add_child(_room_header())
	for room in book.rooms():
		if date >= int(room.get("from_day", 1)): _add_room_row(grid, room, planning)
	if planning:
		_add_offers(columns)
	else:
		_add_read_only(columns)
		refresh_live()
	_restore_focus(focus_name)

func _restore_focus(focus_name: String) -> void:
	var next = find_child(focus_name, true, false) if not focus_name.is_empty() else null
	if next is BaseButton and not next.disabled: next.grab_focus.call_deferred()

func _picker(parent: Container, node_name: String, caption: String, items: Array, value, changed: Callable) -> void:
	var row = VBoxContainer.new()
	row.add_theme_constant_override("separation", 3)
	parent.add_child(row)
	row.add_child(Style.text(caption, 12, Style.MUTED))
	var picker = OptionButton.new()
	picker.name = node_name
	picker.custom_minimum_size = Vector2(132, 34)
	picker.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	for item in items:
		var index = picker.item_count
		picker.add_item(item[0])
		picker.set_item_metadata(index, item[1])
		if item[1] == value: picker.select(index)
	row.add_child(picker)
	picker.item_selected.connect(func(index): changed.call(picker.get_item_metadata(index)))

func _change_date(value: int) -> void:
	date = value
	if sim.phase != "NIGHT": selected = ""
	_clear_target()
	_render()

func _filter_guests(value: int) -> void:
	guest_count = value
	_keep_matching_selection()
	_render()

func _filter_type(value: String) -> void:
	room_type = value
	_keep_matching_selection()
	_render()

func _keep_matching_selection() -> void:
	if not selected.is_empty() and not book.records.has(selected) and not _matches(book.offer_for(selected)):
		selected = ""
		draft.clear()
		replacing.clear()
		_clear_target()

func _matches(offer: Dictionary) -> bool:
	return (guest_count == 0 or int(offer.size) == guest_count) and (room_type.is_empty() or str(offer.room_type) == room_type or room_type in offer.get("other_room_types", []))

func _type_label(type: String) -> String:
	return {"courtyard": "临庭院", "private": "独立包间", "front": "前厅"}.get(type, type)

func _panel(parent: Container, fill: Color, border: Color, inset: int) -> VBoxContainer:
	var panel = PanelContainer.new()
	panel.add_theme_stylebox_override("panel", Style.box(fill, border, 8, inset))
	parent.add_child(panel)
	var stack = VBoxContainer.new()
	stack.add_theme_constant_override("separation", 5)
	panel.add_child(stack)
	return stack

func _room_header() -> HBoxContainer:
	var row = HBoxContainer.new()
	var heading = Style.text("房间", 14, Style.MUTED)
	heading.custom_minimum_size.x = 133
	row.add_child(heading)
	for slot in book.slots():
		var caption = Style.text("%s  %s" % [slot.name, Book.time_text(int(slot.minute))], 16, Style.GOLD)
		caption.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		caption.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		caption.custom_minimum_size.x = 207
		row.add_child(caption)
	return row

func _add_room_row(parent: VBoxContainer, room: Dictionary, planning: bool) -> void:
	var row = HBoxContainer.new()
	parent.add_child(row)
	var summary = VBoxContainer.new()
	summary.custom_minimum_size.x = 133
	summary.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	summary.add_theme_constant_override("separation", 4)
	row.add_child(summary)
	summary.add_child(Style.text(room.name, 16))
	summary.add_child(Style.text("%d 人 · %s" % [int(room.capacity), _type_label(str(room.type))], 12, Style.MUTED))
	var issue = book.room_issue(sim.layout, room)
	if not book.room_open(sim.layout, room):
		var plots = sim.chapter.land_plots
		var index = plots.find_custom(func(plot): return plot.id == room.plot)
		if index >= 0:
			var plot = plots[index]
			var day_cost = "第 %d 天扩建" % int(plot.unlock_day)
			var stars = int(plot.star_cost)
			if stars > 0: day_cost += " · %d 闪星" % stars
			summary.add_child(Style.text(day_cost, 12, Style.GOLD))
	for slot in book.slots():
		_add_slot(row, room, slot, issue, planning)

func _add_slot(row: HBoxContainer, room: Dictionary, slot: Dictionary, issue: String, planning: bool) -> void:
	var order = book.booked_slot(date, room.id, slot.id)
	var focused = (target_room == room.id and target_slot == slot.id) or (not planning and order.get("key", "") == selected and not selected.is_empty())
	var booked = not order.is_empty()
	var conflict = booked and not issue.is_empty()
	var pending = draft.any(func(row): return int(row.day) == date and row.room == room.id and row.slot == slot.id)
	var border = Style.RED.darkened(.27) if conflict else (Style.GOLD.darkened(.30) if focused or booked or pending else Color("4b6768"))
	var fill = Color("4b3e37") if conflict else (Color("3e4d43") if focused else Style.PANEL)
	var cell = _panel(row, fill, border, 8)
	var frame = cell.get_parent()
	frame.custom_minimum_size.x = 207
	frame.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var action = Style.button("已有预约" if booked else "空档", focused)
	action.name = "RoomSlot_%s_%s" % [room.id, slot.id]
	action.alignment = HORIZONTAL_ALIGNMENT_LEFT
	action.custom_minimum_size.y = 32
	action.add_theme_font_size_override("font_size", 14)
	if focused: action.add_theme_color_override("font_focus_color", Color("213325"))
	cell.add_child(action)
	var detail = Style.text("", 12, Style.MUTED, true)
	cell.add_child(detail)
	var choice = Style.text("", 12, Style.GREEN, true)
	cell.add_child(choice)
	if pending:
		action.text = "第 1 桌 · 草稿"
		action.disabled = true
		detail.text = "等待两桌一起确认"
		choice.hide()
	elif booked:
		var offer = book.offer_for(str(order.key))
		action.text = offer.name
		var times = book.forecast(sim, str(order.key), str(slot.id), str(room.id))
		detail.text = "%s 离席 · %s 清台（预计）" % [Book.time_text(times.leave), Book.time_text(times.clear)]
		var warning = book.timing_warning(sim, str(order.key), date, str(room.id), str(slot.id))
		if warning.is_empty(): warning = book.kitchen_warning(sim, str(order.key), date, str(slot.id), str(order.recipe))
		choice.text = ("预约冲突 · " + issue) if conflict else (warning if not warning.is_empty() else "%s 起留位" % Book.time_text(book.hold_minute(sim, slot)))
		action.tooltip_text = sim.recipes[order.recipe].name
		if conflict or not warning.is_empty(): choice.add_theme_color_override("font_color", Style.RED)
		if order.key in replacing:
			var constraint = _slot_issue(room, slot)
			action.disabled = not constraint.is_empty()
			action.tooltip_text = constraint if action.disabled else "为整单选用这档"
			if not action.disabled: action.pressed.connect(_choose_slot.bind(str(room.id), str(slot.id)))
		else:
			action.pressed.connect(_select_order.bind(str(order.key)))
	elif not issue.is_empty():
		action.text = "待开放" if not book.room_open(sim.layout, room) else "房间不可用"
		action.disabled = true
		detail.text = issue
		choice.hide()
	else:
		var allows = book.walk_ins_allowed(date, str(room.id), str(slot.id))
		var plan_issue = _slot_issue(room, slot) if planning and not selected.is_empty() else ""
		action.text = ("已选此场" if focused else "空档") if planning else "未预约"
		action.disabled = not planning or selected.is_empty() or not plan_issue.is_empty()
		action.tooltip_text = plan_issue if not plan_issue.is_empty() else "选择此场次"
		if not action.disabled: action.pressed.connect(_choose_slot.bind(str(room.id), str(slot.id)))
		if planning:
			detail.hide()
			choice.hide()
			var toggle = Style.button("接散客" if allows else "保留空档")
			toggle.name = "WalkIns_%s_%s" % [room.id, slot.id]
			toggle.custom_minimum_size.y = 30
			toggle.add_theme_font_size_override("font_size", 12)
			toggle.tooltip_text = "点击改为保留空档" if allows else "点击允许散客入座"
			toggle.pressed.connect(_walk_ins.bind(str(room.id), str(slot.id), not allows))
			cell.add_child(toggle)
		else:
			detail.text = "可接散客" if allows else "保留空档"
			choice.hide()
	if not planning and date == sim.day and issue.is_empty():
		live_rows.append({"room": room, "slot": slot, "order": order, "detail": detail, "status": choice})

func _slot_issue(room: Dictionary, slot: Dictionary) -> String:
	return book.plan_issue(sim, selected, date, str(room.id), str(slot.id), main_recipe, draft, replacing)

func _order_terms(side: VBoxContainer, terms: Dictionary, slot: Dictionary = {}) -> void:
	var deadline = "开席后 %d 秒内上菜" % int(terms.serve_seconds)
	if not slot.is_empty():
		var serve_tick = sim.tick_at_clock(float(slot.minute)) + Rules.ticks(float(terms.serve_seconds), sim.tick_ms)
		deadline = "%s 前上菜" % Book.time_text(sim.minute_at_tick(serve_tick))
	var condition = "%s · 品质 %d%%" % [deadline, roundi(float(terms.quality_min) * 100.0)]
	if float(terms.sync_seconds) > 0.0: condition += " · 齐上 %d 秒" % int(terms.sync_seconds)
	side.add_child(Style.text(condition, 12, Style.MUTED, true))
	side.add_child(Style.text("带位宽限 %d 秒 · 最长等位 %d 秒" % [int(book.config.seat_grace_seconds), int(book.config.max_wait_seconds)], 12, Style.MUTED))

func _add_read_only(columns: HBoxContainer) -> void:
	var side = _panel(columns, Style.PANEL, Color("64786c"), 11)
	side.get_parent().custom_minimum_size.x = 302
	side.add_child(Style.text("预约条款", 17, Style.GOLD))
	var order = book.records.get(selected, {})
	if order.is_empty():
		side.add_child(Style.text("点已预约的场次，查看这桌的主菜与上菜要求。", 13, Style.MUTED, true))
		return
	var offer = book.offer_for(selected)
	var slot = book.slot_for(str(order.slot))
	side.add_child(Style.text(str(offer.name), 16, Style.INK))
	side.add_child(Style.text("%s · %s · %d 人" % [book.room_for(str(order.room)).name, slot.name, int(offer.size)], 13, Style.MUTED))
	side.add_child(Style.text(str(sim.recipes[order.recipe].name), 15, Style.INK))
	_order_terms(side, order.terms, slot)
	var shared = int(offer.get("tables", 1)) == 2
	var reward = int(offer.reward) if shared else int(order.terms.bonus)
	side.add_child(Style.text(("整单按约加 %d 金币" if shared else "按约加 %d 金币") % reward, 13, Style.GOLD))

func refresh_live() -> void:
	if sim.phase != "DAY": return
	for row in live_rows:
		var status = book.service_status(sim, row.room, row.slot, row.order)
		var label: Label = row.status if not row.order.is_empty() else row.detail
		label.text = status.text
		label.add_theme_color_override("font_color", Style.RED if status.tone == "risk" else (Style.GOLD if status.tone == "active" else Style.MUTED))

func _add_offers(columns: HBoxContainer) -> void:
	var side = _panel(columns, Style.PANEL, Color("64786c"), 11)
	side.get_parent().custom_minimum_size.x = 302
	if book.records.has(selected) or not replacing.is_empty():
		var back = Style.button("返回待约列表")
		back.name = "BackToOffers"
		back.custom_minimum_size.y = 32
		back.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
		back.pressed.connect(refresh.bind(true))
		side.add_child(back)
		_add_editor(side)
		return
	side.add_child(Style.text("待确认预约", 17, Style.GOLD))
	var scroller = ScrollContainer.new()
	scroller.custom_minimum_size.y = 112 if not selected.is_empty() else 192
	scroller.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	side.add_child(scroller)
	var list = VBoxContainer.new()
	list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	list.add_theme_constant_override("separation", 4)
	scroller.add_child(list)
	var shown = 0
	for offer in book.offers_on(date, sim.day):
		if book.records.has(offer.key) or not _matches(offer): continue
		shown += 1
		var types = [_type_label(str(offer.room_type))]
		for alternate in offer.get("other_room_types", []): types.append(_type_label(str(alternate)))
		var subtitle = "%d 人 · %s" % [int(offer.size), " / ".join(types)]
		if int(offer.get("tables", 1)) == 2: subtitle = "两桌 · 每桌 " + subtitle
		if offer.has("stage"): subtitle += " · 邀约"
		var card = Style.button("%s\n%s" % [offer.name, subtitle], selected == offer.key)
		card.name = "Offer_" + str(offer.id)
		card.alignment = HORIZONTAL_ALIGNMENT_LEFT
		card.custom_minimum_size.y = 48
		card.add_theme_font_size_override("font_size", 14)
		card.pressed.connect(_select_order.bind(str(offer.key)))
		list.add_child(card)
	scroller.visible = shown > 0
	if shown == 0: side.add_child(Style.text("没有符合条件的待确认预约", 13, Style.MUTED, true))
	_add_editor(side)

func _add_editor(side: VBoxContainer) -> void:
	side.add_child(HSeparator.new())
	if selected.is_empty():
		side.add_child(Style.text("选一张预约卡，再点左侧空档。已约场次可直接改期或撤单。", 13, Style.MUTED, true))
		return
	var offer = book.offer_for(selected)
	var order = book.records.get(selected, {})
	if selection_help.has(selected):
		side.add_child(Style.text(selection_help[selected], 13, Style.GREEN, true))
	side.add_child(Style.text(offer.name, 16, Style.INK))
	var shared = int(offer.get("tables", 1)) == 2
	var multi = order.is_empty() and shared
	var has_target = not target_room.is_empty()
	var proposed: Array = []
	if shared and has_target:
		var table = {"day": date, "room": target_room, "slot": target_slot}
		if not order.is_empty():
			proposed = book.contract_tables(selected).map(func(row): return table if row.key == selected else row)
		elif not draft.is_empty():
			proposed = [draft[0], table]
	var schedule_issue = book.story.schedule_issue(offer, proposed) if not proposed.is_empty() else ""
	var quoted = book.story.price(offer, proposed) if not proposed.is_empty() and schedule_issue.is_empty() else int(offer.get("reward", 0))
	if order.is_empty():
		if not replacing.is_empty():
			side.add_child(Style.text("整单改期 · 依次选两桌的新场次", 13, Style.GOLD))
		elif offer.has("stage"):
			var first = maxi(sim.day, int(offer.from_day))
			var last = mini(book.latest_date(sim.day), int(offer.until_day))
			side.add_child(Style.text("可订第 %d–%d 天 · 第 %d 天截止" % [first, last, int(offer.confirm_by)], 12, Style.MUTED))
		var accepted_slots: Array = []
		var eligible = offer.get("slots", [])
		for slot in book.slots():
			if not eligible.is_empty() and slot.id not in eligible: continue
			if offer.get("stage", "") == "formal" and date == book.story.storm_day() and slot.id == "early": continue
			accepted_slots.append("%s %s" % [slot.name, Book.time_text(int(slot.minute))])
		side.add_child(Style.text(" / ".join(accepted_slots), 12, Style.MUTED, true))
	if multi and not draft.is_empty():
		var row = draft[0]
		side.add_child(Style.text("第 1 桌 · 第 %d 天 %s %s" % [int(row.day), book.room_for(str(row.room)).name, book.slot_for(str(row.slot)).name], 13, Style.GREEN, true))
		var reset = Style.button("重排第一桌")
		reset.pressed.connect(_reset_draft)
		side.add_child(reset)
	if offer.get("quality_member", "") == "lead":
		side.add_child(Style.text("作家到桌品质 · 基础 %d%% / 推荐 %d%%" % [roundi(float(book.story.config.review_basic) * 100), roundi(float(book.story.config.review_recommended) * 100)], 12, Style.GOLD))
	var choices = book.main_choices(sim, selected)
	var items = choices.map(func(id): return [sim.recipes[id].name, id])
	if not items.is_empty():
		_picker(side, "ReservationMain", "%d 人主菜" % int(offer.size), items, main_recipe, _choose_main)
		var base = sim.meal_price(main_recipe, 1.0, sim.effective_modifiers(), sim.guest_defs[offer.guest]) * int(offer.size)
		var quote = "餐费约 %d · 按约加 %d 金币" % [base, int(offer.terms.bonus)]
		if multi:
			quote = "每桌餐费约 %d · 整单加 %d" % [base, int(offer.terms.bonus)]
			if not proposed.is_empty() and schedule_issue.is_empty():
				quote = "每桌餐费约 %d · 本次整单加 %d" % [base, quoted]
			elif offer.has("same_slot_bonus"):
				quote += " · 同档加 %d" % int(offer.same_slot_bonus)
		elif shared:
			quote = "本桌餐费约 %d · 整单按约加 %d 金币" % [base, quoted]
		side.add_child(Style.text(quote, 12, Style.GOLD, true))
	else:
		side.add_child(Style.text("请先上架这张预约接受的主菜", 13, Style.RED, true))
	if not order.is_empty():
		side.add_child(Style.text("原场次 · 第 %d 天 %s %s" % [int(order.day), book.room_for(str(order.room)).name, book.slot_for(str(order.slot)).name], 13, Style.MUTED, true))
	if has_target:
		side.add_child(Style.text("第 %d 天 · %s %s" % [date, book.room_for(target_room).name, book.slot_for(target_slot).name], 14, Style.GREEN, true))
		var times = book.forecast(sim, selected, target_slot, target_room, main_recipe)
		side.add_child(Style.text("%s 离席 · %s 清台（预计）" % [Book.time_text(times.leave), Book.time_text(times.clear)], 12, Style.MUTED))
		_order_terms(side, offer.terms, book.slot_for(target_slot))
		var warning = book.timing_warning(sim, selected, date, target_room, target_slot, main_recipe, draft, replacing)
		if warning.is_empty(): warning = book.kitchen_warning(sim, selected, date, target_slot, main_recipe, draft, replacing)
		if not warning.is_empty(): side.add_child(Style.text(warning, 12, Style.RED, true))
	else:
		_order_terms(side, offer.terms)
		side.add_child(Style.text("选择日期和空档" if order.is_empty() else "选择新日期或空档改期", 13, Style.MUTED))
	if not schedule_issue.is_empty(): side.add_child(Style.text(schedule_issue, 12, Style.RED, true))
	var caption = "确认预约" if order.is_empty() else "保存调整"
	if multi:
		caption = "排下第一桌" if draft.is_empty() else ("确认整单改期" if not replacing.is_empty() else "确认整单")
	var enter = Style.button(caption, true)
	enter.name = "ConfirmReservation" if order.is_empty() else "RescheduleReservation"
	enter.disabled = not has_target or not schedule_issue.is_empty() or not book.plan_issue(sim, selected, date, target_room, target_slot, main_recipe, draft, replacing).is_empty()
	enter.pressed.connect(_confirm)
	side.add_child(enter)
	if not order.is_empty():
		if not book.editable_contract_keys(selected).is_empty():
			var change = Style.button("整单改期")
			change.name = "RescheduleContract"
			change.pressed.connect(_edit_contract)
			side.add_child(change)
		var cancel = Style.button("撤整单" if int(offer.get("tables", 1)) == 2 else "撤单")
		cancel.name = "CancelReservation"
		cancel.pressed.connect(_confirm_cancel.bind(side, cancel))
		side.add_child(cancel)

func _select_order(key: String) -> void:
	var order = book.records.get(key, {})
	if selected != key: draft.clear()
	replacing.clear()
	selected = key
	_clear_target()
	if sim.phase != "NIGHT":
		_render()
		return
	if guide != null:
		var offer = book.offer_for(key)
		if not str(offer.get("recipe", "")).is_empty() and guide.courtyard_once("courtyard_named_dish"):
			selection_help[key] = "阿禾 · 这桌只吃指定菜，先确认它还在菜单上。"
		elif float(offer.terms.sync_seconds) > 0.0 and guide.courtyard_once("courtyard_serve_together"):
			selection_help[key] = "阿禾 · 齐上要等整桌菜齐。两桌慢菜撞档，可以错峰。"
	var choices = book.main_choices(sim, key)
	main_recipe = "" if choices.is_empty() else str(choices[0])
	if not order.is_empty():
		date = int(order.day)
		target_room = str(order.room)
		target_slot = str(order.slot)
		main_recipe = str(order.recipe)
	elif book.story.state.storm.get("key", "") == key and draft.is_empty() and sim.day <= book.story.storm_day():
		negotiation()
		return
	_render()

func _edit_contract() -> void:
	replacing = book.editable_contract_keys(selected)
	if replacing.is_empty(): return
	selected = selected.get_slice(":", 0)
	draft.clear()
	_clear_target()
	_render()

func _reset_draft() -> void:
	draft.clear()
	_clear_target()
	_render()

func _choose_main(id: String) -> void:
	main_recipe = id
	_render()

func _choose_slot(room: String, slot: String) -> void:
	target_room = room
	target_slot = slot
	_render()

func _walk_ins(room: String, slot: String, allowed: bool) -> void:
	command_requested.emit("walk_ins", {"day": date, "room": room, "slot": slot, "allowed": allowed})

func _confirm() -> void:
	var choice = {"key": selected, "day": date, "room": target_room, "slot": target_slot, "recipe": main_recipe}
	if not book.records.has(selected) and int(book.offer_for(selected).get("tables", 1)) > 1:
		if draft.is_empty():
			var issue = book.plan_issue(sim, selected, date, target_room, target_slot, main_recipe, draft, replacing)
			if not issue.is_empty(): return
			choice.key = ""
			draft.append(choice)
			_clear_target()
			_render()
		else:
			command_requested.emit("contract", {"key": selected, "tables": [draft[0], choice]})
	else:
		command_requested.emit("plan", choice)

func _confirm_cancel(parent: VBoxContainer, opener: Button) -> void:
	opener.hide()
	var whole = not book.contract_tables(selected).is_empty()
	var note: Label
	if whole:
		note = Style.text("撤单会取消整单尚未接待的桌次。已完成的餐费照常结算。", 12, Style.MUTED, true)
		parent.add_child(note)
	var row = HBoxContainer.new()
	parent.add_child(row)
	var keep = Style.button("保留预约")
	row.add_child(keep)
	keep.pressed.connect(func():
		row.queue_free()
		if whole: note.queue_free()
		opener.show()
		opener.grab_focus())
	var cancel = Style.button("确认撤整单" if whole else "确认撤单")
	cancel.name = "ConfirmCancelReservation"
	cancel.add_theme_color_override("font_color", Style.RED)
	row.add_child(cancel)
	cancel.pressed.connect(func(): command_requested.emit("cancel", {"key": selected}))
	keep.grab_focus()
