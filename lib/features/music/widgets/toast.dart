import 'dart:async';

import 'package:flutter/material.dart';

import '../../../core/design/motion.dart';
import '../../../core/design/tokens.dart';
import 'music_style.dart';

OverlayEntry? _current;

/// A short confirmation at the top of the screen ("Added to queue"), on [overlay] (take it with
/// `Overlay.of(context, rootOverlay: true)` before the context goes away).
void showMusicToast(OverlayState overlay, String text, {IconData icon = Icons.check_rounded}) {
  if (!overlay.mounted) return;
  _current?.remove();
  late final OverlayEntry entry;
  entry = OverlayEntry(
    builder: (context) => _Toast(
      text: text,
      icon: icon,
      onDone: () {
        if (identical(_current, entry)) _current = null;
        entry.remove();
      },
    ),
  );
  _current = entry;
  overlay.insert(entry);
}

class _Toast extends StatefulWidget {
  const _Toast({required this.text, required this.icon, required this.onDone});

  final String text;
  final IconData icon;
  final VoidCallback onDone;

  @override
  State<_Toast> createState() => _ToastState();
}

class _ToastState extends State<_Toast> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: OctoMotion.ms(320),
    reverseDuration: OctoMotion.ms(180),
  );
  Timer? _hold;
  bool _done = false;

  @override
  void initState() {
    super.initState();
    _c.forward();
    _hold = Timer(const Duration(milliseconds: 1600), _leave);
  }

  Future<void> _leave() async {
    await _c.reverse();
    if (!_done && mounted) {
      _done = true;
      widget.onDone();
    }
  }

  @override
  void dispose() {
    _hold?.cancel();
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final top = MediaQuery.paddingOf(context).top + 10;
    return Positioned(
      top: top,
      left: 24,
      right: 24,
      child: IgnorePointer(
        child: Center(
          child: AnimatedBuilder(
            animation: _c,
            builder: (context, child) {
              final p = OctoCurves.toast.transform(_c.value);
              return Opacity(
                opacity: p,
                child: Transform.translate(
                  offset: Offset(0, -16 * (1 - p)),
                  child: Transform.scale(scale: 0.92 + 0.08 * p, child: child),
                ),
              );
            },
            child: Container(
              constraints: const BoxConstraints(minHeight: 52),
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
              decoration: BoxDecoration(color: OctoColors.toast, borderRadius: BorderRadius.circular(26)),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(widget.icon, size: 20, color: Colors.white),
                  const SizedBox(width: 10),
                  Flexible(
                    child: Text(
                      widget.text,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: mText(15, 20, color: Colors.white),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
