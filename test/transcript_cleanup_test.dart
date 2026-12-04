import 'package:flutter_test/flutter_test.dart';
import 'package:offline_voice_note/transcript_cleanup.dart';

void main() {
  test('collapses three or more adjacent repeats and trims whitespace', () {
    expect(cleanTranscript('  为什么为什么为什么？  '), '为什么？');
    expect(cleanTranscript('好好好，今天今天今天。'), '好，今天。');
    expect(cleanTranscript('  很 很 很好  '), '很好');
    expect(cleanTranscript('为什么为什么？'), '为什么为什么？');
    expect(cleanTranscript('  正常的一句话。 '), '正常的一句话。');
  });
}
