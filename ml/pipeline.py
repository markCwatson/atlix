r"""Atlix ML overnight pipeline: download -> clean -> teacher -> soft labels -> student -> eval -> export.

Usage:  python pipeline.py [phase ...]        (default: all phases in order)
Env:    ATLIX_ROOT (default D:\atlix-ml)   ATLIX_TINY=1 -> tiny smoke test in ROOT\work_tiny (never touches real outputs)
Every phase is idempotent: finished phases leave work\state\<phase>.done and are skipped; long phases checkpoint and
resume. Overall status: logs\pipeline_status.json. Per-phase logs: logs\phase_<name>.log.
Phases: a_download b_clean c_teacher d_softlabels e_student f_eval g_export
"""
import os, sys, json, time, math, traceback, subprocess, random, zlib, shutil
ROOT = os.environ.get('ATLIX_ROOT', r'D:\atlix-ml'); TINY = os.environ.get('ATLIX_TINY') == '1'
DATA = os.path.join(ROOT, 'data'); LOGS = os.path.join(ROOT, 'logs')
WORK = os.path.join(ROOT, 'work_tiny' if TINY else 'work'); STATE = os.path.join(WORK, 'state')
EXPORT = os.path.join(WORK, 'export') if TINY else os.path.join(ROOT, 'export')
STATUS = os.path.join(WORK if TINY else LOGS, 'pipeline_status.json')
os.environ.setdefault('HF_HOME', os.path.join(ROOT, 'hf-cache'))
for d in (LOGS, WORK, STATE, EXPORT): os.makedirs(d, exist_ok=True)
import numpy as np, pandas as pd
C = None

PHASES = ['a_download', 'b_clean', 'c_teacher', 'd_softlabels', 'e_student', 'f_eval', 'g_export']
CATS = ['animal', 'track', 'scat']
MID = 'hf-hub:imageomics/bioclip-2'
CLIP_MEAN, CLIP_STD = (0.48145466, 0.4578275, 0.40821073), (0.26862954, 0.26130258, 0.27577711)
STUDENT = 'mobilenetv4_conv_medium.e500_r256_in1k'
IMG = 224
# ---- hyper-parameters (tiny mode shrinks the ones that matter for runtime) ----
CAP_TS_TRAIN, CAP_TS_EVAL = (1200, 400) if not TINY else (20, 10)   # track/scat photos per class kept (train / val+test)
MIN_TRAIN = {'animal': 20, 'track': 25, 'scat': 25} if not TINY else {'animal': 2, 'track': 2, 'scat': 2}
TRACE_KEEP = 0.35; DUP_COS = 0.97
STATIC_MAX_MIN = 80   # cap on the throttled all-rights-reserved download pass inside phase a
BATCH_FEAT = 128 if not TINY else 16
WORKERS = 16 if not TINY else 2
T_SAMPLES, T_BATCH, T_UNFREEZE = (300000, 64, 8) if not TINY else (64, 16, 2)
S_EPOCHS, S_BATCH = (8, 128) if not TINY else (1, 16)
KD_T, KD_ALPHA = 3.0, 0.7
VIEWS = 2
PRED_WORKERS = 6 if not TINY else 2   # eval/predict loader workers (each spawned worker commits ~2-3 GB on Windows)
CK_EVERY = 500 if not TINY else 2

# ------------------------------------------------------------------ logging / status
_cur = ['pipeline']
def log(*a):
    s = time.strftime('%Y-%m-%d %H:%M:%S ') + ' '.join(str(x) for x in a)
    print(s, flush=True)
    try:
        with open(os.path.join(LOGS if not TINY else WORK, f'phase_{_cur[0]}.log'), 'a', encoding='utf-8') as f: f.write(s + '\n')
    except OSError: pass

def jload(p, d=None): return json.load(open(p)) if os.path.exists(p) else d
def jsave(p, o):
    json.dump(o, open(p + '.tmp', 'w'), indent=1); os.replace(p + '.tmp', p)
def now(): return time.strftime('%Y-%m-%d %H:%M:%S')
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

# ------------------------------------------------------------------ torch helpers
def torch_mods():
    global torch, nn, F
    import torch, torch.nn as nn, torch.nn.functional as F
    return torch
def dev(): return 'cuda'

class RowDS:
    """items: list of (row_index, view). view -1 random aug, 0 center crop, >=1 deterministic aug seeded by (photo_id, view).
    Returns (uint8 CHW tensor, row_index, view)."""
    def __init__(self, paths, photo_ids, items):
        self.paths, self.pids, self.items = paths, photo_ids, items
        from torchvision import transforms as T
        self.center = T.Compose([T.Resize(IMG, interpolation=T.InterpolationMode.BICUBIC), T.CenterCrop(IMG)])
        self.aug = T.Compose([T.RandomResizedCrop(IMG, scale=(0.4, 1.0), interpolation=T.InterpolationMode.BICUBIC),
                              T.RandomHorizontalFlip(), T.ColorJitter(0.25, 0.25, 0.15, 0.02)])
    def __len__(self): return len(self.items)
    def __getitem__(self, k):
        i, v = int(self.items[k][0]), int(self.items[k][1])
        from PIL import Image
        try:
            im = Image.open(self.paths[i]); im = im.convert('RGB')
        except Exception:
            im = Image.new('RGB', (IMG, IMG), (124, 116, 104))
        if v == 0: im = self.center(im)
        else:
            if v > 0:
                import torch, random as _r
                s = zlib.crc32(f'{self.pids[i]}:{v}'.encode()); torch.manual_seed(s); _r.seed(s)
            im = self.aug(im)
        from torchvision.transforms import functional as TF
        return TF.pil_to_tensor(im), i, v

def loader(paths, pids, items, bs, shuffle=False, workers=None, timeout=0):
    import torch
    return torch.utils.data.DataLoader(RowDS(paths, pids, np.asarray(items, dtype=np.int64).reshape(-1, 2)), batch_size=bs, shuffle=shuffle, num_workers=WORKERS if workers is None else workers,
                                       pin_memory=True, persistent_workers=False, prefetch_factor=4 if (workers or WORKERS) > 0 else None, drop_last=False, timeout=timeout)

