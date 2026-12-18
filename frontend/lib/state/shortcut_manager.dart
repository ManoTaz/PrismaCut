import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/preferences_service.dart';

enum ShortcutAction {
  playPause('Play / Pause'),
  shuttleReverse('Retroceder (J)'),
  shuttleStop('Parar (K)'),
  shuttleForward('Acelerar (L)'),
  stepBackward('Voltar 1 Frame'),
  stepForward('Avançar 1 Frame'),
  jumpPreviousCut('Corte Anterior'),
  jumpNextCut('Próximo Corte'),
  toolSelect('Ferramenta Seleção'),
  toolRazor('Ferramenta Navalha'),
  splitAllAtPlayhead('Cortar Todos na Agulha'),
  undo('Desfazer'),
  redo('Refazer'),
  linkUnlink('Vincular / Desvincular Selecionados'),
  deleteSelected('Remover Selecionados'),
  rippleDeleteSelected('Remover e Fechar Lacuna (Ripple)'),
  zoomIn('Zoom +'),
  zoomOut('Zoom -'),
  markIn('Marcar In (Trecho)'),
  markOut('Marcar Out (Trecho)'),
  clearInOutRange('Limpar Seleção I/O'),
  trimStartToPlayhead('Aparar Início até Agulha (Q)'),
  trimEndToPlayhead('Aparar Fim até Agulha (W)'),
  camera1('Multicam: Câmera 1'),
  camera2('Multicam: Câmera 2'),
  camera3('Multicam: Câmera 3'),
  camera4('Multicam: Câmera 4'),
  camera5('Multicam: Câmera 5'),
  camera6('Multicam: Câmera 6'),
  camera7('Multicam: Câmera 7'),
  camera8('Multicam: Câmera 8'),
  camera9('Multicam: Câmera 9'),
  addMarker('Adicionar Marcador no Clipe (M)'),
  labelIris('Label: Iris'),
  labelMango('Label: Mango'),
  labelGreen('Label: Green'),
  labelRose('Label: Rose'),
  labelClear('Label: Limpar Cor'),
  saveProject('Salvar Projeto (Ctrl+S)'),
  copyClips('Copiar Clipes (Ctrl+C)'),
  pasteClips('Colar Clipes (Ctrl+V)'),
  duplicateClips('Duplicar Clipes (Ctrl+D)'),
  selectAll('Selecionar Todos (Ctrl+A)'),
  clearSelection('Limpar Seleção (Esc)'),
  toggleDisableClip('Ativar / Desativar Clipe (Shift+E)'),
  zoomToFit('Ajustar Zoom à Timeline (\\)'),
  goToStart('Ir para o Início (Home)'),
  goToEnd('Ir para o Fim (End)'),
  liftRange('Levantar Trecho I/O (;)'),
  extractRange("Extrair Trecho I/O (')"),
  nudgeLeft('Mover Clipe -1 Frame (,)'),
  nudgeRight('Mover Clipe +1 Frame (.)'),
  toggleSnapping('Ativar / Desativar Snap (N)'),
  toggleLoop('Ativar / Desativar Loop (Alt+L)'),
  rippleTrimStartToPlayhead('Ripple Aparar Início até Agulha (Shift+Q)'),
  rippleTrimEndToPlayhead('Ripple Aparar Fim até Agulha (Shift+W)'),
  jumpPreviousMarker('Marcador Anterior (Shift+↑)'),
  jumpNextMarker('Próximo Marcador (Shift+↓)'),
  toolTrackSelect('Selecionar Faixa à Frente/Atrás (A)');

  const ShortcutAction(this.label);
  final String label;
}

class ShortcutManager extends ChangeNotifier {
  ShortcutManager() : _bindings = _defaultBindings();

