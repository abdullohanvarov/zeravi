import 'dart:math' as math;

// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import 'theme.dart';

String humanBytes(num? bytes) {
  if (bytes == null) return '–';
  const units = ['B', 'KB', 'MB', 'GB', 'TB'];
  var value = bytes.toDouble();
  var unit = 0;
  while (value >= 1024 && unit < units.length - 1) {
    value /= 1024;
    unit++;
  }
  return '${value.toStringAsFixed(unit == 0 || value >= 100 ? 0 : 1)} ${units[unit]}';
}

/// Compact icon button with a mandatory tooltip.
class Act extends StatelessWidget {
  const Act(
    this.icon,
    this.tooltip,
    this.onPressed, {
    super.key,
    this.selected = false,
    this.color,
  });
  final IconData icon;
  final String tooltip;
  final VoidCallback? onPressed;
  final bool selected;
  final Color? color;
  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: tooltip,
    onPressed: onPressed,
    style: selected
        ? IconButton.styleFrom(
            backgroundColor: context.z.accent.withValues(alpha: .16),
            foregroundColor: context.z.accent,
          )
        : color == null
        ? null
        : IconButton.styleFrom(foregroundColor: color),
    icon: Icon(icon),
  );
}

class StatusDot extends StatelessWidget {
  const StatusDot(this.color, {super.key, this.size = 8, this.hollow = false});
  final Color color;
  final double size;
  final bool hollow;
  @override
  Widget build(BuildContext context) => Container(
    width: size,
    height: size,
    decoration: BoxDecoration(
      shape: BoxShape.circle,
      color: hollow ? null : color,
      border: hollow ? Border.all(color: color, width: 1.5) : null,
    ),
  );
}

class Pill extends StatelessWidget {
  const Pill(this.text, this.color, {super.key});
  final String text;
  final Color color;
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
    decoration: BoxDecoration(
      color: color.withValues(alpha: .14),
      borderRadius: BorderRadius.circular(4),
    ),
    child: Text(
      text,
      maxLines: 1,
      style: TextStyle(
        fontSize: 12,
        height: 1.2,
        fontWeight: FontWeight.w500,
        color: color,
      ),
    ),
  );
}

class Panel extends StatelessWidget {
  const Panel({super.key, required this.child, this.padding});
  final Widget child;
  final EdgeInsets? padding;
  @override
  Widget build(BuildContext context) => Container(
    padding: padding ?? const EdgeInsets.all(16),
    decoration: BoxDecoration(
      color: context.z.surface,
      border: Border.all(color: context.z.line),
      borderRadius: BorderRadius.circular(6),
    ),
    child: child,
  );
}

class EmptyState extends StatelessWidget {
  const EmptyState(this.icon, this.title, this.body, {super.key, this.action});
  final IconData icon;
  final String title, body;
  final Widget? action;
  @override
  Widget build(BuildContext context) => Center(
    child: SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 380),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 30, color: context.z.muted),
            const SizedBox(height: 14),
            Text(
              title,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 6),
            Text(
              body,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodySmall,
            ),
            if (action != null) ...[const SizedBox(height: 18), action!],
          ],
        ),
      ),
    ),
  );
}

class SearchBox extends StatelessWidget {
  const SearchBox({
    super.key,
    required this.hint,
    required this.onChanged,
    this.controller,
    this.focusNode,
    this.width = 220,
  });
  final String hint;
  final ValueChanged<String> onChanged;
  final TextEditingController? controller;
  final FocusNode? focusNode;
  final double? width;
  @override
  Widget build(BuildContext context) => SizedBox(
    width: width,
    height: 32,
    child: TextField(
      controller: controller,
      focusNode: focusNode,
      onChanged: onChanged,
      style: const TextStyle(fontSize: 13),
      decoration: InputDecoration(
        hintText: hint,
        contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 9),
        prefixIcon: Icon(Icons.search, size: 16, color: context.z.muted),
        prefixIconConstraints: const BoxConstraints(minWidth: 32),
      ),
    ),
  );
}

/// Row used by the process, service, container and tunnel lists.
class HoverRow extends StatefulWidget {
  const HoverRow({
    super.key,
    required this.child,
    this.onTap,
    this.selected = false,
    this.height = 38,
  });
  final Widget child;
  final VoidCallback? onTap;
  final bool selected;
  final double height;
  @override
  State<HoverRow> createState() => _HoverRowState();
}

