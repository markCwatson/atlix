"""Diagnostics for the v2 small-student collapse. Usage: python diag_v2.py align|loss|overfit [lr]"""
import os, sys, time, json, numpy as np
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import pipeline_v2 as V, torch, torch.nn.functional as F
P = V.P; CATS = V.CATS
def load_tk():
    df = V.rows_df(); tr = df.index[df.split == 'train'].values; Ntr = len(tr)
    tk = [np.load(os.path.join(V.W2, f'tk_{k:04d}.npz')) for k in range(-(-Ntr // 16384))]
    return df, tr, torch.from_numpy(np.concatenate([z['idx'] for z in tk]).astype(np.int64)), torch.from_numpy(np.concatenate([z['val'] for z in tk]))
class DS(V.TrainDS):
    sel = None; pids = None
    def __getitem__(self, k):
        import torch as T
        g = self.start + k; j = g % len(self.tr); r = int(self.tr[j])
        if self.c is None: self.c = V.Cache()
        return T.from_numpy(self.c.img(r, self.pids[r], 0, self.size)).permute(2, 0, 1), int(self.sel[j]), 0

if __name__ == '__main__':
    mode = sys.argv[1]; P.torch_mods(); cl, offs, C = V.cls_offs(); df, tr, TI, TV = load_tk(); pids = df.photo_id.tolist()
    print('cache dir', V.CACHE, 'Ntr', len(tr), 'TI', tuple(TI.shape), 'TV', tuple(TV.shape), flush=True)
    if mode == 'align':
        rs = np.random.RandomState(5); pos = rs.choice(len(tr), 600, replace=False); vw = rs.randint(0, V.NVIEWS, 600)
        t = P.load_teacher(); c = V.Cache(); res = {'top1_match': [], 'val_diff': [], 'teacher_vs_label': [], 'cached_vs_label': [], 'cat': []}
        for s in range(0, 600, 100):
            ps, vs = pos[s:s + 100], vw[s:s + 100]
            X = torch.from_numpy(np.stack([c.img(int(tr[p]), pids[int(tr[p])], int(v), V.IMG) for p, v in zip(ps, vs)])).permute(0, 3, 1, 2)
            with torch.no_grad(), torch.autocast('cuda', dtype=torch.bfloat16):
                lg = t(F.interpolate(P.norm_gpu(X.cuda(), P.CLIP_MEAN, P.CLIP_STD), size=(224, 224), mode='bicubic', antialias=True)).float().cpu()
            for j, (p, v) in enumerate(zip(ps, vs)):
                r = int(tr[p]); k = int(df.cat.values[r]); a, b = offs[CATS[k]]; l = lg[j, a:b]; y = int(df.y.values[r])
                res['top1_match'].append(int(l.argmax()) == int(TI[p, v, 0])); res['val_diff'].append(abs(float(l.max()) - float(TV[p, v, 0])))
                res['teacher_vs_label'].append(int(l.argmax()) == y); res['cached_vs_label'].append(int(TI[p, v, 0]) == y); res['cat'].append(k)
        cat = np.array(res['cat'])
        for k, n in enumerate(CATS):
            m = cat == k; print(n, 'n', int(m.sum()), 'live-teacher top1 == cached top1:', np.mean(np.array(res['top1_match'])[m]).round(3), '| mean |logit diff|', np.mean(np.array(res['val_diff'])[m]).round(3),
                  '| live teacher == label', np.mean(np.array(res['teacher_vs_label'])[m]).round(3), '| cached top1 == label', np.mean(np.array(res['cached_vs_label'])[m]).round(3))
        # padded entries / index ranges
        for k, n in enumerate(CATS):
            rows = np.where(df.cat.values[tr] == k)[0][:2000]; L = offs[n][1] - offs[n][0]; ti = TI[rows]; tv = TV[rows].float()
            print(n, 'slice len', L, 'max cached idx', int(ti.max()), 'valid-entries/row', float((tv > -1e3).sum(2).float().mean()), 'teacher soft-target top1 prob @T=2', float(F.softmax(tv / 2, -1).max(-1).values.mean()))
    if mode == 'loss':
        rs = np.random.RandomState(1); pos = rs.choice(len(tr), 512, replace=False); vw = rs.randint(0, V.NVIEWS, 512)
        r = tr[pos]; cc = torch.from_numpy(df.cat.values[r]).cuda(); yy = torch.from_numpy(df.y.values[r]).cuda(); ti = TI[pos, vw].cuda(); tv = TV[pos, vw].cuda().float()
        # student logits = teacher top-k scattered into the full space (rest very low): KL should be ~0, and rise when perturbed
        lg = torch.full((512, C), -30.0, device='cuda')
        for k, n in enumerate(CATS):
            m = cc == k; a, b = offs[n]; sub = torch.full((int(m.sum()), b - a), -30.0, device='cuda'); sub.scatter_(1, ti[m], tv[m]); lg[m, a:b] = sub
        for name, l in (('student = teacher', lg), ('student = teacher + N(0,1) noise', lg + torch.randn_like(lg)), ('student = zeros (uniform)', torch.zeros_like(lg))):
            tot, kd, ce = V.kd_ce_loss(l, cc, yy, ti, tv, True); print(f'{name:36s} total {tot.item():8.3f}  KL*T^2 {kd.item():8.3f}  CE {ce.item():7.3f}')
        uniform_ce = np.mean([np.log(offs[n][1] - offs[n][0]) for n in np.array(CATS)[cc.cpu().numpy()]]); print('uniform CE (ln classes)', round(float(uniform_ce), 3), '| T', V.KD_T, 'alpha', V.KD_ALPHA, 'LS', V.LS)
        # gradient check: one SGD step on the logits should reduce the loss
        l = torch.zeros_like(lg, requires_grad=True); tot = V.kd_ce_loss(l, cc, yy, ti, tv); tot.backward(); l2 = (l - 50 * l.grad).detach(); print('one grad step on logits: loss', round(tot.item(), 3), '->', round(V.kd_ce_loss(l2, cc, yy, ti, tv).item(), 3))
    if mode == 'overfit':
        lr = float(sys.argv[2]) if len(sys.argv) > 2 else V.LR['small']; name = sys.argv[3] if len(sys.argv) > 3 else 'small'; steps = int(sys.argv[4]) if len(sys.argv) > 4 else 400; N = 2048; bs = 128
        rs = np.random.RandomState(3); sel = np.sort(rs.choice(len(tr), N, replace=False)); sub_tr = tr[sel]
        torch.manual_seed(0); model, mean, std = V.build_student(name, C); model = model.cuda().to(memory_format=torch.channels_last)
        dec = [p for n, p in model.named_parameters() if p.ndim > 1]; nodec = [p for n, p in model.named_parameters() if p.ndim <= 1]
        opt = torch.optim.AdamW([{'params': dec, 'weight_decay': V.WD}, {'params': nodec, 'weight_decay': 0.0}], lr=lr)
        ds = DS(sub_tr, pids, 0, steps * bs, V.IMG); ds.sel = sel; dl = torch.utils.data.DataLoader(ds, batch_size=bs, shuffle=False, num_workers=6, pin_memory=True, prefetch_factor=4)
        cat_t = torch.from_numpy(df.cat.values.copy()); y_t = torch.from_numpy(df.y.values.copy()); model.train(); t0 = time.time(); n = 0
        for k, (x, p, v) in enumerate(dl):
            w = min(1.0, (k + 1) / 30); [pg.__setitem__('lr', lr * w) for pg in opt.param_groups]
            x = P.norm_gpu(x.cuda(), mean, std).contiguous(memory_format=torch.channels_last); r = torch.from_numpy(tr)[p]; cc = cat_t[r].cuda(); yy = y_t[r].cuda(); ti = TI[p, v].cuda(); tv = TV[p, v].cuda().float()
            with torch.autocast('cuda', dtype=torch.bfloat16): lg = model(x)
            tot, kd, ce = V.kd_ce_loss(lg.float(), cc, yy, ti, tv, True); opt.zero_grad(); tot.backward(); torch.nn.utils.clip_grad_norm_(model.parameters(), 5.0); opt.step(); n += len(p)
            if k % 40 == 0 or k == steps - 1: print(f'step {k} loss {tot.item():.3f} KL*T2 {kd.item():.3f} CE {ce.item():.3f} lr {lr * w:.1e} {n / (time.time() - t0):.0f} img/s', flush=True)
        model.eval(); X = V.predict_rows(lambda x: model(x.contiguous(memory_format=torch.channels_last)), sub_tr, pids, V.IMG, mean, std)
        cat = df.cat.values[sub_tr]; yv = df.y.values[sub_tr]; print('train-subset top-1 / top-3 (centre crop, 2048 imgs):', P.topk_metrics(X, cat, yv, offs))
