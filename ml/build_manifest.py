"""Build the Atlix training manifest from the iNaturalist API (v1 species_counts + v2 observations).

Categories:
  animal: research-grade, North America (place 97394), Mammalia (40151) + Aves (3), excluding observations
          annotated Evidence of Presence = Feather 23 / Scat 25 / Track 26 / Bone 27 / Molt 28 / Egg 30 / Hair 31.
          Species with >= MIN_ANIMAL_OBS such observations (game species forced in). <= 100 photos/species,
          1 photo per observation, distinct observers first.
  track:  verifiable (research + needs ID), NA, Evidence of Presence (term 22) = Track (26), not also Organism (24).
  scat:   same with Scat (25).
          Kept: species-level obs of the 45 key species + the shipped app class lists (taxa_footprint/feces.json).
          <= 3 photos per observation, no per-species cap (Phase 1 of datasets.md).
Split: by observer. crc32(user_id) % 10 == 0 -> test, == 1 -> val, else train. The 416 track / 269 scat audit
observations are left out entirely; rows by their observers are flagged audit_observer=1 (not forced to test: a
few prolific trackers would have put ~28% of track photos in test).
Resumable: raw API pages are cached under WORK; rerun to continue. Rate limit: <= 1 request/second.
Usage: python build_manifest.py WORK_DIR OUT_DIR [phases: track scat animal]"""
import json, os, sys, time, zlib, gzip, csv
import requests

WORK, OUT = sys.argv[1], sys.argv[2]
PHASES = sys.argv[3:] or ['track', 'scat', 'animal']
HERE = os.path.dirname(os.path.abspath(__file__))
API1, API2 = 'https://api.inaturalist.org/v1', 'https://api.inaturalist.org/v2'
PLACE_NA = 97394
EVIDENCE_NOT_ORGANISM = '23,25,26,27,28,30,31'
MIN_ANIMAL_OBS, ANIMAL_CAP, TS_PHOTOS_PER_OBS = 30, 100, 3
os.makedirs(WORK, exist_ok=True); os.makedirs(OUT, exist_ok=True)
S = requests.Session(); S.headers['User-Agent'] = 'atlix-ml-dataset/1.0 (personal research; markcwatson.dev)'
_last = [0.0]
MIN_INTERVAL = float(os.environ.get("INAT_MIN_INTERVAL", "1.05"))  # seconds between requests per process

def get(url, params):
    for attempt in range(8):
        wait = MIN_INTERVAL - (time.time() - _last[0])
        if wait > 0: time.sleep(wait)
        _last[0] = time.time()
        try:
            r = S.get(url, params=params, timeout=60)
            if r.status_code == 200: return r.json()
            print('HTTP', r.status_code, url, flush=True)
            time.sleep(min(300, 5 * 2 ** attempt) if r.status_code in (429, 500, 502, 503, 504) else 5)
        except Exception as e:
            print('ERR', e, flush=True); time.sleep(5 * 2 ** attempt)
    raise RuntimeError('giving up on ' + url)

def load(name, default=None):
    p = os.path.join(WORK, name)
    return json.load(open(p)) if os.path.exists(p) else default

def save(name, obj):
    p = os.path.join(WORK, name); json.dump(obj, open(p + '.tmp', 'w')); os.replace(p + '.tmp', p)

# held-out audit observations (earlier zero-shot test sets)
audit = {}
for k in ['footprint', 'feces']:
    p = os.path.join(HERE, 'heldout', f'manifest_{k}.json')
    if os.path.exists(p):
        for m in json.load(open(p)): audit[int(m['obs_id'])] = int(m['user_id'])
AUDIT_USERS = set(audit.values())
print('held-out audit obs:', len(audit), 'observers:', len(AUDIT_USERS), flush=True)

def split_of(uid):
    h = zlib.crc32(str(uid).encode()) % 10
    return 'test' if h == 0 else 'val' if h == 1 else 'train'

def medium(url):
    for s in ('square', 'small', 'thumb', 'original', 'large'):
        url = url.replace(f'/{s}.', '/medium.')
    return url

OBS_FIELDS = ('(id:!t,quality_grade:!t,observed_on:!t,location:!t,user:(id:!t),'
              'taxon:(id:!t,name:!t,rank:!t,ancestor_ids:!t,preferred_common_name:!t,iconic_taxon_name:!t),'
              'photos:(id:!t,url:!t,license_code:!t))')
FIELDS = ['category', 'taxon_id', 'sci', 'common', 'class', 'obs_id', 'user_id', 'photo_id', 'photo_pos',
          'url', 'license', 'observed_on', 'lat', 'lng', 'quality', 'split', 'audit_observer', 'file']

