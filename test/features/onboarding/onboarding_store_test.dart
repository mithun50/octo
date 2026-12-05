import 'package:flutter_test/flutter_test.dart';
import 'package:octo/features/onboarding/onboarding_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => SharedPreferences.setMockInitialValues({}));

  final joined = DateTime.fromMillisecondsSinceEpoch(1760000000000);

  OnboardingResult result({String? photoPath = '/data/user/0/octo/app_flutter/profile.jpg'}) => OnboardingResult(
        username: 'Mithun',
        photoPath: photoPath,
        disableBlur: true,
        pureBlack: true,
        reduceMotion: true,
        providerSource: 'alice',
        cardNumber: '12345678901',
        joined: joined,
      );

  test('nothing is completed or stored at first', () async {
    expect(await OnboardingStore.isCompleted(), isFalse);
    expect(await OnboardingStore.load(), isNull);
  });

  test('save stores the profile under its keys and marks onboarding done', () async {
    await OnboardingStore.save(result());

    expect(await OnboardingStore.isCompleted(), isTrue);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool('setupCompleted'), isTrue);
    expect(prefs.getString('username'), 'Mithun');
    expect(prefs.getString('profilePicPath'), '/data/user/0/octo/app_flutter/profile.jpg');
    expect(prefs.getString('profileCardNumber'), '12345678901');
    expect(prefs.getInt('profileJoinedMs'), 1760000000000);
  });

  test('load returns the profile; the settings belong to the caller and come back as defaults', () async {
    await OnboardingStore.save(result());

    final loaded = await OnboardingStore.load();
    expect(loaded, isNotNull);
    expect(loaded!.username, 'Mithun');
    expect(loaded.photoPath, '/data/user/0/octo/app_flutter/profile.jpg');
    expect(loaded.cardNumber, '12345678901');
    expect(loaded.joined, joined);
    expect(loaded.disableBlur, isFalse);
    expect(loaded.pureBlack, isFalse);
    expect(loaded.reduceMotion, isFalse);
    expect(loaded.providerSource, isNull);
  });

  test('saving without a photo clears an older one', () async {
    await OnboardingStore.save(result());
    await OnboardingStore.save(result(photoPath: null));

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.containsKey('profilePicPath'), isFalse);
    expect((await OnboardingStore.load())!.photoPath, isNull);
  });

  test('load is null while the profile is incomplete', () async {
    SharedPreferences.setMockInitialValues({'setupCompleted': true, 'username': 'Mithun'});
    expect(await OnboardingStore.isCompleted(), isTrue);
    expect(await OnboardingStore.load(), isNull);
  });

  test('reset forgets the profile and the completed flag, and leaves other keys', () async {
    SharedPreferences.setMockInitialValues({'someOtherSetting': 7});
    await OnboardingStore.save(result());
    await OnboardingStore.reset();

    expect(await OnboardingStore.isCompleted(), isFalse);
    expect(await OnboardingStore.load(), isNull);
    final prefs = await SharedPreferences.getInstance();
    for (final key in ['setupCompleted', 'username', 'profilePicPath', 'profileCardNumber', 'profileJoinedMs']) {
      expect(prefs.containsKey(key), isFalse, reason: key);
    }
    expect(prefs.getInt('someOtherSetting'), 7);
  });
}
