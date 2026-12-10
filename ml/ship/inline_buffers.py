"""Re-serialise a TFLite model so every constant buffer is stored inline (no buffer offset/size fields).
Older runtimes (TF Lite 2.12/2.13, as bundled in the iOS app via TensorFlowLiteC 2.12) ignore out-of-flatbuffer buffers and fail with 'Input tensor N lacks data'.
Usage: python inline_buffers.py in.tflite out.tflite   (runs in WSL ~/atlix-tflite, which has tensorflow)"""
import sys
from ai_edge_litert import schema_py_generated as sch
import flatbuffers
src, dst = sys.argv[1:3]
raw = bytearray(open(src, 'rb').read())
m = sch.ModelT.InitFromObj(sch.Model.GetRootAsModel(raw, 0))
n_off = 0
for b in m.buffers:
    off = getattr(b, 'offset', 0) or 0; size = getattr(b, 'size', 0) or 0
    if off > 1:
        b.data = bytes(raw[off:off + size]); b.offset = 0; b.size = 0; n_off += 1
print('buffers', len(m.buffers), 'moved inline', n_off, 'min version metadata', [ (md.name.decode() if isinstance(md.name, bytes) else md.name) for md in (m.metadata or [])])
bld = flatbuffers.Builder(1024 * 1024); bld.Finish(m.Pack(bld), file_identifier=b'TFL3')
open(dst, 'wb').write(bld.Output()); print('wrote', dst, len(bld.Output()))
