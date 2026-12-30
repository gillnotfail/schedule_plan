# schedule_plan 细则（`MEMORY.md` 的延展）

> `MEMORY.md` **受注入上限（≈10.9k 字符）约束**，只放「改错就出事」的红线；**常量、文件名、实现细节全在本文件**。
> **动下列子系统之前先读对应小节**。过程与理由见 `.workbuddy/memory/YYYY-MM-DD.md`。
> 红线（不许违反的那句话）在 `MEMORY.md` 的「红线速查」，本文件负责「怎么才对」。

## 数据库（版本 / 迁移 / 模型口径）

**当前 `version = 9`，16 张表**。`test/unit/schema_test.dart` 断言表数量与顺序 —— 加表/删表必须同步改它
（它对版本号的断言是 `greaterThan(0)`，所以单纯升版本不用动它）。

逐版迁移：

| 版本 | 内容 |
| --- | --- |
| v3 | `course.color` |
| v4 | 新增 `attendance_record` 表 |
| v5 | 新增 `student_course_status` 表 |
| v6 | `schedule_event.recurrence`（默认 `'once'`） |
| v7 | 新增 `holiday_day` 表 |
| v8 | **删表**：`note` / `llm_provider_config` |
| v9 | `focus_session.label` / `focus_session.category` |

- 加表一律是**纯加表加列**：可重复执行、不重建表、不回填。
- v8 是第一次「减表」，用 `DROP TABLE IF EXISTS`。
- **`migrate()` 里的 `rebuildingCourse` 那段不要动**：它只服务 v1→v2，必须临时关外键，
  否则 `DROP course` 会级联清空 `lesson`。
- `focus_session.label` 落库存**稳定 id**（如 `meditation`），显示时才查 l10n、查不到回落原文；
  `category` 单独存 `health` / `work` / `life`。

## 课表骨架（表永远是满的）
- **出厂作息唯一来源 `DatabaseSchema.generatePeriodRows`**：出厂种子、一键生成作息、新建模板预置作息、作息自愈全调它，
  禁止第二份循环。入参 `DatabaseExecutor`，事务内/库上都能调。默认周一~周五 × 08:00 起 × 每节 40 分钟 × 课间 10 分钟
  × 一天 10 节，全 `normal`。
- 「一键生成作息」只清 `template_period` 不动 `lesson`；`clearUnselected` 默认 false 以保住 `ensureDefaultWeekday`
  这类「只补一天」语义。弹层初值必须**回显当前模板真实状态**（`SchedulePage._generateDefaults` +
  `showScheduleSettingsSheet(initialXxx:)`）。
- 「在看哪套作息」优先级：有班级 → 班级绑定；无班级 → 持久化展示模板；都拿不到才回落默认。`_load()` 末尾把真正展示的写回去。
- **改节次时间只调开始时间就够**：`_PeriodTimeSheet` 默认 `_endManual = false`，结束 = 开始 + **本节自己的课堂时长**，
  封顶 23:55（`formatMinutes` 按 24h 取模，1440 绕回 `"00:00"`）。点过结束时间才 `_endManual = true`；「恢复自动」回到
  自动跟随。**级联开关默认 ON**，否则第 1 节后挪会和第 2 节默认时间重叠被校验拦下。

## 课表页交互（用户反复强调，别改回去）
- **不按班级切分**，表格上方永远没有班级切换条。一张表、课程不针对某个班级、不显示导入的班级。
- 空格子点击：有课程就弹滑动选课（`listCourses()` 全量）；一门课都没有才提示，且**无班级时先去建班级**
  （`createCourse` 要求至少挂一个班）。排新课 `lesson.class_id` 取 `CourseDetail.primaryClassIdOrNull`。
  「移出课表」= 只 `clearSlot`，**课程必须留在课程管理里**。
- **课表页没有 FAB**（第 7 轮：遮挡内容）。只有**空白课表**点空格子才给提醒。
- 点空格子 → **对话框** `showCoursePickerDialog`（课程色卡片上下滑动，底部左「取消」右「放进这一格」），不要退回底部抽屉/左右翻页。
- 点有课的格子 → **对话框** `lesson_detail_dialog.dart`：顶部课程色渐变带 + 居中课程名，信息行「图标 + 固定宽标签（左）+
  细线 + 内容居中」淡底卡片，底部左「取消」右「去点名」，次要动作收右上角溢出菜单。
- **「去点名」名单 = 这门课全部班级的并集**（`CourseRepository.classIdsOfCourse` + `StudentRepository.listByClasses`）。
  日期取 `DateUtils.nearestWeekdayDate`。
- 周几文案只有一处来源 `AppLocalizations.weekdayShort` / `weekdayPeriodLabel`（`core/l10n/l10n_extensions.dart`）。
- **`showScheduleSettingsSheet` 是加课类入口集中地**：一键生成作息/作息模板管理/默认作息修改/一键新增课表/拍照导入课表/
  一键清空。弹层里要推页面时**必须先 `Navigator.pop(false)` 再 `await handler()`**——直接 push 会被外层
  `showModalBottomSheet` 吞掉。
- 班级列表点卡片 → `class_detail_page.dart`：抬头名称/年级/班主任/绑定作息，下面人数数字块，再下面学生名单（可增删改），
  另有「这个班的课程」「Excel 导入」。人数走 `ClassRosterStats.of()`。

### 表格骨架：一屏显示 + 自适应缩放 + 横向手风琴
- `class_grid_view.dart` 用 `LayoutBuilder` 量宽高，**禁止写死 `gridDayMinWidth × 天数` + 横向滚动**。列宽 =
  `(可用宽 - gutter) / 天数`，gutter = `min(62, 宽×0.18)`；行高 = `(可用高 - 表头 - spaceS) / 行数`，clamp 到
  `[gridRowMinHeight 46, gridRowStretchMaxHeight 96]`（末尾留白算进可用高，否则多 8px 让整表可滚动）。
- 手风琴：**一个 `AnimationController` 同时驱动列宽插值与详情淡入**，折叠态**只显示课程名**；第一次点展开该列并延迟淡入
  「人数 · 班级」，再点同一格才开详情弹层；点展开列的星期表头收回等宽。列宽两端之和恒等于 `dayArea`。
- `ClassGridView.onLessonTap` 必须是 `Future<void> Function(LessonWithTime)`（课表页要等对话框关掉才返回，grid 在它返回后
  `_collapse()`）。三条收回路径（弹窗取消/点遮罩、点其它空格子、点展开列星期表头）都汇到 `_collapse()`。**不要改回 `void`**。
- 格子配色（第 19 轮定稿）：**整格铺满课程色 + 白色文字**。铺之前一律先过
  `solidFillColor`（`core/utils/color_utils.dart`）—— 它把**过亮**的色按 HSL 压到「白字对比度 ≥ 3.2」为止（只降不升，
  明度有 0.30 下限）。浅蓝 `29B6F6`/黄绿 `7CB342`/亮橙 `FF7043` 直接铺满只有 2.2~2.9，白字会糊。
  折叠态**无描边、无渐变**（左侧色脊已删），展开态与拖拽态靠**白描边 + 同色投影**浮起来。
  **不要再退回「淡渐变底 + 左侧色脊 + 同色描边 + 深色字」那一版**（用户："配色方案我还是不喜欢，最好表格里的颜色能
  做成这种填满"）。空格子隔行深浅交替、「今天」那列泛主色、休息节次一条中性色带；`SizedBox.expand` 铺满。
  **「今天」必须走 `widget.todayWeekday`**（不是 `DateTime.now().weekday`）—— 调休日两者不是同一天，裸用会把底色
  铺到没课的那一列上，和表头的「今天」圆点各说各话。**交换模式下空格子不可点**（`_swapMode` 时 `onTap: null`）。

### 曲线档 `timeline_view.dart` 也必须一屏铺满
同一张表右上角「网格 ⇄ 曲线」切换。
- `LayoutBuilder` 量宽高：gutter 按 `timeAxisGutterMaxFraction` 收，`dayWidth = (maxWidth - gutter) / 7`，像素密度走
  `TimeAxis.fitted(lessons, availableHeight)`（clamp 到 `[pxPerMinuteFloor, pxPerMinuteCeiling]`）。**整条无滚动**。
  回归 `test/widget/timeline_view_test.dart`。
- 课程块 `FittedBox` 缩放、最小高 14.0；文本必须先按列宽换行再缩放（否则 7 列时字缩到 4px）。
- 课程块配色与表格档**同一条口径**（第 19 轮）：`TimelineView.courseColors`（由 `_ScheduleData.courseColors` 供）
  给出「课程自选色 → 班级色 → 主题兜底」，再统一过 `solidFillColor` 铺满 + 白字。**这里曾经只读 `lesson.classColor`
  且用 `int.tryParse` 裸转** —— 后果是"改了课程色只有表格档跟着变"，改配色时别再各写一份。
- **日程**：`TimelineView.events` + `_EventMarker`。收起态只有玫红色块 + 标题；**点一下**在该块右上角浮出
  `_EventDetailPanel`（`FractionalTranslation(0, -0.95)`，宽 `_panelWidth = 118`），显示「14:30 - 15:10」+ 标题
  （有地点缀 ` · 地点`）。`endAt` 为空时**只显示开始时间**，不给空尾巴。状态 `_openEventId` + `_toggleEvent()`。
  **不要套 `IgnorePointer`**（要能点）。顶部 `_buildLegend()` 仅在有日程时出现。

## 考勤
- **记录必须长期保存，不随课表变动级联删除**（用户明确要求）。`attendance_record`（v4）的 `lesson_id` 可空 +
  `ON DELETE SET NULL`，冗余 `class_id / course_id / weekday / period_index / start_time / end_time / course_name /
  class_name` 快照列；`recorded_at` 是首次标记时间（重复点名只刷 `updated_at`）。写入走
  `AttendanceRecord.forLesson` + `AttendanceRepository.mark(...)`；查询一律 LEFT JOIN + `COALESCE`。
- 状态是**平铺胶囊** `AttendanceStatusStrip`（`attendance_status_strip.dart`），**不要退回「点击循环切换状态」**；
  点整行 = 记出勤。宽度常量 `AppConstants.attendanceStatusStripWidth`（表头「考勤」列也用它对齐）。
- **七态** = 日常五态 出/迟/早/缺/假 + 长期两态 **休学/免修**。`AttendanceStatus.dailyChoices` / `longTermChoices` /
  `choices`；`.next` 是「日常五态环 + 休学⇄免修小环」；`isAbnormal` 排除长期状态。`attendanceStatusChoiceCount = 7`、
  `attendanceLongTermCount = 2`、`attendanceStatusChipWidth = 27.0`、`attendanceLongTermGroupGap = 6.0`。颜色
  `AttendancePalette.suspended` / `.exempt`。
- **休学/免修是「课程级长期状态」**：`student_course_status` 表 + `CourseStudentStatus`（`[startDate, endDate]`
  闭区间，跨度 `longTermStatusDays = 180`）。一次点击生效 180 天。命中者在这门课里**自动
  沉底**（`compareRosterStudents` 里长期状态排最后）。API：`activeCourseStatuses` / `courseStatusesForStudent` /
  `setCourseStatus` / `clearCourseStatus`。
