import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import 'package:schedule_plan/core/constants/app_constants.dart';
import 'package:schedule_plan/core/l10n/l10n_extensions.dart';
import 'package:schedule_plan/core/logging/app_logger.dart';
import 'package:schedule_plan/core/theme/app_colors.dart';
import 'package:schedule_plan/core/theme/app_page_route.dart';
import 'package:schedule_plan/core/utils/color_utils.dart';
import 'package:schedule_plan/core/widgets/app_card.dart';
import 'package:schedule_plan/core/widgets/app_snackbar.dart';
import 'package:schedule_plan/core/widgets/pulse_loading.dart';
import 'package:schedule_plan/data/models/class_course.dart';
import 'package:schedule_plan/data/models/exam.dart';
import 'package:schedule_plan/data/repositories/course_repository.dart';
import 'package:schedule_plan/data/repositories/exam_repository.dart';
import 'package:schedule_plan/features/exam/exam_detail_page.dart';
import 'package:schedule_plan/features/exam/exam_setup_page.dart';
import 'package:schedule_plan/l10n/generated/app_localizations.dart';

/// 工具箱「考试打分」入口（用户规格第 38 轮）。
///
/// 这一页只干两件事：
/// 1. **历史考试随时调出来看**——每场考试一张卡，写着课程、日期、满分、
///    已评进度与平均分，点进去就是成绩单（可以继续打分、改分、导出）；
/// 2. **新建考试**——先选**课程**（名单 = 这门课挂载的全部班级的学生并集，
///    与「去点名」同口径），再进 [ExamSetupPage] 核对名单、定满分，
///    然后一个一个学生往下打分。
class ExamListPage extends StatefulWidget {
  const ExamListPage({super.key});

  @override
  State<ExamListPage> createState() => _ExamListPageState();
}

class _ExamListPageState extends State<ExamListPage> {
  late Future<List<ExamSummary>> _future;

  @override
  void initState() {
    super.initState();
    _future = _load();
  }

  Future<List<ExamSummary>> _load() async {
    final repo = context.read<ExamRepository>();
    return repo.listSummaries();
  }

  void _reload() {
    setState(() {
      _future = _load();
    });
  }

  Future<void> _refresh() async {
    final data = await _load();
    if (!mounted) {
      return;
    }
    setState(() {
      _future = Future<List<ExamSummary>>.value(data);
    });
  }

