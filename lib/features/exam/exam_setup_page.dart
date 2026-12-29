import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import 'package:schedule_plan/core/constants/app_constants.dart';
import 'package:schedule_plan/core/l10n/l10n_extensions.dart';
import 'package:schedule_plan/core/logging/app_logger.dart';
import 'package:schedule_plan/core/theme/app_motion.dart';
import 'package:schedule_plan/core/theme/app_page_route.dart';
import 'package:schedule_plan/core/utils/color_utils.dart';
import 'package:schedule_plan/core/utils/date_utils.dart' as app_dates;
import 'package:schedule_plan/core/utils/pinyin_utils.dart';
import 'package:schedule_plan/core/widgets/app_card.dart';
import 'package:schedule_plan/core/widgets/app_snackbar.dart';
import 'package:schedule_plan/core/widgets/pulse_loading.dart';
import 'package:schedule_plan/data/models/class_course.dart';
import 'package:schedule_plan/data/models/exam.dart';
import 'package:schedule_plan/data/models/student.dart';
import 'package:schedule_plan/data/repositories/course_repository.dart';
import 'package:schedule_plan/data/repositories/exam_repository.dart';
import 'package:schedule_plan/data/repositories/student_repository.dart';
import 'package:schedule_plan/features/exam/exam_scoring_page.dart';
import 'package:schedule_plan/features/management/student_form_sheet.dart'
    show StudentAvatar;
import 'package:schedule_plan/features/management/student_list_page.dart';

/// 新建考试第二步（用户规格第 38 轮 / 第 39 轮改为按课程）：
/// 选完课程自动跳出**这门课的学生名单** → 老师检查后确认 → 规定满分 → 开始打分。
///
/// 名单 = 该课程挂载的全部班级的学生并集（合班课也在里面，与「去点名」同口径）。
/// 名单在这一步**整份快照进 `exam_score`**（见 [ExamRepository.createExam]），
/// 所以这页展示的就是这场考试要打分的全部学生，一个不多一个不少；
/// 之后名单有人转班/插班，这场考试的名单不跟着漂。
class ExamSetupPage extends StatefulWidget {
  const ExamSetupPage({
    super.key,
    required this.course,
    this.clock = DateTime.now,
  });

  final Course course;

  /// 默认考试日期取"今天"，测试可注入。
  final DateTime Function() clock;

  @override
  State<ExamSetupPage> createState() => _ExamSetupPageState();
}

class _ExamSetupPageState extends State<ExamSetupPage> {
  late Future<List<Student>> _future;
  final TextEditingController _nameController = TextEditingController();
  final TextEditingController _fullScoreController = TextEditingController(
    text: '100',
  );
  late DateTime _examDate;
  bool _seededName = false;
  bool _saving = false;
  String? _nameError;
  String? _fullScoreError;

