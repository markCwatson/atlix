import sys, numpy as np
from tflite_runtime.interpreter import Interpreter, OpResolverType
for tfl in sys.argv[1:]:
    for name, kw in (('default (XNNPACK)', {}), ('no default delegates', {'experimental_op_resolver_type': OpResolverType.BUILTIN_WITHOUT_DEFAULT_DELEGATES})):
        try:
            it = Interpreter(model_path=tfl, **kw); it.allocate_tensors(); i, o = it.get_input_details()[0], it.get_output_details()[0]
            x = np.random.RandomState(0).randn(*i['shape']).astype(np.float32); it.set_tensor(i['index'], x); it.invoke(); print(tfl.split('/')[-1], name, 'OK', it.get_tensor(o['index'])[0, :3])
        except Exception as e: print(tfl.split('/')[-1], name, 'FAIL', repr(e)[:150])
