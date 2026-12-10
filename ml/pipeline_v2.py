r"""Atlix ML v2 overnight run: packed image cache -> location prior -> cached teacher views -> two students -> eval -> export.

Usage:  python pipeline_v2.py [phase ...]     (default: all phases in order)
Env:    ATLIX_V2_TINY=1 -> smoke test on a tiny subset in D:\atlix-ml\work_v2_tiny (never touches real outputs)
Reads v1 work (D:\atlix-ml\work: clean.parquet, classes.json, probe.pt, teacher_final.pt) read-only. Writes D:\atlix-ml\work_v2,
D:\atlix-ml\export_v2_small, D:\atlix-ml\export_v2_medium. Status: logs\pipeline_v2_status.json. Logs: logs\phase_<phase>.log.
Phases: v2a_cache v2b_geo v2c_teacher v2d_small v2e_medium v2f_eval v2g_export (finished phases leave work_v2\state\<phase>.done).
"""
import os, sys, io, json, time, math, zlib, shutil, traceback, subprocess
os.environ.pop('ATLIX_TINY', None); os.environ.setdefault('HF_HUB_DISABLE_SYMLINKS_WARNING', '1')
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import numpy as np, pandas as pd
import pipeline as P          # v1 helpers; P.WORK = D:\atlix-ml\work (read-only here)
TINY = os.environ.get('ATLIX_V2_TINY') == '1'
ROOT, LOGS, DATA = P.ROOT, P.LOGS, P.DATA
W2 = os.path.join(ROOT, 'work_v2_tiny' if TINY else 'work_v2'); STATE = os.path.join(W2, 'state')
CACHE = os.path.join(W2, 'cache')
FAST = r'C:\atlix-fast\cache'      # NVMe copy of the packed photos (D: is a SATA HDD: random reads capped training at ~120 img/s)
if not TINY and os.path.exists(os.path.join(FAST, 'copy.done')): CACHE = FAST
STATUS = os.path.join(W2 if TINY else LOGS, 'pipeline_v2_status.json')
EXPORTS = {n: (os.path.join(W2, f'export_v2_{n}') if TINY else os.path.join(ROOT, f'export_v2_{n}')) for n in ('small', 'medium')}
V1_EXPORT = os.path.join(ROOT, 'export_v1')
for d in (W2, STATE, CACHE, *EXPORTS.values()): os.makedirs(d, exist_ok=True)
CATS = P.CATS
PHASES = ['v2a_cache', 'v2b_geo', 'v2c_teacher', 'v2d_small', 'v2e_medium', 'v2f_eval', 'v2g_export']
# ---------------------------------------------------------------- config
CACHE_SIDE, CACHE_Q, SHARD = 320, 85, 8192        # packed JPEGs: shorter side 320 px, quality 85 (~45 KB each, ~11 GB total)
IMG = 288                                          # v2 student input (v1: 224)
TEACH_IMG = 224                                    # BioCLIP 2 input; teacher sees the same crop, downsampled
NVIEWS = 5                                         # cached views per train photo: 0 = centre crop, 1..4 = fixed augmentations
TOPK = 128                                         # teacher logits kept per view (track/scat have <=100 classes -> all kept)
STUDENTS = {'small': 'mobilenetv4_conv_small.e3600_r256_in1k', 'medium': 'mobilenetv4_conv_medium.e500_r256_in1k'}
LR = {'small': 1e-3, 'medium': 7.5e-4}; WD = 0.02; DROP_PATH = {'small': 0.05, 'medium': 0.1}
E_MAX, PATIENCE, MIN_EP = (30, 5, 8) if not TINY else (2, 1, 1)
BS_TRY = [128, 96, 64, 48]                         # batch-size cap, OOM falls back to the next
KD_T, KD_ALPHA, LS = 2.0, 0.7, 0.1                 # loss = 0.7 * KD(T=2) + 0.3 * CE(label smoothing 0.1)
EMA_DECAY = 0.999 if not TINY else 0.9
TRAIN_WORKERS, THREADS = (12, 12) if not TINY else (2, 4)
CK_STEPS = 1500 if not TINY else 5
GEO_DEG = 2.0; NLAT, NLON = int(180 / GEO_DEG), int(360 / GEO_DEG)
GEO_ALPHAS = [0.5, 2.0, 8.0, 32.0]; GEO_WS = [0.0, 0.2, 0.4, 0.6, 0.8, 1.0, 1.25, 1.5]
TFLITE_CHECK_N = 200

# ---------------------------------------------------------------- logging / status
_cur = ['pipeline_v2']
def log(*a):
    s = time.strftime('%Y-%m-%d %H:%M:%S ') + ' '.join(str(x) for x in a)
    print(s, flush=True)
    try:
        with open(os.path.join(W2 if TINY else LOGS, f'phase_{_cur[0]}.log'), 'a', encoding='utf-8') as f: f.write(s + '\n')
    except OSError: pass
jload, jsave, now = P.jload, P.jsave, P.now
def set_status(phase=None, state=None, error=None, **extra):
    st = jload(STATUS, {'phases': {}, 'started': now()})
    if phase:
        p = st['phases'].setdefault(phase, {}); p['state'] = state
        if state == 'running': p['started'] = now(); p.pop('error', None)
        if state in ('done', 'failed'): p['ended'] = now()
        if error: p['error'] = error; st['last_error'] = {'phase': phase, 'time': now(), 'error': error}
        st['current_phase'] = phase
    if state: st['state'] = state
    st.update(extra); st['updated'] = now(); jsave(STATUS, st)
def progress(**kw):
    st = jload(STATUS, {'phases': {}}); st['progress'] = dict(kw, time=now()); st['updated'] = now(); jsave(STATUS, st)
def done(ph): return os.path.exists(os.path.join(STATE, ph + '.done'))
def mark(ph): open(os.path.join(STATE, ph + '.done'), 'w').write(now())

# ---------------------------------------------------------------- data
def rows_df(): return pd.read_parquet(os.path.join(W2, 'rows.parquet'))
def cls_offs():
    cl = P.classes(); offs, C = P.offsets(cl); return cl, offs, C

