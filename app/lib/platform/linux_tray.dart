import 'dart:async';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:tray_manager/tray_manager.dart';

import '../recorder.dart';
import 'linux_host.dart';

/// Tray icon of the Linux service: shows the state, starts and stops a
/// dictation, opens the app window, quits. tray_manager 0.9 (nativeapi),
/// same use as chuk_chat's system_tray_service_io.dart.
class LinuxTray {
  static final LinuxTray instance = LinuxTray._();
  LinuxTray._();

  // Native handles: a garbage-collected TrayIcon removes the icon.
  TrayIcon? _tray;
  final Map<String, Image> _images = {};
  Menu? _menu;
  final List<MenuItem> _items = [];
  OverlayStatus? _shown;

  String _asset(String name) => p.join(
    p.dirname(Platform.resolvedExecutable),
    'data/flutter_assets/assets/tray/$name.png',
  );

  Image? _image(String name) => _images[name] ??=
      Image.fromFile(_asset(name)) ?? (throw StateError(name));

  Future<void> start() async {
    final tray = TrayIcon.create();
    if (tray == null) throw StateError('no tray icon');
    _tray = tray;
    // Without a trigger the item exports no menu on Linux (see chuk_chat).
    tray.setContextMenuTrigger(ContextMenuTrigger.rightClicked);
    tray.addListener((event) {
      if (event is TrayIconClickedEvent) _toggle();
    });
    _update();
    tray.setVisible(true);
    LinuxHost.status.addListener(_update);
  }

  void _update() {
    final tray = _tray;
    final s = LinuxHost.status.value;
    if (tray == null || s == _shown) return;
    _shown = s;
    tray.icon = _image(switch (s) {
      OverlayStatus.recording => 'recording',
      OverlayStatus.busy => 'processing',
      _ => 'idle',
    });
    tray.setTooltip(switch (s) {
      OverlayStatus.recording => 'Plauder: recording',
      OverlayStatus.busy => 'Plauder: writing',
      _ => 'Plauder',
    });
    _buildMenu(recording: s == OverlayStatus.recording);
  }

  void _buildMenu({required bool recording}) {
    final menu = Menu.create();
    if (menu == null) return;
    final items = <MenuItem>[];
    void add(String label, void Function() action) {
      final item = MenuItem.createWithLabelAndType(label, MenuItemType.normal);
      if (item == null) return;
      item.addListener((e) {
        if (e is MenuItemClickedEvent) action();
      });
      menu.addItem(item);
      items.add(item);
    }

    add(recording ? 'Stop dictation' : 'Start dictation', _toggle);
    add('Open Plauder', () {
      Process.start(Platform.resolvedExecutable, [
        'ui',
      ], mode: ProcessStartMode.detached);
    });
    menu.addSeparator();
    add('Quit', () => exit(0));
    _tray?.setContextMenu(menu);

    final old = List.of(_items);
    final oldMenu = _menu;
    _menu = menu;
    _items
      ..clear()
      ..addAll(items);
    for (final i in old) {
      i.dispose();
    }
    oldMenu?.dispose();
  }

  void _toggle() {
    final d = Dictation.instance;
    if (d.state == DictationState.recording) {
      unawaited(LinuxHost.stopAndPaste());
    } else if (d.state == DictationState.idle) {
      unawaited(LinuxHost.startRecording());
    }
  }
}