def write_manifest(cat, rows):
    p = os.path.join(OUT, f'manifest_{cat}.csv.gz')
    with gzip.open(p + '.tmp', 'wt', newline='', encoding='utf-8') as f:
        w = csv.DictWriter(f, FIELDS); w.writeheader(); w.writerows(rows)
    os.replace(p + '.tmp', p); print('wrote', p, len(rows), flush=True)

def species_of(t):
    """species-level taxon id for an obs taxon (species or below), else None"""
    if t.get('rank') == 'species': return t['id']
    if t.get('rank') in ('subspecies', 'variety', 'form') and t.get('ancestor_ids') and len(t['ancestor_ids']) >= 2:
        return t['ancestor_ids'][-2]
    return None

def row(cat, sp, o, ph, pos):
    loc = (o.get('location') or ',').split(',')
    ext = ph['url'].rsplit('.', 1)[-1].split('?')[0].lower() or 'jpg'
    return dict(category=cat, taxon_id=sp['id'], sci=sp['name'], common=sp.get('common') or '', **{'class': sp.get('iconic') or ''},
                obs_id=o['id'], user_id=o['user']['id'], photo_id=ph['id'], photo_pos=pos, url=medium(ph['url']),
                license=ph.get('license_code') or 'arr', observed_on=o.get('observed_on') or '', lat=loc[0], lng=loc[1] if len(loc) > 1 else '',
                quality=o.get('quality_grade') or '', split=split_of(o['user']['id']), audit_observer=int(o['user']['id'] in AUDIT_USERS),
                file=f"images/{cat}/{sp['id']}/{ph['id']}.{ext}")

def track_scat(cat, value_id, app_list):
    raw = os.path.join(WORK, f'raw_{cat}.jsonl'); state = load(f'state_{cat}.json', {'id_above': 0, 'done': False, 'n': 0})
    while not state['done']:
        d = get(API2 + '/observations', dict(place_id=PLACE_NA, term_id=22, term_value_id=value_id, verifiable='true',
                without_term_value_id=24, order_by='id', order='asc', id_above=state['id_above'], per_page=200, fields=OBS_FIELDS))
        res = d['results']
        with open(raw, 'a') as f:
            for o in res: f.write(json.dumps(o) + '\n')
        state['n'] += len(res); state['total'] = d['total_results']
        if res: state['id_above'] = res[-1]['id']
        if len(res) < 200: state['done'] = True
        save(f'state_{cat}.json', state)
        if state['n'] % 10000 < 200: print(cat, state['n'], '/', d['total_results'], flush=True)
    key = {r[1] for r in json.load(open(os.path.join(HERE, 'key_species.json')))['rows']}
    app = {v['taxon_id'] for v in json.load(open(os.path.join(HERE, app_list))).values()}
    obs, info = [], {}
    for line in open(raw):
        o = json.loads(line); t = o.get('taxon') or {}
        if t.get('rank') == 'species':
            info.setdefault(t['id'], dict(id=t['id'], name=t['name'], common=t.get('preferred_common_name'), iconic=t.get('iconic_taxon_name')))
        obs.append(o)
    target = app | {i for i, e in info.items() if e['name'] in key}
    rows, seen = [], set()
    for o in obs:
        t = o.get('taxon') or {}
        if o['id'] in seen or o['id'] in audit or not o.get('photos'): continue
        seen.add(o['id']); sid = species_of(t)
        if sid is None or not (sid in target or set(t.get('ancestor_ids') or []) & app): continue
        sp = info.get(sid) or dict(id=sid, name=t['name'].rsplit(' ', 1)[0], common='', iconic=t.get('iconic_taxon_name'))
        for pos, ph in enumerate(o['photos'][:TS_PHOTOS_PER_OBS]): rows.append(row(cat, sp, o, ph, pos))
    write_manifest(cat, rows)

