import 'package:flutter_test/flutter_test.dart';
import 'package:k_downloader/logic.dart';

void main() {
  test('extracts a link from shared text', () {
    expect(extractLink('see https://example.com/a.mp4 now').toString(),
        'https://example.com/a.mp4');
    expect(extractLink('no link'), isNull);
  });

  test('detects direct video files', () {
    expect(isDirectVideo(Uri.parse('https://x.com/a.MP4?t=1')), isTrue);
    expect(isDirectVideo(Uri.parse('https://x.com/watch')), isFalse);
  });

  test('builds server addresses', () {
    expect(endpoint('https://x.com/', 'config').toString(),
        'https://x.com/config');
    expect(endpoint('', 'config'), isNull);
  });

  test('parses a profile list', () {
    final r = parseResolve('{"kind":"profile","title":"P","items":['
        '{"title":"A","url":"https://x.com/a","thumbnail":""},'
        '{"title":"B","url":"https://x.com/b","thumbnail":"https://x.com/b.jpg"}]}');
    expect(r.video, isNull);
    expect(r.entries.length, 2);
    expect(r.entries[0].thumbnail, isNull);
    expect(r.entries[1].thumbnail, isNotNull);
    expect(() => parseResolve('{"kind":"profile","items":[]}'),
        throwsFormatException);
  });

  test('parses a single video reply', () {
    final r = parseResolve(
        '{"kind":"video","title":"T","options":[{"label":"HD","url":"https://x.com/v.mp4"}]}');
    expect(r.video!.options.length, 1);
  });

&
    final info = parseInfo(
        '{"title":"T","options":[{"label":"HD","url":"https://x.com/v.mp4"}]}');
    expect(info.options.single.label, 'HD');
    expect(() => parseInfo('{"options":[]}'), throwsFormatException);
  });
}
