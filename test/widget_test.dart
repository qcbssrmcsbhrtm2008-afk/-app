import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:offline_voice_note/main.dart' as app;
import 'package:sqflite/sqflite.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:offline_voice_note/note_database.dart';

void main() {
  testWidgets('shows offline history and opens the recording page', (
    tester,
  ) async {
    databaseFactory = databaseFactorySqflitePlugin;
    addTearDown(() => databaseFactory = null);
    var historyReads = 0;
    var inserts = 0;
    var newestText = '最新一条转写';
    SharedPreferences.setMockInitialValues({'successful_transcriptions': 5});
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      const MethodChannel('dev.fluttercommunity.plus/connectivity'),
      (_) async => ['none'],
    );
    messenger.setMockMethodCallHandler(
      const MethodChannel('dev.fluttercommunity.plus/connectivity_status'),
      (_) async => null,
    );
    messenger.setMockMethodCallHandler(
      const MethodChannel('com.tekartik.sqflite'),
      (call) async {
        switch (call.method) {
          case 'getDatabasesPath':
            return '/databases';
          case 'openDatabase':
            return {'id': 1};
          case 'query':
            final sql = call.arguments['sql'] as String;
            if (sql == 'PRAGMA user_version') {
              return [
                {'user_version': 1},
              ];
            }
            historyReads++;
            expect(sql, contains('ORDER BY recorded_at DESC'));
            return [
              {
                'audio_path': '/recordings/recent.wav',
                'transcript': newestText,
                'recorded_at': DateTime(
                  2026,
                  12,
                  4,
                  20,
                  45,
                ).millisecondsSinceEpoch,
              },
              {
                'audio_path': '/recordings/previous.wav',
                'transcript': '较早一条转写',
                'recorded_at': 1000,
              },
            ];
          case 'insert':
            inserts++;
            expect(
              call.arguments['sql'],
              contains('INSERT OR REPLACE INTO notes'),
            );
            expect(call.arguments['arguments'], [
              '/recordings/test.wav',
              '测试转写',
              3000,
            ]);
            return 1;
          case 'update':
            expect(
              call.arguments['sql'],
              contains('UPDATE notes SET transcript'),
            );
            expect(call.arguments['arguments'], [
              '最新一条修订',
              '/recordings/recent.wav',
            ]);
            newestText = '最新一条修订';
            return 1;
          case 'execute':
            return null;
          default:
            throw MissingPluginException(call.method);
        }
      },
    );

    app.main();
    await tester.pumpAndSettle();
    expect(find.textContaining('今天 ·'), findsOneWidget);
    expect(find.text('剩余免费次数：0 次'), findsOneWidget);
    await tester.tap(find.text('设置'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('隐私承诺'));
    await tester.pumpAndSettle();
    expect(find.textContaining('首次使用时仅需联网下载语音模型'), findsOneWidget);
    await tester.tap(find.text('关闭'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('关于'));
    await tester.pumpAndSettle();
    expect(find.textContaining('V1.0.0'), findsOneWidget);
    expect(find.textContaining('Whisper.cpp'), findsOneWidget);
    await tester.tap(find.text('关闭'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('中文（简体）'));
    await tester.pumpAndSettle();
    for (final label in [
      '英文（English）',
      '日文（日本語）',
      '韩文（한국어）',
      '法文（Français）',
      '德文（Deutsch）',
      '自动检测（Auto）',
    ]) {
      expect(find.text(label), findsWidgets);
    }
    await tester.tap(find.text('自动检测（Auto）').last);
    await tester.pumpAndSettle();
    final languagePreferences = await SharedPreferences.getInstance();
    expect(languagePreferences.getString('transcription_language'), 'auto');
    await tester.ensureVisible(find.text('清空所有录音与文本'));
    await tester.tap(find.text('清空所有录音与文本'));
    await tester.pumpAndSettle();
    expect(find.text('警告！此操作将永久销毁手机内所有记录，且无法恢复。确定吗？'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(find.text('全程本地运行，无任何数据上传'), findsOneWidget);
    expect(find.text('✈️ 离线安全模式'), findsOneWidget);
    await tester.tap(find.text('搜索'));
    await tester.pumpAndSettle();
    expect(find.text('历史加载失败，点击重试'), findsNothing);
    expect(find.text('2026年12月4日 20:45'), findsOneWidget);
    final recent = find.text('最新一条转写');
    final previous = find.text('较早一条转写');
    expect(tester.widget<Text>(recent).maxLines, 2);
    expect(
      tester.getTopLeft(recent).dy,
      lessThan(tester.getTopLeft(previous).dy),
    );

    await tester.enterText(find.byType(TextField), '最新');
    await tester.pumpAndSettle();
    expect(find.text('较早一条转写'), findsNothing);
    await tester.tap(find.byTooltip('编辑'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField), '最新一条修订');
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(find.text('最新一条修订'), findsOneWidget);
    await tester.tap(find.byTooltip('删除'));
    await tester.pumpAndSettle();
    expect(find.text('确定要永久销毁这条记录吗？'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(find.text('最新一条修订'), findsOneWidget);
    await tester.tap(find.text('今天'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('新建录音'));
    await tester.pumpAndSettle();
    expect(find.text('录音与转写'), findsOneWidget);
    expect(find.text('00:00'), findsOneWidget);
    await tester.tap(find.byTooltip('转写语言'));
    await tester.pumpAndSettle();
    expect(find.text('中文（简体）'), findsOneWidget);
    await tester.tap(find.text('英文（English）'));
    await tester.pumpAndSettle();
    expect(find.text('开始录音'), findsOneWidget);
    expect(find.text('保存并返回'), findsNothing);
    await tester.tap(find.text('开始录音'));
    await tester.pumpAndSettle();
    expect(find.text('早鸟特惠价（原价 ¥68）'), findsOneWidget);
    expect(find.text('立即解锁早鸟版 (¥28)'), findsOneWidget);
    await tester.tap(find.text('立即解锁早鸟版 (¥28)'));
    await tester.pumpAndSettle();
    final preferences = await SharedPreferences.getInstance();
    await preferences.reload();
    expect(preferences.getBool('transcription_unlocked'), isTrue);
    await tester.pumpAndSettle();
    expect(find.text('录音中...'), findsNothing);
    await NoteDatabase.save(
      audioPath: '/recordings/test.wav',
      transcript: '测试转写',
      recordedAt: DateTime.fromMillisecondsSinceEpoch(3000),
    );
    expect(inserts, 1);
    final readsBeforeReturn = historyReads;
    Navigator.of(tester.element(find.text('开始录音'))).pop(true);
    await tester.pump();
    await tester.pumpAndSettle();
    expect(historyReads, readsBeforeReturn + 1);
    expect(find.text('已永久解锁'), findsOneWidget);
    expect(find.byType(SnackBar), findsWidgets);
    await preferences.setBool('transcription_unlocked', false);
    await tester.tap(find.text('设置'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('恢复购买'));
    await tester.tap(find.text('恢复购买'));
    await tester.pump();
    expect(find.text('检查中...'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 550));
    await tester.pumpAndSettle();
    await preferences.reload();
    expect(preferences.getBool('transcription_unlocked'), isTrue);
  });
}
