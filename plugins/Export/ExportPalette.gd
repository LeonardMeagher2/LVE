extends RefCounted


const MAX_COLORS := 256
const ALPHA_THRESHOLD := 128
const HISTOGRAM_BITS := 6
const HISTOGRAM_SHIFT := 8 - HISTOGRAM_BITS
const HISTOGRAM_SIZE := 1 << (HISTOGRAM_BITS * 3)
const MAX_DITHER_DIST := 0.25
static var BAYER_4 := PackedInt32Array([
	0, 8, 2, 10,
	12, 4, 14, 6,
	3, 11, 1, 9,
	15, 7, 13, 5,
])

var _colors := PackedInt32Array([0])
var _lab := PackedVector3Array([Vector3.ZERO])
var _seen := {}
var _cache := {}
var _pair_cache := {}


func _init(base_colors := PackedColorArray(), limit := MAX_COLORS) -> void:
	for color in base_colors:
		if _colors.size() >= limit:
			break
		if color.a <= 0.5:
			continue
		_add(color)
	_lab.resize(_colors.size())
	for index in range(1, _colors.size()):
		var entry := _colors[index]
		_lab[index] = oklab_of_bytes(entry & 255, (entry >> 8) & 255, (entry >> 16) & 255)


func size() -> int:
	return _colors.size()


func is_empty() -> bool:
	return _colors.size() <= 1


func nearest(packed: int) -> int:
	var cached: int = _cache.get(packed, -1)
	if cached >= 0:
		return cached
	var best := _nearest(packed)
	_cache[packed] = best
	return best


func nearest_pair(packed: int) -> Array:
	var cached: Array = _pair_cache.get(packed, [])
	if not cached.is_empty():
		return cached
	var pair := _pair(packed)
	_pair_cache[packed] = pair
	return pair


func _nearest(packed: int) -> int:
	var lab := oklab_of_bytes(packed & 255, (packed >> 8) & 255, (packed >> 16) & 255)
	var best := 0
	var best_distance := INF
	for index in range(1, _colors.size()):
		var distance := oklab_distance(lab, _lab[index])
		if distance < best_distance:
			best_distance = distance
			best = index
	return best


func _pair(packed: int) -> Array:
	var lab := oklab_of_bytes(packed & 255, (packed >> 8) & 255, (packed >> 16) & 255)
	var best := 0
	var second := 0
	var best_distance := INF
	var second_distance := INF
	for index in range(1, _colors.size()):
		var distance := oklab_distance(lab, _lab[index])
		if distance < best_distance:
			second = best
			second_distance = best_distance
			best = index
			best_distance = distance
		elif distance < second_distance:
			second = index
			second_distance = distance
	if best <= 0 or second <= 0:
		return [best, best, 0.0]
	if oklab_distance(_lab[best], _lab[second]) > MAX_DITHER_DIST:
		return [best, best, 0.0]
	var total := best_distance + second_distance
	if total <= 0.0:
		return [best, best, 0.0]
	return [best, second, clampf(best_distance / total, 0.0, 1.0)]


func packed_at(index: int) -> int:
	if index < 0 or index >= _colors.size():
		return 0
	return _colors[index]


func packed_values() -> PackedInt32Array:
	return _colors


static func adaptive_colors(tiles: Array[Image], max_colors := MAX_COLORS - 1, max_samples := 1_000_000) -> PackedColorArray:
	var histogram := _build_histogram(tiles, max_samples)
	if histogram.is_empty():
		return PackedColorArray()
	var counts: PackedInt32Array = histogram[0]
	var reds: PackedInt32Array = histogram[1]
	var greens: PackedInt32Array = histogram[2]
	var blues: PackedInt32Array = histogram[3]
	var used: Array[int] = histogram[4]
	return _median_cut(counts, reds, greens, blues, used, max_colors)


static func _build_histogram(tiles: Array[Image], max_samples: int) -> Array:
	var counts := PackedInt32Array()
	var reds := PackedInt32Array()
	var greens := PackedInt32Array()
	var blues := PackedInt32Array()
	counts.resize(HISTOGRAM_SIZE)
	reds.resize(HISTOGRAM_SIZE)
	greens.resize(HISTOGRAM_SIZE)
	blues.resize(HISTOGRAM_SIZE)
	var total := 0
	for tile in tiles:
		total += tile.get_width() * tile.get_height()
	if total <= 0:
		return []
	var stride := maxi(1, total / max_samples)
	var sample := 0
	for tile in tiles:
		var data := tile.get_data()
		var offset := 0
		while offset < data.size():
			if sample == 0 and data[offset + 3] >= ALPHA_THRESHOLD:
				var red := data[offset]
				var green := data[offset + 1]
				var blue := data[offset + 2]
				var bin := ((red >> HISTOGRAM_SHIFT) << (HISTOGRAM_BITS * 2)) | ((green >> HISTOGRAM_SHIFT) << HISTOGRAM_BITS) | (blue >> HISTOGRAM_SHIFT)
				counts[bin] += 1
				reds[bin] += red
				greens[bin] += green
				blues[bin] += blue
			offset += 4
			sample += 1
			if sample >= stride:
				sample = 0
	var used: Array[int] = []
	for bin in HISTOGRAM_SIZE:
		if counts[bin] > 0:
			used.append(bin)
	if used.is_empty():
		return []
	return [counts, reds, greens, blues, used]


