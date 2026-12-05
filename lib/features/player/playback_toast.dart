import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/design/motion.dart';
import '../../core/design/theme.dart';
import '../../core/design/tokens.dart';
import '../../playback/playback_providers.dart';

/// Playback problems as Mochy's top toast (ui-reference.md section 8): a
/// #1E1E1E card under the status bar with a red #EE5A52 mark, sliding down on
/// spring (0.74, 1500) while it grows from 0.92, gone after 3 s or a 28dp
/// swipe up. Mount once in the shell, above everything.
class PlaybackErrorToast extends ConsumerStatefulWidget {
  const PlaybackErrorToast({super.key});

  @override
  ConsumerState<PlaybackErrorToast> createState() => _PlaybackErrorToastState();
}

class _PlaybackErrorToastState extends ConsumerState<PlaybackErrorToast> with TickerProviderStateMixin {
  late final AnimationController _shown = AnimationController.unbounded(vsync: this);
  late final AnimationController _grow = AnimationController(vsync: this, value: 1);
  String? _message;
  Timer? _hide;
  double _drag = 0;

  @override
  void initState() {
    super.initState();
    _shown.value;
    _grow.value;
    ref.listenManual<AsyncValue<String>>(playbackErrorsProvider, (_, next) {
      if (next is AsyncData<String> && next.value.trim().isNotEmpty) show(next.value);
    });
  }

  void show(String message) {
    setState(() {
      _message = message;
      _drag = 0;
    });
    _shown.animateWith(SpringSimulation(OctoMotion.spring(0.74, 1500), _shown.value, 1, _shown.velocity));
    _grow.duration = OctoMotion.ms(320);
    _grow.forward(from: 0);
    _hide?.cancel();
    _hide = Timer(const Duration(seconds: 3), dismiss);
  }

  void dismiss() {
    _hide?.cancel();
    if (!mounted) return;
    _shown.animateWith(SpringSimulation(OctoMotion.spring(1.0, 700), _shown.value, 0, _shown.velocity)).whenComplete(() {
      if (mounted && _shown.value <= 0.001) setState(() => _message = null);
    });
  }

  @override
  void dispose() {
    _hide?.cancel();
    _shown.dispose();
    _grow.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final message = _message;
    if (message == null) return const SizedBox.shrink();
    final top = MediaQuery.paddingOf(context).top;
    return Positioned(
      left: 0,
      right: 0,
      top: 0,
      child: AnimatedBuilder(
        animation: Listenable.merge([_shown, _grow]),
        builder: (context, child) {
          final s = _shown.value;
          final grow = 0.92 + 0.08 * OctoCurves.toast.transform(_grow.value.clamp(0.0, 1.0));
          return Transform.translate(
            offset: Offset(0, (1 - s) * -(top + 96) + _drag),
            child: Transform.scale(scale: grow, alignment: Alignment.topCenter, child: child),
          );
        },
        child: Padding(
          padding: EdgeInsets.fromLTRB(18, top + 8, 18, 0),
          child: GestureDetector(
            onVerticalDragUpdate: (d) => setState(() => _drag = (_drag + d.delta.dy).clamp(-120.0, 12.0)),
            onVerticalDragEnd: (_) {
              if (_drag < -28) {
                dismiss();
              } else {
                setState(() => _drag = 0);
              }
            },
            onTap: dismiss,
            child: Semantics(
              liveRegion: true,
              label: message,
              child: Container(
                constraints: const BoxConstraints(minHeight: 68),
                padding: const EdgeInsets.fromLTRB(11, 11, 18, 11),
                decoration: BoxDecoration(
                  color: OctoColors.toast,
                  borderRadius: BorderRadius.circular(30),
                  boxShadow: const [BoxShadow(color: Color(0x40000000), blurRadius: 18, offset: Offset(0, 6))],
                ),
                child: Row(
                  children: [
                    Container(
                      width: 46,
                      height: 46,
                      decoration: BoxDecoration(
                        color: OctoColors.error.withValues(alpha: 0.18),
                        borderRadius: BorderRadius.circular(13),
                      ),
                      child: const Icon(Icons.error_outline_rounded, color: OctoColors.error, size: 24),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        message,
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style: octoText(17, 22, color: Colors.white),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
