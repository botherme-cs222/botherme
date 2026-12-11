import 'dart:convert';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

import '../services/api.dart';
import '../services/badge_service.dart';
import '../services/status_helper.dart';
import '../widgets/bother_nav_bar.dart';
import 'bother_request.dart';

class Friend {
  final int? userId;
  final String? username;
  final String name;
  final String status;
  final bool online;
  final bool pending;
  final Color? statusColor;

  const Friend({
    this.userId,
    this.username,
    required this.name,
    required this.status,
    this.online = false,
    this.pending = false,
    this.statusColor,
  });
}

class FriendGroup {
  final int? id;
  final String name;
  final List<Friend> members;

  const FriendGroup({
    this.id,
    required this.name,
    required this.members,
  });
}

class FriendsList extends StatefulWidget {
  final List<Friend>? initialFriends;
  final bool loadOnInit;
  final Future<FriendGroup> Function(String name, List<Friend> members)?
  onCreateGroup;
  final Future<FriendGroup> Function(
    FriendGroup group,
    String name,
    List<Friend> members,
  )?
  onUpdateGroup;
  final Future<void> Function(FriendGroup group)? onDeleteGroup;

  const FriendsList({
    super.key,
    this.initialFriends,
    this.loadOnInit = true,
    this.onCreateGroup,
    this.onUpdateGroup,
    this.onDeleteGroup,
  });

  @override
  State<FriendsList> createState() => _FriendsListState();
}

class _FriendsListState extends State<FriendsList> {
  String _query = '';
  bool _loading = true;
  String? _loadError;

  static final Map<String, List<FriendGroup>> _localGroupsByUid = {};

  final TextEditingController _addController = TextEditingController();
  final TextEditingController _groupNameController = TextEditingController();
  List<Friend> _friends = [];
  List<FriendGroup> _groups = [];
  List<Map<String, dynamic>> _incomingRequests = [];
  List<Friend> _outgoingRequests = [];

  @override
  void initState() {
    super.initState();
    _friends = List<Friend>.from(widget.initialFriends ?? const []);
    _loading = widget.loadOnInit && widget.initialFriends == null;
    _groups = List<FriendGroup>.from(
      _localGroupsByUid[_currentUidKey()] ?? const [],
    );
    if (widget.loadOnInit) {
      _loadFriendsData();
    }
  }

  @override
  void dispose() {
    _addController.dispose();
    _groupNameController.dispose();
    super.dispose();
  }

  String _currentUidKey() {
    try {
      return FirebaseAuth.instance.currentUser?.uid ?? '';
    } catch (_) {
      return '';
    }
  }

  Friend _friendFromApi(Map<String, dynamic> user) {
    final apiStatus = user['status'] as String?;
    return Friend(
      userId: user['id'] as int?,
      username: user['username'] as String?,
      name: StatusHelper.displayName(user),
      status: StatusHelper.label(apiStatus),
      online: StatusHelper.isAvailable(apiStatus),
      statusColor: StatusHelper.color(apiStatus),
    );
  }

  FriendGroup _groupFromApi(Map<String, dynamic> raw) {
    final membersRaw = raw['members'] as List<dynamic>? ?? const [];
    return FriendGroup(
      id: raw['id'] as int?,
      name: (raw['name'] as String?) ?? 'Group',
      members: membersRaw
          .map((m) => _friendFromApi(Map<String, dynamic>.from(m as Map)))
          .toList(),
    );
  }