def norm_gpu(x, mean, std):
    import torch
    m = torch.tensor(mean, device=x.device).view(1, 3, 1, 1) * 255; s = torch.tensor(std, device=x.device).view(1, 3, 1, 1) * 255
    return (x.float() - m) / s

def load_bioclip(trainable_blocks=0):
    import open_clip, torch
    model, _, _ = open_clip.create_model_and_transforms(MID); tok = open_clip.get_tokenizer(MID)
    return model, tok

def make_seq(n, total, seed):
    """deterministic index sequence of length total made of shuffled epochs"""
    out, e = [], 0
    while len(out) < total:
        out += np.random.RandomState(seed + e).permutation(n).tolist(); e += 1
    return out[:total]

def sliced_ce(logits, cat, y, offs, ls=0.0):
    import torch, torch.nn.functional as F
    tot, n = 0.0, 0
    for k, c in enumerate(CATS):
        m = cat == k
        if m.any():
            a, b = offs[c]
            tot = tot + F.cross_entropy(logits[m][:, a:b].float(), y[m], label_smoothing=ls, reduction='sum'); n += int(m.sum())
    return tot / max(n, 1)

def topk_metrics(logits, cat, y, offs, ks=(1, 3)):
    """logits np [N,C], cat np [N], y np [N] -> per-category top-k and macro recall"""
    res = {}
    for k_i, c in enumerate(CATS):
        m = cat == k_i
        if not m.any(): continue
        a, b = offs[c]; L = logits[m][:, a:b]; yy = y[m]
        top = np.argsort(-L, 1)[:, :max(ks)]
        r = {'n': int(m.sum())}
        for k in ks: r[f'top{k}'] = round(float((top[:, :k] == yy[:, None]).any(1).mean()), 4)
        hit = top[:, 0] == yy
        cls = pd.Series(hit).groupby(yy).mean(); r['macro_top1'] = round(float(cls.mean()), 4); r['n_classes_seen'] = int(len(cls))
        res[c] = r
    return res

def score(res): return float(np.mean([v['top1'] for v in res.values()])) if res else 0.0

# ------------------------------------------------------------------ data accessors
def clean_df(): return pd.read_parquet(os.path.join(WORK, 'clean.parquet'))
def classes(): return jload(os.path.join(WORK, 'classes.json'))
def offsets(cl):
    o, a = {}, 0
    for c in CATS: o[c] = (a, a + len(cl[c])); a = o[c][1]
    return o, a

def save_atomic_torch(obj, p):
    import torch
    torch.save(obj, p + '.tmp'); os.replace(p + '.tmp', p)

# ================================================================== phase a: wait for downloads
def pid_alive(pid):
    import ctypes
    h = ctypes.windll.kernel32.OpenProcess(0x1000, False, pid)
    if not h: return False
    code = ctypes.c_ulong(); ctypes.windll.kernel32.GetExitCodeProcess(h, ctypes.byref(code)); ctypes.windll.kernel32.CloseHandle(h)
    return code.value == 259

def downloaders():
    out = []
    for f in os.listdir(LOGS):
        if f.startswith('download') and f.endswith('.pid'):
            try:
                p = int(open(os.path.join(LOGS, f)).read())
                if pid_alive(p): out.append(p)
            except Exception: pass
    return out

def count_missing():
    miss = {}
    for c in CATS:
        df = pd.read_csv(os.path.join(DATA, f'manifest_{c}.csv.gz'), usecols=['file'])
        miss[c] = [int(sum(not os.path.exists(os.path.join(DATA, f.replace('/', os.sep))) for f in df.file)), len(df)]
    return miss

def phase_a():
    for c in CATS:
        if not TINY and not os.path.exists(os.path.join(DATA, f'manifest_{c}.csv.gz')): raise RuntimeError(f'manifest_{c}.csv.gz missing in {DATA}')
    if TINY: log('tiny: skip waiting'); return
    deadline = time.time() + 5 * 3600
    while downloaders() and time.time() < deadline:
        st = jload(os.path.join(LOGS, 'download_status.json'), {}); st2 = jload(os.path.join(LOGS, 'download_status_animal.json'), {})
        log('downloaders running', downloaders(), 'main', st.get('done'), '/', st.get('total'), 'static_left', st.get('static_left'), '| animal', st2.get('done'), '/', st2.get('total'))
        progress(phase='a_download', main=st, animal=st2); time.sleep(120)
    if downloaders(): log('WARNING: downloader still running after 5 h; continuing with what is on disk'); return
    # finish whatever is left (e.g. the throttled all-rights-reserved animal photos), capped at STATIC_MAX_MIN minutes
    miss = count_missing(); log('missing after first downloaders', miss)
    if sum(v[0] for v in miss.values()):
        stop = os.path.join(DATA, 'STOP'); 
        if os.path.exists(stop): os.remove(stop)
        proc = subprocess.Popen([sys.executable, os.path.join(os.path.dirname(os.path.abspath(__file__)), 'download.py'), ROOT], env={**os.environ, 'STATIC_THREADS': str(max(1, int(os.environ.get('STATIC_THREADS') or 2)))})  # never 0 here: this pass exists for the static photos
        t0 = time.time()
        while proc.poll() is None and time.time() - t0 < STATIC_MAX_MIN * 60:
            st = jload(os.path.join(LOGS, 'download_status.json'), {}); log('retry/static pass:', st.get('done'), '/', st.get('total'), 'static_left', st.get('static_left'))
            progress(phase='a_download', main=st); time.sleep(120)
        if proc.poll() is None:
            log(f'time cap ({STATIC_MAX_MIN} min) reached: stopping downloader; remaining photos are skipped'); open(stop, 'w').write('x')
            try: proc.wait(900)
            except Exception: proc.kill()
            if os.path.exists(stop): os.remove(stop)
    log('final missing', count_missing())

