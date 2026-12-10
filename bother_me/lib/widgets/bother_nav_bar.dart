import 'package:flutter/material.dart';

import '../pages/friends_list.dart';
import '../pages/homepage.dart';
import '../pages/messages.dart';
import '../pages/notifications.dart';
import '../services/badge_service.dart';

class BotherNavBar extends StatefulWidget {
  const BotherNavBar({
    super.key,
    required this.currentIndex,
    this.backgroundColor,
    this.selectedItemColor,
    this.unselectedItemColor,
    this.selectedFontSize = 12,
    this.unselectedFontSize = 12,
    this.elevation,
    this.useActiveIcons = false,
    this.navigateOnCurrentTap = false,
    this.enablePolling = true,
  });

  final int currentIndex;
  final Color? backgroundColor;
  final Color? selectedItemColor;
  final Color? unselectedItemColor;
  final double selectedFontSize;
  final double unselectedFontSize;
  final double? elevation;
  final bool useActiveIcons;
  final bool navigateOnCurrentTap;
  final bool enablePolling;

  @override
  State<BotherNavBar> createState() => _BotherNavBarState();
}

class _BotherNavBarState extends State<BotherNavBar> {
  @override
  void initState() {
    super.initState();
    if (widget.enablePolling) {
      NavBadgeService.instance.startPolling();
    }
  }

  Widget _badgedIcon(IconData iconData, int count) {
    final icon = Icon(iconData);
    return Badge(
      isLabelVisible: count > 0,
      label: Text(count > 99 ? '99+' : '$count'),
      backgroundColor: Colors.red,
      textColor: Colors.white,
      child: icon,
    );
  }

  void _onTap(BuildContext context, int index) {
    if (index == widget.currentIndex && !widget.navigateOnCurrentTap) {
      return;
    }
    final pages = [
      const HomePage(),
      const FriendsList(),
      const MessagesScreen(),
      const NotificationScreen(),
    ];
    Navigator.pushReplacement(
      context,
      MaterialPageRoute(builder: (_) => pages[index]),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: NavBadgeService.instance,
      builder: (context, _) {
        final badges = NavBadgeService.instance;
        return BottomNavigationBar(
          currentIndex: widget.currentIndex,
          type: BottomNavigationBarType.fixed,
          backgroundColor: widget.backgroundColor,
          selectedItemColor: widget.selectedItemColor,
          unselectedItemColor: widget.unselectedItemColor,
          selectedFontSize: widget.selectedFontSize,
          unselectedFontSize: widget.unselectedFontSize,
          elevation: widget.elevation,
          items: [
            BottomNavigationBarItem(
              icon: const Icon(Icons.home_outlined),
              activeIcon: widget.useActiveIcons ? const Icon(Icons.home) : null,
              label: 'Home',
            ),
            BottomNavigationBarItem(
              icon: _badgedIcon(
                Icons.people_outline,
                badges.incomingFriendRequests,
              ),
              activeIcon: widget.useActiveIcons
                  ? _badgedIcon(Icons.people, badges.incomingFriendRequests)
                  : null,
              label: 'Friends',
            ),
            BottomNavigationBarItem(
              icon: _badgedIcon(Icons.message_outlined, badges.unreadMessages),
              activeIcon: widget.useActiveIcons
                  ? _badgedIcon(Icons.message, badges.unreadMessages)
                  : null,
              label: 'Messages',
            ),
            BottomNavigationBarItem(
              icon: _badgedIcon(
                Icons.notifications_outlined,
                badges.unreadBothers,
              ),
              activeIcon: widget.useActiveIcons
                  ? _badgedIcon(Icons.notifications, badges.unreadBothers)
                  : null,
              label: 'Notifications',
            ),
          ],
          onTap: (index) => _onTap(context, index),
        );
      },
    );
  }
}
