import 'package:flutter/material.dart';

import '../../../core/design/motion.dart';
import '../../../core/design/tokens.dart';
import 'music_style.dart';

/// Loading stand-ins in the final layout (Requirement 9.4): #D9D9D9 at 22%, a light wave crossing
/// them every 2000 ms. The wave only runs while the bones are built (lazy lists drop them off
/// screen) and their tab is showing (tickers stop in hidden tabs), and not at all with
/// animations off.
class BonesHost extends StatefulWidget {
  const BonesHost({super.key, required this.child});

  final Widget child;

  @override
  State<BonesHost> createState() => _BonesHostState();
}

class _BonesHostState extends State<BonesHost> with SingleTickerProviderStateMixin {
  late final AnimationController _wave = AnimationController(vsync: this, duration: const Duration(milliseconds: 2000));

  @override
  void initState() {
    super.initState();
    if (OctoMotion.enabled.value) _wave.repeat();
  }

  @override
  void dispose() {
    _wave.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: AnimatedBuilder(
        animation: _wave,
        child: widget.child,
        builder: (context, child) => ShaderMask(
          blendMode: BlendMode.srcIn,
          shaderCallback: (rect) => LinearGradient(
            colors: const [OctoColors.bones, Color(0x4DD9D9D9), OctoColors.bones],
            stops: const [0.35, 0.5, 0.65],
            transform: _Slide(_wave.value),
          ).createShader(rect),
          child: child,
        ),
      ),
    );
  }
}

class _Slide extends GradientTransform {
  const _Slide(this.t);

  final double t;

  @override
  Matrix4 transform(Rect bounds, {TextDirection? textDirection}) =>
      Matrix4.translationValues(bounds.width * (t * 2 - 1), 0, 0);
}

/// One bone. Inside a [BonesHost] it is painted with the wave; on its own it is the flat colour.
class Bone extends StatelessWidget {
  const Bone({super.key, required this.width, required this.height, this.radius = 20, this.circle = false});

  final double width;
  final double height;
  final double radius;
  final bool circle;

  @override
  Widget build(BuildContext context) {
    final inHost = context.findAncestorStateOfType<_BonesHostState>() != null;
    return Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        color: inHost ? Colors.white : OctoColors.bones,
        shape: circle ? BoxShape.circle : BoxShape.rectangle,
        borderRadius: circle ? null : BorderRadius.circular(radius),
      ),
    );
  }
}

/// A home section that has not arrived: a header bone over a row of three cards.
class SectionBones extends StatelessWidget {
  const SectionBones({super.key, this.card = MusicSizes.card});

  final double card;

  @override
  Widget build(BuildContext context) {
    return BonesHost(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Padding(
            padding: EdgeInsets.only(left: MusicSizes.inset),
            child: Bone(width: 128, height: 15),
          ),
          const SizedBox(height: 14),
          SizedBox(
            height: card + 8 + 15 + 3 + 11,
            child: ClipRect(
              child: OverflowBox(
                alignment: Alignment.centerLeft,
                maxWidth: double.infinity,
                child: Padding(
                  padding: const EdgeInsets.only(left: MusicSizes.inset),
                  child: Row(
                    children: [
                      for (var i = 0; i < 3; i++) ...[
                        if (i > 0) const SizedBox(width: MusicSizes.cardSpacing),
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Bone(width: card, height: card, radius: MusicSizes.cardRadius),
                            const SizedBox(height: 8),
                            Bone(width: card * 0.62, height: 15),
                            const SizedBox(height: 3),
                            Bone(width: card * 0.28, height: 11),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Track rows that have not arrived (PlaylistTrackBones).
class RowBones extends StatelessWidget {
  const RowBones({super.key, this.rows = 6, this.inset = MusicSizes.inset, this.thumb = 48});

  final int rows;
  final double inset;
  final double thumb;

  @override
  Widget build(BuildContext context) {
    return BonesHost(
      child: Column(
        children: [
          for (var i = 0; i < rows; i++)
            Padding(
              padding: EdgeInsets.fromLTRB(inset, 8, inset, 8),
              child: Row(
                children: [
                  Bone(width: thumb, height: thumb, radius: 6),
                  const SizedBox(width: 12),
                  const Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Bone(width: 150, height: 13),
                      SizedBox(height: 6),
                      Bone(width: 90, height: 10),
                    ],
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
