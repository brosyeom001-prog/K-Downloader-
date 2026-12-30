import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:gal/gal.dart';
import 'package:path_provider/path_provider.dart';

import 'logic.dart';

const ink = Color(0xFF101116);
const panel = Color(0xFF1B1D25);
const lime = Color(0xFFC8F560);
const muted = Color(0xFFB4B7C2);

// Set at build time. When set, users cannot change the server.
const builtInServer = String.fromEnvironment('SERVER_URL');

void main() => runApp(const KApp());

class KApp extends StatelessWidget {
  const KApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'K-Downloader',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        brightness: Brightness.dark,
        scaffoldBackgroundColor: ink,
        colorScheme: const ColorScheme.dark(
            primary: lime, onPrimary: ink, surface: ink),
        filledButtonTheme: FilledButtonThemeData(
          style: FilledButton.styleFrom(
            minimumSize: const Size.fromHeight(56),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
          ),
        ),
      ),
      home: const Shell(),
    );
  }
}

class Item {
  Item(this.title, this.status);
  String title;
  String status;
  double? progress;
  String percent = '0%';
  bool unknownSize = false;
}

class Shell extends StatefulWidget {
  const Shell({super.key});

  @override
  State<Shell> createState() => _ShellState();
}

class _ShellState extends State<Shell> {
  final link = TextEditingController();
  final server = TextEditingController();
  final items = <Item>[];
  int tab = 0;
  String notice = '';
  bool busy = false;
  bool batchRunning = false;
  bool stopBatch = false;

  @override
  void initState() {
    super.initState();
    load();
  }

  @override
  void dispose() {
    link.dispose();
    server.dispose();
    super.dispose();
  }

  Future<File> file(String name) async =>
      File('${(await getApplicationDocumentsDirectory()).path}/$name');

  Future<void> load() async {
    try {
      final s = await file('server.txt');
      if (await s.exists()) server.text = await s.readAsString();
      if (builtInServer.isNotEmpty) server.text = builtInServer;
      refreshConfig();
      final h = await file('history.json');
      if (await h.exists()) {
        for (final e in jsonDecode(await h.readAsString()) as List) {
          items.add(Item('${e['title']}', '${e['status']}'));
        }
      }
      if (mounted) setState(() {});
    } catch (_) {
      // A damaged settings or history file should not stop the app.
    }
  }

  Future<void> saveHistory() async {
    final done = items.where((i) => i.progress == null);
    await (await file('history.json')).writeAsString(jsonEncode(
        [for (final i in done) {'title': i.title, 'status': i.status}]));
  }