  Future<void> _loadFriendsData({bool silent = false}) async {
    try {
      final results = await Future.wait([
        Api.get('/friends'),
        Api.get('/friends/requests'),
      ]);
      if (!mounted) return;

      final friendsRaw = results[0] as List<dynamic>;
      final requestsRaw = results[1] as List<dynamic>;

      final loadedFriends = friendsRaw
          .map((raw) => _friendFromApi(Map<String, dynamic>.from(raw as Map)))
          .toList();

      var loadedGroups = List<FriendGroup>.from(
        _localGroupsByUid[_currentUidKey()] ?? const [],
      );
      try {
        final groupsRaw = await Api.get('/groups') as List<dynamic>;
        if (!mounted) return;
        loadedGroups = groupsRaw
            .map((raw) => _groupFromApi(Map<String, dynamic>.from(raw as Map)))
            .toList();
      } on ApiException catch (e) {
        if (e.statusCode != 404) {
          // Keep local fallback groups if backend groups cannot be loaded.
        }
      } catch (_) {}

      final incoming = <Map<String, dynamic>>[];
      final outgoing = <Friend>[];
      for (final raw in requestsRaw) {
        final req = Map<String, dynamic>.from(raw as Map);
        if (req['direction'] == 'incoming') {
          incoming.add(req);
        } else {
          outgoing.add(
            Friend(
              userId: req['user_id'] as int?,
              username: req['username'] as String?,
              name: StatusHelper.displayName(req),
              status: 'Need to accept friend request',
              online: false,
              pending: true,
            ),
          );
        }
      }

      setState(() {
        _friends = loadedFriends;
        _groups = loadedGroups;
        _incomingRequests = incoming;
        _outgoingRequests = outgoing;
        _loading = false;
        _loadError = null;
      });
      NavBadgeService.instance.setCounts(
        incomingFriendRequests: incoming.length,
      );
    } catch (e) {
      if (!mounted || silent) return;
      setState(() {
        _loading = false;
        _loadError = '$e';
      });
    }
  }

  String _extractErrorMessage(ApiException e) {
    try {
      final decoded = jsonDecode(e.body);
      if (decoded is Map && decoded['detail'] is String) {
        return decoded['detail'] as String;
      }
    } catch (_) {}
    return 'Request failed (${e.statusCode})';
  }

