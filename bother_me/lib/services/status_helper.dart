import 'package:flutter/material.dart';

/// Maps backend status codes ('irl', 'online', 'anywhere', 'dnd') to UI labels and colors.
class StatusHelper {
  static const Map<String, String> apiToLabel = {
    'irl': 'BotherMe IRL',
    'online': 'BotherMe Online',
    'anywhere': 'BotherMe Anywhere',
    'dnd': 'Do Not BotherMe',
  };

  static const Map<String, String> labelToApi = {
    'BotherMe IRL': 'irl',
    'BotherMe Online': 'online',
    'BotherMe Anywhere': 'anywhere',
    'Do Not BotherMe': 'dnd',
  };

  static const Map<String, Color> labelColors = {
    'BotherMe IRL': Color(0xFF16A9DC),
    'BotherMe Online': Color(0xFFE85BEA),
    'BotherMe Anywhere': Color(0xFF00C914),
    'Do Not BotherMe': Color(0xFF666666),
  };

  static String label(String? apiStatus) =>
      apiToLabel[apiStatus] ?? 'BotherMe Anywhere';

  static String toApi(String label) => labelToApi[label] ?? 'anywhere';

  static Color color(String? apiStatus) =>
      labelColors[label(apiStatus)] ?? const Color(0xFF00C914);

  static bool isAvailable(String? apiStatus) => apiStatus != 'dnd';

  static String displayName(Map<String, dynamic> user) {
    final fullName = (user['full_name'] as String?)?.trim();
    if (fullName != null && fullName.isNotEmpty) return fullName;
    final username = (user['username'] as String?)?.trim();
    if (username != null && username.isNotEmpty) return username;
    return 'Unknown';
  }
}