# ================================================================== phase b: features, filter, dedupe, classes
TRACE_PROMPTS = {'track': ['a photo of animal footprints in mud', 'a photo of animal tracks in snow', 'a photo of animal tracks in sand', 'a photo of a footprint next to a ruler'],
                 'scat': ['a photo of animal scat on the ground', 'a photo of animal droppings', 'a photo of feces next to a ruler', 'a photo of dung']}
NON_TRACE = ['a photo of a live animal', 'a photo of a bird', 'a photo of a mammal', 'a photo of a dead animal', 'a photo of an animal in a tree',
             'a photo of a skull or bones', 'a photo of a landscape']

def phase_b():
    import torch
    from concurrent.futures import ThreadPoolExecutor
    cols = ['category', 'taxon_id', 'sci', 'common', 'obs_id', 'user_id', 'photo_id', 'photo_pos', 'file']
    have = [c for c in CATS if os.path.exists(os.path.join(DATA, f'manifest_{c}.csv.gz'))]
    df = pd.concat([pd.read_csv(os.path.join(DATA, f'manifest_{c}.csv.gz'), usecols=cols).assign(category=c) for c in have], ignore_index=True)
    df = df.drop_duplicates(['category', 'photo_id']); df['common'] = df['common'].fillna('')
    df['path'] = DATA + os.sep + df.file.str.replace('/', os.sep)
    with ThreadPoolExecutor(32) as ex: ok = list(ex.map(os.path.exists, df.path))
    log('manifest rows', len(df), 'on disk', int(sum(ok))); df = df[ok].copy()
    h = df.user_id.map(lambda u: zlib.crc32(str(u).encode()) % 10)   # observer-level split, identical for every category
    df['split'] = np.where(h == 0, 'test', np.where(h == 1, 'val', 'train'))
    rng = np.random.RandomState(0); df['rnd'] = rng.rand(len(df))
    if TINY:
        parts = []
        for c in CATS:
            d = df[df.category == c]; top = d.taxon_id.value_counts().index[:6]
            d = d[d.taxon_id.isin(top)].sort_values('rnd').groupby('taxon_id').head(24)
            d = d.assign(split=np.where(np.random.RandomState(1).rand(len(d)) < 0.7, 'train', np.where(np.random.RandomState(2).rand(len(d)) < 0.5, 'val', 'test'))); parts.append(d)
        df = pd.concat(parts)
    else:
        parts = [df[df.category == 'animal']]
        for c in ('track', 'scat'):
            d = df[df.category == c]
            parts.append(d[d.split == 'train'].sort_values(['photo_pos', 'rnd']).groupby('taxon_id').head(CAP_TS_TRAIN))
            parts.append(d[d.split != 'train'].sort_values('rnd').groupby('taxon_id').head(CAP_TS_EVAL))
        df = pd.concat(parts)
    df = df.sort_values(['category', 'taxon_id', 'photo_id']).reset_index(drop=True); N = len(df)
    log('rows to featurise', N, df.groupby(['category', 'split']).size().to_dict())
    # ---- features (resumable shards)
    SH = 16384; nsh = math.ceil(N / SH); pend = [k for k in range(nsh) if not os.path.exists(os.path.join(WORK, f'feats_{k:04d}.npy'))]
    model, tok = load_bioclip(); model = model.cuda().eval()
    if pend:
        items = [(i, 0) for k in pend for i in range(k * SH, min(N, (k + 1) * SH))]
        dl = loader(df.path.tolist(), df.photo_id.tolist(), items, BATCH_FEAT)
        buf, ci, t0, nb = [], 0, time.time(), 0; have = 0
        with torch.no_grad(), torch.autocast('cuda', dtype=torch.float16):
            for x, i, v in dl:
                f = model.visual(norm_gpu(x.cuda(non_blocking=True), CLIP_MEAN, CLIP_STD)); f = f / f.norm(dim=-1, keepdim=True)
                buf.append(f.float().cpu().numpy().astype(np.float16)); have += len(f); nb += 1
                while ci < len(pend):
                    k = pend[ci]; need = min(N, (k + 1) * SH) - k * SH
                    if have < need: break
                    allb = np.concatenate(buf); np.save(os.path.join(WORK, f'feats_{k:04d}.npy.tmp.npy'), allb[:need]); os.replace(os.path.join(WORK, f'feats_{k:04d}.npy.tmp.npy'), os.path.join(WORK, f'feats_{k:04d}.npy'))
                    buf = [allb[need:]] if len(allb) > need else []; have -= need; ci += 1
                if nb % 50 == 0:
                    r = nb * BATCH_FEAT / (time.time() - t0); left = len(items) - nb * BATCH_FEAT
                    log(f'features {nb * BATCH_FEAT}/{len(items)} {r:.0f} img/s eta {left / r / 60:.0f} min'); progress(phase='b_clean', step='features', done=nb * BATCH_FEAT, total=len(items), img_per_s=round(r))
    feats = np.concatenate([np.load(os.path.join(WORK, f'feats_{k:04d}.npy')) for k in range(nsh)]); assert len(feats) == N, (len(feats), N)
    # ---- zero-shot trace filter (track/scat only)
    def tfeat(prompts):
        with torch.no_grad(): e = model.encode_text(tok(prompts).cuda()).float(); return (e / e.norm(dim=-1, keepdim=True))
    keep = np.ones(N, bool); stats = {}
    Ft = torch.from_numpy(feats).cuda().float()
    for c in ('track', 'scat'):
        T = tfeat(TRACE_PROMPTS[c] + NON_TRACE); m = (df.category == c).values
        S = 100 * Ft[torch.from_numpy(np.where(m)[0]).cuda()] @ T.T; P = S.softmax(1); pt = P[:, :len(TRACE_PROMPTS[c])].sum(1).cpu().numpy()
        k = np.ones(m.sum(), bool) if TINY else pt >= TRACE_KEEP; keep[m] = k; stats[c] = dict(rows=int(m.sum()), kept_trace_like=int(k.sum()))
        log(c, 'trace-like kept', int(k.sum()), '/', int(m.sum()))
    # ---- near-duplicate removal within (category, observer, taxon)
    drop = np.zeros(N, bool)
    sub = df[keep]; gi = sub.groupby(['category', 'user_id', 'taxon_id']).indices; rows = sub.index.values
    for key, idx in gi.items():
        if len(idx) < 2: continue
        for s in range(0, len(idx), 6000):
            ii = rows[idx[s:s + 6000]]; f = Ft[torch.from_numpy(ii).cuda()]; sim = f @ f.T
            dup = torch.triu(sim > DUP_COS, 1).any(0).cpu().numpy(); drop[ii[dup]] = True
    log('near-duplicates dropped', int(drop.sum())); stats['dupes_dropped'] = int(drop.sum())
    df['feat_idx'] = np.arange(N); df = df[keep & ~drop].copy()
    # ---- class lists
    cl = {}; ys = {}
    for c in CATS:
        d = df[(df.category == c) & (df.split == 'train')]; cnt = d.groupby('taxon_id').size()
        ok = cnt[cnt >= MIN_TRAIN[c]].index; allc = df[df.category == c].drop_duplicates('taxon_id').set_index('taxon_id')
        lst = sorted(({'taxon_id': int(t), 'sci': allc.loc[t, 'sci'], 'common': allc.loc[t, 'common'], 'n_train': int(cnt[t])} for t in ok), key=lambda e: e['sci'])
        cl[c] = lst; ys[c] = {e['taxon_id']: j for j, e in enumerate(lst)}
        log(c, 'classes', len(lst), 'of', df[df.category == c].taxon_id.nunique(), 'species')
    df = df[[t in ys[c] for c, t in zip(df.category, df.taxon_id)]].copy()
    df['y'] = [ys[c][t] for c, t in zip(df.category, df.taxon_id)]; df['cat'] = df.category.map({c: i for i, c in enumerate(CATS)})
    df = df.drop(columns=['rnd', 'file']).reset_index(drop=True)
    df.to_parquet(os.path.join(WORK, 'clean.parquet')); np.save(os.path.join(WORK, 'feats_clean.npy'), feats[df.feat_idx.values])
    # ---- text embeddings for every class (zero-shot head init)
    tpl = {'animal': ['a photo of {sci}.', 'a photo of {common} ({sci}).'], 'track': ['a photo of {sci}.', 'a photo of the footprint tracks of {sci} ({common}).'],
           'scat': ['a photo of {sci}.', 'a photo of the scat (droppings) of {sci} ({common}).']}
    emb = []
    for c in CATS:
        for e in cl[c]:
            ee = tfeat([t.format(sci=e['sci'], common=e['common'] or e['sci']) for t in tpl[c]]).mean(0); emb.append((ee / ee.norm()).cpu().numpy())
    np.save(os.path.join(WORK, 'text_emb.npy'), np.stack(emb).astype(np.float32))
    jsave(os.path.join(WORK, 'classes.json'), cl)
    stats['final_rows'] = {f'{k[0]}/{k[1]}': int(v) for k, v in df.groupby(['category', 'split']).size().items()}
    stats['classes'] = {c: len(cl[c]) for c in CATS}; jsave(os.path.join(WORK, 'clean_stats.json'), stats); log('clean stats', stats)
    set_status(extra_clean=stats)