- **休学 ≠ 免修（第 16 轮改）**：休学 = 完全不来，**锁死日常五态与免修胶囊**，唯一出口是再点休学胶囊 → 「复学」确认
  （`attendanceResume*` 键）；免修 = 免修这门课但仍会来上课，**只作角标、不锁日常五态**（迟到早退照常标）。
  实现：strip 新增 `activeLongTerm`（与 `status` 并列，分别高亮长期/日常胶囊）；`locked` 只在「休学」时为真；
  `_effectiveStatus` 只对休学返回长期状态；高风险/异常摘要也只把休学当「不在点名范围」、免修照常累计。
- **名单按班级分组**：抬头是**班级横带** `ClassGroupBand`（`features/attendance/class_group_band.dart`，**公开**
  组件 + 独立测试，高 `rosterGroupBandHeight = 42.0`）。**不要**搬回页面当私有 `_ClassGroupBand`——私有类测不到，
  而横带是全页最挤的一行。名单是 `_RosterRow` / `_RosterGroup` 扁平序列 + `ListView.builder` 懒构建。班内排序纯函数
  `compareRosterStudents(a, b, {mode, direction, isLongTerm, statusIndexOf})`（单测
  `test/unit/attendance_roster_sort_test.dart`）。排序状态**所有班共用一份**。有效状态 `_effectiveStatus`：长期状态 >
  当天记录 > 默认。
- 日历标记是**进度圆环**（`day_attendance_ring.dart`）：`visible = hasLesson || hasRecord` —— **没课也没记录才
  不画**。① 有课没点名：只有一圈**淡圈**（轨道色 `alpha 0.55`）；② 点过名：红色圆弧按 `AttendanceDayStat.rate`
  （**出勤率 = 出勤人次 ÷ 应点名人次**，应点名含合班课全部班级的人）填充，底下一条实色淡轨道托底。数据源
  `dayStats({from, to, teacherId, weekdayOverrides})`，考勤页用 `_statsFrom/_statsTo` 缓存 +
  `_refreshRingStatsQuietly()`（**统计失败只记日志**，不能把成功保存报成失败）。
- **出勤摘要的复制格式**（第 26 轮用户规格，`attendance_page._buildSummary` + 可单测纯构建器
  `features/attendance/attendance_summary.dart` + `test/unit/attendance_summary_test.dart`）：
  `10月26日（周一）08:00-08:45，数学，应到：45人。实到：42人，异常出勤：迟到：2人，高一1班：张三、李四；请假：1人，高一1班：王五`。
  **头部永远在**（没异常时复制的就是头部本身）；**应到**=名单总人数剔除休学（免修的仍会来，照常计），
  **实到**=只算点「出勤」的（未标记按默认状态「出勤」算，与名单行显示一致——用户第 26 轮明确定死的口径）；
  异常段「状态→班级」两级分组、**班级名只出现一次**，状态间「；」班级间「，」，状态按 `choices` 顺序；
  休学不计应到但报进异常段。旧格式「迟到：高一1班 张三、高一1班 李四」（班级名跟着每个学生重复）是本轮修的
  bug。l10n 用 `attendanceSummary*` 五键；`summaryNoAbnormal` 已删（没有独占展示位了，**别把它加回
  `NEW_KEYS`**——第 26 轮实测 DROP 与 NEW 打架会把删掉的键复活）。
- 设置页「课表与名单」分组顺序（第 22 轮起）= **学生名单 → Excel 批量导入学生名单 → 班级管理 → 课程管理**。
  拐点：这一组**不再装**级联开关与节假日三条（都进系统设置页了）；「学生名单」被提到第一位（老师进设置页
  多半是看名单，导入是低频动作）。「作息模板」入口仍在课表页 `showScheduleSettingsSheet` 的 `onManageTemplates`
  （保留是为还能建「错峰课表」第二套作息，别让 `TemplateListPage` 变死代码）。设置页默认状态下拉只用
  **日常五态 + 未标记**，现在这一条在 `system_settings_page.dart` 里。
- **设置页第一页的结构**（`features/settings/settings_page.dart`）：课表与名单 → **系统设置（单条入口）** →
  显示与语言 → 关于（全面课表计划 / 检查更新 / 更新说明 / 开发者；「技术栈」已删）→ **底部品牌彩色卡**
  （`_buildHeader`，顶部间距从 `spaceL` 改成 `spaceXl`）。系统设置页是 `features/settings/system_settings_page.dart`，
  顺序：未记录日期的默认状态（单行）→ 调休(节假日与调休 / 自动获取节假日安排 / 节假日数据) → 通知权限
  (通知权限 / 前往系统设置开启 / 提前提醒分钟数 / 立即重算提醒) → 时间列级联更新（单行）→ 清空数据(2)。
  该页 `_checkPermission` **必须 try/catch**：`NotificationService.checkPermission()` 内部先 `initialize()`，
  插件不可用时**会抛**，不兜就把副标题永久卡在「加载中」。统计设置页入口挪到工具箱「教学成果」页
  `SectionHeader.trailing` 的齿轮；拍照生成课表只在课表页 / 课程页出现。

## 表单与名单（单一实现）
- 班主任一律取「所属班级」，**不往 `student` 加列**；表单里只读展示、随班级联动。班级删除按 `info.studentCount` 选
  文案（>0 用 `classDeleteConfirmWithStudents(count)`）。
- 课程表单「上课班级」走**弹层多选**（`_ClassPickSheet`，带各班人数与班主任），不要平铺成 FilterChip。
- **Excel 导入名单不做二次确认**（用户规格）：选文件 → 解析 → 直接入库 → `pushReplacement` 到 `StudentListPage`；
  只有「全是错误行」或「一行都没读到」才停在本页。导入口必须自带防线 `StudentRepository.existingRosterKeys()`
  （键 `rosterKey(class_id, name)`，**同班同名视为同一人**）拦重复行、状态记 `skip` 并报出来——否则误选同一文件两次
  名单整份翻倍。改这块连带跑 `test/unit/schedule_authority_test.dart` 的导入去重用例。明细预览默认折叠
  （`importDetailToggle`），主按钮固定在**顶部**。
- 学生/班级表单各只有一份：`showStudentFormSheet` / `showClassFormSheet`。名单页、班级详情页、班级列表页全部复用，
  禁止复制私有 `_StudentForm` / `_ClassForm`。`StudentAvatar` 也在前者里。
- xlsx 兼容：`lib/data/services/xlsx_repair.dart` 修 `<numFmts>` 里的非法内置 id（WPS/老 Excel 把 41/42/43/44 再
  声明一遍 → `custom numFmtId starts at 164 but found ...`）。解析统一走 `ExcelService.decodeWorkbook`。

## 跨 Tab 与导航
- **跨 Tab 只能走 `AppNavigationState`**：四 Tab 是 `MainShell` 的 `IndexedStack` 平级子页，无 Navigator push 关系。
  `openAttendance(AttendanceRequest)` 同时切 Tab 并投递意图，考勤页 `consumeAttendance()` 后自行定位（同一请求只生效
  一次）。定位日期用 `DateUtils.nearestWeekdayDate`。
- 典型踩坑：设置页建好课程，回课表点空格子仍提示「还没有添加课程」；另有一层兜底是 `courses` 为空时先 `_load()` 再判定。
  见 `SchedulePage._onNavigationChanged`。

## 节假日与调休
- **两个正交维度绝不能合并**：`DateTime.weekday`（天然星期几，永不变）vs `CalendarDayKind { workday, weekend,
  holiday, makeupWorkday }`（国家安排的放假/上班属性）。周六调休上班正是「两维不一致」的产物。
- **数据源两层：远程优先、内置兜底**：① `data/services/china_holiday_calendar.dart` 内置常量表（国办年度通知逐条
  抄录：私有 `_Range`/`_Makeup` + `_ranges`/`_makeup` + `_expand()` 铺成 `Map<String, ChinaHoliday>`），
  `builtinYears = {2025, 2026}` 是**出厂兜底**；② **联网取回的年度缓存**（`holiday_day` 表）补内置表没有的年份。
  `infoOf(date)` = `_remote[key] ?? _builtin[key]`。`overrideWith(table)` / `resetOverride()`（**单测
  setUp+tearDown 必须调**，静态状态会串）。`coveredYears` 现为 **getter**（并集），**不再是 `const`**。两边都查不到
  回落「周六日休息」，表外年份 UI 走 `holidayOutsideCoverage` 提示。
  **不做「读手机自带日历」**：国产 ROM 调休数据不一定进 CalendarProvider；事件标题无标准只能猜；iOS 的 Apple
  「中国大陆节假日」**只标放假、不标补班**；还要多要权限。
- **「调休那天上周几的课」必须由老师确认，不能猜**：国务院只规定哪天上班，**没说补班那天上星期几的课**。故
  `holiday_shift_YYYY-MM-DD` 存 `app_settings`，值 `'1'..'7'` 或空串（=不调整）。
  `HolidayService.labelWeekdayOf(date, overrideWeekday)` 里**只有 `makeupWorkday` 才允许被覆盖值改**，其余一律返回
  天然 weekday（并 `clamp(1,7)`）。`holidayLastShift` 记住上次选择做弹层预选。`todayMakeupWorkday()` **先查开关、
  再看 dayOf 结论**，否则开关关掉还弹假提醒。
- **课时结算走日历而非 weekday**：`TeachingInsightService.load()` 先取 `HolidayService.weekOf(weekStart)`，再按
  `lesson.weekday` 分桶，然后 `for (day in holidayWeek.days) { if (!day.hasClasses) continue;
  total += byWeekday[day.labelWeekday].length; }`——**放假不计、调休上班日按 `labelWeekday` 取那天课表**。
  `HolidayWeek.hasAdjustment` 只认 `holiday` / `makeupWorkday`（否则每周末都显示调休条）。
- 总开关 `SettingKeys.holidayAwareEnabled`（默认 `'1'`，设置页「级联开关」下面一条）。关掉后调休提示与日历着色退场，
  但**老师已确认的映射不清空**。
- 落地：`schedule_page.dart` 提醒条 `_buildMakeupBanner`（`scheme.tertiaryContainer` + `Icons.swap_horiz_rounded`，
  副文案按 `shiftOverridden` 分支，右侧「设置/编辑」）；`toolbox/holiday_shift_sheet.dart` 的
  `showHolidayShiftSheet(...)`（七 chip +「不调整」chip，`HolidayShiftChoice{final int? weekday;}` 包装以区分「取消」
  与「不调整」）；`toolbox/calendar_page.dart`（`holiday` → `scheme.error` +「休」角标，`makeup` → `scheme.tertiary`
  +「班」角标，配 `holidayLegend` 图例）。日历格固定 **42 天（6×7）**：`AppConstants.calendarGridDays` +
  `calendarCellAspectRatio`，避免翻月高度抖动。
- **`await` 不能写在弹层参数里**（`suggestWeekday: await _holidays.lastShift()`）→ `use_build_context_synchronously`。
  先 `final x = await ...; if (!mounted) return;` 再弹层。
- **`holiday_day` 表（v7，纯加表 `_migrateV6ToV7`）**：`date` 主键 / `kind` / `name` / `year` / `source` /
  `fetched_at`，无外键，索引 `idx_holiday_year`。**只存有「国家安排」含义的日子**（`holiday` + `makeupWorkday`）——
  普通工作日/周末看 `weekday` 就能推，存进去只会跟内置表抢解释权。`HolidayRepository`：`loadAll()` 全读、
  `cachedYears()`、`replaceYear()`（先删后插同事务）、`clear()`；**空数据不写库**，免得「拉到空表」清掉已有缓存。
