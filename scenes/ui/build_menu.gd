extends CanvasLayer
## Menu de construction (à gauche : zones à peindre, territoire — expédition —,
## bâtiments, démolition),
## bandeau d'aide de l'outil actif (en bas) et messages brefs au joueur.

const OK_COLOR := "#7ee787"
const ERROR_COLOR := "#ff7a6e"
const TOAST_SECONDS := 2.5

var _mode := BuildTool.Mode.SELECT
var _def: BuildingDef
var _zone_def: ZoneDef
var _placement: BuildingRegistry.Placement
var _zone_plan: ZoneMap.Plan
var _track_plan: TrackNetwork.Plan
var _hovered := Vector2i(-1, -1)
var _group := ButtonGroup.new()
## Définition → boutons (un par carte où elle se construit).
var _build_buttons: Dictionary[BuildingDef, Array] = {}
var _zone_buttons: Dictionary[ZoneDef, Button] = {}
var _erase_zone_button: Button
var _demolish_button: Button
var _upgrade_button: Button
var _expedition_button: Button
var _rail_button: Button
var _road_button: Button
var _line_button: Button
var _canal_button: Button
var _members: SpinBox
var _days: SpinBox
var _horses: SpinBox
var _horses_row: HBoxContainer
var _expedition_status: Label
## Départ des expéditions : le village ou un avant-poste relié.
var _origin: OptionButton
var _toast_tween: Tween
## Entrées du menu propres à une carte (vrai : ville ; faux : monde),
## affichées seulement quand elle est à l'écran.
var _site_of: Dictionary[Control, bool] = {}

@onready var _list: VBoxContainer = %List
@onready var _hint_panel: PanelContainer = $HintPanel
@onready var _hint: RichTextLabel = %Hint
@onready var _toast: Label = %Toast


func _ready() -> void:
	_group.allow_unpress = true
	_build_list()
	EventBus.tool_changed.connect(_on_tool_changed)
	EventBus.placement_previewed.connect(func(p: BuildingRegistry.Placement) -> void:
		_placement = p
		_refresh_hint())
	EventBus.tile_hovered.connect(func(c: Vector2i) -> void:
		_hovered = c
		if _mode == BuildTool.Mode.DEMOLISH or _mode == BuildTool.Mode.UPGRADE:
			_refresh_hint())
	EventBus.zone_plan_previewed.connect(func(p: ZoneMap.Plan) -> void:
		_zone_plan = p
		_refresh_hint())
	EventBus.track_plan_previewed.connect(func(p: TrackNetwork.Plan) -> void:
		_track_plan = p
		_refresh_hint())
	EventBus.tile_hovered.connect(func(_c: Vector2i) -> void:
		if _mode == BuildTool.Mode.EXPEDITION:
			_refresh_hint())
	EventBus.expedition_target_clicked.connect(_on_expedition_target)
	EventBus.expeditions_changed.connect(_refresh_expedition_status)
	EventBus.game_started.connect(func(_s: int) -> void: _refresh_expedition_status())
	EventBus.notified.connect(_show_toast)
	_toast.modulate.a = 0.0
	_on_tool_changed(BuildTool.Mode.SELECT, null)


