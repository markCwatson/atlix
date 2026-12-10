"""Convert the student (PyTorch) to TFLite. Runs inside WSL Ubuntu (Linux), see export_tflite_wsl.sh.
Usage: python export_tflite.py EXPORT_DIR    (reads atlix_student.pt + atlix_classes.json, writes atlix_student_fp32.tflite and _float16.tflite)"""
import sys, json, os, numpy as np, torch, timm
exp = sys.argv[1]; meta = json.load(open(os.path.join(exp, 'atlix_classes.json')))
C = sum(v['length'] for v in meta['categories'].values())
m = timm.create_model(meta['model'], pretrained=False, num_classes=C)
m.load_state_dict(torch.load(os.path.join(exp, 'atlix_student.pt'), map_location='cpu')); m.eval()
S = int(meta['input']['size']); x = torch.randn(1, 3, S, S)
try: import litert_torch as et
except ImportError: import ai_edge_torch as et
ref = m(x).detach().numpy()
edge = et.convert(m, (x,)); p32 = os.path.join(exp, 'atlix_student_fp32.tflite'); edge.export(p32); print('wrote', p32, os.path.getsize(p32) / 1e6, 'MB')
def parity(path):
    try:
        from ai_edge_litert.interpreter import Interpreter
    except ImportError:
        from tensorflow.lite.python.interpreter import Interpreter
    it = Interpreter(model_path=path); it.allocate_tensors(); i = it.get_input_details()[0]; o = it.get_output_details()[0]
    xi = x.numpy() if list(i['shape']) == [1, 3, S, S] else x.numpy().transpose(0, 2, 3, 1)
    it.set_tensor(i['index'], xi.astype(np.float32)); it.invoke(); out = it.get_tensor(o['index'])
    print(os.path.basename(path), 'input shape', list(i['shape']), 'max abs diff vs torch', float(np.abs(out - ref).max()), 'top1 match', int(out.argmax() == ref.argmax()))
parity(p32)
import subprocess
p16 = os.path.join(exp, 'atlix_student_float16.tflite')
try:
    subprocess.run([sys.executable, os.path.join(os.path.dirname(os.path.abspath(__file__)), 'tflite_fp16.py'), p32, p16], check=True)
    print('wrote', p16, os.path.getsize(p16) / 1e6, 'MB'); parity(p16)
    os.remove(p32)   # keep only the float16 file (the app's other models are float16); fp32 can be rebuilt
except Exception as e:
    print('float16 variant failed, keeping fp32:', repr(e))
    if os.path.exists(p16): os.remove(p16)
