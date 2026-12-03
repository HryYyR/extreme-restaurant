extends VBoxContainer

signal menu_requested

const Affinity = preload("res://scripts/core/guest_affinity.gd")
const Actor = preload("res://scripts/visuals/actor_view.gd")
const Icon = preload("res://scripts/ui/ui_icon.gd")
const Style = preload("res://scripts/ui/style.gd")
const METRICS = {
	"price": ["coins", "价位适配"],
	"speed": ["clock", "服务速度"],
	"quality": ["star", "餐品品质"],
	"taste": ["recipe", "餐品偏爱"],
}

var sim
var records: Dictionary
var detail := VBoxContainer.new()
var selection := ButtonGroup.new()

func populate(game) -> void:
	sim = game
	records = sim.last_report.get("guest_affinity", {})
	var groups: Array = sim.guest_affinity.groups.values()
	var cards := GridContainer.new()
	cards.columns = mini(groups.size(), 4)
	cards.add_theme_constant_override("h_separation", 8)
	cards.add_theme_constant_override("v_separation", 8)
	add_child(cards)
	for group in groups:
		var card = _group_card(group)
		cards.add_child(card)
		if cards.get_child_count() == 1: card.set_pressed_no_signal(true)
	var panel = Style.card()
	panel.add_theme_stylebox_override("panel", Style.box(Color("1c3036"), Color("476467"), 10, 13))
	add_child(panel)
	panel.add_child(detail)
	_select(groups[0])

func _group_card(group: Dictionary) -> Button:
	var tint = Color(group.color)
	var button = Style.button("")
	button.name = "GuestCohort_" + str(group.id)
	button.toggle_mode = true
	button.button_group = selection
	button.custom_minimum_size.y = 82
	button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	button.add_theme_stylebox_override("normal", Style.box(Color("293f46"), tint.darkened(.63), 9, 0))
	button.add_theme_stylebox_override("hover", Style.box(Color("344f55"), tint.darkened(.26), 9, 0))
	button.add_theme_stylebox_override("pressed", Style.box(Color("365359"), tint, 9, 0))
	button.pressed.connect(_select.bind(group))

	var content := VBoxContainer.new()
	content.mouse_behavior_recursive = Control.MOUSE_BEHAVIOR_DISABLED
	content.add_theme_constant_override("separation", 4)
	button.add_child(content)
	content.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	content.offset_left = 10
	content.offset_right = -10
	content.offset_top = 9
	content.offset_bottom = -7
	var row := HBoxContainer.new()
	content.add_child(row)
	var portrait_back := PanelContainer.new()
	portrait_back.custom_minimum_size = Vector2(54, 58)
	portrait_back.add_theme_stylebox_override("panel", Style.box(tint.darkened(.70), tint.darkened(.48), 8, 3))
	row.add_child(portrait_back)
	var portrait := TextureRect.new()
	portrait.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	portrait.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	portrait.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	portrait.texture = Actor.portrait(str(group.portrait))
	portrait_back.add_child(portrait)
	var title := VBoxContainer.new()
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	title.add_theme_constant_override("separation", 2)
	row.add_child(title)
	title.add_child(Style.text(str(group.name), 16))
	var score = sim.guest_affinity.overall(str(group.id), records)
	var demand = roundi(sim.guest_affinity.arrival_multiplier(str(group.id), records) * 100.0)
	var mark = "%d%%" % demand
	var arrival_tint = Style.GREEN if demand > 100 else (Style.RED if demand < 100 else Style.MUTED)
	var arrival = Style.readout(title, "crowd", mark, "相对基础客流的变化", arrival_tint, 13)
	arrival.tooltip_text = "好感为 50 时为基础客流，最高增加或减少 50%"
	var dial := RatingDial.new()
	dial.tint = tint
	dial.target = score
	dial.tooltip_text = "累计好感"
	row.add_child(dial)
	button.accessibility_name = "%s · 好感 %d · 客流 %s" % [group.name, roundi(score), mark]
	button.tooltip_text = button.accessibility_name
	return button

func _select(group: Dictionary) -> void:
	for child in detail.get_children():
		detail.remove_child(child)
		child.queue_free()
	var group_id = str(group.id)
	var record: Dictionary = records.get(group_id, {})
	var scores: Dictionary = record.get("scores", {})
	var samples: Dictionary = record.get("samples", {})
	var summary := HBoxContainer.new()
	detail.add_child(summary)
	var period = "第 %d 天营业表现" % int(sim.last_report.day) if not records.is_empty() else "下次结算后更新"
	var heading = Style.text(period, 14, Style.MUTED)
	heading.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	summary.add_child(heading)
	if sim.phase == "NIGHT":
		var edit = Style.button("调整菜单")
		edit.pressed.connect(func(): menu_requested.emit())
		summary.add_child(edit)

	var metrics := HBoxContainer.new()
	metrics.add_theme_constant_override("separation", 8)
	detail.add_child(metrics)
	for dimension in Affinity.DIMENSIONS:
		_metric(metrics, group, dimension, float(scores.get(dimension, Affinity.NEUTRAL)), samples.get(dimension, {}))
	var favorites := PackedStringArray()
	for recipe_id in group.favorite_dishes:
		favorites.append(str(sim.recipes[recipe_id].name) + (" ✓" if recipe_id in sim.menu else ""))
	if not favorites.is_empty():
		var dishes = Style.readout(detail, "recipe", "偏爱  " + "、".join(favorites), "✓ 已上架", Style.INK, 14)
		dishes.tooltip_text = "✓ 已上架"
	if not group.rare_guests.is_empty():
		var guests := PackedStringArray()
		for type in group.rare_guests: guests.append(str(sim.guest_defs[type].name))
		Style.readout(detail, "star_outline", "关联稀有客  " + "、".join(guests), "该客群的好感影响这些来客的数量", Style.GOLD, 14)