GAME = ['Odocoileus virginianus', 'Odocoileus hemionus', 'Cervus canadensis', 'Alces alces', 'Rangifer tarandus',
        'Antilocapra americana', 'Ovis canadensis', 'Ovis dalli', 'Oreamnos americanus', 'Bos bison', 'Ovibos moschatus',
        'Sus scrofa', 'Pecari tajacu', 'Ursus americanus', 'Ursus arctos', 'Canis latrans', 'Canis lupus', 'Vulpes vulpes',
        'Urocyon cinereoargenteus', 'Lynx rufus', 'Lynx canadensis', 'Puma concolor', 'Procyon lotor', 'Castor canadensis',
        'Ondatra zibethicus', 'Lontra canadensis', 'Neogale vison', 'Pekania pennanti', 'Martes americana', 'Lepus americanus',
        'Lepus californicus', 'Sylvilagus floridanus', 'Sciurus carolinensis', 'Sciurus niger', 'Marmota monax',
        'Meleagris gallopavo', 'Bonasa umbellus', 'Canachites canadensis', 'Tympanuchus phasianellus', 'Tympanuchus cupido',
        'Centrocercus urophasianus', 'Dendragapus obscurus', 'Dendragapus fuliginosus', 'Lagopus lagopus', 'Lagopus muta',
        'Lagopus leucura', 'Phasianus colchicus', 'Colinus virginianus', 'Callipepla californica', 'Callipepla gambelii',
        'Callipepla squamata', 'Oreortyx pictus', 'Alectoris chukar', 'Perdix perdix', 'Scolopax minor', 'Gallinago delicata',
        'Zenaida macroura', 'Anas platyrhynchos', 'Anas rubripes', 'Anas acuta', 'Anas crecca', 'Spatula discors',
        'Spatula clypeata', 'Mareca strepera', 'Mareca americana', 'Aix sponsa', 'Aythya valisineria', 'Aythya americana',
        'Aythya collaris', 'Aythya marila', 'Aythya affinis', 'Bucephala clangula', 'Bucephala albeola', 'Somateria mollissima',
        'Clangula hyemalis', 'Lophodytes cucullatus', 'Mergus merganser', 'Oxyura jamaicensis', 'Branta canadensis',
        'Branta bernicla', 'Anser caerulescens', 'Anser rossii', 'Anser albifrons', 'Cygnus columbianus', 'Fulica americana',
        'Antigone canadensis']

def animals():
    sp = load('animal_species.json')
    if sp is None:
        counts = {}
        for cls in (40151, 3):
            page = 1
            while True:
                d = get(API1 + '/observations/species_counts', dict(place_id=PLACE_NA, taxon_id=cls, quality_grade='research',
                        without_term_value_id=EVIDENCE_NOT_ORGANISM, per_page=500, page=page))
                for r in d['results']:
                    t = r['taxon']; sid = species_of(t)
                    if sid is None: continue
                    e = counts.setdefault(sid, dict(id=sid, name=None, common=None, iconic=t.get('iconic_taxon_name'), count=0))
                    e['count'] += r['count']
                    if t['rank'] == 'species': e.update(name=t['name'], common=t.get('preferred_common_name'))
                    elif e['name'] is None: e['name'] = t['name'].rsplit(' ', 1)[0]
                print('species_counts', cls, page, len(d['results']), flush=True)
                if page * 500 >= d['total_results']: break
                page += 1
        names = {e['name']: e for e in counts.values()}
        missing = [g for g in GAME if g not in names]
        keep = [e for e in counts.values() if e['count'] >= MIN_ANIMAL_OBS or e['name'] in GAME]
        sp = dict(species=sorted(keep, key=lambda e: -e['count']), game_missing=missing, n_all=len(counts))
        save('animal_species.json', sp)
    print('animal species kept', len(sp['species']), 'game missing', sp['game_missing'], flush=True)
    done = load('animal_obs.json', {})
    for i, e in enumerate(sp['species']):
        if str(e['id']) in done: continue
        d = get(API2 + '/observations', dict(place_id=PLACE_NA, taxon_id=e['id'], quality_grade='research',
                without_term_value_id=EVIDENCE_NOT_ORGANISM, per_page=200, fields=OBS_FIELDS))
        done[str(e['id'])] = d['results']
        if i % 25 == 0: save('animal_obs.json', done); print('animal species', i, '/', len(sp['species']), flush=True)
    save('animal_obs.json', done)
    rows = []
    for e in sp['species']:
        obs = [o for o in done[str(e['id'])] if o.get('photos') and o['id'] not in audit]
        users, first, rest = set(), [], []
        for o in obs:
            (rest if o['user']['id'] in users else first).append(o); users.add(o['user']['id'])
        for o in (first + rest)[:ANIMAL_CAP]: rows.append(row('animal', e, o, o['photos'][0], 0))
    write_manifest('animal', rows)

if 'track' in PHASES: track_scat('track', 26, 'taxa_footprint.json')
if 'scat' in PHASES: track_scat('scat', 25, 'taxa_feces.json')
if 'animal' in PHASES: animals()
print('ALL DONE', flush=True)