  static Map<ShortcutAction, SingleActivator> _defaultBindings() => {
        ShortcutAction.playPause: const SingleActivator(LogicalKeyboardKey.space),
        ShortcutAction.shuttleReverse: const SingleActivator(LogicalKeyboardKey.keyJ),
        ShortcutAction.shuttleStop: const SingleActivator(LogicalKeyboardKey.keyK),
        ShortcutAction.shuttleForward: const SingleActivator(LogicalKeyboardKey.keyL),
        ShortcutAction.stepBackward: const SingleActivator(LogicalKeyboardKey.arrowLeft),
        ShortcutAction.stepForward: const SingleActivator(LogicalKeyboardKey.arrowRight),
        ShortcutAction.jumpPreviousCut: const SingleActivator(LogicalKeyboardKey.arrowUp),
        ShortcutAction.jumpNextCut: const SingleActivator(LogicalKeyboardKey.arrowDown),
        ShortcutAction.toolSelect: const SingleActivator(LogicalKeyboardKey.keyV),
        ShortcutAction.toolRazor: const SingleActivator(LogicalKeyboardKey.keyC),
        ShortcutAction.toolTrackSelect: const SingleActivator(LogicalKeyboardKey.keyA),
        ShortcutAction.splitAllAtPlayhead: const SingleActivator(LogicalKeyboardKey.keyS),
        ShortcutAction.undo: const SingleActivator(LogicalKeyboardKey.keyZ, control: true),
        ShortcutAction.redo: const SingleActivator(LogicalKeyboardKey.keyY, control: true),
        ShortcutAction.linkUnlink: const SingleActivator(LogicalKeyboardKey.keyL, control: true),
        ShortcutAction.deleteSelected: const SingleActivator(LogicalKeyboardKey.delete),
        ShortcutAction.rippleDeleteSelected: const SingleActivator(LogicalKeyboardKey.delete, shift: true),
        ShortcutAction.zoomIn: const SingleActivator(LogicalKeyboardKey.equal),
        ShortcutAction.zoomOut: const SingleActivator(LogicalKeyboardKey.minus),
        ShortcutAction.markIn: const SingleActivator(LogicalKeyboardKey.keyI),
        ShortcutAction.markOut: const SingleActivator(LogicalKeyboardKey.keyO),
        ShortcutAction.clearInOutRange: const SingleActivator(LogicalKeyboardKey.keyX, alt: true),
        ShortcutAction.trimStartToPlayhead: const SingleActivator(LogicalKeyboardKey.keyQ),
        ShortcutAction.trimEndToPlayhead: const SingleActivator(LogicalKeyboardKey.keyW),
        ShortcutAction.camera1: const SingleActivator(LogicalKeyboardKey.digit1),
        ShortcutAction.camera2: const SingleActivator(LogicalKeyboardKey.digit2),
        ShortcutAction.camera3: const SingleActivator(LogicalKeyboardKey.digit3),
        ShortcutAction.camera4: const SingleActivator(LogicalKeyboardKey.digit4),
        ShortcutAction.camera5: const SingleActivator(LogicalKeyboardKey.digit5),
        ShortcutAction.camera6: const SingleActivator(LogicalKeyboardKey.digit6),
        ShortcutAction.camera7: const SingleActivator(LogicalKeyboardKey.digit7),
        ShortcutAction.camera8: const SingleActivator(LogicalKeyboardKey.digit8),
        ShortcutAction.camera9: const SingleActivator(LogicalKeyboardKey.digit9),
        ShortcutAction.addMarker: const SingleActivator(LogicalKeyboardKey.keyM),
        ShortcutAction.labelIris: const SingleActivator(LogicalKeyboardKey.digit1, alt: true),
        ShortcutAction.labelMango: const SingleActivator(LogicalKeyboardKey.digit2, alt: true),
        ShortcutAction.labelGreen: const SingleActivator(LogicalKeyboardKey.digit3, alt: true),
        ShortcutAction.labelRose: const SingleActivator(LogicalKeyboardKey.digit4, alt: true),
        ShortcutAction.labelClear: const SingleActivator(LogicalKeyboardKey.digit0, alt: true),
        ShortcutAction.saveProject: const SingleActivator(LogicalKeyboardKey.keyS, control: true),
        ShortcutAction.copyClips: const SingleActivator(LogicalKeyboardKey.keyC, control: true),
        ShortcutAction.pasteClips: const SingleActivator(LogicalKeyboardKey.keyV, control: true),
        ShortcutAction.duplicateClips: const SingleActivator(LogicalKeyboardKey.keyD, control: true),
        ShortcutAction.selectAll: const SingleActivator(LogicalKeyboardKey.keyA, control: true),
        ShortcutAction.clearSelection: const SingleActivator(LogicalKeyboardKey.escape),
        ShortcutAction.toggleDisableClip: const SingleActivator(LogicalKeyboardKey.keyE, shift: true),
        ShortcutAction.zoomToFit: const SingleActivator(LogicalKeyboardKey.backslash),
        ShortcutAction.goToStart: const SingleActivator(LogicalKeyboardKey.home),
        ShortcutAction.goToEnd: const SingleActivator(LogicalKeyboardKey.end),
        ShortcutAction.liftRange: const SingleActivator(LogicalKeyboardKey.semicolon),
        ShortcutAction.extractRange: const SingleActivator(LogicalKeyboardKey.quoteSingle),
        ShortcutAction.nudgeLeft: const SingleActivator(LogicalKeyboardKey.comma),
        ShortcutAction.nudgeRight: const SingleActivator(LogicalKeyboardKey.period),
        ShortcutAction.toggleSnapping: const SingleActivator(LogicalKeyboardKey.keyN),
        ShortcutAction.toggleLoop: const SingleActivator(LogicalKeyboardKey.keyL, alt: true),
        ShortcutAction.rippleTrimStartToPlayhead: const SingleActivator(LogicalKeyboardKey.keyQ, shift: true),
        ShortcutAction.rippleTrimEndToPlayhead: const SingleActivator(LogicalKeyboardKey.keyW, shift: true),
        ShortcutAction.jumpPreviousMarker: const SingleActivator(LogicalKeyboardKey.arrowUp, shift: true),
        ShortcutAction.jumpNextMarker: const SingleActivator(LogicalKeyboardKey.arrowDown, shift: true),
      };

