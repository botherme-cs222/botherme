import 'package:bother_me/services/badge_service.dart';
import 'package:bother_me/widgets/bother_nav_bar.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  setUp(() {
    NavBadgeService.instance.reset();
  });

  tearDown(() {
    NavBadgeService.instance.reset();
  });

  testWidgets(
    'shows and updates badges on Friends, Messages, and Notifications icons',
    (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            bottomNavigationBar: BotherNavBar(
              currentIndex: 0,
              enablePolling: false,
            ),
          ),
        ),
      );

      expect(find.text('1'), findsNothing);
      expect(find.text('2'), findsNothing);

      NavBadgeService.instance.setCounts(
        incomingFriendRequests: 2,
        unreadMessages: 5,
        unreadBothers: 3,
      );
      await tester.pump();

      expect(find.text('2'), findsOneWidget);
      expect(find.text('5'), findsOneWidget);
      expect(find.text('3'), findsOneWidget);

      NavBadgeService.instance.setCounts(
        incomingFriendRequests: 0,
        unreadMessages: 120,
      );
      await tester.pump();

      expect(find.text('2'), findsNothing);
      expect(find.text('99+'), findsOneWidget);

      NavBadgeService.instance.reset();
      await tester.pump();

      expect(find.text('99+'), findsNothing);
      expect(find.text('3'), findsNothing);
    },
  );
}
