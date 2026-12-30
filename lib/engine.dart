import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';
import 'package:archive/archive.dart';
import 'package:flutter_soloud/flutter_soloud.dart';
import 'package:xml/xml.dart';
import 'package:yaml/yaml.dart';

const sr = 44100;
const vogais = {'a': [800, 1200], 'e': [500, 1900], 'i': [300, 2300], 'o': [500, 900], 'u': [320, 700]};
typedef Json = Map<String, dynamic>;

Json track(String name, {List? notes, num volume = 1.0, String voice = ''}) =>
    {'name': name, 'volume': volume, 'voice': voice, 'notes': notes ?? []};

String join(String a, String b) => '$a${Platform.pathSeparator}$b';
String base(String p) => p.split(RegExp(r'[/\\]')).last;
String stem(String p) => base(p).replaceFirst(RegExp(r'\.[^.]*$'), '');

Float32List resample(Float32List x, int rate) {
  if (rate == sr || x.length < 2) return x;
  final n = x.length * sr ~/ rate;
  final y = Float32List(n);
  for (var i = 0; i < n; i++) {
    final p = i * (x.length - 1) / max(1, n - 1);
    final a = p.floor(), b = min(a + 1, x.length - 1);
    y[i] = x[a] + (x[b] - x[a]) * (p - a);
  }
  return y;
}

Float32List readWav(String path) {
  final bytes = File(path).readAsBytesSync();
  final d = ByteData.sublistView(bytes);
  var fmt = 1, ch = 1, rate = sr, bits = 16;
  for (var p = 12; p + 8 <= bytes.length;) {
    final id = String.fromCharCodes(bytes, p, p + 4);
    final size = d.getUint32(p + 4, Endian.little);
    final s = p + 8;
    if (id == 'fmt ') {
      fmt = d.getUint16(s, Endian.little);
      ch = d.getUint16(s + 2, Endian.little);
      rate = d.getUint32(s + 4, Endian.little);
      bits = d.getUint16(s + 14, Endian.little);
      if (fmt == 0xFFFE) fmt = d.getUint16(s + 24, Endian.little);
    } else if (id == 'data') {
      final w = bits ~/ 8;
      final n = min(size, bytes.length - s) ~/ (w * ch);
      final x = Float32List(n);
      for (var i = 0; i < n; i++) {
        var sum = 0.0;
        for (var c = 0; c < ch; c++) {
          final o = s + (i * ch + c) * w;
          if (fmt == 3) {
            sum += d.getFloat32(o, Endian.little);
          } else if (w == 1) {
            sum += (bytes[o] - 128) / 128;
          } else {
            var v = 0;
            for (var k = 0; k < w; k++) {
              v |= bytes[o + k] << (8 * (4 - w + k));
            }
            sum += v.toSigned(32) / 2147483648;
          }
        }
        x[i] = sum / ch;
      }
      return resample(x, rate);
    }
    p = s + size + (size & 1);
  }
  throw const FormatException('WAV inválido');
}

Future<Float32List> loadAudio(String path) async {
  if (path.toLowerCase().endsWith('.wav')) return readWav(path);
  final so = SoLoud.instance;
  final src = await so.loadFile(path);
  final len = so.getLength(src);
  await so.disposeSource(src);
  return so.readSamplesFromFile(path, len.inMicroseconds * sr ~/ 1000000);
}

double pitch(Float32List x) {
  final start = x.length ~/ 3;
  final n = min(4096, x.length - start);
  if (n < 1200) return 220;
  var mean = 0.0;
  for (var i = 0; i < n; i++) {
    mean += x[start + i] / n;
  }
  var best = sr ~/ 800;
  var top = double.negativeInfinity;
  for (var lag = sr ~/ 800; lag < sr ~/ 70; lag++) {
    var s = 0.0;
    for (var i = 0; i + lag < n; i++) {
      s += (x[start + i] - mean) * (x[start + i + lag] - mean);
    }
    if (s > top) {
      top = s;
      best = lag;
    }
  }
  return sr / best;
}

class Voice {
  String name = 'Robô interno';
  String? icon;
  final samples = <String, String>{};
  final cache = <String, (Float32List, double)>{};

