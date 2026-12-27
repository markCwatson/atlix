// Field Manual content. Grounded in US Army FM 21-76 / TC 3-21.76
// (Survival), NOLS Wilderness Medicine, Wilderness Medical Society
// hypothermia / heat guidelines, CDC/EPA backcountry water guidance and
// SAR (search and rescue) cold-weather and desert protocols.
import '../models/field_manual.dart';

typedef B = Bioregion;
typedef S = Season;
typedef C = FieldCategory;

const _cold = {B.borealAcadian, B.subarcticTundra, B.mountainAlpine};
const _forest = {
  B.borealAcadian,
  B.easternDeciduous,
  B.pnwRainforest,
  B.mountainAlpine,
};
const _doctrine = 'FM 21-76 / TC 3-21.76, NOLS, SAR protocols';
const _sanitation =
    'Leave No Trace Principle 3 (Dispose of Waste Properly); tongue-in-cheek field doctrine';

const List<FieldGuide> kFieldGuides = [
  // ───────────── 1. Priorities & First Aid ─────────────
  FieldGuide(
    id: 'stop_protocol',
    title: 'STOP Protocol & Rule of Threes',
    subtitle: 'What to do first when lost, hurt or stranded',
    category: C.priorities,
    priority: 5,
    steps: [
      'STOP: sit down, drink some water and breathe. Panic burns energy and causes bad decisions.',
      'THINK: how did you get here? Check your map, GPS and last known point. Do not wander.',
      'OBSERVE: weather, daylight left, terrain, your gear and your body (injuries, wet clothes).',
      'PLAN: set priorities with the Rule of Threes and stay put if anyone knows your route.',
      'Rule of Threes: ~3 minutes without air, ~3 hours without shelter in harsh weather, ~3 days without water, ~3 weeks without food.',
      'Usual order: first aid → shelter / warmth → signal → water → food. Climate changes the order (see notes).',
    ],
    regionNotes: {
      B.subarcticTundra:
          'Shelter and fire come before everything — exposure kills in hours at −30 °C.',
      B.borealAcadian:
          'Wet-cold is the killer: get dry and out of the wind first, even in summer rain.',
      B.aridDesert:
          'Shade and stopping sweat-loss come first. Rest in shade by day, move only at dawn/dusk.',
      B.pnwRainforest:
          'Constant rain: rig a tarp before you get soaked; fire is harder here.',
    },
    seasonNotes: {
      S.winter: 'Daylight is short — start shelter by mid-afternoon.',
      S.summer:
          'Heat and dehydration move up the list; ration sweat, not water.',
    },
    mistakes: [
      'Walking further to "find the trail" — most lost people get more lost. Stay put if someone has your plan.',
      'Spending energy on food before shelter and water.',
      'Not telling anyone your route and return time before leaving.',
    ],
    packItems: [
      'Map & compass',
      'Whistle',
      'Water',
      'Fire kit',
      'Emergency blanket',
      'Headlamp',
    ],
    source: _doctrine,
  ),
  FieldGuide(
    id: 'hypothermia_cold',
    title: 'Hypothermia & Cold Injury',
    subtitle: 'Recognize the "umbles", stop heat loss, rewarm safely',
    category: C.priorities,
    regions: {..._cold, B.pnwRainforest, B.plainsPrairie},
    seasons: {S.winter, S.fall, S.spring},
    priority: 5,
    steps: [
      'Recognize it: shivering, fumbles, mumbles, stumbles, grumbles. Stopped shivering + confusion = severe.',
      'Get out of wind and wet. Insulate from the ground FIRST (pad, boughs, pack) — the ground steals heat fastest — then replace wet clothes with dry ones and add a hat and gloves.',
      'Hypothermia wrap: sleeping bag inside a tarp or emergency blanket, sealed like a burrito.',
      'Give warm, sweet drinks and food ONLY if fully alert and able to swallow.',
      'Put warm (not hot) water bottles at armpits, chest and groin. Handle a severe patient gently and keep them horizontal.',
      'Frostbite: rewarm only if it will not refreeze. Never rub it; use body heat or warm (~38–40 °C) water.',
    ],
    regionNotes: {
      B.borealAcadian:
          'Most Nova Scotia / Maine cases happen at 0–10 °C in rain and wind. Wool or synthetics only.',
      B.subarcticTundra:
          'Dry, extreme cold: frostbite to exposed skin in minutes below −30 °C with wind. Cover the face.',
      B.mountainAlpine:
          'Summer storms above treeline can cause hypothermia in July. Descend out of wind.',
      B.pnwRainforest:
          'Constant drizzle soaks cotton and down; carry a synthetic layer and rain shell.',
    },
    seasonNotes: {
      S.winter:
          'Breathe through a scarf, keep extra dry socks and mitts inside your jacket.',
      S.spring:
          'Cold-water immersion is the big risk — ice-out lakes are 0–4 °C.',
      S.fall: 'Shoulder-season rain at 5 °C is the classic hypothermia day.',
    },
    mistakes: [
      'Wearing cotton ("cotton kills") — it loses all insulation when wet.',
      'Giving alcohol — it dilates vessels and speeds heat loss.',
      'Rubbing frostbite or rewarming it next to a fire, or thawing it when it might refreeze.',
      'Rough handling or walking a severely hypothermic person — it can trigger cardiac arrest.',
    ],
    naturalMaterials: ['Spruce/fir boughs for ground insulation'],
    packItems: [
      'Sleeping bag',
      'Foam pad',
      'Emergency blanket',
      'Dry layers',
      'Stove + mug',
      'Water bottles',
    ],
    source: 'Wilderness Medical Society hypothermia guidelines, NOLS',
  ),
  FieldGuide(
    id: 'heat_illness',
    title: 'Heat Exhaustion, Heatstroke & Dehydration',
    subtitle: 'Cool first, ask questions later',
    category: C.priorities,
    regions: {B.aridDesert, B.southeastCoastal, B.plainsPrairie},
    seasons: {S.summer, S.spring},
    priority: 5,
    steps: [
      'Heat exhaustion: heavy sweat, headache, nausea, weakness, still thinking clearly.',
      'Heatstroke: hot skin, confusion, odd behavior, collapse or seizure — a life-threatening emergency. Call for rescue.',
      'Move to shade immediately; stop all exertion.',
      'Cool aggressively: soak clothes and skin, fan hard; ice or cold packs to neck, armpits and groin. Cold-water immersion is best for heatstroke.',
      'If alert: sip water with electrolytes (salty snacks + water if no packets).',
      'Rest through the heat of the day; travel at dawn, dusk or night.',
    ],
    regionNotes: {
      B.aridDesert:
          'Plan 4–8 L of water per person per day in summer. Shade temp can be 15 °C cooler than ground.',
      B.southeastCoastal:
          'High humidity stops sweat from cooling you — watch for heat illness at 30 °C.',
      B.plainsPrairie:
          'Little natural shade; carry a tarp or umbrella and wide-brim hat.',
    },
    seasonNotes: {
      S.summer: 'Avoid travel 11 am–4 pm. Ration sweat, not water.',
      S.spring:
          'People are not heat-acclimatized yet — early heat waves catch hikers out.',
    },
    mistakes: [
      'Rationing water while it is in your bottle — drink it; it does more good in you.',
      'Drinking huge amounts of plain water with no salt (hyponatremia).',
      'Hiking at midday in the desert or taking off your shirt (more sun, more sweat loss).',
      'Waiting to cool a confused person — every minute of heatstroke matters.',
    ],
    packItems: [
      'Extra water',
      'Electrolytes',
      'Wide-brim hat',
      'Tarp for shade',
      'Bandana to soak',
    ],
    source: 'NOLS Wilderness Medicine, WMS heat illness guidelines',
  ),
  FieldGuide(
    id: 'backcountry_first_aid',
    title: 'Bleeding Control, Sprains & Splints',
    subtitle: 'Stop bleeding, stabilize, decide to walk or wait',
    category: C.priorities,
    priority: 5,
    steps: [
      'Scene safe? Then check airway, breathing, and look for major bleeding.',
      'Bleeding: firm, direct pressure with gauze or cloth for 10+ minutes without peeking.',
      'Pack deep wounds with gauze and press. For life-threatening limb bleeding, apply a tourniquet 5–8 cm above the wound and tighten until bleeding stops; note the time.',
      'Clean wounds with plenty of treated water; cover with a clean dressing.',
      'Sprain / suspected fracture: pad well, splint the joint above and below with a foam pad, sticks or trekking poles.',
      'Check fingers/toes for color, warmth and feeling after splinting. Elevate and rest.',
    ],
    regionNotes: {
      B.subarcticTundra:
          'Splinted limbs lose heat fast — wrap the whole limb and insulate from snow.',
      B.aridDesert:
          'Keep wounds covered from dust and sun; flush with plenty of water.',
    },
    seasonNotes: {
      S.winter:
          'Injured people get cold quickly — insulate them before you treat anything minor.',
    },
    mistakes: [
      'Lifting the dressing to check — it breaks clots. Add more on top.',
      'Splints too tight or without padding — check circulation after.',
      'Using a tourniquet for minor bleeding, or loosening one once applied.',
      'Splitting up without leaving the patient warm, sheltered and with a whistle.',
    ],
    naturalMaterials: [
      'Straight sticks for splints',
      'Moss or clothing for padding',
    ],
    packItems: [
      'Gauze',
      'Pressure bandage',
      'Tourniquet',
      'Tape',
      'SAM splint or foam pad',
      'Gloves',
    ],
    source: 'NOLS Wilderness Medicine, Stop the Bleed',
  ),

  // ───────────── 2. Shelter ─────────────
  FieldGuide(
    id: 'debris_hut',
    title: 'Insulated Debris Hut',
    subtitle: 'A one-person ground shelter from forest litter',
    category: C.shelter,
    regions: {
      B.borealAcadian,
      B.easternDeciduous,
      B.pnwRainforest,
      B.southeastCoastal,
    },
    seasons: {S.fall, S.spring, S.winter},
    priority: 4,
    steps: [
      'Pick a dry, slightly raised spot out of the wind, away from dead standing trees ("widowmakers").',
      'Prop a sturdy ridgepole (a bit longer than you are tall) on a stump or forked stick at hip height; the other end on the ground.',
      'Lie under it to check the fit — snug is warmer. Lean ribs closely along both sides.',
      'Pile dry leaves, needles and debris at least an arm\'s length (60–90 cm) thick over the ribs; add branches to hold it in wind.',
      'Stuff the inside with a thick bed of dry debris (it compresses — make it 30 cm+).',
      'Crawl in feet-first and plug the entrance with a debris pile or your pack.',
    ],
    regionNotes: {
      B.borealAcadian:
          'Use spruce/fir boughs as shingles over the debris to shed rain; birch and maple leaves insulate well.',
      B.easternDeciduous:
          'Oak and maple leaf litter is ideal and plentiful in fall.',
      B.pnwRainforest:
          'Debris is often wet — use a tarp layer or thick cedar boughs, and the driest litter under big trees.',
      B.southeastCoastal:
          'Check debris for snakes, fire ants and scorpions; pine straw works well.',
    },
    seasonNotes: {
      S.fall: 'Best season — abundant dry leaves.',
      S.winter:
          'Dig to the ground or build on a bough mat; add more thickness than you think.',
      S.spring: 'Leaf litter is damp; use the dry layer from under conifers.',
    },
    mistakes: [
      'Building it too big — your body has to heat every bit of air inside.',
      'Debris layer too thin — it must be thicker than your arm is long.',
      'No insulation underneath — the ground pulls heat faster than air.',
      'Building under dead branches or in a low spot where cold air and water pool.',
    ],
    naturalMaterials: [
      'Ridgepole',
      'Rib sticks',
      'Dry leaves / needles',
      'Conifer boughs',
    ],
    packItems: ['Tarp or poncho (optional rain layer)', 'Folding saw'],
    source: _doctrine,
  ),
  FieldGuide(
    id: 'lean_to_reflector',
    title: 'Lean-To with Heat Reflector',
    subtitle: 'Open shelter that bounces fire heat back at you',
    category: C.shelter,
    regions: {..._forest},
    seasons: {S.fall, S.winter, S.spring},
    priority: 3,
    steps: [
      'Face the open side across the wind (wind blowing along or behind the roof, not into it).',
      'Lash a crossbar between two trees at chest height.',
      'Lean poles from the crossbar to the ground at about 45°.',
      'Shingle with boughs or bark from the bottom up so rain runs off; add a tarp if you have one.',
      'Make a thick bough or debris bed inside.',
      'Build a long, low fire about 1 m in front, and a reflector wall of stacked green logs held by stakes on the far side to throw heat back in.',
    ],
    regionNotes: {
      B.borealAcadian: 'Balsam fir boughs make the best roof and bed.',
      B.mountainAlpine:
          'Watch for fire bans in dry forests; site below treeline away from avalanche runouts.',
      B.pnwRainforest:
          'Western red cedar bark sheets shed rain well; build the roof steeper.',
    },
    seasonNotes: {
      S.winter:
          'Needs a fire all night — gather 3× more wood than you think before dark.',
      S.fall: 'Good balance of warmth and dry materials.',
    },
    mistakes: [
      'Facing the opening into the wind — smoke and cold blow straight in.',
      'Fire too close to the roof or bedding.',
      'Not enough wood stockpiled before dark.',
    ],
    naturalMaterials: [
      'Crossbar & poles',
      'Boughs / bark',
      'Green logs for reflector',
      'Stakes',
    ],
    packItems: ['Cordage', 'Saw or axe', 'Tarp'],
    source: _doctrine,
  ),
  FieldGuide(
    id: 'tarp_ridgeline',
    title: 'Tarp Ridgeline Pitches',
    subtitle: 'A-frame, plow point and storm pitch',
    category: C.shelter,
    priority: 4,
    steps: [
      'Tie a ridgeline between two trees: bowline on one tree, trucker\'s hitch on the other to tension it.',
      'A-frame: drape the tarp over the line and stake both long edges low — good rain and wind protection.',
      'Plow point: stake one corner into the wind, raise the opposite corner on the line or a pole — fast and wind-shedding.',
      'Storm pitch: lower the ridgeline to knee height and stake edges tight to the ground in high wind.',
      'Use taut-line hitches on guylines so you can re-tension as the tarp stretches when wet.',
      'Add a drip line (a short cord on the ridgeline) so water does not run down into the shelter.',
    ],
    regionNotes: {
      B.pnwRainforest:
          'Pitch steep and low; the A-frame is the go-to in constant rain.',
      B.aridDesert:
          'Pitch high for airflow and shade; double-layer for cooler shade.',
      B.subarcticTundra: 'Few trees — use trekking poles and rocks as anchors.',
    },
    seasonNotes: {
      S.winter: 'Pitch steep so snow slides off; knock snow off at night.',
      S.summer: 'Leave the sides open for airflow; add bug netting.',
    },
    mistakes: [
      'Pitching in a low spot that floods in rain.',
      'A slack ridgeline — the tarp sags and pools water.',
      'Pitching under dead branches.',
    ],
    packItems: ['Tarp or poncho', '15 m cordage', 'Stakes', 'Ground sheet'],
    source: _doctrine,
  ),
  FieldGuide(
    id: 'snow_trench_quinzhee',
    title: 'Snow Trench & Quinzhee',
    subtitle: 'Snow is an insulator — use it',
    category: C.shelter,
    regions: {B.subarcticTundra, B.borealAcadian, B.mountainAlpine},
    seasons: {S.winter},
    priority: 4,
    steps: [
      'Snow trench (fast, any snow ≥ 60 cm): dig a body-length trench, roof it with skis/branches and a tarp, cover with snow, insulate the floor.',
      'Quinzhee: pile and mix snow into a 2 m dome (mixing helps it bond).',
      'Let it settle (sinter) at least 1.5–2 hours.',
      'Push 30 cm sticks into the dome all over as thickness guides.',
      'Dig a low entrance and hollow it out; stop at the stick ends. Smooth the ceiling so drips run down the walls.',
      'Build a raised sleeping bench above the entrance level so cold air sinks into the cold well. Poke a fist-sized vent hole in the roof and keep it clear; keep a shovel inside.',
    ],
    regionNotes: {
      B.subarcticTundra:
          'Dry, cold snow bonds poorly — mix it well and give extra settle time. Wind-packed tundra snow can be cut into blocks.',
      B.borealAcadian:
          'Maritime snow is wet and heavy — it bonds fast but drips; keep walls 30 cm+ and smooth.',
      B.mountainAlpine:
          'Never dig on or below avalanche slopes (30–45° slopes and their runouts).',
    },
    seasonNotes: {
      S.winter:
          'Inside stays near 0 °C even at −30 °C outside. Mark the shelter for rescuers.',
    },
    mistakes: [
      'No vent hole — CO2 builds up, especially with a candle or stove inside.',
      'Running a stove or fire in a sealed snow shelter (carbon monoxide).',
      'Thin walls or a flat ceiling that collapses or drips.',
      'Digging alone without a shovel inside, or sweating while digging — slow down to stay dry.',
    ],
    naturalMaterials: ['Snow', 'Sticks as depth guides', 'Boughs for floor'],
    packItems: ['Avalanche/snow shovel', 'Foam pad', 'Tarp'],
    source: 'FM 21-76 cold-weather shelters, SAR winter protocols',
  ),
  FieldGuide(
    id: 'desert_shade_trench',
    title: 'Desert Shade Trench & Wickiup',
    subtitle: 'Get out of the sun, never in a wash',
    category: C.shelter,
    regions: {B.aridDesert, B.plainsPrairie, B.southeastCoastal},
    seasons: {S.summer, S.spring},
    priority: 4,
    steps: [
      'Site on high, flat ground — NEVER in a dry wash or canyon bottom (flash floods from storms miles away).',
      'Dig a body-length trench 45–60 cm deep in the cooler morning or evening; pile sand along the sides.',
      'Stretch a tarp over the trench and weight it with sand and rocks.',
      'Add a second layer 30 cm above the first; the air gap can cut temperature by ~10–20 °C.',
      'Wickiup option: lean brush or poles in a cone around a bush or rock and cover with brush for shade.',
      'Rest in shade during the heat of the day.',
    ],
    regionNotes: {
      B.aridDesert:
          'Ground temps exceed 60 °C in summer — sit on a pack, not bare sand. Check for scorpions and snakes.',
      B.plainsPrairie:
          'Use creek-bank cutbanks for shade but stay above flood lines.',
    },
    seasonNotes: {
      S.summer: 'Do not dig at midday — sweat loss outweighs the benefit.',
      S.winter:
          'Desert nights drop below freezing — switch to insulation and fire.',
    },
    mistakes: [
      'Sheltering in a dry wash or slot canyon.',
      'Digging in the midday heat.',
      'Single-layer shade with no air gap.',
    ],
    naturalMaterials: ['Sand', 'Rocks', 'Brush / poles'],
    packItems: ['Tarp or emergency blanket (reflective side up)', 'Trowel'],
    source: 'FM 21-76 desert survival',
  ),

  // ───────────── 3. Fire ─────────────
  FieldGuide(
    id: 'natural_tinder_by_region',
    title: 'Natural Tinder & Kindling by Region',
    subtitle: 'What burns where you are',
    category: C.fire,
    priority: 4,
    steps: [
      'Gather before you light: tinder (fist-sized fluffy ball), kindling (match to pencil thick) and fuel (thumb to wrist thick).',
      'Collect three times more kindling than you think.',
      'Take dead wood that snaps cleanly — off standing trees, not the ground.',
      'Process tinder: shred bark, fluff fibers, scrape resin.',
      'Sort by size into piles on a dry surface before striking.',
      'Build the lay: tinder bundle in the center, a teepee of kindling around it with an opening to light through, fuel stacked close by.',
    ],
    regionNotes: {
      B.borealAcadian:
          'Birch bark (burns wet, peel only from dead or fallen trees), spruce resin, balsam fir blisters, old man\'s beard lichen.',
      B.subarcticTundra:
          'Dwarf birch and willow twigs, dried grass tussocks, spruce pitch in the taiga.',
      B.aridDesert:
          'Sagebrush and juniper bark shredded fine, dried yucca, dead creosote twigs.',
      B.pnwRainforest:
          'Western red cedar inner bark, Douglas-fir pitch, dead twigs under big conifers.',
      B.mountainAlpine:
          'Pine fatwood from resinous stumps, dry grasses, pine needles.',
      B.easternDeciduous:
          'Tulip poplar and cedar bark, dry grass, cattail fluff.',
      B.plainsPrairie:
          'Dry grass, cottonwood bark, cattail fluff, dried dung (historic "buffalo chips").',
      B.southeastCoastal:
          'Pine fatwood ("lighter pine"), Spanish moss (dry only), palm fibers.',
    },
    seasonNotes: {
      S.spring:
          'Wood is waterlogged — rely on resinous fatwood and birch bark.',
      S.fall: 'Best time to stash dry tinder in a bag.',
      S.winter:
          'Look for dead lower branches on conifers ("squaw wood") — dry under the canopy.',
    },
    mistakes: [
      'Picking up damp wood from the ground.',
      'Too little kindling — the fire dies at the hand-off.',
      'Peeling bark off living birch (it scars and kills the tree).',
    ],
    naturalMaterials: [
      'Birch bark',
      'Fatwood',
      'Cedar bark',
      'Cattail fluff',
      'Dead twigs',
    ],
    packItems: ['Bag for tinder', 'Knife'],
    source: _doctrine,
  ),
  FieldGuide(
    id: 'wet_wood_featherstick',
    title: 'Feathersticks & Wet-Wood Fires',
    subtitle: 'Split to the dry heart of the wood',
    category: C.fire,
    regions: {
      B.pnwRainforest,
      B.borealAcadian,
      B.easternDeciduous,
      B.southeastCoastal,
    },
    seasons: {S.spring, S.fall, S.winter},
    priority: 4,
    steps: [
      'Choose dead standing wood or branches; wet bark, dry heart.',
      'Baton (split) wrist-thick pieces with a knife and a club to expose the dry inner wood.',
      'Brace the stick on a log; push the blade AWAY from your body in long, thin strokes, leaving curls attached.',
      'Make 3–4 feathersticks plus finely split kindling.',
      'Build on a platform of dry sticks, not wet ground; light the curls and feed split kindling.',
      'Increase fuel slowly; dry the next pieces near the fire.',
    ],
    regionNotes: {
      B.pnwRainforest:
          'Western red cedar and Douglas-fir split clean and dry inside even after weeks of rain.',
      B.borealAcadian:
          'Spruce and fir split easily; standing dead spruce is the driest wood in a wet forest.',
    },
    seasonNotes: {
      S.winter: 'Wear gloves for batoning; keep your knife hand dry.',
      S.spring: 'Snowmelt soaks everything — heartwood is the only dry wood.',
    },
    mistakes: [
      'Carving toward your body or leg (see Knife & Axe Safety).',
      'Building on wet ground or snow without a platform.',
      'Smothering the flame with too much fuel too soon.',
    ],
    naturalMaterials: ['Standing dead wood', 'Baton log'],
    packItems: ['Fixed-blade knife', 'Folding saw', 'Fire starter'],
    source: _doctrine,
  ),
  FieldGuide(
    id: 'snow_platform_fire',
    title: 'Snow-Platform & Upside-Down Fire',
    subtitle: 'Keep a fire from sinking into deep snow',
    category: C.fire,
    regions: {B.subarcticTundra, B.borealAcadian, B.mountainAlpine},
    seasons: {S.winter},
    priority: 4,
    steps: [
      'Pick an open spot — NOT under snow-laden spruce boughs.',
      'Stamp the snow down firmly, or dig to the ground if the snow is shallow.',
      'Lay a raft of green, wrist-to-forearm-thick logs side by side.',
      'Upside-down lay: big logs on the bottom, then smaller layers crisscrossed, with tinder and kindling on top.',
      'Light the top; it burns down onto the platform and needs little tending.',
      'Add a second layer of green logs if the platform burns through.',
    ],
    regionNotes: {
      B.subarcticTundra:
          'Fuel is scarce on tundra — burn dwarf willow, birch and alder in sheltered gullies.',
      B.borealAcadian: 'Use green spruce or fir for the platform.',
      B.mountainAlpine: 'Above treeline you may have no fuel — carry a stove.',
    },
    seasonNotes: {
      S.winter:
          'Fire is life at −20 °C: prepare everything before taking off your mitts.',
    },
    mistakes: [
      'Building under snow-laden branches — heat drops the snow and smothers the fire.',
      'Building directly on deep snow without a platform.',
      'Taking off mitts too early — your fingers lose dexterity in minutes.',
    ],
    naturalMaterials: ['Green logs', 'Dry kindling', 'Birch bark'],
    packItems: ['Saw', 'Fire starter', 'Mitts'],
    source: 'FM 21-76 cold-weather fire craft',
  ),
  FieldGuide(
    id: 'dakota_fire_hole',
    title: 'Dakota Fire Hole',
    subtitle: 'Windproof, efficient, low-smoke fire',
    category: C.fire,
    regions: {B.plainsPrairie, B.aridDesert, B.mountainAlpine},
    seasons: {S.summer, S.fall, S.spring},
    priority: 3,
    steps: [
      'Dig a hole ~30 cm deep and ~30 cm across in firm soil.',
      'About 30 cm away on the UPWIND side, dig a smaller hole angled to meet the bottom of the first — the air tunnel.',
      'Check the tunnel is clear; air drafts in and up through the fire.',
      'Light a small fire at the bottom of the main hole.',
      'Set a pot across green sticks above. It burns hot and smokes little.',
      'When done, drown it, stir and refill both holes.',
    ],
    regionNotes: {
      B.plainsPrairie:
          'Ideal in constant prairie wind. Cut and save the sod plug to replace after.',
      B.aridDesert: 'Sandy soil collapses — line holes with rocks.',
    },
    seasonNotes: {
      S.summer: 'Check fire bans; prairie and desert grass fires spread fast.',
    },
    mistakes: [
      'Digging in rooty or peat soil — root fires can smolder underground and re-emerge.',
      'Tunnel on the downwind side (no draft).',
      'Leaving it without drowning and filling it.',
    ],
    naturalMaterials: ['Small dry fuel'],
    packItems: ['Trowel or shovel', 'Pot'],
    source: _doctrine,
  ),
  FieldGuide(
    id: 'ferro_rod_spark',
    title: 'Ferro Rod, Char Cloth & Friction Basics',
    subtitle: 'Reliable ignition when matches fail',
    category: C.fire,
    priority: 3,
    steps: [
      'Set a fluffy tinder bundle on a dry bark platform with kindling ready.',
      'Ferro rod: put the rod tip in the tinder, hold the striker still, and pull the ROD back hard — the tinder does not get scattered.',
      'Char cloth (100% cotton charred in a closed tin) catches a spark easily — put it in the tinder bundle.',
      'When it smokes, lift the bundle and blow gently and steadily until it flames.',
      'Feed pencil-thin twigs, then thicker kindling in a teepee.',
      'Friction (bow drill) is a skill to practice at home with dry cedar or basswood — not a plan A.',
    ],
    regionNotes: {
      B.pnwRainforest:
          'Carry a backup: a lighter AND ferro rod, plus fire starters (cotton balls with petroleum jelly).',
      B.aridDesert:
          'Low humidity helps; yucca and cottonwood work for friction fire.',
    },
    seasonNotes: {
      S.winter: 'Keep a lighter inside your jacket — butane fails in cold.',
    },
    mistakes: [
      'Relying on friction fire as your only method.',
      'Striking down onto the tinder and knocking it apart.',
      'Blowing too hard on a small ember.',
    ],
    naturalMaterials: ['Tinder bundle', 'Bark platform'],
    packItems: [
      'Ferro rod & striker',
      'Lighter',
      'Char cloth',
      'Waterproof matches',
      'Fire starters',
    ],
    source: _doctrine,
  ),

  // ───────────── 4. Water ─────────────
  FieldGuide(
    id: 'finding_water',
    title: 'Finding Water by Terrain',
    subtitle: 'Read the land: water flows downhill',
    category: C.water,
    priority: 4,
    steps: [
      'Look from high ground for green vegetation lines, valleys and drainages.',
      'Follow drainages downhill; water collects at the lowest points.',
      'Dry washes: dig at the outside of a bend, or below cliffs, where water last ran — wait for seepage.',
      'Watch for willows, cottonwoods, cattails, reeds and birds flying low at dawn/dusk.',
      'Collect morning dew by wiping grass with a cloth and wringing it out.',
      'Collect rain off a tarp. Always treat collected water (see Purifying Water).',
    ],
    regionNotes: {
      B.aridDesert:
          'Look for "tinajas" (rock basins) in shaded canyon pockets and seeps below cliffs. Cottonwoods mean water within a few meters.',
      B.borealAcadian:
          'Water is everywhere — the challenge is purifying it (beaver fever, giardia).',
      B.subarcticTundra:
          'Lakes and ponds are plentiful in summer; in winter melt snow or cut lake ice.',
      B.plainsPrairie:
          'Check for livestock contamination; prefer flowing creeks.',
    },
    seasonNotes: {
      S.summer:
          'Many streams dry up — check maps for perennial (solid blue) streams.',
      S.winter:
          'Open water under ice is dangerous to approach — chop at the edge of shallow ice.',
    },
    mistakes: [
      'Drinking untreated water because it "looks clean".',
      'Walking in the heat to find water — travel at dawn and dusk.',
      'Drinking urine, seawater or alcohol — all dehydrate you further.',
    ],
    naturalMaterials: ['Cloth for dew'],
    packItems: ['Collapsible bottles', 'Tarp', 'Trowel'],
    source: 'FM 21-76 water procurement',
  ),
  FieldGuide(
    id: 'purifying_water',
    title: 'Boiling, Filtering & Chemical Treatment',
    subtitle: 'Make any water safe to drink',
    category: C.water,
    priority: 5,
    steps: [
      'Collect from moving, clear water upstream of camps and animals.',
      'Pre-filter murky water through a bandana or coffee filter, or let it settle and pour off the top.',
      'Boil: bring to a rolling boil for 1 minute (3 minutes above 2,000 m / 6,500 ft). Kills all pathogens.',
      'Filter: a 0.1–0.2 micron filter removes bacteria and protozoa (not viruses).',
      'Chemical: chlorine dioxide tablets/drops — follow label times (usually 30 min; 4 h for Cryptosporidium). Iodine does not kill Crypto.',
      'Keep treated and untreated containers separate; don\'t let raw water touch bottle threads.',
    ],
    regionNotes: {
      B.borealAcadian:
          'Giardia ("beaver fever") is common in beaver ponds — always treat.',
      B.plainsPrairie:
          'Agricultural runoff (chemicals) is not removed by boiling — carry water or use an activated-carbon filter.',
      B.aridDesert: 'Silty water clogs filters — settle and pre-filter first.',
    },
    seasonNotes: {
      S.winter:
          'Filters crack if they freeze — sleep with your filter in your bag.',
      S.spring: 'Spring runoff is muddy — pre-filter heavily.',
    },
    mistakes: [
      'Letting a filter freeze, then trusting it.',
      'Skipping contact time for tablets in cold water (it needs longer).',
      'Contaminating clean bottles with dirty hands or raw water.',
    ],
    packItems: [
      'Squeeze filter',
      'Chlorine dioxide tablets',
      'Pot',
      'Stove',
      'Bandana',
    ],
    source: 'CDC backcountry water treatment, EPA, NOLS',
  ),
  FieldGuide(
    id: 'melting_snow_ice',
    title: 'Melting Snow & Ice Safely',
    subtitle: 'Water without freezing your core',
    category: C.water,
    regions: {B.subarcticTundra, B.borealAcadian, B.mountainAlpine},
    seasons: {S.winter},
    priority: 4,
    steps: [
      "Don't eat snow or ice directly — it chills your core and costs energy. Melt it first.",
      'Start with a little liquid water in the pot ("prime" it) so the pot doesn\'t scorch.',
      'Add clean snow a little at a time, stirring.',
      'Ice gives far more water per fuel than snow — use dense, bluish ice.',
      'Treat melted water if it may be contaminated (bring to a boil).',
      'Store water in insulated bottles UPSIDE-DOWN so the lid doesn\'t freeze shut; keep one in your sleeping bag at night.',
    ],
    regionNotes: {
      B.subarcticTundra:
          'Old sea ice loses salt and turns bluish — new grey sea ice is salty. On land, lake ice is best.',
      B.mountainAlpine:
          'Snow takes ~10× its volume to make water — budget stove fuel.',
    },
    seasonNotes: {
      S.winter:
          'Dehydration is common in cold — you breathe out a lot of water.',
    },
    mistakes: [
      'Eating raw snow — it drops your core temperature and costs heat.',
      'Melting snow in a dry pot — scorches and wastes fuel.',
      'Collecting yellow, pink ("watermelon") or roadside snow.',
    ],
    naturalMaterials: ['Clean snow', 'Blue lake ice'],
    packItems: ['Stove & fuel', 'Pot', 'Insulated bottle'],
    source: 'FM 21-76 cold-weather water',
  ),
  FieldGuide(
    id: 'solar_still_transpiration',
    title: 'Transpiration Bag & Solar Still',
    subtitle: 'Supplemental water only — be realistic',
    category: C.water,
    regions: {B.aridDesert, B.plainsPrairie, B.southeastCoastal},
    seasons: {S.summer, S.spring, S.fall},
    priority: 2,
    steps: [
      'Transpiration bag: tie a clear plastic bag over a leafy, NON-toxic green branch in full sun; weight a low corner.',
      'Collect after several hours; expect a cup or so per day per bag.',
      'Solar still: dig a pit ~1 m wide, ~60 cm deep; put a cup in the center.',
      'Add green vegetation around the cup; cover with clear plastic sealed with soil.',
      'Put a small stone in the center so the sheet forms a cone over the cup.',
      'Yields are small (often < 0.5 L/day) and digging costs sweat — only use when resting anyway.',
    ],
    regionNotes: {
      B.aridDesert:
          'Mesquite and other broad-leaf shrubs give the most; avoid oleander and other toxic plants.',
    },
    seasonNotes: {S.summer: 'Dig only in early morning or evening.'},
    mistakes: [
      'Counting on a solar still as your main water supply.',
      'Using toxic plants (oleander, poison oak) in the bag.',
      'Digging stills in the heat of the day.',
    ],
    naturalMaterials: ['Green leafy branches'],
    packItems: ['Clear plastic bags', 'Clear plastic sheet', 'Drinking tube'],
    source: 'FM 21-76 water procurement',
  ),

  // ───────────── 5. Knots & Campcraft ─────────────
  FieldGuide(
    id: 'bowline_clove_hitch',
    title: 'Bowline & Clove Hitch',
    subtitle: 'A fixed loop and a quick pole hitch',
    category: C.knots,
    priority: 3,
    steps: [
      'Bowline: make a small overhand loop in the standing part ("the rabbit hole").',
      'Pass the working end UP through the loop ("rabbit comes out of the hole").',
      'Take it around BEHIND the standing part ("around the tree").',
      'Bring it back DOWN through the small loop ("back down the hole") and pull tight.',
      'Clove hitch: wrap the rope around the pole, cross over itself, wrap again and tuck the end under the second wrap.',
      'Back up a clove hitch with a half hitch if it will be loaded on and off.',
    ],
    seasonNotes: {
      S.winter:
          'Practice with gloves on — you won\'t take them off in the cold.',
    },
    mistakes: [
      'Tying the bowline loop the wrong way so it collapses when loaded.',
      'Using a clove hitch alone on a moving load — it can roll off.',
      'Not leaving a tail of at least 10× the rope diameter.',
    ],
    packItems: ['Paracord / accessory cord'],
    source: _doctrine,
  ),
  FieldGuide(
    id: 'tautline_truckers_hitch',
    title: 'Taut-Line & Trucker\'s Hitch',
    subtitle: 'Adjustable tension for tarps and ridgelines',
    category: C.knots,
    priority: 3,
    steps: [
      'Taut-line: pass the guyline around the stake; wrap the working end twice around the standing part, inside the loop.',
      'Wrap once more outside the first two wraps and pull snug. Slide the knot to tighten or loosen.',
      'Trucker\'s hitch: tie a loop (slipped overhand or alpine butterfly) in the line.',
      'Pass the end around the tree and back through the loop — a 2:1 pulley.',
      'Pull the end back toward the tree to tension the line — the loop gives you a 2:1 purchase.',
      'Pinch it at the loop to hold tension, then lock it off with two half hitches around the line (slip the last one for easy release).',
    ],
    regionNotes: {
      B.pnwRainforest: 'Re-tension at night — nylon stretches when wet.',
    },
    seasonNotes: {S.winter: 'Use slipped hitches so you can untie with mitts.'},
    mistakes: [
      'Over-tightening ridgelines between small or dead trees.',
      'Using knots you can\'t untie with cold hands.',
    ],
    packItems: ['Cordage', 'Stakes'],
    source: _doctrine,
  ),
  FieldGuide(
    id: 'bear_hang_pct',
    title: 'PCT Bear Hang & Food Storage',
    subtitle: 'Keep food (and bears) safe',
    category: C.knots,
    regions: {
      B.borealAcadian,
      B.mountainAlpine,
      B.pnwRainforest,
      B.subarcticTundra,
      B.easternDeciduous,
    },
    seasons: {S.spring, S.summer, S.fall},
    priority: 3,
    steps: [
      'Cook and store food at least 60 m (200 ft) downwind of your tent (bear triangle: tent, kitchen, food).',
      'Find a live branch ~5 m up that can take the weight; throw a rock bag over it ~2 m out from the trunk.',
      'Clip the food bag to the rope with a carabiner and haul it up to the branch.',
      'Reach as high as you can and clip a small stick into the rope with a clove hitch.',
      'Let go: the bag drops until the stick jams at the carabiner — bag ends up 4 m+ high and 2 m+ from the trunk.',
      'Put ALL scented items in: food, garbage, toothpaste, sunscreen.',
    ],
    regionNotes: {
      B.subarcticTundra:
          'No trees — use a bear-resistant canister (often required in AK parks).',
      B.mountainAlpine:
          'Grizzly country: canisters or bear lockers are required in many parks.',
      B.pnwRainforest: 'Many parks (e.g. Olympic) require canisters.',
    },
    seasonNotes: {
      S.spring: 'Hungry bears just out of dens.',
      S.fall: 'Bears are fattening up (hyperphagia) and bold.',
    },
    mistakes: [
      'Food in the tent — never, not even a granola bar.',
      'Hanging too low or too close to the trunk.',
      'Forgetting scented items like toothpaste and lip balm.',
    ],
    naturalMaterials: ['Stick for the toggle', 'Rock for throw bag'],
    packItems: ['15 m cord', 'Food bag', 'Carabiner', 'Bear canister'],
    source: 'Pacific Crest Trail Association, NOLS, park regulations',
  ),
  FieldGuide(
    id: 'knife_axe_safety',
    title: 'Knife & Axe Safety',
    subtitle: 'Blood triangle, chest-lever, kneeling chop',
    category: C.knots,
    priority: 3,
    steps: [
      'Blood triangle: the zone between your knees and groin holds major arteries — never cut in it. Cut outside your knee.',
      'Cut away from your body, with nobody within arm\'s length plus the tool\'s length (the "blood circle").',
      'Chest-lever grip: blade edge out, both hands at your chest, pull your shoulders apart for power and control.',
      'Axe: kneel on one knee and chop on a block, so a glancing blow goes into the ground not your leg.',
      'Use a saw instead of an axe whenever you can — far fewer injuries.',
      'Sheath tools when not in use; never leave them in the ground or a log.',
    ],
    seasonNotes: {
      S.winter: 'Axes glance off frozen wood — chop carefully and wear boots.',
    },
    mistakes: [
      'Cutting toward your thigh or hand.',
      'Swinging an axe when tired, or chopping with your legs in the follow-through path.',
      'Batoning with a folding knife.',
    ],
    packItems: ['Fixed-blade knife', 'Folding saw', 'Hatchet with sheath'],
    source: 'Scouts Canada / BSA knife and axe safety, NOLS',
  ),

  // ───────────── 6. Navigation & Signaling ─────────────
  FieldGuide(
    id: 'emergency_signaling',
    title: 'Ground-to-Air Signals & SAR',
    subtitle: 'Make yourself easy to find',
    category: C.navigation,
    priority: 5,
    steps: [
      'Press SOS on a satellite messenger / PLB first if you have one. Try 911 (texts can get out when calls fail).',
      'Signals in threes = distress: 3 whistle blasts, 3 fires in a triangle, 3 flashes.',
      'Ground symbols (at least 3 m long, high contrast): X = need medical help, V = need assistance, F = need food & water, arrow = going this way, Y = yes, N = no.',
      'Signal mirror: hold it at your eye, aim through a V of fingers at the aircraft and tilt to sweep the flash across it.',
      'Signal fire: in an open clearing, keep a fire ready; add green boughs for white smoke (day) and keep it bright at night.',
      'Stay in the open, wear bright colors, and stay put once rescuers are searching.',
    ],
    regionNotes: {
      B.subarcticTundra:
          'Stamp symbols into snow and line them with spruce boughs for contrast.',
      B.aridDesert:
          'Mirrors can be seen 15+ km in desert sun; use dark rocks on pale sand.',
      B.borealAcadian:
          'Dense forest hides you — move to a lake shore, bog or clearing.',
    },
    seasonNotes: {
      S.winter: 'Dark boughs on snow show best.',
      S.summer: 'Green boughs make white smoke; check fire danger.',
    },
    mistakes: [
      'Moving after search has started — searchers check your last known point.',
      'Signal symbols too small to see from the air.',
      'Starting a signal fire under trees where smoke can\'t be seen and fire can spread.',
    ],
    naturalMaterials: [
      'Logs / rocks / boughs for symbols',
      'Green boughs for smoke',
    ],
    packItems: [
      'Whistle',
      'Signal mirror',
      'PLB or satellite messenger',
      'Bright bandana',
    ],
    source: 'SAR / ICAO ground-to-air code, FM 21-76',
  ),
  FieldGuide(
    id: 'terrain_association',
    title: 'Map, Compass & Terrain Association',
    subtitle: 'Handrails, catching features and backstops',
    category: C.navigation,
    priority: 3,
    steps: [
      'Orient the map: turn it until north on the map points to north on your compass (adjust for declination).',
      'Match what you see to the map: ridges, valleys, streams, lakes.',
      'Handrail: follow a linear feature (stream, ridge, trail) that runs your way.',
      'Catching feature: pick something you will hit that tells you you\'ve arrived or gone too far.',
      'Backstop: a large feature beyond your destination (lake, road) that stops you if you overshoot.',
      'Aim off: aim deliberately to one side of a target on a line feature so you know which way to turn.',
    ],
    regionNotes: {
      B.borealAcadian:
          'Flat, dense forest has few landmarks — use bearings and pace counting between lakes.',
      B.subarcticTundra:
          'Declination is large (15–20°+) — always correct for it. Whiteouts erase features.',
      B.mountainAlpine:
          'Contour lines are your best friend; plan descents to avoid cliffs.',
    },
    seasonNotes: {
      S.winter: 'Snow hides trails; use ridges and streams as handrails.',
    },
    mistakes: [
      'Ignoring declination.',
      'Holding the compass near metal or a phone.',
      'Trusting a phone only — carry a paper map and compass as backup (Atlix offline maps help).',
    ],
    packItems: ['Topographic map', 'Baseplate compass', 'Atlix offline map'],
    source: _doctrine,
  ),
  FieldGuide(
    id: 'sun_stars_navigation',
    title: 'Shadow-Stick, Watch & Polaris',
    subtitle: 'Direction without a compass',
    category: C.navigation,
    priority: 2,
    steps: [
      'Shadow-stick: push a stick upright; mark the shadow tip with a stone.',
      'Wait 15+ minutes; mark the new tip. The line from first to second mark runs west → east.',
      'Stand with the first mark on your left and second on your right: you face north.',
      'Watch method (N. hemisphere): point the hour hand at the sun; south is halfway between it and 12 (1 o\'clock during daylight saving time).',
      'Polaris: find the Big Dipper; follow the two "pointer" stars at the end of its bowl about 5× their gap to Polaris (true north).',
      'Cassiopeia (a W — an M when it is high) sits on the opposite side of Polaris; when the Dipper is low, Cassiopeia is high.',
    ],
    regionNotes: {
      B.subarcticTundra:
          'Polaris is high overhead — less useful far north. Midnight sun in summer.',
      B.southeastCoastal:
          'Polaris is low near the horizon in Florida and Hawaii.',
    },
    seasonNotes: {
      S.winter:
          'Winter sun is low and shadows are long — the method still works.',
    },
    mistakes: [
      'Using the watch method near midday when it is least accurate.',
      'Confusing Polaris with brighter stars — it is not the brightest star.',
    ],
    naturalMaterials: ['Straight stick', 'Stones'],
    source: _doctrine,
  ),

  // ───────────── 7. Regional Hazards & Foraging ─────────────
  FieldGuide(
    id: 'wildlife_hazards',
    title: 'Bear, Moose, Cougar & Snake Safety',
    subtitle: 'What to do, animal by animal',
    category: C.hazards,
    seasons: {S.spring, S.summer, S.fall},
    priority: 4,
    steps: [
      'Make noise in thick cover; carry bear spray on your hip, not in your pack.',
      'Bear at a distance: stay calm, talk, back away slowly. Never run. Spray at 6–9 m if it charges.',
      'Grizzly attack (defensive): play dead face-down, hands behind neck. Black bear attack or a bear that stalks you: FIGHT BACK.',
      'Moose: ears back / hackles up = back off. If it charges, RUN and get behind a tree; they usually stop.',
      'Cougar: never run. Make yourself big, keep eye contact, back away; fight back if attacked.',
      'Snakes: watch where you put hands and feet; step around wide. If bitten: stay calm, remove rings, keep limb still at heart level, get to a hospital. No cutting, sucking or tourniquets.',
    ],
    regionNotes: {
      B.subarcticTundra:
          'Grizzlies and polar bears (coast) — polar bears are predatory; fight back.',
      B.borealAcadian:
          'Black bears and moose; moose are the most dangerous animal in many boreal areas. Ticks (Lyme) are widespread in NS.',
      B.aridDesert:
          'Rattlesnakes, scorpions, Gila monsters. Shake out boots in the morning.',
      B.mountainAlpine:
          'Grizzlies in MT, WY, ID, AB — bear spray and canisters.',
      B.southeastCoastal:
          'Cottonmouths, copperheads, coral snakes, alligators near water.',
      B.pnwRainforest:
          'Black bears, cougars on Vancouver Island and the Olympics.',
    },
    seasonNotes: {
      S.spring: 'Bears with cubs; moose cows with calves are very defensive.',
      S.fall:
          'Moose rut (Sept–Oct) — bulls are aggressive. Bears are hyperphagic.',
      S.summer: 'Snakes most active morning and evening in heat.',
    },
    mistakes: [
      'Running from a bear or cougar — triggers a chase.',
      'Getting between a mother and young.',
      'Cutting and sucking a snakebite or applying a tourniquet.',
    ],
    packItems: ['Bear spray', 'Whistle', 'Headlamp'],
    source:
        'Parks Canada, NPS, Wilderness Medical Society envenomation guidelines',
  ),
  FieldGuide(
    id: 'thin_ice_cold_water',
    title: 'Thin Ice & Cold-Water Self-Rescue',
    subtitle: 'The 1-10-1 rule',
    category: C.hazards,
    regions: {
      B.borealAcadian,
      B.subarcticTundra,
      B.mountainAlpine,
      B.plainsPrairie,
      B.easternDeciduous,
    },
    seasons: {S.winter, S.spring, S.fall},
    priority: 4,
    steps: [
      '1 minute: control your breathing — cold shock passes. Keep your head out of the water.',
      '10 minutes of useful movement: turn toward where you came from (that ice held you).',
      'Put your arms on the ice; use ice picks; kick your legs horizontally like swimming and slide onto the ice.',
      'Do NOT stand up. Roll away from the hole and crawl to shore along your old tracks.',
      '1 hour before hypothermia makes you unconscious — get to shelter, strip wet clothes, rewarm (see Hypothermia).',
      'Ice thickness guide (Canadian Red Cross): 15 cm (6 in) clear blue ice to walk alone, 20 cm (8 in) for a group or skating, 25 cm (10 in) for a snowmobile. White or grey ice is about half as strong — double it.',
    ],
    regionNotes: {
      B.borealAcadian:
          'Maritime freeze-thaw makes ice unreliable — check thickness every few meters with an auger or spud bar.',
      B.subarcticTundra:
          'Rivers have thin ice over currents, springs and inlets even in deep cold.',
    },
    seasonNotes: {
      S.spring: 'Candled, rotting ice can look thick but has no strength.',
      S.fall:
          'First ice is clear and strong but often thin near shores and outlets.',
      S.winter:
          'Snow cover insulates ice and slows thickening — watch near pressure ridges.',
    },
    mistakes: [
      'Trying to climb straight out vertically.',
      'Standing up once on the ice.',
      'Going on ice alone, without picks or without telling anyone.',
    ],
    packItems: [
      'Ice picks (worn on chest)',
      'Spud bar / auger',
      'Throw rope',
      'Dry clothes in a dry bag',
    ],
    source: 'Lifesaving Society 1-10-1, Gordon Giesbrecht cold-water research',
  ),
  FieldGuide(
    id: 'foraging_edible_plants',
    title: 'Safe Foraging & Deadly Look-Alikes',
    subtitle: 'High-confidence edibles by region and season',
    category: C.hazards,
    priority: 3,
    steps: [
      'Food is a low survival priority — you can go weeks without it. Never risk a poisoning for calories.',
      'Only eat plants you can identify with 100% certainty. When in doubt, leave it out.',
      'Check every key feature (leaves, stem, flower, root, smell) against a trusted guide — then confirm with Atlix Plant ID.',
      'Learn the deadly look-alikes in your region FIRST (water hemlock, poison hemlock, death camas, baneberry).',
      'Avoid all white umbrella-flowered plants (carrot family) and all wild mushrooms unless you are an expert.',
      'Forage away from roads and sprayed fields; eat a small amount first and wait several hours.',
    ],
    regionNotes: {
      B.borealAcadian:
          'Spruce tips, blueberries, rose hips, cattail, dandelion. Beware water hemlock in wet ground.',
      B.subarcticTundra:
          'Cloudberry, crowberry, lingonberry, fireweed shoots. Beware baneberry and water hemlock.',
      B.aridDesert:
          'Prickly pear pads and fruit, mesquite pods. Beware datura (jimsonweed) and oleander.',
      B.pnwRainforest:
          'Salmonberry, huckleberry, thimbleberry, salal berries. Beware water hemlock.',
      B.mountainAlpine:
          'Huckleberries, wild strawberries, pine nuts. Beware death camas in meadows.',
      B.easternDeciduous:
          'Blackberries, dandelion, wild garlic (ramps — smell it). Beware poison hemlock.',
      B.plainsPrairie:
          'Chokecherry fruit (pit removed), wild plum, cattail. Beware death camas.',
      B.southeastCoastal:
          'Muscadine grapes, saw palmetto berries, cattail. Beware castor bean.',
    },
    seasonNotes: {
      S.spring:
          'Shoots and greens (dandelion, cattail shoots, spruce tips) — the season with the most look-alikes.',
      S.summer: 'Berries ripen. Avoid white and red berries you don\'t know.',
      S.fall: 'Rose hips, nuts, late berries.',
      S.winter:
          'Pine/spruce needle tea (vitamin C), inner bark, cattail roots. Avoid yew (red berries, flat needles) — deadly.',
    },
    mistakes: [
      'Eating any plant in the carrot family — water hemlock is the most toxic plant in North America.',
      'Relying on the "universal edibility test" in a real emergency.',
      'Eating wild mushrooms without expert identification.',
      'Confusing yew with spruce or fir.',
    ],
    packItems: ['Regional plant guide', 'Atlix Plant ID'],
    source: 'FM 21-76 edible plants, regional extension service guides',
  ),

  // ───────────── 8. Sanitation Protocols (tongue-in-cheek) ─────────────
  // Joke chapter: deadpan tone, but the Leave No Trace facts are real
  // (cathole 15–20 cm deep, 60 m / 200 ft from water, trails and camps,
  // pack out toilet paper).
  FieldGuide(
    id: 'sanitation_classic_squat',
    title: 'The Classic Squat',
    subtitle:
        'Foundational pooping technique; the standard all others are judged against',
    category: C.sanitation,
    priority: 1,
    steps: [
      'Survey the site. Select ground at least 60 m (200 ft) from water, trails and camp. Pace it out; 59 m is a disciplinary matter.',
      'Excavate a cathole 15–20 cm (6–8 in) deep with a trowel. Retain the removed soil in a neat spoil pile for later reinstatement.',
      'Inspect the excavation. Confirm depth, stability of the rim and absence of roots, rocks and unimpressed wildlife.',
      'Assume the regulation squat: feet flat, heels down, knees out, back straight. Hover directly over the cathole. Dignity is mandatory.',
      'Verify stability. A thumbs-up is optional but strongly encouraged by the manual.',
      'Backfill with the reserved soil, disguise with leaves and natural debris, and pack out all toilet paper in a sealed bag. Leave no trace of the operation.',
    ],
    regionNotes: {
      B.aridDesert:
          'Desert soils are thin and hard; a sturdy trowel is issued equipment, not a suggestion.',
      B.subarcticTundra:
          'Above the treeline, soils are shallow. Dig where soil exists, and never in snowmelt draining to water.',
    },
    seasonNotes: {
      S.winter:
          'Frozen ground: carry a trowel with authority. If digging is impossible, pack it out in a wag bag where required.',
    },
    mistakes: [
      'Squatting on tiptoe. Heel contact with the ground is a stability requirement.',
      'Digging within 60 m of water, a trail or camp.',
      'Burying toilet paper. It does not decompose on your schedule; pack it out.',
    ],
    naturalMaterials: ['Loose soil', 'Leaf litter for disguise'],
    packItems: [
      'Trowel',
      'Toilet paper',
      'Sealable waste bag',
      'Hand sanitizer',
    ],
    source: _sanitation,
  ),
  FieldGuide(
    id: 'sanitation_pole_dancer',
    title: 'The Pole-Dancer',
    subtitle:
        'Assisted pooping technique using a live sapling as a balance aid',
    category: C.sanitation,
    priority: 1,
    steps: [
      'Dig a cathole 15–20 cm deep at least 60 m (200 ft) from water, trails and camp, immediately beside a suitable sapling.',
      'Select a live sapling approximately wrist-thick. It must be rooted, vertical and free of thorns, ants and prior claimants.',
      'Inspect the sapling. Grasp and apply gentle lateral pressure to confirm it is firmly rooted. A sapling that moves is not a sapling; it is a liability.',
      'Grip the sapling with both hands at chest height and descend in a controlled manner into the squat position.',
      'Hold firm throughout the procedure. The sapling is a balance aid, not a swing, and spinning is prohibited.',
      'Release the sapling, backfill the cathole, disguise the site and pack out all toilet paper. Leave the sapling exactly as issued.',
    ],
    seasonNotes: {
      S.winter:
          'Saplings may be brittle in deep cold. Test gently; a snapped sapling is an incident report.',
      S.spring:
          'New growth is flexible but tender. Do not strip leaves for camouflage.',
    },
    mistakes: [
      'Uprooting or breaking the sapling. Live vegetation is not consumable equipment.',
      'Selecting a dead sapling, which will fail at the worst possible moment.',
      'Choosing a sapling within 60 m of a trail, where your technique will be reviewed by the public.',
    ],
    naturalMaterials: ['Live wrist-thick sapling', 'Loose soil'],
    packItems: [
      'Trowel',
      'Toilet paper',
      'Sealable waste bag',
      'Hand sanitizer',
    ],
    source: _sanitation,
  ),
  FieldGuide(
    id: 'sanitation_break_dancer',
    title: 'The Break-Dancer',
    subtitle:
        'Advanced counterbalanced pooping technique for operators lacking natural support',
    category: C.sanitation,
    priority: 1,
    steps: [
      'Dig a cathole 15–20 cm deep at least 60 m (200 ft) from water, trails and camp, on level ground with room to extend a limb.',
      'Squat beside the cathole and assess your balance. Note any tendency to tip rearward; this is the condition the technique corrects.',
      'Lean back slightly and plant one hand on the ground behind you. This is the signature break-dance posture.',
      'Keep that hand grounded for stability throughout. The free arm may be extended forward as a counterbalance.',
      'Rise, backfill the cathole with the reserved soil, disguise it, and pack out all toilet paper in a sealed bag.',
      'Depart with composure. Do not discuss the manoeuvre.',
    ],
    regionNotes: {
      B.southeastCoastal:
          'Inspect the ground behind you for fire ants, snakes and other parties before planting a hand.',
      B.aridDesert:
          'Desert ground may be hot or home to scorpions. Inspect before placing a hand.',
    },
    mistakes: [
      'Attempting the technique on a slope, where the counterbalance becomes a descent.',
      'Placing the supporting hand in mud, cactus or an existing cathole.',
      'Performing spins. This is sanitation, not a competition.',
    ],
    naturalMaterials: ['Level ground', 'Loose soil'],
    packItems: [
      'Trowel',
      'Toilet paper',
      'Sealable waste bag',
      'Hand sanitizer',
    ],
    source: _sanitation,
  ),
  FieldGuide(
    id: 'sanitation_tree_lean',
    title: 'The Tree Lean',
    subtitle: 'Supported pooping technique using a mature tree as a backrest',
    category: C.sanitation,
    priority: 1,
    steps: [
      'Select a sturdy, living tree. Look up first and reject any tree with dead limbs overhead ("widowmakers").',
      'Dig a cathole 15–20 cm deep at the base of the tree, on the side you intend to occupy, at least 60 m (200 ft) from water, trails and camp.',
      'Stand with your back flat against the trunk, feet positioned slightly forward of the cathole.',
      'Slide down the trunk in a controlled manner into a supported squat. The tree bears the load; you retain command.',
      'Stand tall and survey your work. Confirm the site is secure and no equipment has been left behind.',
      'Backfill the cathole, disguise it, pack out all toilet paper, and depart, leaving the site as found.',
    ],
    regionNotes: {
      B.pnwRainforest:
          'Mossy trunks are slick when wet. Test your footing before committing to the descent.',
      B.borealAcadian:
          'Spruce trunks are sticky with resin. Inspect your shirt before returning to camp.',
    },
    seasonNotes: {
      S.fall:
          'Check the base of the tree for fallen nuts and, in some regions, for hunters who had the same idea.',
    },
    mistakes: [
      'Leaning on a dead or leaning tree, which may join you on the ground.',
      'Damaging bark with a trowel or boots. The tree is a partner, not a target.',
      'Skipping the overhead check for widowmakers.',
    ],
    naturalMaterials: ['Sturdy living tree', 'Loose soil'],
    packItems: [
      'Trowel',
      'Toilet paper',
      'Sealable waste bag',
      'Hand sanitizer',
    ],
    source: _sanitation,
  ),
  FieldGuide(
    id: 'sanitation_log_hanger',
    title: 'The Log Hanger',
    subtitle: 'Seated pooping technique conducted at the edge of a fallen log',
    category: C.sanitation,
    priority: 1,
    steps: [
      'Survey the site. Select ground at least 60 m (200 ft) from water, trails and camp, and locate a fallen log.',
      'Find a solid fallen log and dig a cathole 15–20 cm deep in the ground directly beside it.',
      'Test the log. Press down firmly and confirm it will not roll, shift or crumble. A log that rolls is a hazard, not furniture.',
      'Sit at the edge of the log, not on top of it, leaning back against its side with the cathole directly below. Sitting on top is a different and inferior technique.',
      'Stand, backfill the cathole, disguise it with natural debris and pack out all toilet paper.',
      'Depart, leaving the site as found. The log is to be left in place for the next operator.',
    ],
    regionNotes: {
      B.pnwRainforest:
          'Rotten nurse logs look solid and are not. Test thoroughly.',
      B.southeastCoastal:
          'Check logs for snakes, spiders and fire ants before sitting.',
    },
    mistakes: [
      'Sitting on top of the log. This is not the Log Hanger; it is a picnic.',
      'Using a rotten or unstable log.',
      'Moving or cutting the log. Leave it for wildlife and future operators.',
    ],
    naturalMaterials: ['Solid fallen log', 'Loose soil'],
    packItems: [
      'Trowel',
      'Toilet paper',
      'Sealable waste bag',
      'Hand sanitizer',
    ],
    source: _sanitation,
  ),
  FieldGuide(
    id: 'sanitation_windbreaker',
    title: 'The Windbreaker',
    subtitle: 'Wind-aware pooping technique; orientation is everything',
    category: C.sanitation,
    priority: 1,
    steps: [
      'Survey the site. Select ground at least 60 m (200 ft) from water, trails and camp, preferably not upwind of camp.',
      'Raise a wetted finger and read the wind. Record the direction mentally; there will be no second briefing.',
      'Toss a pinch of dry grass or dust and confirm the wind direction. If the two readings disagree, trust the grass.',
      'Dig a cathole 15–20 cm deep and take position so the wind is at your back.',
      'Assume the regulation squat, facing downwind. Maintain this orientation regardless of comfort or pride.',
      'Backfill the cathole, disguise it and pack out all toilet paper, which the wind will otherwise attempt to redistribute.',
    ],
    regionNotes: {
      B.plainsPrairie:
          'Prairie winds are strong and constant. Secure toilet paper before it begins its journey.',
      B.mountainAlpine:
          'Ridge winds shift quickly. Re-check direction immediately before proceeding.',
    },
    seasonNotes: {
      S.winter:
          'Cold winds make this technique feel longer than it is. Be efficient.',
    },
    mistakes: [
      'Facing into the wind. The consequences are self-explanatory.',
      'Siting upwind of camp, the kitchen or your hiking partners.',
      'Letting the wind carry off toilet paper. Pack it out.',
    ],
    naturalMaterials: ['Dry grass or dust', 'Loose soil'],
    packItems: [
      'Trowel',
      'Toilet paper',
      'Sealable waste bag',
      'Hand sanitizer',
    ],
    source: _sanitation,
  ),
  FieldGuide(
    id: 'sanitation_ninja',
    title: 'The Ninja',
    subtitle:
        'Low-visibility pooping technique for use near trailheads and other people',
    category: C.sanitation,
    priority: 1,
    steps: [
      'Leave the trailhead unseen. Move quietly and deliberately, at least 60 m (200 ft) from the trail, water and camp.',
      'Use tree cover. Pause behind a trunk and scan for approaching hikers before proceeding.',
      'Conceal yourself behind a bush and confirm the area is clear. Patience is a tactical asset.',
      'Dig a cathole 15–20 cm deep, silently. Loud digging compromises the operation.',
      'Assume the low-profile squat, keeping your silhouette below the surrounding vegetation.',
      'Erase all trace: backfill, disguise and pack out all toilet paper. Depart as though you were never there.',
    ],
    seasonNotes: {
      S.fall: 'Dry leaves are loud underfoot. Move slowly.',
      S.winter: 'Snow records footprints. Choose your exit route with care.',
    },
    mistakes: [
      'Stopping too close to the trailhead because it was convenient.',
      'Wearing bright colours. Stealth begins with wardrobe.',
      'Leaving toilet paper behind, which identifies the operative.',
    ],
    naturalMaterials: ['Tree cover', 'Bushes', 'Loose soil'],
    packItems: [
      'Trowel',
      'Toilet paper',
      'Sealable waste bag',
      'Hand sanitizer',
    ],
    source: _sanitation,
  ),
  FieldGuide(
    id: 'sanitation_panic_sprint',
    title: 'The Panic Sprint',
    subtitle: 'Emergency pooping protocol for sudden and urgent situations',
    category: C.sanitation,
    priority: 1,
    steps: [
      'Recognize Code Brown. Remain calm. Panic is permitted only in the legs.',
      'Sprint at least 60 m (200 ft) from the trail, water and camp, carrying trowel and toilet paper.',
      'Dig fast, but dig properly: the cathole must still be 15–20 cm deep. Emergencies do not waive the standard.',
      'Assume the emergency squat. Execute the procedure.',
      'Backfill the cathole, disguise it and pack out all toilet paper, even under time pressure.',
      'Resume the hike and report nothing. The incident is closed.',
    ],
    regionNotes: {
      B.aridDesert:
          'Open desert offers little cover. Distance is your concealment; keep running.',
    },
    seasonNotes: {
      S.winter:
          'Bulky winter layers slow the response. Practise the drill in advance.',
    },
    mistakes: [
      'Stopping short of 60 m because the situation felt urgent.',
      'Digging a shallow cathole in haste.',
      'Abandoning toilet paper at the scene.',
    ],
    naturalMaterials: ['Loose soil'],
    packItems: [
      'Trowel (keep it handy)',
      'Toilet paper',
      'Sealable waste bag',
      'Hand sanitizer',
    ],
    source: _sanitation,
  ),
];

