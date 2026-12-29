import 'dart:io';
import 'dart:typed_data';

import 'package:excel/excel.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'package:schedule_plan/core/logging/app_logger.dart';
import 'package:schedule_plan/core/utils/file_naming.dart';
import 'package:schedule_plan/data/models/attendance.dart';
import 'package:schedule_plan/data/models/exam.dart';
import 'package:schedule_plan/data/models/import_log.dart';
import 'package:schedule_plan/data/models/student.dart';
import 'package:schedule_plan/data/services/xlsx_repair.dart';

/// 学生名单文件无法解析。
///
/// 具体原因（不是 xlsx、结构损坏、样式表非法且修复后仍失败……）留在 [cause] 里
/// 供日志排查；给用户看的提示由调用方用自己的文案键渲染，
/// 不要把这条技术信息直接抛给用户。
class ExcelParseException implements Exception {
  const ExcelParseException(this.cause);

  final Object cause;

  @override
  String toString() => 'ExcelParseException($cause)';
}

/// Excel 导入导出（readme 模块三 3.6 / 模块六 6.3）。
class ExcelService {
  ExcelService();

  static const List<String> _nameHeaders = <String>['姓名', '名字', '学生姓名', 'name', 'student'];
  static const List<String> _noHeaders = <String>['学号', '编号', 'studentno', 'no', 'id'];
  static const List<String> _classHeaders = <String>['班级', '班级名称', 'class', 'classname'];
  static const List<String> _genderHeaders = <String>['性别', 'gender', 'sex'];

  /// 学生名单导入模板的列口径（用于「文件格式说明」与示例展示）。
  static const List<String> requiredHeaders = <String>['姓名', '班级'];
  static const List<String> optionalHeaders = <String>['学号', '性别'];

