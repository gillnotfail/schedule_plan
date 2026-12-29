import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import 'package:schedule_plan/core/constants/app_constants.dart';
import 'package:schedule_plan/core/l10n/l10n_extensions.dart';
import 'package:schedule_plan/core/logging/app_logger.dart';
import 'package:schedule_plan/core/theme/app_page_route.dart';
import 'package:schedule_plan/core/widgets/app_snackbar.dart';
import 'package:schedule_plan/core/widgets/pulse_loading.dart';
import 'package:schedule_plan/data/models/exam.dart';
import 'package:schedule_plan/data/repositories/exam_repository.dart';
import 'package:schedule_plan/features/exam/exam_detail_page.dart';

/// 逐个打分页（用户规格第 38 轮）。
///
/// 一屏一个学生：姓名 / 班级等基本信息 + 一个大大的分数输入框。
/// 点「下一人」就**当场把这一行分数写进库**（自动保存），然后翻到下一人；
/// 最后一人时按钮变成「完成」，进成绩单页提示导出。
///
/// 三条口径：
/// - **留空 = 暂不打分 / 清除已存分数**，不是 0 分；
/// - 输入不合法（超满分、负数、不是数字）就停在原地提示，不跳人也不写库；
/// - 右上角「名单」随时把全班调出来，显示每人打了几分，点谁跳谁；
///   返回键离开时会把当前填的合法分数顺手存下，不清空已存的分。
class ExamScoringPage extends StatefulWidget {
  const ExamScoringPage({
    super.key,
    required this.examId,
    this.startIndex = 0,
  });

  final int examId;

  /// 从第几个学生开始（成绩单点某人进来改分时用），越界会被夹回范围内。
  final int startIndex;

  @override
  State<ExamScoringPage> createState() => _ExamScoringPageState();
}

class _ExamScoringPageState extends State<ExamScoringPage> {
  final TextEditingController _controller = TextEditingController();
  final FocusNode _focusNode = FocusNode();

