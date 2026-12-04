import 'dart:async';
import 'dart:io';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:pinyin/pinyin.dart' show ChineseHelper;
import 'package:record/record.dart';
import 'package:whisper_ggml/whisper_ggml.dart';

import 'note_database.dart';
import 'transcript_cleanup.dart';
import 'transcription_access.dart';
import 'transcription_language.dart';

const _background = Color(0xff121212);
const _surface = Color(0xff1e1e1e);
const _accent = Color(0xff8af566);
const _secondaryText = Color(0xffcecece);

void main() => runApp(const VoiceNoteApp());

class VoiceNoteApp extends StatelessWidget {
  const VoiceNoteApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: '私密录音本',
      locale: const Locale('zh', 'CN'),
      supportedLocales: const [Locale('zh', 'CN')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      theme: ThemeData(
        brightness: Brightness.dark,
        scaffoldBackgroundColor: _background,
        colorScheme: ColorScheme.fromSeed(
          seedColor: _accent,
          brightness: Brightness.dark,
          surface: _surface,
        ),
        appBarTheme: const AppBarTheme(
          backgroundColor: _background,
          foregroundColor: Colors.white,
        ),
      ),
      home: const _HistoryPage(),
    );
  }
}

String _formatRecordedAt(DateTime date) {
  final hour = date.hour.toString().padLeft(2, '0');
  final minute = date.minute.toString().padLeft(2, '0');
  return '${date.year}年${date.month}月${date.day}日 $hour:$minute';
}

class _HistoryPage extends StatefulWidget {
  const _HistoryPage();

  @override
  State<_HistoryPage> createState() => _HistoryPageState();
}

class _HistoryPageState extends State<_HistoryPage> {
  final _connectivity = Connectivity();
  final _searchController = TextEditingController();
  late final StreamSubscription<List<ConnectivityResult>> _subscription;
  late final AppLifecycleListener _lifecycle;
  late Future<List<Map<String, Object?>>> _history;
  late Future<TranscriptionAccess> _access;
  bool _offline = false;
  var _language = TranscriptionLanguage.chinese;
  bool _languageSaving = false;
  bool _restoring = false;
  bool _clearing = false;
  int _networkRevision = 0;

  @override
  void initState() {
    super.initState();
    _history = NoteDatabase.history();
    _access = TranscriptionAccess.load();
    unawaited(_loadLanguage());
    _subscription = _connectivity.onConnectivityChanged.listen(
      (results) {
        _networkRevision++;
        _updateNetwork(results);
      },
      onError: (Object error) {
        debugPrint('Connectivity update failed: $error');
      },
    );
    _lifecycle = AppLifecycleListener(
      onResume: () {
        unawaited(_checkNetwork());
        _reloadAccess();
      },
    );
    unawaited(_checkNetwork());
  }

  Future<void> _checkNetwork() async {
    final revision = ++_networkRevision;
    try {
      final results = await _connectivity.checkConnectivity();
      if (revision == _networkRevision) _updateNetwork(results);
    } on Exception {
      // Keep the last known status when the platform check fails.
    }
  }

  void _updateNetwork(List<ConnectivityResult> results) {
    final offline =
        results.isNotEmpty &&
        results.every((result) => result == ConnectivityResult.none);
    if (mounted && _offline != offline) setState(() => _offline = offline);
  }

  void _reload() {
    final history = NoteDatabase.history();
    setState(() {
      _history = history;
    });
  }

  void _reloadAccess() {
    final access = TranscriptionAccess.load();
    setState(() {
      _access = access;
    });
  }