  /// 导出四个 Sheet：每日异常 / 异常明细 / 学生排名 / 出勤率排行。
  ///
  /// 第一张表是**用户规格第 37 轮点名要的形状**：一行一天一课，写清
  /// "这天几个人异常、分别是谁、什么情况"。原来的「班级/状态/人数」
  /// 汇总表（`2026-11-03 数学 缺席 3`）已经被它替换掉 —— 老师要的是名字，
  /// 不是那个 3。
  ///
  /// [dailyRows] 由 [dailyAbnormalRows] 生成（`attendance_ledger.dart`），
  /// 这里只负责画表，不在服务层拼文案。
  ///
  /// 返回生成的文件路径，调用方再交给系统分享面板。
  ///
  /// [fileSubject] 决定文件名开头那个"给谁导的"：统计页传课程名，
  /// 学生档案页传学生名（不传就只留时间和内容，见 [buildExportFileName]）。
  Future<String> exportAttendanceWorkbook({
    required List<Map<String, Object?>> dailyRows,
    required List<Map<String, Object?>> abnormalRows,
    required List<RiskStudent> ranking,
    required String fromDate,
    required String toDate,
    List<Map<String, Object?>> rateRows = const <Map<String, Object?>>[],
    List<Map<String, Object?>> studentRows = const <Map<String, Object?>>[],
    String? formulaNote,
    String? fileSubject,
    String fileKind = '出勤情况',
  }) async {
    final book = Excel.createExcel();
    book.rename(book.getDefaultSheet() ?? 'Sheet1', '每日异常');

    final daily = book['每日异常'];
    daily.appendRow(<CellValue?>[
      TextCellValue('日期'),
      TextCellValue('星期'),
      TextCellValue('课程'),
      TextCellValue('班级'),
      TextCellValue('异常人数'),
      TextCellValue('缺席'),
      TextCellValue('迟到'),
      TextCellValue('早退'),
      TextCellValue('迟到+早退'),
      TextCellValue('请假'),
      TextCellValue('异常学生与情况'),
    ]);
    for (final row in dailyRows) {
      daily.appendRow(<CellValue?>[
        TextCellValue('${row['date'] ?? ''}'),
        TextCellValue('周${row['weekday'] ?? ''}'),
        TextCellValue('${row['course_name'] ?? ''}'),
        TextCellValue('${row['class_name'] ?? ''}'),
        IntCellValue((row['total'] as int?) ?? 0),
        IntCellValue((row['absent'] as int?) ?? 0),
        IntCellValue((row['late'] as int?) ?? 0),
        IntCellValue((row['early_leave'] as int?) ?? 0),
        IntCellValue((row['late_early'] as int?) ?? 0),
        IntCellValue((row['leave'] as int?) ?? 0),
        TextCellValue('${row['students'] ?? ''}'),
      ]);
    }
    if (dailyRows.isEmpty) {
      // 空表也要写一句，别给老师一个"以为导出坏了"的空页
      daily.appendRow(<CellValue?>[
        TextCellValue('$fromDate 至 $toDate 没有异常出勤记录'),
      ]);
    }

    final abnormal = book['异常明细'];
    abnormal.appendRow(<CellValue?>[
      TextCellValue('日期'),
      TextCellValue('学生'),
      TextCellValue('学号'),
      TextCellValue('班级'),
      TextCellValue('课程'),
      TextCellValue('上课时间'),
      TextCellValue('状态'),
      TextCellValue('备注'),
    ]);
    for (final row in abnormalRows) {
      abnormal.appendRow(<CellValue?>[
        TextCellValue('${row['date'] ?? ''}'),
        TextCellValue('${row['student_name'] ?? ''}'),
        TextCellValue('${row['student_no'] ?? ''}'),
        TextCellValue('${row['class_name'] ?? ''}'),
        TextCellValue('${row['course_name'] ?? ''}'),
        TextCellValue('${row['start_time'] ?? ''}-${row['end_time'] ?? ''}'),
        TextCellValue('${row['status'] ?? ''}'),
        TextCellValue('${row['note'] ?? ''}'),
      ]);
    }

    final rank = book['学生排名'];
    rank.appendRow(<CellValue?>[
      TextCellValue('排名'),
      TextCellValue('学生'),
      TextCellValue('学号'),
      TextCellValue('班级ID'),
      TextCellValue('缺勤次数'),
      TextCellValue('迟到次数'),
      TextCellValue('早退次数'),
      TextCellValue('风险分'),
    ]);
    var index = 1;
    for (final item in ranking) {
      rank.appendRow(<CellValue?>[
        IntCellValue(index),
        TextCellValue(item.student.name),
        TextCellValue(item.student.studentNo ?? ''),
        IntCellValue(item.student.classId),
        IntCellValue(item.absentCount),
        IntCellValue(item.lateCount),
        IntCellValue(item.earlyLeaveCount),
        IntCellValue(item.riskScore),
      ]);
      index++;
    }

    // 评价台账（SPEC 3.9）：出勤率排行。首行写口径 —— 这张表会被拿去当
    // 给分依据，得让人一眼知道"出勤率"是怎么来的。
    if (rateRows.isNotEmpty) {
      final sheet = book['出勤率排行'];
      if (formulaNote != null && formulaNote.isNotEmpty) {
        sheet.appendRow(<CellValue?>[TextCellValue('口径：$formulaNote')]);
      }
      sheet.appendRow(<CellValue?>[
        TextCellValue('班级'),
        TextCellValue('学生'),
        TextCellValue('学号'),
        TextCellValue('应上课次'),
        TextCellValue('缺勤'),
        TextCellValue('迟到'),
        TextCellValue('早退'),
        TextCellValue('迟到+早退'),
        TextCellValue('请假'),
        TextCellValue('出勤率'),
      ]);
      for (final row in rateRows) {
        final rate = row['rate'];
        sheet.appendRow(<CellValue?>[
          TextCellValue('${row['class_name'] ?? ''}'),
          TextCellValue('${row['student_name'] ?? ''}'),
          TextCellValue('${row['student_no'] ?? ''}'),
          IntCellValue((row['expected'] as int?) ?? 0),
          IntCellValue((row['absent'] as int?) ?? 0),
          IntCellValue((row['late'] as int?) ?? 0),
          IntCellValue((row['early_leave'] as int?) ?? 0),
          IntCellValue((row['late_early'] as int?) ?? 0),
          IntCellValue((row['leave'] as int?) ?? 0),
          // 没有应上课次时留空，别写成 100%
          TextCellValue(
            rate is double ? '${(rate * 100).toStringAsFixed(1)}%' : '—',
          ),
        ]);
      }
    }

    // 个人流水（SPEC 3.8）：只在从学生档案页导出时才有数据。
    if (studentRows.isNotEmpty) {
      final sheet = book['个人流水'];
      if (formulaNote != null && formulaNote.isNotEmpty) {
        sheet.appendRow(<CellValue?>[TextCellValue('口径：$formulaNote')]);
      }
      sheet.appendRow(<CellValue?>[
        TextCellValue('日期'),
        TextCellValue('星期'),
        TextCellValue('上课时间'),
        TextCellValue('课程'),
        TextCellValue('状态'),
        TextCellValue('备注'),
      ]);
      for (final row in studentRows) {
        sheet.appendRow(<CellValue?>[
          TextCellValue('${row['date'] ?? ''}'),
          TextCellValue('周${row['weekday'] ?? ''}'),
          TextCellValue('${row['time'] ?? ''}'),
          TextCellValue('${row['course_name'] ?? ''}'),
          TextCellValue('${row['status'] ?? ''}'),
          TextCellValue('${row['note'] ?? ''}'),
        ]);
      }
    }

    final bytes = book.encode();
    if (bytes == null) {
      throw const FormatException('Excel 编码失败');
    }
    return _save(
      bytes,
      buildExportFileName(kind: fileKind, subject: fileSubject),
    );
  }