func _build_list() -> void:
	var first := _list.get_child_count()
	_add_header("Zones")
	for def in ZoneDb.DEFS:
		var button := _tool_button(def.display_name)
		button.icon = _swatch(def.color)
		button.tooltip_text = _zone_tooltip(def)
		button.pressed.connect(func() -> void:
			_select_tool(button, BuildTool.Mode.ZONE, def))
		_zone_buttons[def] = button
	_erase_zone_button = _tool_button("Effacer les zones")
	_erase_zone_button.tooltip_text = "Glisser pour effacer les zones d'un rectangle."
	_erase_zone_button.pressed.connect(func() -> void:
		_select_tool(_erase_zone_button, BuildTool.Mode.ERASE_ZONE, null))
	_canal_button = _tool_button("Canal d'irrigation   %d bois" % roundi(CanalNetwork.WOOD_PER_TILE))
	_canal_button.tooltip_text = "\n".join(PackedStringArray(["Canal d'irrigation (recherche Irrigation)",
		"Glisser pour creuser un tracé en L ; %d bois par tuile ; sur les champs comme hors des zones, pas sur l'eau ni la montagne." % roundi(CanalNetwork.WOOD_PER_TILE),
		"Relié de proche en proche à une rivière, un lac ou un puits, il porte l'eau :",
		"les champs à %d tuiles ou moins de lui sont irrigués (+%d %%)." % [Production.IRRIGATION_RANGE,
			roundi((Production.IRRIGATION_BONUS - 1.0) * 100.0)],
		"Démolir comble un canal."]))
	_canal_button.pressed.connect(func() -> void:
		_select_tool(_canal_button, BuildTool.Mode.CANAL, null))
	_build_territory()
	_build_transport()
	_mark_site(first, false)
	for site in BuildingDef.Site.size():
		for category in BuildingDef.Category.size():
			var defs := BuildingDb.DEFS.filter(func(d: BuildingDef) -> bool:
				return d.category == category and d.player_buildable \
					and (d.on_city_map() if site == BuildingDef.Site.CITY else d.on_world_map()))
			if defs.is_empty():
				continue
			first = _list.get_child_count()
			_add_header(BuildingDef.CATEGORY_NAMES[category])
			for def: BuildingDef in defs:
				var button := _tool_button("%s   %s" % [def.display_name, def.describe_cost()])
				button.tooltip_text = _tooltip(def)
				button.pressed.connect(func() -> void:
					_select_tool(button, BuildTool.Mode.BUILD, def))
				if not _build_buttons.has(def):
					_build_buttons[def] = []
				_build_buttons[def].append(button)
			_mark_site(first, site == BuildingDef.Site.CITY)
	EventBus.view_changed.connect(_refresh_view)
	EventBus.game_started.connect(func(_s: int) -> void: _refresh_view())
	_refresh_view.call_deferred()
	_list.add_child(HSeparator.new())
	_upgrade_button = _tool_button("Améliorer")
	_upgrade_button.tooltip_text = "\n".join(PackedStringArray(["Améliore un bâtiment sur place, un niveau par palier ; il reste en service pendant les travaux.",
		"Maison → maison en pierre → maison bourgeoise → immeuble → tour d'habitation",
		"Grenier → grenier en pierre → grand grenier → entrepôt → silo",
		"Camp d'abattage → scierie (village)"]))
	_upgrade_button.pressed.connect(func() -> void:
		_select_tool(_upgrade_button, BuildTool.Mode.UPGRADE, null))
	_demolish_button = _tool_button("Démolir (X)")
	EventBus.tier_changed.connect(_refresh_tier_locks)
	EventBus.research_changed.connect(_refresh_tier_locks)
	EventBus.game_started.connect(func(_s: int) -> void: _refresh_tier_locks())
	_refresh_tier_locks.call_deferred()
	_demolish_button.tooltip_text = "Démolit un bâtiment, annule un chantier ou retire une voie ferrée."
	_demolish_button.pressed.connect(func() -> void:
		_select_tool(_demolish_button, BuildTool.Mode.DEMOLISH, null))


## Marque les entrées ajoutées depuis l'indice [param first] comme propres à
## la ville ([param city]) ou au monde.
func _mark_site(first: int, city: bool) -> void:
	for k in range(first, _list.get_child_count()):
		_site_of[_list.get_child(k) as Control] = city


## N'affiche que les entrées de la carte à l'écran ; un outil de l'autre carte
## est abandonné.
func _refresh_view() -> void:
	for control: Control in _site_of:
		control.visible = _site_of[control] == GameState.view_city
	if _horses_row:
		_horses_row.visible = _horses_row.visible and GameState.tier.level >= 2
	var stale := (_mode == BuildTool.Mode.BUILD and _def and not (_def.on_city_map() if GameState.view_city else _def.on_world_map())) \
		or GameState.view_city and _mode in [BuildTool.Mode.ZONE, BuildTool.Mode.ERASE_ZONE, BuildTool.Mode.RAIL,
			BuildTool.Mode.ROAD, BuildTool.Mode.LINE, BuildTool.Mode.CANAL, BuildTool.Mode.EXPEDITION]
	if stale:
		EventBus.tool_changed.emit(BuildTool.Mode.SELECT, null)


