import 'package:flutter/material.dart';

import '../../core/design/motion.dart';
import '../../core/design/theme.dart';
import '../../core/design/tokens.dart';

/// Group card colour of the Settings tab.
const settingsCardColor = Color(0xFF141416);
const _grey = Color(0xFF8E8E93);

/// Mochy's AppSwitch (AppSwitch.kt): track 52x32, thumb 24. On: grey #8E8E93 track and a white
/// thumb; off: a transparent track with a 1dp #8E8E93 45% border and a grey thumb. 150 ms.
class AppSwitch extends StatelessWidget {
  const AppSwitch({super.key, required this.value, this.onChanged, this.semanticLabel});

  static const trackWidth = 52.0;
  static const trackHeight = 32.0;
  static const thumb = 24.0;

  final bool value;
  final ValueChanged<bool>? onChanged;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final enabled = onChanged != null;
    final alpha = enabled ? 1.0 : 0.38;
    final duration = OctoMotion.ms(150);
    const inset = (trackHeight - thumb) / 2;
    return Semantics(
      toggled: value,
      enabled: enabled,
      label: semanticLabel,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: enabled ? () => onChanged!(!value) : null,
        child: SizedBox(
          width: trackWidth,
          height: 48,
          child: Center(
            child: AnimatedContainer(
              duration: duration,
              width: trackWidth,
              height: trackHeight,
              decoration: BoxDecoration(
                color: value ? _grey.withValues(alpha: alpha) : Colors.transparent,
                borderRadius: BorderRadius.circular(trackHeight / 2),
                border: Border.all(color: value ? Colors.transparent : _grey.withValues(alpha: 0.45 * alpha)),
              ),
              child: AnimatedAlign(
                duration: duration,
                alignment: value ? Alignment.centerRight : Alignment.centerLeft,
                child: Padding(
                  // the border takes 1dp of the inset
                  padding: const EdgeInsets.symmetric(horizontal: inset - 1),
                  child: AnimatedContainer(
                    duration: duration,
                    width: thumb,
                    height: thumb,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: value ? Colors.white.withValues(alpha: alpha) : _grey.withValues(alpha: alpha),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Mochy's grouped SettingsGroup: an optional title (labelLarge, primary) over a card with
/// corner 28 and 6dp vertical padding holding the rows.
class SettingsGroup extends StatelessWidget {
  const SettingsGroup({super.key, this.title, required this.children});

  final String? title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (title != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 8, 4, 8),
              child: Text(title!, style: octoText(14, 20, color: OctoColors.primary)),
            ),
          Material(
            color: settingsCardColor,
            borderRadius: BorderRadius.circular(28),
            clipBehavior: Clip.antiAlias,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
            ),
          ),
        ],
      ),
    );
  }
}

/// A settings row: 32dp #E5E5EA icon tile with a #1C1C1E glyph, title (titleSmall,
/// onSurfaceVariant), optional description (labelMedium) and trailing content; 20x14 padding.
class SettingsRow extends StatelessWidget {
  const SettingsRow({
    super.key,
    required this.icon,
    required this.title,
    this.subtitle,
    this.trailing,
    this.onTap,
    this.enabled = true,
  });

  final IconData icon;
  final String title;
  final String? subtitle;
  final Widget? trailing;
  final VoidCallback? onTap;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final fade = enabled ? 1.0 : 0.38;
    final row = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
      child: Row(
        children: [
          Container(
            width: 32,
            height: 32,
            decoration: const BoxDecoration(color: Color(0xFFE5E5EA), shape: BoxShape.circle),
            alignment: Alignment.center,
            child: Icon(icon, size: 18, color: const Color(0xFF1C1C1E).withValues(alpha: fade)),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Opacity(
              opacity: fade,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: octoText(14, 20, color: OctoColors.onSurfaceVariant)),
                  if (subtitle != null) ...[
                    const SizedBox(height: 2),
                    Text(
                      subtitle!,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: octoText(12, 16, color: OctoColors.onSurfaceVariant.withValues(alpha: 0.5)),
                    ),
                  ],
                ],
              ),
            ),
          ),
          if (trailing != null) ...[const SizedBox(width: 8), trailing!],
        ],
      ),
    );
    if (onTap == null || !enabled) return row;
    return InkWell(
      onTap: onTap,
      highlightColor: const Color(0x0FFFFFFF),
      splashColor: Colors.transparent,
      child: row,
    );
  }
}

/// A row with an [AppSwitch]; tapping anywhere on the row flips it.
class SettingsSwitchRow extends StatelessWidget {
  const SettingsSwitchRow({
    super.key,
    required this.icon,
    required this.title,
    required this.value,
    required this.onChanged,
    this.subtitle,
    this.enabled = true,
    this.switchKey,
  });

  final IconData icon;
  final String title;
  final String? subtitle;
  final bool value;
  final ValueChanged<bool> onChanged;
  final bool enabled;
  final Key? switchKey;

  @override
  Widget build(BuildContext context) {
    return SettingsRow(
      icon: icon,
      title: title,
      subtitle: subtitle,
      enabled: enabled,
      onTap: () => onChanged(!value),
      trailing: AppSwitch(key: switchKey, value: value, onChanged: enabled ? onChanged : null, semanticLabel: title),
    );
  }
}

/// A row with a stepped slider under its title, the value shown on the right.
class SettingsSliderRow extends StatelessWidget {
  const SettingsSliderRow({
    super.key,
    required this.icon,
    required this.title,
    required this.steps,
    required this.index,
    required this.label,
    required this.onChanged,
    this.enabled = true,
  });

  final IconData icon;
  final String title;
  final int steps;
  final int index;
  final String label;
  final ValueChanged<int> onChanged;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SettingsRow(
          icon: icon,
          title: title,
          enabled: enabled,
          trailing: Text(label, style: octoText(14, 20, color: OctoColors.onSurfaceVariant)),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(56, 0, 12, 8),
          child: SliderTheme(
            data: SliderTheme.of(context).copyWith(
              trackHeight: 6,
              activeTrackColor: Colors.white,
              inactiveTrackColor: const Color(0x3DFFFFFF),
              thumbColor: Colors.white,
              overlayColor: const Color(0x1AFFFFFF),
              thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 8),
              tickMarkShape: SliderTickMarkShape.noTickMark,
              showValueIndicator: ShowValueIndicator.never,
            ),
            child: Slider(
              value: index.toDouble(),
              min: 0,
              max: (steps - 1).toDouble(),
              divisions: steps - 1,
              semanticFormatterCallback: (_) => label,
              onChanged: enabled ? (v) => onChanged(v.round()) : null,
            ),
          ),
        ),
      ],
    );
  }
}
