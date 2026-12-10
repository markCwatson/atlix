r"""Resumable concurrent photo downloader for the Atlix manifests.
- Reads data\manifest_{track,scat,animal}.csv.gz (whichever exist), first photo of every observation first.
- Skips files that already exist; writes to .part then renames, so a killed run never leaves half files.
- Open-data S3 photos (inaturalist-open-data): S3_THREADS parallel.
- static.inaturalist.org photos (all-rights-reserved): STATIC_THREADS, throttled to iNat's media guidance
  (<= 5 GB/hour, <= 24 GB/day) -- we use 4 GB/h.
- Retries with backoff; permanent failures (403/404) go to logs\download_failed.tsv.
- Progress every 30 s to logs\download.log and logs\download_status.json.
- Stop gracefully: create D:\atlix-ml\data\STOP. Restart: just run again (resumes).
Usage: python download.py D:\atlix-ml [track scat animal]   (categories default to all; a second run with
different categories can run alongside, e.g. `download.py D:\atlix-ml animal`)"""
import csv, gzip, json, os, sys, threading, time, queue, random
import requests
ROOT = sys.argv[1] if len(sys.argv) > 1 else r'D:\atlix-ml'
DATA, LOGS = os.path.join(ROOT, 'data'), os.path.join(ROOT, 'logs')
CATS = sys.argv[2:] or ['track', 'scat', 'animal']; TAG = '' if len(CATS) == 3 else '_' + '_'.join(CATS)
S3_THREADS, STATIC_THREADS, STATIC_BPS = 32, int(os.environ.get('STATIC_THREADS', 2)), 4e9 / 3600
os.makedirs(LOGS, exist_ok=True)
logf = open(os.path.join(LOGS, 'download.log'), 'a', encoding='utf-8')
def log(*a):
    s = time.strftime('%Y-%m-%d %H:%M:%S ') + ' '.join(map(str, a)); print(s, flush=True); logf.write(s + '\n'); logf.flush()

lock_p = os.path.join(LOGS, f'download{TAG}.pid')
if os.path.exists(lock_p):
    try:
        old = int(open(lock_p).read()); import ctypes
        h = ctypes.windll.kernel32.OpenProcess(0x1000, False, old) if os.name == 'nt' else None
        if h: ctypes.windll.kernel32.CloseHandle(h); log('another downloader is running, pid', old); sys.exit(1)
    except (ValueError, OSError): pass
open(lock_p, 'w').write(str(os.getpid()))

rows = []
for cat in CATS:
    p = os.path.join(DATA, f'manifest_{cat}.csv.gz')
    if os.path.exists(p):
        with gzip.open(p, 'rt', encoding='utf-8') as f: r = list(csv.DictReader(f))
        rows += r; log('manifest', cat, len(r))
rows.sort(key=lambda r: int(r['photo_pos']))
s3q, stq = queue.Queue(), queue.Queue()
have = 0
for r in rows:
    dst = os.path.join(DATA, r['file'].replace('/', os.sep))
    if os.path.exists(dst): have += 1; continue
    (stq if 'static.inaturalist.org' in r['url'] else s3q).put((r['url'], dst))
total = len(rows)
log(f'total {total} photos, already have {have}, todo s3={s3q.qsize()} static={stq.qsize()} static_threads={STATIC_THREADS}')
if stq.qsize() and STATIC_THREADS < 1: log('WARNING: STATIC_THREADS=0, the static (all-rights-reserved) photos will NOT be downloaded by this run')
st = dict(ok=0, bytes=0, fail=0, static_bytes=0); L = threading.Lock(); t0 = time.time()
failf = open(os.path.join(LOGS, 'download_failed.tsv'), 'a', encoding='utf-8')
stop = lambda: os.path.exists(os.path.join(DATA, 'STOP'))

def worker(q, static):
    s = requests.Session(); s.headers['User-Agent'] = 'atlix-ml-dataset/1.0 (personal research)'
    while not stop():
        try: url, dst = q.get_nowait()
        except queue.Empty: return
        err = None
        for a in range(6):
            try:
                r = s.get(url, timeout=60)
                if r.status_code == 200 and r.content:
                    os.makedirs(os.path.dirname(dst), exist_ok=True)
                    open(dst + '.part', 'wb').write(r.content); os.replace(dst + '.part', dst)
                    n = len(r.content)
                    with L:
                        st['ok'] += 1; st['bytes'] += n
                        if static: st['static_bytes'] += n
                    err = None; break
                err = f'HTTP {r.status_code}'
                if r.status_code in (403, 404, 410): break
            except Exception as e: err = type(e).__name__
            time.sleep(min(120, 2 ** a + random.random()))
        if err:
            with L: st['fail'] += 1; failf.write(f'{url}\t{dst}\t{err}\n'); failf.flush()
        if static:  # keep static.inaturalist.org under STATIC_BPS
            ahead = st['static_bytes'] / STATIC_BPS - (time.time() - t0)
            if ahead > 0: time.sleep(ahead)

ths = [threading.Thread(target=worker, args=(s3q, False), daemon=True) for _ in range(S3_THREADS)]
ths += [threading.Thread(target=worker, args=(stq, True), daemon=True) for _ in range(STATIC_THREADS)]
for t in ths: t.start()
while any(t.is_alive() for t in ths):
    time.sleep(30)
    el = time.time() - t0; done = have + st['ok']
    rate = st['ok'] / el; left = total - done - st['fail']
    status = dict(time=time.strftime('%Y-%m-%d %H:%M:%S'), total=total, done=done, new=st['ok'], failed=st['fail'],
                  gb_new=round(st['bytes'] / 1e9, 2), photos_per_s=round(rate, 1), mb_per_s=round(st['bytes'] / el / 1e6, 2),
                  avg_kb=round(st['bytes'] / max(1, st['ok']) / 1e3, 1), s3_left=s3q.qsize(), static_left=stq.qsize(),
                  eta_h=round(left / rate / 3600, 2) if rate else None)
    json.dump(status, open(os.path.join(LOGS, f'download_status{TAG}.json'), 'w'), indent=1)
    log(json.dumps(status))
log('STOPPED (STOP file)' if stop() else 'FINISHED')
os.remove(lock_p)