  /// 工具箱「学生追踪」页的导出（用户规格第 33 轮）。
  ///
  /// 两个页签按调用方给的数据出现，**"导出当前的显示状态"**：
  /// - 名单页只传 [studentRows] → 只出「学生追踪」一个页签；
  /// - 详情页只传 [detailRows] → 只出「个人出勤明细」一个页签。
  ///
  /// 和 [exportAttendanceWorkbook] 分开而不是继续加可选参数：那张工作簿固定带
  /// 「考勤汇总 / 异常明细 / 学生排名」三个页签，从追踪页导出时会多出三张空表。
  Future<String> exportTrackWorkbook({
    required String fromDate,
    required String toDate,
    String? courseName,
    String? studentName,
    List<Map<String, Object?>> studentRows = const <Map<String, Object?>>[],
    List<Map<String, Object?>> detailRows = const <Map<String, Object?>>[],
    String? formulaNote,
  }) async {
    final book = Excel.createExcel();
    final firstSheet = studentRows.isNotEmpty ? '学生追踪' : '个人出勤明细';
    book.rename(book.getDefaultSheet() ?? 'Sheet1', firstSheet);
    var used = false;

    if (studentRows.isNotEmpty) {
      used = true;
      final sheet = book['学生追踪'];
      if (formulaNote != null && formulaNote.isNotEmpty) {
        sheet.appendRow(<CellValue?>[TextCellValue('口径：$formulaNote')]);
      }
      sheet.appendRow(<CellValue?>[
        TextCellValue('学生'),
        TextCellValue('学号'),
        TextCellValue('班级'),
        TextCellValue('应上课次'),
        TextCellValue('缺勤'),
        TextCellValue('迟到'),
        TextCellValue('早退'),
        TextCellValue('迟到+早退'),
        TextCellValue('请假'),
        TextCellValue('异常合计'),
        TextCellValue('出勤率'),
      ]);
      for (final row in studentRows) {
        final rate = row['rate'];
        sheet.appendRow(<CellValue?>[
          TextCellValue('${row['student_name'] ?? ''}'),
          TextCellValue('${row['student_no'] ?? ''}'),
          TextCellValue('${row['class_name'] ?? ''}'),
          IntCellValue((row['expected'] as int?) ?? 0),
          IntCellValue((row['absent'] as int?) ?? 0),
          IntCellValue((row['late'] as int?) ?? 0),
          IntCellValue((row['early_leave'] as int?) ?? 0),
          IntCellValue((row['late_early'] as int?) ?? 0),
          IntCellValue((row['leave'] as int?) ?? 0),
          IntCellValue((row['abnormal'] as int?) ?? 0),
          TextCellValue(
            rate is double ? '${(rate * 100).toStringAsFixed(1)}%' : '—',
          ),
        ]);
      }
    }

    if (detailRows.isNotEmpty) {
      used = true;
      final sheet = book['个人出勤明细'];
      final header = <String>[
        if (studentName != null && studentName.isNotEmpty) studentName,
        '$fromDate 至 $toDate',
        if (courseName != null && courseName.isNotEmpty) '课程：$courseName',
        '（含正常出勤；没点名的课次按全勤计，不逐条列出）',
      ].join(' · ');
      sheet.appendRow(<CellValue?>[TextCellValue(header)]);
      sheet.appendRow(<CellValue?>[
        TextCellValue('日期'),
        TextCellValue('星期'),
        TextCellValue('课程'),
        TextCellValue('上课时间'),
        TextCellValue('出勤情况'),
        TextCellValue('备注'),
      ]);
      for (final row in detailRows) {
        sheet.appendRow(<CellValue?>[
          TextCellValue('${row['date'] ?? ''}'),
          TextCellValue('周${row['weekday'] ?? ''}'),
          TextCellValue('${row['course_name'] ?? ''}'),
          TextCellValue('${row['time'] ?? ''}'),
          TextCellValue('${row['status'] ?? ''}'),
          TextCellValue('${row['note'] ?? ''}'),
        ]);
      }
    }

    if (!used) {
      // 一页都没数据时也留一张表，别给用户一个空文件
      final sheet = book['学生追踪'];
      sheet.appendRow(<CellValue?>[TextCellValue('这段时间没有出勤记录')]);
    }

    final bytes = book.encode();
    if (bytes == null) {
      throw const FormatException('Excel 编码失败');
    }
    return _save(
      bytes,
      buildExportFileName(
        // 详情页有学生名（个人流水），名单页只有课程名（整班名单）
        subject: studentName ?? courseName,
        kind: detailRows.isNotEmpty ? '出勤记录' : '学生追踪',
      ),
    );
  }

