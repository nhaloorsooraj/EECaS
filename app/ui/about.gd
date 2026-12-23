extends AcceptDialog

func _ready() -> void:
	%Version.text = "Version %s, under development.   Godot %s" % [ProjectSettings.get_setting("application/config/version"), Engine.get_version_info().string]
	%GitHub.pressed.connect(func(): OS.shell_open(%GitHub.tooltip_text))
	add_button("Copy version", true, "copy")
	custom_action.connect(func(_name): DisplayServer.clipboard_set("EECaS %s, %s %s" % [%Version.text, OS.get_name(), OS.get_version()]))