  Exam? _exam;
  List<ExamScore> _scores = const <ExamScore>[];
  bool _loading = true;
  bool _busy = false;
  bool _canPop = false;
  bool _leaving = false;
  int _index = 0;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    _controller.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final repo = context.read<ExamRepository>();
    try {
      final exam = await repo.getExam(widget.examId);
      final scores = exam == null
          ? const <ExamScore>[]
          : await repo.scoresOf(widget.examId);
      if (!mounted) {
        return;
      }
      setState(() {
        _exam = exam;
        _scores = scores;
        _loading = false;
        _index = scores.isEmpty
            ? 0
            : widget.startIndex.clamp(0, scores.length - 1);
      });
      if (scores.isNotEmpty) {
        _showStudent(_index, focus: true);
      }
    } catch (error, stack) {
      AppLogger.e('加载考试失败', error: error, stack: stack);
      if (!mounted) {
        return;
      }
      setState(() => _loading = false);
    }
  }

  /// 把第 [index] 个学生的已有分数放进输入框。
  void _showStudent(int index, {bool focus = false}) {
    final row = _scores[index];
    final text = row.score == null ? '' : formatExamScore(row.score);
    _controller.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
    if (focus) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          _focusNode.requestFocus();
        }
      });
    }
  }

  ExamScore _withScore(ExamScore item, double? value, int stamp) => ExamScore(
    id: item.id,
    examId: item.examId,
    studentId: item.studentId,
    studentName: item.studentName,
    studentNo: item.studentNo,
    score: value,
    scoredAt: value == null ? null : stamp,
    updatedAt: stamp,
  );

  /// 提交当前学生输入框里的分数。
  ///
  /// [clearWhenBlank] 为 true 时留空 = 清掉已存分数（「下一人/上一人」按钮）；
  /// 从名单跳转或返回离开时传 false，留空保持原样、不清空。
  Future<bool> _commitCurrent({bool clearWhenBlank = true}) async {
    final exam = _exam;
    if (exam == null || _scores.isEmpty) {
      return true;
    }
    final row = _scores[_index];
    final rowId = row.id;
    if (rowId == null) {
      return true;
    }
    final l10n = context.l10n;
    final raw = _controller.text;
    final blank = isBlankScoreInput(raw);
    if (blank && !clearWhenBlank) {
      return true;
    }
    double? next;
    if (!blank) {
      next = parseExamScore(raw, fullScore: exam.fullScore);
      if (next == null) {
        showAppSnackBar(context, l10n.examScoreInvalid(formatExamScore(exam.fullScore)));
        return false;
      }
    }
    if (next == row.score) {
      return true;
    }
    final repo = context.read<ExamRepository>();
    final examId = exam.id ?? widget.examId;
    try {
      final now = DateTime.now();
      await repo.saveScore(
        scoreRowId: rowId,
        examId: examId,
        score: next,
        now: now,
      );
      if (!mounted) {
        return true;
      }
      final stamp = now.millisecondsSinceEpoch;
      setState(() {
        _scores = <ExamScore>[
          for (final item in _scores)
            if (item.id == rowId) _withScore(item, next, stamp) else item,
        ];
      });
      return true;
    } catch (error, stack) {
      AppLogger.e('保存分数失败', error: error, stack: stack);
      if (mounted) {
        showAppSnackBar(context, l10n.operationFailed('$error'));
      }
      return false;
    }
  }

  Future<void> _goNext() async {
    if (_busy) {
      return;
    }
    setState(() => _busy = true);
    final ok = await _commitCurrent();
    if (!mounted) {
      return;
    }
    if (!ok) {
      setState(() => _busy = false);
      return;
    }
    if (_index >= _scores.length - 1) {
      await Navigator.of(context).pushReplacement(
        AppPageRoute<void>(
          child: ExamDetailPage(examId: widget.examId, justFinished: true),
        ),
      );
      return;
    }
    setState(() {
      _busy = false;
      _index++;
    });
    _showStudent(_index, focus: true);
  }

  Future<void> _goPrev() async {
    if (_busy || _index == 0) {
      return;
    }
    setState(() => _busy = true);
    final ok = await _commitCurrent();
    if (!mounted) {
      return;
    }
    if (!ok) {
      setState(() => _busy = false);
      return;
    }
    setState(() {
      _busy = false;
      _index--;
    });
    _showStudent(_index, focus: true);
  }

  Future<void> _openJumpSheet() async {
    if (_busy || _loading) {
      return;
    }
    FocusScope.of(context).unfocus();
    final picked = await showModalBottomSheet<int>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (sheetContext) => _JumpSheet(
        scores: _scores,
        currentIndex: _index,
      ),
    );
    if (picked == null || !mounted || picked == _index || _busy) {
      return;
    }
    setState(() => _busy = true);
    // 跳转前先把当前填好的合法分数存下；留空不动原值（跳转不是"清空"）
    final ok = await _commitCurrent(clearWhenBlank: false);
    if (!mounted) {
      return;
    }
    if (!ok) {
      setState(() => _busy = false);
      return;
    }
    setState(() {
      _busy = false;
      _index = picked;
    });
    _showStudent(_index, focus: true);
  }

  /// 返回离开前：只把当前合法的、非空的输入顺手保存，不报错不拦路。
  Future<void> _saveOnLeave() async {
    final exam = _exam;
    if (exam == null || _scores.isEmpty) {
      return;
    }
    final row = _scores[_index];
    final rowId = row.id;
    final raw = _controller.text.trim();
    if (rowId == null || raw.isEmpty) {
      return;
    }
    final value = parseExamScore(raw, fullScore: exam.fullScore);
    if (value == null || value == row.score) {
      return;
    }
    try {
      await context.read<ExamRepository>().saveScore(
        scoreRowId: rowId,
        examId: exam.id ?? widget.examId,
        score: value,
      );
    } catch (error) {
      AppLogger.w('离开打分页时保存当前分数失败：$error');
    }
  }

  Future<void> _handleBlockedPop() async {
    if (_leaving) {
      return;
    }
    _leaving = true;
    await _saveOnLeave();
    if (!mounted) {
      return;
    }
    setState(() => _canPop = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        Navigator.of(context).pop();
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    if (_loading) {
      return Scaffold(
        appBar: AppBar(),
        body: PulseLoading(message: l10n.loading),
      );
    }
    final exam = _exam;
    if (exam == null || _scores.isEmpty) {
      return Scaffold(
        appBar: AppBar(title: Text(l10n.examTitle)),
        body: Center(child: Text(l10n.noData)),
      );
    }
    final row = _scores[_index];
    final total = _scores.length;
    final scored = _scores.where((item) => item.isScored).length;
    final isLast = _index == total - 1;
    return PopScope(
      canPop: _canPop,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) {
          unawaited(_handleBlockedPop());
        }
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(
            exam.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          actions: <Widget>[
            IconButton(
              tooltip: l10n.examRosterButton,
              icon: const Icon(Icons.format_list_numbered_rounded),
              onPressed: _busy ? null : _openJumpSheet,
            ),
          ],
        ),
        body: Column(
          children: <Widget>[
            LinearProgressIndicator(
              value: (_index + 1) / total,
              minHeight: 4,
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(
                AppConstants.spaceL,
                AppConstants.spaceS,
                AppConstants.spaceL,
                0,
              ),
              child: Row(
                children: <Widget>[
                  Text(
                    l10n.examScoringProgress(_index + 1, total),
                    style: theme.textTheme.labelMedium?.copyWith(
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(width: AppConstants.spaceS),
                  Expanded(
                    child: Text(
                      '${l10n.examDetailScored(scored, total)} · '
                      '${l10n.examListFullScore(formatExamScore(exam.fullScore))}',
                      textAlign: TextAlign.right,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: Center(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(AppConstants.spaceL),
                  child: _buildStudentCard(exam, row, isLast),
                ),
              ),
            ),
            _buildActions(isLast),
          ],
        ),
      ),
    );
  }

  Widget _buildStudentCard(Exam exam, ExamScore row, bool isLast) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final parts = <String>[
      if ((row.studentNo ?? '').isNotEmpty)
        '${l10n.studentNo} ${row.studentNo}',
      exam.courseName,
    ];
    // 打分卡固定白底深字：主题六套（含深夜护眼）下都保证数字最清楚，
    // 卡片里不再套主题色，避免深色主题里"白底白字"。
    const ink = Color(0xFF1B1F24);
    const inkMuted = Color(0xFF6B7480);
    const accent = Color(0xFF2563EB);
    final cardRadius = BorderRadius.circular(AppRadii.squircel);
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: cardRadius,
        border: Border.all(color: const Color(0xFFE2E6EC)),
        boxShadow: const <BoxShadow>[
          BoxShadow(
            color: Color(0x14000000),
            blurRadius: 20,
            offset: Offset(0, 8),
            spreadRadius: -6,
          ),
        ],
      ),
      padding: const EdgeInsets.fromLTRB(
        AppConstants.spaceL,
        AppConstants.spaceXl,
        AppConstants.spaceL,
        AppConstants.spaceXl,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Center(
            child: Container(
              width: 96,
              height: 96,
              alignment: Alignment.center,
              decoration: const BoxDecoration(
                color: Color(0xFFEAF1FF),
                shape: BoxShape.circle,
              ),
              child: Text(
                row.studentName.isEmpty ? '?' : row.studentName.substring(0, 1),
                style: theme.textTheme.displaySmall?.copyWith(
                  color: accent,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
          ),
          const SizedBox(height: AppConstants.spaceM),
          Text(
            row.studentName,
            textAlign: TextAlign.center,
            style: theme.textTheme.headlineMedium?.copyWith(
              color: ink,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            parts.join(' · '),
            textAlign: TextAlign.center,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: inkMuted,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: AppConstants.spaceXl),
          TextField(
            controller: _controller,
            focusNode: _focusNode,
            autofocus: true,
            enabled: !_busy,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            textAlign: TextAlign.center,
            textInputAction: TextInputAction.done,
            inputFormatters: <TextInputFormatter>[
              // 允许小数点与中文全角小数点/数字（归一化在 parseExamScore 里做）
              FilteringTextInputFormatter.allow(RegExp(r'[0-9.．。，]')),
            ],
            style: theme.textTheme.displayLarge?.copyWith(
              color: ink,
              fontWeight: FontWeight.w800,
              fontSize: 64,
            ),
            decoration: InputDecoration(
              hintText: l10n.examDetailScore,
              hintStyle: theme.textTheme.displaySmall?.copyWith(
                color: const Color(0xFFB9C0CA),
                fontWeight: FontWeight.w700,
              ),
              suffixText: '/ ${formatExamScore(exam.fullScore)}',
              suffixStyle: theme.textTheme.titleLarge?.copyWith(
                color: inkMuted,
                fontWeight: FontWeight.w700,
              ),
              filled: true,
              fillColor: Colors.white,
              contentPadding: const EdgeInsets.symmetric(
                horizontal: AppConstants.spaceL,
                vertical: 28,
              ),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(AppRadii.tile),
                borderSide: const BorderSide(color: Color(0xFFD5DBE4)),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(AppRadii.tile),
                borderSide: const BorderSide(
                  color: Color(0xFFD5DBE4),
                  width: 1.5,
                ),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(AppRadii.tile),
                borderSide: const BorderSide(color: accent, width: 2),
              ),
            ),
            onSubmitted: (_) => unawaited(_goNext()),
          ),
          const SizedBox(height: AppConstants.spaceM),
          Text(
            row.isScored
                ? l10n.examSavedValue(formatExamScore(row.score))
                : l10n.examScoreHint,
            textAlign: TextAlign.center,
            style: theme.textTheme.bodySmall?.copyWith(
              color: row.isScored ? accent : inkMuted,
              fontWeight: row.isScored ? FontWeight.w700 : FontWeight.w500,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildActions(bool isLast) {
    final l10n = context.l10n;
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
            if (_index > 0) ...<Widget>[
              Expanded(
                child: OutlinedButton(
                  onPressed: _busy ? null : () => unawaited(_goPrev()),
                  child: Text(l10n.examPrevStudent),
                ),
              ),
              const SizedBox(width: AppConstants.spaceM),
            ],
            Expanded(
              flex: _index > 0 ? 2 : 1,
              child: FilledButton(
                onPressed: _busy ? null : () => unawaited(_goNext()),
                child: Text(
                  isLast ? l10n.examFinishScoring : l10n.examNextStudent,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 名单跳转弹层：全班每人一格，显示姓名与分数（或未评），点谁跳谁。
class _JumpSheet extends StatelessWidget {
  const _JumpSheet({required this.scores, required this.currentIndex});

  final List<ExamScore> scores;
  final int currentIndex;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.7,
        ),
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
                l10n.examJumpTitle,
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
            Flexible(
              child: GridView.builder(
                padding: const EdgeInsets.fromLTRB(
                  AppConstants.spaceL,
                  0,
                  AppConstants.spaceL,
                  AppConstants.spaceM,
                ),
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 3,
                  mainAxisSpacing: AppConstants.spaceS,
                  crossAxisSpacing: AppConstants.spaceS,
                  childAspectRatio: 1.9,
                ),
                itemCount: scores.length,
                itemBuilder: (context, index) {
                  final item = scores[index];
                  final current = index == currentIndex;
                  final scored = item.isScored;
                  return InkWell(
                    borderRadius: BorderRadius.circular(AppRadii.tile),
                    onTap: () => Navigator.of(context).pop(index),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: current
                            ? scheme.primaryContainer.withValues(alpha: 0.85)
                            : scheme.surfaceContainerHigh.withValues(
                                alpha: 0.6,
                              ),
                        borderRadius: BorderRadius.circular(AppRadii.tile),
                        border: current
                            ? Border.all(color: scheme.primary, width: 1.5)
                            : null,
                      ),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: <Widget>[
                          Text(
                            item.studentName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.labelMedium?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            scored
                                ? formatExamScore(item.score)
                                : l10n.examUnscored,
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: scored
                                  ? scheme.primary
                                  : scheme.onSurfaceVariant,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}
