"""Throughput / memory probe at real batch sizes using the tiny work folder (run with ATLIX_TINY=1)."""
import os, sys, time, math
os.environ['ATLIX_TINY'] = '1'
import pipeline as P, torch, numpy as np
if __name__ == '__main__':
    P.torch_mods(); cl = P.classes(); offs, C = P.offsets(cl); df = P.clean_df(); pr = torch.load(os.path.join(P.WORK, 'probe.pt'))
    paths = df.path.tolist(); pids = df.photo_id.tolist(); n = len(df)
    for bs in (48, 64):
        m = P.build_teacher(pr['W'], pr['ls'], 4); m.visual.eval(); ps = [p for p in m.parameters() if p.requires_grad]; opt = torch.optim.AdamW(ps, 1e-6)
        items = [(i % n, -1) for i in range(bs * 40)]; dl = P.loader(paths, pids, items, bs); torch.cuda.reset_peak_memory_stats(); t0 = None; k = 0
        for x, i, v in dl:
            if k == 5: torch.cuda.synchronize(); t0 = time.time()
            with torch.autocast('cuda', dtype=torch.bfloat16): lg = m(P.norm_gpu(x.cuda(), P.CLIP_MEAN, P.CLIP_STD))
            loss = lg.float().logsumexp(1).mean(); opt.zero_grad(); loss.backward(); opt.step(); k += 1
        torch.cuda.synchronize(); print('teacher bs', bs, 'img/s', round((k - 5) * bs / (time.time() - t0)), 'peak GB', round(torch.cuda.max_memory_allocated() / 2**30, 2), flush=True)
        del m, opt; torch.cuda.empty_cache()
    s, mean, std = P.build_student(C); s = s.cuda().to(memory_format=torch.channels_last); opt = torch.optim.AdamW(s.parameters(), 1e-5); bs = 128
    items = [(i % n, 1) for i in range(bs * 60)]; dl = P.loader(paths, pids, items, bs); torch.cuda.reset_peak_memory_stats(); k = 0
    for x, i, v in dl:
        if k == 5: torch.cuda.synchronize(); t0 = time.time()
        with torch.autocast('cuda', dtype=torch.bfloat16): lg = s(P.norm_gpu(x.cuda(), mean, std).contiguous(memory_format=torch.channels_last))
        loss = lg.float().logsumexp(1).mean(); opt.zero_grad(); loss.backward(); opt.step(); k += 1
    torch.cuda.synchronize(); print('student bs', bs, 'img/s', round((k - 5) * bs / (time.time() - t0)), 'peak GB', round(torch.cuda.max_memory_allocated() / 2**30, 2), flush=True)
    # inference throughput for feature extraction / soft labels
    m = P.build_teacher(pr['W'], pr['ls'], 0).eval(); items = [(i % n, 0) for i in range(128 * 30)]; dl = P.loader(paths, pids, items, 128); k = 0
    with torch.no_grad(), torch.autocast('cuda', dtype=torch.float16):
        for x, i, v in dl:
            if k == 3: torch.cuda.synchronize(); t0 = time.time()
            m(P.norm_gpu(x.cuda(), P.CLIP_MEAN, P.CLIP_STD)); k += 1
    torch.cuda.synchronize(); print('teacher inference img/s', round((k - 3) * 128 / (time.time() - t0)), flush=True)
