"""Validate a TFLite student against PyTorch reference logits (runs in WSL ~/atlix-tflite).
Usage: python validate_tflite.py model.tflite CHECK_DIR   (CHECK_DIR has inputs.npy, pt_logits.npy, meta.json; writes tflite_result.json)"""
import os, sys, json, time, numpy as np
from ai_edge_litert.interpreter import Interpreter
tfl, H = sys.argv[1], sys.argv[2]
meta = json.load(open(os.path.join(H, 'meta.json'))); X = np.load(os.path.join(H, 'inputs.npy')); P = np.load(os.path.join(H, 'pt_logits.npy'))
it = Interpreter(model_path=tfl, num_threads=4); it.allocate_tensors(); i = it.get_input_details()[0]; o = it.get_output_details()[0]
nhwc = list(i['shape'])[-1] == 3
def run(x):
    it.set_tensor(i['index'], (x.transpose(1, 2, 0) if nhwc else x)[None].astype(np.float32)); it.invoke(); return it.get_tensor(o['index'])[0].copy()
T = np.stack([run(x) for x in X])
lat = []
for _ in range(50): t0 = time.perf_counter(); run(X[0]); lat.append((time.perf_counter() - t0) * 1e3)
def top1(L):
    out = []
    for r, c in zip(L, meta['row_cat']):
        k = meta['cat_names'].index(c); a = meta['cats'][k]['offset']; b = a + meta['cats'][k]['length']; out.append(int(np.argmax(r[a:b])))
    return np.array(out)
tp, tt = top1(P), top1(T); y = np.array(meta['y']); rc = np.array(meta['row_cat'])
res = dict(n=len(X), input_shape=[int(v) for v in i['shape']], output_shape=[int(v) for v in o['shape']], expected_output_len=meta['C'], shape_ok=bool(T.shape[1] == meta['C']),
           max_abs_diff=float(np.abs(T - P).max()), mean_abs_diff=float(np.abs(T - P).mean()), top1_agreement=float((tp == tt).mean()),
           per_cat_agreement={c: float((tp[rc == c] == tt[rc == c]).mean()) for c in meta['cat_names']}, top1_acc_pt=float((tp == y).mean()), top1_acc_tflite=float((tt == y).mean()),
           latency_ms_median_4threads=round(float(np.median(lat)), 2), file_mb=round(os.path.getsize(tfl) / 1e6, 2))
print(json.dumps(res)); json.dump(res, open(os.path.join(H, 'tflite_result.json'), 'w'), indent=1)