## Zones et bâtiments d'un palier pas encore atteint ou d'une recherche pas
## encore faite : grisés, palier ou recherche indiqués ; coûts (inventions) ;
## vivres des expéditions selon le palier.
func _refresh_tier_locks() -> void:
	var level: int = GameState.city_level() if GameState.tier else 1
	for d: ZoneDef in _zone_buttons:
		_lock(_zone_buttons[d], d.display_name, d.tier, level)
	for d: BuildingDef in _build_buttons:
		var built := GameState.build_level(d)
		var label := "%s   %s" % [built.display_name, d.describe_cost(GameState.build_costs(d))]
		var missing := d.research and not GameState.research.is_done(d.research)
		for button: Button in _build_buttons[d]:
			if missing and d.tier <= level:
				button.disabled = true
				button.text = "%s   (%s)" % [label, ResearchDb.get_def(d.research).display_name]
			else:
				_lock(button, label, d.tier, level)
	if _rail_button:
		var error := GameState.rails_error() if GameState.rails else "?"
		_rail_button.disabled = not error.is_empty()
		_rail_button.text = "Voie ferrée   %s" % _rail_cost_text() + ("" if error.is_empty() else "   (%s)" % (
			CityTier.NAMES[2] if level < 3 else ResearchDb.get_def(&"locomotive").display_name))
	if _road_button:
		_lock(_road_button, "Route   %s" % _road_cost_text(), GameState.ROAD_TIER, level)
	if _canal_button:
		var canal_error := GameState.canals_error() if GameState.canals else "?"
		_canal_button.disabled = not canal_error.is_empty()
		_canal_button.text = "Canal d'irrigation   %d bois" % roundi(CanalNetwork.WOOD_PER_TILE) + (
			"" if canal_error.is_empty() else "   (%s)" % ResearchDb.get_def(&"irrigation").display_name)
	if _line_button:
		var error := GameState.lines_error() if GameState.grid else "?"
		_line_button.disabled = not error.is_empty()
		_line_button.text = "Ligne électrique   %s" % _line_cost_text() + ("" if error.is_empty() else "   (%s)" % (
			CityTier.NAMES[3] if level < 4 else ResearchDb.get_def(&"conductivity").display_name))
	if _days:
		_update_days_limit()
		_horses_row.visible = level >= 2 and not GameState.view_city


func _lock(button: Button, label: String, needed: int, level: int) -> void:
	var locked := needed > level
	button.disabled = locked
	button.text = label + ("   (%s)" % CityTier.label(needed) if locked else "")


