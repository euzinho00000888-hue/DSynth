import sys
import os
if sys.platform == 'win32': os.environ['KIVY_GL_BACKEND'] = 'angle_sdl2'
from kivy.tools.packaging.pyinstaller_hooks import get_deps_all, hookspath, runtime_hooks
d = get_deps_all()
d['hiddenimports'] += ['_miniaudio', '_cffi_backend', 'yaml']
a = Analysis(['main.py'], hookspath=hookspath(), runtime_hooks=runtime_hooks(), **d)
pyz = PYZ(a.pure)
trees = []
if sys.platform == 'win32':
    from kivy_deps import sdl2, glew
    trees = [Tree(p) for p in sdl2.dep_bins + glew.dep_bins]
exe = EXE(pyz, a.scripts, a.binaries, a.datas, *trees, name='DSynth', console=False)
