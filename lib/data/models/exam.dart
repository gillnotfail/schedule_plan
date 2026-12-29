/// 考试打分（用户规格第 38 轮）：一场考试 + 每名学生的分数。
///
/// 口径：
/// - **空分数 ≠ 0 分**：`score == null` 表示"还没打分"，统计与导出都要
///   和真的考了 0 分分开看（未评不计入平均分，也不拉低及格率）；
/// - 学生姓名/学号在 `exam_score` 里留快照，但查询时若学生还在，
///   以学生表的当前姓名为准（改名后成绩单跟着改，删除学生后快照兜底）。
library;

/// 一场考试（某门课、某次、满分多少）。
///
/// **按课程给分**（v11 起）：`courseId` / `courseName` 指向课程，名单是
/// 该课程挂载的全部班级的学生并集（与「去点名」同口径）。
/// v10 的老考试是按班级建的，只有 `class_name`：读不到课程名时回落到它，
/// 历史成绩单照样能看。
class Exam {
  const Exam({
    this.id,
    required this.name,
    this.courseId,
    required this.courseName,
    required this.fullScore,
    required this.examDate,
    this.createdAt,
    this.updatedAt,
  });

  final int? id;
  final String name;

  /// 课程被删除后置空，历史成绩单靠 [courseName] 快照仍可读。
  final int? courseId;
  final String courseName;

  /// 满分（如 100 / 120 / 150）。
  final double fullScore;

  /// 考试日期，`YYYY-MM-DD`。
  final String examDate;

  final int? createdAt;
  final int? updatedAt;

