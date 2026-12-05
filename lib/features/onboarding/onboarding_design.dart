import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';

import '../../core/design/motion.dart';
import '../../watch/watch_errors.dart';

/// Shared building blocks for every onboarding page (Mochy OnboardingDesign.kt). Page width is
/// capped so tablets don't stretch them.
abstract final class Onb {
  static const page = Color(0xFF1C1C1C);
  static const card = Color(0xFF2C2C2C);
  static const cardPressed = Color(0xFF353535);
  static const field = Color(0xFF2C2C2C);
  static const title = Colors.white;
  static const subtitle = Color(0xFFBDBDBD);
  static const muted = Color(0xFF8C8C8C);
  static const faint = Color(0xFF6A6A6A);
  static const buttonPrimary = Color(0xFF5E5E5E);
  static const buttonSecondary = Color(0xFF353535);
  static const badge = Color(0xFFD9D9D9);
  static const badgeIcon = Color(0xFF1C1C1C);

  /// An error line under a field.
  static const error = Color(0xFFFF8A80);

  /// Wider than this and pages stop growing, centred.
  static const maxContentWidth = 560.0;

  /// Room the sheet's handle needs above the page.
  static const topClearance = 52.0;

  /// Title tracking as tight as home's headings, in em.
  static const titleTracking = -0.04;
  static const subtitleTracking = -0.035;
}

/// Mochy's body text style with overrides, the way a Compose `Text` merges its arguments into
/// the theme's bodyLarge (the same style as core/design `octoText`): Inter SemiBold, -0.05em tracking and a
/// 24sp line height unless set. A null [lineHeight] keeps the font's own line height.
TextStyle onbText(
  double size, {
  double? lineHeight = 24,
  FontWeight weight = FontWeight.w600,
  Color color = Colors.white,
  double tracking = -0.05,
  String fontFamily = 'Inter',
}) {
  return TextStyle(
    fontFamily: fontFamily,
    fontSize: size,
    height: lineHeight == null ? null : lineHeight / size,
    fontWeight: weight,
    letterSpacing: tracking * size,
    color: color,
  );
}

/// Side padding that shrinks on very narrow screens or big display-size settings.
double onbSidePadding(double maxWidth) => maxWidth < 340 ? 20 : 28;

/// The bottom inset a pinned footer sits above: the navigation bar, or the keyboard when open.
double onbBottomInset(BuildContext context) =>
    math.max(MediaQuery.paddingOf(context).bottom, MediaQuery.viewInsetsOf(context).bottom);

/// One onboarding page: badge, title, optional subtitle and content scroll when they don't fit,
/// and the footer stays pinned above the navigation bar.
class OnboardingPage extends StatelessWidget {
  const OnboardingPage({
    super.key,
    required this.badge,
    required this.title,
    this.subtitle,
    this.content = const [],
    this.footer = const [],
    this.contentTop = Onb.topClearance + 18,
  });

  final Widget badge;
  final String title;
  final String? subtitle;
  final List<Widget> content;
  final List<Widget> footer;
  final double contentTop;

  @override
  Widget build(BuildContext context) {
    final bottom = onbBottomInset(context);
    return LayoutBuilder(builder: (context, constraints) {
      final side = onbSidePadding(constraints.maxWidth);
      return Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: Onb.maxContentWidth),
          child: Column(
            children: [
              Expanded(
                child: SingleChildScrollView(
                  padding: EdgeInsets.fromLTRB(side, contentTop, side, 16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Align(alignment: Alignment.centerLeft, child: badge),
                      const SizedBox(height: 22),
                      OnbTitle(title),
                      if (subtitle != null) ...[
                        const SizedBox(height: 10),
                        OnbSubtitle(subtitle!),
                      ],
                      const SizedBox(height: 22),
                      ...content,
                    ],
                  ),
                ),
              ),
              Padding(
                padding: EdgeInsets.fromLTRB(side, 6, side, 18 + bottom),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (var i = 0; i < footer.length; i++) ...[
                      if (i > 0) const SizedBox(height: 10),
                      footer[i],
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      );
    });
  }
}

/// The page title: 34/38 Bold white, -0.04em.
class OnbTitle extends StatelessWidget {
  const OnbTitle(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => Text(
        text,
        style: onbText(34, lineHeight: 38, weight: FontWeight.w700, color: Onb.title, tracking: Onb.titleTracking),
      );
}

/// The page subtitle: 18/23 Bold, -0.035em.
class OnbSubtitle extends StatelessWidget {
  const OnbSubtitle(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => Text(
        text,
        style: onbText(18, lineHeight: 23, weight: FontWeight.w700, color: Onb.subtitle, tracking: Onb.subtitleTracking),
      );
}

/// The light circle top-left of every page, holding the page's own glyph.
class PageBadge extends StatelessWidget {
  const PageBadge(this.icon, {super.key, this.size = 40, this.iconSize});

