import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/widgets.dart';

import 'api.dart';

/// Tracks incoming friend request, unread message, and unread Bother Request counts for the bottom navigation bar.
class NavBadgeService extends ChangeNotifier with WidgetsBindingObserver {
  NavBadgeService._();
  static final NavBadgeService instance = NavBadgeService._();

  int _incomingFriendRequests = 0;
  int _unreadMessages = 0;
  int _unreadBothers = 0;
  Timer? _pollTimer;
  WidgetsBinding? _binding;
  bool _fetching = false;
  bool _refreshQueued = false;
  int _sessionGeneration = 0;

  int get incomingFriendRequests => _incomingFriendRequests;
  int get unreadMessages => _unreadMessages;
  int get unreadBothers => _unreadBothers;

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

  Future<void> refresh({bool afterCurrent = false}) async {
    if (_fetching) {
      if (afterCurrent) _refreshQueued = true;
      return;
    }
    try {
      if (FirebaseAuth.instance.currentUser == null) return;
    } catch (_) {
      return;
    }

    final generation = _sessionGeneration;
    _fetching = true;
    try {
      int? nextFriends;
      int? nextMessages;
      int? nextBothers;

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
        Api.get('/bothers/unread-count')
            .then((raw) {
              nextBothers = (raw as Map)['unread_count'] as int? ?? 0;
            })
            .catchError((_) {}),
      ]);

      if (generation != _sessionGeneration) return;
      setCounts(
        incomingFriendRequests: nextFriends,
        unreadMessages: nextMessages,
        unreadBothers: nextBothers,
      );
    } finally {
      _fetching = false;
      if (_refreshQueued) {
        _refreshQueued = false;
        unawaited(refresh());
      }
    }
  }

  void setCounts({
    int? incomingFriendRequests,
    int? unreadMessages,
    int? unreadBothers,
  }) {
    final nextFriends = incomingFriendRequests ?? _incomingFriendRequests;
    final nextMessages = unreadMessages ?? _unreadMessages;
    final nextBothers = unreadBothers ?? _unreadBothers;
    if (nextFriends == _incomingFriendRequests &&
        nextMessages == _unreadMessages &&
        nextBothers == _unreadBothers) {
      return;
    }
    _incomingFriendRequests = nextFriends;
    _unreadMessages = nextMessages;
    _unreadBothers = nextBothers;
    notifyListeners();
  }

  void reset() {
    _binding?.removeObserver(this);
    _binding = null;
    _pollTimer?.cancel();
    _pollTimer = null;
    _refreshQueued = false;
    _sessionGeneration++;
    setCounts(incomingFriendRequests: 0, unreadMessages: 0, unreadBothers: 0);
  }
}