  Exam copyWith({
    int? id,
    String? name,
    int? courseId,
    String? courseName,
    double? fullScore,
    String? examDate,
    int? createdAt,
    int? updatedAt,
    bool clearCourseId = false,
  }) {
    return Exam(
      id: id ?? this.id,
      name: name ?? this.name,
      courseId: clearCourseId ? null : (courseId ?? this.courseId),
      courseName: courseName ?? this.courseName,
      fullScore: fullScore ?? this.fullScore,
      examDate: examDate ?? this.examDate,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  Map<String, Object?> toMap() => <String, Object?>{
    if (id != null) 'id': id,
    'name': name,
    // v10 旧列：新考试写空串（老库的 class_name 是 NOT NULL，不能写 null）
    'class_id': null,
    'class_name': '',
    'course_id': courseId,
    'course_name': courseName,
    'full_score': fullScore,
    'exam_date': examDate,
    'created_at': createdAt,
    'updated_at': updatedAt,
  };

  static Exam fromMap(Map<String, Object?> map) {
    final courseName = (map['course_name'] as String?) ?? '';
    final legacyName = (map['class_name'] as String?) ?? '';
    return Exam(
      id: map['id'] as int?,
      name: map['name'] as String,
      courseId: map['course_id'] as int?,
      courseName: courseName.isNotEmpty ? courseName : legacyName,
      fullScore: ((map['full_score'] as num?) ?? 100).toDouble(),
      examDate: (map['exam_date'] as String?) ?? '',
      createdAt: map['created_at'] as int?,
      updatedAt: map['updated_at'] as int?,
    );
  }
}

/// 一名学生在一场考试里的分数。
class ExamScore {
  const ExamScore({
    this.id,
    required this.examId,
    this.studentId,
    required this.studentName,
    this.studentNo,
    this.score,
    this.scoredAt,
    this.updatedAt,
  });

  final int? id;
  final int examId;

  /// 学生被删除后置空，历史分数靠 [studentName] 快照留下。
  final int? studentId;
  final String studentName;
  final String? studentNo;

  /// 空 = 还没打分（不是 0 分）。
  final double? score;
  final int? scoredAt;
  final int? updatedAt;

  bool get isScored => score != null;

  /// 是否及格：按满分的 60% 算。
  bool isPass(double fullScore) {
    final value = score;
    if (value == null) {
      return false;
    }
    return value >= fullScore * 0.6 - 1e-9;
  }

  ExamScore copyWith({
    double? score,
    bool clearScore = false,
    int? scoredAt,
    int? updatedAt,
  }) {
    return ExamScore(
      id: id,
      examId: examId,
      studentId: studentId,
      studentName: studentName,
      studentNo: studentNo,
      score: clearScore ? null : (score ?? this.score),
      scoredAt: scoredAt ?? this.scoredAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  static ExamScore fromMap(Map<String, Object?> map) => ExamScore(
    id: map['id'] as int?,
    examId: map['exam_id'] as int,
    studentId: map['student_id'] as int?,
    studentName: (map['student_name'] as String?) ?? '',
    studentNo: map['student_no'] as String?,
    score: (map['score'] as num?)?.toDouble(),
    scoredAt: map['scored_at'] as int?,
    updatedAt: map['updated_at'] as int?,
  );
}

/// 列表页用：一场考试 + 当前打分进度与均分。
class ExamSummary {
  const ExamSummary({
    required this.exam,
    required this.total,
    required this.scored,
    required this.average,
  });

  final Exam exam;
  final int total;
  final int scored;
  final double? average;

  int get unscored => total - scored;
  bool get isComplete => total > 0 && scored == total;
}

/// 成绩单统计（及格线 = 满分的 60%，未评不计入平均/最高/最低/及格率）。
class ExamStats {
  const ExamStats({
    required this.total,
    required this.scored,
    required this.average,
    required this.highest,
    required this.lowest,
    required this.passCount,
    required this.passRate,
  });

  final int total;
  final int scored;
  final double? average;
  final double? highest;
  final double? lowest;
  final int passCount;
  final double? passRate;

  int get unscored => total - scored;
  bool get isComplete => total > 0 && scored == total;
  bool get hasScores => scored > 0;

  factory ExamStats.from(Iterable<ExamScore> scores, {required double fullScore}) {
    final list = scores.toList(growable: false);
    final values = <double>[
      for (final row in list)
        if (row.score != null) row.score!,
    ];
    if (values.isEmpty) {
      return ExamStats(
        total: list.length,
        scored: 0,
        average: null,
        highest: null,
        lowest: null,
        passCount: 0,
        passRate: null,
      );
    }
    final passLine = fullScore * 0.6;
    var sum = 0.0;
    var passCount = 0;
    var highest = values.first;
    var lowest = values.first;
    for (final value in values) {
      sum += value;
      if (value >= passLine - 1e-9) {
        passCount++;
      }
      if (value > highest) {
        highest = value;
      }
      if (value < lowest) {
        lowest = value;
      }
    }
    return ExamStats(
      total: list.length,
      scored: values.length,
      average: sum / values.length,
      highest: highest,
      lowest: lowest,
      passCount: passCount,
      passRate: passCount / values.length,
    );
  }
}

/// 成绩单顺序：有分数的按分数从高到低，同分保持名单原顺序；未评的排在最后。
List<ExamScore> sortExamScoresByRank(Iterable<ExamScore> scores) {
  final indexed = scores.toList().asMap().entries.toList();
  indexed.sort((a, b) {
    final first = a.value.score;
    final second = b.value.score;
    if (first == null && second == null) {
      return a.key.compareTo(b.key);
    }
    if (first == null) {
      return 1;
    }
    if (second == null) {
      return -1;
    }
    final byScore = second.compareTo(first);
    if (byScore != 0) {
      return byScore;
    }
    return a.key.compareTo(b.key);
  });
  return <ExamScore>[for (final entry in indexed) entry.value];
}

/// 与 [sortExamScoresByRank] 配套的名次：同分并列，下一名跳号（1、2、2、4）；
/// 未评为 null。下标与传入顺序一一对应。
List<int?> rankExamScores(List<ExamScore> sortedByRank) {
  final result = List<int?>.filled(sortedByRank.length, null);
  int? previousRank;
  double? previousScore;
  for (var i = 0; i < sortedByRank.length; i++) {
    final value = sortedByRank[i].score;
    if (value == null) {
      continue;
    }
    if (previousScore != null && value == previousScore) {
      result[i] = previousRank;
      continue;
    }
    final rank = i + 1;
    result[i] = rank;
    previousRank = rank;
    previousScore = value;
  }
  return result;
}

/// 把输入框里的文本（含中文全角数字/小数点）归一化。
String _normalizeScoreText(String raw) {
  final buffer = StringBuffer();
  for (final rune in raw.runes) {
    if (rune >= 0xFF10 && rune <= 0xFF19) {
      // 全角 ０-９ → 半角
      buffer.writeCharCode(0x30 + (rune - 0xFF10));
    } else if (rune == 0x3002 || rune == 0xFF0E || rune == 0xFF0C) {
      // 。／．／， 都当小数点
      buffer.write('.');
    } else if (rune == 0xFF0D) {
      buffer.write('-');
    } else {
      buffer.writeCharCode(rune);
    }
  }
  return buffer.toString();
}

/// 输入框文本 → 分数，不合法返回 null（空白同样返回 null，用 [isBlankScoreInput] 区分）。
///
/// - 允许全角数字与全角小数点（中文输入法下很常见）；
/// - 必须在 `0 ~ fullScore` 之间（含两端，0 分是合法分数）；
/// - 最多保留两位小数，抹掉浮点尾巴。
double? parseExamScore(String raw, {required double fullScore}) {
  final normalized = _normalizeScoreText(raw).trim();
  if (normalized.isEmpty) {
    return null;
  }
  final value = double.tryParse(normalized);
  if (value == null || !value.isFinite) {
    return null;
  }
  if (value < 0 || value > fullScore) {
    return null;
  }
  final rounded = (value * 100).round() / 100;
  return rounded > fullScore ? fullScore : rounded;
}

/// 输入框是不是空的（空 = 暂不打分 / 清除已保存的分数）。
bool isBlankScoreInput(String raw) => raw.trim().isEmpty;

/// 分数显示：整数不带 `.0`，小数最多两位，空分数显示 `—`。
String formatExamScore(double? score) {
  if (score == null) {
    return '—';
  }
  var text = score.toStringAsFixed(2);
  text = text.replaceFirst(RegExp(r'0+$'), '');
  text = text.replaceFirst(RegExp(r'\.$'), '');
  return text;
}

/// 百分比显示：`85.0%`；没有数据时给 `—`。
String formatExamRate(double? rate) {
  if (rate == null) {
    return '—';
  }
  return '${(rate * 100).toStringAsFixed(1)}%';
}