# ================================================================== teacher
class Teacher:
    pass

def build_teacher(W, ls, unfreeze=0, ckpt=None):
    import torch, torch.nn as nn, torch.nn.functional as F
    model, _ = load_bioclip(); vis = model.visual; del model
    class T(nn.Module):
        def __init__(s):
            super().__init__(); s.visual = vis; s.W = nn.Parameter(torch.as_tensor(W).float().clone()); s.ls = nn.Parameter(torch.as_tensor(float(ls)))
        def forward(s, x):
            f = s.visual(x).float(); f = f / f.norm(dim=-1, keepdim=True)
            return s.ls.exp() * f @ F.normalize(s.W, dim=-1).T
    m = T()
    for p in m.visual.parameters(): p.requires_grad = False
    if unfreeze:
        for b in m.visual.transformer.resblocks[-unfreeze:]:
            for p in b.parameters(): p.requires_grad = True
        for p in m.visual.ln_post.parameters(): p.requires_grad = True
        m.visual.proj.requires_grad = True
    if ckpt:
        sd = ckpt['trainable']; missing = m.load_state_dict(sd, strict=False); assert not missing.unexpected_keys, missing.unexpected_keys
    return m.cuda()

def trainable_sd(m):
    names = {n for n, p in m.named_parameters() if p.requires_grad}
    return {k: v.detach().cpu() for k, v in m.state_dict().items() if k in names}

def predict(fwd, paths, mean, std, bs=128):
    """center-crop logits for a list of image paths"""
    import torch
    items = [(i, 0) for i in range(len(paths))]; out = np.zeros((len(paths), 0), np.float32); res = None
    dl = loader(paths, list(range(len(paths))), items, bs, workers=PRED_WORKERS, timeout=900)  # fewer workers: a 2nd 16-worker pool exhausted the Windows pagefile (WinError 1455) and hung
    with torch.no_grad(), torch.autocast('cuda', dtype=torch.bfloat16):
        for x, i, v in dl:
            lg = fwd(norm_gpu(x.cuda(non_blocking=True), mean, std)).float().cpu().numpy()
            if res is None: res = np.zeros((len(paths), lg.shape[1]), np.float32)
            res[i.numpy()] = lg
    return res

def split_arrays(df, name):
    d = df[df.split == name]; return d.index.values, d.cat.values, d.y.values

