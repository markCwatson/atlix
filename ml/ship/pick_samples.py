"""Pick 12 held-out test photos (4 per category: 2 where the location prior changes medium's top-1, 2 random) for the app sanity check.
Writes D:\\atlix-ml\\work_v2\\ship\\samples.json. Run with the Windows venv."""
import os, sys, json, numpy as np
sys.path.insert(0, r'D:\atlix-ml\scripts')
import pipeline_v2 as V
cl, offs, C = V.cls_offs(); df = V.rows_df(); te = df.index[df.split == 'test'].values
L = np.load(os.path.join(V.W2, 'logits_medium_test.npy')).astype(np.float32); prm = V.jload(os.path.join(V.W2, 'geo_params_medium.json'))
cat = df.cat.values[te]; has = df.lat.notna().values[te]; cells = np.where(has, V.cell_of(df.lat.fillna(0).values[te], df.lng.fillna(0).values[te]), -1)
base = V.apply_prior(L, cat, offs, cells, has, prm['alpha'], 0.0); withp = V.apply_prior(L, cat, offs, cells, has, prm['alpha'], prm['w'])
rs = np.random.RandomState(7); out = []
for k, c in enumerate(V.CATS):
    idx = np.where(cat == k)[0]; b1 = base[c].argmax(1); w1 = withp[c].argmax(1)
    flip = idx[b1 != w1]; keep = idx[b1 == w1]
    for j in list(rs.choice(flip, 2, replace=False)) + list(rs.choice(keep, 2, replace=False)):
        r = int(te[j]); e = cl[c][int(df.y.values[r])]
        out.append({'row': r, 'photo_id': int(df.photo_id.values[r]), 'category': c, 'path': df.path.values[r], 'lat': float(df.lat.values[r]), 'lng': float(df.lng.values[r]),
                    'label_index': int(df.y.values[r]), 'label_sci': e['sci'], 'label_common': e['common'], 'prior_changes_top1_on_cache': bool(b1[list(idx).index(j)] != w1[list(idx).index(j)])})
os.makedirs(os.path.join(V.W2, 'ship'), exist_ok=True); json.dump({'geo_params': prm, 'samples': out}, open(os.path.join(V.W2, 'ship', 'samples.json'), 'w'), indent=1)
print(len(out), 'samples', prm)