- **远程源可插拔**：`data/services/holiday_remote_source.dart` 的 `HolidayRemoteSource` + `TimorHolidaySource`
  （主源，`timor.tech/api/holiday/year/{年}?type=Y&week=Y`，`type` 段一次给全四态 0 工作日/1 周末/2 节日/3 调休）+
  `HolidayCnSource`（备源，jsDelivr 上 `holiday-cn` 静态 JSON，只有 `isOffDay` 两态）+
  `ChainedHolidaySource.standard()` 串联。**「这一年还没公布」必须返回空结果、不要抛异常**——上层靠这个决定 3 天
  还是 30 天后再试。
- **解析器必须是纯函数**（`parseTimorYear` / `parseHolidayCnYear`），单测喂 JSON fixture。两个坑：① `type` 段必须
  **先**吃（它认得调休），`holiday` 段用 `putIfAbsent` 只做兜底——反过来会把调休上班日整个丢掉，而那正是最要紧的
  一天；② 响应含中文节日名，**必须 `utf8.decode(response.bodyBytes)`**。
- **节流全靠纯函数 `HolidaySyncService.shouldFetch`**（单测覆盖）：从没试过 → 试；`missingYears` 空 → 只按 90 天
  复查；上次失败 → 6 小时；上次成功但仍缺年份 → **缺「今年或更早」就不管几月都按 3 天追**，只缺「明年」才看
  `inPublishWindow`（10 月起）→ 窗口内 3 天 / 窗口外 30 天。负间隔（系统时间往回调）一律放行，否则被永久卡住。
  口径：**国务院一般每年 10 月下旬~11 月中旬发布次年安排**，**不是「每年 1 月 1 日就有」**。
- **启动时序**（`app_dependencies.dart`）：`await holidaySync.bootstrap()`（纯本地读库注入，必须等）→
  `unawaited(holidaySync.refreshQuietly())`（**故意不 await**，别卡启动；绝大多数启动 `missingYears` 为空，
  `shouldFetch` 直接 false，压根不发请求）。`refreshQuietly()` 绝不外抛。
- **`HolidaySyncService` 是 `ChangeNotifier`**：后台拉到数据后 `notifyListeners()`；日历页 `context.watch` 即可，
  课表页必须走 listener（`_bindHolidaySync` → `_load()`）——那里要**重算** `_makeupToday`。非订不可的场景：**首次
  安装又正好跨年**（2027-01 装 App，内置表只到 2026）。
- **第 17 轮：调休映射要「看得见」，而且用的地方必须是同一个口径。** 上层统一按
  `map[date] ?? date.weekday` 解析，`HolidayService.shiftMap({from, to})` 一次 `LIKE` 把区间内**所有**已确认的调休日
  读回来（`map` = `"YYYY-MM-DD" → 实际执行 weekday`，**只收 `makeupWorkday` + 老师选过的**；总开关关掉直接返回空表）。
  它存在只为性能：考勤页圆环一次算 42 天，逐天 `shiftOf` 就是 42 次 query。底层
  `SettingsRepository.readByPrefix(prefix)` 的 SQL 是 `key LIKE ? ESCAPE '\'` 且参数经 `_escapeLike` 转义 ——
  **`holiday_shift_` 里的 `_` 在 LIKE 中是「任意单字符」通配符，不转义会误命中 `holidayXshiftY...`**。
- **三处必须吃这个映射，漏一处就是「界面显示当天没课」**：① 考勤页取当日课程（`_loadDayLessons`，原来裸用
  `DateUtils.isoWeekday(_selectedDate)`）；② 圆环的应点名（`AttendanceRepository.dayStats(weekdayOverrides:)`，
  原来按 `day.weekday` 查 `expectedByWeekday`，调休日会查到一个空圈）；③ 课表页表头「今天」落列
  （`ClassGridView.todayWeekday`，缺省才回落 `DateTime.now().weekday`）。**新增第四处前先回来读这一条。**
- **考勤日历的标记共四样（第 18 轮定稿）**：① `CalendarMark.colorOf(kind, scheme)` 决定的小圆点 —— **放假 =
  红（`scheme.error`）、调休上班 = 紫（`scheme.tertiary`），`weekend` / `workday` 一律 `null`**；② 上面那条进度圆环
  （有课未点名 = 淡圈、点过名 = 红弧）。**四种标记都在日历下方那行图例里说明**。
  实现集中在 `features/attendance/calendar_marks.dart`（`CalendarMark` + 公开的可测组件 `AttendanceCalendarLegend`），
  `_buildDayTile` 只负责摆位置：周视图并进「周X」那一行（不占高度），月视图在顶部留 **6px 固定**标记带
  （固定高度是为了有/无标记的格子一样高，网格不参差）。总开关关掉时传 `null` 进去 → 一律不标。
  **工具箱日历的红/橙配色与这里不同是有意的**（那页格子有「休 / 班」文字兜底），不要"统一"掉。
- **考勤日历不再有长按提示（第 18 轮删）**：老师反馈长按命中率低，而且标记语义自解释。`_dayHint(day, stat)`、
  `_shifts` 字段（`shiftMap` 仍然要为 `dayStats(weekdayOverrides:)` 保留，只是不再存进 state），以及
  `attendanceHolidayHint` / `attendanceMakeupHint` / `attendanceMakeupPending` / `attendanceRingRate` /
  `attendanceRingNoRecord` 五个键**一并作废**——走 `add_l10n_keys.py` 的 `DROP_KEYS`；脚本现在会把 `@key`
  占位符元数据一起 pop，免得 arb 里留下孤立的 `@xyz`（gen-l10n 会当成"有元数据却没文案"）。标记的含义改由
  日历下方那行图例承担 —— 四项，按顺序对应 `CalendarLegendGlyph.dot`（放假）/`.dot`（调休上班）/`.ring`
  （有课未点名）/`.arc`（出勤率），文案键 `attendanceLegendHoliday` / `attendanceLegendMakeup` /
  `attendanceLegendNoRecord` / `attendanceLegendRate`。**改标记颜色/可见条件时必须同步改图例**。
- **考勤页回切要刷新**（`IndexedStack` 切回来既不 `initState` 也不重读库）：`_lastTabIndex` + `_reloadIfReturned()`
  照抄课表页的做法，只 `setState` 重算「开关 + 圆环 + 当日课程」（`_refreshHolidayContext`），**不置整页 `_loading`**。
  `_consumePendingAttendance()` 改成**同步返回 bool**（是否消费了「去点名」请求），有请求时跳过回切刷新，免得
  `_locateTo` 与本方法各加载一遍、`_selectedDate` 交错。
- **课表表头的两个角标**（都在星期文字**右边**一个 5px 圆点，不占列宽）：今天 → `scheme.primary` 点 +
  `primaryContainer` 胶囊底；本周调休落在这一列 → `scheme.tertiary` 点 + 淡 `tertiaryContainer` 底 + 长按 Tooltip。
  优先级 `今天 > 调休 > 展开列`。数据由 `schedule_page` 在 `_load()` 里算好（`_todayLabelWeekday` +
  `_makeupColumns`，后者只收 `shiftOverridden` 的调休日，落点写成 `labelWeekday: HolidayDay`），文案在 build 里用
  `gridMakeupHint(date, weekday)` 拼（`date` 用 `_monthDayLabel` 的 `MM-DD` 短格式）。
- **`HolidayName` → 文案只有一份**：`core/l10n/l10n_extensions.dart` 的 `AppLocalizations.holidayName(name)` 扩展
  （原 toolbox_page / calendar_page 各抄了一份 switch，已删）。同类先例是 `weekdayShort`，**新增枚举文案一律加到这里**，
  不要在页面里再写 switch。`core/` import `data/models/china_holiday.dart` 是既有分层惯例（`theme_controller` 也 import
  `data/repositories`），不算越界。

## 日程与统计
- **日程重复周期只有一个判定入口**：`ScheduleEvent.occursOnWeek(weekStart)`（纯函数）：单次只在自己那周、每周都
  发生、隔周隔着发生、每月看「这一周有没有开始日的天号」。课表页、错峰课表、日历页都调它。`EventRecurrence` 的
  storageKey 就是枚举名。
- **统计页筛选按课程、不按班级**：下拉是「全部 + 课程」；出勤率折线是多课程曲线（`attendanceRateSeriesByCourse`
  一条课程一条线，`_linePalette` 轮转色 + 图例）。`riskRanking`/`exportSummary`/`abnormalDetails`/
  `attendanceRateByCourse` 都带 `courseId` 可选参。
- **考勤「复制」只复制异常**（非出勤），复制前弹 `_SummaryDialog` 展示内容再复制；日历圆环用 `_applyRingDelta` 同步
  增量更新（**别退回整月重算**，那是「ring 延迟」的根因）。
- 工具箱是 `PageView` 两页（工具 / 成果）+ 底部 `_PageHint` 圆点；卡片按压缩放用 `SquishyTap`（原点 = 手指点 +
  elastic 过冲回弹），成果页包 `HeartBurst`（点哪儿爆心）。**工具页第 19 轮从六张卡删到四张**
  （统计 / 待办 / 专注模式 / 日程安排，2×2 正好排满）；这四张的色相**逐个写死**
  `ToolCardTone.blue / violet / rose / green`，**别再按下标取 `ToolCardTone.all`**（那是六色色板全集，按下标会跳号）。
- **第 19 轮删掉的三块功能（用户：用得不多）**：① 快速笔记（`note_list_page` / `note_editor_page` / `NoteRepository`
  / `note` 表）；② LLM 提供商（`llm_provider_page` / `LlmProviderRepository` / `LlmService` / 设置页「智能能力」
  整组 / `llm_provider_config` 表）；③ 「私人清单」卡片（`general_todo_page`）——**它只是「待办」页「通用待办」Tab
  的重复入口，功能没删**，手动待办仍在 `TodoPage` 第二个 Tab 里。顺带把卡片文案改准了：`toolTodo` → 「待办」、
  `toolTodoDesc` → 「智能待办与通用清单」。删表走 v8 迁移（见 `schema.dart` 的 `_migrateV7ToV8`）。

## 工具箱「每日一句」大卡片（第 21 轮）
- 位置：工具箱**第 1 页四张工具卡下面**（`toolbox_page._buildTools` 末尾 → `quote_card.dart`）。只在这一页，
  成果页没有。
- **语料两份，叠加**：内置 `assets/data/quotes.json`（87 条，已在 `pubspec.yaml` 的 `assets: assets/data/` 注册；
  改句子只改这个文件）+ 应用文档目录下同名 `quotes.json`（可选，存在就追加）。两者都读不到 → 卡片整块 `SizedBox.shrink`
  **不留空壳**；单条 JSON 写坏只跳过那一条（`Quote.tryParse` / `Quote.parseAll` 是宽容解析，别改成抛异常）。
  测试 `test/unit/quote_service_test.dart` 里有一条会**直接读磁盘上那份 JSON**，改路径要同步 pubspec。
- **抽句不许连着重复**：`QuoteService.pickIndex(length, last, random)` 在"剩下的 n-1 条"里抽再映射回原下标，
  别退回"抽到一样就重抽"的循环。`QuoteService.shared` 是全局唯一实例（缓存 + `_lastIndex` 都挂它身上），
  **别在 widget 里 new 一个新的**，否则每换一个页面就重置"上一句"。
