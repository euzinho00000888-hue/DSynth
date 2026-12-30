import os, json, wave, shutil, zipfile, xml.etree.ElementTree as ET
import numpy as np
SR = 44100
VOGAIS = {'a':(800,1200),'e':(500,1900),'i':(300,2300),'o':(500,900),'u':(320,700)}

def resample(x, sr):
    if sr == SR or len(x) == 0: return x
    n = int(len(x)*SR/sr)
    return np.interp(np.linspace(0, len(x)-1, n), np.arange(len(x)), x).astype(np.float32)

def decode_android(path):
    from jnius import autoclass
    Ex, Codec = autoclass('android.media.MediaExtractor'), autoclass('android.media.MediaCodec')
    Info = autoclass('android.media.MediaCodec$BufferInfo')
    ex = Ex(); ex.setDataSource(path); fmt = ex.getTrackFormat(0); ex.selectTrack(0)
    c = Codec.createDecoderByType(fmt.getString('mime')); c.configure(fmt, None, None, 0); c.start()
    info, out, fim = Info(), bytearray(), False
    sr, ch = fmt.getInteger('sample-rate'), fmt.getInteger('channel-count')
    while True:
        if not fim:
            i = c.dequeueInputBuffer(10000)
            if i >= 0:
                n = ex.readSampleData(c.getInputBuffer(i), 0); fim = n < 0
                c.queueInputBuffer(i, 0, max(n,0), 0 if fim else ex.getSampleTime(), 4 if fim else 0)
                ex.advance()
        o = c.dequeueOutputBuffer(info, 10000)
        if o >= 0:
            data = bytearray(info.size); c.getOutputBuffer(o).get(data); out += data
            c.releaseOutputBuffer(o, False)
            if info.flags & 4: break
    c.stop(); c.release(); ex.release()
    return np.frombuffer(bytes(out), '<i2').reshape(-1, ch).mean(1)/32768, sr

def load_audio(path):
    if path.lower().endswith('.wav'):
        with wave.open(path) as w:
            sr, ch, sw, raw = w.getframerate(), w.getnchannels(), w.getsampwidth(), w.readframes(w.getnframes())
        if sw == 1: x = (np.frombuffer(raw, np.uint8).astype(np.float32)-128)/128
        else:
            b = np.frombuffer(raw, np.uint8).reshape(-1, sw)
            p = np.zeros((len(b),4), np.uint8); p[:,4-sw:] = b
            x = p.view('<i4')[:,0]/2147483648
        x = x.reshape(-1, ch).mean(1)
    elif 'ANDROID_ARGUMENT' in os.environ:
        x, sr = decode_android(path)
    else:
        import miniaudio
        d = miniaudio.mp3_read_file_f32(path)
        x, sr = np.array(d.samples).reshape(-1, d.nchannels).mean(1), d.sample_rate
    return resample(x.astype(np.float32), sr)