def view_box(w, h, pid, v):
    """crop box (l, t, r, b) for view v of a w x h image; deterministic per (photo_id, view), thread/process safe"""
    if v == 0:
        s = min(w, h); l, t = (w - s) / 2, (h - s) / 2; return (l, t, l + s, t + s), False, None
    rs = np.random.RandomState(zlib.crc32(f'{pid}:{v}'.encode()))
    area = w * h
    for _ in range(10):
        a = area * rs.uniform(0.35, 1.0); r = math.exp(rs.uniform(math.log(3 / 4), math.log(4 / 3)))
        cw, ch = math.sqrt(a * r), math.sqrt(a / r)
        if cw <= w and ch <= h:
            l, t = rs.uniform(0, w - cw), rs.uniform(0, h - ch); break
    else:
        s = min(w, h); cw = ch = s; l, t = (w - s) / 2, (h - s) / 2
    flip = rs.rand() < 0.5; jit = (rs.uniform(0.75, 1.25), rs.uniform(0.75, 1.25), rs.uniform(0.85, 1.15))
    return (l, t, l + cw, t + ch), flip, jit

class Cache:
    """packed JPEG shards: cache_XXXX.bin + cache_XXXX.idx.npy (offsets); row r lives in shard r // SHARD"""
    def __init__(self): self.mm, self.ix = {}, {}
    def raw(self, r):
        k, j = divmod(int(r), SHARD)
        if k not in self.mm:
            self.ix[k] = np.load(os.path.join(CACHE, f'cache_{k:04d}.idx.npy')); self.mm[k] = np.memmap(os.path.join(CACHE, f'cache_{k:04d}.bin'), np.uint8, 'r')
        o = self.ix[k]; return self.mm[k][o[j]:o[j + 1]].tobytes()
    def img(self, r, pid, v, size):
        from PIL import Image, ImageEnhance
        try: im = Image.open(io.BytesIO(self.raw(r))).convert('RGB')
        except Exception: im = Image.new('RGB', (size, size), (124, 116, 104))
        box, flip, jit = view_box(im.width, im.height, pid, v)
        im = im.resize((size, size), Image.BICUBIC, box=box)
        if flip: im = im.transpose(Image.FLIP_LEFT_RIGHT)
        if jit:
            im = ImageEnhance.Brightness(im).enhance(jit[0]); im = ImageEnhance.Contrast(im).enhance(jit[1]); im = ImageEnhance.Color(im).enhance(jit[2])
        return np.array(im, np.uint8)

class TrainDS:
    """global sample g -> epoch g // Ntr, position g % Ntr; row order and view are deterministic per epoch (resumable)"""
    def __init__(self, tr, pids, start, total, size):
        self.tr, self.pids, self.start, self.total, self.size = tr, pids, start, total, size; self.c = None; self.ep = -1
    def __len__(self): return self.total - self.start
    def __getitem__(self, k):
        import torch
        g = self.start + k; ep, j = divmod(g, len(self.tr))
        if ep != self.ep:
            self.perm = np.random.RandomState(100 + ep).permutation(len(self.tr)); self.views = np.random.RandomState(1000 + ep).randint(0, NVIEWS, len(self.tr)); self.ep = ep
        if self.c is None: self.c = Cache()
        p = int(self.perm[j]); r = int(self.tr[p]); v = int(self.views[j])
        return torch.from_numpy(self.c.img(r, self.pids[r], v, self.size)).permute(2, 0, 1), p, v

def thread_batches(rows, pids, views, size, bs):
    """fast in-process loader (threads) for deterministic views: yields (uint8 NCHW tensor, slice)"""
    import torch
    from concurrent.futures import ThreadPoolExecutor
    c = Cache(); ex = ThreadPoolExecutor(THREADS); n = len(rows)
    sub = lambda s: [ex.submit(c.img, int(rows[k]), pids[int(rows[k])], int(views[k]), size) for k in range(s, min(n, s + bs))]
    nxt = sub(0) if n else []
    for s in range(0, n, bs):
        cur = nxt; nxt = sub(s + bs) if s + bs < n else []
        yield torch.from_numpy(np.stack([f.result() for f in cur])).permute(0, 3, 1, 2), slice(s, min(n, s + bs))
    ex.shutdown()

def predict_rows(fwd, rows, pids, size, mean, std, bs=128, view=0):
    import torch
    out = None
    with torch.no_grad(), torch.autocast('cuda', dtype=torch.bfloat16):
        for x, sl in thread_batches(rows, pids, np.full(len(rows), view), size, bs):
            lg = fwd(P.norm_gpu(x.cuda(non_blocking=True), mean, std)).float().cpu().numpy()
            if out is None: out = np.zeros((len(rows), lg.shape[1]), np.float32)
            out[sl] = lg
    return out

def warm_cache():
    t0 = time.time(); n = 0
    for f in sorted(os.listdir(CACHE)):
        if f.endswith('.bin'):
            with open(os.path.join(CACHE, f), 'rb') as fh:
                while True:
                    b = fh.read(1 << 24)
                    if not b: break
                    n += len(b)
    log(f'cache warm-up read {n / 1e9:.1f} GB in {time.time() - t0:.0f} s')

# ================================================================ v2a: rows + packed image cache
def phase_v2a():
    from concurrent.futures import ThreadPoolExecutor
    from PIL import Image
    rp = os.path.join(W2, 'rows.parquet')
    if not os.path.exists(rp):
        df = P.clean_df()
        if TINY:
            df = pd.concat([df[(df.category == c) & (df.split == s)].sample(n, random_state=0) for c in CATS for s, n in (('train', 64), ('val', 24), ('test', 24))]).reset_index(drop=True)
        geo = pd.concat([pd.read_csv(os.path.join(DATA, f'manifest_{c}.csv.gz'), usecols=['photo_id', 'lat', 'lng']).assign(category=c) for c in CATS]).drop_duplicates(['category', 'photo_id'])
        df = df.merge(geo, on=['category', 'photo_id'], how='left'); df.to_parquet(rp)
        log('rows', len(df), 'with coords', int(df.lat.notna().sum()), df.groupby(['category', 'split']).size().to_dict())
    df = rows_df(); N = len(df); nsh = math.ceil(N / SHARD); t0 = time.time(); nd = 0
    def enc(p):
        try:
            im = Image.open(p).convert('RGB'); w, h = im.size; s = CACHE_SIDE / min(w, h)
            if s < 1: im = im.resize((max(1, round(w * s)), max(1, round(h * s))), Image.BICUBIC)
            b = io.BytesIO(); im.save(b, 'JPEG', quality=CACHE_Q); return b.getvalue()
        except Exception: return b''
    with ThreadPoolExecutor(24) as ex:
        for k in range(nsh):
            fb, fi = os.path.join(CACHE, f'cache_{k:04d}.bin'), os.path.join(CACHE, f'cache_{k:04d}.idx.npy')
            if os.path.exists(fi): continue
            paths = df.path.values[k * SHARD:(k + 1) * SHARD]; order = np.argsort(paths)      # path order = fewer HDD seeks
            got = dict(zip(order, ex.map(enc, paths[order])))
            blobs = [got[j] for j in range(len(paths))]; off = np.zeros(len(blobs) + 1, np.int64); off[1:] = np.cumsum([len(b) for b in blobs])
            with open(fb + '.tmp', 'wb') as f: f.write(b''.join(blobs))
            os.replace(fb + '.tmp', fb); np.save(fi + '.tmp.npy', off); os.replace(fi + '.tmp.npy', fi)
            nd += len(paths); r = nd / (time.time() - t0)
            log(f'cache shard {k + 1}/{nsh} {off[-1] / 1e6:.0f} MB, failed {sum(len(b) == 0 for b in blobs)}, {r:.0f} img/s, eta {(N - (k + 1) * SHARD) / r / 60:.0f} min')
            progress(phase='v2a_cache', done_shards=k + 1, total_shards=nsh, img_per_s=round(r))