## Section « Transport » : routes (bourg), voies ferrées (bourg, recherche
## Locomotive).
func _build_transport() -> void:
	_add_header("Transport")
	_road_button = _tool_button("Route   %s" % _road_cost_text())
	_road_button.tooltip_text = "\n".join(PackedStringArray(["Route (bourg)",
		"Glisser pour poser un tracé en L ; %s par tuile, pont sur rivière ×%d ; pas sur l'eau ni la montagne." % [
			_road_cost_text(), roundi(TrackNetwork.BRIDGE_FACTOR)],
		"Elle passe sur les zones, les canaux, les lignes et les voies, et sous les bâtiments du monde.",
		"Reliée au village (une tuile à %d tuiles du centre ou moins), elle rapproche les tuiles à %d tuiles ou moins d'elle :" % [
			Labor.FREE_DISTANCE, RoadNetwork.REACH],
		"%d tuiles de route valent 1 tuile de marche. Sans combustible ; elle peut croiser une voie ferrée." % RoadNetwork.TILES_PER_WALK_TILE,
		"Démolir retire une route."]))
	_road_button.pressed.connect(func() -> void:
		_select_tool(_road_button, BuildTool.Mode.ROAD, null))
	_rail_button = _tool_button("Voie ferrée   %s" % _rail_cost_text())
	_rail_button.tooltip_text = "\n".join(PackedStringArray(["Voie ferrée (bourg, recherche Locomotive)",
		"Glisser pour poser un tracé en L ; %s par tuile, pont sur rivière ×%d ; pas sur l'eau, la montagne ni les zones." % [
			_rail_cost_text(), roundi(RailNetwork.BRIDGE_FACTOR)],
		"Une gare touchant la voie et reliée à une gare du village (à %d tuiles du centre ou moins) rapproche" % Labor.FREE_DISTANCE,
		"les tuiles autour d'elle : distance comptée depuis la gare, plus 1 tuile pour %d tuiles de voie." % RailNetwork.RAIL_TILES_PER_WALK_TILE,
		"Les convois brûlent du charbon (%s par gare et par jour, plus %s par tuile de voie) ; sans charbon, ils s'arrêtent." % [
			Format.decimal(RailNetwork.COAL_PER_STATION_PER_DAY), Format.decimal(RailNetwork.COAL_PER_RAIL_TILE_PER_DAY, 2)],
		"Démolir retire une voie."]))
	_rail_button.pressed.connect(func() -> void:
		_select_tool(_rail_button, BuildTool.Mode.RAIL, null))
	_line_button = _tool_button("Ligne électrique   %s" % _line_cost_text())
	_line_button.tooltip_text = "\n".join(PackedStringArray(["Ligne électrique (ville, recherche Conductivité du cuivre)",
		"Glisser pour poser un tracé en L ; %s par tuile, sur rivière ×%d ; pas sur l'eau, la montagne ni les zones." % [
			_line_cost_text(), roundi(TrackNetwork.BRIDGE_FACTOR)],
		"Reliée au village (une tuile à %d tuiles du centre ou moins), elle raccorde les centrales et barrages qui la touchent." % Labor.FREE_DISTANCE,
		"Le courant remplace le carburant des lampes et accélère forges, tissages et raffineries (jusqu'à +%d %%)." % roundi(PowerGrid.INDUSTRY_BONUS * 100.0),
		"Démolir retire une ligne."]))
	_line_button.pressed.connect(func() -> void:
		_select_tool(_line_button, BuildTool.Mode.LINE, null))


static func _road_cost_text() -> String:
	return "%d pierre" % roundi(RoadNetwork.STONE_PER_TILE)


static func _line_cost_text() -> String:
	return "%d cuivre" % roundi(PowerGrid.COPPER_PER_TILE)


static func _rail_cost_text() -> String:
	return "%d fer, %d bois" % [roundi(RailNetwork.IRON_PER_TILE), roundi(RailNetwork.WOOD_PER_TILE)]


