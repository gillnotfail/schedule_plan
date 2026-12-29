import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:schedule_plan/core/theme/app_colors.dart';
import 'package:schedule_plan/core/theme/app_theme.dart';
import 'package:schedule_plan/data/db/schema.dart';
import 'package:schedule_plan/data/models/class_course.dart';
import 'package:schedule_plan/data/models/student.dart';
import 'package:schedule_plan/data/repositories/class_repository.dart';
import 'package:schedule_plan/data/repositories/course_repository.dart';
import 'package:schedule_plan/data/repositories/exam_repository.dart';
import 'package:schedule_plan/data/repositories/student_repository.dart';
import 'package:schedule_plan/data/repositories/template_repository.dart';
import 'package:schedule_plan/features/exam/exam_detail_page.dart';
import 'package:schedule_plan/features/exam/exam_list_page.dart';
import 'package:schedule_plan/features/exam/exam_scoring_page.dart';
import 'package:schedule_plan/l10n/generated/app_localizations.dart';

/// 考试打分（用户规格第 38 轮）交互护栏。
///
/// 用户流程：工具页 → 考试打分 → 选课程 → 自动跳出这门课的学生名单 → 确认 →
/// 规定满分 → 一个一个打分（每完成一个自动保存）→ 完成后提示导出。
///
/// 守四件事：
/// 1. 整条主流程能走通，每个学生打完就落库（不是最后才统一保存）；
/// 2. 分数不合法时停在原地提示，不跳人也不写库；
/// 3. 成绩单按名次排、均分正确，点某一行能跳回那个学生改分；
/// 4. 改完分不点「下一人」直接返回，也会把合法输入顺手保存（但不误清空）。
void main() {
  sqfliteFfiInit();
  // 同 isolate 版：widget 测试推假时钟，隔离版会让 sqflite 的锁超时
  databaseFactory = databaseFactoryFfiNoIsolate;

  late Database db;
  late TemplateRepository templates;
  late ClassRepository classes;
  late StudentRepository students;
  late CourseRepository courses;
  late ExamRepository exams;
  late int classId;
  late int courseId;

  setUp(() async {
    db = await databaseFactory.openDatabase(
      inMemoryDatabasePath,
      options: OpenDatabaseOptions(
        version: DatabaseSchema.version,
        singleInstance: false,
        onConfigure: (db) => db.execute('PRAGMA foreign_keys = ON'),
        onCreate: (db, _) => DatabaseSchema.createAll(db),
      ),
    );
    templates = TemplateRepository(database: db);
    classes = ClassRepository(database: db);
    students = StudentRepository(database: db);
    courses = CourseRepository(database: db);
    exams = ExamRepository(database: db);
    final templateId = await templates.createTemplate('测试作息');
    classId = await classes.createClass(
      ClassInfo(
        name: '高一(1)班',
        grade: '高一',
        color: '#4FA8F5',
        templateId: templateId,
      ),
    );
    // 拼音顺序：安一 < 白二 < 陈三，打分顺序应当是这个
    await students.createStudent(
      Student(name: '安一', studentNo: '01', classId: classId),
    );
    await students.createStudent(
      Student(name: '白二', studentNo: '02', classId: classId),
    );
    await students.createStudent(
      Student(name: '陈三', studentNo: '03', classId: classId),
    );
    // 考试按课程给分：名单来自这门课挂的班级（这里就挂了一个班）
    courseId = await courses.createCourse(
      Course(name: '高一数学', teacherName: '王老师', classIds: <int>[classId]),
    );
  });

  tearDown(() async {
    await db.close();
  });

  void useTallWindow(WidgetTester tester) {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(420, 2000);
    addTearDown(tester.view.reset);
  }

  /// 数据库操作在真实异步里跑，绕开 widget 测试的假时钟。
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 24; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 15)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
    await tester.pump(const Duration(milliseconds: 400));
  }

  Widget host(Widget child) {
    return MultiProvider(
      providers: <Provider<Object>>[
        Provider<ClassRepository>.value(value: classes),
        Provider<StudentRepository>.value(value: students),
        Provider<CourseRepository>.value(value: courses),
        Provider<ExamRepository>.value(value: exams),
      ],
      child: MaterialApp(
        theme: AppTheme.build(AppColorTokens.of(AppThemeKind.mint)),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        locale: const Locale('zh'),
        home: child,
      ),
    );
  }

  testWidgets('主流程：选课 → 确认名单 → 逐个打分自动保存 → 完成进成绩单', (
    tester,
  ) async {
    useTallWindow(tester);
    await tester.pumpWidget(host(const ExamListPage()));
    await settle(tester);

    // 空态 + 新建按钮
    expect(find.text('还没有考试记录'), findsOneWidget);
    expect(find.text('新建考试'), findsOneWidget);

    await tester.tap(find.text('新建考试'));
    await settle(tester);

    // 选课程弹层：课程名 + 「老师 · 实际人数」
    expect(find.text('选择课程'), findsOneWidget);
    expect(find.textContaining('3 人'), findsOneWidget);
    await tester.tap(find.text('高一数学'));
    await settle(tester);

    // 核对名单（这门课挂的班里的 3 个学生）+ 满分默认 100
    expect(find.text('名单（3 人）'), findsOneWidget);
    expect(find.text('高一数学'), findsOneWidget);
    expect(find.text('安一'), findsOneWidget);
    expect(find.text('白二'), findsOneWidget);
    expect(find.text('陈三'), findsOneWidget);
    expect(find.text('满分'), findsOneWidget);
    expect(find.text('确认名单，开始打分'), findsOneWidget);

    await tester.tap(find.text('确认名单，开始打分'));
    await settle(tester);

    // 第 1 个学生：安一
    expect(find.text('第 1 / 3 人'), findsOneWidget);
    expect(find.text('安一'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '95');
    await tester.pump();
    await tester.tap(find.text('下一人'));
    await settle(tester);

    // 打完一个就已经落库（自动保存），不用等整班完成
    final afterFirst = (await tester.runAsync(
      () => db.query('exam_score', orderBy: 'id ASC'),
    ))!;
    expect(afterFirst[0]['student_name'], '安一');
    expect(afterFirst[0]['score'], 95);
    expect(afterFirst[1]['score'], isNull);

    // 第 2 个学生：白二
    expect(find.text('第 2 / 3 人'), findsOneWidget);
    expect(find.text('白二'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '88');
    await tester.pump();
    await tester.tap(find.text('下一人'));
    await settle(tester);

    // 第 3 个学生：陈三，最后一人按钮变「完成」
    expect(find.text('第 3 / 3 人'), findsOneWidget);
    expect(find.text('完成'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '52');
    await tester.pump();
    await tester.tap(find.text('完成'));
    await settle(tester);

    // 成绩单：完成横幅 + 均分 + 按名次排列
    expect(find.text('全部 3 人已打分，成绩已自动保存'), findsOneWidget);
    expect(find.text('平均分'), findsOneWidget);
    expect(find.text('78.33'), findsOneWidget, reason: '(95 + 88 + 52) / 3');
    expect(find.text('导出成绩单'), findsOneWidget);

    final examRows = (await tester.runAsync(() => db.query('exam')))!;
    expect(examRows.length, 1);
    expect(examRows.single['course_id'], courseId);
    expect(examRows.single['course_name'], '高一数学');
    expect(examRows.single['class_name'], '', reason: '不再按班级建考试');
    expect(examRows.single['full_score'], 100.0);

    final scoreRows = (await tester.runAsync(
      () => db.query('exam_score', orderBy: 'id ASC'),
    ))!;
    expect(
      scoreRows.map((row) => row['score']).toList(),
      <Object?>[95.0, 88.0, 52.0],
    );
  });

  testWidgets('分数不合法：原地提示、不跳人、不写库', (tester) async {
    useTallWindow(tester);
    final examId = await exams.createExam(
      name: '单元测验',
      courseId: courseId,
      courseName: '高一数学',
      fullScore: 100,
      examDate: '2026-11-10',
      students: await students.listByClass(classId),
    );
    await tester.pumpWidget(host(ExamScoringPage(examId: examId)));
    await settle(tester);
    expect(find.text('第 1 / 3 人'), findsOneWidget);

    await tester.enterText(find.byType(TextField), '120');
    await tester.pump();
    await tester.tap(find.text('下一人'));
    await settle(tester);

    // 仍停在第一个学生，并提示范围
    expect(find.text('第 1 / 3 人'), findsOneWidget);
    expect(find.text('分数要在 0 到 100 之间'), findsOneWidget);
    final rows = (await tester.runAsync(
      () => db.query('exam_score', orderBy: 'id ASC'),
    ))!;
    expect(rows.first['score'], isNull);
    expect(rows[1]['score'], isNull);

    // 等提示条（2 秒）自己收回去再操作下面的按钮
    await tester.pump(const Duration(seconds: 3));
    await settle(tester);

    // 改成合法分数后正常前进
    await tester.enterText(find.byType(TextField), '95');
    await tester.pump();
    await tester.tap(find.text('下一人'));
    await settle(tester);
    expect(find.text('第 2 / 3 人'), findsOneWidget);
  });

  testWidgets('成绩单点某行跳回那个学生改分；不点下一人直接返回也会保存', (tester) async {
    useTallWindow(tester);
    final roster = await students.listByClass(classId);
    final examId = await exams.createExam(
      name: '期中考试',
      courseId: courseId,
      courseName: '高一数学',
      fullScore: 100,
      examDate: '2026-11-10',
      students: roster,
    );
    final initial = await exams.scoresOf(examId);
    await exams.saveScore(scoreRowId: initial[0].id!, examId: examId, score: 90);
    await exams.saveScore(scoreRowId: initial[1].id!, examId: examId, score: 40);

    await tester.pumpWidget(host(ExamDetailPage(examId: examId)));
    await settle(tester);

    // 均分 (90 + 40) / 2 = 65；名次：安一 90 第 1，白二 40 第 2，陈三 未评
    // 注意 90 / 40 同时也是「最高分 / 最低分」两个统计数字，所以用 findsWidgets
    expect(find.text('65'), findsOneWidget);
    expect(find.text('90'), findsWidgets);
    expect(find.text('40'), findsWidgets);
    expect(find.text('未评'), findsOneWidget);
    expect(find.text('继续打分'), findsOneWidget);

    // 点「白二」→ 进打分页且直接落在第 2 个
    await tester.tap(find.text('白二'));
    await settle(tester);
    expect(find.text('第 2 / 3 人'), findsOneWidget);
    expect(find.text('白二'), findsWidgets);

    // 改成 77，不点按钮直接返回：也会把合法输入存下
    await tester.enterText(find.byType(TextField), '77');
    await tester.pump();
    await tester.tap(find.byType(BackButton));
    await settle(tester);

    // 回到成绩单：均分 (90 + 77) / 2 = 83.5
    expect(find.text('83.5'), findsOneWidget);
    final rows = (await tester.runAsync(
      () => db.query('exam_score', orderBy: 'id ASC'),
    ))!;
    expect(rows[1]['score'], 77.0);
  });
}