  Voice([String? folder]) {
    if (folder == null) return;
    final r = XmlDocument.parse(File(join(folder, 'informations.xml')).readAsStringSync()).rootElement;
    name = r.getElement('name')?.innerText ?? base(folder);
    icon = join(folder, r.getElement('icon')?.innerText.trim() ?? 'icon.png');
    for (final f in r.findElements('folder')) {
      for (final e in Directory(join(folder, f.innerText.trim())).listSync().whereType<File>()) {
        final l = e.path.toLowerCase();
        if (l.endsWith('.wav') || l.endsWith('.mp3')) samples[stem(l)] = e.path;
      }
    }
  }

  Future<void> load(String lyric) async {
    final p = samples[lyric.toLowerCase()];
    if (p == null || cache.containsKey(p)) return;
    final x = await loadAudio(p);
    cache[p] = (x, pitch(x));
  }

  Float64List note(String lyric, double f, int n) {
    final y = Float64List(n);
    final s = cache[samples[lyric.toLowerCase()]];
    if (s != null) {
      final (x, f0) = s;
      final size = min(2 * sr ~/ f0, x.length), from = x.length ~/ 2;
      final len = min(size, x.length - from);
      final g = [for (var i = 0; i < len; i++) x[from + i] * (len < 2 ? 1 : 0.5 - 0.5 * cos(2 * pi * i / (len - 1)))];
      for (var p = 0.0; p < n; p += sr / f) {
        final o = p.toInt();
        for (var i = 0; i < len && o + i < n; i++) {
          y[o + i] += g[i];
        }
      }
      final a = min(min((0.09 * sr).toInt(), n), x.length);
      for (var i = 0; i < a; i++) {
        final k = a < 2 ? 0.0 : i / (a - 1);
        y[i] = x[i] * (1 - k) + y[i] * k;
      }
    } else {
      final low = lyric.toLowerCase();
      final v = low.split('').firstWhere(vogais.containsKey, orElse: () => 'a');
      for (var h = 1; h <= 5000 ~/ f; h++) {
        var amp = 0.03;
        for (final F in vogais[v]!) {
          amp += exp(-pow((h * f - F) / 150, 2));
        }
        final w = 2 * pi * h * f / sr;
        for (var i = 0; i < n; i++) {
          y[i] += 0.25 * amp * sin(w * i);
        }
      }
      if (low.isNotEmpty && !vogais.containsKey(low[0])) {
        final rnd = Random();
        for (var i = 0; i < min((0.04 * sr).toInt(), n); i++) {
          y[i] = rnd.nextDouble() * 0.6 - 0.3;
        }
      }
    }
    final r = min((0.012 * sr).toInt(), n ~/ 2);
    for (var i = 0; i < r; i++) {
      final k = r < 2 ? 0.0 : i / (r - 1);
      y[i] *= k;
      y[n - 1 - i] *= k;
    }
    return y;
  }
}

bool silent(String l) => l == '' || l == 'R' || l == '-';

Future<void> render(Json proj, String voicesDir, String out) async {
  final voices = <String, Voice>{};
  for (final t in proj['tracks']) {
    final String v = t['voice'] ?? '';
    final dir = join(voicesDir, v);
    final voice = voices[v] ??= Voice(v.isNotEmpty && Directory(dir).existsSync() ? dir : null);
    for (final n in t['notes']) {
      await voice.load(n['lyric']);
    }
  }
  await _isolate(proj, voices, out);
}

// Função separada: o isolate só recebe dados puros.
Future<void> _isolate(Json proj, Map<String, Voice> voices, String out) =>
    Isolate.run(() => _mix(proj, voices, out));

