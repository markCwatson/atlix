#!/bin/bash
# Check that the TFLite file runs on TF Lite 2.12 (the TensorFlowLiteC version in the iOS app) and print its ops.
set -e
export PATH="$HOME/.local/bin:$PATH"; E="$HOME/tfl212"
[ -d "$E" ] || uv venv --python 3.10 "$E"
source "$E/bin/activate"
python -c "import tflite_runtime" 2>/dev/null || uv pip install "tflite-runtime==2.12.*" "numpy<2" >/dev/null 2>&1 || uv pip install "tflite-runtime==2.13.*" "numpy<2"
python -c "import tflite_runtime; print('tflite_runtime', tflite_runtime.__version__)"
python "$(dirname "$0")/inspect_tfl.py" "$1"