# ================================================================ v2b: location prior (counts on a 2-degree grid)
def cell_of(lat, lng):
    i = np.clip(np.floor((np.asarray(lat, float) + 90) / GEO_DEG), 0, NLAT - 1).astype(np.int64)
    j = np.clip(np.floor((np.asarray(lng, float) + 180) / GEO_DEG), 0, NLON - 1).astype(np.int64)
    return i * NLON + j

def phase_v2b():
    cl, offs, C = cls_offs(); stats = {}
    for c in CATS:
        m = pd.read_csv(os.path.join(DATA, f'manifest_{c}.csv.gz'), usecols=['taxon_id', 'obs_id', 'user_id', 'lat', 'lng'])
        m = m[m.lat.notna() & m.lng.notna()]
        h = m.user_id.map(lambda u: zlib.crc32(str(u).encode()) % 10); m = m[h >= 2]            # train observers only (same rule as the v1 split)
        ys = {e['taxon_id']: j for j, e in enumerate(cl[c])}; m = m[m.taxon_id.isin(ys)].drop_duplicates(['obs_id', 'taxon_id'])
        K = len(cl[c]); cnt = np.zeros((NLAT * NLON, K), np.float32)
        np.add.at(cnt, (cell_of(m.lat, m.lng), m.taxon_id.map(ys).values), 1.0)
        g = cnt.sum(0) + 1.0
        G = cnt.reshape(NLAT, NLON, K); S = G.copy()
        for di, dj, wgt in [(-1, 0, .5), (1, 0, .5), (0, -1, .5), (0, 1, .5), (-1, -1, .25), (-1, 1, .25), (1, -1, .25), (1, 1, .25)]:
            sh = np.roll(G, dj, axis=1)
            if di == -1: sh = np.concatenate([sh[1:], np.zeros_like(sh[:1])], 0)
            elif di == 1: sh = np.concatenate([np.zeros_like(sh[:1]), sh[:-1]], 0)
            S += wgt * sh
        S = S.reshape(NLAT * NLON, K); nz = S > 0; cells, cls_ = np.nonzero(nz)
        ptr = np.zeros(NLAT * NLON + 1, np.int64); np.add.at(ptr, cells + 1, 1); ptr = np.cumsum(ptr)
        np.savez(os.path.join(W2, f'geo_{c}.npz'), ptr=ptr, cls=cls_.astype(np.int32), val=S[cells, cls_].astype(np.float32), g=g.astype(np.float32))
        stats[c] = dict(observations=int(len(m)), occupied_cells=int((cnt.sum(1) > 0).sum()), entries=int(len(cells)))
        log('geo', c, stats[c]); del cnt, G, S
    jsave(os.path.join(W2, 'geo_stats.json'), stats); set_status(geo_stats=stats)

_GEO = {}
def geo_dense(c, cells):
    """smoothed counts [len(cells), K] and global prior for a list of cell ids"""
    if c not in _GEO:
        z = np.load(os.path.join(W2, f'geo_{c}.npz')); _GEO[c] = (z['ptr'], z['cls'], z['val'], z['g'])
    ptr, cls_, val, g = _GEO[c]
    out = np.zeros((len(cells), len(g)), np.float32)
    for k, cc in enumerate(cells):
        a, b = ptr[cc], ptr[cc + 1]; out[k, cls_[a:b]] = val[a:b]
    return out, g / g.sum()

def geo_logprior(c, cells, alpha):
    S, g = geo_dense(c, cells); return np.log((S + alpha * g[None]) / (S.sum(1, keepdims=True) + alpha))

