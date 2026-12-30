import os, copy
from kivy.app import App
from kivy.core.audio import SoundLoader
from kivy.core.text import Label as Text
from kivy.core.window import Window
from kivy.graphics import Color, Rectangle
from kivy.uix.widget import Widget
from kivy.uix.boxlayout import BoxLayout
from kivy.uix.button import Button
from kivy.uix.textinput import TextInput
from kivy.uix.filechooser import FileChooserListView
from kivy.uix.popup import Popup
from kivy.uix.image import Image
from kivy.uix.slider import Slider
from kivy.uix.label import Label
from kivy.metrics import dp
import traceback
try:
    import engine
    FALHA = None
except Exception:
    FALHA = traceback.format_exc()

class Roll(Widget):
    def __init__(self, app, **kw):
        super().__init__(**kw); self.app = app
        self.sx, self.hi, self.zoom, self.sel = 0, 76, dp(80), None
        self.bind(size=self.draw, pos=self.draw)

    def rect(self, n):
        h = dp(24); w = self.zoom/480
        return self.x+dp(40)+n['pos']*w-self.sx, self.top_y-(self.hi-n['tone']+1)*h, n['dur']*w, h

    @property
    def top_y(self): return self.y+self.height

    def text(self, s, x, y):
        t = Text(text=s, font_size=dp(13)); t.refresh()
        Color(1,1,1); Rectangle(texture=t.texture, pos=(x,y), size=t.texture.size)

    def draw(self, *a):
        self.canvas.clear(); h = dp(24)
        with self.canvas:
            rows = int(self.height/h)
            for i in range(rows):
                tone = self.hi-i
                Color(*((.11,.11,.15) if tone%12 in (1,3,6,8,10) else (.16,.16,.21)))
                Rectangle(pos=(self.x, self.top_y-(i+1)*h), size=(self.width, h-1))
            beat = -self.sx % self.zoom
            while beat < self.width:
                Color(.3,.3,.38); Rectangle(pos=(self.x+dp(40)+beat, self.y), size=(1,self.height))
                beat += self.zoom
            for n in self.app.track['notes']:
                x,y,w,hh = self.rect(n)
                if x+w < self.x or x > self.right or y < self.y or y >= self.top_y: continue
                Color(*((1,.55,.2) if n is self.sel else (.2,.75,.65)))
                Rectangle(pos=(x,y), size=(w-2,hh-2))
                self.text(n['lyric'], x+dp(3), y+dp(3))
            for i in range(rows):
                t = self.hi-i
                if t%12 == 0: self.text(f'C{t//12-1}', self.x+dp(3), self.top_y-(i+1)*h+dp(3))

    def on_touch_down(self, t):
        if not self.collide_point(*t.pos): return False
        if t.is_mouse_scrolling:
            d = 1 if t.button == 'scrolldown' else -1
            self.move(0, d*2); return True
        self.drag = None
        for n in self.app.track['notes']:
            x,y,w,h = self.rect(n)
            if x <= t.x <= x+w and y <= t.y <= y+h:
                self.app.snapshot(); self.sel = n; self.app.lyric.text = n['lyric']
                self.drag = ('size' if t.x > x+w-dp(14) else 'move', t.x, t.y, dict(n))
                break
        else:
            pos = int(max(0, (t.x-self.x-dp(40)+self.sx)/self.zoom*480)//120*120)
            self.app.snapshot()
            self.sel = dict(pos=pos, dur=480, tone=self.hi-int((self.top_y-t.y)/dp(24)), lyric=self.app.lyric.text or 'a')
            self.app.track['notes'].append(self.sel)
        t.grab(self); self.draw(); return True

    def on_touch_move(self, t):
        if t.grab_current is not self or not self.drag: return False
        mode, x, y, o = self.drag
        d = int(round((t.x-x)/self.zoom*4))*120
        if mode == 'size': self.sel['dur'] = max(120, o['dur']+d)
        else: self.sel.update(pos=max(0,o['pos']+d), tone=o['tone']+int(round((t.y-y)/dp(24))))
        self.draw(); return True

    def move(self, x, y):
        self.sx = max(0, self.sx+x*self.zoom); self.hi = max(24, min(108, self.hi+y)); self.draw()

class DSynth(App):
    def build(self):
        try:
            if FALHA: raise RuntimeError(FALHA)
            return self.make()
        except Exception:
            self.quebrou = True
            return TextInput(text=traceback.format_exc(), readonly=True)

    def make(self):
        self.proj = dict(version=2, bpm=120, tracks=[engine.track('Faixa 1')])
        self.t = 0
        self.history, self.sound = [], None
        self.voices = os.path.join(self.user_data_dir, 'voices'); os.makedirs(self.voices, exist_ok=True)
        root = BoxLayout(orientation='vertical')
        def bar(items):
            b = BoxLayout(size_hint_y=None, height=dp(44))
            for name, fn in items: b.add_widget(Button(text=name, on_release=lambda _, f=fn: f()))
            root.add_widget(b); return b
        bar([('Novo', self.new), ('Abrir', lambda: self.pick(self.load, ['*.dsynth'])),
             ('USTX', lambda: self.pick(self.load, ['*.ustx'])),
             ('Salvar', lambda: self.pick(self.save, ['*.dsynth'], 'musica.dsynth')),
             ('WAV', lambda: self.pick(self.export, ['*.wav'], 'musica.wav'))])
        b = bar([('Importar voz', lambda: self.pick(self.add_voice, ['*.zip','*.xml'])),
                 ('Vozes', lambda: self.pick(lambda p: self.use(os.path.dirname(p)), ['*.xml'], start=self.voices)),
                 ('Tocar', self.play), ('Parar', self.stop_sound)])
        self.icon_img = Image(size_hint_x=None, width=dp(44), opacity=0); b.add_widget(self.icon_img)
        b = bar([('Apagar', self.delete), ('Desfazer', self.undo)])
        self.lyric = TextInput(text='a', multiline=False); self.bpm = TextInput(text='120', multiline=False, input_filter='float')
        self.lyric.bind(text=self.set_lyric); b.add_widget(self.lyric); b.add_widget(self.bpm)
        b = bar([('< Faixa', lambda: self.go(self.t-1)), ('Faixa >', lambda: self.go(self.t+1)),
                 ('+ Faixa', self.add_track), ('- Faixa', self.del_track)])
        self.info = Label(); b.add_widget(self.info)
        self.vol = Slider(min=0, max=2, value=1, size_hint_x=2)
        self.vol.bind(value=self.set_volume); b.add_widget(self.vol)
        self.roll = Roll(self); root.add_widget(self.roll); self.go(0)
        bar([('<', lambda: self.roll.move(-2,0)), ('>', lambda: self.roll.move(2,0)),
             ('Subir', lambda: self.roll.move(0,6)), ('Descer', lambda: self.roll.move(0,-6)),
             ('Zoom +', lambda: self.zoom(1.25)), ('Zoom -', lambda: self.zoom(.8))])
        return root

    @property
    def track(self): return self.proj['tracks'][self.t]
    def label(self): self.info.text = f"{self.t+1}/{len(self.proj['tracks'])}  {int(self.track['volume']*100)}%"
    def go(self, i):
        self.t = i % len(self.proj['tracks']); self.roll.sel = None
        self.vol.value = self.track['volume']; self.label(); self.show_icon(); self.roll.draw()
    def set_volume(self, _, v): self.track['volume'] = round(v, 2); self.label()
    def add_track(self):
        self.snapshot(); ts = self.proj['tracks']
        ts.append(engine.track(f'Faixa {len(ts)+1}', voice=self.track['voice'])); self.go(len(ts)-1)
    def del_track(self):
        if len(self.proj['tracks']) > 1:
            self.snapshot(); self.proj['tracks'].pop(self.t); self.go(max(0, self.t-1))
    def show_icon(self):
        v = self.track['voice']
        p = engine.Voice(os.path.join(self.voices, v)).icon if v and os.path.isdir(os.path.join(self.voices, v)) else None
        ok = bool(p and os.path.isfile(p))
        self.icon_img.source, self.icon_img.opacity = (p if ok else ''), int(ok)

    def on_start(self):
        if getattr(self, 'quebrou', False): return
        try: self.permissoes()
        except Exception: self.msg(traceback.format_exc())

    def permissoes(self):
        if 'ANDROID_ARGUMENT' in os.environ:
            from jnius import autoclass
            Env = autoclass('android.os.Environment')
            if autoclass('android.os.Build$VERSION').SDK_INT >= 30 and not Env.isExternalStorageManager():
                S = autoclass('android.provider.Settings'); I = autoclass('android.content.Intent')
                act = autoclass('org.kivy.android.PythonActivity').mActivity
                uri = autoclass('android.net.Uri').parse('package:'+act.getPackageName())
                act.startActivity(I(S.ACTION_MANAGE_APP_ALL_FILES_ACCESS_PERMISSION, uri))
            else:
                from android.permissions import request_permissions, Permission as P
                request_permissions([P.READ_EXTERNAL_STORAGE, P.WRITE_EXTERNAL_STORAGE])

    def msg(self, s): Popup(title='DSynth', content=TextInput(text=s, readonly=True), size_hint=(.9,.4)).open()

    def pick(self, action, filters, save_name=None, start=None):
        box = BoxLayout(orientation='vertical')
        home = '/sdcard' if 'ANDROID_ARGUMENT' in os.environ else os.path.expanduser('~')
        fc = FileChooserListView(path=start or home, filters=filters)
        name = TextInput(text=save_name or '', multiline=False, size_hint_y=None, height=dp(44))
        box.add_widget(fc)
        if save_name: box.add_widget(name)
        pop = Popup(title='Arquivos DSynth', content=box)
        def ok(_):
            path = os.path.join(fc.path, name.text) if save_name else (fc.selection or [None])[0]
            if not path: return
            pop.dismiss()
            try: action(path)
            except Exception as e: self.msg(f'Erro: {e}')
        for label, fn in (('OK', ok), ('Cancelar', pop.dismiss)):
            box.add_widget(Button(text=label, size_hint_y=None, height=dp(44), on_release=fn))
        pop.open()

    def sync(self):
        try: self.proj['bpm'] = max(20, float(self.bpm.text))
        except ValueError: pass
    def snapshot(self): self.history = self.history[-50:]+[copy.deepcopy(self.proj['tracks'])]
    def undo(self):
        if self.history: self.proj['tracks'] = self.history.pop(); self.go(min(self.t, len(self.proj['tracks'])-1))
    def delete(self):
        if self.roll.sel in self.track['notes']:
            self.snapshot(); self.track['notes'].remove(self.roll.sel); self.roll.sel = None; self.roll.draw()
    def set_lyric(self, _, s):
        if self.roll.sel: self.roll.sel['lyric'] = s; self.roll.draw()
    def zoom(self, k): self.roll.zoom *= k; self.roll.draw()
    def new(self):
        self.snapshot(); self.proj['tracks'] = [engine.track('Faixa 1')]; self.go(0)
    def load(self, p):
        self.proj = engine.open_project(p); self.history = []; self.go(0)
        self.bpm.text = str(self.proj['bpm']); self.roll.sx = 0
        if self.track['notes']: self.roll.hi = min(108, max(n['tone'] for n in self.track['notes'])+3)
        self.roll.draw()
    def save(self, p):
        self.sync(); engine.save(self.proj, p if p.endswith('.dsynth') else p+'.dsynth')
    def export(self, p):
        self.sync(); engine.render(self.proj, self.voices, p if p.endswith('.wav') else p+'.wav')
    def add_voice(self, p): self.use(engine.import_voice(p, self.voices))
    def use(self, folder):
        voice = engine.Voice(folder)
        self.track['voice'] = os.path.relpath(folder, self.voices); self.show_icon()
        self.msg(f'Faixa {self.t+1}: {voice.name} ({len(voice.samples)} amostras)')
    def stop_sound(self):
        if self.sound: self.sound.stop()
    def play(self):
        self.stop_sound(); p = os.path.join(self.user_data_dir, 'preview.wav')
        try:
            self.export(p); self.sound = SoundLoader.load(p); self.sound.play()
        except Exception as e: self.msg(f'Erro: {e}')

DSynth().run()