  final IconData icon;
  final double size;
  final double? iconSize;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: const BoxDecoration(color: Onb.badge, shape: BoxShape.circle),
      alignment: Alignment.center,
      child: Icon(icon, size: iconSize ?? size * 0.52, color: Onb.badgeIcon),
    );
  }
}

enum OnbButtonStyle { primary, secondary }

/// The pill buttons. Pressing dips the pill to 0.97 for as long as the finger is down.
class OnbButton extends StatefulWidget {
  const OnbButton(
    this.text, {
    super.key,
    required this.onPressed,
    this.style = OnbButtonStyle.primary,
    this.enabled = true,
    this.loading = false,
  });

  final String text;
  final VoidCallback onPressed;
  final OnbButtonStyle style;
  final bool enabled;

  /// Shows a spinner in place of the text and takes no taps. The pill keeps its size.
  final bool loading;

  @override
  State<OnbButton> createState() => _OnbButtonState();
}

class _OnbButtonState extends State<OnbButton> {
  bool _pressed = false;

  void _press(bool down) {
    if (_pressed != down) setState(() => _pressed = down);
  }

  @override
  void didUpdateWidget(OnbButton old) {
    super.didUpdateWidget(old);
    if (!widget.enabled || widget.loading) _pressed = false;
  }

  @override
  Widget build(BuildContext context) {
    final primary = widget.style == OnbButtonStyle.primary;
    final enabled = widget.enabled;
    final active = enabled && !widget.loading;
    final color = primary ? Colors.white : Onb.muted;
    Widget label = Text(
      widget.text,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: onbText(15, weight: FontWeight.w700, color: color),
    );
    if (widget.loading) {
      label = Stack(
        alignment: Alignment.center,
        children: [
          Opacity(opacity: 0, child: label),
          OnbSpinner(size: 20, color: color),
        ],
      );
    }
    return Semantics(
      button: true,
      enabled: active,
      child: Listener(
        onPointerDown: active ? (_) => _press(true) : null,
        onPointerUp: (_) => _press(false),
        onPointerCancel: (_) => _press(false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: active ? widget.onPressed : null,
          child: Opacity(
            opacity: enabled ? 1 : 0.45,
            child: Transform.scale(
              scale: _pressed && active ? 0.97 : 1,
              child: Container(
                constraints: const BoxConstraints(minHeight: 50),
                padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
                alignment: Alignment.center,
                decoration: ShapeDecoration(
                  color: primary ? Onb.buttonPrimary : Onb.buttonSecondary,
                  shape: const StadiumBorder(),
                ),
                child: label,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A small arc turning once every 900 ms, drawn by a painter that repaints from its own clock,
/// so nothing rebuilds per frame. Its ticker follows [TickerMode]; with animations off it is a
/// still three-quarter ring.
class OnbSpinner extends StatefulWidget {
  const OnbSpinner({super.key, this.size = 20, this.color = Colors.white, this.strokeWidth = 2.5});

  final double size;
  final Color color;
  final double strokeWidth;

  @override
  State<OnbSpinner> createState() => _OnbSpinnerState();
}

class _OnbSpinnerState extends State<OnbSpinner> with SingleTickerProviderStateMixin {
  late final AnimationController _turn = AnimationController(vsync: this);

  @override
  void initState() {
    super.initState();
    final period = OctoMotion.ms(900);
    if (period > Duration.zero) _turn.repeat(period: period);
  }

  @override
  void dispose() {
    _turn.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: CustomPaint(
        size: Size.square(widget.size),
        painter: _SpinnerPainter(_turn, widget.color, widget.strokeWidth),
      ),
    );
  }
}

class _SpinnerPainter extends CustomPainter {
  _SpinnerPainter(this.turn, this.color, this.strokeWidth) : super(repaint: turn);

  final Animation<double> turn;
  final Color color;
  final double strokeWidth;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = (Offset.zero & size).deflate(strokeWidth / 2);
    canvas.drawArc(
      rect,
      turn.value * 2 * math.pi - math.pi / 2,
      math.pi * 1.5,
      false,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = strokeWidth
        ..strokeCap = StrokeCap.round
        ..color = color,
    );
  }

  @override
  bool shouldRepaint(_SpinnerPainter old) =>
      old.turn != turn || old.color != color || old.strokeWidth != strokeWidth;
}

/// A pill that filters or picks: white with dark text while [selected], card grey otherwise.
class OnbChip extends StatelessWidget {
  const OnbChip(this.label, {super.key, required this.selected, required this.onTap});

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      selected: selected,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Container(
          constraints: const BoxConstraints(minHeight: 36),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          alignment: Alignment.center,
          decoration: ShapeDecoration(color: selected ? Colors.white : Onb.card, shape: const StadiumBorder()),
          child: Text(
            label,
            maxLines: 1,
            style: onbText(14, lineHeight: 20, weight: FontWeight.w700, color: selected ? Onb.page : Onb.subtitle),
          ),
        ),
      ),
    );
  }
}

/// The first letter of [name], upper case, or "?" when it is blank.
String onbInitial(String name) {
  final text = name.trim();
  return text.isEmpty ? '?' : text.characters.first.toUpperCase();
}

/// The part of [error] worth showing a person: the message of a [WatchFailure] or a
/// [FormatException], or the error's text without a leading "Exception: ".
String onbErrorMessage(Object error) {
  final text = switch (error) {
    WatchFailure(:final message) => message,
    FormatException(:final message) => message,
    _ => error.toString().replaceFirst(RegExp(r'^\w*(Exception|Error)(\([^)]*\))?:\s*'), ''),
  };
  final trimmed = text.trim();
  return trimmed.isEmpty ? 'Something went wrong' : trimmed;
}

/// A picture from [url] filling its box, decoded at the box's size, with [name]'s first
/// letter on [fallback] when there is no url or the picture fails to load. Shows plain
/// [fallback] while it loads.
class OnbNetImage extends StatelessWidget {
  const OnbNetImage({super.key, required this.url, required this.name, this.fallback = Onb.card});

  final String? url;
  final String name;
  final Color fallback;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, constraints) {
      final side = constraints.hasBoundedWidth ? constraints.maxWidth : 96.0;
      final letter = ColoredBox(
        color: fallback,
        child: Center(
          child: Text(
            onbInitial(name),
            maxLines: 1,
            style: onbText(side * 0.42, lineHeight: null, weight: FontWeight.w700, tracking: 0),
          ),
        ),
      );
      final link = url?.trim() ?? '';
      if (link.isEmpty || side <= 0) return letter;
      final dpr = MediaQuery.maybeDevicePixelRatioOf(context) ?? 1;
      return Image.network(
        link,
        fit: BoxFit.cover,
        width: side,
        height: constraints.hasBoundedHeight ? constraints.maxHeight : side,
        cacheWidth: (side * dpr).ceil().clamp(1, 1024),
        gaplessPlayback: true,
        frameBuilder: (context, child, frame, wasSynchronouslyLoaded) =>
            frame == null && !wasSynchronouslyLoaded ? ColoredBox(color: fallback) : child,
        errorBuilder: (context, error, stack) => letter,
      );
    });
  }
}

/// The round single-line field.
class OnbTextField extends StatelessWidget {
  const OnbTextField({
    super.key,
    required this.controller,
    required this.placeholder,
    this.maxLength,
    this.keyboardType,
    this.autocorrect = true,
  });

