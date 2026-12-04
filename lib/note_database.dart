import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';

class NoteDatabase {
  static Future<Database>? _opening;

  static Future<Database> _open() async {
    final opening = _opening ??= _create();
    try {
      return await opening;
    } on Exception {
      if (identical(_opening, opening)) _opening = null;
      rethrow;
    }
  }

  static Future<Database> _create() async {
    final db = await openDatabase(
      '${await getDatabasesPath()}/voice_notes.db',
      version: 1,
      onCreate: (db, version) => db.execute('''
        CREATE TABLE notes (
          audio_path TEXT PRIMARY KEY NOT NULL,
          transcript TEXT NOT NULL,
          recorded_at INTEGER NOT NULL
        )
      '''),
    );
    debugPrint('SQLite 已初始化');
    return db;
  }

  static Future<List<Map<String, Object?>>> history() async {
    final db = await _open();
    final notes = await db.query(
      'notes',
      orderBy: 'recorded_at DESC, audio_path DESC',
    );
    debugPrint('已读取本地记录：${notes.length} 条');
    return notes;
  }

  static Future<void> save({
    required String audioPath,
    required String transcript,
    required DateTime recordedAt,
  }) async {
    final db = await _open();
    await db.insert('notes', {
      'audio_path': audioPath,
      'transcript': transcript,
      'recorded_at': recordedAt.millisecondsSinceEpoch,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
    debugPrint('已保存到本地');
  }

  static Future<void> editTranscript(String audioPath, String text) async {
    final db = await _open();
    await db.update(
      'notes',
      {'transcript': text},
      where: 'audio_path = ?',
      whereArgs: [audioPath],
    );
  }

  static Future<void> delete(String audioPath) async {
    final db = await _open();
    final recordings = Directory(
      '${(await getApplicationDocumentsDirectory()).path}/recordings',
    );
    final audio = File(audioPath);
    await db.transaction((transaction) async {
      await transaction.delete(
        'notes',
        where: 'audio_path = ?',
        whereArgs: [audioPath],
      );
      if (audio.parent.path == recordings.path && await audio.exists()) {
        await audio.delete();
      }
    });
  }

  static Future<void> clearAll() async {
    final recordings = Directory(
      '${(await getApplicationDocumentsDirectory()).path}/recordings',
    );
    final db = await _open();
    await db.transaction((transaction) async {
      await transaction.delete('notes');
      if (await recordings.exists()) {
        await for (final entry in recordings.list(followLinks: false)) {
          if (entry is File &&
              (entry.path.endsWith('.wav') || entry.path.endsWith('.m4a'))) {
            await entry.delete();
          }
        }
      }
    });
  }
}
