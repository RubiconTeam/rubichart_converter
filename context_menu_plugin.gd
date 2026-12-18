@tool
extends EditorContextMenuPlugin

enum ChartType {
	INVALID,
	CODENAME,
	FUNKIN,
	FANTASY,
	VSLICE
}

const Converters: Dictionary[String, GDScript] = {
	"CODENAME": preload("res://addons/rubichart_converter/converters/codename.gd"),
	"FUNKIN": preload("res://addons/rubichart_converter/converters/funkin.gd"),
	"FANTASY": preload("res://addons/rubichart_converter/converters/fantasy.gd"),
	"VSLICE": preload("res://addons/rubichart_converter/converters/vslice.gd")
}

const MetaSelector: PackedScene = preload("res://addons/rubichart_converter/converter_meta_selector.tscn")
const CameraChangeSelectAnimation: PackedScene = preload("res://addons/rubichart_converter/camera_change_select_animation.tscn")

var _chart_type: ChartType
var _chart_parse: Dictionary
var _anim_player: AnimationPlayer

func _popup_menu(paths: PackedStringArray) -> void:
	if paths.size() > 1:
		return
	
	if !paths[0].ends_with(".json"):
		return
	
	var chart_text: String = FileAccess.get_file_as_string(paths[0]).to_lower()
	var chart_parse: Dictionary = JSON.parse_string(chart_text)
	_chart_type = ChartType.INVALID
	
	if chart_parse.has("song"):
		_chart_type = ChartType.FUNKIN
	if chart_parse.has("codenamechart"):
		_chart_type = ChartType.CODENAME
	if chart_parse.has("generatedby"):
		_chart_type = ChartType.VSLICE
	if chart_parse.has("charactercharts"):
		_chart_type = ChartType.FANTASY
	
	if _chart_type == ChartType.INVALID:
		return
	
	var icon: Texture2D = EditorInterface.get_editor_theme().get_icon(&"New",&"EditorIcons")
	add_context_menu_item("Convert %s to RubiChart" % [ChartType.keys()[_chart_type]], _make_chart, icon)
	match _chart_type:
		ChartType.FUNKIN, ChartType.CODENAME, ChartType.VSLICE:
			_chart_parse = chart_parse
			var key_icon: Texture2D = EditorInterface.get_editor_theme().get_icon(&"KeyNext",&"EditorIcons")
			add_context_menu_item("Add Camera Changes to selected AnimationPlayer", _select_position_setter, key_icon)

func _make_chart(args: Array) -> void:
	var _args: Array[String] = []
	_args.append(args[0])
	var chart_type_string: String = ChartType.keys()[_chart_type]
	if Converters[chart_type_string] == null:
		return
	
	if !Converters[chart_type_string].needs_metadata():
		Converters[chart_type_string].convert_chart(_args)
		return
	
	var chart_base_dir: String = args[0].get_base_dir()
	var meta_selector: Window = MetaSelector.instantiate()
	meta_selector._chart_base_path = chart_base_dir
	meta_selector._chart_type = chart_type_string
	
	var predict_meta_file: String = "%s/meta.json" % [chart_base_dir]
	if FileAccess.file_exists(predict_meta_file):
		meta_selector.file_path.text = predict_meta_file
		meta_selector.accept_button.disabled = false
	
	EditorInterface.get_base_control().add_child(meta_selector)
	meta_selector.connect(&"accepted", func(meta_path: String, skipped: bool):
		if !skipped and !meta_path.is_empty():
			_args.append(meta_path)
		elif meta_path.is_empty():
			return
		Converters[chart_type_string].convert_chart(_args)
		)

func _select_position_setter(args: Array) -> void:
	var selection: Array[Node] = EditorInterface.get_selection().get_selected_nodes()
	if selection.is_empty():
		warn_no_selection()
		return
	
	var selected: Node = selection[0]
	if selected is not AnimationPlayer:
		warn_no_selection()
		return
	
	_anim_player = selected
	EditorInterface.popup_node_selector(_select_animation, [&"RubiconPositionSetter"])

