"""PC reference for the Atlix app sanity check (runs in WSL ~/atlix-tflite).
  python pc_ref.py ref  SHIP_DIR EXPORT_DIR   -> fixtures/: sample photos + expected.json (PIL preprocessing + TFLite + location prior from the bin)
  python pc_ref.py dart SHIP_DIR EXPORT_DIR   -> runs the TFLite on the app's own preprocessed tensors (dart_tensors/*.f32) and compares top-1"""
import os, sys, json, shutil, struct, numpy as np
from PIL import Image, ImageOps
from ai_edge_litert.interpreter import Interpreter
mode, SHIP, EXP = sys.argv[1:4]
meta = json.load(open(os.path.join(EXP, 'atlix_classes.json'))); geo = json.load(open(os.path.join(EXP, 'atlix_geo_prior.json'))); gb = open(os.path.join(EXP, 'atlix_geo_prior.bin'), 'rb').read()
S = meta['input']['size']; mean = np.array(meta['input']['mean_rgb'], np.float32); std = np.array(meta['input']['std_rgb'], np.float32)
it = Interpreter(model_path=os.path.join(EXP, 'atlix_student_float16.tflite'), num_threads=4); it.allocate_tensors(); I = it.get_input_details()[0]; O = it.get_output_details()[0]
def infer(x): it.set_tensor(I['index'], x[None].astype(np.float32)); it.invoke(); return it.get_tensor(O['index'])[0].copy()
def prep(path):
    im = ImageOps.exif_transpose(Image.open(path)).convert('RGB'); w, h = im.size; s = min(w, h); l, t = (w - s) / 2, (h - s) / 2
    im = im.resize((S, S), Image.BICUBIC, box=(l, t, l + s, t + s)); a = (np.asarray(im, np.float32) / 255 - mean) / std; return a.transpose(2, 0, 1)
def logprior(c, lat, lng):
    g = geo['grid']; hc = geo['categories'][c]; n = hc['n_cells']; o = hc['byte_offset']; E = hc['n_entries']
    ptr = np.frombuffer(gb, '<u4', n + 1, o); cls = np.frombuffer(gb, '<u2', E, o + 4 * (n + 1)); cnt = np.frombuffer(gb, '<f2', E, o + 4 * (n + 1) + 2 * E).astype(np.float64)
    i = min(max(int(np.floor((lat + 90) / g['deg'])), 0), g['n_lat'] - 1); j = min(max(int(np.floor((lng + 180) / g['deg'])), 0), g['n_lon'] - 1); cell = i * g['n_lon'] + j
    a, b = ptr[cell], ptr[cell + 1]; Sx = np.zeros(hc['n_classes']); Sx[cls[a:b]] = cnt[a:b]; gp = np.array(hc['global_prior']); al = geo['combine']['alpha']
    return np.log((Sx + al * gp) / (Sx.sum() + al))
def rank(logits, c, lat, lng):
    m = meta['categories'][c]; s = logits[m['offset']:m['offset'] + m['length']].astype(np.float64); ls = s - s.max(); ls -= np.log(np.exp(ls).sum())
    sc = ls + geo['combine']['w'] * logprior(c, lat, lng); return s, int(ls.argmax()), int(sc.argmax()), [int(v) for v in np.argsort(-sc)[:5]]
name = lambda c, k: (meta['categories'][c]['classes'][k]['common'] or meta['categories'][c]['classes'][k]['sci']) + ' (' + meta['categories'][c]['classes'][k]['sci'] + ')'
smp = json.load(open(os.path.join(SHIP, 'samples.json')))['samples']; fx = os.path.join(SHIP, 'fixtures'); os.makedirs(fx, exist_ok=True)
w2l = lambda p: '/mnt/' + p[0].lower() + '/' + p[3:].replace('\\', '/')
if mode == 'ref':
    out = {'model': meta['model'], 'input_shape': [int(v) for v in I['shape']], 'combine': geo['combine'], 'samples': []}
    for s in smp:
        fn = f"{s['category']}_{s['photo_id']}.jpg"; shutil.copy(w2l(s['path']), os.path.join(fx, fn))
        x = prep(os.path.join(fx, fn)); lg = infer(x); sl, t_plain, t_prior, top5 = rank(lg, s['category'], s['lat'], s['lng'])
        out['samples'].append({'file': fn, 'category': s['category'], 'lat': s['lat'], 'lng': s['lng'], 'label_index': s['label_index'], 'label': name(s['category'], s['label_index']),
                               'pc_top1_plain': t_plain, 'pc_top1_prior': t_prior, 'pc_top5_prior': top5, 'pc_top1_plain_name': name(s['category'], t_plain), 'pc_top1_prior_name': name(s['category'], t_prior),
                               'pc_slice_logits': [round(float(v), 4) for v in sl], 'pc_tensor_channel_mean': [round(float(v), 5) for v in x.mean((1, 2))]})
        print(fn, s['category'], 'label', name(s['category'], s['label_index']), '| plain', name(s['category'], t_plain), '| prior', name(s['category'], t_prior))
    json.dump(out, open(os.path.join(fx, 'expected.json'), 'w'))
else:
    exp = json.load(open(os.path.join(fx, 'expected.json'))); agree_p = agree_q = 0; rows = []
    for e in exp['samples']:
        f = os.path.join(SHIP, 'dart_tensors', e['file'].replace('.jpg', '.f32')); x = np.fromfile(f, '<f4').reshape(3, S, S)
        xr = prep(os.path.join(fx, e['file'])); lg = infer(x); _, tp, tq, _ = rank(lg, e['category'], e['lat'], e['lng'])
        agree_p += tp == e['pc_top1_plain']; agree_q += tq == e['pc_top1_prior']
        rows.append(f"{e['file']}: app-tensor top1 plain {name(e['category'], tp)} {'==' if tp == e['pc_top1_plain'] else '!='} PC; with prior {name(e['category'], tq)} {'==' if tq == e['pc_top1_prior'] else '!='} PC; tensor mean|diff| {float(np.abs(x - xr).mean()):.4f} max {float(np.abs(x - xr).max()):.3f}")
    print('\n'.join(rows)); print(f'agreement plain {agree_p}/{len(rows)}, with prior {agree_q}/{len(rows)}')