- **换句时机三处**：点卡片（`QuoteCard._roll`）、切回工具箱 Tab（`_onNavigationChanged` → `_quoteSeed++`）、
  从第 2 页滑回第 1 页（`onPageChanged` 里 `index == 0 && _page != 0`）。信号走 `rerollToken` 自增整数，
  不要改成回调 / GlobalKey。
- **配色不许写死**：底色 = `Color.lerp(surface, primary, 0.10|0.20)` → `Color.lerp(surface, tertiary, 0.07|0.16)`
  的斜向渐变（暗色主题取大的那个比例），六套主题自动对上。正文用 `onSurface`、出处用 `onSurfaceVariant`，
  **对比度不受染色影响**。
- **排版整条居中**（用户第 21 轮追加要求："字体居中吧，轻松一点，不要太刻板"）：引号封面 → 正文 → 出处 →
  「轻触换一句」四行都居中；正文块 `minHeight = 84`（≈两行半），换句时卡片高度基本不动。有一条 widget 测试
  守着 `TextAlign.center` 和"卡片高度 180~215"这两条口径，**别改回左对齐**。
- 长按卡片 = 「语录来源」弹窗（条数 + 自定义文件路径 + 复制路径）。这是"我想再往里加句子"的唯一出口，
  别删。

## 全局 UI / 动效
- **动效时长/曲线只有 `AppMotion` 一个来源**。按下缩放 = `instant`(100ms) + `softSpring`；位移用 `expressive`，
  颜色/透明度用 `effects`。可用时长：`instant 100 / quick 180 / wheelSnap 200 / scrollSettle 120 / standard 300 /
  springMedium 500 / springSlow 700 / pageTransition 420 / listStaggerStep 45 / listStaggerCap 600 / dialPointer 620 /
  pulse 1400`（**没有 `fast`**）。形状走 `AppRadii`（stadium / squircel 22 / sheet 30 / dialog 28 / tile 14 /
  small 10 / inner 16），禁止硬编码圆角。
- **过冲曲线只能用于位移/缩放**：`expressive`(0.34,1.56,0.64,1) / `softSpring`(0.2,1.25,0.4,1) 会越过 1。一旦动画
  lerp `boxShadow`/`border.width`，`BoxShadow.lerp` 会把 `blurRadius` 算成负数 → debug 崩。
- **`FilledButton`/`ElevatedButton`/`OutlinedButton` 不能直接放进 `Row`**（尤其和 `Spacer` 并排）：`app_theme.dart`
  给它们设了 `minimumSize: Size.fromHeight(52)`（宽度 infinity），`Row` 给非 flex 子节点无界宽度约束 →
  `BoxConstraints forces an infinite width`。需贴边自适应时就地覆盖
  `style: FilledButton.styleFrom(minimumSize: const Size(0, 48))`。
- **所有 SnackBar 一律 2 秒**（`snackBarDuration` 与 `snackBarLongDuration` 同为 2s）。用户明确否掉「长提醒」：需要
  用户做决定的内容走弹窗或常驻入口。「黑框」来自全局 `snackBarTheme`，别在调用处改样式。
- **底色只用 token 显式赋过值的两档**（`surface` / `surfaceContainer`）：`surfaceContainerLow/Lowest` 是 Flutter 默认
  基线色（带紫灰），在「樱花粉」「晨曦暖橙」里会脏。
- **工具箱彩色卡** `ToolCardTone`（`core/theme/app_colors.dart`，`@immutable`，字段 `key`/`light`/`deep`，
  `gradientFor(Brightness)` 暗色下 `Color.lerp(..., Colors.white, 0.10/0.06)` 提亮）。六色色板：`blue #446DC6/#34569F`、
  `violet #7E60BB/#61459C`、`rose #C04A74/#9E355C`、`amber #A5691A/#8A5410`、`green #377E61/#29674D`、
  `teal #2E7B96/#21607A`。色板规则（有单测压着，`china_holiday_test.dart` 遍历 `ToolCardTone.all`）：六色相**相对亮度
  0.162~0.182（spread < 0.04）**、**白字对比度 > 4.4:1**、key 唯一且两端色不同。
  ⚠️ **`ToolCardTone.all` 是「色板全集」，不是「工具箱有几张卡的顺序表」** —— 卡片第 19 轮从六张删到四张，
  色板与那几条单测都没动，别把两者绑在一起（改 `all` 会连色板护栏一起挂掉）。卡片是 `DecoratedBox` +
  `LinearGradient` 实色渐变（**不再用 AppCard 浅底**），图标块 `Colors.white.withValues(alpha: 0.22)`。
  **改色必须重算明度与对比度**。

## 机械表盘（只有一套实现）
`core/widgets/dial_time_picker.dart`：内圈 12 个小时数字（1~12，12 点正上方），外圈 12 个分钟刻度（00/05/…/55），
**禁止再加回「时/分」分段模式**。点内圈即定小时并自动把焦点交给外圈；`DialTimeMath` 负责 12/24 换算（可单测，别内联
算）。12 小时表盘必须配 上午/下午。点击判定在 `_DialFace._handleTapUp`：按到圆心距离分内外环，**两圈都能整环点**，
不是只有数字小圆点可点。指针：短针指内圈、长针指外圈，各自 spring 旋转。

## 拍照识别课表（本机离线 OCR，不接 AI/LLM 服务商）
- **用户明确要求「不需要 ai 或者 llm 提供商」**，硬约束。路线：`相机/相册（image_picker）→ 本机 OCR 出「文字 +
  归一化包围盒」→ 本地几何规则还原表格 → SQLite`。依据是**课表是结构化表格**，不需要语言模型。
- **分层不可合并**：`schedule_ocr_types.dart`（纯类型，**不 import 插件**）→ `schedule_ocr_parser.dart`（**纯 Dart
  解析层，核心资产**，17 个单测压着）→ `schedule_ocr_service.dart`（引擎层，可插拔 `OcrRecognizer`，默认
  `UnavailableOcrRecognizer` 抛 `OcrEngineUnavailable`，**不许静默返回空列表**——那会让用户以为「照片拍得太差」）→
  `schedule_ocr_import_service.dart`（草稿 → 课程 + lesson 落库）→ `features/management/course_ocr_page.dart`。
- **引擎当前未接入**：`pubspec.yaml` 只有 `image_picker`。启用时加 `google_mlkit_text_recognition`（Android 完全
  离线）/ 系统 Vision（iOS），实现 `OcrRecognizer` 后 `setupRecognizer(...)` 注入，**解析规则一行都不用改**。
- **机型三档**（`_DeviceSupportCard` + l10n `ocrDevice*`）：**Android（小米/OPPO/vivo）**可用——**有 GMS 走 ML Kit，
  无 GMS 必须回落系统识别**（国行机 GMS 常缺失）；**华为鸿蒙 HarmonyOS 暂未适配**（当前明确提示走 Excel / 手动
  排课）；**iOS** 预留在 `VNRecognizeTextRequest`。
- 解析算法四条硬规则：① **周几必须按最长别名判定**（`indexOf` 式首命中会让「周日」被「周一」抢走）；② **节次识别
  前先 `replaceAll(_timeRangePattern, ' ')`**，否则 `08:50-09:30` 里的 50/09/30 会被裸数字规则吃成节次；裸数字只认
  「整行就是一个数字」；③ **行归属用中点分界**（对不均匀行高宽容），且**首尾锚点外留「半行」容差**；④
  **`_noiseWords` 绝不能放「早读/自习/晚自习/升旗」**——它们在国内课表里是真占一节的条目。
- **`buckets` 嵌套 Map 的键序必须写进注释**：`putIfAbsent(row).putIfAbsent(column)` 的键序是 **[节次][周几]**，组装
  时反着读会把「第 2 节」写成「第 1 节」（踩过）。
- `CropSelector`（**公开组件，有 widget 测试**）：图片按 `contain` 铺进可用空间，屏幕像素与图片比例之间差一个缩放
  系数，**所有指针事件必须先过这个变换**，否则手指与框错位。对外只吐归一化 `Rect`（0~1），解析层因此与分辨率无关。
  `imageSizeProvider` 可注入（`decodeImageFromList` 在 `flutter test` 的 fake-async 里永不 resolve）。
- 导入策略：**课程按名字复用**（同名不重复建，保留已有配色）、**默认只补空格子**（`overwrite: false`，照片识别必有
  错，宁可少排也不能悄悄改掉老师手工排的课）。
- **语音助手（结论：能做但暂不做）**：「平台集成」而非「app 内开发」。唤起 app：Android 加 `intent-filter` +
  `MainActivity.kt` 读 `intent.action/extras` & MethodChannel 递给 Dart；iOS 走 SiriKit / App Intents。端内 ASR 要用
  系统 `SpeechRecognizer` / `SFSpeechRecognizer`（离线看机型）或云端 ASR（**违背「不接服务商」**）。**要做先做
  「唤起 + 预填」，不要一上来做端内 ASR。**

## 专注模式（第 23 轮重做，动之前必读）

初衷不是"做个番茄钟"，而是用户提的那个问题：**玩手机会把注意力抢走，重新回到专注要花很久**。
所以重点在"这段时间屏幕不给你用"，其余全服务于"让人愿意坚持到最后一秒"。

### 结构

`lib/features/toolbox/focus/` 下一个文件一件事：`focus_clock.dart`（纯计时，可单测）、
`focus_controller.dart`（状态机 + 快照）、`focus_presets.dart`（三级分类）、
`focus_duration_wheel.dart` / `focus_dial.dart`（控件）、`focus_setup_view.dart` /
`focus_running_view.dart` / `focus_exit_sheet.dart` / `focus_done_view.dart`（四屏）、
`focus_session_store.dart`（快照落库口）、`focus_lock_service.dart`（原生通道 Dart 侧）。
原生在 `android/.../FocusLockChannel.kt`，`MainActivity` 里注册（**传 `this` 不是
`applicationContext`**：`startLockTask` 是 Activity 的方法，窗口标志也只挂在 Activity 上）。

### 红线

- **计时一律墙钟口径**。只记「已结算时长 + 当前段起点」，剩余时间每次用传进来的 `now` 现算。
  **禁止"每次 tick 减 1 秒"**：定时器抖动、掉帧、被系统延后都会**永久沉淀**成误差。
  旧实现 tick 200ms + 每次减 1 秒 → 25 分钟的专注 5 分钟就"完成"了（快 5 倍）。
  `FocusClock` 的每个方法都收显式 `now`，单测喂虚拟时间轴，不用等真实时间流过。
- **`started_at` 必须是开始那一刻**，不是结束时刻 —— 教学成果页按它落在哪一周汇总，
  写成结束时刻会让跨零点的那一节整段算进第二天。**`duration_minutes` 是实际投入**：
  跑满 = 计划时长，中途放弃 = 已坐了多久。统计**只汇总 `completed = 1`**。
- **只有专注态锁屏**。暂停与休息**一律不锁**（否则连水都喝不上）。
  休息段靠 `FocusController.isBreak` 标记，它**必须进快照** —— 否则 App 被杀后恢复时
  会把一段 5 分钟的休息当成专注，把屏幕莫名其妙锁上。
- **休息段不写 `focus_session`**：那是休息不是专注投入，记进去等于给"本周专注次数"灌水。
- **两档锁定，绝不假装成功**。基础档 = 沉浸全屏 + `FLAG_KEEP_SCREEN_ON` + 拦返回，
  任何手机都能用；增强档 = 系统「屏幕固定」(`startLockTask`)，**先做后验**：
  调完立刻读 `ActivityManager.lockTaskModeState`，没进去就返回 false 并如实弹提示。
  普通 App **做不到"绝对锁定"**（那要 Device Owner，得用 adb 设受管设备）。
