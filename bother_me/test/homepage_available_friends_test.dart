import 'package:bother_me/pages/homepage.dart';
import 'package:bother_me/services/status_helper.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('excludes users with Do Not BotherMe (dnd) status', () {
    final friends = [
      {'id': 1, 'username': 'alice', 'full_name': 'Alice', 'status': 'irl'},
      {'id': 2, 'username': 'bob', 'full_name': 'Bob', 'status': 'online'},
      {'id': 3, 'username': 'carol', 'full_name': 'Carol', 'status': 'anywhere'},
      {'id': 4, 'username': 'dave', 'full_name': 'Dave', 'status': 'dnd'},
    ];

    final available = HomePage.availableFriendsFrom(friends);

    expect(available, [
      {'name': 'Alice', 'status': 'BotherMe IRL'},
      {'name': 'Bob', 'status': 'BotherMe Online'},
      {'name': 'Carol', 'status': 'BotherMe Anywhere'},
    ]);
  });

  test('includes users with any non-dnd status including null/unknown', () {
    final friends = [
      {'id': 1, 'username': 'eve', 'status': null},
      {'id': 2, 'username': 'frank', 'status': 'custom'},
      {'id': 3, 'username': 'grace', 'status': 'dnd'},
    ];

    final available = HomePage.availableFriendsFrom(friends);

    expect(available.map((f) => f['name']).toList(), ['eve', 'frank']);
    expect(StatusHelper.isAvailable('dnd'), isFalse);
    expect(StatusHelper.isAvailable('irl'), isTrue);
    expect(StatusHelper.isAvailable('online'), isTrue);
    expect(StatusHelper.isAvailable('anywhere'), isTrue);
  });
}