  final TextEditingController controller;
  final String placeholder;
  final int? maxLength;
  final TextInputType? keyboardType;
  final bool autocorrect;

  @override
  Widget build(BuildContext context) {
    return Container(
      constraints: const BoxConstraints(minHeight: 52),
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
      alignment: Alignment.centerLeft,
      decoration: const ShapeDecoration(color: Onb.field, shape: StadiumBorder()),
      child: TextField(
        controller: controller,
        maxLines: 1,
        cursorColor: Colors.white,
        keyboardType: keyboardType,
        autocorrect: autocorrect,
        textInputAction: TextInputAction.done,
        inputFormatters: [if (maxLength != null) LengthLimitingTextInputFormatter(maxLength)],
        style: onbText(16, lineHeight: null, tracking: -0.03),
        decoration: InputDecoration.collapsed(
          hintText: placeholder,
          hintStyle: onbText(16, lineHeight: null, color: Onb.faint),
        ),
      ),
    );
  }
}

/// A tappable card that dims a touch and shrinks to 0.985 while pressed.
class OnbCard extends StatefulWidget {
  const OnbCard({super.key, required this.child, this.onTap, this.radius = 24});

  final Widget child;
  final VoidCallback? onTap;
  final double radius;

  @override
  State<OnbCard> createState() => _OnbCardState();
}

class _OnbCardState extends State<OnbCard> {
  bool _pressed = false;

