import 'package:shared_preferences/shared_preferences.dart';

enum TranscriptionLanguage {
  chinese('zh', '中文（简体）'),
  english('en', '英文（English）'),
  japanese('ja', '日文（日本語）'),
  korean('ko', '韩文（한국어）'),
  french('fr', '法文（Français）'),
  german('de', '德文（Deutsch）'),
  automatic('auto', '自动检测（Auto）');

  const TranscriptionLanguage(this.code, this.label);
  final String code;
  final String label;

  static const _key = 'transcription_language';

  static Future<TranscriptionLanguage> load() async {
    final preferences = await SharedPreferences.getInstance();
    final saved = preferences.getString(_key);
    return values.firstWhere(
      (language) => language.code == saved,
      orElse: () => chinese,
    );
  }

  Future<void> save() async {
    final preferences = await SharedPreferences.getInstance();
    if (!await preferences.setString(_key, code)) {
      throw const FormatException('无法保存转写语言');
    }
  }
}