  /// 考试成绩单导出（用户规格第 38 轮「考试打分」）。
  ///
  /// 一行一个学生，调用方已按分数排好序并给好名次（`rank`，未评为 null）。
  /// 表头两行分别写考试信息与本次统计，后面是明细；未评的学生分数列留空、
  /// 结果列写「未评」，**不写成 0 分**。
  ///
  /// 文件名：`导出时间-课程名 考试名-考试成绩.xlsx`。
  Future<String> exportExamWorkbook({
    required String examName,
    required String courseName,
    required String examDate,
    required double fullScore,
    required List<Map<String, Object?>> rows,
  }) async {
    final bytes = buildExamWorkbookBytes(
      examName: examName,
      courseName: courseName,
      examDate: examDate,
      fullScore: fullScore,
      rows: rows,
    );
    if (bytes == null) {
      throw const FormatException('Excel 编码失败');
    }
    return _save(
      bytes,
      buildExportFileName(
        subject: '$courseName $examName',
        kind: '考试成绩',
      ),
    );
  }

  /// 生成考试成绩工作簿字节（拆出来是为了单测能直接解码核对表内容）。
  List<int>? buildExamWorkbookBytes({
    required String examName,
    required String courseName,
    required String examDate,
    required double fullScore,
    required List<Map<String, Object?>> rows,
  }) {
    final book = Excel.createExcel();
    book.rename(book.getDefaultSheet() ?? 'Sheet1', '考试成绩');
    final sheet = book['考试成绩'];

    final scores = <double>[
      for (final row in rows)
        if (row['score'] is num) (row['score'] as num).toDouble(),
    ];
    final passLine = fullScore * 0.6;
    final passCount = scores
        .where((value) => value >= passLine - 1e-9)
        .length;

    String statLine() {
      if (scores.isEmpty) {
        return '还没有打分';
      }
      var sum = 0.0;
      var highest = scores.first;
      var lowest = scores.first;
      for (final value in scores) {
        sum += value;
        if (value > highest) {
          highest = value;
        }
        if (value < lowest) {
          lowest = value;
        }
      }
      final rate = (passCount / scores.length * 100).toStringAsFixed(1);
      return '已评 ${scores.length}/${rows.length} 人 · '
          '平均分 ${formatExamScore(sum / scores.length)} · '
          '最高 ${formatExamScore(highest)} · '
          '最低 ${formatExamScore(lowest)} · 及格率 $rate%';
    }

    sheet.appendRow(<CellValue?>[
      TextCellValue(
        '$examName · $courseName · $examDate · 满分 ${formatExamScore(fullScore)}',
      ),
    ]);
    sheet.appendRow(<CellValue?>[TextCellValue(statLine())]);
    sheet.appendRow(<CellValue?>[
      TextCellValue('排名'),
      TextCellValue('姓名'),
      TextCellValue('学号'),
      TextCellValue('分数'),
      TextCellValue('满分'),
      TextCellValue('结果'),
    ]);
    for (final row in rows) {
      final raw = row['score'];
      final score = raw is num ? raw.toDouble() : null;
      final rank = row['rank'];
      final result = score == null
          ? '未评'
          : (score >= passLine - 1e-9 ? '及格' : '不及格');
      sheet.appendRow(<CellValue?>[
        rank is int ? IntCellValue(rank) : TextCellValue(''),
        TextCellValue('${row['student_name'] ?? ''}'),
        TextCellValue('${row['student_no'] ?? ''}'),
        score == null ? TextCellValue('') : DoubleCellValue(score),
        DoubleCellValue(fullScore),
        TextCellValue(result),
      ]);
    }
    if (rows.isEmpty) {
      sheet.appendRow(<CellValue?>[TextCellValue('这场考试还没有学生成绩')]);
    }
    return book.encode();
  }

