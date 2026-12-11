import 'package:flutter/material.dart';

import '../services/api.dart';
import '../services/badge_service.dart';
import '../widgets/bother_nav_bar.dart';

class NotificationScreen extends StatefulWidget {
  const NotificationScreen({super.key});

  @override
  State<NotificationScreen> createState() => _NotificationScreenState();
}

class _NotificationScreenState extends State<NotificationScreen> {
  late Future<List<Map<String, dynamic>>> _inbox;
  final _markingRead = <int>{};
  final _readEntries = <int>{};

  @override
  void initState() {
    super.initState();
    _inbox = _loadInbox();
  }

  Future<List<Map<String, dynamic>>> _loadInbox() async {
    final response = await Api.get('/bothers/inbox') as List<dynamic>;
    return response.cast<Map<String, dynamic>>();
  }

  Future<void> _refreshInbox() async {
    final inbox = _loadInbox();
    setState(() => _inbox = inbox);
    try {
      await inbox;
    } catch (_) {
      // FutureBuilder displays the load error and retry button.
    }
  }

  Future<void> _markRead(int id) async {
    if (!_markingRead.add(id)) return;
    try {
      await Api.patch('/bothers/$id/read', {});
      NavBadgeService.instance.refresh(afterCurrent: true);
      if (mounted) setState(() => _readEntries.add(id));
    } catch (error) {
      final failure = error is ApiException
          ? 'HTTP ${error.statusCode}'
          : error.runtimeType.toString();
      debugPrint('Could not mark bother $id as read: $failure');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Could not mark the request as read ($failure).'),
          ),
        );
      }
    } finally {
      _markingRead.remove(id);
    }
  }

  String _formatTime(BuildContext context, String timestamp) {
    final time = DateTime.parse(timestamp).toLocal();
    final localizations = MaterialLocalizations.of(context);
    final clock = localizations.formatTimeOfDay(TimeOfDay.fromDateTime(time));
    if (DateUtils.isSameDay(time, DateTime.now())) return clock;
    return '${localizations.formatShortDate(time)} · $clock';
  }

  Widget _buildEntry(BuildContext context, Map<String, dynamic> entry) {
    final name = (entry['sender_full_name'] as String?)?.trim();
    final id = entry['id'] as int;
    final unread = entry['read_at'] == null && !_readEntries.contains(id);
    return ListTile(
      leading: CircleAvatar(
        backgroundColor: const Color(0xFFD9D9D9),
        radius: 14,
        child: unread ? const Icon(Icons.circle, size: 8) : null,
      ),
      title: Text(
        name == null || name.isEmpty
            ? entry['sender_username'] as String
            : name,
        style: TextStyle(
          fontWeight: unread ? FontWeight.bold : FontWeight.normal,
          fontSize: 12,
        ),
      ),
      subtitle: Text(
        entry['message'] as String,
        style: const TextStyle(fontSize: 10),
      ),
      trailing: Text(
        _formatTime(context, entry['created_at'] as String),
        style: const TextStyle(fontSize: 9, color: Colors.grey),
      ),
      dense: true,
      onTap: unread ? () => _markRead(id) : null,
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.white,
      appBar: AppBar(
        backgroundColor: Colors.white,
        title: const Text(
          'BotherMe',
          style: TextStyle(fontFamily: 'serif', fontWeight: FontWeight.bold),
        ),
      ),
      body: FutureBuilder<List<Map<String, dynamic>>>(
        future: _inbox,
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting &&
              !snapshot.hasData) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snapshot.hasError) {
            return Center(
              child: TextButton(
                onPressed: _refreshInbox,
                child: const Text('Could not load notifications. Retry'),
              ),
            );
          }
          final entries = snapshot.data ?? [];
          return RefreshIndicator(
            onRefresh: _refreshInbox,
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.symmetric(horizontal: 16),
              children: [
                if (entries.isEmpty)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 24),
                    child: Center(child: Text('No Bother Requests yet.')),
                  ),
                for (final entry in entries) _buildEntry(context, entry),
              ],
            ),
          );
        },
      ),
      bottomNavigationBar: const BotherNavBar(currentIndex: 3),
    );
  }
}
