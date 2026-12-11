import 'package:flutter/material.dart';

import '../services/api.dart';
import '../services/badge_service.dart';

class IndividualMessagesScreen extends StatefulWidget {
  const IndividualMessagesScreen({super.key, required this.friendName, required this.recipientId});

  final String friendName;
  final int recipientId;

  @override
  State<IndividualMessagesScreen> createState() => _IndividualMessagesScreenState();
}

class _IndividualMessagesScreenState extends State<IndividualMessagesScreen> {
  final _controller = TextEditingController();
  final _scrollController = ScrollController();
  late Future<List<dynamic>> _messages;
  bool _sending = false;
  int? _currentUserId;
  bool _isFriend = true;

  @override
  void initState() {
    super.initState();
    _messages = _initializeConversation();
  }

  Future<List<dynamic>> _initializeConversation() async {
    final results = await Future.wait([Api.get('/users/me'), Api.get('/friends')]);
    final me = results[0] as Map<String, dynamic>;
    final friends = results[1] as List<dynamic>;
    _currentUserId = me['id'] as int;
    final isFriend = friends.any((f) => (f as Map)['id'] == widget.recipientId);
    if (mounted) setState(() => _isFriend = isFriend);
    return _loadMessages();
  }

  Future<List<dynamic>> _loadMessages() async {
    final list = await Api.get('/messages/${widget.recipientId}') as List<dynamic>;
    NavBadgeService.instance.refresh(afterCurrent: true);
    return list;
  }

  Future<void> _send() async {
    final text = _controller.text.trim();
    if (text.isEmpty || _sending) return;
    setState(() => _sending = true);
    try {
      await Api.post('/messages', {'recipient_id': widget.recipientId, 'body': text});
      _controller.clear();
      if (mounted) setState(() { _messages = _loadMessages(); });
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_scrollController.hasClients) {
          _scrollController.animateTo(_scrollController.position.maxScrollExtent,
              duration: const Duration(milliseconds: 250), curve: Curves.easeOut);
        }
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      if (e.statusCode == 403) {
        setState(() => _isFriend = false);
      } else {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Message could not be sent: $e')));
      }
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Message could not be sent: $e')));
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF7F7F9),
      appBar: AppBar(
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.white,
        leading: IconButton(icon: const Icon(Icons.chevron_left, size: 30), onPressed: () => Navigator.pop(context)),
        titleSpacing: 0,
        title: Row(children: [
          const _FriendAvatar(radius: 17), const SizedBox(width: 10),
          Text(widget.friendName, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: Colors.black)),
        ]),
      ),
      body: Column(children: [
        Expanded(
          child: FutureBuilder<List<dynamic>>(
            future: _messages,
            builder: (context, snapshot) {
              if (snapshot.connectionState == ConnectionState.waiting && !snapshot.hasData) return const Center(child: CircularProgressIndicator());
              if (snapshot.hasError) return Center(child: TextButton(onPressed: () => setState(() { _messages = _initializeConversation(); }), child: const Text('Could not load conversation. Tap to retry.')));
              final messages = snapshot.data ?? [];
              return ListView.builder(
                controller: _scrollController,
                padding: const EdgeInsets.fromLTRB(14, 22, 14, 18),
                itemCount: messages.length,
                itemBuilder: (context, index) {
                  final message = Map<String, dynamic>.from(messages[index] as Map);
                  final mine = message['sender_id'] == _currentUserId;
                  return _MessageBubble(text: message['body'] as String? ?? '', isMine: mine, friendName: widget.friendName);
                },
              );
            },
          ),
        ),
        SafeArea(top: false, child: !_isFriend ? Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          color: const Color(0xFFEDEDED),
          child: Row(children: [
            const Icon(Icons.lock_outline, size: 18, color: Colors.grey),
            const SizedBox(width: 10),
            Expanded(child: Text(
              "You are no longer friends with ${widget.friendName}, so you can't message them.",
              style: const TextStyle(fontSize: 13, color: Colors.black54),
            )),
          ]),
        ) : Container(
          padding: const EdgeInsets.fromLTRB(12, 9, 8, 9), color: Colors.white,
          child: Row(children: [
            Expanded(child: TextField(
              controller: _controller,
              textCapitalization: TextCapitalization.sentences,
              minLines: 1, maxLines: 5,
              onSubmitted: (_) => _send(),
              decoration: InputDecoration(hintText: 'Message', isDense: true, contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10), border: OutlineInputBorder(borderRadius: BorderRadius.circular(20))),
            )),
            IconButton(onPressed: _sending ? null : _send, tooltip: 'Send message', icon: _sending ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.send, color: Colors.blue)),
          ]),
        )),
      ]),
    );
  }
}

class _MessageBubble extends StatelessWidget {
  const _MessageBubble({required this.text, required this.isMine, required this.friendName});
  final String text;
  final bool isMine;
  final String friendName;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 10),
    child: Row(mainAxisAlignment: isMine ? MainAxisAlignment.end : MainAxisAlignment.start, crossAxisAlignment: CrossAxisAlignment.end, children: [
      if (!isMine) ...[const _FriendAvatar(radius: 13), const SizedBox(width: 7)],
      Flexible(child: Container(
        constraints: const BoxConstraints(maxWidth: 280),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(color: isMine ? const Color(0xFF1687F8) : const Color(0xFFE9E9EB), borderRadius: BorderRadius.circular(18)),
        child: Text(text, style: TextStyle(fontSize: 15, height: 1.3, color: isMine ? Colors.white : Colors.black87)),
      )),
    ]),
  );
}

class _FriendAvatar extends StatelessWidget {
  const _FriendAvatar({required this.radius});
  final double radius;
  @override
  Widget build(BuildContext context) => CircleAvatar(radius: radius, backgroundColor: const Color(0xFFD9D9D9), child: Icon(Icons.person, size: radius * 1.2, color: Colors.white));
}