- **`label` 落库存稳定 id**（`meditation` 这些），显示时先查 l10n、查不到再回落原文。
  `category` 单独存 `health` / `work` / `life`：名字是给人看的会变，类别是给统计用的不该变。
  控制器与界面之间的口径 = 字符串 id；要 `FocusCategory` 枚举就 `fromStorage()` 转。
- **快照的 `segmentStartMs` 必须是这一段真实的起点**，不许图省事写 `DateTime.now()` ——
  那样每次落盘都把起点往后挪，等于悄无声息地抹掉已经专注的那段时间。
- **两个刷新档位别合并**：`progressListenable` 每帧（给环），`displayedRemaining` 只在
  秒数真变了才通知（给数字）。让数字跟着 60fps 重建是白烧电，而锁屏专注时电就是命。
  背景渐变同理，订阅**秒级**的 `displayedRemaining` 而不是每帧进度。
- 庆祝动效**一次性播放**，别用 `repeat()`：循环动画会让 `pumpAndSettle` 永远等不到静止，
  组件测试没法写（项目里 `PulseLoading` 就是这个坑）。

### 界面约束

- **准备态必须一屏装下、不许纵向滚动**（第 27 轮用户实测反馈："比一页还长，最好放在一页上"）。
  411×850（主流安卓逻辑尺寸）下 `ListView.maxScrollExtent` 必须为 0，
  `test/widget/focus_mode_test.dart` 有专门一条盯着。为了腾出高度砍掉的三样：
  1. **预览环整个删除**（原来 170px）—— 它里面的 `00:25:00` 和下面滚轮**完全重复**，
     圆的视觉主场是专注态那个倒计时，准备态不需要；
  2. **预设胶囊改单行横滑**（`SingleChildScrollView` 横向 + `Wrap`）。原来 11 个平铺要
     四行、两百多像素，是"备注占满整页"的主因。横滑里 11 个仍然全在（测试照旧能 `find`），
     只是不再往下叠；带 `ensureVisible` 的 tap 才点得到靠后的项；
  3. **两个开关并成一排**（`_OptionTile`，图标 + 标题 + Switch），「更强锁定」的说明
     改成**开启后**才在下方出现一行 —— 没开的时候解释也用不上。
- 时长是 `00:00:00` **三列滚轮**，范围 1 分钟 ~ 3 小时。拨到 3 小时时**分/秒自动归零
  并回弹**（否则会出现 `03:59:59` 这种被内部钳到 3 小时、界面却写着另一个数的状态）；
  不满 1 分钟**不替用户改数字**，只禁用「开始」并说明原因（硬掰会跟正在滑的手抢）。
- **滚轮绝不能把「自己刚上报的值」当外部改动去 `jumpToItem`**。这是第 27 轮修的
  "滚一格就被拽停、怎么甩都很慢"的根因：滚一格 → 上报 → 页面 `setState` → 新值回灌 →
  `didUpdateWidget` 里三列 `jumpToItem` → **正在进行的惯性滚动被当场打断**。
  现在用 `_lastEmittedSeconds` 拦回音：值等于自己上次上报的就只同步字段、绝不碰 controller。
  真正的"外部改值"（重置 / 换默认时长 / 休息结束）才归位。
- **触觉反馈发在 `ScrollEndNotification`，不在 `onSelectedItemChanged`**。每过一格就
  `AppMotion.select()` 会让连续滑动时震动串成一片、还把主线程 haptic 排满，手感发涩。
- 滚轮格高用 `AppConstants.focusWheelItemExtent`(40)，**不复用设置页的 44** ——
  格小一点同样的滑动速度能划过更多格，且 40×4=160 才塞得进一屏。
- 专注态：`Stack` 三层（背景渐变 / 环形进度 / 内容）。手势全铺在整屏：
  轻触暂停继续、长按上下滑动调时长（36px ≈ 1 分钟）、双击归零。
  页面用 `PopScope(canPop: !immersive)` 拦返回，**拦下来走的是"劝一句"那条路**，不是直接放行。
- 退出拦截文案必须**先报数字再劝**：「你已经坚持了 X」「距离目标只差 Y」→ 二次确认才放行。
  放行时把这次"未完成"也记下来（`completed = 0`），半分钟以内的不算。
- 成果卡的鼓励语**在完成那一刻选好再当参数传进去**，不要在 `build` 里随机 ——
  那样每次重画都会跳一句，看着像出了 bug。

### 锁定与释放（第 28 轮真事故：完成专注后 App 退不出去）

- **释放必须无条件，不能用"我记得锁过"来决定。** 首次进入「屏幕固定」时系统会弹
  "要固定此应用吗"的确认框；`startLockTask()` 之后**立刻**读 `lockTaskModeState` 仍是
  `NONE`，于是 `enterLockTask` 报失败、页面记成"没锁上"。用户随后点了确认 —— 系统真的
  锁上了；到点释放时 `if (_screenLocked)` 直接跳过 `stopLockTask()`，**整个 App 被钉死**，
  连桌面都回不去。现在的口径：`enterLockTask` 回三态（`unsupported` / `locked` /
  `pending`），而 `_releaseLock()` **一律**调 `exitLockTask()`（原生侧幂等：不在锁定态
  时 `stopLockTask` 会抛 `IllegalStateException`，吞掉即可）。多调一次的成本远小于一个锁死的 App。
- **释放的三件事谁也不等谁**：`SystemChrome.setEnabledSystemUIMode`、`setKeepScreenOn(false)`、
  `exitLockTask` 原来是顺序 `await`。任何一步不返回，排在后面的 `stopLockTask()` 就永远
  执行不到 —— 同样是死局。现在前两个 `unawaited`，只 `await` 最后那个。
- **`SystemChrome.setEnabledSystemUIMode` 在 widget test 里不会完成**（实测
  `chromeDone = false`，那条 `flutter/platform` 调用只被记录、不回包）。所以想在测试里
  驱动锁定链路，必须绕开它 —— 本项目就是把这两步设成 `unawaited`，顺带让测试可跑。
- **原生 `exitLockTask()` 返回"是否确认已解除"**：`stopLockTask()` 之后若读到的仍是锁定，
  就 `postDelayed(300ms)` 再 stop 一次；Dart 侧拿到 `false` 也会隔 300ms 再调一次。
  双保险，因为这一环失败的代价是把用户关在 App 里。
- **Activity 销毁时兜底**：`FocusLockChannel.dispose()` 若发现还锁着，直接 `stopLockTask()`。
  正常路径由专注页 `dispose()` 负责，这一刀只防"Flutter 侧没走到"。
- 回归测试：`test/widget/focus_mode_test.dart` 的「屏幕固定报「待确认」时，暂停也必须解除锁定」
  —— mock 通道让 `enterLockTask` 回 `2`（pending），断言暂停后 `exitLockTask` 被调用，
  并断言页面销毁时**再调一次**。以后改锁定逻辑，这条错了就是又把人关起来了。
- 离开页面（`dispose`）必须把常亮、沉浸模式、屏幕固定**全部还回去**；忘了关的后果是
  "退出专注后手机再也不息屏"，用户会以为是手机坏了。

## 发布与更新链路（细则）
- **客户端清单地址（第 22 轮起 Gitee 第一）**：**Gitee raw（第一，带 `?t=` 时间戳）** → raw.githubusercontent
  （第二）→ jsDelivr（第三、国内可达）→ 用户可配镜像前缀（套在这三条**后面**）。自动检查一天一次
  （`updateLastCheckAt` 节流）。`UpdateService` 是独立 `ChangeNotifier`，`AppDependencies` 里
  `unawaited(autoCheckIfDue())`（不阻塞启动、不弹窗打断）。`sourceLabelOf(url)` 把地址压成
  `Gitee`/`GitHub`/`jsDelivr`/域名，日志里才有"是哪条路不通"可看。
- **双仓库分发（第 22 轮，GitHub 在国内不可用的正面解法）**：Gitee `jeo-xie/schedule_plan`（公开）+ GitHub
  `gillnotfail/schedule_plan`。两边各建一份发行版、各传同一批 APK/补丁。Gitee 附件地址与 GitHub
  **完全同构**：`https://gitee.com/<owner>/<repo>/releases/download/<tag>/<file>`（已用 oschina/mcp-gitee
  的真实发行版核实过），所以客户端拼地址的代码一套就够。
  - **清单元数据**：`assetsBases`（可选数组，按优先级，Gitee 在前）+ 保留的单数 `assetsBase`（写 `assetsBases[0]`）。
    **`schemaVersion` 绝对不能跟着加**：`tryParse` 见到更高的结构版本会直接判"清单不可用"，等于把已装机用户全
    锁死在旧版本上；新增字段必须可选、老解析器忽略得了。单数字段是给 **≤1.0.5 的旧客户端**留的（它们只读它），
    所以发布脚本必须把它指到一个**当场回验过能匿名下载**的源。
  - **Gitee API v5**：`POST /repos/{o}/{r}/releases`（formData：`access_token`/`tag_name`/`name`/`body`/
    `target_commitish`）→ `POST /releases/{id}/attach_files`（multipart，字段名 `file`）。单文件上限 **100MB**
    （本项目 APK ~24MB）。**`GET /releases/tags/{tag}` 在 tag 不存在时也返回 200，body 是光秃秃一个 `null`**
    ——只看状态码会把"没有"当"有"（已按"必须是含 `id` 的 dict"判）。重跑发布时要**沿用**已有发行版并按附件名跳过，
    否则会凭空多出第二个同名发行版。令牌只勾 **projects** 就够。
  - **发布脚本的 Gitee 部分全部走 curl**（不引 `requests`）：`curl_request()` 用
    `-w "
__HTTP_STATUS__%{http_code}"` 切出状态码；文本字段一律 `--form-string`（`-F` 会把开头的 `@` 当文件名、
    `;type=` 当元数据，而发行说明是中英混排的用户文案）。顺带避开了本机 urllib 对某些域名的 `WinError 10054`。
  - **上传后必须回验**（`verify_asset_urls` + `probe_asset_url`）：每个源抽一个文件（优先补丁）发一次
    `curl -sSL --range 0-1023`，只认 200/206 且 `size_download>0`。**失败必须分两类，处置相反**（v1.0.6 踩过）：
    · `http` —— 服务器明确回 4xx/5xx → 源本身的问题（私有 / 附件缺失 / 路径写错），**剔除**；
    · `network` —— curl 非 0 退出、状态码 `000` → **本机网络问题，保留为兜底**。
    发布机在国内时 `github.com` 时通时断而 `api.github.com` 常通，回验会把 GitHub 误判成"源坏了"；v1.0.6
    首次发布就把清单降级成只剩 Gitee 一个源，用户于是没了退路（已手工改回双源）。探测默认**重试 1 次**
    （Gitee 的 WAF 会偶发 451）。剔源后要**重写清单 + 补一次提交**（`amend_release_commit`：`git add -A`
    → commit → `git tag -f -a` → `git push` + `git push --force <tag>`）——唯一允许强推标签的地方，
    因为远端发行版挂的是标签，标签留在旧提交上等于更正没生效。
  - **令牌脱敏**（`mask_secrets`）：`curl_request` 走命令行，会把 `access_token=<32位>` 原样打进日志。
    三个打印出口（`run` 的正常日志与失败分支、`curl_request` 的超时分支）统一过一遍，覆盖
    `?access_token=`、`--form-string access_token=`、`user:pass@host` 三种形态。发布日志经常被整段
    贴出来排障，不做这层等于把令牌送进聊天窗口。
  - **两个开关**：`--no-gitee`（完全不碰 Gitee，清单只写 GitHub，老行为）、`--gitee-only`（只发 Gitee，
    GitHub 连不通时用；此时也不清 jsDelivr 缓存）。
  - **`git push` 顺序**：`remotes = (gitee, origin)`，逐个 `push HEAD` + `push <tag>` 并各自 `ls-remote` 复核。
