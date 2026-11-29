import 'dart:convert';

class InstagramExport {
  final followers = <String, String>{};
  final following = <String, String>{};
  final _pages = <int>{};
  bool _hasFollowing = false;

  void add(String filename, String contents) {
    final match = RegExp(r'^followers(?:_(\d+))?\.json$').firstMatch(filename);
    final isFollowing = filename == 'following.json';
    if (!isFollowing && match == null) throw const FormatException();
    final dynamic document = jsonDecode(contents);
    final dynamic rows = isFollowing && document is Map
        ? document['relationships_following']
        : document;
    if (rows is! List) throw const FormatException();
    if (isFollowing) {
      if (_hasFollowing) throw const FormatException();
      _hasFollowing = true;
    } else if (!_pages.add(int.parse(match!.group(1) ?? '1'))) {
      throw const FormatException();
    }
    for (final row in rows) {
      if (row is! Map) throw const FormatException();
      final entries = row['string_list_data'];
      final entry =
          entries is List && entries.isNotEmpty ? entries.first : null;
      final value = entry is Map ? entry['value'] : null;
      final name = (value is String && value.isNotEmpty ? value : row['title']);
      if (name is! String || !RegExp(r'^[a-zA-Z0-9._]{1,30}$').hasMatch(name)) {
        throw const FormatException();
      }
      (isFollowing ? following : followers)[name.toLowerCase()] = '';
    }
  }

  void validate() {
    if (!_hasFollowing || _pages.isEmpty) throw const FormatException();
    for (var page = 1; page <= _pages.length; page++) {
      if (!_pages.contains(page)) throw const FormatException();
    }
  }
}
