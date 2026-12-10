r"""Read-only weakness analysis of the v2 medium student on the cached test logits (no GPU, no training).
Run with the Windows venv from D:\atlix-ml\scripts (imports pipeline_v2 helpers). Writes D:\atlix-ml\work_v2\analysis\medium_weakness.json"""
import os, sys, json, numpy as np, pandas as pd
sys.path.insert(0, r'D:\atlix-ml\scripts')
import pipeline_v2 as V
W2 = V.W2; OUT = os.path.join(W2, 'analysis'); os.makedirs(OUT, exist_ok=True)
cl, offs, C = V.cls_offs(); df = V.rows_df(); CATS = V.CATS
te = df.index[df.split == 'test'].values; tec, tey = df.cat.values[te], df.y.values[te]
has = df.lat.notna().values[te] & df.lng.notna().values[te]
cells = np.where(has, V.cell_of(df.lat.fillna(0).values[te], df.lng.fillna(0).values[te]), -1)
gp = json.load(open(os.path.join(W2, 'geo_params_medium.json'))); alpha, w = gp['alpha'], gp['w']
L = {n: np.load(os.path.join(W2, f'logits_{n}_test.npy')).astype(np.float32) for n in ('medium', 'v1')}
L['teacher'] = np.load(os.path.join(W2, 'teacher_test.npy')).astype(np.float32)
gpt = json.load(open(os.path.join(W2, 'geo_params_teacher.json')))
S = {'medium_plain': V.apply_prior(L['medium'], tec, offs, cells, has, alpha, 0.0), 'medium_prior': V.apply_prior(L['medium'], tec, offs, cells, has, alpha, w),
     'teacher_plain': V.apply_prior(L['teacher'], tec, offs, cells, has, gpt['alpha'], 0.0), 'teacher_prior': V.apply_prior(L['teacher'], tec, offs, cells, has, gpt['alpha'], gpt['w'])}
