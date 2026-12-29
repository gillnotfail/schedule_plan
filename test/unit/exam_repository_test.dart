import 'dart:io';

import 'package:excel/excel.dart';
import 'package:path/path.dart' as p;
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:schedule_plan/data/db/schema.dart';
import 'package:schedule_plan/data/models/exam.dart';
import 'package:schedule_plan/data/models/student.dart';
import 'package:schedule_plan/data/repositories/exam_repository.dart';
import 'package:schedule_plan/data/services/excel_service.dart';

/// 考试打分（用户规格第 38 轮）数据层与纯函数的护栏。
///
/// 守的几件事：
/// - 新建考试时名单整份快照，分数一律为空（未评 ≠ 0 分）；
/// - 逐个保存只改自己那一行，均分/进度实时反映；
/// - 学生改名后成绩单显示新名字；删除学生后分数靠快照留下；
/// - 输入合法性 / 统计 / 排名 / 导出表形状。

Future<Database> _openMemoryDb() {
  return databaseFactory.openDatabase(
    inMemoryDatabasePath,
    options: OpenDatabaseOptions(
      version: DatabaseSchema.version,
      singleInstance: false,
      onConfigure: (db) => db.execute('PRAGMA foreign_keys = ON'),
      onCreate: (db, _) => DatabaseSchema.createAll(db),
    ),
  );
}

Future<void> _seed(Database db) async {
  await db.insert('class', <String, Object?>{
    'id': 1,
    'name': '高一(1)班',
    'grade': '高一',
    'color': '#4FA8F5',
    'template_id': 1,
  });
  await db.insert('student', <String, Object?>{
    'id': 1,
    'name': '张三',
    'student_no': '07',
    'gender': 'male',
    'class_id': 1,
  });
  await db.insert('student', <String, Object?>{
    'id': 2,
    'name': '李四',
    'student_no': '08',
    'gender': 'female',
    'class_id': 1,
  });
  await db.insert('student', <String, Object?>{
    'id': 3,
    'name': '王五',
    'class_id': 1,
  });
  // 考试挂在课程上（v11）：外键要求课程行存在
  await db.insert('course', <String, Object?>{
    'id': 1,
    'name': '高一数学',
    'teacher_name': '王老师',
    'class_id': 1,
  });
}

List<Student> _students() => const <Student>[
  Student(id: 1, name: '张三', studentNo: '07', classId: 1),
  Student(id: 2, name: '李四', studentNo: '08', classId: 1),
  Student(id: 3, name: '王五', classId: 1),
];

String _cellText(Data? data) {
  final value = data?.value;
  if (value is TextCellValue) {
    return value.value.toString();
  }
  if (value is IntCellValue) {
    return value.value.toString();
  }
  if (value is DoubleCellValue) {
    return value.value.toString();
  }
  return value?.toString() ?? '';
}