void _mix(Json proj, Map<String, Voice> voices, String out) {
  final spt = 60 / proj['bpm'] / 480 * sr;
  num end = 0;
  for (final t in proj['tracks']) {
    for (final n in t['notes']) {
      end = max(end, n['pos'] + n['dur']);
    }
  }
  if (end == 0) end = 480;
  final buf = Float64List((end * spt).toInt() + sr ~/ 2);
  for (final t in proj['tracks']) {
    for (final n in t['notes']) {
      if (silent(n['lyric'])) continue;
      final y = voices[t['voice'] ?? '']!.note(n['lyric'], 440 * pow(2, (n['tone'] - 69) / 12).toDouble(), (n['dur'] * spt).toInt());
      var peak = 1e-6;
      for (final v in y) {
        peak = max(peak, v.abs());
      }
      final p = (n['pos'] * spt).toInt(), gain = 0.5 * t['volume'] / peak;
      for (var i = 0; i < y.length && p + i < buf.length; i++) {
        buf[p + i] += y[i] * gain;
      }
    }
  }
  var peak = 1e-6;
  for (final v in buf) {
    peak = max(peak, v.abs());
  }
  final k = min(1.0, 0.95 / peak);
  final size = buf.length * 2;
  final d = ByteData(44 + size);
  void tag(int o, String s) => d.buffer.asUint8List().setAll(o, s.codeUnits);
  void u32(int o, int v) => d.setUint32(o, v, Endian.little);
  void u16(int o, int v) => d.setUint16(o, v, Endian.little);
  tag(0, 'RIFF'); u32(4, 36 + size); tag(8, 'WAVEfmt '); u32(16, 16); u16(20, 1); u16(22, 1);
  u32(24, sr); u32(28, sr * 2); u16(32, 2); u16(34, 16); tag(36, 'data'); u32(40, size);
  for (var i = 0; i < buf.length; i++) {
    d.setInt16(44 + i * 2, (buf[i] * k * 32767).toInt(), Endian.little);
  }
  File(out).writeAsBytesSync(d.buffer.asUint8List());
}

void save(Json proj, String path) => File(path).writeAsStringSync(const JsonEncoder.withIndent(' ').convert(proj));

Json openProject(String path) {
  final text = File(path).readAsStringSync().replaceFirst('\uFEFF', '');
  if (path.toLowerCase().endsWith('.dsynth')) {
    final Json p = jsonDecode(text);
    if (!p.containsKey('tracks')) {
      p['tracks'] = [track('Faixa 1', notes: p.remove('notes'), voice: p.remove('voice') ?? '')];
    }
    return p;
  }
  final u = loadYaml(text) as Map;
  final k = 480 / (u['resolution'] ?? 480);
  final parts = [...?(u['voice_parts'] as List?)]..sort((a, b) => (a['position'] ?? 0).compareTo(b['position'] ?? 0));
  var total = max(1, (u['tracks'] as List?)?.length ?? 0);
  for (final x in parts) {
    total = max(total, (x['track_no'] ?? 0) + 1);
  }
  final tracks = [for (var i = 0; i < total; i++) track('Faixa ${i + 1}')];
  for (final part in parts) {
    final List notes = tracks[part['track_no'] ?? 0]['notes'];
    final src = [...?(part['notes'] as List?)]..sort((a, b) => a['position'].compareTo(b['position']));
    for (final n in src) {
      final pos = (((part['position'] ?? 0) + n['position']) * k).toInt(), dur = (n['duration'] * k).toInt();
      final lyric = '${n['lyric']}';
      if (lyric.startsWith('+') && notes.isNotEmpty) {
        notes.last['dur'] = pos + dur - notes.last['pos'];
      } else {
        notes.add(<String, dynamic>{'pos': pos, 'dur': dur, 'tone': n['tone'], 'lyric': lyric});
      }
    }
  }
  final tempos = u['tempos'] as List?;
  final first = tempos == null || tempos.isEmpty ? null : tempos.first['bpm'];
  return {'version': 2, 'bpm': first ?? u['bpm'] ?? 120, 'tracks': tracks};
}

/// Aceita um .zip ou o informations.xml de um cantor.
String importVoice(String path, String dest) {
  final String target;
  if (path.toLowerCase().endsWith('.zip')) {
    target = join(dest, stem(path));
    for (final f in ZipDecoder().decodeBytes(File(path).readAsBytesSync())) {
      if (!f.isFile || f.name.split(RegExp(r'[/\\]')).contains('..')) continue;
      File('$target/${f.name}')
        ..createSync(recursive: true)
        ..writeAsBytesSync(f.content as List<int>);
    }
  } else {
    final src = File(path).parent;
    target = join(dest, base(src.path));
    for (final f in src.listSync(recursive: true).whereType<File>()) {
      final to = '$target${f.path.substring(src.path.length)}';
      File(to).parent.createSync(recursive: true);
      f.copySync(to);
    }
  }
  for (final f in Directory(target).listSync(recursive: true).whereType<File>()) {
    if (base(f.path) == 'informations.xml') return f.parent.path;
  }
  throw const FormatException('informations.xml não encontrado');
}
