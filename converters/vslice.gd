static func get_new_parameters() -> Dictionary[String, Variant]:
	return Dictionary()

static func needs_metadata() -> bool:
	return true

static func convert_chart(args: Array[String]) -> void:
	if args.is_empty():
		return
	
	var chart_path: String = args[0]
	var meta_path: String = args[1]
	var directory: String = chart_path.get_base_dir()
	var file_name: String = chart_path.get_file().get_basename()
	
	var chart_text: String = FileAccess.get_file_as_string(chart_path)
	var chart_parse: Dictionary = JSON.parse_string(chart_text)
	
	var meta_text: String = FileAccess.get_file_as_string(meta_path)
	var meta_parse: Dictionary = JSON.parse_string(meta_text)
	
	var song_name: StringName = meta_parse.songName
	var metadata: RubiconLevelMetadata = RubiconLevelMetadata.new()
	metadata.title = song_name
	
	var time_changes: Array = meta_parse.timeChanges
	var first_tc: RubiconTimeChange = RubiconTimeChange.new()
	first_tc.bpm = time_changes[0]["bpm"]
	first_tc.measure = 0
	first_tc.time_signature_numerator = meta_parse["beatsPerMeasure"] if meta_parse.has("beatsPerMeasure") else 4.0
	first_tc.time_signature_denominator = meta_parse["stepsPerBeat"] if meta_parse.has("stepsPerBeat") else 4.0
	metadata.time_changes.append(first_tc)
	
	var time_change_events: Dictionary[float, Dictionary]
	for time_change: Dictionary in time_changes:
		var new_time_change: Dictionary
		new_time_change.set("bpm", time_change.bpm)
		
		new_time_change.set("num", time_change.n if new_time_change.has("n") else 4)
		new_time_change.set("denom", time_change.d if new_time_change.has("d") else 4)
		
		time_change_events.set(time_change.t, new_time_change)
	
	var unknown_events: Array[String]
	for event: Dictionary in chart_parse.events:
		var event_name: String = event.e
		
		# event parsing Potenitally for later, if we decide to actually use it
		match event_name:
			_:
				if !unknown_events.has(event_name):
					print('Unknown event "'+ event_name +'" skipped')
					unknown_events.append(event_name)
				continue
	
	for time: float in time_change_events.keys():
		# Skip first time change as its parsed earlier.
		if time == 0.0:
			continue
		
		var time_change_data: Dictionary = time_change_events[time]
		var last_time_change: RubiconTimeChange = metadata.time_changes[metadata.time_changes.size()-1]
		
		var new_time_change: RubiconTimeChange = RubiconTimeChange.new()
		new_time_change.measure = RubiconTimeChange.get_measure_at_millisecond(metadata.time_changes, time)
		new_time_change.bpm = time_change_data["bpm"] if time_change_data.has("bpm") else last_time_change.bpm
		new_time_change.time_signature_numerator = time_change_data["num"] if time_change_data.has("num") else last_time_change.time_signature_numerator
		new_time_change.time_signature_denominator = time_change_data["denom"] if time_change_data.has("denom") else last_time_change.time_signature_denominator
		
		metadata.time_changes.append(new_time_change)
		RubiconTimeChange.update(metadata.time_changes)
	
	for difficulty_name: String in chart_parse.notes.keys():
		var scroll_multiplier: float = 0.6667
		var editor_settings: EditorSettings = EditorInterface.get_editor_settings()
		if editor_settings.has_setting("rubichart_converter/general/initial_scroll_multiplier"):
			scroll_multiplier = editor_settings.get_setting("rubichart_converter/general/initial_scroll_multiplier")
		
		var controller_charts: Dictionary[StringName, RubiChart] = {
			&"player": RubiChart.new(),
			&"opponent": RubiChart.new()
		}
		
		for note_data: Dictionary in chart_parse.notes[difficulty_name]:
			var lane: int = floori(note_data.d) % 4
			var length_ms: float = note_data.l if note_data.has("l") else 0
			var starting_ms: float = note_data.t
			var type: String = note_data.k if note_data.has("k") else ""
			var is_player_note: bool = floori(note_data.d) <= 3
			if is_player_note:print("hello")
			
			var measure_time: float = RubiconTimeChange.get_measure_at_millisecond(metadata.time_changes, starting_ms)
			var measure_length: float = RubiconTimeChange.get_measure_at_millisecond(metadata.time_changes, starting_ms + length_ms) - measure_time
				
			var note: RubiChartNote = RubiChartNote.new()
			note.id = "mania_lane%s" % [lane]
			if !type.is_empty():
				note.type = type
			
			var controller: StringName = &"player" if is_player_note else &"opponent"
			chart_add_note_at_measure_time(controller_charts[controller], note, measure_time, measure_length)
		
		for controller: StringName in controller_charts.keys():
			var chart: RubiChart = controller_charts[controller]
			chart.scroll_multiplier = chart_parse.scrollSpeed[difficulty_name] * scroll_multiplier
			
			var final_dir: String = "%s/%s" % [directory, difficulty_name]
			if !DirAccess.dir_exists_absolute(final_dir):
				var err: Error = DirAccess.make_dir_recursive_absolute(final_dir)
				if err != OK:
					printerr("Error making directories for chart difficulties, most likely due to missing permissions.")
					return
			
			ResourceSaver.save(chart, "%s/%s_%s.tres" % [final_dir, file_name, controller])
	
	ResourceSaver.save(metadata, "%s/meta.tres" % [directory])

static func is_equal_approx_with_tolerance(a : float, b : float, tolerance : float) -> bool:
	if a == b:
		return true
	
	return absf(a - b) < tolerance

static func chart_add_note_at_measure_time(chart : RubiChart, note : RubiChartNote, measure_time : float, length : float) -> void:
	var base_measure : int = floori(measure_time)
	var measure_offset : float = measure_time - base_measure
	
	var offset : int = clampi(roundi(measure_offset * RubiChart.quants.back()), 0, RubiChart.quants.back() - 1)
	var quant : RubiChart.Quant = RubiChart.quants.back()
	for cur_quant in RubiChart.quants:
		var result : float = measure_offset * cur_quant
		var is_snapped : bool = fmod(result, 1) == 0
		if not is_snapped:
			var rounded_result : int = roundi(result)
			if not is_equal_approx_with_tolerance(result, rounded_result, 0.1):
				continue
			
			offset = rounded_result
			quant = cur_quant
			break
		
		offset = result
		quant = cur_quant
		break
	
	RubiChartEditorFunctions.chart_add_note_start(chart, note, base_measure, offset, quant)
	if length <= 0:
		return
	
	base_measure = floori(measure_time + length)
	measure_offset = measure_time + length - base_measure
	
	offset = clampi(roundi(measure_offset * RubiChart.quants.back()), 0, RubiChart.quants.back() - 1)
	quant = RubiChart.quants.back()
	for cur_quant in RubiChart.quants:
		var result : float = measure_offset * cur_quant
		var is_snapped : bool = fmod(result, 1) == 0
		if not is_snapped:
			var rounded_result : int = roundi(result)
			if not is_equal_approx_with_tolerance(result, rounded_result, 0.1):
				continue
			
			offset = rounded_result
			quant = cur_quant
			break
		
		offset = result
		quant = cur_quant
		break
	
	RubiChartEditorFunctions.chart_add_note_end(chart, note, base_measure, offset, quant)
