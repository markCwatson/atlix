"""Verify the GPU env and cache BioCLIP 2. Usage: python check_env.py"""
import os, time
os.environ.setdefault('HF_HOME', r'D:\atlix-ml\hf-cache')
import torch, open_clip, timm
print('torch', torch.__version__, 'cuda', torch.version.cuda, 'available', torch.cuda.is_available())
print('gpu', torch.cuda.get_device_name(0), round(torch.cuda.get_device_properties(0).total_memory / 2**30, 1), 'GiB')
print('open_clip', open_clip.__version__, 'timm', timm.__version__)
t = time.time()
model, _, pre = open_clip.create_model_and_transforms('hf-hub:imageomics/bioclip-2')
model = model.cuda().eval(); tok = open_clip.get_tokenizer('hf-hub:imageomics/bioclip-2')
print('bioclip-2 loaded in', round(time.time() - t, 1), 's; params', round(sum(p.numel() for p in model.parameters()) / 1e6), 'M')
with torch.no_grad(), torch.autocast('cuda', dtype=torch.float16):
    x = torch.randn(32, 3, 224, 224, device='cuda'); torch.cuda.synchronize(); t = time.time()
    f = model.encode_image(x); torch.cuda.synchronize()
    txt = model.encode_text(tok(['a photo of Odocoileus virginianus.', 'a photo of Alces alces.']).cuda())
print('image batch 32 ->', tuple(f.shape), 'in', round(time.time() - t, 3), 's; text', tuple(txt.shape))
print('max GPU mem', round(torch.cuda.max_memory_allocated() / 2**30, 2), 'GiB')
print('OK')
