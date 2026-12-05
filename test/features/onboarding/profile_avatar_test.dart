import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:octo/features/onboarding/card_moments.dart';
import 'package:octo/features/onboarding/onboarding_pages.dart';
import 'package:octo/features/onboarding/profile_id_card.dart';

/// The letter in the card's photo circle.
Finder _initial() => find.byKey(const ValueKey('profileIdCard.initial'));

String? _letter(WidgetTester tester) => tester.widget<Text>(_initial()).data;

Future<void> _pumpCard(WidgetTester tester, Widget card, {double width = 332}) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        backgroundColor: Colors.black,
        body: Center(child: SizedBox(width: width, child: card)),
      ),
    ),
  );
  await tester.pump();
}

ProfileIdCard _card({String username = 'mithun', String? photo, bool silver = false, VoidCallback? onTap}) =>
    ProfileIdCard(
      username: username,
      photoPath: photo,
      cardNumber: '12345678901',
      joinedText: 'joined at Nov 15, 2026',
      silver: silver,
      onPhotoTap: onTap,
    );

/// WCAG contrast of two opaque colours.
double _contrast(Color a, Color b) {
  final la = a.computeLuminance();
  final lb = b.computeLuminance();
  final hi = la > lb ? la : lb;
  final lo = la > lb ? lb : la;
  return (hi + 0.05) / (lo + 0.05);
}

/// The fill of the circle the letter sits in.
Color _circleColor(WidgetTester tester) {
  final circle = find.ancestor(
    of: _initial(),
    matching: find.byWidgetPredicate(
      (w) => w is Container && w.decoration is BoxDecoration && (w.decoration! as BoxDecoration).shape == BoxShape.circle,
    ),
  );
  return ((tester.widget<Container>(circle.first).decoration! as BoxDecoration).color)!;
}

/// A valid 1 x 1 PNG.
final _png = base64.decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==',
);

void main() {
  group('the photo circle without a photo', () {
    testWidgets("shows the username's first letter in bold Inter sized to the circle", (tester) async {
      await _pumpCard(tester, _card(username: 'mithun'));
      expect(_letter(tester), 'M');
      final style = tester.widget<Text>(_initial()).style!;
      expect(style.fontFamily, 'Inter');
      expect(style.fontWeight, FontWeight.w700);
      // 96 units of a 332 wide card, the letter at 42% of it
      final circle = tester.getSize(find.ancestor(of: _initial(), matching: find.byType(Container)).first);
      expect(circle.width, closeTo(96, 0.01));
      expect(style.fontSize, closeTo(96 * 0.42, 0.01));
    });

    testWidgets('scales with the card', (tester) async {
      await _pumpCard(tester, _card(username: 'ana'), width: 249);
      expect(_letter(tester), 'A');
      expect(tester.widget<Text>(_initial()).style!.fontSize, closeTo(72 * 0.42, 0.01));
    });

    testWidgets('a blank name shows O for Octo', (tester) async {
      await _pumpCard(tester, _card(username: '   '));
      expect(_letter(tester), 'O');
    });

    testWidgets('is readable on the dark card and on the silver card', (tester) async {
      for (final silver in [false, true]) {
        await _pumpCard(tester, _card(username: 'mithun', silver: silver));
        final color = tester.widget<Text>(_initial()).style!.color!;
        expect(_contrast(color, _circleColor(tester)), greaterThanOrEqualTo(4.5), reason: 'silver: $silver');
      }
    });

    testWidgets('keeps the add hint and its label on the Profile page', (tester) async {
      var taps = 0;
      await _pumpCard(tester, _card(username: 'mithun', onTap: () => taps++));
      expect(_letter(tester), 'M');
      expect(find.byIcon(Icons.add_rounded), findsOneWidget);
      expect(find.bySemanticsLabel('Add a profile picture'), findsOneWidget);
      await tester.tap(_initial());
      expect(taps, 1);
    });

    testWidgets('no letter and no add hint on a card nobody can edit', (tester) async {
      await _pumpCard(tester, _card(username: 'mithun'));
      expect(find.byIcon(Icons.add_rounded), findsNothing);
    });
  });

  group('with a photo', () {
    late Directory dir;
    setUp(() => dir = Directory.systemTemp.createTempSync('octo_avatar'));
    tearDown(() => dir.deleteSync(recursive: true));

    testWidgets('a photo takes the circle: no letter while it loads', (tester) async {
      final file = File('${dir.path}/p.png')..writeAsBytesSync(_png);
      await _pumpCard(tester, _card(username: 'mithun', photo: file.path));
      final image = tester.widget<Image>(find.byType(Image));
      expect((image.image as FileImage).file.path, file.path);
      expect(_initial(), findsNothing);
    });

    testWidgets('a photo that fails to load shows the letter instead of an empty circle', (tester) async {
      final missing = '${dir.path}/gone.png';
      await _pumpCard(tester, _card(username: 'zoe', photo: missing));
      await tester.runAsync(() async {
        // let the file read fail
        await Future<void>.delayed(const Duration(milliseconds: 200));
      });
      await tester.pump();
      expect(_letter(tester), 'Z');
    });
  });

  testWidgets('the Profile page updates the letter as the username is typed', (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.625;
    addTearDown(tester.view.reset);
    final username = TextEditingController();
    addTearDown(username.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ProfilePage(
            username: username,
            photoPath: null,
            photoRevision: 0,
            onPhotoTap: () {},
            cardNumber: '12345678901',
            joinedText: 'joined at Nov 15, 2026',
            onNext: () {},
          ),
        ),
      ),
    );
    await tester.pump();
    expect(_letter(tester), 'O');
    await tester.enterText(find.byType(TextField), 'alice');
    await tester.pump();
    expect(_letter(tester), 'A');
    await tester.enterText(find.byType(TextField), '  bob');
    await tester.pump();
    expect(_letter(tester), 'B');
    await tester.enterText(find.byType(TextField), '');
    await tester.pump();
    expect(_letter(tester), 'O');
  });

  testWidgets('the Hello card and the Done card show the letter', (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.625;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: HelloCardStep(
          username: 'yuki',
          cardNumber: '12345678901',
          joinedText: 'joined at Nov 15, 2026',
          onFinished: (_) {},
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 500));
    expect(_letter(tester), 'Y');
    await tester.pump(cardMomentDuration);

    await tester.pumpWidget(
      MaterialApp(
        home: DoneStep(
          username: 'kai',
          cardNumber: '12345678901',
          joinedText: 'joined at Nov 15, 2026',
          onFinished: () {},
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 500));
    expect(_letter(tester), 'K');
    await tester.pump(cardMomentDuration);
  });
}