## Section « Territoire » : expédition (effectif, jours de vivres, état de
## l'expédition en cours).
func _build_territory() -> void:
	_add_header("Territoire")
	_expedition_button = _tool_button("Expédition")
	_expedition_button.tooltip_text = "\n".join(PackedStringArray(["Expédition",
		"Des habitants actifs quittent le travail et partent explorer avec des vivres pris au grenier.",
		"Ils marchent en ligne droite vers la tuile choisie (lent en forêt, en colline et aux gués ;",
		"lacs et mer infranchissables sans port), annexent au territoire les tuiles autour d'eux puis reviennent.",
		"Au plus %d explorateurs ; expéditions simultanées et jours de vivres : %d et %d au hameau, %d et %d à partir du village." % [
			Exploration.MAX_MEMBERS, Exploration.MAX_EXPEDITIONS[0], Exploration.MAX_DAYS[0],
			Exploration.MAX_EXPEDITIONS[1], Exploration.MAX_DAYS[1]]]))
	_expedition_button.pressed.connect(func() -> void:
		_select_tool(_expedition_button, BuildTool.Mode.EXPEDITION, null))
	var row := HBoxContainer.new()
	_members = _spin_box(1, Exploration.MAX_MEMBERS, 3, "Explorateurs")
	_days = _spin_box(1, 40, 8, "Jours de vivres")
	for pair in [["Explorateurs", _members], ["Vivres (j)", _days]]:
		var label := Label.new()
		label.text = pair[0]
		label.modulate = Color(1, 1, 1, 0.6)
		row.add_child(label)
		row.add_child(pair[1])
	_list.add_child(row)
	_horses_row = HBoxContainer.new()
	_horses = _spin_box(0, 20, 0, "Chevaux de bât : chacun porte %d fois les vivres d'un explorateur.\nAu bourg, un cheval par explorateur : éclaireurs à cheval, %s fois plus rapides.\nÀ la ville, véhicules à moteur (%s fois la marche, navires à %d tuiles par jour, %s carburant par explorateur et par jour) ; à la cité-État, avion (%d tuiles par jour partout, %s carburant). Sans carburant : à cheval ou à pied." % [
		roundi(DraftAnimals.PACK_FACTOR), Format.decimal(Exploration.MOUNTED_SPEED), Format.decimal(Exploration.MOTOR_SPEED),
		roundi(Exploration.MOTOR_SHIP_TILES_PER_DAY), Format.decimal(Exploration.MOTOR_FUEL_PER_MEMBER_PER_DAY),
		roundi(Exploration.PLANE_TILES_PER_DAY), Format.decimal(Exploration.PLANE_FUEL_PER_MEMBER_PER_DAY)])
	var horses_label := Label.new()
	horses_label.text = "Chevaux de bât"
	horses_label.modulate = Color(1, 1, 1, 0.6)
	_horses_row.add_child(horses_label)
	_horses_row.add_child(_horses)
	_list.add_child(_horses_row)
	for spin in [_members, _days, _horses]:
		spin.value_changed.connect(func(_v: float) -> void:
			_update_days_limit()
			_refresh_hint())
	var origin_row := HBoxContainer.new()
	var origin_label := Label.new()
	origin_label.text = "Départ"
	origin_label.modulate = Color(1, 1, 1, 0.6)
	origin_row.add_child(origin_label)
	_origin = OptionButton.new()
	_origin.focus_mode = Control.FOCUS_NONE
	_origin.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_origin.tooltip_text = "D'où partent les expéditions : le village, un avant-poste relié par une route, une voie ferrée ou un aérodrome, ou un port relié par l'eau (ou comme un avant-poste)."
	_origin.item_selected.connect(func(index: int) -> void:
		GameState.set_expedition_origin(index)
		_refresh_hint())
	origin_row.add_child(_origin)
	_list.add_child(origin_row)
	for sig: Signal in [EventBus.roads_changed, EventBus.rails_changed]:
		sig.connect(func(_cells: Array[Vector2i]) -> void: _refresh_origins())
	for sig: Signal in [EventBus.building_completed, EventBus.building_removed]:
		sig.connect(func(_b: Building) -> void: _refresh_origins())
	EventBus.tier_changed.connect(_refresh_origins)
	EventBus.game_started.connect(func(_s: int) -> void: _refresh_origins())
	_refresh_origins.call_deferred()
	_expedition_status = Label.new()
	_expedition_status.modulate = Color(1, 1, 1, 0.75)
	_expedition_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_expedition_status.custom_minimum_size = Vector2(220, 0)
	_list.add_child(_expedition_status)
	_refresh_expedition_status()


func _spin_box(lo: int, hi: int, value: int, tooltip: String) -> SpinBox:
	var spin := SpinBox.new()
	spin.min_value = lo
	spin.max_value = hi
	spin.value = value
	spin.tooltip_text = tooltip
	spin.focus_mode = Control.FOCUS_NONE
	spin.get_line_edit().focus_mode = Control.FOCUS_CLICK
	return spin


## Jours de vivres au plus : charge des explorateurs et des chevaux de bât.
func _update_days_limit() -> void:
	if GameState.exploration == null:
		return
	_days.max_value = maxf(1.0, floorf(GameState.max_expedition_days(int(_members.value), int(_horses.value))))


func _expedition_food() -> float:
	return _members.value * _days.value * Exploration.FOOD_PER_MEMBER_PER_DAY


func _on_expedition_target(cell: Vector2i) -> void:
	if GameState.launch_expedition(cell, int(_members.value), _days.value, int(_horses.value)):
		EventBus.tool_changed.emit(BuildTool.Mode.SELECT, null)