  Future<void> _openRecorder() async {
    if (_clearing || _languageSaving) return;
    final saved = await Navigator.of(context).push<bool>(
      MaterialPageRoute(builder: (_) => _RecordingPage(language: _language)),
    );
    if (!mounted) return;
    _reload();
    _reloadAccess();
    unawaited(_loadLanguage());
    if (saved == true) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('已保存到本地')));
    }
  }

  @override
  void dispose() {
    unawaited(_subscription.cancel());
    _lifecycle.dispose();
    _searchController.dispose();
    super.dispose();
  }

  String _searchText = '';
  int _destination = 0;

  static const _paper = _background;
  static const _ink = Colors.white;
  static const _green = _accent;
  static const _sage = _surface;

  Widget _accessLabel() {
    return FutureBuilder<TranscriptionAccess>(
      future: _access,
      builder: (context, snapshot) {
        final access = snapshot.data;
        final label = snapshot.hasError
            ? '免费次数读取失败'
            : access == null
            ? '正在读取免费次数…'
            : access.isUnlocked
            ? '已永久解锁'
            : '剩余免费次数：${access.remaining} 次';
        return Text(label, style: const TextStyle(color: _green, fontSize: 13));
      },
    );
  }

  DateTime _dateOf(Map<String, Object?> note) =>
      DateTime.fromMillisecondsSinceEpoch(note['recorded_at'] as int);

  bool _isToday(Map<String, Object?> note, DateTime now) {
    final date = _dateOf(note);
    return date.year == now.year &&
        date.month == now.month &&
        date.day == now.day;
  }

  Future<void> _showNote(Map<String, Object?> note) => showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(_formatRecordedAt(_dateOf(note))),
      content: SingleChildScrollView(
        child: SelectableText(note['transcript'] as String),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('关闭'),
        ),
      ],
    ),
  );

  Future<void> _editNote(Map<String, Object?> note) async {
    final audioPath = note['audio_path'] as String;
    var draft = note['transcript'] as String;
    final edited = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('编辑转写'),
        content: TextFormField(
          initialValue: draft,
          minLines: 3,
          maxLines: 8,
          onChanged: (value) => draft = value,
          decoration: const InputDecoration(labelText: '转写内容'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, draft.trim()),
            child: const Text('保存'),
          ),
        ],
      ),
    );
    if (!mounted || edited == null) return;
    try {
      await NoteDatabase.editTranscript(audioPath, edited);
      if (mounted) _reload();
    } on Exception {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('编辑保存失败，请重试')));
      }
    }
  }

  Future<void> _deleteNote(Map<String, Object?> note) async {
    final audioPath = note['audio_path'] as String;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('删除记录'),
        content: const Text('确定要永久销毁这条记录吗？'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('永久销毁'),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true) return;
    try {
      await NoteDatabase.delete(audioPath);
      if (mounted) _reload();
    } on Exception {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('删除失败，请重试')));
      }
    }
  }

  Widget _noteCard(
    Map<String, Object?> note, {
    required bool last,
    bool timeline = true,
  }) {
    final dateLabel = _formatRecordedAt(_dateOf(note));
    final text = note['transcript'] as String;
    final card = Card(
      margin: const EdgeInsets.only(bottom: 8),
      elevation: 0,
      color: _surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(15),
        side: const BorderSide(color: Color(0xff353535)),
      ),
      child: ListTile(
        minVerticalPadding: 12,
        contentPadding: const EdgeInsets.symmetric(horizontal: 15),
        title: Padding(
          padding: const EdgeInsets.only(bottom: 4),
          child: Text(
            dateLabel,
            style: const TextStyle(fontSize: 12, color: _green),
          ),
        ),
        subtitle: Text(
          text,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(
            fontSize: 15,
            color: _secondaryText,
            height: 1.4,
          ),
        ),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            IconButton(
              tooltip: '编辑',
              icon: const Icon(Icons.edit_outlined, size: 19),
              onPressed: () => _editNote(note),
            ),
            IconButton(
              tooltip: '删除',
              icon: const Icon(Icons.delete_outline_rounded, size: 20),
              onPressed: () => _deleteNote(note),
            ),
          ],
        ),
        onTap: () => _showNote(note),
      ),
    );
    if (!timeline) return card;
    return Stack(
      children: [
        if (!last)
          const Positioned(
            top: 23,
            bottom: 0,
            left: 6,
            child: SizedBox(
              width: 1,
              child: ColoredBox(color: Color(0xff416339)),
            ),
          ),
        const Positioned(
          top: 18,
          left: 1,
          child: DecoratedBox(
            decoration: BoxDecoration(shape: BoxShape.circle, color: _green),
            child: SizedBox.square(dimension: 11),
          ),
        ),
        Padding(padding: const EdgeInsets.only(left: 24), child: card),
      ],
    );
  }

  Future<void> _showSummary(List<Map<String, Object?>> notes) =>
      showModalBottomSheet<void>(
        context: context,
        useSafeArea: true,
        showDragHandle: true,
        isScrollControlled: true,
        builder: (context) => FractionallySizedBox(
          heightFactor: 0.7,
          child: ListView(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
            children: [
              Text('今日总结', style: Theme.of(context).textTheme.titleLarge),
              const SizedBox(height: 12),
              if (notes.isEmpty) const Text('今天还没有转写记录'),
              for (final note in notes)
                _noteCard(note, last: true, timeline: false),
            ],
          ),
        ),
      );

  Widget _startCard() => Card(
    color: _sage,
    margin: EdgeInsets.zero,
    elevation: 0,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(17),
      side: const BorderSide(color: Color(0xff353535)),
    ),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 12),
      child: Row(
        children: [
          const CircleAvatar(
            backgroundColor: Color(0xff293b25),
            foregroundColor: _green,
            child: Icon(Icons.mic_rounded, size: 21),
          ),
          const SizedBox(width: 9),
          const Expanded(
            child: Text(
              '录音记录',
              style: TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w700,
                color: _ink,
              ),
            ),
          ),
          FilledButton.tonalIcon(
            onPressed: _openRecorder,
            icon: const Icon(Icons.mic_none_rounded, size: 17),
            label: const Text('新建录音'),
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xff8af566),
              foregroundColor: const Color(0xff14220f),
            ),
          ),
        ],
      ),
    ),
  );

  Widget _today(List<Map<String, Object?>> notes) {
    final now = DateTime.now();
    final today = notes.where((note) => _isToday(note, now)).toList();
    final earlier = notes.where((note) => !_isToday(note, now)).toList();
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 24),
      children: [
        Text(
          '今天 · ${now.month}月${now.day}日',
          style: const TextStyle(
            color: _ink,
            fontSize: 34,
            fontWeight: FontWeight.w800,
            letterSpacing: -0.7,
          ),
        ),
        const SizedBox(height: 8),
        Text(
          '${today.length} 场对话',
          style: const TextStyle(color: _secondaryText, fontSize: 16),
        ),
        const SizedBox(height: 4),
        _accessLabel(),
        const SizedBox(height: 20),
        _startCard(),
        const SizedBox(height: 22),
        const Text(
          '今天的对话',
          style: TextStyle(
            color: _ink,
            fontSize: 21,
            fontWeight: FontWeight.w800,
          ),
        ),
        const SizedBox(height: 10),
        if (today.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 10),
            child: Text('今天还没有转写记录', style: TextStyle(color: _secondaryText)),
          ),
        for (var i = 0; i < today.length; i++)
          _noteCard(today[i], last: i == today.length - 1),
        const SizedBox(height: 12),
        Card(
          margin: EdgeInsets.zero,
          color: _sage,
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(17),
          ),
          child: ListTile(
            leading: const Icon(Icons.notes_rounded, color: _green),
            title: const Text(
              '今日总结',
              style: TextStyle(fontWeight: FontWeight.w700),
            ),
            subtitle: Text('已整理 ${today.length} 场对话 · 查看一日回顾'),
            trailing: const Icon(Icons.chevron_right_rounded, color: _green),
            onTap: () => _showSummary(today),
          ),
        ),
        if (earlier.isNotEmpty) ...[
          const SizedBox(height: 22),
          const Text(
            '以往的对话',
            style: TextStyle(
              color: _ink,
              fontSize: 20,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 10),
          for (var i = 0; i < earlier.length; i++)
            _noteCard(earlier[i], last: i == earlier.length - 1),
        ],
      ],
    );
  }

  Widget _search(List<Map<String, Object?>> notes) {
    final query = _searchText.trim().toLowerCase();
    final matches = notes
        .where(
          (note) =>
              (note['transcript'] as String).toLowerCase().contains(query) ||
              _formatRecordedAt(_dateOf(note)).contains(query),
        )
        .toList();
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 24, 20, 24),
      children: [
        TextField(
          controller: _searchController,
          onChanged: (value) => setState(() => _searchText = value),
          decoration: const InputDecoration(
            labelText: '搜索转写文字或日期',
            prefixIcon: Icon(Icons.search_rounded),
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 16),
        if (matches.isEmpty) const Text('暂无匹配的记录'),
        for (final note in matches)
          _noteCard(note, last: true, timeline: false),
      ],
    );
  }

  void _notify(String message) {
    if (mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));
    }
  }

  Future<void> _showSettingDetails(String title, String text) =>
      showDialog<void>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: Text(title),
          content: SingleChildScrollView(child: Text(text)),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: const Text('关闭'),
            ),
          ],
        ),
      );

  Future<void> _loadLanguage() async {
    try {
      final language = await TranscriptionLanguage.load();
      if (mounted) setState(() => _language = language);
    } on Exception {
      _notify('读取转写语言失败');
    }
  }

  Future<void> _changeLanguage(TranscriptionLanguage? language) async {
    if (language == null || language == _language || _languageSaving) return;
    setState(() => _languageSaving = true);
    try {
      await language.save();
      if (mounted) setState(() => _language = language);
    } on Exception {
      _notify('保存转写语言失败');
    } finally {
      if (mounted) setState(() => _languageSaving = false);
    }
  }

  Future<void> _restorePurchase() async {
    if (_restoring) return;
    setState(() => _restoring = true);
    final navigator = Navigator.of(context, rootNavigator: true);
    final checking = showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => const PopScope(
        canPop: false,
        child: AlertDialog(
          content: Row(
            children: [
              SizedBox.square(
                dimension: 20,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
              SizedBox(width: 16),
              Text('检查中...'),
            ],
          ),
        ),
      ),
    );

    var message = '恢复购买失败，请重试';
    try {
      await Future<void>.delayed(const Duration(milliseconds: 500));
      final access = await TranscriptionAccess.load();
      await access.unlock();
      if (mounted) _reloadAccess();
      message = '已恢复购买';
    } on Exception {
      // The local preference write must succeed before confirming restoration.
    } finally {
      if (navigator.mounted) navigator.pop();
      await checking;
      if (mounted) setState(() => _restoring = false);
    }
    _notify(message);
  }

  Future<void> _clearLocalData() async {
    if (_clearing) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('清空所有录音与文本'),
        content: const Text('警告！此操作将永久销毁手机内所有记录，且无法恢复。确定吗？'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(context).colorScheme.error,
              foregroundColor: Theme.of(context).colorScheme.onError,
            ),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('确认清空'),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true) return;
    setState(() => _clearing = true);
    try {
      await NoteDatabase.clearAll();
      if (mounted) _reload();
      _notify('已清空');
    } on Exception {
      _notify('清空失败，请重试');
    } finally {
      if (mounted) setState(() => _clearing = false);
    }
  }

  Widget _settings() => ListView(
    padding: const EdgeInsets.fromLTRB(20, 24, 20, 28),
    children: [
      const Text(
        '设置',
        style: TextStyle(fontSize: 28, fontWeight: FontWeight.w800),
      ),
      const SizedBox(height: 8),
      _accessLabel(),
      const SizedBox(height: 18),
      Card(
        margin: EdgeInsets.zero,
        color: _surface,
        child: Column(
          children: [
            ListTile(
              leading: const Icon(Icons.privacy_tip_outlined),
              title: const Text('隐私承诺'),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () => _showSettingDetails(
                '隐私承诺',
                '录音、转写和记录管理均在设备端离线运行。我们没有用于处理录音的服务器，也不收集或上传您的录音、转写文本或个人数据。首次使用时仅需联网下载语音模型。',
              ),
            ),
            const Divider(height: 1, indent: 16, endIndent: 16),
            ListTile(
              leading: const Icon(Icons.info_outline_rounded),
              title: const Text('关于'),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () => _showSettingDetails(
                '关于私密录音本',
                'V1.0.0\n\n本应用使用开源项目 Whisper.cpp 进行离线语音转写。Whisper.cpp 采用 MIT 许可证。',
              ),
            ),
          ],
        ),
      ),
      const SizedBox(height: 14),
      Card(
        margin: EdgeInsets.zero,
        color: _surface,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 8),
              child: InputDecorator(
                decoration: const InputDecoration(
                  labelText: '转写语言',
                  border: InputBorder.none,
                ),
                child: DropdownButtonHideUnderline(
                  child: DropdownButton<TranscriptionLanguage>(
                    isExpanded: true,
                    value: _language,
                    onChanged: _languageSaving ? null : _changeLanguage,
                    items: [
                      for (final language in TranscriptionLanguage.values)
                        DropdownMenuItem(
                          value: language,
                          child: Text(language.label),
                        ),
                    ],
                  ),
                ),
              ),
            ),
            const Divider(height: 1, indent: 16, endIndent: 16),
            ListTile(
              leading: const Icon(Icons.restore_rounded),
              title: const Text('恢复购买'),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: _restoring ? null : _restorePurchase,
            ),
          ],
        ),
      ),
      const SizedBox(height: 20),
      FilledButton.icon(
        style: FilledButton.styleFrom(
          backgroundColor: const Color(0xffa82834),
          foregroundColor: Colors.white,
        ),
        onPressed: _clearing ? null : _clearLocalData,
        icon: const Icon(Icons.delete_outline_rounded),
        label: Text(_clearing ? '正在清空…' : '清空所有录音与文本'),
      ),
      const SizedBox(height: 16),
      const Text(
        '全程本地运行，无任何数据上传',
        style: TextStyle(color: _secondaryText, fontSize: 12),
      ),
      if (_offline)
        const Padding(
          padding: EdgeInsets.only(top: 8),
          child: Text(
            '✈️ 离线安全模式',
            style: TextStyle(color: _green, fontSize: 12),
          ),
        ),
    ],
  );

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: _paper,
      body: SafeArea(
        bottom: false,
        child: _destination == 2
            ? _settings()
            : FutureBuilder(
                future: _history,
                builder: (context, snapshot) {
                  if (snapshot.hasError) {
                    return Center(
                      child: TextButton(
                        onPressed: _reload,
                        child: const Text('历史加载失败，点击重试'),
                      ),
                    );
                  }
                  if (!snapshot.hasData) {
                    return const Center(child: CircularProgressIndicator());
                  }
                  return _destination == 0
                      ? _today(snapshot.data!)
                      : _search(snapshot.data!);
                },
              ),
      ),
      floatingActionButton: _destination == 0
          ? FloatingActionButton(
              onPressed: _openRecorder,
              tooltip: '开始新录音',
              backgroundColor: _accent,
              foregroundColor: const Color(0xff14220f),
              child: const Icon(Icons.mic_rounded),
            )
          : null,
      bottomNavigationBar: NavigationBar(
        backgroundColor: _paper,
        indicatorColor: _sage,
        selectedIndex: _destination,
        onDestinationSelected: (index) {
          if (!_clearing) setState(() => _destination = index);
        },
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.home_outlined),
            selectedIcon: Icon(Icons.home_rounded, color: _green),
            label: '今天',
          ),
          NavigationDestination(icon: Icon(Icons.search_rounded), label: '搜索'),
          NavigationDestination(
            icon: Icon(Icons.settings_outlined),
            label: '设置',
          ),
        ],
      ),
    );
  }
}