func _metric(parent: Control, group: Dictionary, dimension: String, score: float, sample: Dictionary) -> void:
	var tint = Color(group.color)
	var card = Style.card()
	card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	card.add_theme_stylebox_override("panel", Style.box(Color("294148"), Color("3b575c"), 8, 10))
	parent.add_child(card)
	var body := VBoxContainer.new()
	body.add_theme_constant_override("separation", 5)
	card.add_child(body)
	var line := HBoxContainer.new()
	body.add_child(line)
	var heading = Style.readout(line, METRICS[dimension][0], METRICS[dimension][1], "", tint, 15)
	heading.get_parent().size_flags_horizontal = Control.SIZE_EXPAND_FILL
	line.add_child(Style.text(str(roundi(score)), 17, tint))
	var goal = ""
	match dimension:
		"price": goal = "%d–%d 金币 · 菜单价" % [int(group.budget_min), int(group.budget_max)]
		"speed": goal = "%s 秒内上主菜 · 从到店起" % str(group.service_seconds).trim_suffix(".0")
		"quality": goal = "上桌品质 ≥ %d%%" % roundi(100.0 * float(group.quality_target))
		"taste": goal = "客人吃到偏爱餐品"
	body.add_child(Style.text(goal, 13, Style.MUTED))
	var bar := ProgressBar.new()
	bar.show_percentage = false
	bar.custom_minimum_size.y = 8
	bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bar.add_theme_stylebox_override("background", Style.box(Color("1b3035"), Color("1b3035"), 4, 0))
	bar.add_theme_stylebox_override("fill", Style.box(tint, tint, 4, 0))
	body.add_child(bar)
	bar.create_tween().tween_property(bar, "value", score, .46).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	var hits = int(sample.get("hits", 0))
	var total = int(sample.get("total", 0))
	var result = "%d / %d 达标" % [hits, total] if total > 0 else "暂无接待数据"
	if dimension == "price" and hits < total:
		var above = int(sample.get("above", 0))
		var below = total - hits - above
		if above > 0: result += "  ·  %d 偏贵" % above
		if below > 0: result += "  ·  %d 偏低" % below
	var result_tint = Style.MUTED if total == 0 else (Style.GREEN if hits == total else Style.RED)
	body.add_child(Style.text(result, 13, result_tint))
	if dimension == "price" and sim.phase == "NIGHT":
		var matching = sim.menu.filter(func(id): return Affinity.price_fits(group, int(sim.recipes[id].base_value))).size()
		body.add_child(Style.text("当前菜单 %d / %d 道合预算" % [matching, sim.menu.size()], 13, Style.GREEN if matching > 0 else Style.GOLD))
	if dimension == "taste" and sim.phase == "NIGHT":
		var favorites = sim.menu.filter(func(id): return id in group.favorite_dishes).size()
		body.add_child(Style.text("已上架 %d 道偏爱餐品" % favorites, 13, Style.GREEN if favorites > 0 else Style.GOLD))


class RatingDial extends Control:
	const Style = preload("res://scripts/ui/style.gd")
	var tint := Color.WHITE
	var target := 50.0
	var value := 0.0:
		set(amount):
			value = amount
			queue_redraw()

	func _init() -> void:
		custom_minimum_size = Vector2(48, 48)
		size_flags_vertical = Control.SIZE_SHRINK_CENTER
		mouse_filter = Control.MOUSE_FILTER_IGNORE

	func _ready() -> void:
		create_tween().tween_property(self, "value", target, .65).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)

	func _draw() -> void:
		var center = size * .5
		draw_circle(center, 22, Color("21353b"), true, -1, true)
		draw_arc(center, 19, 0.0, TAU, 48, Color("577078"), 3.0, true)
		if value > 0.0: draw_arc(center, 19, -PI * .5, -PI * .5 + TAU * value / 100.0, 48, tint, 3.0, true)
		var caption = str(roundi(value))
		var font = Style.font()
		var width = font.get_string_size(caption, HORIZONTAL_ALIGNMENT_LEFT, -1, 16).x
		draw_string(font, center + Vector2(-width * .5, 6), caption, HORIZONTAL_ALIGNMENT_LEFT, -1, 16, Style.INK)