trn = df[df.split == 'train']
R = {'geo_params_medium': gp, 'categories': {}}
BINS = [0, 20, 50, 100, 200, 500, 1000, 10 ** 9]
for k, c in enumerate(CATS):
    m = tec == k; y = tey[m]; hm = has[m]; ncls = len(cl[c])
    ntr = np.array([e['n_train'] for e in cl[c]]); ntr_rows = np.bincount(trn.y.values[trn.cat.values == k], minlength=ncls)
    pred = {n: S[n][c].argmax(1) for n in S}; hit = {n: pred[n] == y for n in S}
    top5 = np.argsort(-S['medium_prior'][c], 1)[:, :5]; hit5 = (top5 == y[:, None]).any(1)
    r = {'n_test': int(m.sum()), 'n_classes': ncls, 'test_coords_share': round(float(hm.mean()), 4),
         'top1': {n: round(float(hit[n].mean()), 4) for n in S}, 'top5_medium_prior': round(float(hit5.mean()), 4),
         'top1_coords_rows': {n: round(float(hit[n][hm].mean()), 4) for n in S if hm.any()},
         'top1_no_coords_rows': {n: round(float(hit[n][~hm].mean()), 4) for n in S if (~hm).any()},
         'n_train_rows_total': int(ntr_rows.sum()), 'n_train_meta_vs_rows_equal': bool((ntr == ntr_rows).all())}
    # per-class accuracy and long tail
    pc = pd.DataFrame({'y': y, 'hit': hit['medium_prior'], 'hit_plain': hit['medium_plain'], 'hit_t': hit['teacher_prior']})
    g = pc.groupby('y').agg(n=('hit', 'size'), acc=('hit', 'mean'), acc_plain=('hit_plain', 'mean'), acc_t=('hit_t', 'mean'))
    g['n_train'] = ntr_rows[g.index.values]
    r['macro_top1_medium_prior'] = round(float(g.acc.mean()), 4); r['macro_top1_teacher_prior'] = round(float(g.acc_t.mean()), 4)
    r['classes_with_test_rows'] = int(len(g)); r['classes_0pct_top1'] = int((g.acc == 0).sum())
    bins = []
    for lo, hi in zip(BINS[:-1], BINS[1:]):
        s = g[(g.n_train >= lo) & (g.n_train < hi)]
        if len(s): bins.append({'n_train': f'{lo}-{hi - 1}' if hi < 10 ** 9 else f'>={lo}', 'classes': int(len(s)), 'test_rows': int(s.n.sum()),
                               'top1_rows_prior': round(float((s.acc * s.n).sum() / s.n.sum()), 4), 'top1_rows_plain': round(float((s.acc_plain * s.n).sum() / s.n.sum()), 4),
                               'teacher_top1_rows_prior': round(float((s.acc_t * s.n).sum() / s.n.sum()), 4), 'macro_top1_prior': round(float(s.acc.mean()), 4)})
    r['by_n_train'] = bins
    r['spearman_acc_vs_log_ntrain'] = round(float(pd.Series(g.acc.values).corr(pd.Series(np.log1p(g.n_train.values)), method='spearman')), 4)
    # train-set imbalance
    r['train_rows_per_class'] = {'min': int(ntr_rows.min()), 'median': int(np.median(ntr_rows)), 'max': int(ntr_rows.max()), 'top10pct_classes_share_of_rows': round(float(np.sort(ntr_rows)[::-1][:max(1, ncls // 10)].sum() / ntr_rows.sum()), 4)}
    nm = lambda j: (cl[c][j].get('common') or cl[c][j]['sci'])
    gen = np.array([e['sci'].split()[0] for e in cl[c]])
    p = pred['medium_prior']; err = p != y
    r['errors'] = int(err.sum()); r['errors_same_genus_share'] = round(float((gen[p[err]] == gen[y[err]]).mean()), 4) if err.any() else None
    r['errors_where_teacher_right_share'] = round(float(hit['teacher_prior'][err].mean()), 4) if err.any() else None
    r['errors_label_in_top5_share'] = round(float(hit5[err].mean()), 4) if err.any() else None
    cp = pd.Series(list(zip(y[err], p[err]))).value_counts().head(15)
    r['top_confusions_prior'] = [{'true': nm(a), 'pred': nm(b), 'count': int(n), 'true_test_rows': int((y == a).sum()), 'true_n_train': int(ntr_rows[a]), 'pred_n_train': int(ntr_rows[b])} for (a, b), n in cp.items()]
    und = pd.Series(list(zip(np.minimum(y[err], p[err]), np.maximum(y[err], p[err])))).value_counts().head(10)
    r['top_confused_pairs_both_directions'] = [{'a': nm(a), 'b': nm(b), 'count': int(n)} for (a, b), n in und.items()]
    # over-predicted classes (sinks)
    vc = pd.Series(p[err]).value_counts().head(8)
    r['top_wrong_prediction_sinks'] = [{'pred': nm(j), 'wrong_count': int(n), 'n_train': int(ntr_rows[j])} for j, n in vc.items()]
    worst = g[g.n >= 10].sort_values('acc').head(10)
    r['worst_classes_ge10_test'] = [{'class': nm(j), 'test_rows': int(row.n), 'top1': round(float(row.acc), 4), 'n_train': int(row.n_train)} for j, row in worst.iterrows()]
    R['categories'][c] = r
    print(c, json.dumps({k: r[k] for k in ('n_test', 'top1', 'macro_top1_medium_prior', 'classes_0pct_top1', 'errors_same_genus_share', 'errors_where_teacher_right_share', 'errors_label_in_top5_share', 'spearman_acc_vs_log_ntrain')}))
json.dump(R, open(os.path.join(OUT, 'medium_weakness.json'), 'w'), indent=1); print('wrote', os.path.join(OUT, 'medium_weakness.json'))
