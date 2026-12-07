import 'package:flutter/material.dart';

import '../services/api.dart';
import 'friends_list.dart';
import 'homepage.dart';
import 'messages_individual.dart';
import 'notifications.dart';

class MessagesScreen extends StatefulWidget {
  const MessagesScreen({super.key});

  @override
  State<MessagesScreen> createState() => _MessagesScreenState();
}

class _MessagesScreenState extends State<MessagesScreen> {
  late Future<List<dynamic>> _conversations;
  final _searchController = TextEditingController();

  @override
  void initState() {
    super.initState();
    _conversations = _loadConversations();
  }

  Future<List<dynamic>> _loadConversations() async =>
      await Api.get('/messages') as List<dynamic>;

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _startConversation() async {
    _searchController.clear();
    final username = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('New message'),
        content: TextField(
          controller: _searchController,
          autofocus: true,
          decoration: const InputDecoration(hintText: 'Search by username'),
          onSubmitted: (value) => Navigator.pop(dialogContext, value.trim()),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.pop(dialogContext, _searchController.text.trim()), child: const Text('Search')),
        ],
      ),
    );
    final query = username?.trim() ?? '';
    if (query.isEmpty || !mounted) return;
    try {
      final results = await Api.get('/users/search?q=${Uri.encodeQueryComponent(query)}') as List<dynamic>;
      if (!mounted) return;
      if (results.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('No users found.')));
        return;
      }
      final selected = await showDialog<Map<String, dynamic>>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('Choose a person'),
          content: SizedBox(width: 320, child: ListView(shrinkWrap: true, children: results.map((raw) {
            final user = Map<String, dynamic>.from(raw as Map);
            return ListTile(title: Text(_displayName(user)), subtitle: Text('@${user['username']}'), onTap: () => Navigator.pop(dialogContext, user));
          }).toList())),
        ),
      );
      if (selected == null || !mounted) return;
      final name = _displayName(selected);
      await Navigator.push(context, MaterialPageRoute(builder: (_) => IndividualMessagesScreen(friendName: name, recipientId: selected['id'] as int)));
      if (mounted) setState(() { _conversations = _loadConversations(); });
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Could not search users: $e')));
    }
  }

  String _displayName(Map<String, dynamic> user) =>
      (user['full_name'] as String?)?.trim().isNotEmpty == true
          ? user['full_name'] as String
          : user['username'] as String? ?? 'Unknown';

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.white,
      appBar: AppBar(
        backgroundColor: Colors.white,
        title: const Text('BotherMe', style: TextStyle(fontFamily: 'serif', fontWeight: FontWeight.bold)),
        actions: [
          IconButton(
            tooltip: 'Refresh messages',
            onPressed: () => setState(() { _conversations = _loadConversations(); }),
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: FutureBuilder<List<dynamic>>(
        future: _conversations,
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snapshot.hasError) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  const Text('Could not load messages. Check your connection and account setup.'),
                  const SizedBox(height: 12),
                  TextButton(onPressed: () => setState(() { _conversations = _loadConversations(); }), child: const Text('Retry')),
                ]),
              ),
            );
          }
          final conversations = snapshot.data ?? [];
          if (conversations.isEmpty) {
            return const Center(child: Text('Your conversations will appear here.'));
          }
          return ListView.separated(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            itemCount: conversations.length,
            separatorBuilder: (_, __) => const Divider(height: 1, indent: 56),
            itemBuilder: (context, index) {
              final conversation = Map<String, dynamic>.from(conversations[index] as Map);
              final name = _displayName(conversation);
              return ListTile(
                onTap: () async {
                  await Navigator.push(context, MaterialPageRoute(
                    builder: (_) => IndividualMessagesScreen(
                      friendName: name,
                      recipientId: conversation['user_id'] as int,
                    ),
                  ));
                  if (mounted) setState(() { _conversations = _loadConversations(); });
                },
                leading: const CircleAvatar(backgroundColor: Color(0xFFD9D9D9), radius: 18, child: Icon(Icons.person, color: Colors.white)),
                title: Text(name, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                subtitle: Text(conversation['last_message'] as String? ?? '', maxLines: 1, overflow: TextOverflow.ellipsis),
                dense: true,
              );
            },
          );
        },
      ),
      floatingActionButton: FloatingActionButton(
        onPressed: _startConversation,
        tooltip: 'New message',
        child: const Icon(Icons.edit),
      ),
      bottomNavigationBar: BottomNavigationBar(
        currentIndex: 2,
        type: BottomNavigationBarType.fixed,
        items: const [
          BottomNavigationBarItem(icon: Icon(Icons.home_outlined), label: 'Home'),
          BottomNavigationBarItem(icon: Icon(Icons.people_outline), label: 'Friends'),
          BottomNavigationBarItem(icon: Icon(Icons.message_outlined), label: 'Messages'),
          BottomNavigationBarItem(icon: Icon(Icons.notifications_outlined), label: 'Notifications'),
        ],
        onTap: (index) {
          final pages = [const HomePage(), const FriendsList(), const MessagesScreen(), const NotificationScreen()];
          if (index != 2) Navigator.pushReplacement(context, MaterialPageRoute(builder: (_) => pages[index]));
        },
      ),
    );
  }
}