def pitch(x):
    s = x[len(x)//3:][:4096]
    if len(s) < 1200: return 220.0
    s = s - s.mean()
    ac = np.fft.irfft(abs(np.fft.rfft(s, 8192))**2)
    lo, hi = SR//800, SR//70
    return SR/(lo + int(np.argmax(ac[lo:hi])))

class Voice:
    def __init__(self, folder=None):
        self.name, self.icon, self.samples, self.cache = 'Robô interno', None, {}, {}
        if not folder: return
        r = ET.parse(os.path.join(folder, 'informations.xml')).getroot()
        self.name = r.findtext('name', os.path.basename(folder))
        self.icon = os.path.join(folder, r.findtext('icon', 'icon.png'))
        for f in r.findall('folder'):
            d = os.path.join(folder, f.text.strip())
            for n in os.listdir(d):
                a, e = os.path.splitext(n)
                if e.lower() in ('.wav','.mp3'): self.samples[a.lower()] = os.path.join(d, n)

    def note(self, lyric, f, n):
        t = np.arange(n)/SR
        path = self.samples.get(lyric.lower())
        if path:
            if path not in self.cache:
                x = load_audio(path); self.cache[path] = (x, pitch(x))
            x, f0 = self.cache[path]
            size = min(int(2*SR/f0), len(x))
            g = x[int(len(x)*.5):][:size]; g = g*np.hanning(len(g))
            y = np.zeros(n+len(g), np.float32)
            for p in np.arange(0, n, SR/f): y[int(p):int(p)+len(g)] += g
            y = y[:n]
            a = min(int(.09*SR), n, len(x)); k = np.linspace(0,1,a)
            y[:a] = x[:a]*(1-k) + y[:a]*k
        else:
            v = next((c for c in lyric.lower() if c in VOGAIS), 'a')
            y = np.zeros(n)
            for h in range(1, int(5000/f)+1):
                amp = sum(np.exp(-((h*f-F)/150)**2) for F in VOGAIS[v]) + .03
                y += amp*np.sin(2*np.pi*h*f*t)
            y *= .25
            if lyric[:1].lower() not in VOGAIS:
                a = min(int(.04*SR), n); y[:a] = np.random.uniform(-.3,.3,a)
        r = min(int(.012*SR), n//2)
        if r: y[:r] *= np.linspace(0,1,r); y[-r:] *= np.linspace(1,0,r)
        return y

def track(name, notes=None, volume=1.0, voice=''):
    return dict(name=name, volume=volume, voice=voice, notes=notes or [])

def render(proj, voices_dir, out):
    spt = 60/proj['bpm']/480*SR
    end = max((n['pos']+n['dur'] for t in proj['tracks'] for n in t['notes']), default=480)
    buf, cache = np.zeros(int(end*spt)+SR//2), {}
    for t in proj['tracks']:
        v = t.get('voice', '')
        if v not in cache:
            folder = os.path.join(voices_dir, v)
            cache[v] = Voice(folder if v and os.path.isdir(folder) else None)
        for n in t['notes']:
            if n['lyric'] in ('', 'R', '-'): continue
            y = cache[v].note(n['lyric'], 440*2**((n['tone']-69)/12), int(n['dur']*spt))
            p = int(n['pos']*spt)
            buf[p:p+len(y)] += y * (.5*t['volume']/max(abs(y).max(initial=0), 1e-6))
    buf *= min(1, .95/max(abs(buf).max(), 1e-6))
    with wave.open(out, 'wb') as w:
        w.setnchannels(1); w.setsampwidth(2); w.setframerate(SR)
        w.writeframes((buf*32767).astype('<i2').tobytes())

def save(proj, path):
    with open(path, 'w', encoding='utf-8') as f: json.dump(proj, f, ensure_ascii=False, indent=1)

def open_project(path):
    with open(path, encoding='utf-8-sig') as f:
        if path.lower().endswith('.dsynth'):
            p = json.load(f)
            if 'tracks' not in p:  # projetos da versão 0.1
                p['tracks'] = [track('Faixa 1', p.pop('notes', []), voice=p.pop('voice', ''))]
            return p
        import yaml
        u = yaml.safe_load(f)
    k = 480/u.get('resolution', 480)
    parts = u.get('voice_parts') or []
    total = max([len(u.get('tracks') or []), 1] + [x.get('track_no', 0)+1 for x in parts])
    tracks = [track(f'Faixa {i+1}') for i in range(total)]
    for part in sorted(parts, key=lambda x: x.get('position', 0)):
        notes = tracks[part.get('track_no', 0)]['notes']
        for n in sorted(part.get('notes') or [], key=lambda n: n['position']):
            pos, dur = int((part.get('position',0)+n['position'])*k), int(n['duration']*k)
            if n['lyric'].startswith('+') and notes: notes[-1]['dur'] = pos+dur-notes[-1]['pos']
            else: notes.append(dict(pos=pos, dur=dur, tone=n['tone'], lyric=n['lyric']))
    bpm = (u.get('tempos') or [{}])[0].get('bpm', u.get('bpm', 120))
    return dict(version=2, bpm=bpm, tracks=tracks)

def import_voice(path, dest):
    """Aceita um .zip ou o informations.xml de um cantor."""
    name = os.path.splitext(os.path.basename(path))[0]
    if path.lower().endswith('.zip'):
        target = os.path.join(dest, name)
        with zipfile.ZipFile(path) as z: z.extractall(target)
    else:
        src = os.path.dirname(path); target = os.path.join(dest, os.path.basename(src))
        shutil.copytree(src, target, dirs_exist_ok=True)
    for root, _, files in os.walk(target):
        if 'informations.xml' in files: return root
    raise ValueError('informations.xml não encontrado')
