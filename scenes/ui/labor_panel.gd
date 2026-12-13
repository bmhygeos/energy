extends CanvasLayer
## Panneau « Main-d'œuvre » (M) : habitants, actifs, chômeurs, besoins, et
## par type de zone les tuiles, places, travailleurs affectés, la production
## prévue et la priorité.

const UNEMPLOYED_COLOR := Color("ff7a6e")
const MUTED_COLOR := Color(1, 1, 1, 0.6)
## Ordre des choix de priorité : automatique, puis 0 à 5.
const PRIORITY_CHOICES: Array[int] = [Labor.AUTO, 0, 1, 2, 3, 4, 5]

var _panel: PanelContainer
var _summary: Label
var _needs: Label
## Par type de zone : [tuiles, places, affectés, prévu, priorité].
var _rows: Dictionary[ZoneDef, Array] = {}


func _ready() -> void:
	_build()
	_panel.hide()
	EventBus.labor_changed.connect(_refresh)
	EventBus.zones_changed.connect(func(_c: Array[Vector2i]) -> void: _refresh())
	EventBus.game_started.connect(func(_s: int) -> void: _refresh())
	EventBus.season_changed.connect(func(_s: int, _y: int) -> void: _refresh())
	EventBus.population_changed.connect(_refresh)
	EventBus.expeditions_changed.connect(func() -> void:
		if GameState.exploration.expeditions.is_empty() or GameClock.tick % GameDate.HOURS_PER_DAY == 0:
			_refresh())
	_refresh()


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("labor"):
		toggle()
		get_viewport().set_input_as_handled()


func toggle() -> void:
	_panel.visible = not _panel.visible
	_refresh()


func is_open() -> bool:
	return _panel.visible


func _build() -> void:
	_panel = PanelContainer.new()
	_panel.anchor_top = 1.0
	_panel.anchor_bottom = 1.0
	_panel.offset_left = 12.0
	_panel.offset_bottom = -12.0
	_panel.grow_vertical = Control.GROW_DIRECTION_BEGIN
	add_child(_panel)
	var margin := MarginContainer.new()
	for side in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 10)
	_panel.add_child(margin)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 6)
	margin.add_child(box)
	var header := HBoxContainer.new()
	box.add_child(header)
	var title := Label.new()
	title.text = "Main-d'œuvre (M)"
	title.add_theme_font_size_override("font_size", 18)
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header.add_child(title)
	var close := Button.new()
	close.text = "×"
	close.focus_mode = Control.FOCUS_NONE
	close.pressed.connect(toggle)
	header.add_child(close)
	_summary = Label.new()
	box.add_child(_summary)
	_needs = Label.new()
	_needs.modulate = MUTED_COLOR
	box.add_child(_needs)
	var grid := GridContainer.new()
	grid.columns = 6
	grid.add_theme_constant_override("h_separation", 14)
	box.add_child(grid)
	for text in ["Zone", "Tuiles", "Places", "Affectés", "Prévu /j", "Priorité"]:
		var label := Label.new()
		label.text = text
		label.modulate = MUTED_COLOR
		grid.add_child(label)
	for def in ZoneDb.DEFS:
		var name_label := Label.new()
		name_label.text = def.display_name
		name_label.add_theme_color_override("font_color", def.color.lightened(0.3))
		grid.add_child(name_label)
		var cells: Array = []
		for k in 4:
			var label := Label.new()
			label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
			grid.add_child(label)
			cells.append(label)
		var priority := OptionButton.new()
		priority.focus_mode = Control.FOCUS_NONE
		for choice in PRIORITY_CHOICES:
			priority.add_item("Auto (%d)" % Labor.AUTO_PRIORITY if choice == Labor.AUTO else str(choice))
		priority.tooltip_text = "Priorité de %s : 0 (aucun travailleur) à 5 ; automatique par défaut." % def.display_name.to_lower()
		priority.item_selected.connect(func(index: int) -> void:
			GameState.set_priority(def, PRIORITY_CHOICES[index]))
		grid.add_child(priority)
		cells.append(priority)
		_rows[def] = cells
	var note := Label.new()
	note.text = "Répartition au prorata priorité × places (comptées au plus jusqu'au nombre d'actifs) ;\nchanger de zone prend %d h. Auto : priorité haute quand la nourriture (ou le bois)\nmanque ; personne hors saison ni quand le stock est plein." % Labor.REASSIGN_HOURS
	note.modulate = MUTED_COLOR
	note.add_theme_font_size_override("font_size", 13)
	box.add_child(note)


