import 'dart:math' as math;
import 'dart:ui' show PointerDeviceKind;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:selfbox/ui/app_theme.dart';

/// WCAG 2 relative luminance.
double _lum(Color c) {
  double lin(double ch) {
    final s = ch <= 0.04045 ? ch / 12.92 : math.pow((ch + 0.055) / 1.055, 2.4);
    return s.toDouble();
  }

  return 0.2126 * lin(c.r) + 0.7152 * lin(c.g) + 0.0722 * lin(c.b);
}

double contrast(Color a, Color b) {
  final l1 = _lum(a);
  final l2 = _lum(b);
  final hi = math.max(l1, l2);
  final lo = math.min(l1, l2);
  return (hi + 0.05) / (lo + 0.05);
}

Color blend(Color fg, Color bg) =>
    Color.alphaBlend(fg, bg.withValues(alpha: 1));

void expectReadable(Color fg, Color bg, {double min = 4.5, String? because}) {
  expect(
    bg.a,
    closeTo(1, 0.001),
    reason: 'background must be opaque ($because)',
  );
  expect(
    contrast(fg.withValues(alpha: 1), bg),
    greaterThan(min),
    reason: because ?? 'contrast $fg on $bg',
  );
}

void main() {
  for (final brightness in Brightness.values) {
    group('$brightness', () {
      late ThemeData theme;
      late ColorScheme cs;
      setUp(() {
        theme = buildTheme(brightness);
        cs = theme.colorScheme;
      });

      test('surfaces are opaque', () {
        for (final c in [
          cs.surface,
          cs.surfaceContainer,
          cs.surfaceContainerHigh,
          cs.surfaceContainerHighest,
          cs.primary,
          cs.onPrimary,
          cs.onSurface,
          theme.scaffoldBackgroundColor,
        ]) {
          expect(c.a, closeTo(1, 0.001), reason: '$c');
        }
      });

      test('tinted hover stays opaque and distinct from the base', () {
        final hovered = tinted(cs.primary, cs.onPrimary, 0.16);
        expect(hovered.a, closeTo(1, 0.001));
        expect(hovered, isNot(equals(cs.surface)));
        expect(hovered, isNot(equals(cs.primary)));
      });

      testWidgets('FilledButton / TextField / IconButton hover contrast', (
        tester,
      ) async {
        await tester.pumpWidget(
          MaterialApp(
            theme: theme,
            home: Scaffold(
              body: Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    FilledButton(
                      key: const Key('btn'),
                      onPressed: () {},
                      child: const Text('Настроить устройства'),
                    ),
                    const SizedBox(height: 16),
                    const SizedBox(
                      width: 320,
                      child: TextField(
                        key: Key('field'),
                        decoration: InputDecoration(hintText: 'hint'),
                      ),
                    ),
                    IconButton(
                      key: const Key('icon'),
                      onPressed: () {},
                      icon: const Icon(Icons.send),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Resolved styles (what the widgets will paint after the theme fix).
        final btnEl = tester.element(find.byKey(const Key('btn')));
        final style = tester
            .widget<FilledButton>(find.byKey(const Key('btn')))
            .defaultStyleOf(btnEl);
        for (final s in [
          <WidgetState>{},
          {WidgetState.hovered},
          {WidgetState.pressed},
          {WidgetState.focused},
        ]) {
          final bg = style.backgroundColor!.resolve(s)!;
          final fg = style.foregroundColor!.resolve(s)!;
          final overlay = style.overlayColor?.resolve(s) ?? Colors.transparent;
          final painted = blend(overlay, bg);
          expectReadable(
            fg,
            painted,
            because: 'FilledButton $s in $brightness',
          );
          // Hovered fill must not collapse to the scaffold (the reported bug).
          if (s.contains(WidgetState.hovered)) {
            expect(
              contrast(painted, cs.surface),
              greaterThan(1.2),
              reason: 'hovered FilledButton distinguishable from scaffold',
            );
          }
        }
        final iconHoverBg = theme.iconButtonTheme.style!.backgroundColor!
            .resolve({WidgetState.hovered})!;
        expect(iconHoverBg.a, closeTo(1, 0.001));
        expectReadable(
          cs.onSurface,
          iconHoverBg,
          min: 3.0,
          because: 'IconButton hover',
        );

        // TextField fill on hover / focus is opaque and text stays readable.
        final deco = theme.inputDecorationTheme;
        final fill = deco.fillColor;
        expect(fill, isA<WidgetStateColor>());
        final wsc = fill! as WidgetStateColor;
        for (final s in [
          <WidgetState>{},
          {WidgetState.hovered},
          {WidgetState.focused},
        ]) {
          final bg = wsc.resolve(s);
          expect(bg.a, closeTo(1, 0.001), reason: 'TextField fill $s');
          expectReadable(cs.onSurface, bg, because: 'TextField $s');
        }

        // Actually move a mouse over the button and field: they stay visible
        // (no exception, hover theme applied).
        final gesture = await tester.createGesture(
          kind: PointerDeviceKind.mouse,
        );
        await gesture.addPointer(location: Offset.zero);
        addTearDown(gesture.removePointer);
        await gesture.moveTo(tester.getCenter(find.byKey(const Key('btn'))));
        await tester.pumpAndSettle();
        expect(find.text('Настроить устройства'), findsOneWidget);
        await gesture.moveTo(tester.getCenter(find.byKey(const Key('field'))));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('field')), findsOneWidget);
      });
    });
  }
}