  void _press(bool down) {
    if (_pressed != down) setState(() => _pressed = down);
  }

  @override
  Widget build(BuildContext context) {
    final tappable = widget.onTap != null;
    return Listener(
      onPointerDown: tappable ? (_) => _press(true) : null,
      onPointerUp: (_) => _press(false),
      onPointerCancel: (_) => _press(false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: Transform.scale(
          scale: _pressed ? 0.985 : 1,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: _pressed ? Onb.cardPressed : Onb.card,
              borderRadius: BorderRadius.circular(widget.radius),
            ),
            child: widget.child,
          ),
        ),
      ),
    );
  }
}

/// A setting with a switch; tapping anywhere on the card flips it.
class OnbToggleCard extends StatelessWidget {
  const OnbToggleCard({
    super.key,
    required this.title,
    required this.description,
    required this.checked,
    required this.onChanged,
    this.leading,
  });

  final String title;
  final String description;
  final bool checked;
  final ValueChanged<bool> onChanged;
  final Widget? leading;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      toggled: checked,
      label: title,
      excludeSemantics: true,
      onTap: () => onChanged(!checked),
      child: OnbCard(
        onTap: () => onChanged(!checked),
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: Row(
            children: [
              if (leading != null) ...[leading!, const SizedBox(width: 14)],
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: onbText(15, weight: FontWeight.w700)),
                    if (description.isNotEmpty) ...[
                      const SizedBox(height: 3),
                      Text(description, style: onbText(11, lineHeight: 14, color: Onb.muted)),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 12),
              OnbSwitch(checked: checked),
            ],
          ),
        ),
      ),
    );
  }
}

/// Mochy's AppSwitch: a 52x32 track and a 24dp thumb, sliding and recolouring over 150 ms.
/// Purely visual; the card around it handles the tap.
class OnbSwitch extends StatefulWidget {
  const OnbSwitch({super.key, required this.checked});

  final bool checked;

  @override
  State<OnbSwitch> createState() => _OnbSwitchState();
}

class _OnbSwitchState extends State<OnbSwitch> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, value: widget.checked ? 1 : 0);
  late final Animation<double> _v = CurvedAnimation(parent: _c, curve: OctoCurves.fastOutSlowIn);

  @override
  void didUpdateWidget(OnbSwitch old) {
    super.didUpdateWidget(old);
    if (old.checked != widget.checked) {
      _c.animateTo(widget.checked ? 1 : 0, duration: OctoMotion.ms(150));
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: CustomPaint(size: const Size(52, 32), painter: _SwitchPainter(_v)),
    );
  }
}

class _SwitchPainter extends CustomPainter {
  _SwitchPainter(this.v) : super(repaint: v);

  final Animation<double> v;