func _refresh() -> void:
	var labor := GameState.labor
	var population := GameState.population
	if labor == null or not _panel.visible:
		return
	var unemployed := labor.unemployed()
	_summary.text = "Habitants %d  ·  actifs %d  ·  au travail %d  ·  en route %d  ·  chômeurs %d" % [
		population.count, population.active(), labor.employed(), labor.in_transit(), unemployed]
	var explorers := GameState.exploration.members_out()
	if explorers > 0:
		_summary.text += "  ·  en expédition %d" % explorers
	_summary.add_theme_color_override("font_color", UNEMPLOYED_COLOR if unemployed > 0 else Color.WHITE)
	var season := GameDate.season(GameClock.tick)
	_needs.text = "Besoins : nourriture %s /j  ·  chaleur %s /j%s" % [Format.decimal(GameState.food_need()),
		Format.decimal(GameState.heat_need(season)), {GameDate.SUMMER: " (été)", GameDate.WINTER: " (hiver)"}.get(season, "")]
	if GameState.wood_need(season) > 0.0:
		_needs.text += "  ·  bois %s /j (chauffage)" % Format.decimal(GameState.wood_need(season))
	if GameState.gas_heat_need(season) > 0.0:
		_needs.text += "  ·  gaz %s /j (chauffage)" % Format.decimal(GameState.gas_heat_need(season))
	if GameState.coal_heat_need(season) > 0.0:
		_needs.text += "  ·  charbon %s /j (chauffage)" % Format.decimal(GameState.coal_heat_need(season))
	if GameState.tractor_fuel_need() > 0.0:
		_needs.text += "  ·  carburant %s /j (tracteurs, %d %%)" % [Format.decimal(GameState.tractor_fuel_need()),
			roundi(GameState.production.tractor_fuel * 100.0)]
	if GameState.fuel_heat_need(season) > 0.0:
		_needs.text += "  ·  fioul %s /j (chauffage)" % Format.decimal(GameState.fuel_heat_need(season))
	var mix := GameState.heat_mix()
	if mix[GameState.Heat.WOOD] < 1.0:
		_needs.text += "  ·  chaleur : bois %d %%, charbon %d %%, fioul %d %%, gaz %d %%, courant %d %%" % [
			roundi(mix[GameState.Heat.WOOD] * 100.0), roundi(mix[GameState.Heat.COAL] * 100.0),
			roundi(mix[GameState.Heat.FUEL] * 100.0), roundi(mix[GameState.Heat.GAS] * 100.0),
			roundi(mix[GameState.Heat.ELECTRICITY] * 100.0)]
	if GameState.clothes_need() > 0.0:
		_needs.text += "  ·  vêtements %s /j" % Format.decimal(GameState.clothes_need())
	if GameState.light_need() > 0.0:
		_needs.text += "  ·  carburant %s /j (éclairage)" % Format.decimal(GameState.light_need())
	if GameState.goods_need() > 0.0:
		_needs.text += "  ·  biens %s /j  ·  soins %d %%  ·  ordre %d %%" % [Format.decimal(GameState.goods_need()),
			roundi(GameState.health_coverage() * 100.0), roundi(GameState.order_coverage() * 100.0)]
	if GameState.tier.level >= GameState.CITY_STATE_TIER:
		_needs.text += "  ·  éducation %d %%  ·  culture %d %%" % [roundi(GameState.education_coverage() * 100.0),
			roundi(GameState.culture_coverage() * 100.0)]
	var grid := GameState.grid
	if not grid.connected.is_empty():
		_needs.text += "\nÉlectricité : %s sur %s demandés (%d %%)  ·  réseau %s" % [PowerMeter.format(grid.supplied),
			PowerMeter.format(grid.demand), roundi(grid.coverage * 100.0), PowerMeter.format(grid.capacity(season))]
		var sources := PackedStringArray()
		for part: Array in [["eau", grid.hydro], ["vent", grid.wind_power], ["soleil", grid.solar], ["uranium", grid.nuclear]]:
			if part[1] > 0.0:
				sources.append("%s %s" % [part[0], PowerMeter.format(part[1])])
		if grid.stored > 0.0:
			sources.append("batteries la nuit %s" % PowerMeter.format(grid.stored))
		if grid.heat_demand > 0.0:
			sources.append("chauffage %s" % PowerMeter.format(grid.heat_demand))
		if grid.machine_demand > 0.0:
			sources.append("machines %s%s" % [PowerMeter.format(grid.machine_demand), "" if GameState.machines_powered() else " (à l'arrêt)"])
		if not sources.is_empty():
			_needs.text += "  ·  " + ", ".join(sources)
	var draft := GameState.draft
	if draft.capacity > 0 or draft.count() > 0:
		_needs.text += "\nChevaux %d / %d (écuries)  ·  attelés %d  ·  en expédition %d  ·  fourrage %s /j" % [
			draft.count(), draft.capacity, draft.working(), draft.away, Format.decimal(draft.fodder_need())]
	var rails := GameState.rails
	if not rails.served.is_empty():
		_needs.text += "\nTrains : %d gare%s desservie%s  ·  charbon %s /j%s" % [rails.served.size(),
			"s" if rails.served.size() > 1 else "", "s" if rails.served.size() > 1 else "",
			Format.decimal(rails.coal_need()), "" if rails.running else "  ·  à l'arrêt (plus de charbon)"]
	var roads := GameState.roads
	if not roads.served_depots.is_empty():
		_needs.text += "\nCamions : %d dépôt%s  ·  %d / %d travailleurs desservis  ·  %s%s" % [roads.served_depots.size(),
			"s" if roads.served_depots.size() > 1 else "", roads.truck_load, roads.capacity(),
			"carburant %s /j%s" % [Format.decimal(roads.fuel_need()), "  ·  %d électrique%s (bornes), courant %s" % [roads.electric_depots(),
				"s" if roads.electric_depots() > 1 else "", PowerMeter.format(roads.electric_watts())] if roads.electric else ""],
			"" if roads.running else "  ·  à l'arrêt"]
	var space: Space = GameState.space
	if space and (space.progress > 0.0 or space.rockets > 0 or space.launches > 0 or space.lunar_project):
		var orbit := PackedStringArray()
		for kind in space.kinds:
			orbit.append("%s (%s)" % [Space.KIND_NAMES[kind], Space.ORBIT_NAMES[Space.orbit_of(kind)]])
		_needs.text += "\nEspace : fusée %d %%  ·  prêtes %d  ·  lancements %d  ·  satellites %d%s%s" % [
			roundi(space.progress / Space.ROCKET_WORK_DAYS * 100.0), space.rockets, space.launches, space.satellites,
			" (%s)" % ", ".join(orbit) if not orbit.is_empty() else "",
			"  ·  planète cartographiée %d %%" % roundi(space.surveyed(GameState.world_map.size.x) * 100.0) if space.satellites > 0 else ""]
		if space.moon_landed:
			_needs.text += "  ·  équipage sur la Lune"
		elif space.lunar_project:
			_needs.text += "  ·  fusée lunaire %s" % ("prête" if space.lunar_ready else "%d %%" % roundi(
				space.lunar_progress / Space.LUNAR_WORK_DAYS * 100.0))
	if GameState.steam_coal_need() > 0.0:
		_needs.text += "\nMachines à vapeur : charbon %s /j%s" % [Format.decimal(GameState.steam_coal_need()),
			"" if GameState.steam_running else "  ·  à l'arrêt"]
	if GameState.research.is_done(&"charcoal"):
		_needs.text += "\nCharbon de bois : %d %% du bois coupé (%s bois pour 1 charbon)" % [
			roundi(GameState.CHARCOAL_WOOD_SHARE * 100.0), Format.decimal(GameState.WOOD_PER_CHARCOAL)]
	for def: ZoneDef in _rows:
		var row := _rows[def]
		(row[0] as Label).text = str(GameState.zones.tile_count(def))
		(row[1] as Label).text = str(GameState.zones.places(def))
		(row[2] as Label).text = str(labor.assigned[def])
		(row[3] as Label).text = "%s %s" % [Format.decimal(GameState.production.expected_per_day(def, season)),
			Stockpile.GOOD_NAMES[def.output].to_lower()]
		var priority := row[4] as OptionButton
		priority.set_item_text(0, "Auto (%d)" % labor.auto_priorities[def])
		priority.select(PRIORITY_CHOICES.find(labor.priorities[def]))
