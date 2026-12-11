import 'package:flutter/material.dart';

import '../services/api.dart';
import '../services/status_helper.dart';
import '../widgets/bother_nav_bar.dart';

class BotherRequestScreen extends StatefulWidget {
  final int? recipientId;
  final String? recipientName;
  final Map<int, String>? initialRecipients;
  final bool isGroup;

  const BotherRequestScreen({
    super.key,
    this.recipientId,
    this.recipientName,
    this.initialRecipients,
    this.isGroup = false,
  });

  @override
  State<BotherRequestScreen> createState() => _BotherRequestScreenState();
}

class _BotherRequestScreenState extends State<BotherRequestScreen> {
  final _messageController = TextEditingController();
  final _selectedRecipients = <int, String>{};
  List<Map<String, dynamic>> _friends = [];
  bool _loading = true;
  bool _loadFailed = false;
  bool _sending = false;

  Map<int, String> get _initialRecipients {
    if (widget.initialRecipients != null) {
      return widget.initialRecipients!;
    }
    if (widget.recipientId != null) {
      return {widget.recipientId!: widget.recipientName ?? ''};
    }
    return {};
  }

  @override
  void initState() {
    super.initState();
    _selectedRecipients.addAll(_initialRecipients);
    _loadFriends();
  }

  Future<void> _loadFriends() async {
    setState(() {
      _loading = true;
      _loadFailed = false;
    });
    try {
      final response = await Api.get('/friends') as List<dynamic>;
      if (!mounted) return;
      final friends = response.cast<Map<String, dynamic>>();
      final initialIds = _initialRecipients.keys.toSet();
      setState(() {
        _friends = friends;
        _selectedRecipients.clear();
        for (final friend in friends) {
          final id = friend['id'] as int;
          if (initialIds.contains(id)) {
            _selectedRecipients[id] = StatusHelper.displayName(friend);
          }
        }
      });
    } catch (_) {
      if (mounted) setState(() => _loadFailed = true);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  void dispose() {
    _messageController.dispose();
    super.dispose();
  }

  void _toggleRecipient(int id, String name) {
    setState(() {
      if (_selectedRecipients.containsKey(id)) {
        _selectedRecipients.remove(id);
      } else {
        _selectedRecipients[id] = name;
      }
    });
  }

  void _showMessage(String message) {
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _sendRequest() async {
    if (_sending) return;
    if (_selectedRecipients.isEmpty) {
      _showMessage('Please select at least one recipient.');
      return;
    }
    final message = _messageController.text.trim();
    if (message.isEmpty) {
      _showMessage('Please enter a message.');
      return;
    }
    if (message.runes.length > 2000) {
      _showMessage('Use 2,000 characters or fewer.');
      return;
    }

    setState(() => _sending = true);
    try {
      await Api.post('/bothers', {
        'recipient_ids': _selectedRecipients.keys.toList(),
        'message': message,
      });
      if (!mounted) return;
      _messageController.clear();
      setState(_selectedRecipients.clear);
      _showMessage('Bother request sent!');
    } on ApiException catch (error) {
      if (mounted) _showMessage(_sendError(error));
    } catch (_) {
      if (mounted) {
        _showMessage('Could not send the request. Please try again.');
      }
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  String _sendError(ApiException error) {
    switch (error.statusCode) {
      case 400:
        return 'You cannot send a Bother Request to yourself.';
      case 401:
        return 'Please sign in again to send a request.';
      case 403:
        return 'Choose recipients who are still accepted friends.';
      case 404:
        return 'A recipient is no longer available.';
      case 422:
        return 'Choose at least one friend and enter a message of up to 2,000 characters.';
      default:
        return 'Could not send the request. Please try again.';
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.white,

      appBar: AppBar(
        backgroundColor: const Color(0xFFD9D9D9),
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        title: const Text(
          'BotherMe',
          style: TextStyle(
            fontFamily: 'serif',
            fontWeight: FontWeight.bold,
            color: Colors.black,
          ),
        ),
      ),

      body: ListView(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
        children: [
          const Text(
            'Notification Type',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w500),
          ),

          const SizedBox(height: 8),

          _buildNotificationOption(
            selected: !widget.isGroup,
            label: 'Individual (notify everyone, send blind)',
          ),

          _buildNotificationOption(
            selected: widget.isGroup,
            label: widget.isGroup ? 'Group Send' : 'Group Send (unavailable)',
          ),

          const SizedBox(height: 18),

          const Text(
            'Recipients',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w500),
          ),

          const SizedBox(height: 8),

          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
            decoration: BoxDecoration(
              color: const Color(0xFFD9D9D9),
              borderRadius: BorderRadius.circular(6),
            ),
            child: Text(
              _selectedRecipients.isEmpty
                  ? 'Select recipients'
                  : _selectedRecipients.values.join(', '),
              style: TextStyle(
                fontSize: 12,
                color: _selectedRecipients.isEmpty
                    ? Colors.black54
                    : Colors.black,
              ),
            ),
          ),

          const SizedBox(height: 8),

          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: const Color(0xFFF2F2F2),
              borderRadius: BorderRadius.circular(8),
            ),
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : _loadFailed
                ? TextButton(
                    onPressed: _loadFriends,
                    child: const Text('Could not load friends. Retry'),
                  )
                : _friends.isEmpty
                ? const Text('Add a friend to send a Bother Request.')
                : Column(children: _friends.map(_buildRecipientRow).toList()),
          ),

          const SizedBox(height: 18),

          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: const Color(0xFFF2F2F2),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Message',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w500),
                ),

                const SizedBox(height: 12),

                TextField(
                  controller: _messageController,
                  readOnly: _sending,
                  maxLines: 8,
                  decoration: InputDecoration(
                    hintText: 'Type your notification message here',
                    hintStyle: const TextStyle(fontSize: 12),
                    filled: true,
                    fillColor: const Color(0xFFD9D9D9),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(16),
                      borderSide: BorderSide.none,
                    ),
                  ),
                ),
              ],
            ),
          ),

          const SizedBox(height: 18),

          Row(
            children: [
              Expanded(
                child: Container(
                  height: 46,
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  decoration: BoxDecoration(
                    color: const Color(0xFFD9D9D9),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  alignment: Alignment.centerLeft,
                  child: const Text('Scheduling unavailable'),
                ),
              ),

              const SizedBox(width: 16),

              Expanded(
                child: ElevatedButton(
                  onPressed:
                      _sending || _loading || _loadFailed || _friends.isEmpty
                      ? null
                      : _sendRequest,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFFD9D9D9),
                    foregroundColor: Colors.black,
                    elevation: 0,
                    minimumSize: const Size(double.infinity, 46),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(8),
                    ),
                  ),
                  child: Text(_sending ? 'Sending…' : 'Send Now'),
                ),
              ),
            ],
          ),
        ],
      ),

      bottomNavigationBar: const BotherNavBar(
        currentIndex: 0,
        navigateOnCurrentTap: true,
        backgroundColor: Color(0xFFD9D9D9),
        selectedItemColor: Colors.black,
        unselectedItemColor: Colors.black54,
        selectedFontSize: 11,
        unselectedFontSize: 11,
        elevation: 0,
      ),
    );
  }

  Widget _buildNotificationOption({
    required bool selected,
    required String label,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          Container(
            width: 18,
            height: 18,
            decoration: BoxDecoration(
              color: selected ? Colors.black : const Color(0xFFD9D9D9),
              shape: BoxShape.circle,
            ),
            child: selected
                ? const Icon(Icons.check, size: 12, color: Colors.white)
                : null,
          ),
          const SizedBox(width: 12),
          Expanded(child: Text(label, style: const TextStyle(fontSize: 12))),
        ],
      ),
    );
  }

  Widget _buildRecipientRow(Map<String, dynamic> friend) {
    final id = friend['id'] as int;
    final name = StatusHelper.displayName(friend);
    final apiStatus = friend['status'] as String?;
    final status = StatusHelper.label(apiStatus);
    final color = StatusHelper.color(apiStatus);
    final selected = _selectedRecipients.containsKey(id);

    return InkWell(
      onTap: _sending ? null : () => _toggleRecipient(id, name),
      child: Container(
        margin: const EdgeInsets.only(bottom: 6),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
        decoration: BoxDecoration(
          color: selected ? const Color(0xFFC8C8C8) : const Color(0xFFD9D9D9),
          borderRadius: BorderRadius.circular(6),
          border: selected ? Border.all(color: Colors.black54) : null,
        ),
        child: Row(
          children: [
            Expanded(child: Text(name, style: const TextStyle(fontSize: 12))),
            Text('Last Status: $status', style: const TextStyle(fontSize: 10)),
            const SizedBox(width: 8),
            Container(
              width: 14,
              height: 14,
              decoration: BoxDecoration(color: color, shape: BoxShape.circle),
            ),
          ],
        ),
      ),
    );
  }
}