## État des expéditions en cours, sous les réglages.
## Liste des départs : le village, puis chaque avant-poste relié (moyen et
## position par rapport au village).
func _refresh_origins() -> void:
	if _origin == null or GameState.buildings == null:
		return
	_origin.clear()
	var home: Vector2i = GameState.display_cell(GameState.home)
	_origin.add_item("Village")
	for b in GameState.buildings.all():
		var link: String = GameState.outpost_link(b)
		if not link.is_empty():
			var d: Vector2i = b.anchor - home
			_origin.add_item("%s (%+d, %+d) par %s" % ["Port" if b.def.harbor else "Avant-poste", d.x, d.y, link])
	var index: int = GameState.expedition_origin if GameState.expedition_origin < _origin.item_count else 0
	_origin.select(index)
	_origin.disabled = _origin.item_count < 2


func _refresh_expedition_status() -> void:
	if _expedition_status == null or GameState.exploration == null:
		return
	var lines := PackedStringArray()
	for e in GameState.exploration.expeditions:
		var leg := "retour (%s)" % Exploration.REASON_TEXTS[e.reason] if e.returning else "aller"
		lines.append("En route : %d explorateur%s%s, %s · vivres %s · %d tuiles découvertes" % [
			e.members, "s" if e.members > 1 else "", " et %d cheva%s" % [e.horses, "ux" if e.horses > 1 else "l"] if e.horses > 0 else "",
			leg, Format.decimal(e.food), e.revealed])
	_expedition_status.text = "\n".join(lines)
	_expedition_status.visible = not lines.is_empty()


## Clic sur un bouton d'outil : l'active, ou revient à la sélection si le
## clic l'a relâché (re-clic).
func _add_header(text: String) -> void:
	var header := Label.new()
	header.text = text
	header.modulate = Color(1, 1, 1, 0.6)
	_list.add_child(header)


## Petit carré de la couleur d'une zone, pour son bouton.
static func _swatch(color: Color) -> Texture2D:
	var img := Image.create_empty(14, 14, false, Image.FORMAT_RGBA8)
	img.fill(color)
	return ImageTexture.create_from_image(img)


func _zone_tooltip(def: ZoneDef) -> String:
	return "\n".join(PackedStringArray([def.display_name, def.description, "",
		"Sur : " + def.describe_terrains(),
		"Travailleurs : %d par tuile" % def.workers_per_tile,
		"Produit : %s" % Stockpile.GOOD_NAMES[def.output].to_lower(),
		"Palier : %s" % CityTier.label(def.tier),
		"Glisser pour peindre un rectangle (les tuiles non valides sont ignorées)."]))


func _select_tool(button: Button, mode: BuildTool.Mode, def: Resource) -> void:
	if button.button_pressed:
		EventBus.tool_changed.emit(mode, def)
	else:
		EventBus.tool_changed.emit(BuildTool.Mode.SELECT, null)


func _tool_button(text: String) -> Button:
	var button := Button.new()
	button.text = text
	button.toggle_mode = true
	button.button_group = _group
	button.focus_mode = Control.FOCUS_NONE
	button.alignment = HORIZONTAL_ALIGNMENT_LEFT
	_list.add_child(button)
	return button


func _tooltip(def: BuildingDef) -> String:
	var lines := PackedStringArray([def.display_name, def.description, ""])
	lines.append("Taille : %d×%d" % [def.size.x, def.size.y])
	lines.append("Coût : %s" % def.describe_cost())
	if def.build_at_tier:
		lines.append("Se construit au niveau du palier atteint (coût des améliorations ajouté) :")
		var level := def.upgrade
		while level:
			lines.append("  %s : %s" % [CityTier.label(level.tier), level.display_name])
			level = level.upgrade
	if def.tier > 1:
		lines.append("Palier : %s" % CityTier.label(def.tier))
	if def.research:
		lines.append("Recherche : %s" % ResearchDb.get_def(def.research).display_name)
	lines.append("Chantier : %s" % Format.duration_hours(def.build_hours))
	var effects := def.describe_effects()
	if not effects.is_empty():
		lines.append("")
		lines.append_array(effects)
	var constraints := def.describe_constraints()
	if not constraints.is_empty():
		lines.append("")
		lines.append_array(constraints)
	return "\n".join(lines)


