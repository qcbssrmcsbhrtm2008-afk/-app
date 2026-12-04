import 'package:flutter_test/flutter_test.dart';
import 'package:offline_voice_note/transcription_access.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'allows five successful transcriptions and persists simulated unlock',
    () async {
      SharedPreferences.setMockInitialValues({});
      final preferences = await SharedPreferences.getInstance();
      final access = TranscriptionAccess(preferences);

      for (var trial = 0; trial < 5; trial++) {
        expect(access.canTranscribe, isTrue);
        await access.recordSuccess();
      }
      await preferences.reload();
      expect(TranscriptionAccess(preferences).canTranscribe, isFalse);

      await access.unlock();
      await preferences.reload();
      expect(TranscriptionAccess(preferences).canTranscribe, isTrue);
      await access.recordSuccess();
      expect(preferences.getInt('successful_transcriptions'), 5);
    },
  );
}
