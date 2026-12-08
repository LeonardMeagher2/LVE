extends RefCounted


const ALPHA_THRESHOLD := 128
const BYTES_PER_PIXEL := 4
const WINDOW_RADIUS := 4
const WINDOW_SIZE := WINDOW_RADIUS * 2 + 1
const FLAT_RANGE := 0.04
const DARK_LUMA := 0.135
const RED_LUMA := 0.2126
const GREEN_LUMA := 0.7152
const BLUE_LUMA := 0.0722
const TRANSPARENT := -1


static func measure(image: Image) -> Dictionary:
	if image == null:
		return {}
	var width := image.get_width()
	var height := image.get_height()
	var total := width * height
	if total <= 0:
		return {}
	var data := image.get_data()
	if data.size() < total * BYTES_PER_PIXEL:
		return {}
	var colors := PackedInt32Array()
	colors.resize(total)
	var luma := PackedFloat32Array()
	luma.resize(total)
	var seen := {}
	var opaque := 0
	var unique := 0
	var dark := 0
	var offset := 0
	for index in total:
		var red := data[offset]
		var green := data[offset + 1]
		var blue := data[offset + 2]
		var value := (float(red) * RED_LUMA + float(green) * GREEN_LUMA + float(blue) * BLUE_LUMA) / 255.0
		luma[index] = value
		if data[offset + 3] >= ALPHA_THRESHOLD:
			var color := red | (green << 8) | (blue << 16)
			colors[index] = color
			opaque += 1
			if not seen.has(color):
				seen[color] = true
				unique += 1
			if value < DARK_LUMA:
				dark += 1
		else:
			colors[index] = TRANSPARENT
		offset += BYTES_PER_PIXEL
	if opaque == 0:
		return {}
	var isolated := _count_isolated(colors, width, height)
	var largest := _largest_region(colors, width, height)
	var horizontal := _horizontal_range(luma, width, height)
	var horizontal_low: PackedFloat32Array = horizontal[0]
	var horizontal_high: PackedFloat32Array = horizontal[1]
	var flat := _count_flat(colors, horizontal_low, horizontal_high, width, height)
	return {
		"opaque": opaque,
		"unique": unique,
		"isolated": float(isolated) / float(opaque),
		"largest": float(largest) / float(opaque),
		"flat": float(flat) / float(opaque),
		"dark": float(dark) / float(opaque),
	}


static func _count_isolated(colors: PackedInt32Array, width: int, height: int) -> int:
	var isolated := 0
	for y in height:
		var row := y * width
		for x in width:
			var index := row + x
			var color := colors[index]
			if color == TRANSPARENT:
				continue
			var same := 0
			if x > 0 and colors[index - 1] == color:
				same += 1
			if x + 1 < width and colors[index + 1] == color:
				same += 1
			if y > 0 and colors[index - width] == color:
				same += 1
			if y + 1 < height and colors[index + width] == color:
				same += 1
			if same == 0:
				isolated += 1
	return isolated


static func _largest_region(colors: PackedInt32Array, width: int, height: int) -> int:
	var total := width * height
	var visited := PackedByteArray()
	visited.resize(total)
	var stack := PackedInt32Array()
	var largest := 0
	for start in total:
		var color := colors[start]
		if color == TRANSPARENT or visited[start] != 0:
			continue
		var region := 0
		stack.clear()
		stack.append(start)
		visited[start] = 1
		while not stack.is_empty():
			var index := stack[stack.size() - 1]
			stack.remove_at(stack.size() - 1)
			region += 1
			var x := index % width
			var y := index / width
			if x > 0 and colors[index - 1] == color and visited[index - 1] == 0:
				visited[index - 1] = 1
				stack.append(index - 1)
			if x + 1 < width and colors[index + 1] == color and visited[index + 1] == 0:
				visited[index + 1] = 1
				stack.append(index + 1)
			if y > 0 and colors[index - width] == color and visited[index - width] == 0:
				visited[index - width] = 1
				stack.append(index - width)
			if y + 1 < height and colors[index + width] == color and visited[index + width] == 0:
				visited[index + width] = 1
				stack.append(index + width)
		if region > largest:
			largest = region
	return largest


