import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:schedule_plan/core/constants/app_constants.dart';
import 'package:schedule_plan/core/constants/setting_keys.dart';
import 'package:schedule_plan/core/theme/app_colors.dart';
import 'package:schedule_plan/core/theme/app_theme.dart';
import 'package:schedule_plan/core/theme/theme_controller.dart';
import 'package:schedule_plan/core/widgets/pulse_loading.dart';
import 'package:schedule_plan/data/db/schema.dart';
import 'package:schedule_plan/data/models/attendance.dart';
import 'package:schedule_plan/data/models/class_course.dart';
import 'package:schedule_plan/data/models/lesson.dart';
import 'package:schedule_plan/data/models/student.dart';
import 'package:schedule_plan/data/repositories/attendance_repository.dart';
import 'package:schedule_plan/data/repositories/class_repository.dart';
import 'package:schedule_plan/data/repositories/course_repository.dart';
import 'package:schedule_plan/data/repositories/lesson_repository.dart';
import 'package:schedule_plan/data/repositories/settings_repository.dart';
import 'package:schedule_plan/data/repositories/student_repository.dart';
import 'package:schedule_plan/data/repositories/template_repository.dart';
import 'package:schedule_plan/data/services/holiday_service.dart';
import 'package:schedule_plan/features/management/student_list_page.dart';
import 'package:schedule_plan/l10n/generated/app_localizations.dart';

/// 设置 → 学生名单 → 点学生姓名（用户规格第 37 轮）。
///
/// 用户原话：*"我点击某个学生名字，就只能能看出来他的出勤情况，每次课都
/// 显示，异常情况用不同颜色显示，默认显示最近 180 天的记录"*。
///
/// 守三件事：
/// 1. 点姓名进的是**出勤记录页**，不是编辑学生的表单；
/// 2. 默认区间是「最近 180 天」，且三段预设都在页面上，进页面就能改；
/// 3. 每次课都列出来（缺勤和出勤都在同一张时间线上）。
void main() {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfiNoIsolate;

  late Database db;
  late TemplateRepository templates;
  late ClassRepository classes;
  late CourseRepository courses;
  late LessonRepository lessons;
  late StudentRepository students;
  late AttendanceRepository attendance;
  late SettingsRepository settings;
  late int classId;
  late int courseId;
  late int templateId;
  late String lessonDate;
  late DateTime lessonDay;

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
    courses = CourseRepository(database: db);
    lessons = LessonRepository(database: db);
    students = StudentRepository(database: db);
    attendance = AttendanceRepository(database: db);
    settings = SettingsRepository(database: db);

    // 关掉节假日核对，测试只依赖「周末休息」这一条，结果与真实日期无关
    await settings.writeBool(SettingKeys.holidayAwareEnabled, false);

    // 课程排在"七天前那一天"，并回退到工作日：
    // 一是在最近 180 天里，二是出厂作息只有周一~周五的节次，
    // 排到周末会撞「模板中没有对应的节次」。
    final now = DateTime.now();
    var day = DateTime(now.year, now.month, now.day - 7);
    while (day.weekday == DateTime.saturday || day.weekday == DateTime.sunday) {
      day = DateTime(day.year, day.month, day.day - 1);
    }
    lessonDay = day;
    lessonDate =
        '${lessonDay.year}-${lessonDay.month.toString().padLeft(2, '0')}-'
        '${lessonDay.day.toString().padLeft(2, '0')}';

    templateId = await templates.createTemplate('测试作息');
    classId = await classes.createClass(
      ClassInfo(
        name: '高一(1)班',
        grade: '高一',
        color: '#4FA8F5',
        templateId: templateId,
      ),
    );
    courseId = await courses.createCourse(
      Course(name: '数学', teacherName: '王老师', classIds: <int>[classId]),
    );
    final zhangSanId = await students.createStudent(
      Student(name: '张三', studentNo: '07', classId: classId),
    );
    final liSiId = await students.createStudent(
      Student(name: '李四', studentNo: '08', classId: classId),
    );
    final lessonId = await lessons.placeLesson(
      courseId: courseId,
      classId: classId,
      weekday: lessonDay.weekday,
      periodIndex: 1,
    );
    await attendance.mark(
      lesson: LessonWithTime(
        lesson: Lesson(
          id: lessonId,
          courseId: courseId,
          classId: classId,
          teacherId: AppConstants.currentTeacherId,
          weekday: lessonDay.weekday,
          periodIndex: 1,
        ),
        startTime: '08:00',
        endTime: '08:40',
        periodType: 'normal',
        courseName: '数学',
        className: '高一(1)班',
        classColor: '#4FA8F5',
        templateId: templateId,
      ),
      studentId: zhangSanId,
      date: lessonDate,
      status: AttendanceStatus.absent,
    );
    await attendance.mark(
      lesson: LessonWithTime(
        lesson: Lesson(
          id: lessonId,
          courseId: courseId,
          classId: classId,
          teacherId: AppConstants.currentTeacherId,
          weekday: lessonDay.weekday,
          periodIndex: 1,
        ),
        startTime: '08:00',
        endTime: '08:40',
        periodType: 'normal',
        courseName: '数学',
        className: '高一(1)班',
        classColor: '#4FA8F5',
        templateId: templateId,
      ),
      studentId: liSiId,
      date: lessonDate,
      status: AttendanceStatus.present,
    );
  });

  tearDown(() async {
    await db.close();
  });

  void useTallWindow(WidgetTester tester) {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(420, 2400);
    addTearDown(tester.view.reset);
  }

  Future<void> settleWithIo(WidgetTester tester) async {
    for (var i = 0; i < 40; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 60)),
      );
      await tester.pump();
      if (find.byType(PulseLoading).evaluate().isEmpty) {
        break;
      }
    }
    await tester.pump(const Duration(milliseconds: 400));
  }

  Widget host(Widget child) {
    return MultiProvider(
      providers: [
        Provider<ClassRepository>.value(value: classes),
        Provider<LessonRepository>.value(value: lessons),
        Provider<StudentRepository>.value(value: students),
        Provider<AttendanceRepository>.value(value: attendance),
        ChangeNotifierProvider<ThemeController>.value(
          value: ThemeController(settings),
        ),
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

  testWidgets('点学生姓名 → 出勤记录页（不是编辑表单），默认最近 180 天', (tester) async {
    useTallWindow(tester);
    await tester.pumpWidget(
      host(
        StudentListPage(holidayService: HolidayService(settings: settings)),
      ),
    );
    await settleWithIo(tester);

    expect(find.text('张三'), findsOneWidget);

    await tester.tap(find.text('张三'));
    await settleWithIo(tester);

    // 1. 进的是出勤记录页
    expect(find.text('张三 · 出勤记录'), findsOneWidget);
    // 2. 默认区间就是「最近 180 天」，而且进页面后还能自己改
    expect(find.text('最近 180 天'), findsOneWidget);
    expect(find.text('本学期'), findsOneWidget);
    expect(find.text('自定义'), findsOneWidget);
    // 3. 那次缺勤在时间线上，出勤同学的点名也在（每次课都显示）
    expect(find.text('缺勤'), findsOneWidget);
    expect(find.byTooltip('导出出勤明细'), findsOneWidget);
  });

  testWidgets('名单页行尾改回铅笔：编辑学生的入口没被考勤顶掉', (tester) async {
    useTallWindow(tester);
    await tester.pumpWidget(
      host(
        StudentListPage(holidayService: HolidayService(settings: settings)),
      ),
    );
    await settleWithIo(tester);

    expect(find.byTooltip('编辑'), findsWidgets);
  });
}
