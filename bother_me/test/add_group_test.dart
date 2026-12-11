import 'package:bother_me/pages/bother_request.dart';
import 'package:bother_me/pages/friends_list.dart';
import 'package:bother_me/services/badge_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  tearDown(() {
    NavBadgeService.instance.reset();
  });

  testWidgets('Add group popup creates a group and opens group bother page', (
    tester,
  ) async {
    const friends = [
      Friend(
        userId: 2,
        username: 'bob',
        name: 'Bob Brown',
        status: 'BotherMe IRL',
        online: true,
      ),
      Friend(
        userId: 3,
        username: 'cara',
        name: 'Cara Chen',
        status: 'BotherMe Online',
        online: true,
      ),
    ];

    await tester.pumpWidget(
      MaterialApp(
        home: FriendsList(
          initialFriends: friends,
          loadOnInit: false,
          onCreateGroup: (name, members) async =>
              FriendGroup(id: 1, name: name, members: members),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Bob Brown'), findsOneWidget);
    expect(find.text('Cara Chen'), findsOneWidget);

    await tester.tap(find.text('Add group'));
    await tester.pumpAndSettle();

    expect(find.widgetWithText(AlertDialog, 'Add group'), findsOneWidget);
    expect(find.text('Select friends'), findsOneWidget);

    // Validation when empty
    await tester.tap(find.widgetWithText(TextButton, 'Create'));
    await tester.pump();
    expect(find.text('Please enter a group name.'), findsOneWidget);

    await tester.enterText(
      find.widgetWithText(TextField, 'Group name'),
      'Study Squad',
    );
    await tester.tap(find.widgetWithText(TextButton, 'Create'));
    await tester.pump();
    expect(find.text('Please select at least one friend.'), findsOneWidget);

    await tester.tap(find.widgetWithText(CheckboxListTile, 'Bob Brown'));
    await tester.tap(find.widgetWithText(CheckboxListTile, 'Cara Chen'));
    await tester.tap(find.widgetWithText(TextButton, 'Create'));
    await tester.pumpAndSettle();

    expect(find.text('Study Squad'), findsOneWidget);
    expect(find.text('Groups (1)'), findsOneWidget);

    await tester.tap(find.text('Study Squad'));
    await tester.pumpAndSettle();

    expect(find.byType(BotherRequestScreen), findsOneWidget);
    expect(find.text('Group Send'), findsOneWidget);
    expect(find.text('Group Send (unavailable)'), findsNothing);
    expect(find.text('Bob Brown, Cara Chen'), findsOneWidget);
    expect(find.byIcon(Icons.check), findsOneWidget);

    final groupCheck = tester.widget<Container>(
      find
          .ancestor(
            of: find.byIcon(Icons.check),
            matching: find.byType(Container),
          )
          .first,
    );
    expect((groupCheck.decoration as BoxDecoration).color, Colors.black);
    NavBadgeService.instance.reset();
  });

  testWidgets('Edit and delete group updates list and removes group', (
    tester,
  ) async {
    const friends = [
      Friend(
        userId: 2,
        username: 'bob',
        name: 'Bob Brown',
        status: 'BotherMe IRL',
        online: true,
      ),
      Friend(
        userId: 3,
        username: 'cara',
        name: 'Cara Chen',
        status: 'BotherMe Online',
        online: true,
      ),
    ];

    await tester.pumpWidget(
      MaterialApp(
        home: FriendsList(
          initialFriends: friends,
          loadOnInit: false,
          onCreateGroup: (name, members) async =>
              FriendGroup(id: 10, name: name, members: members),
          onUpdateGroup: (group, name, members) async =>
              FriendGroup(id: group.id, name: name, members: members),
          onDeleteGroup: (_) async {},
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Create group with Bob Brown
    await tester.tap(find.text('Add group'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextField, 'Group name'),
      'Lunch Crew',
    );
    await tester.tap(find.widgetWithText(CheckboxListTile, 'Bob Brown'));
    await tester.tap(find.widgetWithText(TextButton, 'Create'));
    await tester.pumpAndSettle();

    expect(find.text('Lunch Crew'), findsOneWidget);

    // Edit group: rename and swap Bob Brown -> Cara Chen
    await tester.tap(find.byTooltip('Group options'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Edit'));
    await tester.pumpAndSettle();

    expect(find.widgetWithText(AlertDialog, 'Edit group'), findsOneWidget);
    await tester.enterText(
      find.widgetWithText(TextField, 'Group name'),
      'Dinner Crew',
    );
    await tester.tap(find.widgetWithText(CheckboxListTile, 'Bob Brown'));
    await tester.tap(find.widgetWithText(CheckboxListTile, 'Cara Chen'));
    await tester.tap(find.widgetWithText(TextButton, 'Save'));
    await tester.pumpAndSettle();

    expect(find.text('Lunch Crew'), findsNothing);
    expect(find.text('Dinner Crew'), findsOneWidget);
    expect(find.text('1 member · Cara Chen'), findsOneWidget);

    // Delete group
    await tester.tap(find.byTooltip('Group options'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();

    expect(find.widgetWithText(AlertDialog, 'Delete group'), findsOneWidget);
    await tester.tap(find.widgetWithText(TextButton, 'Delete'));
    await tester.pumpAndSettle();

    expect(find.text('Dinner Crew'), findsNothing);
    expect(find.text('Groups'), findsOneWidget);
    NavBadgeService.instance.reset();
  });

  testWidgets('Individual bother keeps Individual selected', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: BotherRequestScreen(recipientId: 2, recipientName: 'Bob Brown'),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      find.text('Individual (notify everyone, send blind)'),
      findsOneWidget,
    );
    expect(find.text('Group Send (unavailable)'), findsOneWidget);
    expect(find.byIcon(Icons.check), findsOneWidget);
    NavBadgeService.instance.reset();
  });
}
