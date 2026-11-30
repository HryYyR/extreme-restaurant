extends RefCounted

static func paint_garden(canvas: CanvasItem, area: Rect2) -> void:
	var rim = area.grow(-.20)
	canvas.draw_rect(area, Color("536951"))
	canvas.draw_rect(rim, Color("9b9380"))
	canvas.draw_rect(rim.grow(-.19), Color("b6b09a"))
	for y in range(ceili(rim.size.y)):
		for x in range(ceili(rim.size.x)):
			var corner = rim.position + Vector2(x, y) + Vector2.ONE * .20
			var tile = Rect2(corner, Vector2.ONE * .95).intersection(rim.grow(-.18))
			if tile.has_area():
				var tint = Color("c4bca7") if (x * 3 + y * 5) % 7 < 3 else Color("aaa992")
				canvas.draw_rect(tile, tint)
	var middle = area.get_center()
	for side in [-1.0, 1.0]:
		for row in [-1.0, 1.0]:
			var center = middle + Vector2(side * 3.77, row * 2.26)
			var bed = Rect2(center - Vector2(1.53, .92), Vector2(3.06, 1.84))
			_paint_bed(canvas, bed, row * side > 0.0)
		var bench = middle + Vector2(side * 3.70, 0)
		canvas.draw_rect(Rect2(bench - Vector2(.92, .20), Vector2(1.84, .50)), Color("655446"))
		canvas.draw_rect(Rect2(bench - Vector2(.85, .26), Vector2(1.70, .31)), Color("b18c61"))
		canvas.draw_rect(Rect2(bench - Vector2(.86, .34), Vector2(1.72, .13)), Color("d4b381"))
		for x in [-.61, .61]:
			canvas.draw_rect(Rect2(bench + Vector2(x, .12), Vector2(.14, .23)), Color("55453f"))
	_paint_fountain(canvas, middle)

static func _paint_bed(canvas: CanvasItem, area: Rect2, rose: bool) -> void:
	canvas.draw_rect(area.grow(.07), Color("b6ad92"))
	canvas.draw_rect(area, Color("66745a"))
	canvas.draw_rect(area.grow(-.12), Color("6d7856"))
	for row in range(2):
		for column in range(6):
			var point = area.position + Vector2(.32 + .48 * column, .45 + .78 * row)
			canvas.draw_rect(Rect2(point - Vector2(.20, .23), Vector2(.43, .44)), Color("475f49"))
			canvas.draw_rect(Rect2(point - Vector2(.16, .29), Vector2(.33, .43)), Color("78845a"))
			var bloom = Color("c78492") if rose else Color("e2bb77")
			canvas.draw_rect(Rect2(point + Vector2(-.075, -.21), Vector2(.18, .14)), bloom)
			if (row + column) % 3 != 0:
				canvas.draw_rect(Rect2(point + Vector2(.12, -.02), Vector2(.12, .12)), bloom.lightened(.15))

static func _paint_fountain(canvas: CanvasItem, center: Vector2) -> void:
	var outline = PackedVector2Array()
	for index in range(8):
		outline.append(Vector2.from_angle(PI / 8.0 + index * TAU / 8.0))
	for layer in [[1.77, Color("746d64")], [1.60, Color("d2c4a8")], [1.37, Color("928b77")], [1.25, Color("639390")]]:
		var points = PackedVector2Array()
		for point in outline:
			points.append(center + point * float(layer[0]))
		canvas.draw_colored_polygon(points, layer[1])
	canvas.draw_arc(center, .59, .34, TAU - .76, 12, Color("a8c9bd"), .042)
	canvas.draw_arc(center + Vector2(-.14, .16), .96, .20, PI - .16, 10, Color("b2c8b0"), .036)
	canvas.draw_rect(Rect2(center - Vector2(.13, .37), Vector2(.26, .67)), Color("e3d5b1"))
	canvas.draw_rect(Rect2(center - Vector2(.23, .42), Vector2(.46, .13)), Color("b7c9b4"))
	for dx in [-.24, .24]:
		canvas.draw_rect(Rect2(center + Vector2(dx - .035, -.18), Vector2(.07, .38)), Color("c6ded0"))

static func paint_rug(canvas: CanvasItem, area: Rect2, tone: Color, unit: float) -> void:
	var rug = area.grow(-unit * .16)
	canvas.draw_rect(rug, Color("684e44"))
	canvas.draw_rect(rug.grow(-unit * .065), tone)
	canvas.draw_rect(rug.grow(-unit * .16), Color("d7ae77"), false, maxf(1, unit * .045))
	canvas.draw_rect(rug.grow(-unit * .27), tone.lightened(.12), false, maxf(1, unit * .036))
	for sign_offset in [-1.0, 1.0]:
		var center = rug.get_center() + Vector2(0, sign_offset * (rug.size.y * .5 - unit * .43))
		var tip = Vector2(0, unit * .075)
		var wing = Vector2(unit * .35, 0)
		canvas.draw_colored_polygon(PackedVector2Array([center - tip, center + wing, center + tip, center - wing]), Color("dbc18e"))
