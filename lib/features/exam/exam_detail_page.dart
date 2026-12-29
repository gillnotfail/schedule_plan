import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import 'package:schedule_plan/core/constants/app_constants.dart';
import 'package:schedule_plan/core/l10n/l10n_extensions.dart';
import 'package:schedule_plan/core/logging/app_logger.dart';
import 'package:schedule_plan/core/theme/app_page_route.dart';
import 'package:schedule_plan/core/widgets/app_card.dart';
import 'package:schedule_plan/core/widgets/app_snackbar.dart';
import 'package:schedule_plan/core/widgets/confirm_dialog.dart';
import 'package:schedule_plan/core/widgets/pulse_loading.dart';
import 'package:schedule_plan/data/models/exam.dart';
import 'package:schedule_plan/data/repositories/exam_repository.dart';
import 'package:schedule_plan/data/services/excel_service.dart';
import 'package:schedule_plan/data/services/share_service.dart';
import 'package:schedule_plan/features/exam/exam_scoring_page.dart';
import 'package:schedule_plan/features/management/student_form_sheet.dart'
    show StudentAvatar;

/// 成绩单（用户规格第 38 轮）：
/// "一个班级完成后提示老师保存或者导出，当然支持随时调出来分数。"
///
/// - 打分是一人一存，所以这里**不需要再点保存**，只提示"已自动保存"；
/// - 顶部是平均分 / 及格率 / 已评 / 最高 / 最低；
/// - 下面是按分数排好名次的成绩单（同分并列，未评排在最后），
///   点任意一行可以直接跳回那个学生改分；
/// - 底部两个按钮：「继续打分 / 修改分数」和「导出成绩单」；
/// - 右上角菜单可以重命名或删除这场考试。
class ExamDetailPage extends StatefulWidget {
  const ExamDetailPage({
    super.key,
    required this.examId,
    this.justFinished = false,
  });

  final int examId;

  /// 刚从打分页完成最后一人进来：顶部显示"已自动保存"的完成横幅。
  final bool justFinished;

  @override
  State<ExamDetailPage> createState() => _ExamDetailPageState();
}

class _ExamDetailPageState extends State<ExamDetailPage> {
  late Future<_ExamDetailData?> _future;
  bool _exporting = false;

  @override
  void initState() {
    super.initState();
    _future = _load();
  }

  Future<_ExamDetailData?> _load() async {
    final repo = context.read<ExamRepository>();
    final exam = await repo.getExam(widget.examId);
    if (exam == null) {
      return null;
    }
    final scores = await repo.scoresOf(widget.examId);
    return _ExamDetailData(exam: exam, scores: scores);
  }

  void _reload() {
    setState(() {
      _future = _load();
    });
  }

  Future<void> _openScoring(_ExamDetailData data, int rosterIndex) async {
    await pushAppPage<void>(
      context,
      ExamScoringPage(
        examId: widget.examId,
        startIndex: rosterIndex < 0 ? 0 : rosterIndex,
      ),
    );
    if (mounted) {
      _reload();
    }
  }

  static int _firstUnscoredIndex(_ExamDetailData data) {
    final index = data.scores.indexWhere((item) => !item.isScored);
    return index < 0 ? 0 : index;
  }

  Future<void> _export(_ExamDetailData data) async {
    final l10n = context.l10n;
    setState(() => _exporting = true);
    try {
      final ranked = sortExamScoresByRank(data.scores);
      final ranks = rankExamScores(ranked);
      final path = await ExcelService().exportExamWorkbook(
        examName: data.exam.name,
        courseName: data.exam.courseName,
        examDate: data.exam.examDate,
        fullScore: data.exam.fullScore,
        rows: <Map<String, Object?>>[
          for (var i = 0; i < ranked.length; i++)
            <String, Object?>{
              'rank': ranks[i],
              'student_name': ranked[i].studentName,
              'student_no': ranked[i].studentNo ?? '',
              'score': ranked[i].score,
            },
        ],
      );
      if (!mounted) {
        return;
      }
      setState(() => _exporting = false);
      showAppSnackBar(context, l10n.exportSuccess);
      await ShareService.shareFile(
        path: path,
        subject: l10n.examDetailTitle,
        text: '${data.exam.courseName} ${data.exam.name}',
      );
    } catch (error, stack) {
      AppLogger.e('导出考试成绩失败', error: error, stack: stack);
      if (!mounted) {
        return;
      }
      setState(() => _exporting = false);
      showAppSnackBar(context, l10n.operationFailed('$error'));
    }
  }

