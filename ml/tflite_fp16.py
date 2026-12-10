"""Weight-only float16 casting of a TFLite model (smaller file, like the app's other *_float16.tflite), in WSL.
Usage: python tflite_fp16.py in.tflite out.tflite"""
import sys
from ai_edge_quantizer import quantizer, qtyping, recipe
src, dst = sys.argv[1:3]
qt = quantizer.Quantizer(src)
qt.update_quantization_recipe(
    regex='.*', operation_name=qtyping.TFLOperationName.ALL_SUPPORTED, algorithm_key=recipe.AlgorithmName.FLOAT_CASTING,
    op_config=qtyping.OpQuantizationConfig(
        weight_tensor_config=qtyping.TensorQuantizationConfig(num_bits=16, dtype=qtyping.TensorDataType.FLOAT),
        compute_precision=qtyping.ComputePrecision.FLOAT, explicit_dequantize=True))
qt.quantize().export_model(dst, overwrite=True)
print('wrote', dst)
