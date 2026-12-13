import 'package:flutter_test/flutter_test.dart';

import 'package:schedule_plan/data/models/attendance.dart';
import 'package:schedule_plan/data/models/attendance_ledger.dart';
import 'package:schedule_plan/features/statistics/attendance_ledger.dart';

/// 「每日异常」导出（用户规格第 37 轮）：
/// 要的是"哪一天几个人异常、分别是谁、什么情况"，不是"某天缺席 3 人"。
void main() {
  AttendanceLedgerRow row({
    required String date,
    required String name,
    required AttendanceStatus status,
    int studentId = 1,
    String course = '数学',
    int courseId = 10,
    String className = '高一(1)班',
    int classId = 1,
    String? startTime = '08:00',
    String? note,
  }) {
    return AttendanceLedgerRow(
      date: date,
      studentId: studentId,
      studentName: name,
      className: className,
      classId: classId,
      courseName: course,
      courseId: courseId,
      status: status,
      startTime: startTime,
      note: note,
    );
  }

  group('groupDailyAbnormal', () {
    test('出勤行不进表（全勤的日子不该出现在"异常"里）', () {
      final buckets = groupDailyAbnormal(<AttendanceLedgerRow>[
        row(date: '2026-11-03', name: '张三', status: AttendanceStatus.present),
        row(
          date: '2026-11-03',
          name: '李四',
          studentId: 2,
          status: AttendanceStatus.absent,
        ),
      ]);
      expect(buckets, hasLength(1));
      expect(buckets.first.total, 1);
      expect(buckets.first.rows.first.studentName, '李四');
    });

    test('同一天同一节课的两个人合成一个桶', () {
      final buckets = groupDailyAbnormal(<AttendanceLedgerRow>[
        row(date: '2026-11-03', name: '张三', status: AttendanceStatus.absent),
        row(
          date: '2026-11-03',
          name: '李四',
          studentId: 2,
          status: AttendanceStatus.late,
        ),
      ]);
      expect(buckets, hasLength(1));
      expect(buckets.first.total, 2);
      expect(buckets.first.absent, 1);
      expect(buckets.first.late, 1);
    });

    test('同一天两门课是两个桶（别把数学和语文算成一起）', () {
      final buckets = groupDailyAbnormal(<AttendanceLedgerRow>[
        row(date: '2026-11-03', name: '张三', status: AttendanceStatus.absent),
        row(
          date: '2026-11-03',
          name: '张三',
          status: AttendanceStatus.late,
          course: '语文',
          courseId: 11,
          startTime: '10:00',
        ),
      ]);
      expect(buckets, hasLength(2));
    });

    test('日期倒序，同一天按上课时间正序', () {
      final buckets = groupDailyAbnormal(<AttendanceLedgerRow>[
        row(date: '2026-11-02', name: '张三', status: AttendanceStatus.absent),
        row(
          date: '2026-11-05',
          name: '李四',
          studentId: 2,
          status: AttendanceStatus.absent,
        ),
        row(
          date: '2026-11-05',
          name: '王五',
          studentId: 3,
          status: AttendanceStatus.late,
          course: '语文',
          courseId: 11,
          startTime: '10:00',
        ),
      ]);
      expect(
        buckets.map((bucket) => '${bucket.date}|${bucket.courseName}').toList(),
        <String>['2026-11-05|数学', '2026-11-05|语文', '2026-11-02|数学'],
      );
    });

    test('「迟到+早退」只算一个异常，迟到/早退各计 0（互斥口径）', () {
      final buckets = groupDailyAbnormal(<AttendanceLedgerRow>[
        row(
          date: '2026-11-03',
          name: '张三',
          status: AttendanceStatus.lateAndEarly,
        ),
      ]);
      final bucket = buckets.single;
      expect(bucket.total, 1);
      expect(bucket.lateAndEarly, 1);
      expect(bucket.late, 0);
      expect(bucket.earlyLeave, 0);
    });

    test('长期状态与未标记不进口径（它们不是"异常"）', () {
      final buckets = groupDailyAbnormal(<AttendanceLedgerRow>[
        row(
          date: '2026-11-03',
          name: '张三',
          status: AttendanceStatus.suspended,
        ),
        row(
          date: '2026-11-03',
          name: '李四',
          studentId: 2,
          status: AttendanceStatus.exempt,
        ),
        row(
          date: '2026-11-03',
          name: '王五',
          studentId: 3,
          status: AttendanceStatus.unmarked,
        ),
      ]);
      expect(buckets, isEmpty);
    });
  });

  group('dailyAbnormalRows', () {
    String label(AttendanceStatus status) => switch (status) {
          AttendanceStatus.absent => '缺席',
          AttendanceStatus.late => '迟到',
          AttendanceStatus.earlyLeave => '早退',
          AttendanceStatus.lateAndEarly => '迟到+早退',
          AttendanceStatus.leave => '请假',
          _ => '出勤',
        };

    test('名单串写清"谁（什么情况）"，备注跟在状态后面', () {
      final buckets = groupDailyAbnormal(<AttendanceLedgerRow>[
        row(date: '2026-11-03', name: '张三', status: AttendanceStatus.absent),
        row(
          date: '2026-11-03',
          name: '李四',
          studentId: 2,
          status: AttendanceStatus.late,
          note: '堵车',
        ),
        row(
          date: '2026-11-03',
          name: '王五',
          studentId: 3,
          status: AttendanceStatus.leave,
        ),
      ]);
      final rows = dailyAbnormalRows(buckets, statusLabel: label);
      expect(rows, hasLength(1));
      final row0 = rows.single;
      expect(row0['date'], '2026-11-03');
      expect(row0['weekday'], '二');
      expect(row0['course_name'], '数学');
      expect(row0['class_name'], '高一(1)班');
      expect(row0['total'], 3);
      expect(row0['absent'], 1);
      expect(row0['late'], 1);
      expect(row0['leave'], 1);
      expect(row0['students'], '张三（缺席）、李四（迟到，堵车）、王五（请假）');
    });

    test('备注为空时不留半截括号', () {
      final buckets = groupDailyAbnormal(<AttendanceLedgerRow>[
        row(date: '2026-11-03', name: '张三', status: AttendanceStatus.absent),
      ]);
      final rows = dailyAbnormalRows(buckets, statusLabel: label);
      expect(rows.single['students'], '张三（缺席）');
    });
  });
}