static func _median_cut(counts: PackedInt32Array, reds: PackedInt32Array, greens: PackedInt32Array, blues: PackedInt32Array, used: Array[int], max_colors: int) -> PackedColorArray:
	var boxes: Array[Dictionary] = []
	boxes.append(_make_box(used, counts, reds, greens, blues))
	while boxes.size() < max_colors:
		var selected := -1
		var selected_span := 0
		for index in boxes.size():
			var candidate: Dictionary = boxes[index]
			if candidate.bins.size() < 2:
				continue
			if candidate.span > selected_span:
				selected_span = candidate.span
				selected = index
		if selected < 0:
			break
		var box: Dictionary = boxes[selected]
		var channel: int = box.channel
		var entries: Array = []
		for bin in box.bins:
			entries.append([_channel_value(bin, channel, counts, reds, greens, blues), bin])
		entries.sort_custom(func(a, b): return a[0] < b[0])
		var count: int = box.count
		var half: int = count / 2
		var accumulated := 0
		var split := 0
		for index in entries.size():
			accumulated += counts[entries[index][1]]
			split = index + 1
			if accumulated >= half:
				break
		if split <= 0 or split >= entries.size():
			split = maxi(1, entries.size() / 2)
		var left: Array[int] = []
		var right: Array[int] = []
		for index in entries.size():
			if index < split:
				left.append(entries[index][1])
			else:
				right.append(entries[index][1])
		boxes.remove_at(selected)
		boxes.append(_make_box(left, counts, reds, greens, blues))
		boxes.append(_make_box(right, counts, reds, greens, blues))
	var colors := PackedColorArray()
	for box in boxes:
		var count: int = box.count
		if count <= 0:
			continue
		var red := 0
		var green := 0
		var blue := 0
		for bin in box.bins:
			red += reds[bin]
			green += greens[bin]
			blue += blues[bin]
		colors.append(Color8(roundi(float(red) / count), roundi(float(green) / count), roundi(float(blue) / count)))
	return colors


static func _make_box(bins: Array[int], counts: PackedInt32Array, reds: PackedInt32Array, greens: PackedInt32Array, blues: PackedInt32Array) -> Dictionary:
	var minimum := Vector3i(255, 255, 255)
	var maximum := Vector3i.ZERO
	var count := 0
	for bin in bins:
		var bin_count := counts[bin]
		count += bin_count
		var red := reds[bin] / bin_count
		var green := greens[bin] / bin_count
		var blue := blues[bin] / bin_count
		minimum.x = mini(minimum.x, red)
		minimum.y = mini(minimum.y, green)
		minimum.z = mini(minimum.z, blue)
		maximum.x = maxi(maximum.x, red)
		maximum.y = maxi(maximum.y, green)
		maximum.z = maxi(maximum.z, blue)
	var channel := 0
	var span := maximum.x - minimum.x
	if maximum.y - minimum.y > span:
		channel = 1
		span = maximum.y - minimum.y
	if maximum.z - minimum.z > span:
		channel = 2
		span = maximum.z - minimum.z
	return {"bins": bins, "count": count, "span": span, "channel": channel}


static func _channel_value(bin: int, channel: int, counts: PackedInt32Array, reds: PackedInt32Array, greens: PackedInt32Array, blues: PackedInt32Array) -> int:
	var count := counts[bin]
	if channel == 0:
		return reds[bin] / count
	if channel == 1:
		return greens[bin] / count
	return blues[bin] / count


static func pack(color: Color) -> int:
	var red := clampi(roundi(color.r * 255.0), 0, 255)
	var green := clampi(roundi(color.g * 255.0), 0, 255)
	var blue := clampi(roundi(color.b * 255.0), 0, 255)
	return red | (green << 8) | (blue << 16)


static func oklab_of_bytes(red: int, green: int, blue: int) -> Vector3:
	var linear_red := _srgb_linear(red)
	var linear_green := _srgb_linear(green)
	var linear_blue := _srgb_linear(blue)
	var l := 0.4122214708 * linear_red + 0.5363325363 * linear_green + 0.0514459929 * linear_blue
	var m := 0.2119034982 * linear_red + 0.6806995451 * linear_green + 0.1073969566 * linear_blue
	var s := 0.0883024619 * linear_red + 0.2817188376 * linear_green + 0.6299787005 * linear_blue
	var l_root := pow(maxf(l, 0.0), 1.0 / 3.0)
	var m_root := pow(maxf(m, 0.0), 1.0 / 3.0)
	var s_root := pow(maxf(s, 0.0), 1.0 / 3.0)
	return Vector3(
		0.2104542553 * l_root + 0.7936177850 * m_root - 0.0040720468 * s_root,
		1.9779984951 * l_root - 2.4285922050 * m_root + 0.4505937099 * s_root,
		0.0259040371 * l_root + 0.7827717662 * m_root - 0.8086757660 * s_root
	)


static func oklab_distance(a: Vector3, b: Vector3) -> float:
	return (a - b).length()


static func bayer(x: int, y: int) -> float:
	var cell := BAYER_4[(y & 3) * 4 + (x & 3)]
	return (float(cell) + 0.5) / 16.0


static func _srgb_linear(byte: int) -> float:
	var value := float(byte) / 255.0
	if value <= 0.04045:
		return value / 12.92
	return pow((value + 0.055) / 1.055, 2.4)


func _add(color: Color) -> void:
	var packed := pack(color)
	if _seen.has(packed):
		return
	_seen[packed] = true
	_colors.append(packed)