  Future<String> fetch(Uri uri) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 20);
    try {
      final res = await (await client.getUrl(uri))
          .close()
          .timeout(const Duration(seconds: 90));
      final body = await res
          .transform(utf8.decoder)
          .join()
          .timeout(const Duration(seconds: 30));
      if (res.statusCode != 200) {
        throw FormatException(
            errorMessage(body) ?? 'Server error ${res.statusCode}');
      }
      return body;
    } finally {
      client.close();
    }
  }

  /// Reads the admin settings. Returns true during maintenance.
  Future<bool> refreshConfig() async {
    final uri = endpoint(server.text, 'config');
    if (uri == null) return false;
    try {
      final data = jsonDecode(await fetch(uri)) as Map;
      final closed = data['maintenance'] == true;
      var message = '${data['message'] ?? ''}';
      if (closed && message.isEmpty) message = 'Under maintenance.';
      if (mounted) setState(() => notice = message);
      return closed;
    } catch (_) {
      return false; // The server also enforces these settings itself.
    }
  }

  void say(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> paste() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    link.text = data?.text ?? '';
  }

  Future<ResolveResult> resolve(Uri url) async {
    if (isDirectVideo(url)) {
      final name = url.pathSegments.last;
      return ResolveResult.video(
          VideoInfo(name, [VideoOption('Original file', url)]));
    }
    final base = endpoint(server.text, 'resolve');
    if (base == null) {
      throw const FormatException(
          'For page links, the server address must be set.');
    }
    final request = base.replace(queryParameters: {'url': url.toString()});
    return parseResolve(await fetch(request));
  }

  Future<void> analyze() async {
    final url = extractLink(link.text);
    if (url == null) {
      say('Paste a valid video link first.');
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() => busy = true);
    try {
      if (await refreshConfig()) {
        say(notice);
        return;
      }
      final result = await resolve(url);
      if (!mounted) return;
      final single = result.video;
      if (single == null) {
        final picked = await Navigator.of(context).push<List<ProfileEntry>>(
          MaterialPageRoute(
            builder: (_) => PickerPage(
                title: result.listTitle, entries: result.entries),
          ),
        );
        if (picked != null && picked.isNotEmpty) downloadMany(picked);
        return;
      }
      final info = single;
      final choice = await showModalBottomSheet<VideoOption>(
        context: context,
        backgroundColor: panel,
        isScrollControlled: true,
        builder: (sheet) => SafeArea(
          child: ListView(shrinkWrap: true, children: [
            ListTile(
              title: Text(info.title, maxLines: 2, overflow: TextOverflow.ellipsis),
              subtitle: const Text('Choose quality'),
            ),
            for (final o in info.options)
              ListTile(
                leading: const Icon(Icons.download, color: lime),
                title: Text(o.label),
                onTap: () => Navigator.pop(sheet, o),
              ),
          ]),
        ),
      );
      if (choice != null) download(info.title, choice);
    } on FormatException catch (e) {
      say(e.message);
    } catch (e) {
      say('Could not analyze the link. $e');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> download(String title, VideoOption option) async {
    final item = Item(title, 'Starting')..progress = 0;
    setState(() {
      items.insert(0, item);
      tab = 1;
    });
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 20);
    File? temp;
    IOSink? sink;
    try {
      final request = await client.getUrl(option.url);
      option.headers.forEach(request.headers.set);
      final res = await request.close();
      final type = res.headers.contentType?.primaryType;
      if (res.statusCode != 200) {
        throw HttpException('Server error ${res.statusCode}');
      }
      if (type == 'text') throw const HttpException('The link is not a video file.');
      final ext = option.url.path.toLowerCase().endsWith('.webm')
          ? 'webm'
          : option.url.path.toLowerCase().endsWith('.mov')
              ? 'mov'
              : 'mp4';
      temp = File('${(await getTemporaryDirectory()).path}/'
          'k_${DateTime.now().microsecondsSinceEpoch}.$ext');
      sink = temp.openWrite();
      var received = 0;
      var shown = '';
      final chunks = res.timeout(const Duration(seconds: 60)).map((chunk) {
        received += chunk.length;
        final total = res.contentLength;
        // Without a known size, show megabytes instead of a made-up percent.
        final label = total > 0
            ? '${(received * 100 ~/ total).clamp(0, 100)}%'
            : '${(received / 1048576).toStringAsFixed(1)} MB';
        if (label != shown && mounted) {
          shown = label;
          setState(() {
            item.percent = label;
            item.progress = total > 0 ? (received / total).clamp(0.0, 1.0) : 0;
            item.unknownSize = total <= 0;
            item.status = 'Downloading';
          });
        }
        return chunk;
      });
      await sink.addStream(chunks);
      await sink.close();
      sink = null;
      if (mounted) setState(() => item.status = 'Saving to gallery');
      if (!await Gal.hasAccess()) await Gal.requestAccess();
      await Gal.putVideo(temp.path);
      item.status = 'Saved to gallery';
    } catch (e) {
      item.status = 'Failed: $e';
    } finally {
      client.close(force: true);
      try {
        await sink?.close();
        if (temp != null && await temp.exists()) await temp.delete();
      } catch (_) {}
      item.progress = null;
      if (mounted) setState(() {});
      await saveHistory();
    }
  }

  Future<void> downloadMany(List<ProfileEntry> picked) async {
    if (batchRunning) {
      say('A batch is already running.');
      return;
    }
    setState(() {
      batchRunning = true;
      stopBatch = false;
      tab = 1;
    });
    try {
      for (final e in picked) {
        if (stopBatch || !mounted) break;
        try {
          final info = (await resolve(e.url)).video;
          if (info == null) {
            throw const FormatException('This link is not a single video.');
          }
          await download(info.title, info.options.first); // best quality
        } catch (err) {
          final reason = err is FormatException ? err.message : '$err';
          if (mounted) setState(() => items.insert(0, Item(e.title, 'Failed: $reason')));
          await saveHistory();
        }
      }
    } finally {
      if (mounted) setState(() => batchRunning = false);
    }
  }

  Future<void> settings() async {
    await showDialog<void>(
      context: context,
      builder: (dialog) => AlertDialog(
        backgroundColor: panel,
        title: const Text('Resolver server'),
        content: TextField(
          controller: server,
          keyboardType: TextInputType.url,
          decoration: const InputDecoration(
              hintText: 'https://your-server.example'),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(dialog),
              child: const Text('Done')),
        ],
      ),
    );
    await (await file('server.txt')).writeAsString(server.text.trim());
    if (mounted) setState(() => notice = '');
    await refreshConfig();
  }

  Widget home() {
    return ListView(padding: const EdgeInsets.all(20), children: [
      Row(children: [
        Image.asset('assets/icon.png', width: 44, height: 44),
        const SizedBox(width: 12),
        const Expanded(
            child: Text('K-Downloader',
                style: TextStyle(fontSize: 21, fontWeight: FontWeight.bold))),
        if (builtInServer.isEmpty)
          IconButton(
              tooltip: 'Settings',
              onPressed: settings,
              icon: const Icon(Icons.settings)),
      ]),
      const SizedBox(height: 32),
      if (notice.isNotEmpty)
        Card(
          color: panel,
          child: ListTile(
              leading: const Icon(Icons.campaign, color: lime),
              title: Text(notice)),
        ),
      const Text.rich(
        TextSpan(text: 'Paste a link.\n', children: [
          TextSpan(text: 'Keep the video.', style: TextStyle(color: lime)),
        ]),
        style: TextStyle(fontSize: 38, height: 1.1, fontWeight: FontWeight.bold),
      ),
      const SizedBox(height: 24),
      Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
            color: panel, borderRadius: BorderRadius.circular(24)),
        child: Column(children: [
          TextField(
            controller: link,
            keyboardType: TextInputType.url,
            decoration: InputDecoration(
              labelText: 'Video or profile link',
              border: const OutlineInputBorder(),
              suffixIcon: TextButton(onPressed: paste, child: const Text('Paste')),
            ),
          ),
          const SizedBox(height: 12),
          FilledButton(
            onPressed: busy ? null : analyze,
            child: Text(busy ? 'Analyzing...' : 'Analyze link'),
          ),
        ]),
      ),
      const SizedBox(height: 24),
      const Wrap(spacing: 8, runSpacing: 8, children: [
        Chip(label: Text('Instagram')),
        Chip(label: Text('Pinterest')),
        Chip(label: Text('Douyin')),
        Chip(label: Text('Kuaishou')),
        Chip(label: Text('Kuaikaw')),
        Chip(label: Text('WeTV')),
        Chip(label: Text('TikTok')),
      ]),
      const SizedBox(height: 16),
      const Text('Only save videos you have permission to use.',
          style: TextStyle(color: muted, fontSize: 12)),
      const SizedBox(height: 8),
      const Text('Copyright © 2026 YEOM BROS',
          style: TextStyle(color: muted, fontSize: 12)),
    ]);
  }

  Widget downloads() {
    return ListView(padding: const EdgeInsets.all(20), children: [
      const Text('Downloads',
          style: TextStyle(fontSize: 32, fontWeight: FontWeight.bold)),
      const SizedBox(height: 16),
      if (batchRunning)
        Card(
          color: panel,
          child: ListTile(
            leading: const Icon(Icons.playlist_play, color: lime),
            title: const Text('Batch download running'),
            subtitle: const Text('Keep the app open until it finishes.'),
            trailing: TextButton(
              onPressed: stopBatch ? null : () => setState(() => stopBatch = true),
              child: Text(stopBatch ? 'Stopping' : 'Stop'),
            ),
          ),
        ),
      if (items.isEmpty)
        const Text('Nothing here yet.', style: TextStyle(color: muted)),
      for (final i in items)
        Card(
          color: panel,
          child: ListTile(
            title: Text(i.title, maxLines: 2, overflow: TextOverflow.ellipsis),
            subtitle: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(i.status, maxLines: 3),
                  if (i.progress != null) ...[
                    Text(i.percent,
                        style: const TextStyle(
                            color: lime,
                            fontSize: 30,
                            fontWeight: FontWeight.bold)),
                    LinearProgressIndicator(
                        value: i.unknownSize ? null : i.progress,
                        minHeight: 8),
                  ],
                ]),
          ),
        ),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(child: tab == 0 ? home() : downloads()),
      bottomNavigationBar: NavigationBar(
        backgroundColor: ink,
        selectedIndex: tab,
        onDestinationSelected: (i) => setState(() => tab = i),
        destinations: const [
          NavigationDestination(icon: Icon(Icons.home), label: 'Home'),
          NavigationDestination(icon: Icon(Icons.download), label: 'Downloads'),
        ],
      ),
    );
  }
}