class _RecordingPage extends StatefulWidget {
  const _RecordingPage({required this.language});
  final TranscriptionLanguage language;

  @override
  State<_RecordingPage> createState() => _RecordingPageState();
}

class _RecordingPageState extends State<_RecordingPage> {
  final _recorder = AudioRecorder();
  final _elapsed = Stopwatch();
  Timer? _clock;
  late TranscriptionLanguage _language = widget.language;
  bool _languageSaving = false;
  final _whisper = WhisperController();
  final _transcript = TextEditingController();
  String? _audioPath;
  TranscriptionAccess? _pendingUsage;
  DateTime? _recordedAt;
  bool _noteSaved = false;
  bool _transcribing = false;
  bool _recording = false;
  bool _busy = false;
  String? _message;

  Future<void> _toggleRecording() async {
    if (_busy || _transcribing) return;

    setState(() {
      _busy = true;
      _message = null;
    });

    try {
      if (_recording) {
        final path = await _recorder.stop();
        if (!mounted) return;
        _clock?.cancel();
        _elapsed.stop();
        setState(() => _recording = false);

        final saved = path != null && await File(path).length() > 0;
        if (!mounted) return;
        setState(() {
          _audioPath = saved ? path : null;
          _message = saved ? '录音已保存' : '录音未保存';
        });
        return;
      }

      try {
        if (await _checkTranscriptionAccess() == null) return;
      } on Exception {
        if (mounted) setState(() => _message = '无法读取或保存试用状态，请重试');
        return;
      }
      if (!mounted) return;
      final permission = await Permission.microphone.request();
      if (!mounted) return;
      if (!permission.isGranted) {
        setState(() {
          _message = permission.isPermanentlyDenied
              ? '请在系统设置中允许麦克风权限'
              : '需要麦克风权限才能录音';
        });
        return;
      }

      final documents = await getApplicationDocumentsDirectory();
      final recordings = await Directory('${documents.path}/recordings')
          .create(recursive: true);
      final startedAt = DateTime.now();
      final timestamp = startedAt.microsecondsSinceEpoch;
      if (!mounted) return;
      await _recorder.start(
        const RecordConfig(
          encoder: AudioEncoder.wav,
          sampleRate: 16000,
          numChannels: 1,
        ),
        path: '${recordings.path}/recording_$timestamp.wav',
      );
      if (mounted) {
        _transcript.clear();
        _elapsed
          ..reset()
          ..start();
        _clock?.cancel();
        _clock = Timer.periodic(const Duration(seconds: 1), (_) {
          if (mounted) setState(() {});
        });
        setState(() {
          _audioPath = null;
          _pendingUsage = null;
          _recordedAt = startedAt;
          _noteSaved = false;
          _recording = true;
        });
      }
    } on Exception {
      if (mounted) {
        setState(() => _message = _recording ? '无法停止录音，请重试' : '录音操作失败，请重试');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<TranscriptionAccess?> _checkTranscriptionAccess() async {
    final access = await TranscriptionAccess.load();
    if (!mounted) return null;
    if (access.canTranscribe) return access;

    debugPrint('触发付费拦截');
    await _requestUnlock(access);
    return null;
  }

  Future<void> _requestUnlock(TranscriptionAccess access) async {
    var saving = false;
    String? paymentError;
    final accepted = await showModalBottomSheet<bool>(
      context: context,
      showDragHandle: true,
      useSafeArea: true,
      isScrollControlled: true,
      builder: (sheetContext) => StatefulBuilder(
        builder: (context, setSheetState) {
          final theme = Theme.of(sheetContext);
          final colors = theme.colorScheme;
          return SafeArea(
            top: false,
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(24, 4, 24, 24),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Align(
                    alignment: Alignment.centerLeft,
                    child: CircleAvatar(
                      backgroundColor: colors.primaryContainer,
                      foregroundColor: colors.onPrimaryContainer,
                      radius: 26,
                      child: const Icon(Icons.lock_open_rounded),
                    ),
                  ),
                  const SizedBox(height: 16),
                  Text('永久解锁', style: theme.textTheme.headlineSmall),
                  const SizedBox(height: 10),
                  Text(
                    '5次免费体验已结束。一次买断，永久解锁。您的录音永远不出设备，我们没有服务器。',
                    style: theme.textTheme.bodyLarge,
                  ),
                  const SizedBox(height: 22),
                  Text(
                    '早鸟特惠价（原价 ¥68）',
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 8),
                  FilledButton(
                    onPressed: saving
                        ? null
                        : () async {
                            setSheetState(() {
                              saving = true;
                              paymentError = null;
                            });
                            try {
                              await access.unlock();
                              if (sheetContext.mounted) {
                                Navigator.of(sheetContext).pop(true);
                              }
                            } on Exception {
                              if (!sheetContext.mounted) return;
                              setSheetState(() {
                                saving = false;
                                paymentError = '解锁状态保存失败，请重试';
                              });
                            }
                          },
                    child: const Text('立即解锁早鸟版 (¥28)'),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    paymentError ?? '当前为模拟支付，不会扣款',
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodySmall,
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
    if (accepted == true && mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('解锁成功')));
    }
  }

  Future<void> _transcribe() async {
    final audioPath = _audioPath;
    if (audioPath == null ||
        _busy ||
        _transcribing ||
        _recording ||
        _languageSaving) {
      return;
    }

    setState(() {
      _transcribing = true;
      _noteSaved = false;
      _message = null;
    });

    var checkingAccess = true;
    var modelReady = false;
    try {
      final access = await _checkTranscriptionAccess();
      if (access == null || !mounted) return;

      checkingAccess = false;
      if (_pendingUsage != null) {
        await _saveNote();
        return;
      }
      setState(() => _message = '正在加载模型…');
      const model = WhisperModel.base;
      final modelFile = File(await _whisper.getPath(model));
      if (!await modelFile.exists()) {
        if (mounted) setState(() => _message = '首次下载模型（约 148 MB）…');
        final uri = model.modelUri;
        try {
          await _downloadModel(uri, modelFile);
        } on Exception {
          await _downloadModel(uri.replace(host: 'hf-mirror.com'), modelFile);
        }
      }
      modelReady = true;
      if (!mounted) return;
      final vadPath = await _prepareVadModel(modelFile.parent);
      if (!mounted) return;
      setState(() => _message = '正在转写…');

      final language = await TranscriptionLanguage.load();
      if (!mounted) return;
      final result = await _whisper.transcribe(
        model: model,
        audioPath: audioPath,
        lang: language.code,
        noContext: true,
        maxContext: 0,
        vadModelPath: vadPath,
        initialPrompt: language == TranscriptionLanguage.chinese
            ? '以下是普通话的句子。'
            : null,
        suppressNonSpeechTokens: true,
      );
      if (!mounted) return;
      final rawText = result?.transcription.text;
      final text = rawText == null
          ? null
          : cleanTranscript(
              language == TranscriptionLanguage.chinese
                  ? ChineseHelper.convertToSimplifiedChinese(rawText)
                  : rawText,
            );
      _pendingUsage = text != null && text.isNotEmpty ? access : null;
      setState(() {
        _transcript.text = text ?? '';
        _message = text == null
            ? '转写失败，请重试'
            : text.isEmpty
            ? '没有识别到文字'
            : '正在保存…';
      });
      if (text != null && text.isNotEmpty) await _saveNote();
    } on Exception {
      if (mounted) {
        setState(() {
          _message = checkingAccess
              ? '无法读取或保存试用状态，请重试'
              : modelReady
              ? '转写失败，请重试'
              : '模型下载失败，请检查网络后重试';
        });
      }
    } finally {
      if (mounted) setState(() => _transcribing = false);
    }
  }

  Future<void> _saveNote() async {
    final path = _audioPath;
    final recordedAt = _recordedAt;
    final text = _transcript.text;
    if (path == null || recordedAt == null || text.isEmpty) {
      return;
    }

    setState(() {
      _busy = true;
      _noteSaved = false;
    });
    try {
      await NoteDatabase.save(
        audioPath: path,
        transcript: text,
        recordedAt: recordedAt,
      );
      final usage = _pendingUsage;
      if (usage != null) {
        try {
          await usage.recordSuccess();
          _pendingUsage = null;
        } on Exception {
          if (mounted) setState(() => _message = '录音已入库，次数更新失败，请点击保存重试');
          return;
        }
      }
      if (mounted) {
        setState(() {
          _noteSaved = true;
          _message = '已保存到本地';
        });
      }
    } on Exception {
      if (mounted) setState(() => _message = '保存失败，请重试');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _saveAndReturn() async {
    if (_busy || _transcribing) return;
    await _saveNote();
    if (mounted && _noteSaved) Navigator.of(context).pop(true);
  }

  Future<String> _prepareVadModel(Directory directory) async {
    const name = 'ggml-silero-v5.1.2.bin';
    final file = File('${directory.path}/$name');
    if (!await file.exists() || await file.length() != 885098) {
      final data = await rootBundle.load('assets/$name');
      final temporary = await File('${file.path}.part').writeAsBytes(
        data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
        flush: true,
      );
      await temporary.rename(file.path);
    }
    return file.path;
  }

  Future<void> _downloadModel(Uri uri, File destination) async {
    final partial = File('${destination.path}.part');
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 20);
    try {
      final request = await client.getUrl(uri);
      final response = await request.close().timeout(
        const Duration(seconds: 30),
      );
      if (response.statusCode != HttpStatus.ok) {
        throw HttpException(
          'Model download failed: ${response.statusCode}',
          uri: uri,
        );
      }

      await response
          .timeout(const Duration(seconds: 30))
          .pipe(partial.openWrite());
      const baseSha256 =
          '60ed5bc3dd14eea856493d334349b405782ddcaf0028d4b5df4088345fba2efe';
      final digest = await sha256.bind(partial.openRead()).first;
      if (digest.toString() != baseSha256) {
        throw const FormatException('Base 模型校验失败');
      }
      await partial.rename(destination.path);
    } finally {
      client.close(force: true);
      if (await partial.exists()) await partial.delete();
    }
  }

  @override
  void dispose() {
    _clock?.cancel();
    _transcript.dispose();
    unawaited(_recorder.dispose());
    super.dispose();
  }

  Future<void> _changeRecordingLanguage(TranscriptionLanguage language) async {
    if (language == _language || _languageSaving) return;
    setState(() => _languageSaving = true);
    try {
      await language.save();
      if (mounted) setState(() => _language = language);
    } on Exception {
      if (mounted) setState(() => _message = '保存转写语言失败');
    } finally {
      if (mounted) setState(() => _languageSaving = false);
    }
  }

  String get _timeLabel {
    final duration = _elapsed.elapsed;
    return [
      if (duration.inHours > 0) duration.inHours,
      duration.inMinutes.remainder(60),
      duration.inSeconds.remainder(60),
    ].map((value) => value.toString().padLeft(2, '0')).join(':');
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: _background,
      appBar: AppBar(
        backgroundColor: _background,
        title: const Text('录音与转写'),
        actions: [
          PopupMenuButton<TranscriptionLanguage>(
            tooltip: '转写语言',
            icon: const Icon(Icons.translate_rounded),
            initialValue: _language,
            enabled: !_transcribing && !_busy && !_languageSaving,
            onSelected: _changeRecordingLanguage,
            itemBuilder: (_) => [
              for (final language in TranscriptionLanguage.values)
                PopupMenuItem(value: language, child: Text(language.label)),
            ],
          ),
        ],
      ),
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const SizedBox(height: 28),
                Card(
                  margin: EdgeInsets.zero,
                  color: _surface,
                  elevation: 0,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(18),
                    side: const BorderSide(color: Color(0xff353535)),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(18),
                    child: Column(
                      children: [
                        const Icon(
                          Icons.graphic_eq_rounded,
                          size: 32,
                          color: _accent,
                        ),
                        const SizedBox(height: 6),
                        Text(
                          _timeLabel,
                          style: Theme.of(context).textTheme.headlineMedium
                              ?.copyWith(
                                color: Colors.white,
                                fontWeight: FontWeight.w700,
                              ),
                        ),
                        if (_recording) const Text('录音中...'),
                        const SizedBox(height: 14),
                        FilledButton.icon(
                          onPressed: _busy || _transcribing
                              ? null
                              : _toggleRecording,
                          icon: Icon(
                            _recording ? Icons.stop_rounded : Icons.mic_rounded,
                          ),
                          label: Text(_recording ? '停止录音' : '开始录音'),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                if (_message != null)
                  Semantics(
                    liveRegion: true,
                    child: Text(_message!, textAlign: TextAlign.center),
                  ),
                if (_audioPath != null && !_recording) ...[
                  const SizedBox(height: 16),
                  FilledButton.tonal(
                    onPressed: _busy || _transcribing ? null : _transcribe,
                    child: const Text('转写文字'),
                  ),
                  const SizedBox(height: 12),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 560),
                    child: TextField(
                      controller: _transcript,
                      readOnly: true,
                      minLines: 4,
                      maxLines: 8,
                      decoration: const InputDecoration(
                        labelText: '转写结果',
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ),
                  if (_transcript.text.isNotEmpty) ...[
                    const SizedBox(height: 16),
                    FilledButton(
                      onPressed: _busy || _transcribing ? null : _saveAndReturn,
                      child: const Text('保存并返回'),
                    ),
                  ],
                  const SizedBox(height: 24),
                ] else
                  const SizedBox(height: 56),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