  Future<void> _showAddFriendDialog() async {
    _addController.clear();

    final query = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Add friend'),
        content: TextField(
          controller: _addController,
          autofocus: true,
          decoration: const InputDecoration(hintText: 'Search by username'),
          onSubmitted: (value) => Navigator.pop(dialogContext, value.trim()),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () =>
                Navigator.pop(dialogContext, _addController.text.trim()),
            child: const Text('Search'),
          ),
        ],
      ),
    );

    final trimmed = query?.trim() ?? '';
    if (trimmed.isEmpty || !mounted) return;

    try {
      final results = await Api.get(
        '/users/search?q=${Uri.encodeQueryComponent(trimmed)}',
      ) as List<dynamic>;
      if (!mounted) return;
      if (results.isEmpty) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('No users found.')));
        return;
      }

      final selected = await showDialog<Map<String, dynamic>>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('Choose a person'),
          content: SizedBox(
            width: 320,
            child: ListView(
              shrinkWrap: true,
              children: results.map((raw) {
                final user = Map<String, dynamic>.from(raw as Map);
                return ListTile(
                  title: Text(StatusHelper.displayName(user)),
                  subtitle: Text('@${user['username']}'),
                  onTap: () => Navigator.pop(dialogContext, user),
                );
              }).toList(),
            ),
          ),
        ),
      );
      if (selected == null || !mounted) return;

      await Api.post('/friends/requests', {'addressee_id': selected['id']});
      await _loadFriendsData(silent: true);
      if (!mounted) return;
      setState(() => _query = '');
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Friend request sent to @${selected['username']}'),
        ),
      );
    } on ApiException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(_extractErrorMessage(e))));
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not send friend request: $e')),
      );
    }
  }

  bool _matchesGroup(FriendGroup a, FriendGroup b) =>
      a.id != null && b.id != null ? a.id == b.id : identical(a, b);

  Future<void> _showGroupDialog({FriendGroup? group}) async {
    final isEdit = group != null;
    if (isEdit) {
      _groupNameController.text = group.name;
    } else {
      _groupNameController.clear();
    }
    final selectedIds = <int>{
      if (isEdit)
        ...group.members.map((m) => m.userId).whereType<int>(),
    };
    String? validationError;

    final result = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setDialogState) => AlertDialog(
          title: Text(isEdit ? 'Edit group' : 'Add group'),
          content: SizedBox(
            width: 320,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextField(
                  controller: _groupNameController,
                  autofocus: true,
                  decoration: const InputDecoration(hintText: 'Group name'),
                  onChanged: (_) {
                    if (validationError != null) {
                      setDialogState(() => validationError = null);
                    }
                  },
                ),
                const SizedBox(height: 12),
                const Text(
                  'Select friends',
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12),
                ),
                const SizedBox(height: 6),
                if (_friends.isEmpty)
                  const Text(
                    'No friends yet. Add friends first.',
                    style: TextStyle(fontSize: 12, color: Colors.grey),
                  )
                else
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 220),
                    child: SingleChildScrollView(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: _friends
                            .where((f) => f.userId != null)
                            .map((friend) {
                              final id = friend.userId!;
                              return CheckboxListTile(
                                value: selectedIds.contains(id),
                                controlAffinity:
                                    ListTileControlAffinity.leading,
                                dense: true,
                                contentPadding: EdgeInsets.zero,
                                title: Text(
                                  friend.name,
                                  style: const TextStyle(fontSize: 13),
                                ),
                                subtitle: friend.username != null
                                    ? Text(
                                        '@${friend.username}',
                                        style: const TextStyle(fontSize: 11),
                                      )
                                    : null,
                                onChanged: (checked) {
                                  setDialogState(() {
                                    if (checked == true) {
                                      selectedIds.add(id);
                                    } else {
                                      selectedIds.remove(id);
                                    }
                                    validationError = null;
                                  });
                                },
                              );
                            })
                            .toList(),
                      ),
                    ),
                  ),
                if (validationError != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(
                      validationError!,
                      style: const TextStyle(color: Colors.red, fontSize: 12),
                    ),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('Cancel'),
            ),
            TextButton(
              onPressed: () {
                final name = _groupNameController.text.trim();
                if (name.isEmpty) {
                  setDialogState(
                    () => validationError = 'Please enter a group name.',
                  );
                  return;
                }
                if (selectedIds.isEmpty) {
                  setDialogState(
                    () => validationError = 'Please select at least one friend.',
                  );
                  return;
                }
                Navigator.pop(dialogContext, {
                  'name': name,
                  'member_ids': selectedIds.toList(),
                });
              },
              child: Text(isEdit ? 'Save' : 'Create'),
            ),
          ],
        ),
      ),
    );

    if (result == null || !mounted) return;
    final name = result['name'] as String;
    final memberIds = result['member_ids'] as List<int>;
    final selectedFriends = _friends
        .where((f) => f.userId != null && memberIds.contains(f.userId))
        .toList();

    if (isEdit) {
      await _saveEditedGroup(group, name, memberIds, selectedFriends);
      return;
    }

    try {
      final created = widget.onCreateGroup != null
          ? await widget.onCreateGroup!(name, selectedFriends)
          : _groupFromApi(
              await Api.post('/groups', {
                    'name': name,
                    'member_ids': memberIds,
                  })
                  as Map<String, dynamic>,
            );
      if (!mounted) return;
      setState(() => _groups = [created, ..._groups]);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Group "$name" created')),
      );
    } on ApiException catch (e) {
      if (!mounted) return;
      if (e.statusCode == 404) {
        final created = FriendGroup(name: name, members: selectedFriends);
        final uidKey = _currentUidKey();
        final list = _localGroupsByUid.putIfAbsent(uidKey, () => []);
        list.insert(0, created);
        setState(() => _groups = List<FriendGroup>.from(list));
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Group "$name" created')),
        );
        return;
      }
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(_extractErrorMessage(e))));
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not create group: $e')),
      );
    }
  }

  void _applyUpdatedGroup(FriendGroup previous, FriendGroup updated) {
    final list = _localGroupsByUid[_currentUidKey()];
    if (list != null) {
      final idx = list.indexWhere((g) => _matchesGroup(g, previous));
      if (idx != -1) list[idx] = updated;
    }
    setState(() {
      _groups = _groups
          .map((g) => _matchesGroup(g, previous) ? updated : g)
          .toList();
    });
  }

  Future<void> _saveEditedGroup(
    FriendGroup group,
    String name,
    List<int> memberIds,
    List<Friend> selectedFriends,
  ) async {
    try {
      FriendGroup updated;
      if (widget.onUpdateGroup != null) {
        updated = await widget.onUpdateGroup!(group, name, selectedFriends);
      } else if (group.id == null) {
        updated = FriendGroup(name: name, members: selectedFriends);
      } else {
        updated = _groupFromApi(
          await Api.patch('/groups/${group.id}', {
                'name': name,
                'member_ids': memberIds,
              })
              as Map<String, dynamic>,
        );
      }
      if (!mounted) return;
      _applyUpdatedGroup(group, updated);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Group "$name" updated')),
      );
    } on ApiException catch (e) {
      if (!mounted) return;
      if (e.statusCode == 404) {
        _applyUpdatedGroup(
          group,
          FriendGroup(id: group.id, name: name, members: selectedFriends),
        );
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Group "$name" updated')),
        );
        return;
      }
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(_extractErrorMessage(e))));
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not update group: $e')),
      );
    }
  }

  Future<void> _deleteGroup(FriendGroup group) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Delete group'),
        content: Text('Delete "${group.name}"?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            style: TextButton.styleFrom(foregroundColor: Colors.red),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    try {
      if (widget.onDeleteGroup != null) {
        await widget.onDeleteGroup!(group);
      } else if (group.id != null) {
        await Api.delete('/groups/${group.id}');
      }
    } on ApiException catch (e) {
      if (!mounted) return;
      if (e.statusCode != 404) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(_extractErrorMessage(e))));
        return;
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not delete group: $e')),
      );
      return;
    }

    if (!mounted) return;
    _localGroupsByUid[_currentUidKey()]?.removeWhere(
      (g) => _matchesGroup(g, group),
    );
    setState(() {
      _groups = _groups.where((g) => !_matchesGroup(g, group)).toList();
    });
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('Group "${group.name}" deleted')),
    );
  }

  Future<void> _respondToRequest(int requesterId, bool accept) async {
    try {
      await Api.post(
        '/friends/requests/$requesterId/${accept ? 'accept' : 'deny'}',
      );
      await _loadFriendsData(silent: true);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            accept ? 'Friend request accepted' : 'Friend request declined',
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not update friend request: $e')),
      );
    }
  }

  Future<void> _removeFriend(Friend friend) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text('Remove ${friend.name}?'),
        content: const Text(
          'They will be removed from your friends list and you will no longer be able to bother each other.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            style: TextButton.styleFrom(foregroundColor: Colors.red),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    try {
      await Api.delete('/friends/${friend.userId}');
      await _loadFriendsData(silent: true);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Removed ${friend.name} from friends')),
      );
    } on ApiException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(_extractErrorMessage(e))));
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not remove friend: $e')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final filteredFriends = _friends
        .where(
          (f) => f.name.toLowerCase().contains(_query.toLowerCase().trim()),
        )
        .toList();
    final filteredGroups = _groups
        .where(
          (g) => g.name.toLowerCase().contains(_query.toLowerCase().trim()),
        )
        .toList();

    return Scaffold(
      backgroundColor: Colors.white,
      appBar: AppBar(
        backgroundColor: Colors.white,
        title: const Text(
          'BotherMe',
          style: TextStyle(fontFamily: 'serif', fontWeight: FontWeight.bold),
        ),
        actions: [
          IconButton(
            tooltip: 'Refresh friends',
            onPressed: () => _loadFriendsData(),
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        children: [
          const SizedBox(height: 8),

          // Search bar
          TextField(
            onChanged: (value) => setState(() => _query = value),
            decoration: InputDecoration(
              hintText: 'Search friends',
              hintStyle: const TextStyle(fontSize: 13, color: Colors.grey),
              prefixIcon: const Icon(Icons.search, size: 20),
              filled: true,
              fillColor: const Color(0xFFF2F2F2),
              contentPadding: const EdgeInsets.symmetric(vertical: 0),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(24),
                borderSide: BorderSide.none,
              ),
            ),
          ),
          const SizedBox(height: 12),

          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const CircleAvatar(
              backgroundColor: Color(0xFFE8E0F0),
              radius: 20,
              child: Icon(
                Icons.person_add_alt_1,
                size: 20,
                color: Color(0xFF6B4FA0),
              ),
            ),
            title: const Text(
              'Add friend',
              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
            ),
            subtitle: const Text(
              'Find people by username',
              style: TextStyle(fontSize: 11),
            ),
            trailing: const Icon(Icons.chevron_right, color: Colors.grey),
            onTap: _showAddFriendDialog,
          ),
          const Divider(),

          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                _groups.isEmpty ? 'Groups' : 'Groups (${_groups.length})',
                style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12),
              ),
              TextButton.icon(
                onPressed: _showGroupDialog,
                icon: const Icon(Icons.add, size: 16),
                label: const Text('Add group', style: TextStyle(fontSize: 12)),
                style: TextButton.styleFrom(
                  foregroundColor: const Color(0xFF6B4FA0),
                  visualDensity: VisualDensity.compact,
                ),
              ),
            ],
          ),
          ...filteredGroups.map(
            (group) => _GroupTile(
              group: group,
              onEdit: () => _showGroupDialog(group: group),
              onDelete: () => _deleteGroup(group),
            ),
          ),
          const Divider(),

          // Incoming friend requests
          if (_incomingRequests.isNotEmpty) ...[
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Text(
                'Friend Requests (${_incomingRequests.length})',
                style: const TextStyle(
                  fontWeight: FontWeight.bold,
                  fontSize: 12,
                ),
              ),
            ),
            ..._incomingRequests.map((req) {
              final requesterId = req['user_id'] as int;
              return ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const CircleAvatar(
                  backgroundColor: Color(0xFFD9D9D9),
                  radius: 20,
                ),
                title: Text(
                  StatusHelper.displayName(req),
                  style: const TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 14,
                  ),
                ),
                subtitle: Text(
                  '@${req['username']}',
                  style: const TextStyle(fontSize: 11),
                ),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextButton(
                      onPressed: () => _respondToRequest(requesterId, false),
                      style: TextButton.styleFrom(
                        foregroundColor: Colors.grey[700],
                        visualDensity: VisualDensity.compact,
                      ),
                      child: const Text('Deny', style: TextStyle(fontSize: 11)),
                    ),
                    const SizedBox(width: 4),
                    OutlinedButton(
                      onPressed: () => _respondToRequest(requesterId, true),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: const Color(0xFF6B4FA0),
                        side: const BorderSide(color: Color(0xFF6B4FA0)),
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        minimumSize: const Size(0, 30),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(16),
                        ),
                      ),
                      child: const Text(
                        'Accept',
                        style: TextStyle(fontSize: 11),
                      ),
                    ),
                  ],
                ),
              );
            }),
            const Divider(),
          ],

          // Outgoing pending requests
          if (_outgoingRequests.isNotEmpty) ...[
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Text(
                'Sent Requests (${_outgoingRequests.length})',
                style: const TextStyle(
                  fontWeight: FontWeight.bold,
                  fontSize: 12,
                ),
              ),
            ),
            ..._outgoingRequests.map((friend) => _FriendTile(friend: friend)),
            const Divider(),
          ],

          // Section header
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Text(
              'My Friends (${filteredFriends.length})',
              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12),
            ),
          ),

          // Friends
          if (_loading)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 24),
              child: Center(child: CircularProgressIndicator()),
            )
          else if (_loadError != null && _friends.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 24),
              child: Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Text('Could not load friends.'),
                    TextButton(
                      onPressed: _loadFriendsData,
                      child: const Text('Retry'),
                    ),
                  ],
                ),
              ),
            )
          else if (filteredFriends.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 24),
              child: Center(
                child: Text(
                  'No friends found',
                  style: TextStyle(color: Colors.grey),
                ),
              ),
            )
          else
            ...filteredFriends.map(
              (friend) => _FriendTile(
                friend: friend,
                onRemove:
                    friend.userId == null ? null : () => _removeFriend(friend),
              ),
            ),
        ],
      ),
      bottomNavigationBar: const BotherNavBar(currentIndex: 1),
    );
  }
}