func _on_tool_changed(mode: int, def: Resource) -> void:
	_mode = mode as BuildTool.Mode
	_def = def as BuildingDef
	_zone_def = def as ZoneDef
	_placement = null
	_zone_plan = null
	# Reflète l'outil dans les boutons sans réémettre de signal.
	for d: BuildingDef in _build_buttons:
		for button: Button in _build_buttons[d]:
			button.set_pressed_no_signal(_mode == BuildTool.Mode.BUILD and d == def)
	for d: ZoneDef in _zone_buttons:
		_zone_buttons[d].set_pressed_no_signal(_mode == BuildTool.Mode.ZONE and d == def)
	_erase_zone_button.set_pressed_no_signal(_mode == BuildTool.Mode.ERASE_ZONE)
	_demolish_button.set_pressed_no_signal(_mode == BuildTool.Mode.DEMOLISH)
	_upgrade_button.set_pressed_no_signal(_mode == BuildTool.Mode.UPGRADE)
	_expedition_button.set_pressed_no_signal(_mode == BuildTool.Mode.EXPEDITION)
	_rail_button.set_pressed_no_signal(_mode == BuildTool.Mode.RAIL)
	_road_button.set_pressed_no_signal(_mode == BuildTool.Mode.ROAD)
	_line_button.set_pressed_no_signal(_mode == BuildTool.Mode.LINE)
	_canal_button.set_pressed_no_signal(_mode == BuildTool.Mode.CANAL)
	_track_plan = null
	_refresh_hint()


func _refresh_hint() -> void:
	var text := ""
	match _mode:
		BuildTool.Mode.BUILD:
			var level := GameState.build_level(_def)
			text = "[b]%s[/b] — %s · chantier %s" % [level.display_name, _def.describe_cost(GameState.build_costs(_def)),
				Format.duration_hours(level.build_hours)]
			if _placement == null:
				text += "\nPlacez le bâtiment sur la carte · Échap : annuler"
			elif _placement.is_valid():
				var extra := ""
				if not _placement.cleared.is_empty():
					extra = " (défrichement de %d tuile%s)" % [
						_placement.cleared.size(), "s" if _placement.cleared.size() > 1 else ""]
				text += "\n[color=%s]Clic : construire%s[/color] · Échap : annuler" % [OK_COLOR, extra]
			else:
				text += "\n[color=%s]%s[/color] · Échap : annuler" % [ERROR_COLOR, _placement.error]
		BuildTool.Mode.DEMOLISH:
			text = "[b]Démolition[/b] — cliquez sur un bâtiment · Échap : annuler"
			var b := GameState.view_buildings().building_at(_hovered) if _hovered.x >= 0 else null
			if b:
				text += "\n[color=%s]%s %s[/color]" % [
					ERROR_COLOR, "Annuler le chantier" if not b.is_complete() else "Démolir", b.def.display_name]
		BuildTool.Mode.ZONE, BuildTool.Mode.ERASE_ZONE:
			if _mode == BuildTool.Mode.ZONE:
				text = "[b]%s[/b] — glisser pour peindre un rectangle · Échap : annuler" % _zone_def.display_name
			else:
				text = "[b]Effacer les zones[/b] — glisser sur un rectangle · Échap : annuler"
			if _zone_plan:
				var n := _zone_plan.changed.size()
				var verb := "effacée" if _zone_def == null or _mode == BuildTool.Mode.ERASE_ZONE else "peinte"
				if n > 0:
					text += "\n[color=%s]%d tuile%s %s%s[/color]" % [OK_COLOR, n, "s" if n > 1 else "", verb, "s" if n > 1 else ""]
				if _zone_plan.refused > 0:
					text += "%s[color=%s]%d ignorée%s : %s[/color]" % ["  ·  " if n > 0 else "\n", ERROR_COLOR,
						_zone_plan.refused, "s" if _zone_plan.refused > 1 else "", _zone_plan.error]
		BuildTool.Mode.UPGRADE:
			text = "[b]Amélioration[/b] — cliquez sur un bâtiment · Échap : annuler"
			var b := GameState.view_buildings().building_at(_hovered) if _hovered.x >= 0 else null
			if b:
				var error := GameState.upgrade_error(b)
				if error.is_empty():
					var next := b.def.upgrade
					text += "\n[color=%s]%s → %s : %s · chantier %s[/color]%s" % [OK_COLOR, b.def.display_name, next.display_name,
						next.describe_cost(GameState.costs_of(next)), Format.duration_hours(next.build_hours),
						"  ·  " + ", ".join(next.describe_effects()) if not next.describe_effects().is_empty() else ""]
				else:
					text += "\n[color=%s]%s[/color]" % [ERROR_COLOR, error]
		BuildTool.Mode.EXPEDITION:
			text = _expedition_hint()
		BuildTool.Mode.RAIL, BuildTool.Mode.ROAD, BuildTool.Mode.LINE, BuildTool.Mode.CANAL:
			text = "[b]%s[/b] — glisser pour poser un tracé en L · Échap : annuler" % {
				BuildTool.Mode.RAIL: "Voie ferrée", BuildTool.Mode.ROAD: "Route",
				BuildTool.Mode.CANAL: "Canal d'irrigation"}.get(_mode, "Ligne électrique")
			if _track_plan:
				if _track_plan.is_valid():
					var n := _track_plan.new_cells.size()
					text += "\n[color=%s]%d tuile%s : %s%s[/color]" % [OK_COLOR, n, "s" if n > 1 else "",
						_cost_text(_track_plan.costs),
						" (défrichement de %d tuile%s)" % [_track_plan.cleared.size(), "s" if _track_plan.cleared.size() > 1 else ""]
							if not _track_plan.cleared.is_empty() else ""]
				else:
					text += "\n[color=%s]%s[/color]" % [ERROR_COLOR, _track_plan.error]
	_hint.text = text
	_hint_panel.visible = not text.is_empty()


