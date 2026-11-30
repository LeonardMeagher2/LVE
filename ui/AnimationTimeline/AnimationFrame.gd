class_name AnimationFrame
extends PanelContainer


var frame_index := 0


func set_frame(value:int) -> void:
	%Button.button_pressed = State.current_frame == value
	%Delay.value = State.document.frame_delay(value)


func _ready() -> void:
	%Button.set("frame", self)
	set_frame(frame_index)
	State.frame_changed.connect(_on_frame_changed)


func _on_frame_changed() -> void:
	set_frame(frame_index)


func _on_delay_value_changed(value: float) -> void:
	State.set_frame_delay(frame_index, int(value))


func _on_button_toggled(toggled_on: bool) -> void:
	if toggled_on:
		State.current_frame = frame_index