class _FriendTile extends StatelessWidget {
  final Friend friend;
  final VoidCallback? onRemove;

  const _FriendTile({required this.friend, this.onRemove});

  @override
  Widget build(BuildContext context) {
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: Stack(
        children: [
          const CircleAvatar(backgroundColor: Color(0xFFD9D9D9), radius: 20),
          Positioned(
            right: 0,
            bottom: 0,
            child: Container(
              width: 12,
              height: 12,
              decoration: BoxDecoration(
                color:
                    friend.statusColor ??
                    (friend.online ? Colors.green : Colors.grey),
                shape: BoxShape.circle,
                border: Border.all(color: Colors.white, width: 2),
              ),
            ),
          ),
        ],
      ),
      title: Text(
        friend.name,
        style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
      ),
      subtitle: Text(friend.status, style: const TextStyle(fontSize: 11)),
      trailing: friend.pending
          ? const Text(
              'Pending',
              style: TextStyle(fontSize: 11, color: Colors.grey),
            )
          : Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                _botherButton(context),
                if (onRemove != null)
                  PopupMenuButton<String>(
                    tooltip: 'More options',
                    icon: const Icon(Icons.more_vert, size: 20),
                    onSelected: (_) => onRemove!(),
                    itemBuilder: (_) => const [
                      PopupMenuItem(
                        value: 'remove',
                        child: Text('Remove friend'),
                      ),
                    ],
                  ),
              ],
            ),
    );
  }

  Widget _botherButton(BuildContext context) {
    return OutlinedButton(
      onPressed: friend.userId == null
          ? null
          : () {
              Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => BotherRequestScreen(
                    recipientId: friend.userId!,
                    recipientName: friend.name,
                  ),
                ),
              );
            },
      style: OutlinedButton.styleFrom(
        foregroundColor: const Color(0xFF6B4FA0),
        side: const BorderSide(color: Color(0xFF6B4FA0)),
        padding: const EdgeInsets.symmetric(horizontal: 14),
        minimumSize: const Size(0, 30),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
        ),
      ),
      child: const Text('Bother', style: TextStyle(fontSize: 11)),
    );
  }
}