- **Gitee 侧一次性设置（用户手工做，脚本做不了）——2026-10-01 已全部完成**：① 仓库公开（匿名
  `GET /api/v5/repos/jeo-xie/schedule_plan` → 200）；② SSH 公钥（与 GitHub 共用 `~/.ssh/id_ed25519.pub`，
  贴到 设置 → 安全设置 → SSH 公钥，`ssh -T git@gitee.com` → `Hi Jeo Xie(@jeo-xie)!`）；③ 私人令牌
  写进 `~/.schedule_plan-release.env` 的 `GITEE_TOKEN=`（32 位十六进制，权限只勾 `projects`，已验通过）；
  ④ `git remote add gitee git@gitee.com:jeo-xie/schedule_plan.git`（已配）。**换机器时这四件都要重做。**
  首次推完如果网页显示"master 分支不存在"，把 仓库设置 → 基本信息 → 默认分支 改成 `main`
  （`ensure_gitee_default_branch()` 每次也会**尽力**调 `PATCH /repos/{o}/{r}` 自动改，失败只记日志）。
- **本机网络（实测，别信旧结论）**：**按 IP 封，不是按域名**——DNS 解析正常但 TCP 连不上。
  - **2026-09-30 复测**：`github.com`（`20.205.243.166`）**000 不通**；`raw.githubusercontent.com`
    （`185.199.108/109/110/111.133`）**也 000 不通**（连测 4 次；**上一条「raw 都通」的结论已失效**）；
    `api.github.com`（`20.205.243.168`）**200 通**；`cdn.jsdelivr.net`（`151.101.x.229`）**200 通**。
  - **2026-10-01 复测（关键，别把本机问题当成源坏了）**：`github.com` **时通时断**——同一小时内先连续
    超时（`curl: (28) Failed to connect to github.com:443 after 21067 ms`），隔十几分钟又 200；
    `raw.githubusercontent.com` 报 `curl: (35) Recv failure: Connection was reset`。**`api.github.com`
    始终 200**（所以建 Release / 传附件那几步一直成功）。Gitee 侧：raw 全通（curl 默认 / Dart /
    Mozilla / 空 UA 各 20 次，0 失败），但**短时间密集请求会偶发 451**，响应体是
    `The content may contain violation information`，隔几秒重发即恢复，**与查询参数、UA 都无关**
    （带与不带 `?t=` 各连发 20 次均 0 失败）；Gitee raw 只缓存 **60 秒**（两跳都是 `max-age=60`）。
  - 结论：**发布链路不受影响**（走 api.github.com + uploads）。客户端清单 `manifestUrls()` 是 **raw 第一、jsDelivr
    第二**（raw 永远最新，jsDelivr 对分支有最长 12h 缓存，故意排第二），raw 不通时**自动落到 jsDelivr**——本机正好
    是这个状态。手机侧若同样封这组 IP，必须配镜像前缀；且**这台机器验证不了真实下载地址**，只验证得了 jsDelivr。
  - **jsDelivr 的分支缓存必须由发布侧主动清**（2026-09-30 发现并修复）：`@main` 最长缓存 **12h**，raw 不通时
    客户端就只有这一条来路 → 手机端最多晚半天才看到新版本。实测发完 v1.0.2 时 `@main` 仍返回 v1.0.0 的清单
    （`generatedAt` 停在 09-27）。`release.py` 现已在推送后自动调 `purge.jsdelivr.net/<path>`（公开端点、无需凭据、
    失败只告警不阻断发布），对应流程第 9 步。**同一个 commit 用 `@<sha>` 取是实时的**——判断"是不是缓存在作怪"
    就用这个对比（`@main` 旧、`@<sha>` 新 = 缓存）。
  - **purge 的两个坑（2026-10-01 发 v1.0.4 时补齐）**：① `status == "finished"` **不等于清成功** ——
    真正要读的是 `paths["/<owner>/<repo>@main/updates/latest.json"].throttled`；被限流时它返回
    `{"status":"finished", "throttled":true, "throttlingReset":<秒>}`，只看 `status` 会把"没清掉"当成"已清理"。
    ② 限流窗口实测 ~6 分钟（连续发两个版本必中），所以 `purge_cdn_cache()` 改成**等到点自动重试一轮**
    （`max_wait_seconds=600`，超时才告警放弃），并在告警里打出剩余秒数与手工补清命令。
  - **purge 端点必须用 curl 调**：本机 Python `urllib` 访问 `purge.jsdelivr.net` 一律
    `WinError 10054`（直连和走代理都一样，不是代理问题），同一地址 `curl` 正常 200 ——
    `_request_purge()` 因此 curl 优先、urllib 回落。`api.github.com` 的 urllib 请求没问题，别扩大化。
  - 系统代理配了 `127.0.0.1:7890` 但 **`ProxyEnable=0` 且端口没监听**（所以 curl 是直连，才有上面的现象）。
- **`tool/release.py`**：`--bump` 自增版本号并写回 pubspec；**推送必须显式 `--push`**（标签一次性，试探性的本地跑
  不该造出不可回收的标签）；`--no-commit` 真空跑；`--skip-upload` 只产本地产物。分差基准取**严格小于当前
  versionCode 里最大的那个**，不能取「清单里第一个不是自己的」（清单降序，补发旧版本时会拿更新的版本当基准，方向反了）。
  **基准包缓存 `dist/releases/<code>/` 是分差的地基**——动过里面的 APK 就必须删掉整个 `dist/` 重跑。
  **CHANGELOG 里没有对应版本节时直接拒绝发布**（设计如此，不是 bug）。
  - **更新说明的折行必须接回上一条**（v1.0.7 修）：`notes_from_changelog` 原来只认 `- ` 开头的行，
    CHANGELOG 里为了好读折出的缩进续行**整个被丢掉** → 手机上每条只剩半句话（v1.0.6 也中招）。
    现按「中文直连 / 英文词间与 `——` 前补空格」拼接。**别用空行续写同一条**（会被当成下一条），要拆就再写一个 `- `。
    Gitee/GitHub 发行版 body 与清单 `notes` 共用这份抽取结果，改一处两边都要重发。
    清单要单独修时**不用重新发版**：改 CHANGELOG → 重写 `releases[].notes` → 推 main → 重新 purge jsDelivr
    （版本号、APK、标签全不动）。
  - **Gitee 发行版 PATCH 必须带 `tag_name` 与 `name`**：只传 `body` 会 400 `tag_name is missing`
    （Gitee 把未传字段当清空，不是「只改这一项」）。另 `GET /releases/tags/{tag}` 偶发 `405 Not Allowed`（限流），
    查附件换 `GET /releases?per_page=N` 列表接口更稳。
  - **curl 的 `-w` 会污染正文**：`-w '\n__HTTP__%{http_code}'` 的那个换行跟在 body 后面，
    `rpartition('__HTTP__')` 切出的 head **末尾多一个 `\n`** → 与本地文件比 sha256 永远不一致，
    极易误判成「源上的文件坏了」。要比指纹就**别带 `-w`**。另：Gitee raw 必须 `-L`（302 跳到
    `raw.giteeusercontent.com`），不跟随会把跳转页当正文。
- **`GITHUB_TOKEN` 探测**：环境变量优先，其次 `~/.schedule_plan-release.env`（dotenv）。`verify_token()` 在**打包之前**
  先验（`GET /user` + `GET /repos/...` 的 `permissions.push`）。`token_looks_truncated()` 专拦「复制了一半」：
  **细粒度 PAT 共 93 字符、中间还有一个下划线**，截断后服务端只回一句 `401 Bad credentials`。`commit_and_tag` **幂等**
  （标签已存在且 `rev-parse <tag>^{}` == HEAD 就跳过）。`token_file_status()` 会区分「文件不存在 / 没有那一行 /
  等号右边为空 / 有值读不出」——**别把四种合成一句**「没有可用的 GITHUB_TOKEN」。
- **按行改 dotenv/ini 必须逐行比键名**：`re.sub(r"GITHUB_TOKEN=.*")` 会把注释行里同名的文字一起吃掉。
- **`.gitignore` 覆盖** `*.jks`/`*.keystore`/`key.properties`/`*.apk`/`dist/`/`symbols/`。
- **分差细节**：CDC（32 位 gear 哈希滚动找边界）+ SPDP v1（整体 gzip，固定头 98 字节）。**分块只在生成端**，设备端只
  「校验指纹 → 按命令搬字节 → 校验产物指纹」；故无「两端边界一致」的跨语言陷阱，只需格式解析一致
  （`test/fixtures/delta/` 固定样例锁住）。命令只有 `COPY_BASE(offset u64, length u32)` 13 字节与
  `COPY_LITERAL(length u32)` 5 字节。`MAX_CHUNK = 64*1024`；`chunk_index` 必须**保留全部位置（含末尾残块）**；
  命中候选必须**逐字节复核**（防碰撞）。纯零串在 gear 哈希下收敛到不动点（`-GEAR[0]=0xA7825A60`），长零填充稳定切
  `MAX_CHUNK`；**撞上限的块长度与内容无关 → 边界不因内容改动漂移**（改 1 字节仍复用 99.9% 的原因）。用例用「数据块与
  零填充交替」，**别整份都是零**。`UpdateManifest.deltaWorthwhileRatio = 0.9`（补丁 ≥ 整包 90% 不生成）。
  - 实测 22.89 MB APK：改 1 字节 → 0.11%；删 4096 字节（后 10.9 MB 全位移）→ 0.10%；中间 500 KB 清零 → 0.17%；
    完全相同 → 0.02%；**arm64 → armeabi-v7a（最坏）→ 42.5%**。
- **客户端骨架**：`lib/data/models/app_release.dart`（`UpdateManifest.supportedSchemaVersion = 1`、`tryParse`、`plan`）、
  `lib/data/services/apk_installer.dart`、`lib/data/services/update_service.dart`、`lib/features/settings/update_page.dart`、
  `android/.../ApkInstallerChannel.kt` + `InstallResultReceiver.kt`；需 `REQUEST_INSTALL_PACKAGES` +
  `canRequestPackageInstalls()` + 「安装未知应用」授权页。
- **已发生的事故（供查）**：仓库曾为 private → 应用内检查更新必然失败且**无任何报错**（2026-09-30 转 public 修复）。
  历史提交 `8b20383`~`2ffe4c2` 的 `.workbuddy/memory/*.md` 里残留两个**截断到 31 字符的 PAT 字面量**（从未生效，别当
  有效凭据）；当前 HEAD 已清除，要彻底清需重写历史 + force push。