  @override
  void initState() {
    super.initState();
    _examDate = widget.clock();
    _future = _load();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_seededName) {
      _seededName = true;
      _nameController.text = context.l10n.examDefaultName(
        _examDate.month,
        _examDate.day,
      );
    }
  }

  @override
  void dispose() {
    _nameController.dispose();
    _fullScoreController.dispose();
    super.dispose();
  }

  Future<List<Student>> _load() async {
    final courseRepo = context.read<CourseRepository>();
    final studentRepo = context.read<StudentRepository>();
    final courseId = widget.course.id;
    if (courseId == null) {
      return const <Student>[];
    }
    // 课程挂了哪些班 → 这些班的学生并集（合班课一个都不能漏）
    final classIds = await courseRepo.classIdsOfCourse(courseId);
    if (classIds.isEmpty) {
      return const <Student>[];
    }
    final students = await studentRepo.listByClasses(classIds);
    // 与名单页同一口径：按拼音排序，点名/打分顺序对老师来说才稳定
    students.sort((a, b) => PinyinUtils.compareByName(a.name, b.name));
    return students;
  }

  void _reload() {
    setState(() {
      _future = _load();
    });
  }

  Future<void> _pickDate() async {
    final now = widget.clock();
    final picked = await showDatePicker(
      context: context,
      firstDate: DateTime(now.year - 2),
      lastDate: DateTime(now.year + 1, 12, 31),
      initialDate: _examDate,
    );
    if (picked == null || !mounted) {
      return;
    }
    setState(() => _examDate = picked);
  }

  Future<void> _start(List<Student> students) async {
    final l10n = context.l10n;
    final name = _nameController.text.trim();
    final fullScore = double.tryParse(_fullScoreController.text.trim());
    setState(() {
      _nameError = name.isEmpty ? l10n.examNameRequired : null;
      _fullScoreError = (fullScore == null || fullScore <= 0)
          ? l10n.examFullScoreInvalid
          : null;
    });
    if (_nameError != null || _fullScoreError != null || students.isEmpty) {
      return;
    }
    setState(() => _saving = true);
    final repo = context.read<ExamRepository>();
    try {
      final examId = await repo.createExam(
        name: name,
        courseId: widget.course.id,
        courseName: widget.course.name,
        fullScore: fullScore!,
        examDate: app_dates.DateUtils.formatDate(_examDate),
        students: students,
      );
      if (!mounted) {
        return;
      }
      await Navigator.of(context).pushReplacement(
        AppPageRoute<void>(child: ExamScoringPage(examId: examId)),
      );
    } catch (error, stack) {
      AppLogger.e('创建考试失败', error: error, stack: stack);
      if (!mounted) {
        return;
      }
      setState(() => _saving = false);
      showAppSnackBar(context, l10n.operationFailed('$error'));
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return Scaffold(
      appBar: AppBar(title: Text(l10n.examSetupTitle)),
      body: FutureBuilder<List<Student>>(
        future: _future,
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting &&
              !snapshot.hasData) {
            return PulseLoading(message: l10n.loading);
          }
          final students = snapshot.data ?? const <Student>[];
          return Column(
            children: <Widget>[
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.only(
                    bottom: AppConstants.spaceL,
                  ),
                  children: <Widget>[
                    _buildRosterCard(students),
                    if (students.isNotEmpty) _buildFields(),
                  ],
                ),
              ),
              _buildBottomBar(students),
            ],
          );
        },
      ),
    );
  }

  Widget _buildRosterCard(List<Student> students) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final color = parseHexColor(widget.course.color, scheme.primary);
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppConstants.spaceL,
        AppConstants.spaceM,
        AppConstants.spaceL,
        0,
      ),
      child: AppCard(
        padding: const EdgeInsets.all(AppConstants.spaceM),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Row(
              children: <Widget>[
                Icon(Icons.groups_outlined, size: 18, color: scheme.primary),
                const SizedBox(width: AppConstants.spaceS),
                Expanded(
                  child: Text(
                    l10n.examSetupRoster(students.length),
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppConstants.spaceS,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: color.withValues(alpha: 0.14),
                    borderRadius: AppRadii.stadiumAll,
                  ),
                  child: Text(
                    widget.course.name,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: color,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppConstants.spaceS),
            Text(
              students.isEmpty
                  ? l10n.examSetupNoStudents
                  : l10n.examSetupRosterHint,
              style: theme.textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
            if (students.isEmpty) ...<Widget>[
              const SizedBox(height: AppConstants.spaceM),
              Center(
                child: FilledButton.tonalIcon(
                  onPressed: () async {
                    // 名单是空的：可能是课没挂班级，也可能班里还没学生，
                    // 一律送去学生名单页（没有班级时那一页会提示先建班）
                    await pushAppPage<void>(
                      context,
                      const StudentListPage(),
                    );
                    if (mounted) {
                      _reload();
                    }
                  },
                  icon: const Icon(Icons.person_add_alt_1_outlined, size: 18),
                  label: Text(l10n.examSetupGoRoster),
                ),
              ),
            ] else ...<Widget>[
              const SizedBox(height: AppConstants.spaceS),
              Divider(
                height: 1,
                color: scheme.outlineVariant.withValues(alpha: 0.4),
              ),
              for (var i = 0; i < students.length; i++) ...<Widget>[
                if (i > 0)
                  Divider(
                    height: 1,
                    color: scheme.outlineVariant.withValues(alpha: 0.25),
                  ),
                Padding(
                  padding: const EdgeInsets.symmetric(
                    vertical: AppConstants.spaceS,
                  ),
                  child: Row(
                    children: <Widget>[
                      StudentAvatar(name: students[i].name, color: color),
                      const SizedBox(width: AppConstants.spaceM),
                      Expanded(
                        child: Text(
                          students[i].name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      if ((students[i].studentNo ?? '').isNotEmpty)
                        Text(
                          '${l10n.studentNo} ${students[i].studentNo}',
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildFields() {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final fullText = _fullScoreController.text.trim();
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppConstants.spaceL,
        AppConstants.spaceM,
        AppConstants.spaceL,
        0,
      ),
      child: AppCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            TextField(
              controller: _nameController,
              textInputAction: TextInputAction.next,
              decoration: InputDecoration(
                labelText: l10n.examNameLabel,
                hintText: l10n.examNameHint,
                errorText: _nameError,
                isDense: true,
                prefixIcon: const Icon(Icons.edit_outlined, size: 18),
              ),
              onChanged: (_) {
                if (_nameError != null) {
                  setState(() => _nameError = null);
                }
              },
            ),
            const SizedBox(height: AppConstants.spaceM),
            TextField(
              controller: _fullScoreController,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              inputFormatters: <TextInputFormatter>[
                FilteringTextInputFormatter.allow(RegExp(r'[0-9.]')),
              ],
              decoration: InputDecoration(
                labelText: l10n.examFullScoreLabel,
                errorText: _fullScoreError,
                isDense: true,
                prefixIcon: const Icon(Icons.speed_outlined, size: 18),
              ),
              onChanged: (_) {
                setState(() => _fullScoreError = null);
              },
            ),
            const SizedBox(height: AppConstants.spaceS),
            Row(
              children: <Widget>[
                for (final preset in const <double>[100, 120, 150])
                  Padding(
                    padding: const EdgeInsets.only(
                      right: AppConstants.spaceS,
                    ),
                    child: ChoiceChip(
                      label: Text(formatExamScore(preset)),
                      selected: fullText == formatExamScore(preset),
                      onSelected: (_) {
                        AppMotion.select();
                        setState(() {
                          _fullScoreController.text = formatExamScore(preset);
                          _fullScoreError = null;
                        });
                      },
                    ),
                  ),
              ],
            ),
            const SizedBox(height: AppConstants.spaceS),
            InkWell(
              borderRadius: AppRadii.innerAll,
              onTap: _pickDate,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Row(
                  children: <Widget>[
                    Icon(
                      Icons.event_outlined,
                      size: 18,
                      color: scheme.onSurfaceVariant,
                    ),
                    const SizedBox(width: AppConstants.spaceS),
                    Text(
                      l10n.examDateLabel,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                    const Spacer(),
                    Text(
                      app_dates.DateUtils.formatDate(_examDate),
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(width: 4),
                    Icon(
                      Icons.chevron_right_rounded,
                      size: 18,
                      color: scheme.onSurfaceVariant,
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildBottomBar(List<Student> students) {
    final l10n = context.l10n;
    final canStart = students.isNotEmpty && !_saving;
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          AppConstants.spaceL,
          AppConstants.spaceS,
          AppConstants.spaceL,
          AppConstants.spaceM,
        ),
        child: SizedBox(
          width: double.infinity,
          child: FilledButton.icon(
            onPressed: canStart ? () => _start(students) : null,
            icon: const Icon(Icons.play_arrow_rounded),
            label: Text(l10n.examStartScoring),
          ),
        ),
      ),
    );
  }
}
