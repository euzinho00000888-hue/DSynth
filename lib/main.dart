import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_soloud/flutter_soloud.dart';
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';
import 'engine.dart' as engine;
import 'engine.dart' show Json, base, join;

const rowH = 24.0, keys = 40.0;

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await SystemChrome.setPreferredOrientations([DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight]);
  await SoLoud.instance.init();
  final dir = await getApplicationSupportDirectory();
  runApp(MaterialApp(title: 'DSynth', theme: ThemeData.dark(), home: Home(dir.path)));
}

class Home extends StatefulWidget {
  final String data;
  const Home(this.data, {super.key});
  @override
  State<Home> createState() => _HomeState();
}

class _HomeState extends State<Home> {
  Json proj = {'version': 2, 'bpm': 120, 'tracks': [engine.track('Faixa 1')]};
  int t = 0, topTone = 76;
  double sx = 0, zoom = 80;
  Map? sel, orig;
  Offset start = Offset.zero;
  bool resizing = false, busy = false;
  final history = <String>[];
  final lyric = TextEditingController(text: 'a'), bpm = TextEditingController(text: '120');
  AudioSource? sound;

  late final voices = join(widget.data, 'voices');
  Json get track => proj['tracks'][t];
  List get notes => track['notes'];

  @override
  void initState() {
    super.initState();
    Directory(voices).createSync(recursive: true);
    if (Platform.isAndroid) permissions();
  }

  Future<void> permissions() async {
    if (!(await Permission.manageExternalStorage.request()).isGranted) {
      await Permission.storage.request();
    }
  }

  void msg(String s) => showDialog(context: context, builder: (_) => AlertDialog(title: const Text('DSynth'), content: SelectableText(s)));