  /// 落盘到 `exports/` 并返回路径（两张工作簿共用）。
  Future<String> _save(List<int> bytes, String fileName) async {
    final directory = await getApplicationDocumentsDirectory();
    final exportDir = Directory(p.join(directory.path, 'exports'));
    if (!exportDir.existsSync()) {
      exportDir.createSync(recursive: true);
    }
    final file = File(p.join(exportDir.path, fileName));
    await file.writeAsBytes(Uint8List.fromList(bytes), flush: true);
    AppLogger.i('Excel 导出成功：${file.path}');
    return file.path;
  }

  /// 解析学生名单文件，自动识别列名（表头关键词模糊匹配）。
  ///
  /// 返回预览行，供用户在导入前核对班级匹配关系。
  ///
  /// 解析失败统一抛 [ExcelParseException]，调用方据此给出本地化提示。
  List<ImportPreviewRow> parseStudentRows(Uint8List bytes) {
    try {
      return _parseStudentRows(bytes);
    } catch (error, stack) {
      AppLogger.e('Excel 解析失败', error: error, stack: stack);
      throw ExcelParseException(error);
    }
  }

  List<ImportPreviewRow> _parseStudentRows(Uint8List bytes) {
    final book = decodeWorkbook(bytes);
    if (book.tables.isEmpty) {
      return const <ImportPreviewRow>[];
    }
    final sheet = book.tables[book.getDefaultSheet() ?? book.tables.keys.first]!;
    final rows = sheet.rows;
    if (rows.isEmpty) {
      return const <ImportPreviewRow>[];
    }
    var nameColumn = -1;
    var noColumn = -1;
    var classColumn = -1;
    var genderColumn = -1;
    var headerRow = 0;

    for (var r = 0; r < rows.length && r < 5; r++) {
      final cells = rows[r];
      for (var c = 0; c < cells.length; c++) {
        final text = _cellText(cells[c]).trim().toLowerCase();
        if (text.isEmpty) {
          continue;
        }
        if (_matchHeader(text, _nameHeaders)) {
          nameColumn = c;
          headerRow = r;
        } else if (_matchHeader(text, _noHeaders)) {
          noColumn = c;
          headerRow = r;
        } else if (_matchHeader(text, _classHeaders)) {
          classColumn = c;
          headerRow = r;
        } else if (_matchHeader(text, _genderHeaders)) {
          genderColumn = c;
          headerRow = r;
        }
      }
      if (nameColumn >= 0) {
        break;
      }
    }
    if (nameColumn < 0) {
      // 找不到姓名列时，退化为取第一列
      nameColumn = 0;
      headerRow = 0;
    }

    final result = <ImportPreviewRow>[];
    for (var r = headerRow + 1; r < rows.length; r++) {
      final cells = rows[r];
      final name = nameColumn < cells.length ? _cellText(cells[nameColumn]).trim() : '';
      if (name.isEmpty) {
        continue;
      }
      final no = noColumn >= 0 && noColumn < cells.length ? _cellText(cells[noColumn]).trim() : '';
      final className =
          classColumn >= 0 && classColumn < cells.length ? _cellText(cells[classColumn]).trim() : '';
      final genderRaw =
          genderColumn >= 0 && genderColumn < cells.length ? _cellText(cells[genderColumn]) : '';
      result.add(
        ImportPreviewRow(
          rowIndex: r + 1,
          name: name,
          studentNo: no.isEmpty ? null : no,
          gender: StudentGender.parse(genderRaw),
          className: className.isEmpty ? null : className,
        ),
      );
    }
    return result;
  }

