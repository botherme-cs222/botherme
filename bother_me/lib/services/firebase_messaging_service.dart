import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import 'api.dart';
import 'badge_service.dart';
import 'local_notifications_service.dart';

class FirebaseMessagingService with WidgetsBindingObserver {
  FirebaseMessagingService._();

  static final _instance = FirebaseMessagingService._();
  factory FirebaseMessagingService.instance() => _instance;

  final _registeredFids = <String>{};
  Future<void> _deviceUpdates = Future.value();
  String? _fid;
  String? _activeUid;
  bool _initialized = false;
  bool _registering = false;

  bool get _isIOS => defaultTargetPlatform == TargetPlatform.iOS;

  Future<void> init() async {
    if (_initialized ||
        kIsWeb ||
        (!_isIOS && defaultTargetPlatform != TargetPlatform.android)) {
      return;
    }
    _initialized = true;
    WidgetsBinding.instance.addObserver(this);
    final messaging = FirebaseMessaging.instance;
    messaging.onRegistered.listen(
      _onRegistered,
      onError: (Object error) {
        debugPrint('Push registration event failed: ${error.runtimeType}');
      },
    );
    FirebaseMessaging.onMessage.listen(_showForegroundBother);
    try {
      if (_isIOS) {
        await messaging.setForegroundNotificationPresentationOptions(
          alert: true,
          sound: true,
        );
      } else {
        await LocalNotificationsService.instance().init();
      }
    } catch (error) {
      debugPrint('Push display setup failed: ${error.runtimeType}');
    }
  }

  // Called after the Firebase account has a PostgreSQL profile.
  void startSession(String uid) {
    if (!_initialized) return;
    _activeUid = uid;
    final fid = _fid;
    if (fid != null) _onRegistered(fid);
    unawaited(_register());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && _activeUid != null) {
      final fid = _fid;
      if (fid != null) _onRegistered(fid);
      unawaited(_register());
    }
  }

  Future<void> _register() async {
    final uid = _activeUid;
    if (uid == null || _registering || _registeredFids.contains(_fid)) return;
    _registering = true;
    try {
      final messaging = FirebaseMessaging.instance;
      final permission = await messaging.requestPermission();
      if (permission.authorizationStatus == AuthorizationStatus.denied) return;
      if (_isIOS) {
        // APNs can finish registering shortly after the permission prompt.
        for (
          var attempt = 0;
          await messaging.getAPNSToken() == null;
          attempt++
        ) {
          if (attempt == 4 || uid != _activeUid) return;
          await Future<void>.delayed(const Duration(milliseconds: 500));
        }
      }
      if (uid == _activeUid) await messaging.register();
    } catch (error) {
      debugPrint('Push registration failed: ${error.runtimeType}');
    } finally {
      _registering = false;
    }
  }

  void _onRegistered(String fid) {
    _fid = fid;
    final uid = _activeUid;
    if (uid == null) return;
    _deviceUpdates = _deviceUpdates.then((_) async {
      if (uid != _activeUid || FirebaseAuth.instance.currentUser?.uid != uid) {
        return;
      }
      try {
        if (!_registeredFids.contains(fid)) {
          await Api.put('/users/me/push-devices', {
            'fid': fid,
          }).timeout(const Duration(seconds: 5));
          _registeredFids.add(fid);
        }
        for (final oldFid in _registeredFids.toList()) {
          if (oldFid == _fid || uid != _activeUid) continue;
          await _removeDevice(oldFid);
        }
      } catch (error) {
        debugPrint('Push device sync failed: ${error.runtimeType}');
      }
    });
  }

  Future<void> _removeDevice(String fid) async {
    await Api.delete('/users/me/push-devices/${Uri.encodeComponent(fid)}')
        .timeout(const Duration(seconds: 5));
    _registeredFids.remove(fid);
  }

  Future<void> endSession() async {
    _activeUid = null;
    await _deviceUpdates;
    final devices = {..._registeredFids, ?_fid};
    await Future.wait(
      devices.map((fid) async {
        try {
          await _removeDevice(fid);
        } catch (error) {
          debugPrint('Push device removal failed: ${error.runtimeType}');
        }
      }),
    );
    _registeredFids.clear();
    if (devices.isEmpty) return;
    try {
      await FirebaseMessaging.instance.unregister().timeout(
        const Duration(seconds: 5),
      );
      _fid = null;
    } catch (error) {
      debugPrint('Push unregistration failed: ${error.runtimeType}');
    }
  }

  Future<void> _showForegroundBother(RemoteMessage message) async {
    if (message.data['type'] != 'bother' || _activeUid == null) return;
    unawaited(NavBadgeService.instance.refresh(afterCurrent: true));
    final notification = message.notification;
    if (_isIOS || notification == null) return;
    try {
      await LocalNotificationsService.instance().showNotification(
        notification.title,
        notification.body,
        null,
      );
    } catch (error) {
      debugPrint('Push display failed: ${error.runtimeType}');
    }
  }
}