  Future<void> guard(Future<void> Function() f) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      await f();
    } catch (e) {
      if (mounted) msg('Erro: $e');
    }
    if (mounted) setState(() => busy = false);
  }

  Future<void> pick(List<String> ext, Future<void> Function(String) action, {String? saveName, String? from}) async {
    final home = Platform.isAndroid ? '/sdcard' : Platform.environment['HOME'] ?? Platform.environment['USERPROFILE'] ?? '.';
    final path = await showDialog<String>(context: context, builder: (_) => Browser(from ?? home, ext, saveName));
    if (path != null) await guard(() => action(path));
  }

  void sync() => proj['bpm'] = max(20.0, double.tryParse(bpm.text.replaceAll(',', '.')) ?? proj['bpm'].toDouble());
  void snapshot() {
    history.add(jsonEncode(proj['tracks']));
    if (history.length > 50) history.removeAt(0);
  }

  void go(int i) => setState(() {
        t = i % (proj['tracks'] as List).length;
        sel = null;
      });
  void undo() {
    if (history.isEmpty) return;
    proj['tracks'] = jsonDecode(history.removeLast());
    go(min(t, proj['tracks'].length - 1));
  }

  Future<void> load(String p) async {
    proj = engine.openProject(p);
    history.clear();
    sx = 0;
    bpm.text = '${proj['bpm']}';
    go(0);
    if (notes.isNotEmpty) topTone = min(108, notes.map((n) => n['tone'] as int).reduce(max) + 3);
  }

  String ext(String p, String e) => p.toLowerCase().endsWith(e) ? p : '$p$e';
  Future<void> export(String p) {
    sync();
    return engine.render(proj, voices, ext(p, '.wav'));
  }

  Future<void> stop() async {
    final s = sound;
    sound = null;
    if (s != null) await SoLoud.instance.disposeSource(s);
  }

  Future<void> play() => guard(() async {
        await stop();
        final p = join(widget.data, 'preview.wav');
        await export(p);
        sound = await SoLoud.instance.loadFile(p);
        await SoLoud.instance.play(sound!);
      });

  Future<void> use(String folder) async {
    final v = engine.Voice(folder);
    setState(() => track['voice'] = folder.substring(voices.length + 1));
    msg('Faixa ${t + 1}: ${v.name} (${v.samples.length} amostras)');
  }

  String? get icon {
    final String v = track['voice'] ?? '';
    if (v.isEmpty) return null;
    try {
      final p = engine.Voice(join(voices, v)).icon;
      return p != null && File(p).existsSync() ? p : null;
    } catch (_) {
      return null;
    }
  }

  Rect rect(Map n) => Rect.fromLTWH(keys + n['pos'] * zoom / 480 - sx, (topTone - n['tone']) * rowH, n['dur'] * zoom / 480, rowH);

  void down(PointerDownEvent e) {
    final p = e.localPosition;
    FocusScope.of(context).unfocus();
    setState(() {
      orig = null;
      snapshot();
      for (final n in notes) {
        final r = rect(n);
        if (r.contains(p)) {
          sel = n;
          lyric.text = n['lyric'];
          orig = Map.of(n);
          start = p;
          resizing = p.dx > r.right - 14;
          return;
        }
      }
      final pos = (max(0, (p.dx - keys + sx) / zoom * 480) ~/ 120) * 120;
      sel = <String, dynamic>{'pos': pos, 'dur': 480, 'tone': topTone - p.dy ~/ rowH, 'lyric': lyric.text.isEmpty ? 'a' : lyric.text};
      notes.add(sel);
    });
  }

  void drag(PointerMoveEvent e) {
    final o = orig;
    if (o == null || sel == null) return;
    final d = e.localPosition - start;
    final dt = (d.dx / zoom * 4).round() * 120;
    setState(() {
      if (resizing) {
        sel!['dur'] = max<int>(120, o['dur'] + dt);
      } else {
        sel!['pos'] = max<int>(0, o['pos'] + dt);
        sel!['tone'] = o['tone'] - (d.dy / rowH).round();
      }
    });
  }

  void move(double beats, int tones) => setState(() {
        sx = max(0, sx + beats * zoom);
        topTone = (topTone + tones).clamp(24, 108);
      });

  Widget btn(String s, VoidCallback f) => Expanded(
      child: Padding(padding: const EdgeInsets.all(1), child: FilledButton.tonal(onPressed: busy ? null : f, style: FilledButton.styleFrom(padding: EdgeInsets.zero, shape: const RoundedRectangleBorder()), child: Text(s, maxLines: 1))));
  Widget bar(List<Widget> c) => SizedBox(height: 40, child: Row(children: c));
  Widget field(TextEditingController c, {void Function(String)? changed}) =>
      Expanded(child: TextField(controller: c, onChanged: changed, textAlign: TextAlign.center));

  @override
  Widget build(BuildContext context) {
    final img = icon;
    return Scaffold(
      resizeToAvoidBottomInset: false,
      body: SafeArea(
        child: Column(children: [
          bar([
            btn('Novo', () {
              snapshot();
              proj['tracks'] = [engine.track('Faixa 1')];
              go(0);
            }),
            btn('Abrir', () => pick(['.dsynth'], load)),
            btn('USTX', () => pick(['.ustx'], load)),
            btn('Salvar', () => pick(['.dsynth'], (p) async {
                  sync();
                  engine.save(proj, ext(p, '.dsynth'));
                }, saveName: 'musica.dsynth')),
            btn('WAV', () => pick(['.wav'], export, saveName: 'musica.wav')),
          ]),
          bar([
            btn('Importar voz', () => pick(['.zip', '.xml'], (p) => use(engine.importVoice(p, voices)))),
            btn('Vozes', () => pick(['.xml'], (p) => use(File(p).parent.path), from: voices)),
            btn('Tocar', play),
            btn('Parar', () => stop()),
            if (img != null) Image.file(File(img), width: 40),
          ]),
          bar([
            btn('Apagar', () {
              if (sel == null) return;
              snapshot();
              setState(() {
                notes.remove(sel);
                sel = null;
              });
            }),
            btn('Desfazer', undo),
            field(lyric, changed: (s) => setState(() => sel?['lyric'] = s)),
            field(bpm),
          ]),
          bar([
            btn('< Faixa', () => go(t - 1)),
            btn('Faixa >', () => go(t + 1)),
            btn('+ Faixa', () {
              snapshot();
              final List ts = proj['tracks'];
              ts.add(engine.track('Faixa ${ts.length + 1}', voice: track['voice'] ?? ''));
              go(ts.length - 1);
            }),
            btn('- Faixa', () {
              if (proj['tracks'].length < 2) return;
              snapshot();
              proj['tracks'].removeAt(t);
              go(max(0, t - 1));
            }),
            Text(' ${t + 1}/${proj['tracks'].length}  ${(track['volume'] * 100).toInt()}%'),
            Expanded(flex: 2, child: Slider(max: 2, value: track['volume'].toDouble().clamp(0.0, 2.0), onChanged: (v) => setState(() => track['volume'] = (v * 100).round() / 100))),
          ]),
          if (busy) const LinearProgressIndicator(),
          Expanded(
            child: ClipRect(
              child: Listener(
                onPointerDown: down,
                onPointerMove: drag,
                onPointerSignal: (e) {
                  if (e is PointerScrollEvent) move(0, e.scrollDelta.dy > 0 ? -2 : 2);
                },
                child: CustomPaint(size: Size.infinite, painter: Roll(this)),
              ),
            ),
          ),
          bar([
            btn('<', () => move(-2, 0)),
            btn('>', () => move(2, 0)),
            btn('Subir', () => move(0, 6)),
            btn('Descer', () => move(0, -6)),
            btn('Zoom +', () => setState(() => zoom *= 1.25)),
            btn('Zoom -', () => setState(() => zoom *= 0.8)),
          ]),
        ]),
      ),
    );
  }
}

