import 'package:collections/core/domain/money.dart';
import 'package:collections/design/design.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _wrap(
  Widget child, {
  ThemeData? theme,
  bool disableAnimations = false,
}) {
  return MaterialApp(
    theme: theme ?? AppTheme.light,
    home: MediaQuery(
      data: MediaQueryData(disableAnimations: disableAnimations),
      child: Scaffold(body: Center(child: child)),
    ),
  );
}

void main() {
  group('AppTheme palette resolution', () {
    testWidgets('light and dark themes resolve expected AppPalette via context',
        (tester) async {
      AppPalette? lightPalette;
      AppPalette? darkPalette;

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          home: Builder(
            builder: (context) {
              lightPalette = context.palette;
              return const SizedBox.shrink();
            },
          ),
        ),
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.dark,
          themeAnimationDuration: Duration.zero,
          home: Builder(
            builder: (context) {
              darkPalette = context.palette;
              return const SizedBox.shrink();
            },
          ),
        ),
      );

      expect(lightPalette, same(AppPalette.light));
      expect(lightPalette?.brightness, Brightness.light);
      expect(darkPalette, same(AppPalette.dark));
      expect(darkPalette?.brightness, Brightness.dark);
    });
  });

  group('AnimatedAmount', () {
    testWidgets('exposes formatted semantics and tabular figures',
        (tester) async {
      const money = Money(125000, 'INR');
      await tester.pumpWidget(_wrap(const AnimatedAmount(money: money)));

      final semantics = tester.getSemantics(find.byType(AnimatedAmount));
      expect(semantics.label, '₹1,250');

      final slotText = tester.widget<Text>(find.text('₹'));
      expect(
        slotText.style?.fontFeatures,
        contains(const FontFeature.tabularFigures()),
      );
    });

    testWidgets('applies colorBySign for positive, negative, and zero',
        (tester) async {
      Color readColor() => tester.widget<Text>(find.text('₹')).style!.color!;

      await tester.pumpWidget(
        _wrap(
          const AnimatedAmount(
            money: Money(5000, 'INR'),
            colorBySign: true,
          ),
        ),
      );
      expect(readColor(), AppPalette.light.inflow);

      await tester.pumpWidget(
        _wrap(
          const AnimatedAmount(
            money: Money(-5000, 'INR'),
            colorBySign: true,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(readColor(), AppPalette.light.outflow);

      await tester.pumpWidget(
        _wrap(
          const AnimatedAmount(
            money: Money(0, 'INR'),
            colorBySign: true,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(readColor(), AppPalette.light.inkSecondary);
    });

    testWidgets('rolls on value updates and supports AnimatedAmount.text',
        (tester) async {
      await tester.pumpWidget(
        _wrap(const AnimatedAmount(money: Money(9000, 'INR'))),
      );
      expect(tester.getSemantics(find.byType(AnimatedAmount)).label, '₹90');

      await tester.pumpWidget(
        _wrap(const AnimatedAmount(money: Money(12000, 'INR'))),
      );
      await tester.pump(const Duration(milliseconds: 60));
      expect(find.byType(SlideTransition), findsWidgets);
      await tester.pumpAndSettle();
      expect(tester.getSemantics(find.byType(AnimatedAmount)).label, '₹120');

      await tester.pumpWidget(
        _wrap(const AnimatedAmount.text('₹420.50')),
      );
      await tester.pumpAndSettle();
      expect(tester.getSemantics(find.byType(AnimatedAmount)).label, '₹420.50');
    });

    testWidgets('renders plain text immediately when reduced motion is enabled',
        (tester) async {
      await tester.pumpWidget(
        _wrap(
          const AnimatedAmount(money: Money(125000, 'INR')),
          disableAnimations: true,
        ),
      );
      expect(find.text('₹1,250'), findsOneWidget);
      expect(find.byType(AnimatedSwitcher), findsNothing);

      await tester.pumpWidget(
        _wrap(
          const AnimatedAmount(money: Money(80000, 'INR')),
          disableAnimations: true,
        ),
      );
      expect(find.text('₹800'), findsOneWidget);
      expect(find.byType(AnimatedSwitcher), findsNothing);
    });

    testWidgets('uses LTR direction and maps textAlign on animated digit Row',
        (tester) async {
      await tester.pumpWidget(
        _wrap(
          const AnimatedAmount(
            money: Money(12300, 'INR'),
            textAlign: TextAlign.right,
          ),
        ),
      );
      final rowRight = tester.widget<Row>(
        find.descendant(
          of: find.byType(AnimatedAmount),
          matching: find.byType(Row),
        ),
      );
      expect(rowRight.textDirection, TextDirection.ltr);
      expect(rowRight.mainAxisAlignment, MainAxisAlignment.end);

      await tester.pumpWidget(
        _wrap(
          const AnimatedAmount(
            money: Money(12300, 'INR'),
            textAlign: TextAlign.center,
          ),
        ),
      );
      final rowCenter = tester.widget<Row>(
        find.descendant(
          of: find.byType(AnimatedAmount),
          matching: find.byType(Row),
        ),
      );
      expect(rowCenter.textDirection, TextDirection.ltr);
      expect(rowCenter.mainAxisAlignment, MainAxisAlignment.center);
    });
  });

  group('SlidingSegmentedControl', () {
    const options = [
      SegmentOption(value: 'all', label: 'All'),
      SegmentOption(value: 'in', label: 'Income', icon: Icons.arrow_downward),
      SegmentOption(value: 'out', label: 'Expense'),
    ];

    testWidgets('invokes onChanged when a segment is tapped', (tester) async {
      String? picked;
      await tester.pumpWidget(
        _wrap(
          SizedBox(
            width: 320,
            child: SlidingSegmentedControl<String>(
              options: options,
              selected: 'all',
              haptic: false,
              onChanged: (value) => picked = value,
            ),
          ),
        ),
      );

      await tester.tap(find.text('Expense'));
      await tester.pumpAndSettle();
      expect(picked, 'out');
    });

    testWidgets('syncs pill alignment directly from pageOffset', (tester) async {
      await tester.pumpWidget(
        _wrap(
          SizedBox(
            width: 320,
            child: SlidingSegmentedControl<String>(
              options: options,
              selected: 'all',
              pageOffset: 1.5,
              haptic: false,
              onChanged: (_) {},
            ),
          ),
        ),
      );

      expect(find.byType(AnimatedAlign), findsNothing);
      final align = tester.widget<Align>(
        find
            .descendant(
              of: find.byType(SlidingSegmentedControl<String>),
              matching: find.byType(Align),
            )
            .first,
      );
      expect((align.alignment as Alignment).x, closeTo(0.5, 0.001));
    });
  });

  group('SplitAllocatorBar', () {
    testWidgets('handles under, exact, and over states including shake',
        (tester) async {
      await tester.pumpWidget(
        _wrap(
          const SizedBox(
            width: 280,
            child: SplitAllocatorBar(
              allocatedMinor: 5000,
              targetMinor: 10000,
            ),
          ),
        ),
      );
      expect(find.text('50% allocated'), findsOneWidget);
      var fillBox = tester.widget<AnimatedContainer>(
        find.byType(AnimatedContainer),
      );
      expect(fillBox.decoration, isA<BoxDecoration>());
      expect(
        (fillBox.decoration as BoxDecoration).color,
        AppPalette.light.accent,
      );

      await tester.pumpWidget(
        _wrap(
          const SizedBox(
            width: 280,
            child: SplitAllocatorBar(
              allocatedMinor: 10000,
              targetMinor: 10000,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('100% allocated'), findsOneWidget);
      fillBox = tester.widget<AnimatedContainer>(
        find.byType(AnimatedContainer),
      );
      expect(
        (fillBox.decoration as BoxDecoration).color,
        AppPalette.light.inflow,
      );

      // Crossing into over-allocated triggers damped shake + outflow color.
      await tester.pumpWidget(
        _wrap(
          const SizedBox(
            width: 280,
            child: SplitAllocatorBar(
              allocatedMinor: 15000,
              targetMinor: 10000,
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 40));
      await tester.pumpAndSettle();
      expect(find.text('Over by ₹50'), findsOneWidget);
      fillBox = tester.widget<AnimatedContainer>(
        find.byType(AnimatedContainer),
      );
      expect(
        (fillBox.decoration as BoxDecoration).color,
        AppPalette.light.outflow,
      );
    });

    testWidgets('renders multi-segment fill and custom statusLabel',
        (tester) async {
      await tester.pumpWidget(
        _wrap(
          const SizedBox(
            width: 280,
            child: SplitAllocatorBar(
              allocatedMinor: 8000,
              targetMinor: 10000,
              segmentValues: [3000, 5000],
              segmentColors: [Colors.blue, Colors.green],
              statusLabel: '₹20 left to assign',
            ),
          ),
        ),
      );
      expect(find.text('₹20 left to assign'), findsOneWidget);
      expect(find.byType(ColoredBox), findsWidgets);
    });
  });

  group('TactilePressable', () {
    testWidgets('handles tap, longPress, and disabled state', (tester) async {
      var taps = 0;
      var longPresses = 0;

      await tester.pumpWidget(
        _wrap(
          TactilePressable(
            onTap: () => taps++,
            onLongPress: () => longPresses++,
            borderRadius: AppRadii.mdBorder,
            child: const SizedBox(
              width: 120,
              height: 48,
              child: Center(child: Text('Press me')),
            ),
          ),
        ),
      );

      final gesture = await tester.startGesture(
        tester.getCenter(find.text('Press me')),
      );
      await tester.pump(const Duration(milliseconds: 120));
      expect(
        tester.widget<AnimatedScale>(find.byType(AnimatedScale)).scale,
        0.97,
      );
      await gesture.up();
      await tester.pumpAndSettle();
      expect(taps, 1);
      expect(
        tester.widget<AnimatedScale>(find.byType(AnimatedScale)).scale,
        1.0,
      );

      await tester.longPress(find.text('Press me'));
      await tester.pumpAndSettle();
      expect(longPresses, 1);

      // Disabled pressable does not scale down.
      await tester.pumpWidget(
        _wrap(
          const TactilePressable(
            child: SizedBox(
              width: 120,
              height: 48,
              child: Center(child: Text('Disabled')),
            ),
          ),
        ),
      );
      final disabledGesture = await tester.startGesture(
        tester.getCenter(find.text('Disabled')),
      );
      await tester.pump(const Duration(milliseconds: 120));
      expect(
        tester.widget<AnimatedScale>(find.byType(AnimatedScale)).scale,
        1.0,
      );
      await disabledGesture.up();
    });

    testWidgets('exposes button semantics matching enabled state',
        (tester) async {
      final handle = tester.ensureSemantics();
      await tester.pumpWidget(
        _wrap(
          TactilePressable(
            onTap: () {},
            child: const SizedBox(
              width: 100,
              height: 44,
              child: Center(child: Text('Active')),
            ),
          ),
        ),
      );
      final activeSemantics = tester.widget<Semantics>(
        find
            .ancestor(
              of: find.byType(GestureDetector),
              matching: find.byType(Semantics),
            )
            .first,
      );
      expect(activeSemantics.properties.button, isTrue);
      expect(activeSemantics.properties.enabled, isTrue);

      await tester.pumpWidget(
        _wrap(
          const TactilePressable(
            child: SizedBox(
              width: 100,
              height: 44,
              child: Center(child: Text('Inactive')),
            ),
          ),
        ),
      );
      final inactiveSemantics = tester.widget<Semantics>(
        find
            .ancestor(
              of: find.byType(GestureDetector),
              matching: find.byType(Semantics),
            )
            .first,
      );
      expect(inactiveSemantics.properties.button, isTrue);
      expect(inactiveSemantics.properties.enabled, isFalse);
      handle.dispose();
    });
  });

  group('SpaceBadge, SpaceEdgeMarker, PersonAvatar', () {
    testWidgets('SpaceBadge and SpaceEdgeMarker render expected icon and tint',
        (tester) async {
      await tester.pumpWidget(
        _wrap(
          const Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              SpaceEdgeMarker(colorKey: 'jade'),
              SizedBox(width: 8),
              SpaceBadge(iconKey: 'flight', colorKey: 'jade'),
            ],
          ),
        ),
      );

      expect(find.byIcon(Icons.flight_rounded), findsOneWidget);
      final jade = AppPalette.light.tintFor('jade');
      final icon = tester.widget<Icon>(find.byIcon(Icons.flight_rounded));
      expect(icon.color, jade.foreground);
    });

    testWidgets('PersonAvatar computes safe initials and renders self ring',
        (tester) async {
      expect(PersonAvatar.initialsFor(''), '?');
      expect(PersonAvatar.initialsFor('   '), '?');
      expect(PersonAvatar.initialsFor('Anish'), 'A');
      expect(PersonAvatar.initialsFor('Anish Kumar'), 'AK');
      expect(PersonAvatar.initialsFor('  maya   lee   rao  '), 'MR');

      await tester.pumpWidget(
        _wrap(
          const PersonAvatar(
            name: 'Anish Rao',
            colorKey: 'cobalt',
            isSelf: true,
          ),
        ),
      );
      expect(find.text('AR'), findsOneWidget);
      final container = tester.widget<Container>(find.byType(Container));
      final decoration = container.decoration as BoxDecoration;
      expect(decoration.shape, BoxShape.circle);
      expect(
        decoration.border,
        Border.all(color: AppPalette.light.accent, width: 1.5),
      );
      expect(
        find.descendant(
          of: find.byType(PersonAvatar),
          matching: find.byType(FittedBox),
        ),
        findsOneWidget,
      );
    });
  });

  group('EmptyStateView, ErrorRecoveryView, LedgerSectionHeader', () {
    testWidgets('EmptyStateView triggers action callback', (tester) async {
      var acted = false;
      await tester.pumpWidget(
        _wrap(
          EmptyStateView(
            icon: Icons.receipt_long_rounded,
            title: 'No entries yet',
            message: 'Add your first expense to start tracking.',
            actionLabel: 'Add expense',
            onAction: () => acted = true,
          ),
        ),
      );

      expect(find.text('No entries yet'), findsOneWidget);
      expect(
        find.text('Add your first expense to start tracking.'),
        findsOneWidget,
      );
      await tester.tap(find.text('Add expense'));
      expect(acted, isTrue);
    });

    testWidgets('ErrorRecoveryView defaults to Try again and triggers retry',
        (tester) async {
      var retried = false;
      await tester.pumpWidget(
        _wrap(
          ErrorRecoveryView(
            title: 'Could not load spaces',
            message: 'Check your storage and try again.',
            onRetry: () => retried = true,
          ),
        ),
      );

      expect(find.text('Could not load spaces'), findsOneWidget);
      expect(find.text('Try again'), findsOneWidget);
      await tester.tap(find.text('Try again'));
      expect(retried, isTrue);
    });

    testWidgets('LedgerSectionHeader renders title and optional action',
        (tester) async {
      var tapped = false;
      await tester.pumpWidget(
        _wrap(
          LedgerSectionHeader(
            title: 'Recent activity',
            actionLabel: 'See all',
            onAction: () => tapped = true,
          ),
        ),
      );

      expect(find.text('Recent activity'), findsOneWidget);
      await tester.tap(find.text('See all'));
      expect(tapped, isTrue);
    });
  });

  group('SharedAxisRoute', () {
    testWidgets('pushes and pops cleanly in normal and reduced motion',
        (tester) async {
      for (final reduced in [false, true]) {
        final navKey = GlobalKey<NavigatorState>();
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.light,
            navigatorKey: navKey,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(disableAnimations: reduced),
              child: child!,
            ),
            home: const Scaffold(body: Text('Home page')),
          ),
        );

        navKey.currentState!.push(
          SharedAxisRoute<void>(
            direction: reduced
                ? SharedAxisDirection.vertical
                : SharedAxisDirection.horizontal,
            builder: (_) => const Scaffold(body: Text('Detail page')),
          ),
        );
        await tester.pump();
        if (!reduced) {
          await tester.pumpAndSettle();
        }
        expect(find.text('Detail page'), findsOneWidget);

        navKey.currentState!.pop();
        await tester.pump();
        if (!reduced) {
          await tester.pumpAndSettle();
        }
        expect(find.text('Home page'), findsOneWidget);
      }
    });
  });
}