static func _horizontal_range(luma: PackedFloat32Array, width: int, height: int) -> Array:
	var total := width * height
	var forward_min := PackedFloat32Array()
	forward_min.resize(total)
	var forward_max := PackedFloat32Array()
	forward_max.resize(total)
	var backward_min := PackedFloat32Array()
	backward_min.resize(total)
	var backward_max := PackedFloat32Array()
	backward_max.resize(total)
	for y in height:
		var row := y * width
		for block_start in range(0, width, WINDOW_SIZE):
			var block_end := mini(block_start + WINDOW_SIZE - 1, width - 1)
			var first := row + block_start
			forward_min[first] = luma[first]
			forward_max[first] = luma[first]
			for x in range(block_start + 1, block_end + 1):
				var index := row + x
				forward_min[index] = minf(forward_min[index - 1], luma[index])
				forward_max[index] = maxf(forward_max[index - 1], luma[index])
			var last := row + block_end
			backward_min[last] = luma[last]
			backward_max[last] = luma[last]
			for x in range(block_end - 1, block_start - 1, -1):
				var index := row + x
				backward_min[index] = minf(backward_min[index + 1], luma[index])
				backward_max[index] = maxf(backward_max[index + 1], luma[index])
	var low := PackedFloat32Array()
	low.resize(total)
	var high := PackedFloat32Array()
	high.resize(total)
	for y in height:
		var row := y * width
		for x in width:
			var first := maxi(0, x - WINDOW_RADIUS)
			var last := mini(width - 1, x + WINDOW_RADIUS)
			var index := row + x
			if last - first + 1 == WINDOW_SIZE:
				low[index] = minf(backward_min[row + first], forward_min[row + last])
				high[index] = maxf(backward_max[row + first], forward_max[row + last])
				continue
			var low_value := luma[row + first]
			var high_value := low_value
			for column in range(first + 1, last + 1):
				var value := luma[row + column]
				if value < low_value:
					low_value = value
				if value > high_value:
					high_value = value
			low[index] = low_value
			high[index] = high_value
	return [low, high]


static func _count_flat(colors: PackedInt32Array, horizontal_low: PackedFloat32Array, horizontal_high: PackedFloat32Array, width: int, height: int) -> int:
	var total := width * height
	var forward_min := PackedFloat32Array()
	forward_min.resize(total)
	var forward_max := PackedFloat32Array()
	forward_max.resize(total)
	var backward_min := PackedFloat32Array()
	backward_min.resize(total)
	var backward_max := PackedFloat32Array()
	backward_max.resize(total)
	for x in width:
		for block_start in range(0, height, WINDOW_SIZE):
			var block_end := mini(block_start + WINDOW_SIZE - 1, height - 1)
			var first := block_start * width + x
			forward_min[first] = horizontal_low[first]
			forward_max[first] = horizontal_high[first]
			for y in range(block_start + 1, block_end + 1):
				var index := y * width + x
				forward_min[index] = minf(forward_min[index - width], horizontal_low[index])
				forward_max[index] = maxf(forward_max[index - width], horizontal_high[index])
			var last := block_end * width + x
			backward_min[last] = horizontal_low[last]
			backward_max[last] = horizontal_high[last]
			for y in range(block_end - 1, block_start - 1, -1):
				var index := y * width + x
				backward_min[index] = minf(backward_min[index + width], horizontal_low[index])
				backward_max[index] = maxf(backward_max[index + width], horizontal_high[index])
	var flat := 0
	for y in height:
		var first := maxi(0, y - WINDOW_RADIUS)
		var last := mini(height - 1, y + WINDOW_RADIUS)
		for x in width:
			var index := y * width + x
			var low := horizontal_low[first * width + x]
			var high := horizontal_high[first * width + x]
			if last - first + 1 == WINDOW_SIZE:
				low = minf(backward_min[first * width + x], forward_min[last * width + x])
				high = maxf(backward_max[first * width + x], forward_max[last * width + x])
			else:
				for row in range(first + 1, last + 1):
					var sample := row * width + x
					if horizontal_low[sample] < low:
						low = horizontal_low[sample]
					if horizontal_high[sample] > high:
						high = horizontal_high[sample]
			if colors[index] == TRANSPARENT:
				continue
			if high - low < FLAT_RANGE:
				flat += 1
	return flat
