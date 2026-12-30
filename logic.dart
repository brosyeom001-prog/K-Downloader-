import 'dart:convert';

class VideoOption {
  VideoOption(this.label, this.url, [this.headers = const {}]);
  final Map<String, String> headers;
  final String label;
  final Uri url;
}

class VideoInfo {
  VideoInfo(this.title, this.options);
  final String title;
  final List<VideoOption> options;
}

bool isWebUrl(Uri? u) =>
    u != null && (u.scheme == 'https' || u.scheme == 'http') && u.host.isNotEmpty;

/// Finds the first link inside shared text such as "Look! https://... ".
Uri? extractLink(String text) {
  final match = RegExp(r'https?://\S+').firstMatch(text);
  final uri = match == null ? null : Uri.tryParse(match.group(0)!);
  return isWebUrl(uri) ? uri : null;
}

bool isDirectVideo(Uri u) {
  final p = u.path.toLowerCase();
  return p.endsWith('.mp4') || p.endsWith('.mov') || p.endsWith('.webm');
}

/// Builds <server>/<name>, or null if the server address is not valid.
Uri? endpoint(String server, String name) {
  final base = Uri.tryParse(server.trim());
  if (!isWebUrl(base)) return null;
  return base!.replace(pathSegments: [
    ...base.pathSegments.where((s) => s.isNotEmpty),
    name,
  ]);
}

String? errorMessage(String body) {
  try {
    final data = jsonDecode(body);
    return data is Map && data['error'] != null ? '${data['error']}' : null;
  } on FormatException {
    return null;
  }
}

class ProfileEntry {
  ProfileEntry(this.title, this.url, this.thumbnail);
  final String title;
  final Uri url;
  final Uri? thumbnail;
}

/// Either one video (with quality options) or a list of posts to pick from.
class ResolveResult {
  ResolveResult.video(this.video)
      : listTitle = '',
        entries = const [];
  ResolveResult.list(this.listTitle, this.entries) : video = null;
  final VideoInfo? video;
  final String listTitle;
  final List<ProfileEntry> entries;
}

ResolveResult parseResolve(String body) {
  final data = jsonDecode(body);
  if (data is Map && data['kind'] == 'profile') {
    final entries = <ProfileEntry>[];
    final raw = data['items'] is List ? data['items'] as List : const [];
    for (final e in raw) {
      if (e is! Map) continue;
      final url = Uri.tryParse('${e['url']}');
      if (!isWebUrl(url)) continue;
      final thumb = Uri.tryParse('${e['thumbnail'] ?? ''}');
      entries.add(ProfileEntry(
          '${e['title'] ?? 'Video'}', url!, isWebUrl(thumb) ? thumb : null));
    }
    if (entries.isEmpty) {
      throw const FormatException('No videos found on this profile.');
    }
    return ResolveResult.list('${data['title'] ?? 'Profile'}', entries);
  }
  return ResolveResult.video(parseInfo(body));
}

/// Parses {"title": "...", "options": [{"label": "...", "url": "..."}]}.
VideoInfo parseInfo(String body) {
  final data = jsonDecode(body);
  if (data is! Map || data['options'] is! List) {
    throw const FormatException('The server reply has no "options" list.');
  }
  final options = <VideoOption>[];
  for (final o in data['options'] as List) {
    if (o is! Map) continue;
    final url = Uri.tryParse('${o['url']}');
    final headers = o['headers'] is Map
        ? (o['headers'] as Map).map((k, v) => MapEntry('$k', '$v'))
        : <String, String>{};
    if (isWebUrl(url)) {
      options.add(VideoOption('${o['label'] ?? 'Video'}', url!, headers));
    }
  }
  if (options.isEmpty) throw const FormatException('No downloadable video found.');
  return VideoInfo('${data['title'] ?? 'Video'}', options);
}
