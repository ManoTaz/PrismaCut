import 'package:flutter/material.dart' hide ShortcutManager;
import 'package:flutter/services.dart';

import '../core/theme.dart';
import '../state/shortcut_manager.dart';

class ShortcutsDialog extends StatefulWidget {
  const ShortcutsDialog({super.key, required this.manager});

  final ShortcutManager manager;

  @override
  State<ShortcutsDialog> createState() => _ShortcutsDialogState();
}

class _ShortcutsDialogState extends State<ShortcutsDialog> {
  ShortcutAction? _listeningAction;
  final FocusNode _captureFocus = FocusNode();
  String _searchQuery = '';

  @override
  void dispose() {
    _captureFocus.dispose();
    super.dispose();
  }

  void _startListening(ShortcutAction action) {
    setState(() => _listeningAction = action);
    _captureFocus.requestFocus();
  }

  KeyEventResult _handleKey(FocusNode node, KeyEvent event) {
    if (_listeningAction == null || event is! KeyDownEvent) {
      return KeyEventResult.ignored;
    }

    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.controlLeft ||
        key == LogicalKeyboardKey.controlRight ||
        key == LogicalKeyboardKey.shiftLeft ||
        key == LogicalKeyboardKey.shiftRight ||
        key == LogicalKeyboardKey.altLeft ||
        key == LogicalKeyboardKey.altRight ||
        key == LogicalKeyboardKey.metaLeft ||
        key == LogicalKeyboardKey.metaRight) {
      return KeyEventResult.handled;
    }

    if (key == LogicalKeyboardKey.escape) {
      setState(() => _listeningAction = null);
      return KeyEventResult.handled;
    }

    final hw = HardwareKeyboard.instance;
    final activator = SingleActivator(
      key,
      control: hw.isControlPressed,
      shift: hw.isShiftPressed,
      alt: hw.isAltPressed,
      meta: hw.isMetaPressed,
    );
    widget.manager.setShortcut(_listeningAction!, activator);
    setState(() => _listeningAction = null);
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    return Focus(
      focusNode: _captureFocus,
      onKeyEvent: _handleKey,
      child: AlertDialog(
        title: Row(
          children: [
            const Icon(Icons.keyboard, size: 18, color: EditorTheme.textSecondary),
            const SizedBox(width: 8),
            const Expanded(
              child: Text(
                'Mapa de Atalhos',
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                  color: EditorTheme.textPrimary,
                ),
              ),
            ),
            TextButton(
              onPressed: () {
                widget.manager.resetDefaults();
                setState(() => _listeningAction = null);
              },
              child: const Text('Restaurar Padrões', style: TextStyle(fontSize: 11)),
            ),
          ],
        ),
        content: SizedBox(
          width: 480,
          height: 460,
          child: ListenableBuilder(
            listenable: widget.manager,
            builder: (context, _) {
              final allBindings = widget.manager.bindings;
              final countByLabel = <String, int>{};
              for (final act in allBindings.values) {
                final k = ShortcutManager.formatActivator(act);
                countByLabel[k] = (countByLabel[k] ?? 0) + 1;
              }
              final filtered = ShortcutAction.values
                  .where((a) =>
                      _searchQuery.isEmpty ||
                      a.label.toLowerCase().contains(_searchQuery.toLowerCase()))
                  .toList();

              return Column(
                children: [
                  TextField(
                    style: const TextStyle(fontSize: 12, color: EditorTheme.textPrimary),
                    decoration: const InputDecoration(
                      hintText: 'Buscar atalho...',
                      prefixIcon: Icon(Icons.search, size: 16, color: EditorTheme.textMuted),
                      prefixIconConstraints: BoxConstraints(minWidth: 30, minHeight: 30),
                      isDense: true,
                    ),
                    onChanged: (v) => setState(() => _searchQuery = v),
                  ),
                  const SizedBox(height: 8),
                  Expanded(
                    child: ListView.separated(
                      itemCount: filtered.length,
                      separatorBuilder: (_, _) => const Divider(height: 1),
                      itemBuilder: (context, idx) {
                        final action = filtered[idx];
                        final isListening = _listeningAction == action;
                        final label = ShortcutManager.formatActivator(widget.manager.activatorFor(action));
                        final hasConflict = (countByLabel[label] ?? 0) > 1;

                        return ListTile(
                          dense: true,
                          visualDensity: VisualDensity.compact,
                          contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                          title: Text(
                            action.label,
                            style: const TextStyle(fontSize: 12, color: EditorTheme.textPrimary),
                          ),
                          subtitle: hasConflict
                              ? const Text(
                                  'Conflito: tecla atribuída a outra ação',
                                  style: TextStyle(fontSize: 10, color: Colors.redAccent),
                                )
                              : null,
                          trailing: OutlinedButton(
                            onPressed: () => _startListening(action),
                            style: OutlinedButton.styleFrom(
                              backgroundColor: EditorTheme.bgDark,
                              side: BorderSide(
                                color: isListening
                                    ? EditorTheme.accentAmber
                                    : (hasConflict ? Colors.redAccent : EditorTheme.border),
                              ),
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                              minimumSize: const Size(0, 26),
                            ),
                            child: Text(
                              isListening ? 'Pressione uma tecla...' : label,
                              style: TextStyle(
                                fontSize: 11,
                                fontFamily: 'monospace',
                                color: isListening
                                    ? EditorTheme.accentAmber
                                    : (hasConflict ? Colors.redAccent : EditorTheme.textPrimary),
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                ],
              );
            },
          ),
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Fechar'),
          ),
        ],
      ),
    );
  }
}
