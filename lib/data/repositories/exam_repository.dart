import 'package:sqflite/sqflite.dart' hide DatabaseException;

import 'package:schedule_plan/core/error/app_exceptions.dart';
import 'package:schedule_plan/core/logging/app_logger.dart';
import 'package:schedule_plan/data/db/app_database.dart';
import 'package:schedule_plan/data/models/exam.dart';
import 'package:schedule_plan/data/models/student.dart';

/// 考试与成绩数据访问层（DB v10 的 `exam` / `exam_score`）。
///
/// 写入语义：
/// - 新建考试时**把名单整份快照进 `exam_score`**（分数为空 = 未评），
///   之后逐个学生打分只是 UPDATE 自己那一行 —— 名单中途有人转班/插班，
///   这场考试的名单不会跟着漂，也不会出现"打到一半多出一个人"；
/// - 每打完一个学生立刻落库（自动保存），没有"保存整张表"这一步；
/// - 删除考试会级联删掉它名下的分数；删除学生只把 `student_id` 置空，
///   分数行与姓名快照保留（历史成绩不随名单变动消失）。
class ExamRepository {
  ExamRepository({Database? database}) : _db = database;

  Database? _db;

  Future<Database> get _database async => _db ??= await AppDatabase.instance();

  /// 考试列表（带打分进度与均分），按考试日期倒序、同一天新建的在前。
  Future<List<ExamSummary>> listSummaries() async {
    final db = await _database;
    final rows = await db.rawQuery('''
      SELECT e.*,
             COUNT(s.id) AS total_count,
             SUM(CASE WHEN s.score IS NOT NULL THEN 1 ELSE 0 END) AS scored_count,
             AVG(s.score) AS avg_score
      FROM exam e
      LEFT JOIN exam_score s ON s.exam_id = e.id
      GROUP BY e.id
      ORDER BY e.exam_date DESC, e.created_at DESC, e.id DESC
    ''');
    return <ExamSummary>[
      for (final row in rows)
        ExamSummary(
          exam: Exam.fromMap(row),
          total: (row['total_count'] as int?) ?? 0,
          scored: (row['scored_count'] as int?) ?? 0,
          average: (row['avg_score'] as num?)?.toDouble(),
        ),
    ];
  }

  Future<Exam?> getExam(int id) async {
    final db = await _database;
    final rows = await db.query(
      'exam',
      where: 'id = ?',
      whereArgs: <Object?>[id],
      limit: 1,
    );
    if (rows.isEmpty) {
      return null;
    }
    return Exam.fromMap(rows.first);
  }

  /// 一场考试的全部学生分数，按名单快照顺序（插入顺序）返回。
  ///
  /// 学生还在时以学生表的**当前姓名/学号**为准（改名后成绩单跟着改）；
  /// 学生被删掉了就用 `exam_score` 里的快照兜底。
  Future<List<ExamScore>> scoresOf(int examId) async {
    final db = await _database;
    final rows = await db.rawQuery(
      '''
      SELECT s.id, s.exam_id, s.student_id,
             CASE WHEN st.id IS NOT NULL THEN st.name ELSE s.student_name END
               AS student_name,
             CASE WHEN st.id IS NOT NULL THEN st.student_no ELSE s.student_no END
               AS student_no,
             s.score, s.scored_at, s.updated_at
      FROM exam_score s
      LEFT JOIN student st ON st.id = s.student_id
      WHERE s.exam_id = ?
      ORDER BY s.id ASC
      ''',
      <Object?>[examId],
    );
    return rows.map(ExamScore.fromMap).toList();
  }

  /// 新建一场考试：考试本身 + 名单快照（每个学生一行，分数为空）。
  ///
  /// 考试挂在**课程**上（`courseId` / `courseName`），名单是该课程挂载的
  /// 全部班级的学生并集。整段包在事务里：要么考试和名单一起建成，
  /// 要么一条都不留。
  Future<int> createExam({
    required String name,
    required int? courseId,
    required String courseName,
    required double fullScore,
    required String examDate,
    required List<Student> students,
    DateTime? now,
  }) async {
    final db = await _database;
    final trimmed = name.trim();
    if (trimmed.isEmpty) {
      throw const ValidationException('考试名称不能为空');
    }
    if (fullScore <= 0) {
      throw const ValidationException('满分必须大于 0');
    }
    final stamp = (now ?? DateTime.now()).millisecondsSinceEpoch;
    try {
      return await db.transaction((txn) async {
        final examId = await txn.insert('exam', <String, Object?>{
          'name': trimmed,
          'course_id': courseId,
          'course_name': courseName,
          // v10 旧列：写空串而不是 null——老库的 class_name 是 NOT NULL
          'class_id': null,
          'class_name': '',
          'full_score': fullScore,
          'exam_date': examDate,
          'created_at': stamp,
          'updated_at': stamp,
        });
        for (final student in students) {
          await txn.insert('exam_score', <String, Object?>{
            'exam_id': examId,
            'student_id': student.id,
            'student_name': student.name,
            'student_no': student.studentNo,
            'score': null,
            'scored_at': null,
            'updated_at': null,
          });
        }
        return examId;
      });
    } catch (error, stack) {
      AppLogger.e('新建考试失败', error: error, stack: stack);
      rethrow;
    }
  }

  /// 保存一个学生的分数（自动保存落点）。
  ///
  /// [score] 传 `null` 表示清掉分数（回到"未评"）。
  Future<void> saveScore({
    required int scoreRowId,
    required int examId,
    required double? score,
    DateTime? now,
  }) async {
    if (score != null && (score < 0 || !score.isFinite)) {
      throw const ValidationException('分数不合法');
    }
    final db = await _database;
    final stamp = (now ?? DateTime.now()).millisecondsSinceEpoch;
    await db.transaction((txn) async {
      await txn.update(
        'exam_score',
        <String, Object?>{
          'score': score,
          'scored_at': score == null ? null : stamp,
          'updated_at': stamp,
        },
        where: 'id = ?',
        whereArgs: <Object?>[scoreRowId],
      );
      await txn.update(
        'exam',
        <String, Object?>{'updated_at': stamp},
        where: 'id = ?',
        whereArgs: <Object?>[examId],
      );
    });
  }

  /// 改考试名称（写错了不用删掉重来）。
  Future<void> renameExam(int id, String name, {DateTime? now}) async {
    final trimmed = name.trim();
    if (trimmed.isEmpty) {
      throw const ValidationException('考试名称不能为空');
    }
    final db = await _database;
    await db.update(
      'exam',
      <String, Object?>{
        'name': trimmed,
        'updated_at': (now ?? DateTime.now()).millisecondsSinceEpoch,
      },
      where: 'id = ?',
      whereArgs: <Object?>[id],
    );
  }

  /// 删除一场考试（`exam_score` 随外键级联删除）。
  Future<void> deleteExam(int id) async {
    final db = await _database;
    await db.delete('exam', where: 'id = ?', whereArgs: <Object?>[id]);
  }
}