class PickerPage extends StatefulWidget {
  const PickerPage({super.key, required this.title, required this.entries});
  final String title;
  final List<ProfileEntry> entries;

  @override
  State<PickerPage> createState() => _PickerPageState();
}

class _PickerPageState extends State<PickerPage> {
  final chosen = <int>{};

  bool get all => chosen.length == widget.entries.length;

  void toggleAll() {
    setState(() {
      if (all) {
        chosen.clear();
      } else {
        chosen
          ..clear()
          ..addAll(List.generate(widget.entries.length, (i) => i));
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final n = chosen.length;
    return Scaffold(
      appBar: AppBar(
        backgroundColor: ink,
        title: Text(widget.title, maxLines: 1, overflow: TextOverflow.ellipsis),
        actions: [
          TextButton(onPressed: toggleAll, child: Text(all ? 'Clear' : 'Select all')),
        ],
      ),
      body: ListView.builder(
        itemCount: widget.entries.length,
        itemBuilder: (context, i) {
          final e = widget.entries[i];
          return CheckboxListTile(
            value: chosen.contains(i),
            onChanged: (v) => setState(() {
              if (v == true) {
                chosen.add(i);
              } else {
                chosen.remove(i);
              }
            }),
            secondary: SizedBox(
              width: 56,
              height: 72,
              child: e.thumbnail == null
                  ? const Icon(Icons.movie)
                  : Image.network(e.thumbnail.toString(),
                      fit: BoxFit.cover,
                      errorBuilder: (c, o, s) => const Icon(Icons.movie)),
            ),
            title: Text(e.title, maxLines: 2, overflow: TextOverflow.ellipsis),
          );
        },
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: FilledButton(
            onPressed: n == 0
                ? null
                : () => Navigator.pop(context, [
                      for (final i in (chosen.toList()..sort())) widget.entries[i]
                    ]),
            child: Text(n == 0 ? 'Select videos' : 'Download $n selected'),
          ),
        ),
      ),
    );
  }
}