def phase_c():
    import torch, torch.nn.functional as F
    cl = classes(); offs, C = offsets(cl); df = clean_df(); Fe = np.load(os.path.join(WORK, 'feats_clean.npy')); Temb = np.load(os.path.join(WORK, 'text_emb.npy'))
    tr, trc, try_ = split_arrays(df, 'train'); va, vac, vay = split_arrays(df, 'val')
    # ---- c1: linear probe on cached BioCLIP 2 features, head initialised from text embeddings (= zero-shot)
    pp = os.path.join(WORK, 'probe.pt')
    if not os.path.exists(pp):
        g = torch.Generator().manual_seed(0)
        W = torch.nn.Parameter(torch.tensor(Temb).cuda()); ls = torch.nn.Parameter(torch.tensor(math.log(100.0)).cuda())
        X = torch.from_numpy(Fe).cuda().float(); cat = torch.from_numpy(df.cat.values).cuda(); y = torch.from_numpy(df.y.values).cuda()
        trt = torch.from_numpy(tr).cuda()
        def val_metrics():
            with torch.no_grad(): lg = (ls.exp() * X[torch.from_numpy(va).cuda()] @ F.normalize(W, dim=-1).T).cpu().numpy()
            return topk_metrics(lg, vac, vay, offs)
        zs = val_metrics(); log('probe: zero-shot val', zs); best = (score(zs), W.detach().clone(), ls.detach().clone(), 0)
        opt = torch.optim.AdamW([{'params': [W], 'lr': 2e-3}, {'params': [ls], 'lr': 5e-3}], weight_decay=1e-4); E = 15 if not TINY else 3
        sch = torch.optim.lr_scheduler.CosineAnnealingLR(opt, E * math.ceil(len(tr) / 2048))
        for ep in range(E):
            perm = trt[torch.randperm(len(trt), generator=g).cuda()]
            for s in range(0, len(perm), 2048):
                b = perm[s:s + 2048]; lg = ls.exp() * X[b] @ F.normalize(W, dim=-1).T
                loss = sliced_ce(lg, cat[b], y[b], offs, 0.1); opt.zero_grad(); loss.backward(); opt.step(); sch.step()
            m = val_metrics(); sc = score(m); log(f'probe ep {ep} loss {loss.item():.3f} val {m}')
            if sc > best[0]: best = (sc, W.detach().clone(), ls.detach().clone(), ep)
        torch.save({'W': best[1].cpu(), 'ls': best[2].cpu(), 'val': best[0], 'epoch': best[3]}, pp)
        jsave(os.path.join(WORK, 'probe.json'), {'zero_shot_val': zs, 'best_val_top1_mean': best[0], 'best_epoch': best[3]}); log('probe done', best[0], 'zero-shot', score(zs))
    pr = torch.load(pp)
    # ---- c2: partial fine-tune (last blocks + head) with AMP, resumable
    fin = os.path.join(WORK, 'teacher_final.pt')
    if os.path.exists(fin): return
    ck = os.path.join(WORK, 'teacher_ck.pt'); paths = df.path.tolist(); pids = df.photo_id.tolist()
    seq = np.array(make_seq(len(tr), T_SAMPLES, 1)); cat_t = torch.from_numpy(df.cat.values); y_t = torch.from_numpy(df.y.values)
    for bs in [T_BATCH, 32, 24, 16, 8]:
        try:
            model = build_teacher(pr['W'], pr['ls'], T_UNFREEZE); model.visual.eval()
            bb = [p for n, p in model.named_parameters() if p.requires_grad and n.startswith('visual')]; hd = [model.W, model.ls]
            opt = torch.optim.AdamW([{'params': bb, 'lr': 1e-5, 'weight_decay': 0.01}, {'params': hd, 'lr': 2e-4, 'weight_decay': 0.0}])
            base = [g['lr'] for g in opt.param_groups]; done_s = 0
            if os.path.exists(ck):
                c = torch.load(ck); model.load_state_dict(c['trainable'], strict=False); opt.load_state_dict(c['opt']); done_s = c['samples']; log('resumed teacher at', done_s)
            items = [(int(tr[j]), -1) for j in seq[done_s:]]; dl = loader(paths, pids, items, bs); t0 = time.time(); n0 = done_s; last_ck = done_s
            for x, i, v in dl:
                frac = done_s / T_SAMPLES; w = min(1.0, (done_s + 1) / (0.03 * T_SAMPLES)) * 0.5 * (1 + math.cos(math.pi * frac))
                for g, b0 in zip(opt.param_groups, base): g['lr'] = b0 * w
                x = norm_gpu(x.cuda(non_blocking=True), CLIP_MEAN, CLIP_STD); yy = y_t[i].cuda(); cc = cat_t[i].cuda()
                with torch.autocast('cuda', dtype=torch.bfloat16): lg = model(x)
                loss = sliced_ce(lg, cc, yy, offs, 0.1); opt.zero_grad(set_to_none=True); loss.backward()
                torch.nn.utils.clip_grad_norm_(bb + hd, 1.0); opt.step(); done_s += len(i)
                if (done_s // bs) % 20 == 0:
                    r = (done_s - n0) / (time.time() - t0); log(f'teacher {done_s}/{T_SAMPLES} loss {loss.item():.3f} {r:.0f} img/s eta {(T_SAMPLES - done_s) / r / 60:.0f} min bs {bs}')
                    progress(phase='c_teacher', step='finetune', done=done_s, total=T_SAMPLES, loss=round(loss.item(), 3), img_per_s=round(r))
                if done_s - last_ck >= CK_EVERY * bs: save_atomic_torch({'trainable': trainable_sd(model), 'opt': opt.state_dict(), 'samples': done_s}, ck); last_ck = done_s
            break
        except torch.cuda.OutOfMemoryError:
            log('CUDA OOM at batch', bs, '- retrying smaller'); import gc; model = opt = dl = None; gc.collect(); torch.cuda.empty_cache()
    else: raise RuntimeError('teacher: out of memory at every batch size')
    log('teacher fine-tune finished; evaluating on val vs linear probe')
    model.eval(); lg = predict(model, df.path.values[va].tolist(), CLIP_MEAN, CLIP_STD); ftm = topk_metrics(lg, vac, vay, offs); fs = score(ftm)
    prs = float(pr['val']); log('val top1 mean: finetuned', fs, 'probe', prs)
    if fs >= prs:
        save_atomic_torch({'trainable': trainable_sd(model), 'mode': 'finetune', 'val': ftm, 'unfreeze': T_UNFREEZE}, fin)
    else:  # fine-tune hurt on val: fall back to the probe head on the frozen backbone
        save_atomic_torch({'trainable': {'W': pr['W'], 'ls': pr['ls']}, 'mode': 'probe', 'val': prs, 'unfreeze': 0}, fin)
    jsave(os.path.join(WORK, 'teacher_val.json'), {'finetuned': ftm, 'finetuned_score': fs, 'probe_score': prs, 'chosen': 'finetune' if fs >= prs else 'probe'})

def load_teacher():
    import torch
    cl = classes(); offs, C = offsets(cl); pr = torch.load(os.path.join(WORK, 'probe.pt')); c = torch.load(os.path.join(WORK, 'teacher_final.pt'))
    m = build_teacher(pr['W'], pr['ls'], c.get('unfreeze', 0), c); return m.eval()

# ================================================================== phase d: teacher soft labels
def phase_d():
    import torch
    cl = classes(); offs, C = offsets(cl); df = clean_df(); tr = df.index[df.split == 'train'].values; Ntr = len(tr); Lmax = max(len(cl[c]) for c in CATS)
    SH = 16384; nsh = math.ceil(Ntr / SH); pend = [k for k in range(nsh) if not os.path.exists(os.path.join(WORK, f'soft_{k:04d}.npy'))]
    if not pend: return
    model = load_teacher(); paths = df.path.tolist(); pids = df.photo_id.tolist(); cat = df.cat.values; t0 = time.time(); ndone = 0
    for k in pend:
        rows = tr[k * SH:(k + 1) * SH]; items = [(int(i), v) for i in rows for v in range(VIEWS)]
        dl = loader(paths, pids, items, 128); out = np.zeros((len(rows), VIEWS, Lmax), np.float16); pos = {int(i): p for p, i in enumerate(rows)}
        with torch.no_grad(), torch.autocast('cuda', dtype=torch.bfloat16):
            for x, i, v in dl:
                lg = model(norm_gpu(x.cuda(non_blocking=True), CLIP_MEAN, CLIP_STD)).float().cpu().numpy()
                for j in range(len(i)):
                    a, b = offs[CATS[cat[int(i[j])]]]; out[pos[int(i[j])], int(v[j]), :b - a] = lg[j, a:b]
        np.save(os.path.join(WORK, f'soft_{k:04d}.npy.tmp.npy'), out); os.replace(os.path.join(WORK, f'soft_{k:04d}.npy.tmp.npy'), os.path.join(WORK, f'soft_{k:04d}.npy'))
        ndone += len(rows); r = ndone / (time.time() - t0); log(f'soft labels shard {k + 1}/{nsh} {r:.0f} rows/s ({VIEWS} views each)')
        progress(phase='d_softlabels', done_shards=k + 1, total_shards=nsh, rows_per_s=round(r))

# ================================================================== phase e: student
def build_student(C, pretrained=True):
    import timm
    m = timm.create_model(STUDENT, pretrained=pretrained, num_classes=C)
    cfg = timm.data.resolve_data_config({}, model=m); return m, cfg['mean'], cfg['std']

def phase_e():
    import torch, torch.nn.functional as F
    cl = classes(); offs, C = offsets(cl); df = clean_df(); tr = df.index[df.split == 'train'].values; Ntr = len(tr); Lmax = max(len(cl[c]) for c in CATS)
    fin = os.path.join(WORK, 'student_final.pt')
    if os.path.exists(fin): return
    soft = torch.from_numpy(np.concatenate([np.load(os.path.join(WORK, f'soft_{k:04d}.npy')) for k in range(math.ceil(Ntr / 16384))])); assert len(soft) == Ntr
    model, mean, std = build_student(C); model = model.cuda().to(memory_format=torch.channels_last)
    posmap = np.full(len(df), -1); posmap[tr] = np.arange(Ntr); posmap = torch.from_numpy(posmap)
    cat_t = torch.from_numpy(df.cat.values); y_t = torch.from_numpy(df.y.values); paths = df.path.tolist(); pids = df.photo_id.tolist()
    total = S_EPOCHS * Ntr; seq = np.array(make_seq(Ntr, total, 2)); epoch_of = np.arange(total) // Ntr
    views = (epoch_of + seq) % VIEWS
    opt = torch.optim.AdamW(model.parameters(), lr=1e-3, weight_decay=0.02); base = 1e-3; done_s = 0; best = -1.0
    ck = os.path.join(WORK, 'student_ck.pt'); va, vac, vay = split_arrays(df, 'val')
    if os.path.exists(ck):
        c = torch.load(ck); model.load_state_dict(c['model']); opt.load_state_dict(c['opt']); done_s = c['samples']; best = c['best']; log('resumed student at', done_s)
    bs = S_BATCH
    def evaluate():
        model.eval(); lg = predict(lambda x: model(x.contiguous(memory_format=torch.channels_last)), df.path.values[va].tolist(), mean, std); model.train()
        m = topk_metrics(lg, vac, vay, offs); return m, score(m)
    items = [(int(tr[seq[k]]), int(views[k])) for k in range(done_s, total)]
    dl = loader(paths, pids, items, bs, timeout=900); model.train(); t0 = time.time(); n0 = done_s; last_ck = done_s; spe = Ntr; last_ep = done_s // spe
    for x, i, v in dl:
        frac = done_s / total; w = min(1.0, (done_s + 1) / 300) * 0.5 * (1 + math.cos(math.pi * frac))
        for g in opt.param_groups: g['lr'] = base * w
        x = norm_gpu(x.cuda(non_blocking=True), mean, std).contiguous(memory_format=torch.channels_last)
        p = posmap[i]; cc = cat_t[i].cuda(); yy = y_t[i].cuda(); tl = soft[p, v].cuda().float()
        with torch.autocast('cuda', dtype=torch.bfloat16): lg = model(x)
        lg = lg.float(); loss = 0.0
        for k, c in enumerate(CATS):
            m = cc == k
            if m.any():
                a, b = offs[c]; s = lg[m][:, a:b]; t = tl[m][:, :b - a]
                kd = F.kl_div(F.log_softmax(s / KD_T, 1), F.softmax(t / KD_T, 1), reduction='sum') * KD_T * KD_T
                ce = F.cross_entropy(s, yy[m], reduction='sum'); loss = loss + KD_ALPHA * kd + (1 - KD_ALPHA) * ce
        loss = loss / len(i); opt.zero_grad(set_to_none=True); loss.backward(); torch.nn.utils.clip_grad_norm_(model.parameters(), 5.0); opt.step(); done_s += len(i)
        if (done_s // bs) % 50 == 0:
            r = (done_s - n0) / (time.time() - t0); log(f'student {done_s}/{total} ep {done_s / spe:.2f} loss {loss.item():.3f} {r:.0f} img/s eta {(total - done_s) / r / 60:.0f} min')
            progress(phase='e_student', done=done_s, total=total, loss=round(loss.item(), 3), img_per_s=round(r))
        if done_s - last_ck >= CK_EVERY * bs * 2 or done_s // spe > last_ep:
            if done_s // spe > last_ep:
                last_ep = done_s // spe; m, sc = evaluate(); log(f'student epoch {last_ep} val {m}')
                if sc > best: best = sc; save_atomic_torch(model.state_dict(), os.path.join(WORK, 'student_best.pt'))
            save_atomic_torch({'model': model.state_dict(), 'opt': opt.state_dict(), 'samples': done_s, 'best': best}, ck); last_ck = done_s
    m, sc = evaluate(); log('student final val', m)
    save_atomic_torch(model.state_dict(), fin); jsave(os.path.join(WORK, 'student_val.json'), {'final': m, 'final_score': sc, 'best_epoch_score': best})

# ================================================================== phase f: evaluation
def phase_f():
    import torch
    cl = classes(); offs, C = offsets(cl); df = clean_df(); Fe = np.load(os.path.join(WORK, 'feats_clean.npy')); Temb = np.load(os.path.join(WORK, 'text_emb.npy'))
    te, tec, tey = split_arrays(df, 'test'); paths = df.path.values[te].tolist(); res = {'n_test_rows': int(len(te)), 'test': {}, 'audit': {}}
    res['test']['bioclip2_zeroshot'] = topk_metrics(100 * Fe[te].astype(np.float32) @ Temb.T, tec, tey, offs); log('zero-shot test', res['test']['bioclip2_zeroshot'])
    teacher = load_teacher(); res['teacher_mode'] = torch.load(os.path.join(WORK, 'teacher_final.pt')).get('mode')
    res['test']['teacher'] = topk_metrics(predict(teacher, paths, CLIP_MEAN, CLIP_STD), tec, tey, offs); log('teacher test', res['test']['teacher'])
    student, mean, std = build_student(C, pretrained=False); student.load_state_dict(torch.load(os.path.join(WORK, 'student_final.pt'))); student = student.cuda().eval().to(memory_format=torch.channels_last)
    sfwd = lambda x: student(x.contiguous(memory_format=torch.channels_last))
    res['test']['student'] = topk_metrics(predict(sfwd, paths, mean, std), tec, tey, offs); log('student test', res['test']['student'])
    # earlier audit sets (416 track / 269 scat fresh iNat photos not used for training)
    zs_head = None
    for kind, cat in (('footprint', 'track'), ('feces', 'scat')):
        mp = os.path.join(ROOT, 'audit', f'manifest_{kind}.json')
        if not os.path.exists(mp): continue
        man = json.load(open(mp)); sci2y = {e['sci']: j for j, e in enumerate(cl[cat])}
        sel = [m for m in man if m['sci'] in sci2y]; ap = [os.path.join(ROOT, 'audit', kind, os.path.basename(m['file'])) for m in sel]
        if not sel: continue
        ay = np.array([sci2y[m['sci']] for m in sel]); ac = np.full(len(sel), CATS.index(cat)); r = {'n_total': len(man), 'n_in_our_classes': len(sel)}
        if zs_head is None:
            pr = torch.load(os.path.join(WORK, 'probe.pt')); zs_head = build_teacher(torch.tensor(Temb), math.log(100.0))
        r['bioclip2_zeroshot'] = topk_metrics(predict(zs_head, ap, CLIP_MEAN, CLIP_STD), ac, ay, offs)
        r['teacher'] = topk_metrics(predict(teacher, ap, CLIP_MEAN, CLIP_STD), ac, ay, offs); r['student'] = topk_metrics(predict(sfwd, ap, mean, std), ac, ay, offs)
        res['audit'][cat] = r; log('audit', cat, r)
    res['note'] = ('test = held-out observers from the same iNaturalist pull (clean split). audit = the earlier 416/269 fresh photos, restricted to species in the new class lists. '
                   'Shipped Atlix models scored 9.4% (tracks) / 11.5% (scat) top-1 on the full audit sets.')
    jsave(os.path.join(WORK, 'results.json'), res)
    head = {c: {m: res['test'][m][c]['top1'] for m in res['test']} for c in CATS if c in res['test']['student']}
    set_status(headline_test_top1=head, results_file=os.path.join(WORK, 'results.json')); log('headline test top-1', head)

# ================================================================== phase g: export
def phase_g():
    import torch
    cl = classes(); offs, C = offsets(cl)
    student, mean, std = build_student(C, pretrained=False); student.load_state_dict(torch.load(os.path.join(WORK, 'student_final.pt'))); student.eval()
    shutil.copy(os.path.join(WORK, 'student_final.pt'), os.path.join(EXPORT, 'atlix_student.pt'))
    meta = {'model': STUDENT, 'input': {'size': IMG, 'layout': 'NCHW float32 (ONNX/PyTorch)', 'mean_rgb': list(mean), 'std_rgb': list(std), 'resize': 'shorter side to 224 (bicubic) then center-crop 224x224, RGB 0-1'},
            'output': 'single logits vector [1, %d]; apply softmax over ONE category slice only' % C, 'categories': {}}
    for c in CATS:
        a, b = offs[c]; meta['categories'][c] = {'offset': a, 'length': b - a, 'classes': cl[c]}
    jsave(os.path.join(EXPORT, 'atlix_classes.json'), meta)
    x = torch.randn(1, 3, IMG, IMG); onnx_p = os.path.join(EXPORT, 'atlix_student.onnx'); info = {'onnx': None, 'tflite': None}
    try:
        torch.onnx.export(student, x, onnx_p, input_names=['input'], output_names=['logits'], opset_version=17, dynamo=False)
        info['onnx'] = onnx_p; log('onnx written', os.path.getsize(onnx_p) / 1e6, 'MB')
        try:
            import onnxruntime as ort
            o = ort.InferenceSession(onnx_p).run(None, {'input': x.numpy()})[0]; d = float(np.abs(o - student(x).detach().numpy()).max()); info['onnx_max_abs_diff'] = d; log('onnx parity max abs diff', d)
        except ImportError: log('onnxruntime not installed: parity check skipped')
    except Exception as e: log('ONNX export failed:', repr(e)); info['onnx_error'] = repr(e)
    # TFLite via WSL (Linux) - best effort, never fails the pipeline
    try:
        sh = os.path.join(os.path.dirname(os.path.abspath(__file__)), 'export_tflite_wsl.sh')
        drive = ROOT[0].lower(); wsl = lambda p: '/mnt/' + drive + '/' + p[3:].replace('\\', '/')
        r = subprocess.run(['wsl', '-d', 'Ubuntu', '--', 'bash', wsl(sh), wsl(EXPORT)], capture_output=True, encoding='utf-8', errors='replace', timeout=3 * 3600, env=dict(os.environ, PYTHONUTF8='1'))
        log('tflite export output tail:', ((r.stdout or '') + (r.stderr or ''))[-1500:])
        for f in os.listdir(EXPORT):
            if f.endswith('.tflite'): info.setdefault('tflite_files', []).append(os.path.join(EXPORT, f))
        info['tflite'] = bool(info.get('tflite_files'))
    except Exception as e: log('TFLite export failed:', repr(e)); info['tflite_error'] = repr(e)
    jsave(os.path.join(EXPORT, 'export_info.json'), info)
    res = jload(os.path.join(WORK, 'results.json'), {})
    open(os.path.join(EXPORT, 'README.md'), 'w', encoding='utf-8').write(f"""# Atlix student model export

Student: timm `{STUDENT}` (MobileNetV4 conv-medium), distilled from a fine-tuned BioCLIP 2 teacher. One network, three tasks.

Files
- `atlix_student.onnx` - ONNX (opset 17), NCHW input. {'`' + '`, `'.join(os.path.basename(p) for p in info.get('tflite_files', [])) + '` - TFLite (see note)' if info.get('tflite_files') else 'TFLite: NOT produced (see export_info.json / logs/phase_g_export.log); convert atlix_student.onnx or atlix_student.pt yourself.'}
- `atlix_student.pt` - PyTorch state_dict (`timm.create_model('{STUDENT}', pretrained=False, num_classes={C})`)
- `atlix_classes.json` - class lists, per-category offsets (the model has ONE output vector)

Input: RGB image, resize shorter side to {IMG} (bicubic) then centre-crop {IMG}x{IMG}; scale to 0..1; normalise with mean {list(np.round(mean, 4))} std {list(np.round(std, 4))}. ONNX layout is NCHW float32 [1,3,{IMG},{IMG}]. A TFLite file made via onnx2tf is NHWC; one made via litert-torch keeps NCHW - check the input shape in the interpreter.

Output: logits `[1, {C}]`. The app knows which mode the user is in (animal photo / track / scat): take the slice `offset .. offset+length` for that category from `atlix_classes.json`, softmax it, rank. Do NOT softmax across categories.

Categories: {', '.join(f"{c} ({len(cl[c])} classes, offset {offs[c][0]})" for c in CATS)}.

Held-out test (observer split) top-1: see `results.json` next to the training work folder (`D:\\atlix-ml\\work\\results.json`). Headline: {json.dumps({c: res.get('test', {}).get('student', {}).get(c, {}).get('top1') for c in CATS})}
""")
    shutil.copy(os.path.join(WORK, 'results.json'), os.path.join(EXPORT, 'results.json')) if os.path.exists(os.path.join(WORK, 'results.json')) else None
    set_status(export_dir=EXPORT, export_files=sorted(os.listdir(EXPORT)), export_info=info)

# ================================================================== main
def main():
    want = sys.argv[1:] or PHASES; failed_hard = False
    set_status(state='running')
    for ph in PHASES:
        if ph not in want: continue
        _cur[0] = ph
        if done(ph): log('skip (done)', ph); continue
        if failed_hard and ph not in ('f_eval', 'g_export'): continue
        set_status(ph, 'running'); log('=== start', ph); t0 = time.time()
        try:
            torch_mods(); globals()['phase_' + ph.split('_')[0]]()
            mark(ph); set_status(ph, 'done'); log('=== done', ph, f'{(time.time() - t0) / 60:.1f} min')
        except Exception as e:
            tb = traceback.format_exc(); log('FAILED', ph, tb); set_status(ph, 'failed', error=tb[-1500:])
            if ph in ('f_eval', 'g_export'): continue
            set_status(state='failed'); return 1
    _cur[0] = 'pipeline'
    st = jload(STATUS, {}); alld = all(st['phases'].get(p, {}).get('state') == 'done' for p in PHASES)
    set_status(state='done' if alld else 'failed')
    if alld: log('ALL PHASES DONE')
    return 0 if alld else 1

if __name__ == '__main__': sys.exit(main())