# ================================================================ v2c: teacher views cached once (top-k logits)
def phase_v2c():
    import torch, torch.nn.functional as F
    cl, offs, C = cls_offs(); df = rows_df(); pids = df.photo_id.tolist(); cat = df.cat.values
    tr = df.index[df.split == 'train'].values; Ntr = len(tr); SH = 16384; nsh = math.ceil(Ntr / SH)
    teacher = P.load_teacher()
    fwd = lambda x: teacher(F.interpolate(x, size=(TEACH_IMG, TEACH_IMG), mode='bicubic', antialias=True, align_corners=False))
    t0 = time.time(); nd = 0
    for k in range(nsh):
        fo = os.path.join(W2, f'tk_{k:04d}.npz')
        if os.path.exists(fo): continue
        rows = tr[k * SH:(k + 1) * SH]; n = len(rows)
        ti = np.zeros((n, NVIEWS, TOPK), np.int16); tv = np.full((n, NVIEWS, TOPK), -1e4, np.float16)
        R = np.repeat(rows, NVIEWS); V = np.tile(np.arange(NVIEWS), n)
        with torch.no_grad(), torch.autocast('cuda', dtype=torch.bfloat16):
            for x, sl in thread_batches(R, pids, V, IMG, 128):
                lg = fwd(P.norm_gpu(x.cuda(non_blocking=True), P.CLIP_MEAN, P.CLIP_STD)).float()
                rr = R[sl]; vv = V[sl]; pos = (np.arange(sl.start, sl.stop) // NVIEWS)
                for ki, c in enumerate(CATS):
                    m = cat[rr] == ki
                    if not m.any(): continue
                    a, b = offs[c]; kk = min(TOPK, b - a); val, idx = lg[torch.from_numpy(m).cuda()][:, a:b].topk(kk, 1)
                    ti[pos[m], vv[m], :kk] = idx.cpu().numpy().astype(np.int16); tv[pos[m], vv[m], :kk] = val.cpu().numpy().astype(np.float16)
        np.savez(fo + '.tmp.npz', idx=ti, val=tv); os.replace(fo + '.tmp.npz', fo)
        nd += n * NVIEWS; r = nd / (time.time() - t0)
        log(f'teacher views shard {k + 1}/{nsh} {r:.0f} img/s eta {(Ntr - (k + 1) * SH) * NVIEWS / r / 60:.0f} min'); progress(phase='v2c_teacher', done_shards=k + 1, total_shards=nsh, img_per_s=round(r))
    for split in ('val', 'test'):     # full centre-crop teacher logits (prior tuning / test numbers)
        fo = os.path.join(W2, f'teacher_{split}.npy')
        if os.path.exists(fo): continue
        rows = df.index[df.split == split].values
        lg = predict_rows(fwd, rows, pids, IMG, P.CLIP_MEAN, P.CLIP_STD).astype(np.float16); np.save(fo + '.tmp.npy', lg); os.replace(fo + '.tmp.npy', fo); log('teacher', split, 'logits', lg.shape)

# ================================================================ v2d / v2e: students
def build_student(name, C, pretrained=True):
    import timm
    m = timm.create_model(STUDENTS[name], pretrained=pretrained, num_classes=C, drop_path_rate=DROP_PATH[name] if pretrained else 0.0)
    cfg = timm.data.resolve_data_config({}, model=m); return m, tuple(cfg['mean']), tuple(cfg['std'])

def kd_ce_loss(lg, cc, yy, ti, tv, return_parts=False):
    """per-category-slice loss: KD_ALPHA * T^2 * KL(teacher top-k soft target || student at temperature T) + (1-KD_ALPHA) * CE(label smoothing LS).
    lg [B,C] float student logits; cc category id; yy label inside the slice; ti/tv [B,TOPK] teacher top-k indices/logits inside the slice."""
    import torch, torch.nn.functional as F
    cl, offs, C = cls_offs(); loss = lg.new_zeros(()); kds = lg.new_zeros(()); ces = lg.new_zeros(())
    for k, c in enumerate(CATS):
        m = cc == k
        if not m.any(): continue
        a, b = offs[c]; s = lg[m][:, a:b]
        pt = F.softmax(tv[m].float() / KD_T, 1); lps = F.log_softmax(s / KD_T, 1).gather(1, ti[m])
        kd = (pt * (torch.log(pt.clamp_min(1e-12)) - lps)).sum() * KD_T * KD_T
        ce = F.cross_entropy(s, yy[m], label_smoothing=LS, reduction='sum')
        loss = loss + KD_ALPHA * kd + (1 - KD_ALPHA) * ce; kds = kds + kd; ces = ces + ce
    n = len(cc)
    return (loss / n, kds / n, ces / n) if return_parts else loss / n

def train_student(name):
    import torch, torch.nn.functional as F
    from timm.utils import ModelEmaV3
    cl, offs, C = cls_offs(); df = rows_df(); pids = df.photo_id.tolist()
    fin = os.path.join(W2, f'student_{name}_final.pt')
    if os.path.exists(fin): return
    tr = df.index[df.split == 'train'].values; Ntr = len(tr)
    tk = [np.load(os.path.join(W2, f'tk_{k:04d}.npz')) for k in range(math.ceil(Ntr / 16384))]
    TI = torch.from_numpy(np.concatenate([z['idx'] for z in tk]).astype(np.int64)); TV = torch.from_numpy(np.concatenate([z['val'] for z in tk])); del tk
    assert len(TI) == Ntr
    cat_t = torch.from_numpy(df.cat.values.copy()); y_t = torch.from_numpy(df.y.values.copy())
    va = df.index[df.split == 'val'].values; vac, vay = df.cat.values[va], df.y.values[va]
    total = E_MAX * Ntr; ck = os.path.join(W2, f'student_{name}_ck.pt'); best_p = os.path.join(W2, f'student_{name}_best.pt')
    if CACHE != FAST: warm_cache()
    for bs in BS_TRY:
        try:
            model, mean, std = build_student(name, C); model = model.cuda().to(memory_format=torch.channels_last)
            ema = ModelEmaV3(model, decay=EMA_DECAY)
            dec = [p for n, p in model.named_parameters() if p.ndim > 1]; nodec = [p for n, p in model.named_parameters() if p.ndim <= 1]
            opt = torch.optim.AdamW([{'params': dec, 'weight_decay': WD}, {'params': nodec, 'weight_decay': 0.0}], lr=LR[name])
            g = 0; best, bad, hist = -1.0, 0, []
            if os.path.exists(ck):
                c = torch.load(ck, weights_only=False); model.load_state_dict(c['model']); ema.module.load_state_dict(c['ema']); opt.load_state_dict(c['opt'])
                g, best, bad, hist = c['g'], c['best'], c['bad'], c['hist']; log(f'resumed {name} at sample {g} (epoch {g / Ntr:.2f}), best val {best:.4f}')
            stop = bad >= PATIENCE and len(hist) >= MIN_EP
            def save_ck():
                P.save_atomic_torch({'model': model.state_dict(), 'ema': ema.module.state_dict(), 'opt': opt.state_dict(), 'g': g, 'best': best, 'bad': bad, 'hist': hist}, ck)
            def evaluate():
                out = {}
                for tag, mod in (('raw', model), ('ema', ema.module)):
                    was = mod.training; mod.eval(); lg = predict_rows(lambda x: mod(x.contiguous(memory_format=torch.channels_last)), va, pids, IMG, mean, std)
                    mod.train(was); mm = P.topk_metrics(lg, vac, vay, offs); out[tag] = (mm, P.score(mm))
                tag = 'raw' if out['raw'][1] >= out['ema'][1] else 'ema'      # keep whichever is better on val; both are logged
                return out[tag][0], out[tag][1], tag, out
            if not stop and g < total:
                ds = TrainDS(tr, pids, g, total, IMG)
                dl = torch.utils.data.DataLoader(ds, batch_size=bs, shuffle=False, num_workers=TRAIN_WORKERS, pin_memory=True, prefetch_factor=4, persistent_workers=False, timeout=900, drop_last=False)
                model.train(); t0 = time.time(); g0 = g; steps = 0; warm = Ntr
                for x, p, v in dl:
                    w = min(1.0, (g + 1) / warm) * (0.01 + 0.99 * 0.5 * (1 + math.cos(math.pi * min(1.0, g / total))))
                    for pg in opt.param_groups: pg['lr'] = LR[name] * w
                    x = P.norm_gpu(x.cuda(non_blocking=True), mean, std).contiguous(memory_format=torch.channels_last)
                    r = torch.from_numpy(tr)[p]; cc = cat_t[r].cuda(); yy = y_t[r].cuda(); ti = TI[p, v].cuda(); tv = TV[p, v].cuda().float()
                    with torch.autocast('cuda', dtype=torch.bfloat16): lg = model(x)
                    lg = lg.float(); loss = kd_ce_loss(lg, cc, yy, ti, tv)
                    opt.zero_grad(set_to_none=True); loss.backward(); torch.nn.utils.clip_grad_norm_(model.parameters(), 5.0); opt.step(); ema.update(model)
                    ep_before = g // Ntr; g += len(p); steps += 1
                    if steps % 50 == 0:
                        rate = (g - g0) / (time.time() - t0)
                        log(f'{name} {g}/{total} ep {g / Ntr:.2f} loss {loss.item():.3f} lr {LR[name] * w:.2e} {rate:.0f} img/s bs {bs} eta(max epochs) {(total - g) / rate / 60:.0f} min')
                        progress(phase=f'student_{name}', sample=g, total=total, epoch=round(g / Ntr, 2), loss=round(loss.item(), 3), img_per_s=round(rate), best_val=best)
                    if g // Ntr > ep_before:
                        mm, sc, tag, both = evaluate(); ep = g // Ntr; hist.append({'epoch': ep, 'val': mm, 'score': sc, 'chosen': tag, 'score_raw': both['raw'][1], 'score_ema': both['ema'][1], 'time': now()})
                        if sc > best + 1e-3: best, bad = sc, 0; P.save_atomic_torch((model if tag == 'raw' else ema.module).state_dict(), best_p)
                        else: bad += 1
                        log(f'{name} epoch {ep} val score raw {both["raw"][1]:.4f} ema {both["ema"][1]:.4f} (best {best:.4f}, bad {bad}/{PATIENCE}) raw {both["raw"][0]} | ema {both["ema"][0]}'); save_ck()
                        if bad >= PATIENCE and ep >= MIN_EP: log(f'{name}: early stop at epoch {ep}'); break
                    elif steps % CK_STEPS == 0: save_ck()
                del dl
            break
        except torch.cuda.OutOfMemoryError:
            log(f'CUDA OOM at batch {bs}: retrying smaller'); import gc; model = opt = ema = None; gc.collect(); torch.cuda.empty_cache()
    else: raise RuntimeError(f'{name}: out of memory at every batch size')
    if not os.path.exists(best_p): P.save_atomic_torch(model.state_dict(), best_p)
    shutil.copy(best_p, fin)
    jsave(os.path.join(W2, f'student_{name}_val.json'), {'model': STUDENTS[name], 'img': IMG, 'best_val_score': best, 'epochs_run': len(hist), 'history': hist})
    log(f'{name} finished: best val score {best:.4f} after {len(hist)} epochs')

def phase_v2d(): train_student('small')
def phase_v2e(): train_student('medium')

# ================================================================ v2f: evaluation (+ location prior)
def apply_prior(L, cat, offs, cells, has, alpha, w):
    """per-row category-slice log-softmax + w * log prior(cell); rows without coords unchanged. Returns dict cat->scores"""
    out = {}
    for k, c in enumerate(CATS):
        m = cat == k; a, b = offs[c]; S = L[m][:, a:b].astype(np.float32)
        S = S - S.max(1, keepdims=True); S = S - np.log(np.exp(S).sum(1, keepdims=True))
        if w > 0:
            hm = has[m]
            if hm.any():
                uc, inv = np.unique(cells[m][hm], return_inverse=True); lp = geo_logprior(c, uc, alpha); S[hm] += w * lp[inv]
        out[c] = S
    return out

def metrics_scores(sc, cat, y, mask=None):
    res = {}
    for k, c in enumerate(CATS):
        m = cat == k; S = sc[c]; yy = y[m]; sel = np.ones(len(yy), bool) if mask is None else mask[m]
        if not sel.any(): continue
        top = np.argsort(-S[sel], 1)[:, :3]; hit = top == yy[sel][:, None]
        res[c] = {'n': int(sel.sum()), 'top1': round(float(hit[:, 0].mean()), 4), 'top3': round(float(hit.any(1).mean()), 4)}
    return res

def phase_v2f():
    import torch
    cl, offs, C = cls_offs(); df = rows_df(); pids = df.photo_id.tolist()
    has_all = df.lat.notna().values & df.lng.notna().values; cells_all = np.where(has_all, cell_of(df.lat.fillna(0), df.lng.fillna(0)), -1)
    va = df.index[df.split == 'val'].values; te = df.index[df.split == 'test'].values
    v1res = jload(os.path.join(V1_EXPORT, 'results.json'), {})
    models = {}
    def student_logits(name, split_rows, tag):
        fo = os.path.join(W2, f'logits_{name}_{tag}.npy')
        if os.path.exists(fo): return np.load(fo).astype(np.float32)
        if name == 'v1':
            import timm
            meta = jload(os.path.join(V1_EXPORT, 'atlix_classes.json')); m = timm.create_model(meta['model'], pretrained=False, num_classes=C)
            m.load_state_dict(torch.load(os.path.join(V1_EXPORT, 'atlix_student.pt'), map_location='cpu')); size = meta['input']['size']; mean, std = meta['input']['mean_rgb'], meta['input']['std_rgb']
        else:
            m, mean, std = build_student(name, C, pretrained=False); m.load_state_dict(torch.load(os.path.join(W2, f'student_{name}_final.pt'))); size = IMG
        m = m.cuda().eval().to(memory_format=torch.channels_last)
        lg = predict_rows(lambda x: m(x.contiguous(memory_format=torch.channels_last)), split_rows, pids, size, mean, std); np.save(fo, lg.astype(np.float16)); del m; torch.cuda.empty_cache(); return lg
    for name in ('teacher', 'v1', 'small', 'medium'):
        if name == 'teacher': models[name] = (np.load(os.path.join(W2, 'teacher_val.npy')).astype(np.float32), np.load(os.path.join(W2, 'teacher_test.npy')).astype(np.float32))
        else: models[name] = (student_logits(name, va, 'val'), student_logits(name, te, 'test'))
        log('logits ready', name)
    vac, vay, tec, tey = df.cat.values[va], df.y.values[va], df.cat.values[te], df.y.values[te]
    summary = {'n_test_rows': int(len(te)), 'n_test_with_coords': int(has_all[te].sum()), 'input_note': 'all numbers on the packed cache (photos pre-resized to shorter side 320 px), centre crop; v1 at 224 px, v2 at 288 px, teacher at 224 px', 'models': {}}
    for name, (Lv, Lt) in models.items():
        best = (-1, 0.0, 0.0)
        for alpha in GEO_ALPHAS:
            for w in GEO_WS:
                s = P.score(metrics_scores(apply_prior(Lv, vac, offs, cells_all[va], has_all[va], alpha, w), vac, vay, has_all[va]))
                if s > best[0] + 1e-4: best = (s, alpha, w)
        _, alpha, w = best
        base = apply_prior(Lt, tec, offs, cells_all[te], has_all[te], alpha, 0.0); withp = apply_prior(Lt, tec, offs, cells_all[te], has_all[te], alpha, w)
        r = {'test_all_rows': P.topk_metrics(Lt, tec, tey, offs),
             'geo_prior': {'alpha': alpha, 'w': w, 'tuned_on': 'val rows with coordinates (mean top-1 over categories)',
                           'test_coords_without': metrics_scores(base, tec, tey, has_all[te]), 'test_coords_with': metrics_scores(withp, tec, tey, has_all[te]),
                           'test_all_rows_with': metrics_scores(withp, tec, tey)}}
        summary['models'][name] = r; jsave(os.path.join(W2, f'geo_params_{name}.json'), {'alpha': alpha, 'w': w}); log('eval', name, json.dumps(r))
    # audit sets (fresh photos, not cached) for the v2 students
    audit = {}
    for kind, cat in (('footprint', 'track'), ('feces', 'scat')):
        mp = os.path.join(ROOT, 'audit', f'manifest_{kind}.json')
        if not os.path.exists(mp): continue
        man = json.load(open(mp)); sci2y = {e['sci']: j for j, e in enumerate(cl[cat])}; sel = [m for m in man if m['sci'] in sci2y]
        if not sel: continue
        ap = [os.path.join(ROOT, 'audit', kind, os.path.basename(m['file'])) for m in sel]; ay = np.array([sci2y[m['sci']] for m in sel]); ac = np.full(len(sel), CATS.index(cat))
        audit[cat] = {'n_total': len(man), 'n_in_our_classes': len(sel)}
        for name in ('small', 'medium'):
            m, mean, std = build_student(name, C, pretrained=False); m.load_state_dict(torch.load(os.path.join(W2, f'student_{name}_final.pt'))); m = m.cuda().eval()
            P.IMG = IMG
            try: audit[cat][f'student_v2_{name}'] = P.topk_metrics(P.predict(m, ap, mean, std), ac, ay, offs)
            finally: P.IMG = 224
            del m; torch.cuda.empty_cache()
    summary['audit_v2'] = audit; summary['v1_results'] = {'test': v1res.get('test'), 'audit': v1res.get('audit')}
    for name in ('small', 'medium'):     # per-student results.json in the v1 format (+ v2 extras)
        res = {'n_test_rows': int(len(te)),
               'test': {'bioclip2_zeroshot': v1res.get('test', {}).get('bioclip2_zeroshot'), 'teacher': summary['models']['teacher']['test_all_rows'],
                        'student': summary['models'][name]['test_all_rows'], 'student_v1_baseline': summary['models']['v1']['test_all_rows']},
               'audit': {c: {k: v for k, v in (v1res.get('audit', {}).get(c, {})).items() if k in ('n_total', 'n_in_our_classes', 'bioclip2_zeroshot', 'teacher')} | {'student': audit.get(c, {}).get(f'student_v2_{name}'), 'student_v1_baseline': v1res.get('audit', {}).get(c, {}).get('student')} for c in audit},
               'geo_prior': {k: summary['models'][k]['geo_prior'] for k in ('teacher', 'v1', name)},
               'teacher_mode': v1res.get('teacher_mode'), 'model': STUDENTS[name], 'input_size': IMG,
               'note': (v1res.get('note', '') + ' v2: test numbers are on the packed photo cache (shorter side 320 px) with a centre crop; teacher and student_v1_baseline re-scored the same way; '
                        'bioclip2_zeroshot copied from v1 (full photos). geo_prior: test rows with coordinates, prior from train observers only.')}
        jsave(os.path.join(W2, f'results_{name}.json'), res)
    jsave(os.path.join(W2, 'results_v2_summary.json'), summary)
    head = {n: {c: summary['models'][n]['test_all_rows'][c]['top1'] for c in CATS if c in summary['models'][n]['test_all_rows']} for n in summary['models']}
    headp = {n: {c: v['top1'] for c, v in summary['models'][n]['geo_prior']['test_coords_with'].items()} for n in summary['models']}
    set_status(headline_test_top1=head, headline_test_top1_with_geo_prior=headp); log('headline test top-1', head, 'with prior (coord rows)', headp)

# ================================================================ v2g: export both students
def wslp(p): return '/mnt/' + p[0].lower() + '/' + p[3:].replace('\\', '/')

def write_geo_asset(exp, name):
    cl, offs, C = cls_offs(); prm = jload(os.path.join(W2, f'geo_params_{name}.json'), {'alpha': 8.0, 'w': 0.0}); hdr = {'categories': {}}; buf = io.BytesIO()
    for c in CATS:
        z = np.load(os.path.join(W2, f'geo_{c}.npz')); ptr, cls_, val, g = z['ptr'], z['cls'], z['val'], z['g']
        o = buf.tell(); buf.write(ptr.astype('<u4').tobytes()); buf.write(cls_.astype('<u2').tobytes()); buf.write(np.minimum(val, 65000).astype('<f2').tobytes())
        if buf.tell() % 4: buf.write(b'\0' * (4 - buf.tell() % 4))
        hdr['categories'][c] = {'byte_offset': o, 'n_cells': NLAT * NLON, 'n_entries': int(len(cls_)), 'n_classes': len(g), 'class_offset_in_logits': offs[c][0],
                                'global_prior': [round(float(x), 7) for x in g / g.sum()]}
    open(os.path.join(exp, 'atlix_geo_prior.bin'), 'wb').write(buf.getvalue())
    hdr.update({'format': 'atlix_geo_prior v1', 'grid': {'deg': GEO_DEG, 'n_lat': NLAT, 'n_lon': NLON, 'cell': f'floor((lat+90)/{GEO_DEG}) * {NLON} + floor((lng+180)/{GEO_DEG}), each index clamped to the grid'},
                'layout': 'per category at byte_offset (little-endian): uint32 cell_ptr[n_cells+1]; uint16 class[n_entries]; float16 count[n_entries]; padded to 4 bytes. Entries of cell k are cell_ptr[k]..cell_ptr[k+1].',
                'combine': {'alpha': prm['alpha'], 'w': prm['w'], 'formula': 'score_c = log_softmax(slice logits)_c + w * log((count_c + alpha*global_prior_c) / (sum(count in cell) + alpha)); skip the prior (w=0) when there is no location'},
                'source': 'iNaturalist research-grade observations in the training manifests, train observers only, de-duplicated per observation, 3x3 smoothed'})
    jsave(os.path.join(exp, 'atlix_geo_prior.json'), hdr); return prm

def bench_onnx(path, size):
    import onnxruntime as ort
    o = ort.SessionOptions(); o.intra_op_num_threads = 4; s = ort.InferenceSession(path, o, providers=['CPUExecutionProvider']); x = np.random.rand(1, 3, size, size).astype(np.float32)
    for _ in range(5): s.run(None, {'input': x})
    t = []
    for _ in range(50): t0 = time.perf_counter(); s.run(None, {'input': x}); t.append((time.perf_counter() - t0) * 1e3)
    return round(float(np.median(t)), 2)

def phase_v2g():
    import torch
    cl, offs, C = cls_offs(); df = rows_df(); pids = df.photo_id.tolist(); te = df.index[df.split == 'test'].values
    for name in ('small', 'medium'):
        exp = EXPORTS[name]; fin = os.path.join(W2, f'student_{name}_final.pt'); info = {'onnx': None, 'tflite': None}
        m, mean, std = build_student(name, C, pretrained=False); m.load_state_dict(torch.load(fin, map_location='cpu')); m.eval()
        shutil.copy(fin, os.path.join(exp, 'atlix_student.pt'))
        meta = {'model': STUDENTS[name], 'input': {'size': IMG, 'layout': 'NCHW float32 (ONNX/PyTorch/TFLite via litert-torch)', 'mean_rgb': [float(x) for x in mean], 'std_rgb': [float(x) for x in std],
                                                   'resize': f'shorter side to {IMG} (bicubic) then center-crop {IMG}x{IMG}, RGB 0-1'},
                'output': 'single logits vector [1, %d]; apply softmax over ONE category slice only' % C, 'categories': {}}
        for c in CATS: a, b = offs[c]; meta['categories'][c] = {'offset': a, 'length': b - a, 'classes': cl[c]}
        jsave(os.path.join(exp, 'atlix_classes.json'), meta)
        x = torch.randn(1, 3, IMG, IMG); onnx_p = os.path.join(exp, 'atlix_student.onnx')
        try:
            torch.onnx.export(m, x, onnx_p, input_names=['input'], output_names=['logits'], opset_version=17, dynamo=False); info['onnx'] = onnx_p
            import onnxruntime as ort
            o = ort.InferenceSession(onnx_p, providers=['CPUExecutionProvider']).run(None, {'input': x.numpy()})[0]; info['onnx_max_abs_diff'] = float(np.abs(o - m(x).detach().numpy()).max())
            info['onnx_cpu_latency_ms_4threads'] = bench_onnx(onnx_p, IMG); log(name, 'onnx', os.path.getsize(onnx_p) / 1e6, 'MB parity', info['onnx_max_abs_diff'], 'latency', info['onnx_cpu_latency_ms_4threads'], 'ms')
        except Exception as e: log(name, 'ONNX export failed:', repr(e)); info['onnx_error'] = repr(e)
        # reference inputs/logits for the TFLite check (test photos, all categories)
        chk = os.path.join(W2, f'tflite_check_{name}'); os.makedirs(chk, exist_ok=True)
        rs = np.random.RandomState(0); sel = np.concatenate([rs.choice(te[df.cat.values[te] == k], min(TFLITE_CHECK_N // 3 + (k == 0) * (TFLITE_CHECK_N % 3), int((df.cat.values[te] == k).sum())), replace=False) for k in range(3)])
        c0 = Cache(); X = np.stack([c0.img(int(r), pids[int(r)], 0, IMG) for r in sel]).astype(np.float32).transpose(0, 3, 1, 2) / 255
        X = ((X - np.array(mean, np.float32)[None, :, None, None]) / np.array(std, np.float32)[None, :, None, None]).astype(np.float32)
        with torch.no_grad(): PL = np.concatenate([m(torch.from_numpy(X[i:i + 25])).numpy() for i in range(0, len(X), 25)])
        np.save(os.path.join(chk, 'inputs.npy'), X); np.save(os.path.join(chk, 'pt_logits.npy'), PL)
        jsave(os.path.join(chk, 'meta.json'), {'n': len(X), 'C': C, 'cat_names': CATS, 'cats': [{'offset': offs[c][0], 'length': offs[c][1] - offs[c][0]} for c in CATS],
                                                'row_cat': [CATS[int(k)] for k in df.cat.values[sel]], 'y': [int(v) for v in df.y.values[sel]]})
        try:
            sh = os.path.join(os.path.dirname(os.path.abspath(__file__)), 'export_tflite_wsl.sh')
            r = subprocess.run(['wsl', '-d', 'Ubuntu', '--', 'bash', wslp(sh), wslp(exp)], capture_output=True, encoding='utf-8', errors='replace', timeout=3 * 3600, env=dict(os.environ, PYTHONUTF8='1'))
            log(name, 'tflite export output tail:', ((r.stdout or '') + (r.stderr or ''))[-1200:])
            tfl = [f for f in os.listdir(exp) if f.endswith('.tflite')]; info['tflite_files'] = tfl; info['tflite'] = bool(tfl)
            if tfl:
                vs = os.path.join(os.path.dirname(os.path.abspath(__file__)), 'validate_tflite.py')
                r = subprocess.run(['wsl', '-d', 'Ubuntu', '--', 'bash', '-lc', f'~/atlix-tflite/bin/python {wslp(vs)} {wslp(os.path.join(exp, tfl[0]))} {wslp(chk)}'],
                                   capture_output=True, encoding='utf-8', errors='replace', timeout=3600, env=dict(os.environ, PYTHONUTF8='1'))
                info['tflite_validation'] = jload(os.path.join(chk, 'tflite_result.json')); log(name, 'tflite validation', info['tflite_validation'], ((r.stderr or '')[-600:] if not info['tflite_validation'] else ''))
        except Exception as e: log(name, 'TFLite export failed:', repr(e)); info['tflite_error'] = repr(e)
        prm = write_geo_asset(exp, name)
        sizes = {f: round(os.path.getsize(os.path.join(exp, f)) / 1e6, 2) for f in sorted(os.listdir(exp)) if not f.endswith('.json') and not f.endswith('.md')}
        info['sizes_mb'] = sizes; info['params_m'] = round(sum(p.numel() for p in m.parameters()) / 1e6, 2); jsave(os.path.join(exp, 'export_info.json'), info)
        res = jload(os.path.join(W2, f'results_{name}.json'), {})
        tv = info.get('tflite_validation') or {}
        res['export'] = {'sizes_mb': sizes, 'params_m': info['params_m'], 'onnx_cpu_latency_ms_4threads': info.get('onnx_cpu_latency_ms_4threads'),
                         'tflite_cpu_latency_ms_4threads': tv.get('latency_ms_median_4threads'), 'tflite_top1_agreement_vs_pt': tv.get('top1_agreement'),
                         'latency_note': 'desktop CPU (i7-14700F; ONNX Runtime on Windows, TFLite XNNPACK in WSL), batch 1, median of 50 runs; phone numbers will be higher'}
        jsave(os.path.join(exp, 'results.json'), res)
        g = res.get('geo_prior', {}).get(name, {})
        open(os.path.join(exp, 'README.md'), 'w', encoding='utf-8').write(f"""# Atlix student model export (v2 {name})

Student: timm `{STUDENTS[name]}` (MobileNetV4 conv-{name}), {IMG} px input, distilled from the fine-tuned BioCLIP 2 teacher (cached teacher views, KD + hard-label CE). One network, three tasks.

Files
- `atlix_student.onnx` - ONNX (opset 17), NCHW float32 [1,3,{IMG},{IMG}]
- {', '.join('`' + f + '`' for f in info.get('tflite_files', [])) or 'TFLite: not produced (see export_info.json)'} - TFLite float16 weights (litert-torch, NCHW input [1,3,{IMG},{IMG}])
- `atlix_student.pt` - PyTorch state_dict (`timm.create_model('{STUDENTS[name]}', pretrained=False, num_classes={C})`)
- `atlix_classes.json` - class lists and per-category offsets (the model has ONE output vector)
- `atlix_geo_prior.bin` + `atlix_geo_prior.json` - per-species location prior (2-degree grid)
- `results.json` - test/audit accuracy (same format as v1, plus v1 baseline, location prior, size and latency)

Input: RGB, resize shorter side to {IMG} (bicubic), centre-crop {IMG}x{IMG}, scale 0..1, normalise mean {[round(float(v), 4) for v in mean]} std {[round(float(v), 4) for v in std]}.

Output: logits `[1, {C}]`. Take the slice `offset .. offset+length` for the user's mode (animal / track / scat) from `atlix_classes.json`, softmax that slice only.

Location prior (optional, when the photo has a location): cell = floor((lat+90)/{GEO_DEG})*{NLON} + floor((lng+180)/{GEO_DEG}). For the category, read the cell's entries (class, count) from the bin
(layout in atlix_geo_prior.json). For every class c in the slice: prior_c = (count_c + alpha*global_prior_c) / (cell_total + alpha), where cell_total is the sum of the cell's counts.
Final score_c = log_softmax(logits slice)_c + w * log(prior_c), with alpha = {prm['alpha']} and w = {prm['w']} (tuned on validation). Rank by score; softmax(score) gives display probabilities.
No location: use the plain softmax. Test effect (rows with coordinates): {json.dumps({c: [v.get('top1'), g.get('test_coords_with', {}).get(c, {}).get('top1')] for c, v in g.get('test_coords_without', {}).items()})} (top-1 without, with).

Size/latency: {json.dumps(res['export'])}
""")
        log(name, 'export done', sizes); set_status(**{f'export_{name}': {'dir': exp, 'files': sorted(os.listdir(exp)), 'info': info}})
    mark_note = {n: jload(os.path.join(EXPORTS[n], 'export_info.json')) for n in EXPORTS}
    bad = [n for n, i in mark_note.items() if not (i and i.get('onnx') and i.get('tflite') and (i.get('tflite_validation') or {}).get('top1_agreement', 0) >= 0.99)]
    set_status(export_validation_ok={n: n not in bad for n in EXPORTS})
    if bad: log(f'WARNING: export incomplete or TFLite top-1 agreement below 99% for {bad} (see export_info.json); not retrying')

# ================================================================ main
def main():
    want = sys.argv[1:] or PHASES
    set_status(state='running')
    for ph in PHASES:
        if ph not in want: continue
        _cur[0] = ph
        if done(ph): log('skip (done)', ph); continue
        set_status(ph, 'running'); log('=== start', ph, '(tiny)' if TINY else ''); t0 = time.time()
        try:
            P.torch_mods(); globals()['phase_' + ph.split('_')[0]]()
            mark(ph); set_status(ph, 'done'); log('=== done', ph, f'{(time.time() - t0) / 60:.1f} min')
        except Exception:
            tb = traceback.format_exc(); log('FAILED', ph, tb); set_status(ph, 'failed', error=tb[-1500:]); set_status(state='failed'); return 1
    _cur[0] = 'pipeline_v2'
    st = jload(STATUS, {}); alld = all(st['phases'].get(p, {}).get('state') == 'done' for p in PHASES)
    set_status(state='done' if alld else 'partial')
    if alld: log('ALL V2 PHASES DONE')
    return 0 if alld or set(want) != set(PHASES) else 1

if __name__ == '__main__': sys.exit(main())