class _HoverRowState extends State<HoverRow> {
  bool hover = false;
  @override
  Widget build(BuildContext context) => MouseRegion(
    onEnter: (_) => setState(() => hover = true),
    onExit: (_) => setState(() => hover = false),
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: widget.onTap,
      child: Container(
        height: widget.height,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        color: widget.selected
            ? context.z.accent.withValues(alpha: .13)
            : hover
            ? context.z.raised.withValues(alpha: .6)
            : null,
        child: widget.child,
      ),
    ),
  );
}

/// Splitter with drag and double-click reset. [axis] is the drag direction.
class Splitter extends StatefulWidget {
  const Splitter({
    super.key,
    required this.label,
    required this.onDelta,
    required this.onEnd,
    required this.onReset,
    this.axis = Axis.horizontal,
  });
  final String label;
  final ValueChanged<double> onDelta;
  final VoidCallback onEnd, onReset;
  final Axis axis;
  @override
  State<Splitter> createState() => _SplitterState();
}

class _SplitterState extends State<Splitter> {
  bool hover = false;
  @override
  Widget build(BuildContext context) {
    final horizontal = widget.axis == Axis.horizontal;
    void update(DragUpdateDetails details) =>
        widget.onDelta(horizontal ? details.delta.dx : details.delta.dy);
    final line = hover ? 3.0 : 1.0;
    return Semantics(
      label: '${widget.label}. Double-click to reset.',
      child: MouseRegion(
        cursor: horizontal
            ? SystemMouseCursors.resizeColumn
            : SystemMouseCursors.resizeRow,
        onEnter: (_) => setState(() => hover = true),
        onExit: (_) => setState(() => hover = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onHorizontalDragUpdate: horizontal ? update : null,
          onHorizontalDragEnd: horizontal ? (_) => widget.onEnd() : null,
          onVerticalDragUpdate: horizontal ? null : update,
          onVerticalDragEnd: horizontal ? null : (_) => widget.onEnd(),
          onDoubleTap: widget.onReset,
          child: SizedBox(
            width: horizontal ? 7 : null,
            height: horizontal ? null : 7,
            child: Center(
              child: Container(
                width: horizontal ? line : double.infinity,
                height: horizontal ? double.infinity : line,
                color: hover ? context.z.accent : context.z.line,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Time series that keeps gaps for missing samples.
class Sparkline extends StatelessWidget {
  const Sparkline(
    this.series, {
    super.key,
    required this.colors,
    this.maximum,
    this.capacity = 60,
  });
  final List<List<double?>> series;
  final List<Color> colors;

  /// Fixed top of the scale, or null to fit the data.
  final double? maximum;
  final int capacity;
  @override
  Widget build(BuildContext context) => CustomPaint(
    size: Size.infinite,
    painter: _SparkPainter(
      [for (final values in series) List.of(values)],
      colors,
      context.z.line,
      maximum,
      capacity,
    ),
  );
}

class _SparkPainter extends CustomPainter {
  _SparkPainter(
    this.series,
    this.colors,
    this.grid,
    this.maximum,
    this.capacity,
  );
  final List<List<double?>> series;
  final List<Color> colors;
  final Color grid;
  final double? maximum;
  final int capacity;
  @override
  void paint(Canvas canvas, Size size) {
    final rule = Paint()..color = grid;
    for (final part in [0.0, .5, 1.0]) {
      final y = (size.height - 1) * part + .5;
      canvas.drawLine(Offset(0, y), Offset(size.width, y), rule);
    }
    final top = math.max(
      1.0,
      maximum ??
          series
                  .expand((values) => values)
                  .whereType<double>()
                  .fold<double>(0, math.max) *
              1.15,
    );
    for (var s = 0; s < series.length; s++) {
      final values = series[s];
      final segments = <List<Offset>>[[]];
      for (var i = 0; i < values.length; i++) {
        final value = values[i];
        if (value == null) {
          if (segments.last.isNotEmpty) segments.add([]);
          continue;
        }
        segments.last.add(
          Offset(
            // Room for the dot on the newest reading.
            (capacity - values.length + i) / (capacity - 1) * (size.width - 5),
            size.height * (1 - (value / top).clamp(0, 1)),
          ),
        );
      }
      for (final points in segments.where((points) => points.isNotEmpty)) {
        final line = Path()..addPolygon(points, false);
        final area = Path.from(line)
          ..lineTo(points.last.dx, size.height)
          ..lineTo(points.first.dx, size.height)
          ..close();
        canvas.drawPath(area, Paint()..color = colors[s].withValues(alpha: .1));
        canvas.drawPath(
          line,
          Paint()
            ..color = colors[s]
            ..strokeWidth = 1.6
            ..strokeJoin = StrokeJoin.round
            ..style = PaintingStyle.stroke,
        );
        canvas.drawCircle(points.last, 2.4, Paint()..color = colors[s]);
      }
    }
  }

  @override
  bool shouldRepaint(_SparkPainter old) => true;
}

class Meter extends StatelessWidget {
  const Meter(this.fraction, {super.key, this.height = 5});
  final double fraction;
  final double height;
  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(height),
    child: LinearProgressIndicator(
      value: fraction.clamp(0, 1),
      minHeight: height,
      color: context.z.load(fraction),
      backgroundColor: context.z.raised,
    ),
  );
}

Future<bool> confirmDialog(
  BuildContext context,
  String title,
  String body, {
  required String action,
  bool danger = false,
}) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: SizedBox(width: 420, child: Text(body)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            autofocus: !danger,
            style: danger
                ? FilledButton.styleFrom(
                    backgroundColor: context.z.bad,
                    foregroundColor: context.z.canvas,
                  )
                : null,
            onPressed: () => Navigator.pop(context, true),
            child: Text(action),
          ),
        ],
      ),
    ) ??
    false;

Future<String?> promptDialog(
  BuildContext context,
  String title, {
  required String label,
  required String action,
  String initial = '',
  String? helper,
  bool mono = false,
  String? Function(String?)? validator,
}) => showDialog<String>(
  context: context,
  builder: (_) => _PromptDialog(
    title: title,
    label: label,
    action: action,
    initial: initial,
    helper: helper,
    mono: mono,
    validator: validator,
  ),
);

class _PromptDialog extends StatefulWidget {
  const _PromptDialog({
    required this.title,
    required this.label,
    required this.action,
    required this.initial,
    required this.helper,
    required this.mono,
    required this.validator,
  });
  final String title, label, action, initial;
  final String? helper;
  final bool mono;
  final String? Function(String?)? validator;
  @override
  State<_PromptDialog> createState() => _PromptDialogState();
}

class _PromptDialogState extends State<_PromptDialog> {
  final form = GlobalKey<FormState>();
  late final controller = TextEditingController(text: widget.initial);

  @override
  void initState() {
    super.initState();
    // Preselect the name but keep the extension, as file managers do.
    final dot = widget.initial.lastIndexOf('.');
    controller.selection = TextSelection(
      baseOffset: 0,
      extentOffset: dot > 0 ? dot : widget.initial.length,
    );
  }

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  void submit() {
    if (form.currentState!.validate()) Navigator.pop(context, controller.text);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.title),
    content: SizedBox(
      width: 400,
      child: Form(
        key: form,
        child: TextFormField(
          controller: controller,
          autofocus: true,
          validator: widget.validator,
          style: TextStyle(
            fontSize: 13,
            fontFamily: widget.mono ? monoFont : null,
          ),
          decoration: InputDecoration(
            labelText: widget.label,
            helperText: widget.helper,
          ),
          onFieldSubmitted: (_) => submit(),
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(onPressed: submit, child: Text(widget.action)),
    ],
  );
}

/// Shows a menu at a pointer position.
Future<T?> menuAt<T>(
  BuildContext context,
  Offset position,
  List<PopupMenuEntry<T>> items,
) {
  final overlay = Overlay.of(context).context.findRenderObject()! as RenderBox;
  return showMenu<T>(
    context: context,
    position: RelativeRect.fromRect(
      overlay.globalToLocal(position) & const Size(1, 1),
      Offset.zero & overlay.size,
    ),
    items: items,
  );
}

PopupMenuItem<T> menuItem<T>(
  T value,
  IconData icon,
  String text, {
  String? shortcut,
  bool enabled = true,
  Color? color,
}) => PopupMenuItem<T>(
  value: value,
  enabled: enabled,
  height: 34,
  child: Builder(
    builder: (context) => Row(
      children: [
        Icon(icon, size: 16, color: color ?? context.z.muted),
        const SizedBox(width: 10),
        Expanded(
          child: Text(text, style: TextStyle(color: color)),
        ),
        if (shortcut != null) ...[
          const SizedBox(width: 20),
          Text(
            shortcut,
            style: TextStyle(fontSize: 12, color: context.z.muted),
          ),
        ],
      ],
    ),
  ),
);
