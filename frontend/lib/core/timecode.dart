/// Matemática determinística de frames, timebase e NTSC.
class TimecodeMath {
  static const Set<int> _ntscTimebases = {24, 30, 60};

  static double effectiveFps(int timebase, {bool ntsc = false}) {
    if (timebase <= 0) {
      throw ArgumentError.value(timebase, 'timebase', 'Deve ser maior que zero');
    }
    if (ntsc && _ntscTimebases.contains(timebase)) {
      return timebase * 1000.0 / 1001.0;
    }
    return timebase.toDouble();
  }

  static int secondsToFrames(double seconds, int timebase, {bool ntsc = false}) {
    if (seconds < 0) {
      throw ArgumentError.value(seconds, 'seconds', 'Não pode ser negativo');
    }
    return (seconds * effectiveFps(timebase, ntsc: ntsc)).round();
  }

  static double framesToSeconds(int frames, int timebase, {bool ntsc = false}) {
    if (frames < 0) {
      throw ArgumentError.value(frames, 'frames', 'Não pode ser negativo');
    }
    return frames / effectiveFps(timebase, ntsc: ntsc);
  }

  static String framesToTimecode(int frames, int timebase) {
    if (frames < 0 || timebase <= 0) {
      throw ArgumentError('frames >= 0 e timebase > 0 são obrigatórios');
    }
    final ff = frames % timebase;
    final totalSeconds = frames ~/ timebase;
    final ss = totalSeconds % 60;
    final mm = (totalSeconds ~/ 60) % 60;
    final hh = totalSeconds ~/ 3600;
    String pad(int n) => n.toString().padLeft(2, '0');
    return '${pad(hh)}:${pad(mm)}:${pad(ss)}:${pad(ff)}';
  }
}
