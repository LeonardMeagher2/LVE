extends "res://tests/test.gd"


const EXPORT_PALETTE := preload("res://plugins/Export/ExportPalette.gd")


func _ready() -> void:
	test("the export palette maps colors to the nearest entry", _nearest_run, "palette_nearest")
	test("the export palette stops at its color limit", _limit_run, "palette_limit")
	test("the export palette adapts to an image", _adaptive_run, "palette_adaptive")
	test("the export palette picks the Oklab nearest entry", _oklab_run, "oklab_nearest")
	test("the export palette pairs two close entries for dithering", _pair_run, "snap_pair")
	test("the Bayer matrix stays inside one unit", _bayer_run, "bayer_range")


func _oklab_run() -> void:
	step("Given a teal-green entry and a yellow-green entry", func():
		var palette = EXPORT_PALETTE.new(PackedColorArray([Color8(0, 200, 80), Color8(120, 255, 0)]))
		var query := Vector3(0, 255, 80)
		var teal := Vector3(0, 200, 80)
		var yellow := Vector3(120, 255, 0)
		expect((query - teal).length() < (query - yellow).length(), "the byte distance prefers the teal-green entry")
		expect(EXPORT_PALETTE.oklab_distance(EXPORT_PALETTE.oklab_of_bytes(0, 255, 80), EXPORT_PALETTE.oklab_of_bytes(120, 255, 0)) < EXPORT_PALETTE.oklab_distance(EXPORT_PALETTE.oklab_of_bytes(0, 255, 80), EXPORT_PALETTE.oklab_of_bytes(0, 200, 80)), "the Oklab distance prefers the yellow-green entry")
		var index := palette.nearest(EXPORT_PALETTE.pack(Color8(0, 255, 80)))
		expect(index == 2, "the query maps to the yellow-green entry")
		expect(palette.packed_at(index) == EXPORT_PALETTE.pack(Color8(120, 255, 0)), "the yellow-green entry holds the query color")
	)


func _pair_run() -> void:
	step("Given a black and a white entry", func():
		var palette = EXPORT_PALETTE.new(PackedColorArray([Color.BLACK, Color.WHITE]))
		var pair: Array = palette.nearest_pair(EXPORT_PALETTE.pack(Color8(128, 128, 128)))
		expect(EXPORT_PALETTE.oklab_distance(EXPORT_PALETTE.oklab_of_bytes(0, 0, 0), EXPORT_PALETTE.oklab_of_bytes(255, 255, 255)) > EXPORT_PALETTE.MAX_DITHER_DIST, "black and white are farther apart than the dither limit")
		expect(int(pair[0]) == 2, "the mid grey maps to white")
		expect(int(pair[1]) == int(pair[0]), "two distant entries do not pair")
		expect(float(pair[2]) == 0.0, "a distant pair holds no fraction")
	)
	step("Given two close steps of one grey ramp", func():
		var palette = EXPORT_PALETTE.new(PackedColorArray([Color8(96, 96, 96), Color8(128, 128, 128)]))
		var pair: Array = palette.nearest_pair(EXPORT_PALETTE.pack(Color8(112, 112, 112)))
		expect(int(pair[0]) == 2 and int(pair[1]) == 1, "the close steps form a pair in distance order")
		expect(float(pair[2]) > 0.0 and float(pair[2]) < 1.0, "the fraction lies between the two steps")
		expect(palette.packed_at(int(pair[0])) == EXPORT_PALETTE.pack(Color8(128, 128, 128)), "the nearer step holds the first index")
	)


func _bayer_run() -> void:
	step("Given the four by four Bayer matrix", func():
		var low := 1.0
		var high := 0.0
		var inside := true
		for y in 4:
			for x in 4:
				var value := EXPORT_PALETTE.bayer(x, y)
				inside = inside and value >= 0.0 and value <= 1.0
				low = minf(low, value)
				high = maxf(high, value)
		expect(inside, "every cell stays inside zero and one")
		expect(low < 0.25, "the lowest cell lies under a quarter")
		expect(high > 0.75, "the highest cell lies over three quarters")
		expect(EXPORT_PALETTE.bayer(0, 0) == EXPORT_PALETTE.bayer(4, 4), "the matrix repeats every four cells")
	)


func _nearest_run() -> void:
	step("Given a palette with black and white", func():
		var palette = EXPORT_PALETTE.new(PackedColorArray([Color.BLACK, Color.WHITE]))
		expect(palette.size() == 3, "the transparent slot comes first")
		expect(palette.nearest(EXPORT_PALETTE.pack(Color8(40, 40, 40))) == 1, "a dark color maps to black")
		expect(palette.nearest(EXPORT_PALETTE.pack(Color8(210, 210, 210))) == 2, "a light color maps to white")
	)


func _limit_run() -> void:
	step("Given more colors than the palette holds", func():
		var colors := PackedColorArray()
		for index in 300:
			colors.append(Color8(index % 256, index / 256, 0))
		var palette = EXPORT_PALETTE.new(colors, EXPORT_PALETTE.MAX_COLORS)
		expect(palette.size() == EXPORT_PALETTE.MAX_COLORS, "the palette stops at the limit")
		expect(not palette.is_empty(), "the palette holds the accepted colors")
	)


func _adaptive_run() -> void:
	step("Given an image with red, blue, and transparent areas", func():
		var image := Image.create(16, 16, false, Image.FORMAT_RGBA8)
		image.fill(Color8(255, 0, 0))
		for y in 8:
			for x in 8:
				image.set_pixel(x, y, Color8(0, 0, 255))
		for y in 4:
			for x in 12:
				image.set_pixel(x, y, Color8(0, 255, 0, 0))
		var tiles: Array[Image] = [image]
		var colors := EXPORT_PALETTE.adaptive_colors(tiles)
		expect(colors.size() == 2, "the adaptive palette keeps the opaque colors")
		var palette = EXPORT_PALETTE.new(colors, EXPORT_PALETTE.MAX_COLORS)
		var red_index := palette.nearest(EXPORT_PALETTE.pack(Color8(255, 0, 0)))
		expect(palette.packed_at(red_index) == EXPORT_PALETTE.pack(Color8(255, 0, 0)), "the red area keeps its color")
		var blue_index := palette.nearest(EXPORT_PALETTE.pack(Color8(0, 0, 255)))
		expect(palette.packed_at(blue_index) == EXPORT_PALETTE.pack(Color8(0, 0, 255)), "the blue area keeps its color")
	)
	step("Given four opaque colors", func():
		var image := Image.create(16, 16, false, Image.FORMAT_RGBA8)
		image.fill(Color8(255, 0, 0))
		for y in 8:
			for x in range(8, 16):
				image.set_pixel(x, y, Color8(0, 255, 0))
		for y in range(8, 16):
			for x in 8:
				image.set_pixel(x, y, Color8(0, 0, 255))
			for x in range(8, 16):
				image.set_pixel(x, y, Color8(255, 255, 255))
		var tiles: Array[Image] = [image]
		var colors := EXPORT_PALETTE.adaptive_colors(tiles)
		expect(colors.size() == 4, "the adaptive palette keeps four colors")
		var palette = EXPORT_PALETTE.new(colors, EXPORT_PALETTE.MAX_COLORS)
		for color in [Color8(255, 0, 0), Color8(0, 255, 0), Color8(0, 0, 255), Color8(255, 255, 255)]:
			var index := palette.nearest(EXPORT_PALETTE.pack(color))
			expect(palette.packed_at(index) == EXPORT_PALETTE.pack(color), "each source color keeps its entry")
	)