class Roll extends CustomPainter {
  final _HomeState s;
  Roll(this.s);

  void text(Canvas c, String v, Offset o) => TextPainter(text: TextSpan(text: v, style: const TextStyle(fontSize: 13, color: Colors.white)), textDirection: TextDirection.ltr)
    ..layout()
    ..paint(c, o);

  @override
  void paint(Canvas c, Size size) {
    final p = Paint();
    final rows = (size.height / rowH).ceil();
    for (var i = 0; i < rows; i++) {
      p.color = const [1, 3, 6, 8, 10].contains((s.topTone - i) % 12) ? const Color(0xff1c1c26) : const Color(0xff292936);
      c.drawRect(Rect.fromLTWH(0, i * rowH, size.width, rowH - 1), p);
    }
    p.color = const Color(0xff4d4d61);
    for (var x = keys + (-s.sx % s.zoom); x < size.width; x += s.zoom) {
      c.drawRect(Rect.fromLTWH(x, 0, 1, size.height), p);
    }
    for (final n in s.notes) {
      final r = s.rect(n);
      if (!r.overlaps(Offset.zero & size)) continue;
      p.color = identical(n, s.sel) ? const Color(0xffff8c33) : const Color(0xff33bfa6);
      c.drawRect(Rect.fromLTWH(r.left, r.top, r.width - 2, r.height - 2), p);
      text(c, n['lyric'], r.topLeft + const Offset(3, 3));
    }
    for (var i = 0; i < rows; i++) {
      final tone = s.topTone - i;
      if (tone % 12 == 0) text(c, 'C${tone ~/ 12 - 1}', Offset(3, i * rowH + 3));
    }
  }

  @override
  bool shouldRepaint(Roll old) => true;
}

class Browser extends StatefulWidget {
  final String start;
  final List<String> ext;
  final String? saveName;
  const Browser(this.start, this.ext, this.saveName, {super.key});
  @override
  State<Browser> createState() => _BrowserState();
}

class _BrowserState extends State<Browser> {
  late var dir = Directory(widget.start);
  late final name = TextEditingController(text: widget.saveName);

  List<FileSystemEntity> list() {
    try {
      final all = dir.listSync().where((e) => e is Directory || widget.ext.any(e.path.toLowerCase().endsWith)).toList();
      return all..sort((a, b) => a is Directory == b is Directory ? a.path.compareTo(b.path) : (a is Directory ? -1 : 1));
    } catch (_) {
      return [];
    }
  }

  @override
  Widget build(BuildContext context) {
    final items = list();
    return Dialog.fullscreen(
      child: SafeArea(
        child: Column(children: [
          Row(children: [
            IconButton(icon: const Icon(Icons.arrow_upward), onPressed: () => setState(() => dir = dir.parent)),
            Expanded(child: Text(dir.path, overflow: TextOverflow.ellipsis)),
            TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancelar')),
          ]),
          Expanded(
            child: ListView.builder(
              itemCount: items.length,
              itemBuilder: (_, i) {
                final e = items[i];
                return ListTile(
                  dense: true,
                  leading: Icon(e is Directory ? Icons.folder : Icons.insert_drive_file),
                  title: Text(base(e.path)),
                  onTap: () {
                    if (e is Directory) {
                      setState(() => dir = e);
                    } else if (widget.saveName != null) {
                      name.text = base(e.path);
                    } else {
                      Navigator.pop(context, e.path);
                    }
                  },
                );
              },
            ),
          ),
          if (widget.saveName != null)
            Row(children: [
              Expanded(child: TextField(controller: name)),
              TextButton(
                  onPressed: () {
                    if (name.text.isNotEmpty) Navigator.pop(context, join(dir.path, name.text));
                  },
                  child: const Text('OK')),
            ]),
        ]),
      ),
    );
  }
}