  final Map<ShortcutAction, SingleActivator> _bindings;
  bool _disposed = false;

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  Map<ShortcutAction, SingleActivator> get bindings => Map.unmodifiable(_bindings);

  SingleActivator activatorFor(ShortcutAction action) => _bindings[action]!;

  Future<void> loadPersisted() async {
    final saved = await PreferencesService.loadShortcuts();
    if (_disposed || saved.isEmpty) return;
    for (final action in ShortcutAction.values) {
      final act = saved[action.name];
      if (act != null) _bindings[action] = act;
    }
    notifyListeners();
  }

  void _persist() {
    PreferencesService.saveShortcuts({
      for (final e in _bindings.entries) e.key.name: e.value,
    });
  }

  void setShortcut(ShortcutAction action, SingleActivator activator) {
    _bindings[action] = activator;
    _persist();
    notifyListeners();
  }

  void resetDefaults() {
    _bindings
      ..clear()
      ..addAll(_defaultBindings());
    _persist();
    notifyListeners();
  }

  static String formatActivator(SingleActivator act) {
    final parts = <String>[];
    if (act.control) parts.add('Ctrl');
    if (act.alt) parts.add('Alt');
    if (act.shift) parts.add('Shift');
    if (act.meta) parts.add('Meta');
    parts.add(_keyLabel(act.trigger));
    return parts.join(' + ');
  }

  static String _keyLabel(LogicalKeyboardKey key) {
    if (key == LogicalKeyboardKey.space) return 'Space';
    if (key == LogicalKeyboardKey.arrowLeft) return '←';
    if (key == LogicalKeyboardKey.arrowRight) return '→';
    if (key == LogicalKeyboardKey.arrowUp) return '↑';
    if (key == LogicalKeyboardKey.arrowDown) return '↓';
    if (key == LogicalKeyboardKey.delete) return 'Delete';
    if (key == LogicalKeyboardKey.escape) return 'Esc';
    if (key == LogicalKeyboardKey.home) return 'Home';
    if (key == LogicalKeyboardKey.end) return 'End';
    if (key == LogicalKeyboardKey.backslash) return r'\';
    if (key == LogicalKeyboardKey.semicolon) return ';';
    if (key == LogicalKeyboardKey.quoteSingle) return "'";
    if (key == LogicalKeyboardKey.comma) return ',';
    if (key == LogicalKeyboardKey.period) return '.';
    if (key == LogicalKeyboardKey.equal) return '=';
    if (key == LogicalKeyboardKey.minus) return '-';
    return key.keyLabel.isEmpty ? 'Key' : key.keyLabel.toUpperCase();
  }
}