  Future<void> _rename(_ExamDetailData data) async {
    final l10n = context.l10n;
    final controller = TextEditingController(text: data.exam.name);
    final result = await showDialog<String>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          title: Text(l10n.examRenameTitle),
          content: TextField(
            controller: controller,
            autofocus: true,
            decoration: InputDecoration(hintText: l10n.examNameHint),
          ),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: Text(l10n.cancel),
            ),
            FilledButton(
              onPressed: () =>
                  Navigator.of(dialogContext).pop(controller.text.trim()),
              child: Text(l10n.save),
            ),
          ],
        );
      },
    );
    if (result == null || !mounted) {
      return;
    }
    if (result.isEmpty) {
      showAppSnackBar(context, l10n.examRenameEmpty);
      return;
    }
    if (result == data.exam.name) {
      return;
    }
    try {
      await context.read<ExamRepository>().renameExam(widget.examId, result);
      if (!mounted) {
        return;
      }
      _reload();
    } catch (error, stack) {
      AppLogger.e('重命名考试失败', error: error, stack: stack);
      if (!mounted) {
        return;
      }
      showAppSnackBar(context, l10n.operationFailed('$error'));
    }
  }

  Future<void> _delete(_ExamDetailData data) async {
    final l10n = context.l10n;
    final confirmed = await showAppConfirm(
      context: context,
      title: l10n.examDeleteTitle,
      body: l10n.examDeleteBody(data.exam.name, data.scores.length),
      danger: true,
      confirmLabel: l10n.delete,
    );
    if (!confirmed || !mounted) {
      return;
    }
    try {
      final repo = context.read<ExamRepository>();
      await repo.deleteExam(widget.examId);
      if (!mounted) {
        return;
      }
      showAppSnackBar(context, l10n.examDeleted);
      Navigator.of(context).pop();
    } catch (error, stack) {
      AppLogger.e('删除考试失败', error: error, stack: stack);
      if (!mounted) {
        return;
      }
      showAppSnackBar(context, l10n.operationFailed('$error'));
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return FutureBuilder<_ExamDetailData?>(
      future: _future,
      builder: (context, snapshot) {
        final waiting =
            snapshot.connectionState == ConnectionState.waiting &&
            !snapshot.hasData;
        final data = snapshot.data;
        return Scaffold(
          appBar: AppBar(
            title: Text(
              data?.exam.name ?? l10n.examDetailTitle,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            actions: <Widget>[
              if (data != null)
                PopupMenuButton<String>(
                  onSelected: (value) {
                    if (value == 'rename') {
                      _rename(data);
                    } else if (value == 'delete') {
                      _delete(data);
                    }
                  },
                  itemBuilder: (context) => <PopupMenuEntry<String>>[
                    PopupMenuItem<String>(
                      value: 'rename',
                      child: Text(l10n.examRename),
                    ),
                    PopupMenuItem<String>(
                      value: 'delete',
                      child: Text(l10n.delete),
                    ),
                  ],
                ),
            ],
          ),
          body: waiting
              ? PulseLoading(message: l10n.loading)
              : data == null
              ? Center(child: Text(l10n.noData))
              : _buildBody(data),
          bottomNavigationBar: waiting || data == null
              ? null
              : _buildBottomBar(data),
        );
      },
    );
  }

  Widget _buildBody(_ExamDetailData data) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final stats = ExamStats.from(data.scores, fullScore: data.exam.fullScore);
    final ranked = sortExamScoresByRank(data.scores);
    final ranks = rankExamScores(ranked);
    return ListView(
      padding: const EdgeInsets.only(bottom: AppConstants.spaceL),
      children: <Widget>[
        if (widget.justFinished)
          Padding(
            padding: const EdgeInsets.fromLTRB(
              AppConstants.spaceL,
              AppConstants.spaceM,
              AppConstants.spaceL,
              0,
            ),
            child: _FinishedBanner(stats: stats),
          ),
        _buildSummaryCard(data, stats),
        _buildTableHeader(),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: AppConstants.spaceL),
          child: AppCard(
            padding: EdgeInsets.zero,
            child: Column(
              children: <Widget>[
                if (ranked.isEmpty)
                  Padding(
                    padding: const EdgeInsets.all(AppConstants.spaceL),
                    child: Text(l10n.noData, style: theme.textTheme.bodyMedium),
                  ),
                for (var i = 0; i < ranked.length; i++) ...<Widget>[
                  if (i > 0)
                    Divider(
                      height: 1,
                      thickness: 1,
                      color: scheme.outlineVariant.withValues(alpha: 0.4),
                    ),
                  _buildScoreRow(data, ranked[i], ranks[i]),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildSummaryCard(_ExamDetailData data, ExamStats stats) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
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
            Text(
              data.exam.name,
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              '${data.exam.courseName} · ${data.exam.examDate} · '
              '${l10n.examListFullScore(formatExamScore(data.exam.fullScore))}',
              style: theme.textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: AppConstants.spaceM),
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: <Widget>[
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        formatExamScore(stats.average),
                        style: theme.textTheme.headlineMedium?.copyWith(
                          color: scheme.primary,
                          fontWeight: FontWeight.w800,
                          letterSpacing: -0.6,
                        ),
                      ),
                      Text(
                        l10n.examDetailAverage,
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        formatExamRate(stats.passRate),
                        style: theme.textTheme.titleLarge?.copyWith(
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      Text(
                        l10n.examDetailPassRate,
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppConstants.spaceM),
            Divider(
              height: 1,
              color: scheme.outlineVariant.withValues(alpha: 0.4),
            ),
            const SizedBox(height: AppConstants.spaceM),
            Row(
              children: <Widget>[
                Expanded(
                  child: _metric(
                    l10n.examScoredLabel,
                    '${stats.scored}/${stats.total}',
                  ),
                ),
                Expanded(
                  child: _metric(
                    l10n.examDetailHighest,
                    formatExamScore(stats.highest),
                  ),
                ),
                Expanded(
                  child: _metric(
                    l10n.examDetailLowest,
                    formatExamScore(stats.lowest),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _metric(String label, String value) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          value,
          style: theme.textTheme.titleMedium?.copyWith(
            fontWeight: FontWeight.w800,
          ),
        ),
        Text(
          label,
          style: theme.textTheme.labelSmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      ],
    );
  }

  Widget _buildTableHeader() {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final style = theme.textTheme.labelSmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
      fontWeight: FontWeight.w700,
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppConstants.spaceL + AppConstants.spaceM,
        AppConstants.spaceM,
        AppConstants.spaceL + AppConstants.spaceM,
        AppConstants.spaceS,
      ),
      child: Row(
        children: <Widget>[
          SizedBox(width: 32, child: Text(l10n.examDetailRank, style: style)),
          const SizedBox(width: 38 + AppConstants.spaceM),
          Expanded(child: Text(l10n.examDetailStudent, style: style)),
          SizedBox(
            width: 64,
            child: Text(
              l10n.examDetailScore,
              style: style,
              textAlign: TextAlign.right,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildScoreRow(_ExamDetailData data, ExamScore item, int? rank) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final score = item.score;
    final passed = item.isPass(data.exam.fullScore);
    final scoreColor = score == null
        ? scheme.onSurfaceVariant
        : (passed ? scheme.primary : scheme.error);
    final rosterIndex = data.scores.indexWhere((row) => row.id == item.id);
    return InkWell(
      onTap: () => _openScoring(data, rosterIndex),
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: AppConstants.spaceM,
          vertical: AppConstants.spaceS,
        ),
        child: Row(
          children: <Widget>[
            SizedBox(
              width: 32,
              child: Text(
                rank == null ? '—' : '$rank',
                style: theme.textTheme.labelMedium?.copyWith(
                  fontWeight: FontWeight.w800,
                  color: rank != null && rank <= 3
                      ? scheme.primary
                      : scheme.onSurfaceVariant,
                ),
              ),
            ),
            StudentAvatar(
              name: item.studentName,
              color: score == null ? null : scoreColor,
            ),
            const SizedBox(width: AppConstants.spaceM),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    item.studentName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  if ((item.studentNo ?? '').isNotEmpty)
                    Text(
                      '${l10n.studentNo} ${item.studentNo}',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(width: AppConstants.spaceS),
            SizedBox(
              width: 64,
              child: Text(
                score == null ? l10n.examUnscored : formatExamScore(score),
                textAlign: TextAlign.right,
                style: score == null
                    ? theme.textTheme.labelSmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                      )
                    : theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w800,
                        color: scoreColor,
                      ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildBottomBar(_ExamDetailData data) {
    final l10n = context.l10n;
    final stats = ExamStats.from(data.scores, fullScore: data.exam.fullScore);
    final allScored = stats.isComplete;
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          AppConstants.spaceL,
          AppConstants.spaceS,
          AppConstants.spaceL,
          AppConstants.spaceM,
        ),
        child: Row(
          children: <Widget>[
            Expanded(
              child: OutlinedButton(
                onPressed: () => _openScoring(data, _firstUnscoredIndex(data)),
                child: Text(
                  allScored ? l10n.examEditScores : l10n.examContinueScoring,
                ),
              ),
            ),
            const SizedBox(width: AppConstants.spaceM),
            Expanded(
              child: FilledButton.icon(
                onPressed: _exporting ? null : () => _export(data),
                icon: const Icon(Icons.ios_share_outlined, size: 18),
                label: Text(l10n.examExport),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 完成横幅：告诉老师分数已经自动存好了，接下来可以导出。
class _FinishedBanner extends StatelessWidget {
  const _FinishedBanner({required this.stats});

  final ExamStats stats;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final text = stats.isComplete
        ? l10n.examFinishedBanner(stats.total)
        : l10n.examPartialBanner(stats.scored, stats.total);
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: AppConstants.spaceM,
        vertical: AppConstants.spaceS,
      ),
      decoration: BoxDecoration(
        color: scheme.primaryContainer.withValues(alpha: 0.75),
        borderRadius: BorderRadius.circular(AppRadii.inner),
      ),
      child: Row(
        children: <Widget>[
          Icon(
            Icons.check_circle_outline_rounded,
            size: 18,
            color: scheme.onPrimaryContainer,
          ),
          const SizedBox(width: AppConstants.spaceS),
          Expanded(
            child: Text(
              text,
              style: theme.textTheme.bodySmall?.copyWith(
                color: scheme.onPrimaryContainer,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ExamDetailData {
  const _ExamDetailData({required this.exam, required this.scores});

  final Exam exam;

  /// 名单快照顺序（与打分顺序一致）。
  final List<ExamScore> scores;
}
