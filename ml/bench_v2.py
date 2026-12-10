"""Quick throughput check for the v2 run (uses only cache shard 0). Usage: python bench_v2.py"""
import os, sys, time, numpy as np
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import pipeline_v2 as V, torch, torch.nn.functional as F
if __name__ == '__main__':
    df = V.rows_df(); pids = df.photo_id.tolist(); rows = np.arange(min(8192, len(df)))
    cl, offs, C = V.cls_offs()
    for name in ('small', 'medium'):
        m, mean, std = V.build_student(name, C); m = m.cuda().to(memory_format=torch.channels_last); opt = torch.optim.AdamW(m.parameters(), 1e-3)
        ds = V.TrainDS(rows, pids, 0, len(rows), V.IMG); dl = torch.utils.data.DataLoader(ds, batch_size=128, num_workers=V.TRAIN_WORKERS, prefetch_factor=4, pin_memory=True)
        n = 0; t0 = None
        for k, (x, p, v) in enumerate(dl):
            if k == 5: torch.cuda.synchronize(); t0 = time.time(); n = 0
            x = V.P.norm_gpu(x.cuda(non_blocking=True), mean, std).contiguous(memory_format=torch.channels_last)
            with torch.autocast('cuda', dtype=torch.bfloat16): lg = m(x)
            loss = lg.float().logsumexp(1).mean(); opt.zero_grad(); loss.backward(); opt.step(); n += len(p)
            if k == 45: break
        torch.cuda.synchronize(); print(name, 'train img/s', round(n / (time.time() - t0)), 'max mem GB', round(torch.cuda.max_memory_allocated() / 1e9, 1), flush=True)
        # GPU-only speed (no loader)
        xb = torch.randn(128, 3, V.IMG, V.IMG, device='cuda').contiguous(memory_format=torch.channels_last); torch.cuda.synchronize(); t0 = time.time()
        for _ in range(20):
            with torch.autocast('cuda', dtype=torch.bfloat16): lg = m(xb)
            loss = lg.float().logsumexp(1).mean(); opt.zero_grad(); loss.backward(); opt.step()
        torch.cuda.synchronize(); print(name, 'gpu-only img/s', round(20 * 128 / (time.time() - t0)), flush=True); del m, opt, dl; torch.cuda.empty_cache()
    t = V.P.load_teacher(); t0 = time.time(); n = 0
    for x, sl in V.thread_batches(rows[:2560], pids, np.full(2560, 1), V.IMG, 128):
        with torch.no_grad(), torch.autocast('cuda', dtype=torch.bfloat16):
            lg = t(F.interpolate(V.P.norm_gpu(x.cuda(), V.P.CLIP_MEAN, V.P.CLIP_STD), size=(224, 224), mode='bicubic', antialias=True)); n += len(x)
    torch.cuda.synchronize(); print('teacher img/s', round(n / (time.time() - t0)), flush=True)