class _GroupTile extends StatelessWidget {
  final FriendGroup group;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  const _GroupTile({
    required this.group,
    required this.onEdit,
    required this.onDelete,
  });

  void _openBother(BuildContext context) {
    final recipients = <int, String>{
      for (final member in group.members)
        if (member.userId != null) member.userId!: member.name,
    };
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => BotherRequestScreen(
          initialRecipients: recipients,
          isGroup: true,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final memberNames = group.members.map((m) => m.name).join(', ');
    return ListTile(
      contentPadding: EdgeInsets.zero,
      onTap: () => _openBother(context),
      leading: const CircleAvatar(
        backgroundColor: Color(0xFFE8E0F0),
        radius: 20,
        child: Icon(Icons.group, size: 20, color: Color(0xFF6B4FA0)),
      ),
      title: Text(
        group.name,
        style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
      ),
      subtitle: Text(
        memberNames.isEmpty
            ? '${group.members.length} members'
            : '${group.members.length} ${group.members.length == 1 ? 'member' : 'members'} · $memberNames',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(fontSize: 11),
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          OutlinedButton(
            onPressed: () => _openBother(context),
            style: OutlinedButton.styleFrom(
              foregroundColor: const Color(0xFF6B4FA0),
              side: const BorderSide(color: Color(0xFF6B4FA0)),
              padding: const EdgeInsets.symmetric(horizontal: 14),
              minimumSize: const Size(0, 30),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
              ),
            ),
            child: const Text('Bother', style: TextStyle(fontSize: 11)),
          ),
          PopupMenuButton<String>(
            tooltip: 'Group options',
            icon: const Icon(Icons.more_vert, size: 18, color: Colors.grey),
            padding: EdgeInsets.zero,
            onSelected: (value) {
              if (value == 'edit') onEdit();
              if (value == 'delete') onDelete();
            },
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'edit', child: Text('Edit')),
              PopupMenuItem(value: 'delete', child: Text('Delete')),
            ],
          ),
        ],
      ),
    );
  }
}
