#!/bin/bash
# Run inside WSL Ubuntu: set up a Linux venv (once) and convert the student to TFLite. Usage: bash export_tflite_wsl.sh /mnt/d/atlix-ml/export
set -e
EXP="$1"; HERE="$(dirname "$(readlink -f "$0")")"; ENVD="$HOME/atlix-tflite"; export PATH="$HOME/.local/bin:$PATH"
command -v uv >/dev/null || curl -LsSf https://astral.sh/uv/install.sh | sh
[ -d "$ENVD" ] || uv venv --python 3.11 "$ENVD"
source "$ENVD/bin/activate"
python -c "import litert_torch" 2>/dev/null || python -c "import ai_edge_torch" 2>/dev/null || {
  uv pip install torch torchvision --index-url https://download.pytorch.org/whl/cpu
  uv pip install timm numpy litert-torch || uv pip install timm numpy ai-edge-torch
}
python "$HERE/export_tflite.py" "$EXP"