  /// 打开工作簿：先按原样解析，失败后修一遍样式表再重试。
  ///
  /// 为什么要修：部分 WPS / 老版 Excel / 报表系统导出时，会把内置数字格式
  /// 又写一遍到 `xl/styles.xml` 的 `<numFmts>` 里（例如 `numFmtId="41"`）。
  /// `excel` 4.x 对此**直接抛异常**
  /// （`custom numFmtId starts at 164 but found a value of 41`），
  /// 导致整份名单一个字都读不出来。修复逻辑见 [repairXlsxNumberFormats]。
  ///
  /// 正常文件走不到重试分支，只有踩到这个坑的文件才会多解一次 zip。
  Excel decodeWorkbook(Uint8List bytes) {
    try {
      return Excel.decodeBytes(bytes);
    } catch (error, stack) {
      AppLogger.w('Excel 首次解析失败，尝试修复样式表后重试：$error');
      final repaired = repairXlsxNumberFormats(bytes);
      if (repaired == null) {
        Error.throwWithStackTrace(error, stack);
      }
      return Excel.decodeBytes(repaired);
    }
  }

  bool _matchHeader(String text, List<String> keywords) {
    for (final keyword in keywords) {
      if (text.contains(keyword.toLowerCase())) {
        return true;
      }
    }
    return false;
  }

  String _cellText(Data? data) {
    final value = data?.value;
    if (value == null) {
      return '';
    }
    if (value is TextCellValue) {
      return value.value.toString();
    }
    if (value is IntCellValue) {
      return value.value.toString();
    }
    if (value is DoubleCellValue) {
      return value.value.toString();
    }
    return value.toString();
  }
}
