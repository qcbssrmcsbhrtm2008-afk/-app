import 'package:shared_preferences/shared_preferences.dart';

class TranscriptionAccess {
  TranscriptionAccess(this._preferences);

  static const freeLimit = 5;
  static const _usageKey = 'successful_transcriptions';
  static const _unlockKey = 'transcription_unlocked';

  final SharedPreferences _preferences;

  bool get isUnlocked => _preferences.getBool(_unlockKey) ?? false;
  int get _used => _preferences.getInt(_usageKey) ?? 0;
  int get remaining => (freeLimit - _used).clamp(0, freeLimit);
  bool get canTranscribe => isUnlocked || remaining > 0;

  static Future<TranscriptionAccess> load() async {
    final access = TranscriptionAccess(await SharedPreferences.getInstance());
    await access.refresh();
    return access;
  }

  Future<void> refresh() => _preferences.reload();

  Future<void> recordSuccess() async {
    await refresh();
    if (!isUnlocked && _used < freeLimit) {
      if (!await _preferences.setInt(_usageKey, _used + 1)) {
        throw const FormatException('无法保存试用次数');
      }
    }
  }

  Future<void> unlock() async {
    if (!await _preferences.setBool(_unlockKey, true)) {
      throw const FormatException('无法保存解锁状态');
    }
  }
}
