import sys, collections
tfl = sys.argv[1]
try:
    from tflite_runtime.interpreter import Interpreter; src = 'tflite_runtime'
except ImportError:
    from ai_edge_litert.interpreter import Interpreter; src = 'ai_edge_litert'
it = Interpreter(model_path=tfl); it.allocate_tensors()
i, o = it.get_input_details()[0], it.get_output_details()[0]
print('runtime', src, 'input', list(i['shape']), i['dtype'].__name__, 'output', list(o['shape']))
print('ops', dict(collections.Counter(d['op_name'] for d in it._get_ops_details())))
import numpy as np
x = np.random.RandomState(0).randn(*i['shape']).astype(np.float32); it.set_tensor(i['index'], x); it.invoke(); print('invoke ok, out[:3]', it.get_tensor(o['index'])[0, :3])
b = open(tfl, 'rb').read(); k = b.find(b'min_runtime_version'); print('min_runtime_version marker at', k)