- **`tool/release.py` 已修的两个缺陷（v1.0.1 首发才暴露）**：
  ① `run(["flutter", ...])` 在 Windows 报 `FileNotFoundError [WinError 2]`——`CreateProcess` 只自动补 `.exe`
  （`PATHEXT` 是 cmd.exe 的规则），新增 `flutter_command()` 走 `shutil.which` 拿到 `flutter.BAT`；
  ② `write_version` 的 `\s*$` 正则里 **`\s` 会吃掉行尾换行** → **每次发版都悄悄删掉 `version:` 与 `environment:`
  之间的空行**，产生无意义的 pubspec diff；已改用 `[ \t]*$`（`read_version` 同步改）。
- **跑 release.py 必须给足超时**：`run()` 是 `capture_output=True`，**构建期间日志一个字都不输出**，外层工具
  120s 一掐，日志就永远停在 `$ ... flutter.BAT build apk --release` 那一行（看起来像卡住，其实是超时被杀）。
  实测 `flutter build apk --release` ~1m56s。三个选项：显式 `timeout: 600000`；或拆两步——
  先 `flutter build apk --release`，再 `release.py --no-bump --no-build --push`（`--no-build` 复用
  `build/app/outputs/flutter-apk/`，但**版本号必须先用 `release.write_version` 改好**，否则 APK 里是旧 versionCode）。
- **别拿 APK 体积判断有没有重建**：v1.0.1 的两个包与 v1.0.0 **逐字节同大小**（`libapp.so` 刚好对齐），
  但 sha256 不同。要比就比 **zip 内部条目的 CRC**：`AndroidManifest.xml` 与 `lib/<abi>/libapp.so` 都应变。
- **真实发版的复用率远低于合成用例**：v1.0.0 → v1.0.1（改 2 个 widget + 3 个 l10n 键）实测 arm64 复用 **59.3%**
  → 补丁 3.81 MB = 整包 **16.5%**；armeabi-v7a 复用 **50.7%** → 补丁 4.22 MB = **20.0%**。
  即「真实功能更新下，手机端只需下 1/6~1/5」。（合成用例「改 1 字节」的 99.9% 只说明算法正确，不代表真实场景。）
- **`release.py` 的步骤顺序不能反**：**先「提交 → 打标签 → 推送」→ 再建 Release**。反过来的话 GitHub 会按
  `target_commitish`（默认远端默认分支 HEAD）**自造一个同名标签** → Release 挂在旧提交上，随后 `git push` 标签
  被 `already exists` 拒绝。故 `upload_release` 必须显式传本次提交 SHA，推送后再 `ls-remote` 复核。
  **要建 Release 就必须去掉 `--no-commit` 且带 `--push`**（脚本会拦）。已发错的修法：
  `git push origin +refs/tags/vX:refs/tags/vX`。
- **安装走 `PackageInstaller`，不用 `ACTION_VIEW` + FileProvider**——本项目 `androidx.core` 由 share_plus 以
  `compileOnly` 引入，**自建 FileProvider 子类编译不过**（决策性理由，不是风格偏好）。
  `InstallResultReceiver` 会被调用**一到两次**；系统装完重启进程会导致回执丢失 → 故有
  `UpdateService.markInstalledExternally()`（回前台比对版本号兜底）。
- **分差掩码为什么必须取高 15 位（bits 17..31）**：`h=(h<<1)+GEAR[b]` 的 bit0 恒等于 `GEAR[末字节]&1`，
  低位只有 256 种取值，放低位会退化（曾出现「整份文件切不出边界」）。`selftest` 有
  **分块均值必须落在 `[1<<14,1<<16]`** 的护栏；**别拿复用率当格式兼容性门槛**（守错指标）。
- **`RandomAccessFile.writeFrom(list, start, end)` 第三个参数是下标 `end` 而不是长度**：写错时第一条命令
  （cursor=0）恰好正确、第二条才抛 `RangeError` —— **只有多条命令才暴露**，单命令用例测不出来。

## 工具链故障：Dart 起不了子进程（`CreateFile failed 231`）

**症状**：任何 `flutter` / `dart run` 命令崩，刷屏
`CreateFile failed 231 (所有的管道范例都在使用中。)`，然后 flutter_tools 打印
`ProcessException: 所有的管道范例都在使用中。 (at ../../runtime/bin/process_win.cc:742)`。
`flutter --version` 也一样 —— **只要 Dart VM 要 spawn 子进程就必挂**（`analyze` / `test` / `build` / `dart format` 全灭）。
注意这是 `ERROR_PIPE_BUSY`（231），不是权限问题。

**唯一可靠的判据**：当场起一个 Dart 子进程试。现成探针
`C:\Users\jeo\AppData\Local\Temp\wb_spawn_probe.dart`（内含 `Process.runSync` / `Process.start` /
连发 20 个三种情形），直接跑：

```
D:\flutter\bin\cache\dart-sdk\bin\dart.exe "C:\Users\jeo\AppData\Local\Temp\wb_spawn_probe.dart"
```

**「几分钟前 analyze 还能跑」不构成证据。** 第 24 轮实测同一条命令序列里先好后坏：
`flutter analyze`（13:14）与 `flutter test`（13:12）都正常，13:16 的 `flutter build` 就崩了。

### 第 24 轮已排除的原因（别再重复排查）

| 假设 | 实验 | 结论 |
| --- | --- | --- |
| 内核句柄泄漏、重启即可 | `GetTickCount64()` 查 uptime = **1.3 分钟**（确实重启过），再跑探针 | **重启后照样失败** → 「重启就能好」不成立 |
| Bash 工具/沙箱在拦 | `dangerouslyDisableSandbox: true` 重跑 | 一样失败 |
| WorkBuddy 注入的环境变量 | 用最小环境（只留 SystemRoot/PATH/TEMP/PATHEXT）跑 | 一样失败 |
| 被放进 Job 对象 | `QueryInformationJobObject` 读 `LimitFlags` | 只有 `BREAKAWAY_OK`，无 `ActiveProcessLimit`、无 UI 限制 → 良性 |
| 控制台 / conhost 归属 | `CREATE_NEW_CONSOLE` / `CREATE_NEW_PROCESS_GROUP` | 一样失败 |
| 命名管道本身坏了 / 名字冲突 | Python 用 ctypes 直接调 `CreateNamedPipeW` + `CreateFileW`（入向×1 实例×overlapped 等各种组合） | **全部 OK**；`os.listdir('\\.\pipe\\')` 共 133 条，**dart/flutter 相关 0 条** |
| Windows 侧把它当成沙箱进程 | — | 未证实 |

**关键对照**：Python 的 `subprocess` 起 `cmd /c ver` **完全正常**，`D:\flutter\bin\cache\dart-sdk\bin\dart.exe --version`
**也正常** —— 坏的只有「Dart VM 创建命名管道去 spawn 子进程」这一条路径。
`CREATE_BREAKAWAY_FROM_JOB` 试过，被拒（`WinError 5`），所以没法验证「脱离 WorkBuddy 进程树是否就好」。

### 结论（第 24 轮实测）

**同样的探针命令在用户自己的 cmd 窗口里完全正常**（`exit=0`、`[连发 20 个] 成功 20 个`），
在本机 Bash / PowerShell 工具里 100% 失败。所以：

> **不是机器坏了，是 WorkBuddy 的进程环境（Sandbox Center 那一层）让 Dart VM 建不出命名管道。**
> 环境变量、Job、控制台、沙箱开关都不是原因；换个**不由 WorkBuddy 启动的终端**就好了。

**解法：发版（以及任何要 `flutter build` / `flutter test` 的活儿）在那个终端里跑。**

现成脚本：`C:\Users\jeo\AppData\Local\Temp\release_v1.0.8.bat`（双击即可；先 `flutter --version`
自检，再 `tool/release.py --no-bump --push`）。手工等价命令：

```bat
set "PATH=D:\flutter\bin;%PATH%"
cd /d E:\flutterStudy\schedule_plan
"C:\Users\jeo\AppData\Local\Programs\Python\Python313\python.exe" tool\release.py --no-bump --push
```

注意用户终端里**没有代理**（WorkBuddy 的 `HTTP_PROXY` 是逐进程注入的），所以 API 走直连；
用户级环境变量里也确实没有代理。

**副作用提醒**：这意味着**本机 Bash/PowerShell 工具不能跑任何 Dart 命令**（连 `flutter --version` 都不行），
直到 WorkBuddy 修好或重启到正常状态。遇到时**别再怀疑机器、别再让人重启电脑**，
直接请用户在自家终端里跑。

### 附带踩到：`.bat` 里 `if errorlevel` 把整个发布静默跳过

第一版 `release_v1.0.8.bat` 在 `flutter --version` 之后写了
`if errorlevel 1 ( echo 环境不可用 & exit /b 1 )` 当门禁。结果用户跑出来只有：

```
============================================================
 step 0/1  sanity check: flutter / dart spawn
============================================================
Flutter 3.41.6 • channel stable • ...
```
然后直接回提示符 —— **发布那一步一个字都没输出，但看起来像"跑完了"**。
查仓库确认 `HEAD` / 标签 / `dist/releases` 全是原样，确实没执行。

**原因**：`flutter.BAT` 是 `D:\flutter\bin\flutter.bat` 包装脚本，**成功时也返回非 0 退出码**
（它内部有 `goto`/`exit /b` 的路径会留下非 0）。所以拿它的退出码当门禁必然误判。

**规矩**：给 flutter 做 `.bat` 包装时，自检步骤**只展示、不判定**；
要判定就用**自己脚本的退出码**（`set "RC=%ERRORLEVEL%"` 紧接着 python 那一行取），
并且**在最后一次性报告成功/失败**，别在中途 `exit /b`。

## 文案风格与 l10n 脚本（第 26 轮）
- **文案说人话**（用户规格："标签、按钮、提示 AI 味太浓"）：不用感叹号，不写空泛鼓励（"每一点进步都值得被看见"），
  不用「一键 / 智能 / 即可」这类词。统计页出勤卡按出勤率**陈述实情**（到得很齐 / 出勤正常 / 出勤偏低），
  不喊口号。专注模式的退出与表扬同样走平常口气。**改动前先看 `app_zh.arb` 全表**，别只改眼前几条。
- **文案里的交互必须是真的**：第 26 轮发现两条指错路的旧提示 —— 「点右下角 + 新增一节」（课表页第 7 轮就没有 FAB 了）、
  「左右滑动挑选并排进课表」（点格子早已改成对话框）。**动交互时顺手 grep 文案**。
- `add_l10n_keys.py`：**同一个键同时在 `NEW_KEYS` 与 `UPDATE_KEYS` 时，`UPDATE_KEYS` 是权威**
  （脚本已改成跳过 NEW 的旧值断言；否则"只要改这一条文案就永远跑不过"）。
  **要 DROP 的键必须同时从 `NEW_KEYS` 删掉**，否则 DROP 完又被 NEW 回填复活（`summaryNoAbnormal` 踩过一次）。

## 考试打分（第 38 轮，v1.0.19 / DB v10）

规格在 SPEC 3.14 + 3.16 `exam` / 3.17 `exam_score`；红线速查已在 MEMORY。

### 表与口径
- `exam(id, name, class_id SET NULL, class_name 快照, full_score REAL, exam_date TEXT, created_at, updated_at)`；
  `exam_score(id, exam_id CASCADE, student_id SET NULL, student_name NOT NULL, student_no, score REAL NULL,
  scored_at, updated_at, UNIQUE(exam_id, student_id))`。三个索引 `idx_exam_class` / `idx_exam_score_exam` / `idx_exam_score_student`。