void main() {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  late Database db;
  late ExamRepository repo;

  setUp(() async {
    db = await _openMemoryDb();
    repo = ExamRepository(database: db);
    await _seed(db);
  });

  tearDown(() async {
    await db.close();
  });

  Future<int> createMidterm() => repo.createExam(
    name: '期中考试',
    courseId: 1,
    courseName: '高一数学',
    fullScore: 100,
    examDate: '2026-11-10',
    students: _students(),
  );

  group('仓储：建考试与逐个保存', () {
    test('新建考试把名单快照进 exam_score，分数全为空（未评）', () async {
      final examId = await createMidterm();
      final exam = await repo.getExam(examId);
      expect(exam, isNotNull);
      expect(exam!.name, '期中考试');
      expect(exam.courseId, 1);
      expect(exam.courseName, '高一数学');
      expect(exam.fullScore, 100);
      expect(exam.examDate, '2026-11-10');

      final scores = await repo.scoresOf(examId);
      expect(scores.map((row) => row.studentName), <String>['张三', '李四', '王五']);
      expect(scores.every((row) => row.score == null), isTrue);
      expect(scores.every((row) => row.studentId != null), isTrue);

      final summaries = await repo.listSummaries();
      expect(summaries.length, 1);
      expect(summaries.single.total, 3);
      expect(summaries.single.scored, 0);
      expect(summaries.single.average, isNull);
      expect(summaries.single.isComplete, isFalse);
    });

    test('v10 老考试（只有 class_name）读出来回落到班级名；新考试不写班级列', () async {
      // 模拟 v1.0.19 按班建的老考试：course_name 为空、class_name 有值
      await db.insert('exam', <String, Object?>{
        'name': '老月考',
        'class_id': 1,
        'class_name': '高一(1)班',
        'full_score': 100.0,
        'exam_date': '2026-11-01',
        'created_at': 1,
        'updated_at': 1,
      });
      final legacy = await repo.getExam(
        (await db.query('exam', where: "name = '老月考'")).first['id'] as int,
      );
      expect(legacy!.courseName, '高一(1)班');
      expect(legacy.courseId, isNull);

      final examId = await createMidterm();
      final row = (await db.query(
        'exam',
        where: 'id = ?',
        whereArgs: <Object?>[examId],
      ))
          .single;
      expect(row['course_name'], '高一数学');
      expect(row['class_name'], '', reason: '旧列写空串，老库 NOT NULL 才过得去');
      expect(row['class_id'], isNull);
    });

    test('逐个保存只改自己那一行，列表进度与均分跟着变', () async {
      final examId = await createMidterm();
      final scores = await repo.scoresOf(examId);

      await repo.saveScore(
        scoreRowId: scores[0].id!,
        examId: examId,
        score: 90,
      );
      await repo.saveScore(
        scoreRowId: scores[1].id!,
        examId: examId,
        score: 50.5,
      );

      final updated = await repo.scoresOf(examId);
      expect(updated[0].score, 90);
      expect(updated[1].score, 50.5);
      expect(updated[2].score, isNull, reason: '没打的人仍是未评，不能被当成 0 分');
      expect(updated[0].scoredAt, isNotNull);
      expect(updated[2].scoredAt, isNull);

      final summary = (await repo.listSummaries()).single;
      expect(summary.scored, 2);
      expect(summary.total, 3);
      expect(summary.average, closeTo(70.25, 0.001));

      // 重复保存同一行 = 覆盖，不会多出一行
      await repo.saveScore(
        scoreRowId: scores[0].id!,
        examId: examId,
        score: 95,
      );
      expect((await repo.scoresOf(examId)).length, 3);
      expect((await repo.scoresOf(examId))[0].score, 95);
    });

    test('清空分数回到未评（不是 0 分）', () async {
      final examId = await createMidterm();
      final scores = await repo.scoresOf(examId);
      await repo.saveScore(
        scoreRowId: scores[0].id!,
        examId: examId,
        score: 0,
      );
      expect((await repo.scoresOf(examId))[0].score, 0, reason: '0 分是合法分数');
      expect((await repo.listSummaries()).single.scored, 1);

      await repo.saveScore(
        scoreRowId: scores[0].id!,
        examId: examId,
        score: null,
      );
      final row = (await repo.scoresOf(examId))[0];
      expect(row.score, isNull);
      expect(row.isScored, isFalse);
      expect((await repo.listSummaries()).single.scored, 0);
    });

    test('学生改名后成绩单显示新名字；删除学生后分数靠快照留下', () async {
      final examId = await createMidterm();
      final scores = await repo.scoresOf(examId);
      await repo.saveScore(
        scoreRowId: scores[0].id!,
        examId: examId,
        score: 88,
      );
      await repo.saveScore(
        scoreRowId: scores[1].id!,
        examId: examId,
        score: 77,
      );

      await db.update(
        'student',
        <String, Object?>{'name': '张三丰'},
        where: 'id = ?',
        whereArgs: <Object?>[1],
      );
      var rows = await repo.scoresOf(examId);
      expect(rows[0].studentName, '张三丰');

      await db.delete('student', where: 'id = ?', whereArgs: <Object?>[2]);
      rows = await repo.scoresOf(examId);
      expect(rows.length, 3, reason: '删掉学生不能把历史分数一起带走');
      expect(rows[1].studentId, isNull);
      expect(rows[1].studentName, '李四', reason: '用 exam_score 的姓名快照兜底');
      expect(rows[1].score, 77);
    });

    test('删除考试级联删分数；重命名生效；列表按考试日期倒序', () async {
      final first = await repo.createExam(
        name: '月考',
        courseId: 1,
        courseName: '高一数学',
        fullScore: 120,
        examDate: '2026-10-08',
        students: _students(),
      );
      final second = await createMidterm();
      final summaries = await repo.listSummaries();
      expect(
        summaries.map((item) => item.exam.name),
        <String>['期中考试', '月考'],
        reason: '考试日期新的排前面',
      );

      await repo.renameExam(first, '十月月考');
      expect((await repo.getExam(first))!.name, '十月月考');

      await repo.deleteExam(second);
      expect(await repo.getExam(second), isNull);
      expect(await repo.scoresOf(second), isEmpty);
      expect((await repo.listSummaries()).length, 1);
      // 另一场考试的分数不受影响
      expect(await db.query('exam_score'), hasLength(3));
    });
  });

  group('分数解析与显示', () {
    test('合法输入：整数、小数、0 分、满分、全角数字与小数点', () {
      expect(parseExamScore('95', fullScore: 100), 95);
      expect(parseExamScore(' 87.5 ', fullScore: 100), 87.5);
      expect(parseExamScore('0', fullScore: 100), 0);
      expect(parseExamScore('100', fullScore: 100), 100);
      expect(parseExamScore('１００', fullScore: 100), 100);
      expect(parseExamScore('９２。５', fullScore: 100), 92.5);
      expect(parseExamScore('150', fullScore: 150), 150);
      expect(parseExamScore('87.126', fullScore: 100), 87.13);
    });

    test('不合法输入一律返回 null：空白、超满分、负数、非数字', () {
      expect(parseExamScore('', fullScore: 100), isNull);
      expect(parseExamScore('   ', fullScore: 100), isNull);
      expect(parseExamScore('100.5', fullScore: 100), isNull);
      expect(parseExamScore('-1', fullScore: 100), isNull);
      expect(parseExamScore('abc', fullScore: 100), isNull);
      expect(parseExamScore('9 5', fullScore: 100), isNull);
      expect(parseExamScore('1e2', fullScore: 100), 100, reason: 'double.tryParse 认 1e2');
      expect(isBlankScoreInput('  '), isTrue);
      expect(isBlankScoreInput('0'), isFalse);
    });

    test('显示：整数不带 .0，空分数显示破折号', () {
      expect(formatExamScore(95), '95');
      expect(formatExamScore(95.0), '95');
      expect(formatExamScore(92.5), '92.5');
      expect(formatExamScore(92.50), '92.5');
      expect(formatExamScore(87.13), '87.13');
      expect(formatExamScore(null), '—');
      expect(formatExamRate(0.855), '85.5%');
      expect(formatExamRate(null), '—');
    });
  });

  group('统计与排名', () {
    List<ExamScore> sampleScores() => const <ExamScore>[
      ExamScore(examId: 1, studentName: '张三', score: 90),
      ExamScore(examId: 1, studentName: '李四', score: 55),
      ExamScore(examId: 1, studentName: '王五', score: null),
      ExamScore(examId: 1, studentName: '赵六', score: 90),
    ];

    test('未评不计入平均/最高/最低/及格率', () {
      final stats = ExamStats.from(sampleScores(), fullScore: 100);
      expect(stats.total, 4);
      expect(stats.scored, 3);
      expect(stats.unscored, 1);
      expect(stats.average, closeTo(78.333, 0.01));
      expect(stats.highest, 90);
      expect(stats.lowest, 55);
      expect(stats.passCount, 2, reason: '60 分及格：90、90 及格，55 不及格');
      expect(stats.passRate, closeTo(2 / 3, 0.0001));
      expect(stats.isComplete, isFalse);
    });

    test('及格线按满分的 60% 算（满分 120 → 72 分及格）', () {
      const scores = <ExamScore>[
        ExamScore(examId: 1, studentName: 'A', score: 72),
        ExamScore(examId: 1, studentName: 'B', score: 71.5),
      ];
      final stats = ExamStats.from(scores, fullScore: 120);
      expect(stats.passCount, 1);
      expect(scores[0].isPass(120), isTrue);
      expect(scores[1].isPass(120), isFalse);
      expect(scores[1].isPass(100), isTrue);
    });

    test('排名：有分从高到低、同分并列跳号、未评排最后', () {
      final sorted = sortExamScoresByRank(sampleScores());
      expect(
        sorted.map((row) => row.studentName),
        <String>['张三', '赵六', '李四', '王五'],
      );
      final ranks = rankExamScores(sorted);
      expect(ranks, <int?>[1, 1, 3, null], reason: '并列第 1，下一名是第 3；未评无名次');
    });
  });

  group('成绩单导出', () {
    test('工作簿形状：表头两行 + 明细，未评留空写未评，不写 0', () {
      const scores = <ExamScore>[
        ExamScore(examId: 1, studentName: '张三', studentNo: '07', score: 90),
        ExamScore(examId: 1, studentName: '李四', studentNo: '08', score: 55),
        ExamScore(examId: 1, studentName: '王五', studentNo: null, score: null),
      ];
      final sorted = sortExamScoresByRank(scores);
      final ranks = rankExamScores(sorted);
      final bytes = ExcelService().buildExamWorkbookBytes(
        examName: '期中考试',
        courseName: '高一数学',
        examDate: '2026-11-10',
        fullScore: 100,
        rows: <Map<String, Object?>>[
          for (var i = 0; i < sorted.length; i++)
            <String, Object?>{
              'rank': ranks[i],
              'student_name': sorted[i].studentName,
              'student_no': sorted[i].studentNo ?? '',
              'score': sorted[i].score,
            },
        ],
      );
      expect(bytes, isNotNull);
      final book = Excel.decodeBytes(bytes!);
      expect(book.tables.containsKey('考试成绩'), isTrue);
      final rows = book.tables['考试成绩']!.rows;
      expect(rows.length, 6);

      expect(_cellText(rows[0][0]), contains('期中考试'));
      expect(_cellText(rows[0][0]), contains('高一数学'));
      expect(_cellText(rows[0][0]), contains('满分 100'));

      final stat = _cellText(rows[1][0]);
      expect(stat, contains('已评 2/3 人'));
      expect(stat, contains('平均分 72.5'));
      expect(stat, contains('最高 90'));
      expect(stat, contains('最低 55'));
      expect(stat, contains('及格率 50.0%'));

      expect(
        <String>[
          for (final cell in rows[2]) _cellText(cell),
        ],
        <String>['排名', '姓名', '学号', '分数', '满分', '结果'],
      );

      expect(_cellText(rows[3][0]), '1');
      expect(_cellText(rows[3][1]), '张三');
      expect(_cellText(rows[3][3]), '90');
      expect(_cellText(rows[3][5]), '及格');

      expect(_cellText(rows[4][0]), '2');
      expect(_cellText(rows[4][1]), '李四');
      expect(_cellText(rows[4][3]), '55');
      expect(_cellText(rows[4][5]), '不及格');

      expect(_cellText(rows[5][0]), '', reason: '未评没有名次');
      expect(_cellText(rows[5][1]), '王五');
      expect(_cellText(rows[5][3]), '', reason: '未评分数列留空，不写 0');
      expect(_cellText(rows[5][5]), '未评');
    });
  });

  group('v10 -> v11 迁移（考试改按课程）', () {
    /// 模拟一个 v10 库：`exam` 还是按班级的旧结构（没有 course 列，
    /// 且 `class_name` 是 NOT NULL——v1.0.19 发出去的就是这个形状）。
    Future<Database> openLegacyV10(String path) async {
      return databaseFactory.openDatabase(
        path,
        options: OpenDatabaseOptions(
          version: 10,
          singleInstance: false,
          onConfigure: (db) => db.execute('PRAGMA foreign_keys = ON'),
          onCreate: (db, _) async {
            for (final statement in DatabaseSchema.createTables) {
              if (statement.contains('CREATE TABLE IF NOT EXISTS exam ')) {
                await db.execute('''
                  CREATE TABLE IF NOT EXISTS exam (
                    id INTEGER PRIMARY KEY AUTOINCREMENT,
                    name TEXT NOT NULL,
                    class_id INTEGER REFERENCES class(id) ON DELETE SET NULL,
                    class_name TEXT NOT NULL,
                    full_score REAL NOT NULL,
                    exam_date TEXT NOT NULL,
                    created_at INTEGER NOT NULL,
                    updated_at INTEGER NOT NULL
                  )
                  ''');
                continue;
              }
              await db.execute(statement);
            }
            for (final statement in DatabaseSchema.createIndexes) {
              if (statement.contains('idx_exam_course')) {
                continue;
              }
              await db.execute(statement);
            }
          },
        ),
      );
    }

    test('老考试与分数一条不丢；加课程列后可建新课；迁移可重复执行', () async {
      final dir = await Directory.systemTemp.createTemp('schedule_plan_v11');
      final file = File(p.join(dir.path, 'legacy_v10.db'));
      try {
        final legacy = await openLegacyV10(file.path);
        await legacy.insert('schedule_template', <String, Object?>{
          'id': 1,
          'name': '默认作息',
          'is_default': 1,
          'created_at': 0,
          'updated_at': 0,
        });
        await legacy.insert('class', <String, Object?>{
          'id': 1,
          'name': '高一(1)班',
          'grade': '高一',
          'color': '#4FA8F5',
          'template_id': 1,
        });
        await legacy.insert('student', <String, Object?>{
          'id': 1,
          'name': '张三',
          'class_id': 1,
        });
        await legacy.insert('exam', <String, Object?>{
          'id': 1,
          'name': '九月月考',
          'class_id': 1,
          'class_name': '高一(1)班',
          'full_score': 100.0,
          'exam_date': '2026-09-30',
          'created_at': 1,
          'updated_at': 1,
        });
        await legacy.insert('exam_score', <String, Object?>{
          'id': 1,
          'exam_id': 1,
          'student_id': 1,
          'student_name': '张三',
          'score': 88.0,
        });
        await legacy.close();

        final upgraded = await databaseFactory.openDatabase(
          file.path,
          options: OpenDatabaseOptions(
            version: DatabaseSchema.version,
            singleInstance: false,
            onConfigure: (db) => db.execute('PRAGMA foreign_keys = ON'),
            onUpgrade: (db, from, to) => DatabaseSchema.migrate(db, from, to),
          ),
        );
        try {
          final columns = (await upgraded.rawQuery('PRAGMA table_info(exam)'))
              .map((row) => row['name'])
              .toList();
          expect(columns, contains('course_id'));
          expect(columns, contains('course_name'));
          final indexes = (await upgraded.rawQuery(
            "SELECT name FROM sqlite_master WHERE type = 'index'",
          ))
              .map((row) => row['name'])
              .toList();
          expect(indexes, contains('idx_exam_course'));

          // 老考试还在，分数还在；读出来 courseName 回落到老的班级名
          final migrated = ExamRepository(database: upgraded);
          final oldExam = await migrated.getExam(1);
          expect(oldExam!.name, '九月月考');
          expect(oldExam.courseName, '高一(1)班', reason: '老数据按班级名兜底显示');
          final oldScores = await migrated.scoresOf(1);
          expect(oldScores.single.score, 88);

          // 老库的 class_name 仍是 NOT NULL：新考试写空串也不能炸
          await upgraded.insert('course', <String, Object?>{
            'id': 1,
            'name': '高一数学',
            'teacher_name': '王老师',
            'class_id': 1,
          });
          final newId = await migrated.createExam(
            name: '期中考试',
            courseId: 1,
            courseName: '高一数学',
            fullScore: 100,
            examDate: '2026-11-10',
            students: const <Student>[
              Student(id: 1, name: '张三', classId: 1),
            ],
          );
          final fresh = await migrated.getExam(newId);
          expect(fresh!.courseName, '高一数学');
          expect(fresh.courseId, 1);

          // 迁移可重复执行（老库一路从 v9 升上来时 v9->v10 建的表已经带课程列）
          await DatabaseSchema.migrate(upgraded, 10, 11);
          expect(await upgraded.rawQuery('PRAGMA foreign_key_check'), isEmpty);
        } finally {
          await upgraded.close();
        }
      } finally {
        try {
          await dir.delete(recursive: true);
        } on FileSystemException {
          // ignore: 目录清理不是本用例的验证目标
        }
      }
    });
  });
}
