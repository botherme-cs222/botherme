import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/widgets.dart';

import 'api.dart';

/// Tracks incoming friend request and unread message counts for the bottom navigation bar.
class NavBadgeService extends ChangeNotifier with WidgetsBindingObserver {
  NavBadgeService._();
  static final NavBadgeService instance = NavBadgeService._();

  int _incomingFriendRequests = 0;
  int _unreadMessages = 0;
  Timer? _pollTimer;
  WidgetsBinding? _binding;
  bool _fetching = false;

  int get incomingFriendRequests => _incomingFriendRequests;
  int get unreadMessages => _unreadMessages;

  void startPolling() {
    if (_binding != null) return;
    final binding = WidgetsBinding.instance;
    _binding = binding;
    binding.addObserver(this);
    final state = binding.lifecycleState;
    if (state == null || state == AppLifecycleState.resumed) {
      _startTimer();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _startTimer();
    } else {
      _pollTimer?.cancel();
      _pollTimer = null;
    }
  }

  void _startTimer() {
    if (_pollTimer != null) return;
    refresh();
    _pollTimer = Timer.periodic(const Duration(seconds: 30), (_) => refresh());
  }

  Future<void> refresh() async {
    if (_fetching) return;
    try {
      if (FirebaseAuth.instance.currentUser == null) return;
    } catch (_) {
      return;
    }

    _fetching = true;
    try {
      int? nextFriends;
      int? nextMessages;

      await Future.wait([
        Api.get('/friends/requests')
            .then((raw) {
              final requests = raw as List<dynamic>;
              nextFriends = requests
                  .where((r) => (r as Map)['direction'] == 'incoming')
                  .length;
            })
            .catchError((_) {}),
        Api.get('/messages/unread-count')
            .then((raw) {
              nextMessages = (raw as Map)['unread_count'] as int? ?? 0;
            })
            .catchError((_) {}),
      ]);

      setCounts(
        incomingFriendRequests: nextFriends,
        unreadMessages: nextMessages,
      );
    } finally {
      _fetching = false;
    }
  }

  void setCounts({int? incomingFriendRequests, int? unreadMessages}) {
    final nextFriends = incomingFriendRequests ?? _incomingFriendRequests;
    final nextMessages = unreadMessages ?? _unreadMessages;
    if (nextFriends == _incomingFriendRequests &&
        nextMessages == _unreadMessages) {
      return;
    }
    _incomingFriendRequests = nextFriends;
    _unreadMessages = nextMessages;
    notifyListeners();
  }

  void reset() {
    _binding?.removeObserver(this);
    _binding = null;
    _pollTimer?.cancel();
    _pollTimer = null;
    setCounts(incomingFriendRequests: 0, unreadMessages: 0);
  }
}