- `createExam` 一个事务里插 exam + **每个学生一行 exam_score(score NULL)** —— 名单快照；之后 `saveScore`
  只 UPDATE 自己那行（+ 碰 `exam.updated_at`），`score == null` 表示清回未评。`scored_at` 只在有分时写。
- `ExamStats.from(scores, fullScore)` 只对 `score != null` 行算平均/最高/最低/及格（`isPass` = score ≥ fullScore × 0.6）；
  `unscored = total - scored`；`sortExamScoresByRank` 倒序、同分保持名单序、未评排最后；
  `rankExamScores` 同分并列跳号（1,2,2,4），未评 `null`。
- `scoresOf` SQL：`LEFT JOIN student`，姓名 `CASE WHEN s.name IS NOT NULL THEN s.name ELSE es.student_name END`
  （学生改名跟现名、被删回退快照）。`ORDER BY es.id ASC`（= 建考试时的名单顺序）。
- `parseExamScore(raw, fullScore)`：全角 `０-９` 与 `。．，` 归一；空串由 `isBlankScoreInput` 判；超满分 / 负数 / 非法 / >2 位小数
  返回 `null`（外层提示 `examScoreInvalid(formatExamScore(fullScore))`）。`formatExamScore(null) == '—'`。
- 删考试级联删 `exam_score`（`ON DELETE CASCADE`）；删班级只置 `class_id NULL`，`class_name` 还在。

### 页面（`lib/features/exam/`）
- `exam_list_page.dart`：`FutureBuilder(listSummaries)`；FAB「新建考试」→ 加载 classes + `countByClass()` →
  `showModalBottomSheet` `_ClassPickerSheet`（每行「班级 + N 人」）→ `ExamSetupPage`；空态；考试卡（琥珀 tone、
  名称、`班级 · 日期`、胶囊：满分 / 进度或未开始 / 平均分）；返回后 `_reload()`。
- `exam_setup_page.dart`：名单卡（拼音序）+ 考试名（预填 `examDefaultName(month, day)`）/ 满分（默认 '100'，
  预设 100/120/150）/ 日期（showDatePicker）；确认 → `createExam` → `pushReplacement(ExamScoringPage)`。
- `exam_scoring_page.dart`：`startIndex` 可带；`_commitCurrent({clearWhenBlank})` 是唯一写库口；
  `_goNext` 最后一人 → `pushReplacement(ExamDetailPage(justFinished: true))`；
  `_openJumpSheet` 用 `clearWhenBlank: false`；`PopScope(canPop: _canPop)` 拦截后先 `_saveOnLeave()`（只存非空合法）
  再置 `_canPop = true` + `Navigator.pop`；回车 `onSubmitted: _goNext`；`suffixText: '/ 满分'`。
- `exam_detail_page.dart`：`justFinished` 横幅；概要卡；排名表；点行 → `ExamScoringPage(startIndex: i)`；
  底部「继续打分/改分」+「导出成绩单」；AppBar ⋮ 改名（AlertDialog）/删除（`showAppConfirm(danger)` → 级联删）。
- 导出：`ExcelService.exportExamWorkbook` / `buildExamWorkbookBytes` → `buildExportFileName(subject: '$className $examName',
  kind: '考试成绩')`；页签「考试成绩」：第 1 行考试信息、第 2 行统计、表头 排名/姓名/学号/分数/满分/结果；
  未评 → 分数空串 + 结果「未评」；空列表给一行提示。`excel` 4.0.6 读回 JVM 单元格是 '90' 而不是 '90.0'。

### 备份 / 清库 / 工具卡
- `BackupSlice.exams`（表 `exam`,`exam_score`，依赖 `students`,`classes`，主表 `exam`）；备份页第 7 项「考试成绩」。
- `MaintenanceRepository.clearAllData` 表清单开头加 `'exam'`。
- 工具箱第 1 页：`entries.take(4)` 走 2×2 GridView，`entries.skip(4)` 走整行 `_WideToolCard`
  （渐变 + 44 白色半透明图标块 + 右侧圆箭头）；语录卡 StaggeredEntrance index = `entries.length`。

### 测试（`exam_repository_test.dart` 12 条 / `exam_scoring_test.dart` 3 条）
- widget 流程里：选班 sheet 的「3 人」、名单「3 人」、逐个打分 95/88/52 → 「全部 3 人已打分」+ 平均分 78.33。
- 坑 1：SnackBar（2 秒）盖住底栏按钮 → 点击前 `pump(const Duration(seconds: 3))` + settle。
- 坑 2：`find.text('90')` 同时命中统计卡的「最高 90」→ 用 `findsWidgets`（或限定 `find.descendant`）。
- 坑 3：sqlite 真异步要 `tester.runAsync(15ms)` + `pump(50ms)` 循环 ~24 次才算 settle。

## 发布事故：2026-12-29（v1.0.19，Gitee 单边）
- `GITHUB_TOKEN` 回 `401 Bad credentials`（93 字符、格式正确 → 过期或被吊销），`release.py` 在打包前就退。
  处置：`--gitee-only` 发布；GitHub 侧待用户换新 token 后 `python tool/release.py --no-bump --no-build --push` 补齐
  （幂等：标签已存在且指向 HEAD 就跳过；但注意它会重生成 `updates/latest.json` 的 `publishedAt/generatedAt`，
  与已打标签的提交差 2 行 → 会多出一个提交再报「标签已存在」，需先 `git reset --hard vX.Y.Z` 或手工调
  `upload_release_gitee` + `verify_asset_urls`）。
- 这台机 **SSH 22/443 到 gitee.com 都被代理掐断**（`Connection closed by 198.18.0.155 port 22`），
  `git push gitee` 走不通 → 把 `gitee` 远端改成 `https://gitee.com/jeo-xie/schedule_plan.git`，
  用 `GIT_ASKPASS` 脚本从 `~/.schedule_plan-release.env` 读 `GITEE_TOKEN`（脚本写在 `$TEMP/gitee_askpass.sh`，
  Username 回 `jeo-xie`）；**令牌不要进命令行参数**。现在 gitee 远端已是 https。

## 第 39 轮纠正：考试打分按「课程名单」，不按班级（v1.0.20 / DB v11）

用户原话：「错了，应该是按照课程名单给分，而不是班级。另外，打分的区域可以大一点，背景白。」

- **DB v11**：`exam` 加 `course_id INTEGER`（`REFERENCES course(id) ON DELETE SET NULL`）与
  `course_name TEXT`；索引 `idx_exam_course`。**不重建 exam 表**（DROP 会级联删 exam_score）。
  老列 `class_id/class_name` 保留（v10 数据/老备份兜底）：老库 `class_name` 是 NOT NULL，
  所以 `ExamRepository.createExam` 与新 `Exam.toMap()` 都写 `class_name: ''`、`class_id: null`。
  `Exam.fromMap`：`course_name` 为空时回落 `class_name`（老考试在列表/成绩页显示当时的班名）。
- **迁移 v10→v11 必须幂等**：`_migrateV10ToV11` 先 `PRAGMA table_info(exam)` 看有没有列再加；
  因为 `createExamTable` 常量已是新形状，老库 v2/v3/v4 一路升到 11 时 v9→v10 建出的表已带课程列，
  不判会 `duplicate column name: course_id`（schedule_authority_test 的三条迁移用例当场挂）。
- **名单口径**：`CourseRepository.classIdsOfCourse(id)` → `StudentRepository.listByClasses(ids)`，
  按拼音排序后快照进 `exam_score`。选课程弹层人数用 `studentCountByCourse()`（合班合计）。
- **界面**：`ExamListPage` 选课程弹层 `_CoursePickerSheet`（课程名 + 「老师 · N 人」，色块取课程色
  回落 primary）；`ExamSetupPage(course: Course)`；`ExamDetailPage` 标题/导出全用 `exam.courseName`；
  `ExamExport` 参数改名 `courseName`，文件名 `导出时间-课程名 考试名-考试成绩.xlsx`。
- **备份**：`BackupSlice.exams` 依赖加 `courses`（原 students + classes）；`backup_service_test`
  的 resolve 期望改为 `[classes, students, courses, exams]`。
- **打分卡样式（用户要求"大一点、背景白"）**：`exam_scoring_page._buildStudentCard` 改成
  白底圆角卡片（`Colors.white` + 浅描边 + 柔和阴影），内部文字用固定深色（ink #1B1F24 /
  inkMuted #6B7480 / accent #2563EB），头像 96 圆形、姓名 `headlineMedium`、输入框字号 64、
  上下 padding 28、白底 + 灰描边（聚焦蓝边）。**不跟主题反色**（深夜护眼主题下也要白纸黑字）。
- **文案**（UPDATE_KEYS）：toolExamDesc「按课程名单逐个打分，自动保存」、examEmptyBody、
  examPickClassTitle「选择课程」、examPickClassEmpty（指向「设置 → 课程管理」）、
  examSetupNoStudents（课程没挂班 / 班里没学生两种都说）。键名沿用 examPickClass* 不改。
- **测试**：exam_repository_test 14 条（新增：v10 老考试回落到班名 + 新考试不写班级列；
  v10→v11 文件库迁移：老考试与分数不丢、迁移可重复执行、老库 NOT NULL 下新建考试能过）；
  exam_scoring_test 3 条改走选课程（`Course(name:'高一数学', teacherName:'王老师', classIds:[classId])`）；
  全量 **607 绿**；analyze 0；l10n 882×2 未增键。

### 2026-12-30 18:05 用户 regenerate 新令牌，GitHub 侧已补齐（v1.0.19 / v1.0.20）
- 新令牌 93 字符 `github_pat_`；`R.verify_github_token` → `GitHub 身份：gillnotfail（对 gillnotfail/schedule_plan 有写权限）`。
- 补发步骤（以后遇到单边发布照做）：
  1. `git push origin main` + `git push origin v1.0.19 v1.0.20`（origin 是 SSH；这台机 SSH/HTTPS 到 github 都通）。
  2. `R.upload_release_github(tag, name, notes, uploads, token, sha)`；`sha = git rev-parse <tag>^{commit}`（tag 是 annotated
     对象，别用 tag 自己的哈希）；`notes` 取本地清单 `releases[i].notes`；uploads = `dist/releases/<versionCode>/app-*-release.apk`
     + `dist/patches/patch-<prev>-<code>-*.spdp`（**目录与补丁号按 versionCode 不是版本名**：v1.0.19→code 20（补丁 patch-19-20），
     v1.0.20→code 21（补丁 patch-20-21））。上传前用清单里的 sha256 核对本地文件。
     查 `releases/tags/<tag>` 不存在时 `github_api` 会 `die()` 抛 SystemExit，try/except SystemExit 当"不存在"处理。
  3. 清单补双源：`R.save_manifest(m, [R.GITEE_ASSETS_BASE, R.ASSETS_BASE])`（Gitee 在前）→ commit → push origin + gitee
     （askpass）→ `R.verify_asset_urls(bases, entry)` 两个源都 ✓ → `R.purge_cdn_cache(60)`。
  4. 核对三处清单（gitee raw `?t=` / github raw / jsDelivr）都是 `1.0.20 / code 21 / assetsBases=2`。
- **清单条目（release + assets + deltas）没有 `url` 字段**（只有 abi/file/size/sha256…），下载地址全靠顶层 `assetsBase`/`assetsBases` + tag + file 拼。
- 结果：两个 GitHub Release 各 4 附件（target 分别 36bc6717 / 7967b064），双源匿名回验 ✓；清单提交 `64a5fac`。
