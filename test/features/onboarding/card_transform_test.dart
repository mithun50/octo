import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:octo/features/onboarding/card_moments.dart';

/// A 200 x 100 card centred on the origin, projected through [m].
Offset _corner(Matrix4 m, double x, double y) => MatrixUtils.transformPoint(m, Offset(x, y));

void main() {
  group('cardLayerTransform matches Android graphicsLayer', () {
    test('positive rotationX tips the top edge away', () {
      final m = cardLayerTransform(rotationX: 30);
      final top = _corner(m, 100, -50).dx - _corner(m, -100, -50).dx;
      final bottom = _corner(m, 100, 50).dx - _corner(m, -100, 50).dx;
      expect(top, lessThan(bottom));
    });

    test('positive rotationY turns the right edge away', () {
      final m = cardLayerTransform(rotationY: 30);
      final left = _corner(m, -100, 50).dy - _corner(m, -100, -50).dy;
      final right = _corner(m, 100, 50).dy - _corner(m, 100, -50).dy;
      expect(right, lessThan(left));
    });

    test('positive rotationZ turns clockwise on screen', () {
      final p = _corner(cardLayerTransform(rotationZ: 90), 100, 0);
      expect(p.dx, closeTo(0, 1e-9));
      expect(p.dy, closeTo(100, 1e-9));
    });

    test('scale shrinks about the centre', () {
      final p = _corner(cardLayerTransform(scale: 0.5), 100, -50);
      expect(p, const Offset(50, -25));
    });

    test('the translation moves the projected layer, after the camera', () {
      final turned = cardLayerTransform(rotationX: 20, rotationY: -25, rotationZ: -6);
      final moved = cardLayerTransform(rotationX: 20, rotationY: -25, rotationZ: -6, translationY: 50);
      for (final corner in const [Offset(100, -50), Offset(-100, 50)]) {
        final a = _corner(turned, corner.dx, corner.dy);
        final b = _corner(moved, corner.dx, corner.dy);
        expect(b.dx, closeTo(a.dx, 1e-9));
        expect(b.dy, closeTo(a.dy + 50, 1e-9));
      }
    });
  });

  test('easeOutBack overshoots and lands on 1', () {
    expect(easeOutBack(0), closeTo(0, 1e-12));
    expect(easeOutBack(1), 1);
    expect(easeOutBack(0.7), greaterThan(1));
    expect(easeOut(0), 0);
    expect(easeOut(1), 1);
  });
}