func _select_animation(setter_path: NodePath):
	var anim_select: AcceptDialog = CameraChangeSelectAnimation.instantiate()
	
	for anim: String in _anim_player.get_animation_list():
		anim_select.option_button.add_item(anim)
	
	EditorInterface.get_base_control().add_child(anim_select)
	anim_select.confirmed.connect(func():
		var anim_name: String = anim_select.option_button.get_item_text(anim_select.option_button.selected)
		var animation: Animation = _anim_player.get_animation(anim_name)
		_convert_camera_changes(animation, setter_path)
		)

func _convert_camera_changes(animation: Animation, setter_path: NodePath) -> void:
	var setter: RubiconPositionSetter = EditorInterface.get_edited_scene_root().get_node(setter_path)
	var anim_player_root: Node = _anim_player.get_node(_anim_player.root_node)
	var track_path: String = "%s:current_point" % [anim_player_root.get_path_to(setter)]
	
	var track_idx: int = animation.add_track(Animation.TYPE_VALUE)
	animation.track_set_path(track_idx, track_path)
	animation.value_track_set_update_mode(track_idx, Animation.UPDATE_CONTINUOUS)
	animation.track_set_interpolation_type(track_idx, Animation.INTERPOLATION_NEAREST)
	
	match _chart_type:
		ChartType.CODENAME:
			for event: Dictionary in _chart_parse.events:
				if (event.has("name") and event.name.to_lower() == "camera movement") or (event.has("type") and event.type == 1):
					
					# temporarily hardcode to Opponent and Player.
					var key_value: StringName = &"Opponent" if event.params[0] == 0 else &"Player"
					animation.track_insert_key(track_idx, event.time / 1000, key_value)
		
		ChartType.VSLICE:
			for event: Dictionary in _chart_parse.events:
				if event.e.to_lower() == "focuscamera":
					# temporarily hardcode to Opponent and Player
					var characters: PackedStringArray = [&"Player", &"Opponent", &"Speaker"]
					var char: int = event["v"]["char"]
					if char >= characters.size():
						continue
					
					var key_value: StringName = characters[char]
					animation.track_insert_key(track_idx, event.t / 1000, key_value)
		
		ChartType.FUNKIN:
			var characters: PackedStringArray = [&"Player", &"Opponent", &"Speaker"]
			var last_change: StringName
			
			var time_changes: Array[RubiconTimeChange]
			var first_tc : RubiconTimeChange = RubiconTimeChange.new()
			first_tc.bpm = _chart_parse.song.bpm
			first_tc.measure = 0
			first_tc.time_signature_numerator = 4
			first_tc.time_signature_denominator = 4
			time_changes.append(first_tc)
			
			var sections : Array = _chart_parse.song.notes
			for measure in sections.size():
				var section : Dictionary = sections[measure]
				if not section.has("changebpm") or not section["changebpm"]:
					continue
				
				var time_change : RubiconTimeChange = RubiconTimeChange.new()
				time_change.measure = measure
				time_change.bpm = section["bpm"]
				time_change.time_signature_denominator = section["lengthinsteps"] / 4
				time_change.time_signature_numerator = 4
				
				time_changes.append(time_change)
			
			RubiconTimeChange.update(time_changes)
			
			for measure in sections.size():
				var section : Dictionary = sections[measure]
				var is_player_section: bool = section.musthitsection
				var change: StringName = characters[0] if is_player_section else characters[1]
				
				if section.has("gfsection"):
					change = characters[2]
				
				if change == last_change:
					continue
				last_change = change
				
				var key_value: StringName = change
				var track_time: float = RubiconTimeChange.get_millisecond_at_measure(time_changes, measure) / 1000.0
				animation.track_insert_key(track_idx, track_time, change)

func warn_no_selection() -> void:
	var warning_window: AcceptDialog = AcceptDialog.new()
	warning_window.dialog_text = "You have to select an AnimationPlayer node in the scene tree to continue!"
	warning_window.unresizable = true
	EditorInterface.get_base_control().add_child(warning_window)
	warning_window.popup_centered()
	
	warning_window.confirmed.connect(func():
		warning_window.queue_free()
		)
	warning_window.canceled.connect(func():
		warning_window.queue_free()
		)
