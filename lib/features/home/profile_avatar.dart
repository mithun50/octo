import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/design/press.dart';
import '../../core/design/theme.dart';
import '../onboarding/profile_provider.dart';

/// The profile button at the top right of the music and movies homes: the onboarding photo,
/// or the username's first letter on Mochy's grey disc.
class ProfileAvatar extends ConsumerWidget {
  const ProfileAvatar({super.key, this.onTap});

  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final profile = ref.watch(profileProvider).value;
    final photo = profile?.photoPath;
    final hasPhoto = photo != null && photo.isNotEmpty && File(photo).existsSync();
    return PressBounce(
      pressedScale: 0.9,
      semanticLabel: 'Profile',
      onTap: onTap ?? () {},
      child: Container(
        width: 40,
        height: 40,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          gradient: const LinearGradient(colors: [Color(0xFFE6E6EA), Color(0xFF7D7D86)]),
          image: hasPhoto
              ? DecorationImage(image: ResizeImage(FileImage(File(photo)), width: 120), fit: BoxFit.cover)
              : null,
        ),
        alignment: Alignment.center,
        child: hasPhoto
            ? null
            : Text(
                profileInitial(profile?.username),
                style: octoText(17, 20, weight: FontWeight.w700, color: const Color(0xFF1C1C1E)),
              ),
      ),
    );
  }
}
