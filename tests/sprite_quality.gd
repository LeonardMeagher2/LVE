extends "res://tests/test.gd"


const SPRITE_CHECK := preload("res://plugins/Export/SpriteCheck.gd")

var _light := Color8(200, 200, 200)
var _dark := Color8(20, 20, 20)


func _ready() -> void:
	test("a solid image reports one color and one region", _solid, "solid")
	test("a checkerboard isolates every pixel", _isolated, "isolated")
	test("two halves of different noise split the flat share", _flat_share, "flat_share")
	test("the 1000x400 measure stays under five seconds", _fast, "fast")
	test("a transparent border stays out of the shares", _transparent, "transparent")
	test("a larger solid image reports the same shares", _solid_large, "solid_large")


func _solid() -> void:
	var image := Image.create(32, 32, false, Image.FORMAT_RGBA8)
	image.fill(_light)
	var result: Dictionary = SPRITE_CHECK.measure(image)
	step("Then the solid image reports perfect numbers", func():
		expect(int(result["opaque"]) == 1024, "every pixel counts as opaque")
		expect(int(result["unique"]) == 1, "the image holds one color")
		expect(float(result["isolated"]) == 0.0, "no pixel is isolated")
		expect(float(result["flat"]) == 1.0, "every neighbourhood is flat")
		expect(float(result["largest"]) == 1.0, "one region covers the whole image")
		expect(float(result["dark"]) == 0.0, "no pixel is dark")
	)


func _isolated() -> void:
	var image := Image.create(32, 32, false, Image.FORMAT_RGBA8)
	for y in 32:
		for x in 32:
			image.set_pixel(x, y, _light if (x + y) % 2 == 0 else _dark)
	var result: Dictionary = SPRITE_CHECK.measure(image)
	step("Then every pixel stands alone", func():
		expect(float(result["isolated"]) > 0.9, "more than nine tenths of the pixels are isolated")
		expect(float(result["largest"]) < 0.6, "no region holds most of the image")
		expect(int(result["unique"]) == 2, "the image holds two colors")
	)


func _flat_share() -> void:
	var image := Image.create(64, 64, false, Image.FORMAT_RGBA8)
	for y in 64:
		for x in 64:
			var color := _light
			if x >= 32:
				color = _dark if x % 2 == 0 else _light
			image.set_pixel(x, y, color)
	var result: Dictionary = SPRITE_CHECK.measure(image)
	step("Then the flat share sits between the two halves", func():
		expect(float(result["flat"]) > 0.4, "more than two fifths of the pixels are flat")
		expect(float(result["flat"]) < 0.6, "fewer than three fifths of the pixels are flat")
		expect(int(result["opaque"]) == 4096, "every pixel counts as opaque")
	)


func _solid_large() -> void:
	var image := Image.create(256, 256, false, Image.FORMAT_RGBA8)
	image.fill(_light)
	var result: Dictionary = SPRITE_CHECK.measure(image)
	step("Then the 256x256 solid image reports perfect numbers", func():
		expect(int(result["opaque"]) == 65536, "every pixel counts as opaque")
		expect(int(result["unique"]) == 1, "the image holds one color")
		expect(float(result["isolated"]) == 0.0, "no pixel is isolated")
		expect(float(result["flat"]) == 1.0, "every neighbourhood is flat")
		expect(float(result["largest"]) == 1.0, "one region covers the whole image")
		expect(float(result["dark"]) == 0.0, "no pixel is dark")
	)


func _fast() -> void:
	var image := _fast_image()
	var started := Time.get_ticks_usec()
	var result: Dictionary = SPRITE_CHECK.measure(image)
	var elapsed := Time.get_ticks_usec() - started
	print("    sprite_quality measure: %d us" % elapsed)
	step("Then the 1000x400 measure finishes quickly", func():
		expect(elapsed < 5000000, "the measure ends under five seconds")
		expect(int(result["opaque"]) == 400000, "every pixel counts as opaque")
		expect(int(result["unique"]) == 3, "the pattern holds three colors")
	)


func _transparent() -> void:
	var image := Image.create(32, 32, false, Image.FORMAT_RGBA8)
	for y in range(11, 21):
		for x in range(11, 21):
			image.set_pixel(x, y, _light)
	var result: Dictionary = SPRITE_CHECK.measure(image)
	step("Then only the opaque square counts", func():
		expect(int(result["opaque"]) == 100, "the square holds one hundred opaque pixels")
		expect(int(result["unique"]) == 1, "the square holds one color")
		expect(float(result["largest"]) == 1.0, "the square is one region")
		expect(float(result["isolated"]) == 0.0, "no pixel of the square is isolated")
		expect(float(result["dark"]) == 0.0, "no pixel of the square is dark")
	)


func _fast_image() -> Image:
	var width := 1000
	var height := 400
	var tones := PackedInt32Array([
		20 | (40 << 8) | (60 << 16),
		120 | (140 << 8) | (160 << 16),
		220 | (240 << 8) | (255 << 16)
	])
	var data := PackedByteArray()
	data.resize(width * height * 4)
	var offset := 0
	for y in height:
		for x in width:
			var tone := tones[(x + y) % 3]
			data[offset] = tone & 255
			data[offset + 1] = (tone >> 8) & 255
			data[offset + 2] = (tone >> 16) & 255
			data[offset + 3] = 255
			offset += 4
	var image := Image.create(width, height, false, Image.FORMAT_RGBA8)
	image.set_data(width, height, false, Image.FORMAT_RGBA8, data)
	return image
