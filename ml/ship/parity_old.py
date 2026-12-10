"""Compare an (inlined) TFLite on the old tflite_runtime against the original on the 200 export-check inputs. Usage: python parity_old.py new.tflite CHECK_DIR"""
import sys, os, json, numpy as np
from tflite_runtime.interpreter import Interpreter
import tflite_runtime
tfl, H = sys.argv[1:3]; X = np.load(os.path.join(H, 'inputs.npy')); P = np.load(os.path.join(H, 'pt_logits.npy')); meta = json.load(open(os.path.join(H, 'meta.json')))
it = Interpreter(model_path=tfl, num_threads=4); it.allocate_tensors(); i, o = it.get_input_details()[0], it.get_output_details()[0]
T = []
for x in X: it.set_tensor(i['index'], x[None]); it.invoke(); T.append(it.get_tensor(o['index'])[0].copy())
T = np.stack(T)
def top1(L):
    r = []
    for l, c in zip(L, meta['row_cat']):
        k = meta['cat_names'].index(c); a = meta['cats'][k]['offset']; b = a + meta['cats'][k]['length']; r.append(int(np.argmax(l[a:b])))
    return np.array(r)
print('runtime', tflite_runtime.__version__, 'input', list(i['shape']), 'n', len(X), 'top1 agreement vs PyTorch', float((top1(T) == top1(P)).mean()), 'max|diff|', float(np.abs(T - P).max()))