static func _cost_text(values: PackedFloat32Array) -> String:
	var parts := PackedStringArray()
	for good in values.size():
		if values[good] > 0.0:
			parts.append("%d %s" % [roundi(values[good]), Stockpile.GOOD_NAMES[good].to_lower()])
	return ", ".join(parts)


func _expedition_hint() -> String:
	var members := int(_members.value)
	var text := "[b]Expédition[/b] — %d explorateur%s, %s jours de vivres (%s nourriture) · cliquez sur la destination · Échap : annuler" % [
		members, "s" if members > 1 else "", Format.decimal(_days.value), Format.decimal(_expedition_food())]
	var error := GameState.expedition_error(members, _days.value, int(_horses.value))
	if not error.is_empty():
		return text + "\n[color=%s]%s[/color]" % [ERROR_COLOR, error]
	if _hovered.x >= 0:
		var home := GameState.expedition_start()
		var transport := GameState.expedition_transport(members, _days.value, int(_horses.value))
		var path := GameState.exploration.plan_path(home, _hovered, transport)
		if path.size() < 2:
			return text + "\n[color=%s]Trajet impossible : de l'eau barre le chemin[/color]" % ERROR_COLOR
		var speed := GameState.exploration.speed_for(members, int(_horses.value))
		var trip := GameState.exploration.round_trip_days(home, _hovered, speed, transport)
		var fuel: float = GameState.expedition_fuel(transport, members, _days.value)
		var note := "aller-retour ≈ %s jours %s%s" % [Format.decimal(trip), Exploration.TRANSPORT_NAMES[transport],
			" (%s carburant)" % Format.decimal(fuel) if fuel > 0.0 else ""]
		if path[-1] != _hovered:
			note += " (arrêt devant l'eau)"
		var color := OK_COLOR if trip <= _days.value else ERROR_COLOR
		if trip > _days.value:
			note += " : demi-tour avant la cible, faute de vivres"
		text += "\n[color=%s]%s[/color]" % [color, note]
	return text


func _show_toast(message: String) -> void:
	_toast.text = message
	if _toast_tween:
		_toast_tween.kill()
	_toast.modulate.a = 1.0
	_toast_tween = create_tween()
	_toast_tween.tween_interval(TOAST_SECONDS)
	_toast_tween.tween_property(_toast, "modulate:a", 0.0, 0.5)