  static const _grey = Color(0xFF8E8E93);

  @override
  void paint(Canvas canvas, Size size) {
    final t = v.value.clamp(0.0, 1.0);
    final track = RRect.fromRectAndRadius(Offset.zero & size, Radius.circular(size.height / 2));
    final trackColor = Color.lerp(Colors.transparent, _grey, t)!;
    if (trackColor.a > 0) canvas.drawRRect(track, Paint()..color = trackColor);
    final border = Color.lerp(_grey.withValues(alpha: 0.45), Colors.transparent, t)!;
    if (border.a > 0) {
      canvas.drawRRect(
        track.deflate(0.5),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1
          ..color = border,
      );
    }
    const thumb = 24.0;
    final inset = (size.height - thumb) / 2;
    final left = inset + (size.width - thumb - inset * 2) * t;
    canvas.drawCircle(
      Offset(left + thumb / 2, size.height / 2),
      thumb / 2,
      Paint()..color = Color.lerp(_grey, Colors.white, t)!,
    );
  }

  @override
  bool shouldRepaint(_SwitchPainter old) => old.v != v;
}

/// Moves [child] by a transform read at paint time, so an animation turns or slides it without
/// rebuilding anything (a Compose `graphicsLayer` block). [transform] gets the child's size and
/// is applied about its centre. The child is cached in its own layer and only the transform
/// changes per frame.
class LiveTransform extends StatelessWidget {
  const LiveTransform({super.key, required this.listenable, required this.transform, required this.child});

  /// Repaints the transform when it notifies.
  final Listenable listenable;
  final Matrix4 Function(Size size) transform;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: _LiveTransform(
        listenable: listenable,
        transform: transform,
        child: RepaintBoundary(child: child),
      ),
    );
  }
}

class _LiveTransform extends SingleChildRenderObjectWidget {
  const _LiveTransform({required this.listenable, required this.transform, super.child});

  final Listenable listenable;
  final Matrix4 Function(Size size) transform;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderLiveTransform(listenable, transform);

  @override
  void updateRenderObject(BuildContext context, _RenderLiveTransform renderObject) {
    renderObject
      ..listenable = listenable
      ..transform = transform;
  }
}

class _RenderLiveTransform extends RenderProxyBox {
  _RenderLiveTransform(this._listenable, this._transform);

  Listenable _listenable;
  Matrix4 Function(Size size) _transform;

  set listenable(Listenable value) {
    if (identical(value, _listenable)) return;
    if (attached) {
      _listenable.removeListener(markNeedsPaint);
      value.addListener(markNeedsPaint);
    }
    _listenable = value;
    markNeedsPaint();
  }

  set transform(Matrix4 Function(Size size) value) {
    if (identical(value, _transform)) return;
    _transform = value;
    markNeedsPaint();
  }

  /// The transform about the centre, in this box's coordinates.
  Matrix4 _effective() {
    final c = size.center(Offset.zero);
    return Matrix4.translationValues(c.dx, c.dy, 0)
      ..multiply(_transform(size))
      ..translateByDouble(-c.dx, -c.dy, 0, 1);
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _listenable.addListener(markNeedsPaint);
  }

  @override
  void detach() {
    _listenable.removeListener(markNeedsPaint);
    super.detach();
  }

  @override
  bool get alwaysNeedsCompositing => child != null;

  @override
  void paint(PaintingContext context, Offset offset) {
    if (child == null) {
      layer = null;
      return;
    }
    final matrix = _effective();
    final det = matrix.determinant();
    if (det == 0 || !det.isFinite) {
      layer = null;
      return;
    }
    layer = context.pushTransform(
      needsCompositing,
      offset,
      matrix,
      super.paint,
      oldLayer: layer is TransformLayer ? layer! as TransformLayer : null,
    );
  }

  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) => hitTestChildren(result, position: position);

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) {
    return result.addWithPaintTransform(
      transform: _effective(),
      position: position,
      hitTest: (result, position) => super.hitTestChildren(result, position: position),
    );
  }

  @override
  void applyPaintTransform(RenderBox child, Matrix4 transform) {
    transform.multiply(_effective());
  }
}