const _all = {...B.values};
const _warm = {S.spring, S.summer, S.fall};

const List<EdiblePlant> kEdiblePlants = [
  EdiblePlant(
    name: 'Spruce / pine / fir needles',
    parts: 'Fresh needles; spring tips',
    prep:
        'Steep chopped needles in hot (not boiling) water for tea — vitamin C.',
    lookAlike:
        'YEW (flat needles, red berries) is deadly. Avoid ponderosa pine if pregnant.',
    regions: {
      B.borealAcadian,
      B.subarcticTundra,
      B.pnwRainforest,
      B.mountainAlpine,
      B.easternDeciduous,
    },
    seasons: {...S.values},
  ),
  EdiblePlant(
    name: 'Dandelion',
    parts: 'Leaves, flowers, roots',
    prep: 'Young leaves raw or boiled; roots roasted.',
    lookAlike:
        'Few dangerous look-alikes; cat\'s ear and chicory are also edible.',
    regions: _all,
    seasons: _warm,
  ),
  EdiblePlant(
    name: 'Cattail',
    parts: 'Shoots, roots (rhizomes), green flower heads, pollen',
    prep: 'Peel shoots raw or cooked; roots boiled or roasted for starch.',
    lookAlike:
        'Young shoots resemble toxic irises — confirm last year\'s brown cattail heads nearby.',
    regions: {
      B.borealAcadian,
      B.easternDeciduous,
      B.plainsPrairie,
      B.southeastCoastal,
      B.pnwRainforest,
      B.mountainAlpine,
      B.aridDesert,
    },
    seasons: {...S.values},
  ),
  EdiblePlant(
    name: 'Wild blueberry / huckleberry',
    parts: 'Berries',
    prep: 'Raw.',
    lookAlike:
        'Check for a 5-pointed "crown" on the berry end; avoid unknown blue/black berries in clusters.',
    regions: {
      B.borealAcadian,
      B.subarcticTundra,
      B.pnwRainforest,
      B.mountainAlpine,
      B.easternDeciduous,
    },
    seasons: {S.summer, S.fall},
  ),
  EdiblePlant(
    name: 'Rose hips',
    parts: 'Fruit (hips)',
    prep: 'Eat the flesh, scrape out the hairy seeds; or steep as tea.',
    lookAlike: 'Distinctive; the seed hairs irritate the gut.',
    regions: _all,
    seasons: {S.fall, S.winter},
  ),
  EdiblePlant(
    name: 'Cloudberry / lingonberry / crowberry',
    parts: 'Berries',
    prep: 'Raw.',
    lookAlike:
        'Baneberry (white or red berries, toxic) grows in the same forests.',
    regions: {B.subarcticTundra, B.borealAcadian},
    seasons: {S.summer, S.fall},
  ),
  EdiblePlant(
    name: 'Fireweed',
    parts: 'Young shoots, leaves',
    prep: 'Peel and eat shoots raw or steamed.',
    lookAlike:
        'Young shoots can resemble dogbane — fireweed has leaf veins that loop at the edge.',
    regions: {
      B.subarcticTundra,
      B.borealAcadian,
      B.mountainAlpine,
      B.pnwRainforest,
    },
    seasons: {S.spring, S.summer},
  ),
  EdiblePlant(
    name: 'Prickly pear',
    parts: 'Pads (nopales), fruit (tunas)',
    prep:
        'Burn or scrape off spines and tiny glochids; peel; eat raw or roasted.',
    lookAlike: 'Distinctive; glochids are the real hazard.',
    regions: {B.aridDesert, B.plainsPrairie, B.southeastCoastal},
    seasons: {S.spring, S.summer, S.fall},
  ),
  EdiblePlant(
    name: 'Mesquite pods',
    parts: 'Dry pods',
    prep: 'Chew pods or grind to flour; spit out hard seeds.',
    lookAlike: 'Avoid moldy pods.',
    regions: {B.aridDesert, B.plainsPrairie},
    seasons: {S.summer, S.fall},
  ),
  EdiblePlant(
    name: 'Wild blackberry / raspberry / salmonberry',
    parts: 'Berries, young peeled shoots',
    prep: 'Raw.',
    lookAlike:
        'Aggregate berries in this family are safe; still confirm thorny canes.',
    regions: {
      B.easternDeciduous,
      B.pnwRainforest,
      B.borealAcadian,
      B.southeastCoastal,
      B.plainsPrairie,
    },
    seasons: {S.summer},
  ),
  EdiblePlant(
    name: 'Chokecherry / wild plum',
    parts: 'Ripe fruit',
    prep: 'Eat flesh only — spit out pits (cyanide compounds).',
    lookAlike: 'Never eat leaves, pits or wilted foliage.',
    regions: {B.plainsPrairie, B.mountainAlpine, B.borealAcadian},
    seasons: {S.summer, S.fall},
  ),
  EdiblePlant(
    name: 'Muscadine grape',
    parts: 'Fruit',
    prep: 'Raw.',
    lookAlike:
        'Canada moonseed (toxic) has a single crescent seed and smooth leaf edges.',
    regions: {B.southeastCoastal, B.easternDeciduous},
    seasons: {S.fall},
  ),
];

/// Deadly plants every forager must recognise.
const List<String> kDeadlyLookAlikes = [
  'Water hemlock — white umbrella flowers, purple-streaked hollow stems, wet ground. Most toxic plant in North America.',
  'Poison hemlock — white umbrella flowers, purple-blotched smooth stem, musty smell.',
  'Death camas — grass-like leaves and onion-like bulb with NO onion smell; creamy flowers.',
  'Baneberry — white or red berries on thick red stalks; very toxic.',
  'Yew — flat needles, red cup-shaped berries; seeds and needles are deadly.',
  'Datura (jimsonweed) — trumpet flowers, spiny seed pods; desert and disturbed ground.',
];
