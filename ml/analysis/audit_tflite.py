"""Per-photo audit-set predictions of the shipped TFLite (app preprocessing, CPU, no GPU). WSL ~/atlix-tflite.
python audit_tflite.py EXPORT_DIR AUDIT_DIR OUT_JSON"""
import os, sys, json, numpy as np, collections
from PIL import Image, ImageOps
from ai_edge_litert.interpreter import Interpreter
EXP, AUD, OUTP = sys.argv[1:4]
meta = json.load(open(os.path.join(EXP, 'atlix_classes.json'))); S = meta['input']['size']
mean = np.array(meta['input']['mean_rgb'], np.float32); std = np.array(meta['input']['std_rgb'], np.float32)
it = Interpreter(model_path=os.path.join(EXP, 'atlix_student_float16.tflite'), num_threads=8); it.allocate_tensors(); I = it.get_input_details()[0]; O = it.get_output_details()[0]
def prep(path):
    im = ImageOps.exif_transpose(Image.open(path)).convert('RGB'); w, h = im.size; s = min(w, h); l, t = (w - s) / 2, (h - s) / 2
    im = im.resize((S, S), Image.BICUBIC, box=(l, t, l + s, t + s)); return ((np.asarray(im, np.float32) / 255 - mean) / std).transpose(2, 0, 1)
out = {}
for kind, c in (('footprint', 'track'), ('feces', 'scat')):
    cm = meta['categories'][c]; cls = cm['classes']; sci2j = {e['sci']: j for j, e in enumerate(cls)}
    man = json.load(open(os.path.join(AUD, f'manifest_{kind}.json'))); sel = [m for m in man if m['sci'] in sci2j]
    rows = []
    for m in sel:
        p = os.path.join(AUD, kind, os.path.basename(m['file']))
        try: x = prep(p)
        except Exception as e: rows.append({'file': os.path.basename(p), 'error': repr(e)[:80]}); continue
        it.set_tensor(I['index'], x[None]); it.invoke(); lg = it.get_tensor(O['index'])[0][cm['offset']:cm['offset'] + cm['length']]
        top = [int(v) for v in np.argsort(-lg)[:3]]; y = sci2j[m['sci']]
        rows.append({'file': os.path.basename(p), 'true': cls[y]['common'] or cls[y]['sci'], 'true_n_train': cls[y]['n_train'], 'pred': cls[top[0]]['common'] or cls[top[0]]['sci'],
                     'top3': [cls[j]['common'] or cls[j]['sci'] for j in top], 'hit1': top[0] == y, 'hit3': y in top})
    ok = [r for r in rows if 'error' not in r]; fails = [r for r in ok if not r['hit1']]
    per = collections.defaultdict(lambda: [0, 0])
    for r in ok: per[r['true']][0] += 1; per[r['true']][1] += r['hit1']
    out[c] = {'n_manifest': len(man), 'n_in_classes': len(sel), 'n_scored': len(ok), 'read_errors': len(rows) - len(ok),
              'top1': round(sum(r['hit1'] for r in ok) / len(ok), 4), 'top3': round(sum(r['hit3'] for r in ok) / len(ok), 4),
              'fail_confusions': collections.Counter((r['true'], r['pred']) for r in fails).most_common(12),
              'fail_true_n_train_median': float(np.median([r['true_n_train'] for r in fails])) if fails else None,
              'hit_true_n_train_median': float(np.median([r['true_n_train'] for r in ok if r['hit1']])) if any(r['hit1'] for r in ok) else None,
              'worst_species': sorted(([k, v[0], round(v[1] / v[0], 3)] for k, v in per.items() if v[0] >= 3), key=lambda t: (t[2], -t[1]))[:10],
              'not_in_classes_examples': sorted({m['species'] for m in man if m['sci'] not in sci2j})[:20], 'n_species_not_in_classes': len({m['sci'] for m in man if m['sci'] not in sci2j}),
              'rows': rows}
    print(c, {k: out[c][k] for k in ('n_manifest', 'n_in_classes', 'n_scored', 'top1', 'top3', 'n_species_not_in_classes')})
json.dump(out, open(OUTP, 'w'), indent=1); print('wrote', OUTP)
