import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

/// Hands a downward pull at a scrollable's top edge to the player sheet.
class SheetPullDown extends StatefulWidget {
  const SheetPullDown({
    super.key,
    required this.child,
    this.onStart,
    this.onUpdate,
    this.onEnd,
    this.onCancel,
  });

  static const physics = ClampingScrollPhysics(
    parent: AlwaysScrollableScrollPhysics(),
  );

  final Widget child;
  final VoidCallback? onStart, onCancel;
  final ValueChanged<double>? onUpdate, onEnd;

  @override
  State<SheetPullDown> createState() => _SheetPullDownState();
}

class _SheetPullDownState extends State<SheetPullDown> {
  int? _pointer;
  VelocityTracker? _velocity;
  bool _pulling = false;

  void _finish({required bool cancelled}) {
    final velocity = _velocity?.getVelocity().pixelsPerSecond.dy ?? 0.0;
    final pulling = _pulling;
    _pointer = null;
    _velocity = null;
    _pulling = false;
    if (!pulling) return;
    if (cancelled) {
      widget.onCancel?.call();
    } else {
      widget.onEnd?.call(velocity);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (widget.onUpdate == null) return widget.child;
    return Listener(
      onPointerDown: (event) {
        if (_pointer != null) return;
        _pointer = event.pointer;
        _velocity = VelocityTracker.withKind(event.kind)
          ..addPosition(event.timeStamp, event.position);
      },
      onPointerMove: (event) {
        if (event.pointer != _pointer) return;
        _velocity?.addPosition(event.timeStamp, event.position);
        if (_pulling) widget.onUpdate?.call(event.delta.dy);
      },
      onPointerUp: (event) {
        if (event.pointer != _pointer) return;
        _velocity?.addPosition(event.timeStamp, event.position);
        _finish(cancelled: false);
      },
      onPointerCancel: (event) {
        if (event.pointer == _pointer) _finish(cancelled: true);
      },
      child: NotificationListener<OverscrollNotification>(
        onNotification: (notice) {
          if (!_pulling &&
              _pointer != null &&
              notice.depth == 0 &&
              notice.metrics.axis == Axis.vertical &&
              notice.dragDetails != null &&
              notice.metrics.pixels <= notice.metrics.minScrollExtent &&
              notice.overscroll < 0) {
            _pulling = true;
            widget.onStart?.call();
            widget.onUpdate?.call(-notice.overscroll);
          }
          return false;
        },
        child: widget.child,
      ),
    );
  }
}
