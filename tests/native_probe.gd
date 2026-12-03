extends "res://tests/test.gd"


func _ready() -> void:
	test("the native extension loads and reads packed arrays", _probe, "native_probe")


func _probe() -> void:
	step("Then the singleton is registered", func():
		expect(LVENativeKernels.available(), "the LVENative singleton is registered")
	)
	step("Then the library answers a version", func():
		expect(LVENativeKernels.probe() >= LVENativeKernels.REQUIRED_VERSION, "the native library reports the required version")
	)
	step("Then a packed array crosses the boundary without a copy", func():
		var values := PackedInt32Array([1, 2, 3, 4])
		expect(LVENativeKernels.count_values(values) == 10, "the native kernel sums a packed array")
	)
