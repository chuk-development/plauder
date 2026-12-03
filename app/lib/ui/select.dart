import 'package:material_ui/material_ui.dart';

import 'theme.dart';

class SelectOption<T> {
  const SelectOption(this.value, this.label, [this.detail]);
  final T value;
  final String label;
  final String? detail;
}

/// Select field: a quiet button with the current value and a chevron. The
/// menu lists each option with its explanation and a check on the chosen one.
class Select<T> extends StatefulWidget {
  const Select({
    super.key,
    required this.value,
    required this.options,
    required this.onChanged,
    this.width = 260,
  });
  final T value;
  final List<SelectOption<T>> options;
  final ValueChanged<T> onChanged;
  final double width;

  /// `plauder ui --open-select`: open the first select on start (screenshots).
  static bool openFirstOnStart = false;

  @override
  State<Select<T>> createState() => _SelectState<T>();
}

class _SelectState<T> extends State<Select<T>> {
  final _menu = MenuController();
  bool _hover = false;

  @override
  void initState() {
    super.initState();
    if (Select.openFirstOnStart) {
      Select.openFirstOnStart = false;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        Future<void>.delayed(const Duration(milliseconds: 500), _menu.open);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final current = widget.options.firstWhere(
      (o) => o.value == widget.value,
      orElse: () => widget.options.first,
    );
    return MenuAnchor(
      controller: _menu,
      alignmentOffset: const Offset(0, 6),
      style: MenuStyle(
        backgroundColor: const WidgetStatePropertyAll(Palette.raised),
        surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
        elevation: const WidgetStatePropertyAll(8),
        shadowColor: const WidgetStatePropertyAll(Color(0xAA000000)),
        padding: const WidgetStatePropertyAll(EdgeInsets.all(6)),
        minimumSize: WidgetStatePropertyAll(Size(widget.width, 0)),
        maximumSize: WidgetStatePropertyAll(Size(widget.width + 80, 480)),
        side: const WidgetStatePropertyAll(BorderSide(color: Palette.line)),
        shape: WidgetStatePropertyAll(
          RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        ),
      ),
      menuChildren: [
        for (final o in widget.options)
          MenuItemButton(
            onPressed: () => widget.onChanged(o.value),
            style: ButtonStyle(
              padding: const WidgetStatePropertyAll(
                EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              ),
              minimumSize: WidgetStatePropertyAll(Size(widget.width - 12, 40)),
              shape: WidgetStatePropertyAll(
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(7)),
              ),
              backgroundColor: WidgetStateProperty.resolveWith(
                (s) =>
                    s.contains(WidgetState.hovered) ||
                        s.contains(WidgetState.focused)
                    ? const Color(0xFF222222)
                    : Colors.transparent,
              ),
              overlayColor: const WidgetStatePropertyAll(Colors.transparent),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: 18,
                  height: 20,
                  child: o.value == widget.value
                      ? const Icon(
                          Icons.check_rounded,
                          size: 16,
                          color: Palette.accent,
                        )
                      : null,
                ),
                const SizedBox(width: 8),
                Flexible(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        o.label,
                        style: const TextStyle(
                          fontSize: 13,
                          height: 20 / 13,
                          color: Palette.ink,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                      if (o.detail != null)
                        Text(
                          o.detail!,
                          style: const TextStyle(
                            fontSize: 12,
                            height: 1.35,
                            color: Palette.muted,
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
      ],
      builder: (context, controller, _) => MouseRegion(
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          onTap: () =>
              controller.isOpen ? controller.close() : controller.open(),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 120),
            width: widget.width,
            height: 38,
            padding: const EdgeInsets.only(left: 12, right: 8),
            decoration: BoxDecoration(
              color: _hover || controller.isOpen
                  ? const Color(0xFF1D1D1D)
                  : Palette.raised,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(
                color: controller.isOpen ? Palette.accent : Palette.line,
              ),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Expanded(
                  child: Text(
                    current.label,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 13, color: Palette.ink),
                  ),
                ),
                Icon(
                  controller.isOpen
                      ? Icons.keyboard_arrow_up_rounded
                      : Icons.keyboard_arrow_down_rounded,
                  size: 18,
                  color: Palette.muted,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