  /// 新建考试第一步：选**课程**（顺手把每门课的学生人数算出来）。
  ///
  /// 人数按课程挂载的班级汇总（`studentCountByCourse`），不是只看主班级：
  /// 合班课的名单是多个班学生的并集，与「去点名」同一个口径。
  Future<void> _startNewExam() async {
    final l10n = context.l10n;
    final courseRepo = context.read<CourseRepository>();
    List<Course> courses;
    Map<int, int> counts;
    try {
      courses = await courseRepo.listCourses();
      counts = await courseRepo.studentCountByCourse();
    } catch (error, stack) {
      AppLogger.e('加载课程列表失败', error: error, stack: stack);
      if (!mounted) {
        return;
      }
      showAppSnackBar(context, l10n.operationFailed('$error'));
      return;
    }
    if (!mounted) {
      return;
    }
    if (courses.isEmpty) {
      showAppSnackBar(context, l10n.examPickClassEmpty, long: true);
      return;
    }
    final picked = await showModalBottomSheet<Course>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (sheetContext) => _CoursePickerSheet(
        courses: courses,
        counts: counts,
      ),
    );
    if (picked == null || !mounted) {
      return;
    }
    await pushAppPage<void>(context, ExamSetupPage(course: picked));
    if (mounted) {
      _reload();
    }
  }

  Future<void> _openDetail(Exam exam) async {
    final id = exam.id;
    if (id == null) {
      return;
    }
    await pushAppPage<void>(context, ExamDetailPage(examId: id));
    if (mounted) {
      _reload();
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return Scaffold(
      appBar: AppBar(title: Text(l10n.examTitle)),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _startNewExam,
        icon: const Icon(Icons.add_rounded),
        label: Text(l10n.examNew),
      ),
      body: FutureBuilder<List<ExamSummary>>(
        future: _future,
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting &&
              !snapshot.hasData) {
            return PulseLoading(message: l10n.loading);
          }
          final summaries = snapshot.data ?? const <ExamSummary>[];
          if (summaries.isEmpty) {
            return _buildEmpty(l10n);
          }
          return RefreshIndicator(
            onRefresh: _refresh,
            child: ListView.builder(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(
                AppConstants.spaceL,
                AppConstants.spaceM,
                AppConstants.spaceL,
                AppConstants.spaceL * 5,
              ),
              itemCount: summaries.length,
              itemBuilder: (context, index) => _buildExamCard(summaries[index]),
            ),
          );
        },
      ),
    );
  }

  Widget _buildEmpty(AppLocalizations l10n) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.all(AppConstants.spaceL),
      children: <Widget>[
        const SizedBox(height: AppConstants.spaceXl * 2),
        Icon(
          Icons.assignment_outlined,
          size: 40,
          color: scheme.outline,
        ),
        const SizedBox(height: AppConstants.spaceM),
        Text(
          l10n.examEmptyTitle,
          textAlign: TextAlign.center,
          style: theme.textTheme.titleMedium?.copyWith(
            fontWeight: FontWeight.w800,
          ),
        ),
        const SizedBox(height: AppConstants.spaceS),
        Text(
          l10n.examEmptyBody,
          textAlign: TextAlign.center,
          style: theme.textTheme.bodySmall?.copyWith(
            color: scheme.onSurfaceVariant,
            height: 1.5,
          ),
        ),
      ],
    );
  }

  Widget _buildExamCard(ExamSummary summary) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final exam = summary.exam;
    const tone = ToolCardTone.amber;
    final isDark = theme.brightness == Brightness.dark;
    final accent = isDark ? tone.light : tone.deep;
    return Padding(
      padding: const EdgeInsets.only(bottom: AppConstants.spaceM),
      child: AppCard(
        onTap: () => _openDetail(exam),
        padding: const EdgeInsets.all(AppConstants.spaceM),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Container(
              width: 44,
              height: 44,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: tone.light.withValues(alpha: isDark ? 0.24 : 0.14),
                borderRadius: AppRadii.tileAll,
              ),
              child: Icon(Icons.assignment_outlined, size: 22, color: accent),
            ),
            const SizedBox(width: AppConstants.spaceM),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    exam.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '${exam.courseName} · ${exam.examDate}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: AppConstants.spaceS),
                  Wrap(
                    spacing: AppConstants.spaceS,
                    runSpacing: 4,
                    children: <Widget>[
                      _Pill(
                        text: l10n.examListFullScore(
                          formatExamScore(exam.fullScore),
                        ),
                      ),
                      _Pill(
                        text: summary.scored > 0
                            ? l10n.examListProgress(
                                summary.scored,
                                summary.total,
                              )
                            : l10n.examListNotStarted,
                        highlight: summary.isComplete,
                      ),
                      if (summary.average != null)
                        _Pill(
                          text: l10n.examListAverage(
                            formatExamScore(summary.average),
                          ),
                          highlight: true,
                        ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(width: AppConstants.spaceS),
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Icon(
                Icons.chevron_right_rounded,
                color: scheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 列表卡上的小胶囊：满分 / 进度 / 均分。
class _Pill extends StatelessWidget {
  const _Pill({required this.text, this.highlight = false});

  final String text;
  final bool highlight;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: AppConstants.spaceS,
        vertical: 3,
      ),
      decoration: BoxDecoration(
        color: highlight
            ? scheme.primaryContainer.withValues(alpha: 0.75)
            : scheme.surfaceContainerHigh.withValues(alpha: 0.7),
        borderRadius: AppRadii.stadiumAll,
      ),
      child: Text(
        text,
        style: theme.textTheme.labelSmall?.copyWith(
          color: highlight
              ? scheme.onPrimaryContainer
              : scheme.onSurfaceVariant,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}

/// 选课程的底部弹层：课程名 + 该课程的学生人数。
class _CoursePickerSheet extends StatelessWidget {
  const _CoursePickerSheet({required this.courses, required this.counts});

  final List<Course> courses;
  final Map<int, int> counts;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final maxHeight = MediaQuery.sizeOf(context).height * 0.6;
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxHeight),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.fromLTRB(
                AppConstants.spaceL,
                0,
                AppConstants.spaceL,
                AppConstants.spaceS,
              ),
              child: Text(
                l10n.examPickClassTitle,
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
            Flexible(
              child: ListView.builder(
                shrinkWrap: true,
                itemCount: courses.length,
                itemBuilder: (context, index) {
                  final course = courses[index];
                  final id = course.id;
                  final count = id == null ? 0 : (counts[id] ?? 0);
                  final color = parseHexColor(course.color, scheme.primary);
                  final teacher = (course.teacherName).trim();
                  return ListTile(
                    leading: Container(
                      width: 34,
                      height: 34,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: color.withValues(alpha: 0.16),
                        borderRadius: AppRadii.smallAll,
                      ),
                      child: Icon(
                        Icons.menu_book_outlined,
                        size: 18,
                        color: color,
                      ),
                    ),
                    title: Text(
                      course.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    subtitle: Text(
                      teacher.isEmpty
                          ? l10n.examClassStudentCount(count)
                          : '$teacher · ${l10n.examClassStudentCount(count)}',
                    ),
                    trailing: const Icon(Icons.chevron_right_rounded),
                    onTap: () => Navigator.of(context).pop(course),
                  );
                },
              ),
            ),
            const SizedBox(height: AppConstants.spaceS),
          ],
        ),
      ),
    );
  }
}
