"""给 zh/en 两个 arb 补齐新增的文案键（键必须严格对齐）。**幂等**，可反复跑。

用法：python .workbuddy/tools/add_l10n_keys.py
写完立刻 json.loads 复验，并断言 zh/en 键集合一致。

历史轮次已并入本脚本：
  - 第 6 轮：日历圆环文案、pickCourseHint 口径
  - 第 7 轮：休学 / 免修长期状态 + 考勤按班分组的横带文案
"""
import json
import io
import os

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

NEW_KEYS = {
    # ---- 第 7 轮：休学 / 免修（课程级长期状态，180 天）----
    "statusSuspended": {"zh": "休学", "en": "Suspended"},
    "statusExempt": {"zh": "免修", "en": "Exempt"},
    "statusShortSuspended": {"zh": "休", "en": "Sus"},
    "statusShortExempt": {"zh": "免", "en": "Ex"},
    "attendanceLongTermUntil": {"zh": "{status} · 至 {date}", "en": "{status} · until {date}"},
    "attendanceLongTermSet": {
        "zh": "{name} 已标记为{status}，至 {date}",
        "en": "{name} marked {status} until {date}",
    },
    "attendanceLongTermCleared": {
        "zh": "{name} 已恢复正常点名",
        "en": "{name} is back to normal roll call",
    },
    "attendanceLongTermClearTitle": {"zh": "取消{status}？", "en": "Cancel {status}?"},
    "attendanceLongTermClearBody": {
        "zh": "{name} 将恢复正常点名，之后每节课都要单独标记。",
        "en": "{name} returns to normal roll call and must be marked lesson by lesson.",
    },
    "attendanceLongTermLocked": {
        "zh": "{name} · {status}（至 {date}），无需逐节点名",
        "en": "{name} · {status} until {date} — no per-lesson marking needed",
    },
    # ---- 第 7 轮：考勤名单按班级分组的横带 ----
    "rosterGroupCount": {"zh": "{count} 人", "en": "{count} students"},
    # ---- 第 16 轮：休学加「复学」确认、免修改为可并存的角标 ----
    # 背景：休学 / 免修以前都会锁死日常五态，导致学生一旦被标记就无法再改。
    # 实际上休学才「不来」，免修的学生仍会来上课、还可能迟到早退。所以：
    # 休学 → 再点弹「复学」确认；免修 → 只当角标，日常点名照常。
    "attendanceResumeTitle": {"zh": "是否复学？", "en": "Resume roll call?"},
    "attendanceResumeBody": {
        "zh": "{name} 当前已休学。复学后将恢复正常点名。",
        "en": "{name} is currently suspended. Resuming restores normal roll call.",
    },
    "attendanceResumeConfirm": {"zh": "复学", "en": "Resume"},
    # ---- 第 8 轮：课表分享（截图 + 底部 app 名 + 二维码位）----
    "shareSchedule": {"zh": "分享课表", "en": "Share schedule"},
    "shareSavedToGallery": {"zh": "已保存到相册", "en": "Saved to gallery"},
    "shareGalleryPermissionDenied": {
        "zh": "需要「照片和视频」权限才能保存到相册",
        "en": "Allow photos & videos access to save to the gallery",
    },
    "shareOpenSettings": {"zh": "去设置", "en": "Settings"},
    "shareCaptureFailed": {"zh": "截图失败，请重试", "en": "Couldn't capture, try again"},
    # 分享卡片右下角的二维码占位文案（二维码方案定了以后整个替换掉占位组件）
    "shareQrPlaceholder": {"zh": "二维码位", "en": "QR code"},
    # ---- 第 9 轮：考勤异常摘要 / 统计按课程 / 工具箱两页 / 日程重复周期 ----
    "copyAction": {"zh": "复制", "en": "Copy"},
    # "summaryNoAbnormal" 已删（第 26 轮 DROP_KEYS）：出勤摘要改为永远有头部，
    # "全员出勤"没有独占的展示位了。
    "courseFilterLabel": {"zh": "按课程筛选", "en": "Filter by course"},
    "eventRecurrence": {"zh": "重复周期", "en": "Repeats"},
    "eventRecurrenceOnce": {"zh": "单次", "en": "Once"},
    "eventRecurrenceWeekly": {"zh": "每周", "en": "Weekly"},
    "eventRecurrenceBiweekly": {"zh": "隔周", "en": "Biweekly"},
    "eventRecurrenceMonthly": {"zh": "每月", "en": "Monthly"},
    # ---- 第 10 轮：受益学生数 ----
    # （第 33 轮：工具箱从 2 页变 3 页，"共 2 页"的 toolboxSwipeHint 已移入 DROP_KEYS）
    "insightBenefitedStudents": {"zh": "受益学生", "en": "Students reached"},
    # ---- 第 11 轮：拍照识别课表（本地 OCR，不依赖任何 LLM 服务商）----
    "ocrTitle": {"zh": "拍照识别课表", "en": "Scan schedule photo"},
    "ocrEntryTitle": {"zh": "拍照生成课表", "en": "Schedule from photo"},
    "ocrEntryDesc": {
        "zh": "拍一张课表照片，本机识别后自动排进课表",
        "en": "Snap a timetable, recognize it on-device, build the schedule",
    },
    "ocrPickPhoto": {"zh": "选择课表照片", "en": "Choose a photo"},
    "ocrPickPhotoHint": {
        "zh": "把整张课表拍平、拍正，字要清楚；表头有「周一…周五」和「第 N 节」最容易识别",
        "en": "Shoot the whole timetable flat and straight. Headers like "
            "\"Mon…Fri\" and \"period N\" help a lot",
    },
    "ocrFromCamera": {"zh": "拍照", "en": "Camera"},
    "ocrFromGallery": {"zh": "从相册选", "en": "From gallery"},
    "ocrRecognizing": {"zh": "正在识别…", "en": "Recognizing…"},
    "ocrRecognizingHint": {
        "zh": "全部在本机完成，照片不会上传到任何服务器",
        "en": "Runs entirely on this device — nothing is uploaded",
    },
    "ocrCropTitle": {"zh": "框选课表区域", "en": "Frame the timetable"},
    "ocrCropHint": {
        "zh": "只框住表格本身，去掉标题和空白，识别更准",
        "en": "Frame just the table — drop the title and margins for better accuracy",
    },
    "ocrCropReset": {"zh": "重新框选", "en": "Reset frame"},
    "ocrCropConfirm": {"zh": "识别这块区域", "en": "Recognize this area"},
    "ocrResultTitle": {"zh": "识别结果", "en": "Recognition result"},
    "ocrResultSummary": {
        "zh": "{lessons} 节课 · {courses} 门课 · 覆盖 {days} 天",
        "en": "{lessons} lessons · {courses} courses · {days} days",
    },
    "ocrConfidenceHigh": {
        "zh": "识别效果不错，确认无误后导入",
        "en": "Looks good — review and import",
    },
    "ocrConfidenceMedium": {
        "zh": "识别结果一般，请逐条核对后再导入",
        "en": "So-so result — check each row before importing",
    },
    "ocrConfidenceLow": {
        "zh": "这张照片不太清楚，建议重拍或手动修正",
        "en": "The photo is unclear — retake it or fix the rows by hand",
    },
    "ocrImport": {"zh": "导入课表", "en": "Import"},
    "ocrImportDone": {
      "zh": "已导入 {lessons} 节课，新增 {courses} 门课程",
      "en": "Imported {lessons} lessons, {courses} new courses",
    },
    "ocrRecapture": {"zh": "重拍一张", "en": "Retake"},
    "ocrEditRow": {"zh": "点击可修改课程名", "en": "Tap to edit the course name"},
    "ocrRowEditTitle": {"zh": "修改课程名", "en": "Edit course name"},
    "ocrNoPhoto": {"zh": "没有选择照片", "en": "No photo selected"},
    "ocrNoPhotoPermission": {
        "zh": "需要「照片」权限才能读取课表图片",
        "en": "Photo access is needed to read the timetable image",
    },
    "ocrEngineUnavailable": {
      "zh": "本机没有可用的文字识别引擎，请改用 Excel 导入",
      "en": "No on-device text recognition engine available — use Excel import instead",
    },
    "ocrEngineUnavailableTitle": {"zh": "无法调用识别引擎", "en": "Engine unavailable"},
    "ocrEngineUnavailableBody": {
      "zh": "文字识别完全跑在手机本机（Google ML Kit 离线模型），不需要联网、"
          "也不会上传照片。当前设备取不到这个能力，通常是系统版本过低或缺少 "
          "Google 服务。你可以先用「Excel 导入名单」那条路，或者手动在课表里排课。",
      "en": "Recognition runs fully on-device (offline ML Kit). No network, no upload. "
          "This device can't provide it — usually an old OS or missing Google services. "
          "Use Excel import or place lessons by hand for now.",
    },
    "ocrWarnNoWeekday": {
      "zh": "没认到「周几」表头，请确认照片拍全了整张表",
      "en": "No weekday header found — make sure the whole table is in frame",
    },
    "ocrWarnPartialWeekday": {
      "zh": "只认到部分星期列，可能有几天没识别出来",
      "en": "Only some weekday columns were found — a few days may be missing",
    },
    "ocrWarnNoPeriod": {
      "zh": "没认到「第几节」表头，建议重拍或手动修正",
      "en": "No period header found — retake or fix it by hand",
    },
    "ocrWarnNoLesson": {
      "zh": "没有识别出任何课程，换个角度或拍清楚一点再试",
      "en": "No lessons recognized — try another angle or a sharper shot",
    },
    "ocrManualAdd": {"zh": "手动补一节", "en": "Add a lesson by hand"},
    "ocrAllWeekdays": {"zh": "全部", "en": "All"},
    "ocrNoGoogleServices": {
        "zh": "未安装 Google 服务，识别功能不可用",
        "en": "Google services missing — recognition unavailable",
    },
    # ---- 第 12 轮：拍照识别正式集成到课表设置 + 机型适配说明 + 错峰课表日程可见性 ----
    # 课表设置里那一行的副标题（原先是"OCR 识别开发中，敬请期待"，现在功能已经可用）
    "ocrSettingsHint": {
        "zh": "拍张课表照片，本机识别后自动排进这一格",
        "en": "Snap the timetable, recognize it on-device, place it here",
    },
    # 机型适配卡片：告诉老师"我这台手机能不能用、不能用的替代路径是什么"
    "ocrDeviceTitle": {"zh": "机型适配", "en": "Device support"},
    "ocrDeviceAndroid": {
        "zh": "安卓（小米 / OPPO / vivo 等国产手机）：可直接使用。识别用系统自带的离线文字识别，"
              "有 Google 服务走 ML Kit，没有则自动回落到系统自带识别，全程不联网。",
        "en": "Android (Xiaomi / OPPO / vivo and friends): ready to use. Recognition uses the "
              "device's offline text engine — ML Kit when Google services are present, with a "
              "system fallback otherwise. No network at any point.",
    },
    "ocrDeviceHarmony": {
        "zh": "华为（鸿蒙 HarmonyOS）：本功能暂未适配，鸿蒙缺少上述两个识别接口。"
              "后续会按鸿蒙的 AI 能力单独接一版，当前请先用 Excel 导入或手动排课。",
        "en": "Huawei (HarmonyOS): not supported yet — HarmonyOS exposes none of the engines "
              "above. A dedicated version is planned; use Excel import or place lessons by hand "
              "for now.",
    },
    "ocrDeviceIos": {
        "zh": "苹果 iOS：能力已预留在 Apple Vision 上，等 iOS 版本开发时一并启用。",
        "en": "iOS: the hook is reserved on top of Apple Vision and will be enabled together "
              "with the iOS build.",
    },
    # 错峰课表：日程小方块展开后的时间 / 内容
    "timelineEventLegend": {"zh": "日程", "en": "Event"},
    "timelineEventTapHint": {"zh": "点一下看时间", "en": "tap for time"},
    "timelineEventTime": {"zh": "{start} - {end}", "en": "{start} - {end}"},
    # ---- 第 13 轮：中国节假日 / 调休（周末上班日提醒"上周几的课"）----
    "holidayKindHoliday": {"zh": "休", "en": "Off"},
    "holidayKindMakeup": {"zh": "班", "en": "On"},
    "holidayLegend": {
        "zh": "红底=放假 · 橙底=调休上班",
        "en": "Red = holiday · amber = makeup workday",
    },
    "holidayNameNewYear": {"zh": "元旦", "en": "New Year's Day"},
    "holidayNameSpringFestival": {"zh": "春节", "en": "Spring Festival"},
    "holidayNameQingming": {"zh": "清明节", "en": "Qingming Festival"},
    "holidayNameLabourDay": {"zh": "劳动节", "en": "Labour Day"},
    "holidayNameDragonBoat": {"zh": "端午节", "en": "Dragon Boat Festival"},
    "holidayNameMidAutumn": {"zh": "中秋节", "en": "Mid-Autumn Festival"},
    "holidayNameNationalDay": {"zh": "国庆节", "en": "National Day"},
    "holidayNameNationalDayMidAutumn": {
        "zh": "国庆节、中秋节",
        "en": "National Day & Mid-Autumn Festival",
    },
    "holidayMakeupTitle": {"zh": "今天调休上班", "en": "Makeup workday today"},
    "holidayMakeupAsk": {
        "zh": "补{name}的班。学校通知上星期几的课？",
        "en": "Making up for {name}. Which weekday's timetable applies today?",
    },
    "holidayMakeupResolved": {
        "zh": "按{weekday}的课表上课",
        "en": "Following the {weekday} timetable",
    },
    "holidayMakeupNotSet": {
        "zh": "还没确认上周几的课，课时结算先按当天算",
        "en": "Not confirmed yet — lesson counts will use today's weekday",
    },
    "holidayMakeupSet": {"zh": "设置", "en": "Set"},
    "holidayShiftTitle": {
        "zh": "这天上周几的课？",
        "en": "Which weekday's timetable?",
    },
    "holidayShiftBody": {
        "zh": "以学校通知为准。选完之后，这一天的课时会按它来结算。",
        "en": "Follow your school's notice. Lesson counts for this day will use your choice.",
    },
    "holidayShiftNone": {"zh": "不调整（按当天）", "en": "No change (use the weekday itself)"},
    "holidayShiftSaved": {
        "zh": "已按{weekday}的课表结算",
        "en": "Now counting the {weekday} timetable",
    },
    "holidayShiftCleared": {"zh": "已恢复为不调整", "en": "Back to no adjustment"},
    "holidayOutsideCoverage": {
        "zh": "{year} 年的放假安排尚未收录，先按周末休息处理",
        "en": "Holiday schedule for {year} isn't bundled yet — weekends only for now",
    },
    "holidayFreeCount": {"zh": "本周放假 {count} 天", "en": "{count} days off this week"},
    "holidayMakeupCount": {"zh": "本周调休上班 {count} 天", "en": "{count} makeup workdays this week"},
    # ---- 第 13 轮：教学成果「数据概览」+ 分段卡片 ----
    "toolboxOverviewTitle": {"zh": "数据概览", "en": "Overview"},
    "toolboxTodayTitle": {"zh": "今日回顾", "en": "Today"},
    "insightWeekLessons": {"zh": "本周上课", "en": "Teaching days"},
    "insightTotalLessons": {"zh": "总课节数", "en": "Total lessons"},
    "insightFocusCount": {"zh": "专注次数", "en": "Focus sessions"},
    "insightTodayLessons": {"zh": "今天课节", "en": "Today's lessons"},
    "insightTodayNoLesson": {"zh": "今天没有课", "en": "No lessons today"},
    "insightUnitDays": {"zh": "{count} 天", "en": "{count} days"},
    "insightUnitLessons": {"zh": "{count} 节课", "en": "{count} lessons"},
    "insightUnitPeriods": {"zh": "{count} 节", "en": "{count} periods"},
    "insightUnitTimes": {"zh": "{count} 次", "en": "{count} times"},
    "insightUnitCourses": {"zh": "{count} 门课程", "en": "{count} courses"},
    "insightFocusMinutes": {
        "zh": "累计专注 {minutes} 分钟",
        "en": "{minutes} minutes in total",
    },
    "insightFocusNoRecord": {"zh": "本周还没专注过", "en": "No focus session yet"},
    "insightUnitMinutes": {"zh": "{count} 分钟", "en": "{count} min"},
    "insightUnitStudents": {"zh": "{count} 位学生", "en": "{count} students"},
    "insightUnitItems": {"zh": "{count} 项", "en": "{count} items"},
    "insightFocusTotal": {"zh": "累计专注", "en": "Total focus"},
    "insightFocusAverage": {"zh": "平均一次", "en": "Avg. per session"},
    "insightTodayEventsCount": {
        "zh": "今日事务 {count} 项",
        "en": "{count} events today",
    },
    "insightSectionLessons": {"zh": "课时分布", "en": "Lesson distribution"},
    "insightSectionAttendance": {"zh": "出勤情况", "en": "Attendance"},
    "insightSectionFocus": {"zh": "专注投入", "en": "Focus time"},
    "insightSectionEvents": {"zh": "额外事务", "en": "Extra affairs"},
    "insightSectionLessonsDesc": {"zh": "每天、每门课各多少节", "en": "Per day and per course"},
    "insightSectionAttendanceDesc": {"zh": "出勤率与最需要关注的班", "en": "Rates and the class to watch"},
    "insightSectionEventsDesc": {"zh": "日程里安排的活动", "en": "Events from your calendar"},
    "insightDoneOfTotal": {
        "zh": "已上 {done} / 共 {total} 节",
        "en": "{done} of {total} done",
    },
    "insightPerDayTitle": {"zh": "每天课节", "en": "Lessons per day"},
    "insightPerCourseTitle": {"zh": "按课程", "en": "By course"},
    "insightBestClass": {"zh": "出勤最好", "en": "Best attendance"},
    "insightWorstClass": {"zh": "最需要关注", "en": "Needs attention"},
    "insightClassRate": {
        "zh": "{rate}% · {total} 人次",
        "en": "{rate}% · {total} records",
    },
    "insightNoClassData": {
        "zh": "本周还没有点名记录",
        "en": "No roll call recorded this week",
    },
    "insightSingleClass": {
        "zh": "本周只点了一个班的名，暂无可比对象",
        "en": "Only one class had roll call this week",
    },
    "insightEventsEmpty": {"zh": "本周没有额外事务", "en": "No extra affairs this week"},
    "insightEventWithLocation": {"zh": "{title} · {location}", "en": "{title} · {location}"},
    "insightNoLessonThisWeek": {"zh": "本周还没有排课", "en": "Nothing scheduled this week"},
    # ---- 第 13 轮：日历页（月份翻页 + 当天日程标题）----
    "previousMonth": {"zh": "上一月", "en": "Previous month"},
    "nextMonth": {"zh": "下一月", "en": "Next month"},
    "yearMonth": {"zh": "{year} 年 {month} 月", "en": "{month}/{year}"},
    "eventDayTitle": {"zh": "当天日程", "en": "Events on this day"},
    "holidayAwareSwitch": {"zh": "节假日与调休", "en": "Holidays & makeup days"},
    "holidayAwareDesc": {
        "zh": "放假不计课时、调休上班日照常结算，并在调休当天提醒上周几的课",
        "en": "Skip holidays in lesson counts, count makeup workdays, and remind you which weekday's timetable applies",
    },
    # ---- 第 14 轮：节假日数据联网保鲜 ----
    # 背景：内置表只抄到"已经发过通知"的年份，跨年后就过期了。
    # 这一组文案负责把"数据从哪来、覆盖到哪年、怎么手动更新"讲清楚。
    "holidayRemoteSwitch": {
        "zh": "自动获取节假日安排",
        "en": "Fetch holiday calendars automatically",
    },
    "holidayRemoteDesc": {
        "zh": "每年自动取回新一年的放假安排；关掉也能用内置数据",
        "en": "Picks up next year's holidays automatically; built-in data still works",
    },
    "holidayDataTitle": {"zh": "节假日数据", "en": "Holiday data"},
    "holidayDataUnknown": {"zh": "暂无数据", "en": "No data yet"},
    "holidayDataSummary": {"zh": "已覆盖 {years} 年", "en": "Covers {years}"},
    "holidayDataSummaryChecked": {
        "zh": "已覆盖 {years} 年 · 上次检查 {date}",
        "en": "Covers {years} · last checked {date}",
    },
    "holidaySyncNow": {"zh": "立即更新", "en": "Update now"},
    "holidaySyncUpdated": {
        "zh": "已更新 {years} 年的放假安排",
        "en": "Updated holidays for {years}",
    },
    "holidaySyncNotPublished": {
        "zh": "{years} 年的安排还没公布，发布后会自动补齐",
        "en": "{years} isn't published yet — it will be fetched automatically",
    },
    "holidaySyncFailed": {
        "zh": "获取失败，请检查网络后重试",
        "en": "Couldn't fetch — check your connection and try again",
    },
    "holidaySyncUpToDate": {"zh": "已经是最新的了", "en": "Already up to date"},
    "holidaySyncDisabled": {
        "zh": "已关闭自动获取，请先打开上面的开关",
        "en": "Automatic fetching is off — turn it on above first",
    },
    # ---- 第 15 轮：应用内更新与分差升级 ----
    # 背景：APK 挂在 GitHub Releases 上，整包二十多兆，改几行代码也要下全量。
    # 这一组文案负责把"这次到底下多少、省了多少、走到哪一步了"讲清楚——
    # 分差升级的价值全在"少下载"，说不出来用户就感知不到。
    "updateTitle": {"zh": "检查更新", "en": "Software update"},
    "updateCurrentVersionLabel": {"zh": "当前版本", "en": "Installed version"},
    "updateVersionWithBuild": {
        "zh": "{version}（build {code}）",
        "en": "{version} (build {code})",
    },
    "updateVersionUnknown": {"zh": "无法读取版本号", "en": "Version unavailable"},
    "updateInstallBlockedTitle": {
        "zh": "需要「安装未知应用」权限",
        "en": "\"Install unknown apps\" permission needed",
    },
    "updateInstallBlockedDesc": {
        "zh": "系统要求先允许本应用安装应用，否则点安装会被直接拒绝",
        "en": "Android must allow this app to install apps, otherwise the install is rejected",
    },
    "updateGrantInstall": {"zh": "去授权", "en": "Open settings"},
    "updateRecheck": {"zh": "我已授权", "en": "I've granted it"},
    "updateUnsupported": {
        "zh": "当前平台不支持应用内更新",
        "en": "In-app updates aren't available on this platform",
    },
    "updateChecking": {"zh": "正在检查更新…", "en": "Checking for updates…"},
    "updateDownloadingPercent": {
        "zh": "正在下载… {percent}%",
        "en": "Downloading… {percent}%",
    },
    "updateFellBackToFull": {
        "zh": "分差升级没成功，已自动改用完整包",
        "en": "Delta update didn't work — switched to the full package",
    },
    "updateAssembling": {
        "zh": "正在用本机旧包合成新版本…",
        "en": "Building the new version from the installed package…",
    },
    "updateAssemblingHint": {
        "zh": "不需要重新下载整包，这一步在本机完成",
        "en": "No extra download needed — this runs on your device",
    },
    "updateInstallingHint": {
        "zh": "请在系统弹窗里确认安装",
        "en": "Confirm the install in the system dialog",
    },
    "updateInstalledHint": {
        "zh": "安装完成，重启应用后生效",
        "en": "Installed — restart the app to use it",
    },
    "updateUpToDate": {"zh": "已是最新版本", "en": "You're up to date"},
    "updateCheckAgain": {"zh": "再检查一次", "en": "Check again"},
    "updateAvailableTitle": {
        "zh": "有新版 {version}",
        "en": "Version {version} is available",
    },
    "updateDeltaBadge": {"zh": "分差升级", "en": "Delta"},
    "updateFullBadge": {"zh": "完整包", "en": "Full package"},
    "updateSizeWithDelta": {
        "zh": "只需下载 {download}（完整包 {full}）",
        "en": "Download {download} (full package is {full})",
    },
    "updateSizeFull": {"zh": "需要下载 {full}", "en": "Download {full}"},
    "updateSavedHint": {
        "zh": "比整包少下 {saved}，省下约 {percent}%",
        "en": "{saved} less than the full package — about {percent}% saved",
    },
    "updateChangesTitle": {"zh": "更新内容", "en": "What's new"},
    "updateNoChanges": {
        "zh": "这一版没有额外说明",
        "en": "No release notes for this version",
    },
    "updateDownloadDelta": {"zh": "分差升级", "en": "Update with delta"},
    "updateDownloadFull": {"zh": "下载并安装", "en": "Download & install"},
    "updateSkipVersion": {"zh": "跳过这个版本", "en": "Skip this version"},
    "updateSkipConfirmBody": {
        "zh": "跳过 {version} 之后不会再提醒这一版；出了更新的版本会重新提示",
        "en": "You won't be reminded about {version} again — a newer release will prompt you",
    },
    "updateSkippedHint": {
        "zh": "已跳过，出了更新的版本会再提醒",
        "en": "Skipped — you'll be notified about newer releases",
    },
    "updateReadyTitle": {"zh": "新版本已就绪", "en": "New version is ready"},
    "updateReadyDeltaHint": {
        "zh": "已在本机合成完成，点下面的按钮交给系统安装",
        "en": "Built on this device — hand it to the system installer",
    },
    "updateReadyFullHint": {
        "zh": "完整包已下载并校验通过，点下面的按钮安装",
        "en": "Downloaded and verified — tap to install",
    },
    "updateInstallNow": {"zh": "立即安装", "en": "Install now"},
    "updateRetry": {"zh": "重试", "en": "Retry"},
    "updateFailureNetwork": {
        "zh": "没连上服务器，检查网络后重试",
        "en": "Couldn't reach the server — check your connection",
    },
    "updateFailureManifest": {
        "zh": "版本信息暂时取不到",
        "en": "Version information is unavailable right now",
    },
    "updateFailureAssetMissing": {
        "zh": "这个版本没有适配你手机架构的安装包",
        "en": "This release has no package for your device's architecture",
    },
    "updateFailureHash": {
        "zh": "下载内容校验没通过，已放弃安装",
        "en": "The download failed verification and was discarded",
    },
    "updateFailureDelta": {
        "zh": "分差合成结果校验没通过",
        "en": "The rebuilt package failed verification",
    },
    "updateFailureNoSpace": {"zh": "存储空间不足", "en": "Not enough storage"},
    "updateFailureInstallBlocked": {
        "zh": "还没允许本应用安装应用",
        "en": "This app isn't allowed to install apps yet",
    },
    "updateFailureInstallRejected": {
        "zh": "系统拒绝了这次安装",
        "en": "The system rejected the install",
    },
    "updateFailureUnknown": {"zh": "出了点问题", "en": "Something went wrong"},
    "updateMirrorTitle": {"zh": "下载加速地址", "en": "Download mirror"},
    "updateMirrorDesc": {
        "zh": "GitHub 的下载地址在部分网络下很慢。可以填代理前缀（每行一个），直连失败后会依次尝试",
        "en": "GitHub downloads can be slow on some networks. Add proxy prefixes (one per line); they're tried after the direct URL",
    },
    "updateMirrorHint": {"zh": "https://你的代理/", "en": "https://your-proxy/"},
    "updateMirrorSaved": {
        "zh": "已保存，请重新检查更新",
        "en": "Saved — check for updates again",
    },
    "updateSettingsSubtitle": {
        "zh": "当前版本 {version}",
        "en": "Installed {version}",
    },
    "updateSettingsSubtitleAvailable": {
        "zh": "有新版本 {version}",
        "en": "Version {version} available",
    },
    # ---- 第 17 轮：调休在考勤日历与课表表头上的呈现 ----
    # 背景：工具箱日历里已经能确认「调休那天上周几的课」，考勤日历却看不到
    # 哪几天是调休、课表页也不知道"今天该照着哪一天的课表上"。于是：
    # 考勤日历 → 调休一个小圆点；课表表头 → 「今天」圆点落列改按调休映射，
    # 并把本周调休提前标在对应列。
    # （考勤日历的长按说明在第 18 轮已去掉，见下面的 DROP_KEYS。）
    "gridMakeupHint": {
        "zh": "{date} 调休上班，上{weekday}的课",
        "en": "{date} make-up workday · {weekday} schedule",
    },
    # ---- 第 18 轮：考勤日历底部的四项图例 ----
    # 背景：日历格子上共四种标记 —— 放假红点、调休紫点、有课未点名的淡圈、
    # 已点名的出勤红弧。老师反馈"放假的红点也看不清""紫点是什么意思我不懂"，
    # 于是保留这套标记，只在日历下面写一行图例把四种一次讲清楚；
    # 靠不住的长按提示（命中率低）一并去掉。
    "attendanceLegendHoliday": {"zh": "放假", "en": "Holiday"},
    "attendanceLegendMakeup": {"zh": "调休上班", "en": "Make-up workday"},
    "attendanceLegendNoRecord": {"zh": "有课未点名", "en": "Not marked"},
    "attendanceLegendRate": {"zh": "出勤率", "en": "Attendance"},
    # ---- 第 21 轮：工具箱首屏下方的「每日一句」大卡片 ----
    # 语料是 assets/data/quotes.json（可选再叠加应用文档目录下的 quotes.json），
    # 长按卡片弹的这个说明就是"我想再往里加句子该去哪加"的唯一出口。
    "quoteCardTapHint": {"zh": "轻触换一句", "en": "Tap to shuffle"},
    "quoteCardSourceTitle": {"zh": "语录来源", "en": "Quote sources"},
    "quoteCardSourceBuiltIn": {
        "zh": "内置 {count} 条",
        "en": "{count} built in",
    },
    "quoteCardSourceCustom": {
        "zh": "自定义文件：{path}",
        "en": "Custom file: {path}",
    },
    "quoteCardSourceCustomMissing": {
        "zh": "自定义文件（尚未创建，可按同样格式新建）：{path}",
        "en": "Custom file (not created yet — add one in the same format): {path}",
    },
    "quoteCardSourceFormat": {
        "zh": "每条写 text（句子）与 from（出处，可省略）两个字段；想加句子就往文件里追加，打开 App 时自动读取。",
        "en": "Each entry takes a text field (the line) and an optional from field (the source). Append entries to the file — they load when the app starts.",
    },
    # ---- 第 22 轮：设置页重排（第一页只留四块，系统设置进独立页）----
    # 用户规格：设置第一页 = 课表与名单 / 系统设置（一条入口）/ 显示与语言 /
    # 关于；彩色标题卡沉到最底部。原来平铺的「教学参数」「权限」「数据维护」
    # 三组整体搬进新的「系统设置」页，里面再按调休 / 通知权限 / 清空数据分组。
    # 下面四条就是这一轮新出现的"分组名"。
    "groupSystem": {"zh": "系统设置", "en": "System settings"},
    "systemSettingsDesc": {
        "zh": "考勤默认状态、调休、通知与数据清理",
        "en": "Attendance defaults, holidays, notifications, data cleanup",
    },
    "groupHoliday": {"zh": "调休", "en": "Holidays"},
    "groupClearData": {"zh": "清空数据", "en": "Clear data"},
    # ---- 第 23 轮：专注模式重做（锁屏 + 命名 + 成果）----
    # 初衷（用户原话）：玩手机会夺走注意力，回过神来要重新进入专注很费劲。
    # 所以这一版的核心是"这段时间屏幕不给你用"，其余文案都服务于
    # "让人愿意坚持到最后一秒"：过程中少打扰，退出时要劝一句，完成后给回报。
    #
    # 三级分类（健康 / 工作效率 / 生活应用）—— 落库存的是稳定 id，显示走这里。
    "focusCategoryHealth": {"zh": "健康", "en": "Health"},
    "focusCategoryWork": {"zh": "工作效率", "en": "Work"},
    "focusCategoryLife": {"zh": "生活应用", "en": "Life"},
    "focusPresetExercise": {"zh": "运动", "en": "Exercise"},
    "focusPresetMeditation": {"zh": "冥想引导", "en": "Guided meditation"},
    "focusPresetBreathing": {"zh": "呼吸训练", "en": "Breathing"},
    "focusPresetPomodoro": {"zh": "番茄工作法", "en": "Pomodoro"},
    "focusPresetMeeting": {"zh": "会议计时", "en": "Meeting timer"},
    "focusPresetSpeech": {"zh": "演讲计时", "en": "Speech timer"},
    "focusPresetHandwriting": {"zh": "练字", "en": "Handwriting"},
    "focusPresetCleaning": {"zh": "打扫卫生", "en": "Cleaning"},
    "focusPresetRest": {"zh": "休息提醒", "en": "Rest reminder"},
    "focusPresetCooking": {"zh": "烹饪计时", "en": "Cooking timer"},
    "focusPresetGaming": {"zh": "游戏计时", "en": "Game timer"},
    # 准备态
    "focusNameLabel": {"zh": "这次专注叫什么", "en": "Name this session"},
    "focusNameOptional": {"zh": "选填", "en": "optional"},
    "focusNameCustom": {"zh": "自己写一个", "en": "Write your own"},
    "focusNameHint": {"zh": "例如：备课、复盘", "en": "e.g. lesson prep"},
    "focusDurationTitle": {"zh": "专注时长", "en": "Duration"},
    "focusStartAction": {"zh": "开始专注", "en": "Start focusing"},
    "focusMinDurationHint": {
        "zh": "至少 1 分钟才能开始",
        "en": "At least 1 minute to start",
    },
    "focusLockNotice": {
        "zh": "开始后屏幕会一直亮着并锁住，直到本次结束或你主动退出",
        "en": "Once started, the screen stays on and locked until this session ends or you exit",
    },
    "focusSoundToggle": {"zh": "提示音", "en": "Sound cues"},
    "focusStrongLockToggle": {"zh": "更强锁定", "en": "Stronger lock"},
    "focusStrongLockDesc": {
        "zh": "调用系统「屏幕固定」，通知栏与回桌面也锁住。需要先在系统设置里打开「屏幕固定」",
        "en": "Uses Android screen pinning to also block notifications and the home gesture. "
              "Screen pinning must be enabled in system settings first",
    },
    "focusStrongLockUnavailable": {
        "zh": "这台手机没开启「屏幕固定」，本次用沉浸全屏锁定",
        "en": "Screen pinning is off on this phone — locking with immersive full screen",
    },
    # 专注态
    "focusRunningTitle": {"zh": "专注中", "en": "Focusing"},
    "focusPausedTitle": {"zh": "已暂停", "en": "Paused"},
    "focusTapToPause": {"zh": "轻触屏幕暂停", "en": "Tap to pause"},
    "focusTapToResume": {"zh": "轻触屏幕继续", "en": "Tap to resume"},
    "focusGestureHint": {
        "zh": "长按上下滑动调时长 · 双击归零",
        "en": "Long-press and drag to adjust · double-tap to reset",
    },
    "focusExitAction": {"zh": "退出", "en": "Exit"},
    # 退出拦截
    "focusExitTitle": {"zh": "要结束这次专注吗？", "en": "End this session?"},
    "focusExitElapsed": {
        "zh": "你已经坚持了 {duration}",
        "en": "You've held on for {duration}",
    },
    "focusExitAlmostThere": {
        "zh": "就差最后一点点了，真的舍得吗？",
        "en": "You're nearly there — sure you want to stop?",
    },
    "focusExitEncourage": {
        "zh": "碎片化夺不走你的生活。再撑一下，这一段就完整了。",
        "en": "Fragmented time can't take this from you. Hold on and this stretch is whole.",
    },
    "focusExitKeepGoing": {"zh": "继续专注", "en": "Keep going"},
    "focusExitConfirm": {"zh": "结束本次", "en": "End session"},
    "focusAbandonedHint": {
        "zh": "本次专注 {duration}，已记下来",
        "en": "Recorded {duration} for this session",
    },
    # 完成态
    "focusDoneHeadline": {"zh": "你做到了", "en": "You did it"},
    "focusPraiseFragments": {
        "zh": "碎片化夺不走你的生活。",
        "en": "Fragmented time can't take this from you.",
    },
    "focusPraiseSteady": {
        "zh": "稳住这一段，比什么都强。",
        "en": "Holding this steady beats everything.",
    },
    "focusPraiseComeback": {
        "zh": "每一次坐回来，都是一次重新开始。",
        "en": "Every return is a fresh start.",
    },
    "focusPraiseTime": {
        "zh": "你把这段时间，还给了自己。",
        "en": "You gave this time back to yourself.",
    },
    "focusStatThisSession": {"zh": "本次", "en": "This session"},
    "focusStatToday": {"zh": "今日累计", "en": "Today"},
    "focusStatStreak": {"zh": "连续专注", "en": "Streak"},
    "focusStreakDays": {"zh": "{days} 天", "en": "{days} days"},
    "focusTakeBreak": {"zh": "休息 5 分钟", "en": "Take a 5-min break"},
    "focusBreakRunning": {"zh": "休息中", "en": "On a break"},
    "focusBreakDone": {
        "zh": "休息结束，随时可以开始下一段",
        "en": "Break's over — start the next stretch whenever you like",
    },
    "focusAgain": {"zh": "再来一次", "en": "Go again"},
    "focusFinishAction": {"zh": "完成", "en": "Done"},
    "focusStatEmpty": {"zh": "—", "en": "—"},
    # ---- 第 26 轮：复制出勤摘要改版（头部应到/实到 + 班级去重） ----
    # 日期走星期简称（周一…周日复用 mon..sun），time 是这节课的起止时间。
    "attendanceSummaryDate": {
        "zh": "{month}月{day}日（{weekday}）{time}",
        "en": "{month}/{day} ({weekday}) {time}",
    },
    # 头部一段拼完；应到/实到的口径注释见 attendance_page._buildSummary。
    "attendanceSummaryHeader": {
        "zh": "{date}，{course}，应到：{expected}人。实到：{actual}人",
        "en": "{date}, {course}, expected: {expected}, actual: {actual}",
    },
    "attendanceSummaryAbnormal": {"zh": "异常出勤：", "en": "abnormal: "},
    "attendanceSummaryStatusCount": {
        "zh": "{status}：{count}人",
        "en": "{status}: {count}",
    },
    "attendanceSummaryClassGroup": {
        "zh": "{className}：{names}",
        "en": "{className}: {names}",
    },
    # ---- 第 29 轮：「迟到 + 早退」组合态（同一节课两头都占了）----
    # 一节课点名两次时，学生可能上课迟到了、下课又提前走。
    # 组合态是**一个**状态值（一条记录），统计上只算一次异常，
    # 但明细里两种行为都写着，老师一眼能定位到人。
    "statusLateAndEarly": {"zh": "迟到+早退", "en": "Late + left early"},
    "statusShortLateAndEarly": {"zh": "迟早", "en": "LE"},
    # ---- 第 30 轮：统计拓展成「两本台账」（干预 + 评价）----
    # 评价台账的六个数字是**互斥**的课次数（组合态单列），
    # 与干预台账「迟/早各计一次」的口径不同，这是刻意的（见 SPEC 3.11）。
    "statOverview": {"zh": "概览", "en": "Overview"},
    "statClassRanking": {"zh": "班级排行", "en": "Class ranking"},
    "statRangeWeek": {"zh": "本周", "en": "This week"},
    "statRangeMonth": {"zh": "本月", "en": "This month"},
    "statRangeTerm": {"zh": "本学期", "en": "This term"},
    "statRangeCustom": {"zh": "自定义", "en": "Custom"},
    "statRangeLabel": {"zh": "{from} 至 {to}", "en": "{from} – {to}"},
    "statClassFilter": {"zh": "按班级筛选", "en": "Filter by class"},
    "statRate": {"zh": "出勤率", "en": "Attendance"},
    "statExpected": {"zh": "应上", "en": "Expected"},
    "statAbsent": {"zh": "缺勤", "en": "Absent"},
    "statLate": {"zh": "迟到", "en": "Late"},
    "statEarlyLeave": {"zh": "早退", "en": "Left early"},
    "statLateAndEarly": {"zh": "迟早", "en": "L+E"},
    "statLeave": {"zh": "请假", "en": "Leave"},
    "statAbnormalSessions": {"zh": "异常课次", "en": "Abnormal"},
    "statClassAverage": {"zh": "班级出勤率", "en": "Class average"},
    "statLedgerTitle": {"zh": "出勤档案", "en": "Attendance record"},
    "statLedgerShort": {"zh": "出勤", "en": "Record"},
    "statShowAllLessons": {"zh": "显示全部课次", "en": "Show all lessons"},
    "statLedgerEmpty": {
        "zh": "这段时间没有异常，真不错",
        "en": "No absences in this period",
    },
    "statRankingHint": {
        "zh": "点姓名看出勤档案",
        "en": "Tap a name for the full record",
    },
    "statNoTimetable": {
        "zh": "课表里没有排课，暂时算不出出勤率",
        "en": "No lessons scheduled, so there is no rate to show",
    },
    "statSessionCount": {"zh": "{count} 节", "en": "{count} lessons"},
    # 「显示全部课次」只补**真实标记过**的出勤记录；没点名的课次是按全勤推算的，
    # 不当证据列出来（推算不是证据，拿去给分会被质疑）。
    "statUnmarkedCounted": {
        "zh": "没点名的课次按全勤计，不单独列出",
        "en": "Unmarked lessons count as present and are not listed",
    },
    # 口径说明：这五条是**界面上要出现的文案**（用户规格：要在功能上说明
    # 考勤率是怎么算的）。第 5 条不许删 —— 改课表会追溯重算，这是这套
    # 算法唯一的硬伤，藏起来比说出来更伤信任。
    "statFormulaTitle": {"zh": "考勤率怎么算", "en": "How attendance is calculated"},
    "statFormulaLine1": {
        "zh": "出勤率 = 1 − 缺勤课次 ÷ 应上课次",
        "en": "Rate = 1 − absences ÷ expected lessons",
    },
    "statFormulaLine2": {
        "zh": "应上课次按当前课表推算，没点名的课次按全勤算",
        "en": "Expected lessons come from the current timetable; unmarked lessons count as present",
    },
    "statFormulaLine3": {
        "zh": "迟到、早退、请假都不扣出勤率；请假次数单列",
        "en": "Late, early leave and approved leave do not lower the rate; leave is listed separately",
    },
    "statFormulaLine4": {
        "zh": "休学期间不计入应上课次；免修照常计入",
        "en": "Suspended days are excluded from expected lessons; exempt students still count",
    },
    "statFormulaLine5": {
        "zh": "改过课表之后，以前的出勤率会跟着重算",
        "en": "Editing the timetable recalculates past rates",
    },
    # ---- 第 33 轮：工具箱第 3 页「学生追踪」----
    # 用户规格：选时间 + 选课程 → 跳出学生名单（二级行显示异常次数）→
    # 点姓名进详情页看"日期-课程-出勤情况"，每页都能导出当前显示状态。
    "statFormulaLine6": {
        "zh": "只算到今天为止，后面还没上的课不计入应上课次",
        "en": "Only lessons up to today are counted; future lessons are excluded",
    },
    # 第 35 轮：导出文件名要用「全部课程」这段文字
    "statAllCourses": {"zh": "全部课程", "en": "All courses"},
    "trackTitle": {"zh": "学生追踪", "en": "Student tracking"},
    "trackSortHint": {"zh": "按异常次数从多到少", "en": "Most issues first"},
    "trackAbnormalTimes": {"zh": "{count} 次异常", "en": "{count} issue(s)"},
    "trackAllPresent": {"zh": "全勤", "en": "All present"},
    "trackRatePercent": {"zh": "{rate}%", "en": "{rate}%"},
    "trackStudentCount": {"zh": "{count} 人", "en": "{count} students"},
    "trackTallyLine": {
        "zh": "缺 {absent} · 迟 {late} · 早 {early} · 迟早 {both} · 假 {leave}",
        "en": "Absent {absent} · Late {late} · Early {early} · Both {both} · Leave {leave}",
    },
    "trackListEmpty": {
        "zh": "这段时间没有出勤记录",
        "en": "No attendance records in this period",
    },
    "trackDetailTitle": {"zh": "出勤记录", "en": "Attendance records"},
    "trackDetailEmpty": {
        "zh": "这段时间没有出勤记录",
        "en": "No attendance records in this period",
    },
    "trackColDate": {"zh": "日期", "en": "Date"},
    "trackColCourse": {"zh": "课程", "en": "Course"},
    "trackColStatus": {"zh": "出勤情况", "en": "Status"},
    "trackExportList": {"zh": "导出学生列表", "en": "Export student list"},
    "trackExportDetail": {"zh": "导出出勤明细", "en": "Export records"},
    "trackRangeCourse": {
        "zh": "{from} 至 {to} · {course}",
        "en": "{from} – {to} · {course}",
    },
    "trackUnmarkedNote": {
        "zh": "另有 {count} 节课没点名，按全勤计入出勤率，不逐条列出",
        "en": "{count} lesson(s) were never marked and count as present, so they are not listed",
    },
    "toolboxSwipeHintTotal": {
        "zh": "左右滑动 · 共 {count} 页",
        "en": "Swipe · {count} pages",
    },
    # ---- 第 36 轮：数据备份 / 恢复 ----
    # 背景（用户原话）："我已经记录了一部分数据，如果我卸载重新安装，那么数据
    # 就没了，也就是说数据的备份很重要。" 所以这一页的目标只有一个——
    # 让人在重装前把自己的东西存成一个能带走的文件，装回来以后再倒回去。
    #
    # 文案要交代三件事：文件存在哪（用户自己选位置）、勾选之间会互相带上
    # （考勤必须连着人和课）、恢复只覆盖不删除。剩下的一律不写。
    "backupTitle": {"zh": "数据备份", "en": "Data backup"},
    "backupEntryTitle": {"zh": "数据备份", "en": "Data backup"},
    "backupEntryDesc": {
        "zh": "把名单、课表、考勤存成文件，重装后能导回来",
        "en": "Save rosters, timetable and attendance to a file you can bring back",
    },
    "backupIntroTitle": {"zh": "备份会存成一个文件", "en": "A backup is one file"},
    "backupIntroBody": {
        "zh": "位置由你在系统对话框里选（下载、文档或网盘）。卸载应用会清掉应用内的"
              "数据，但不会动你存出去的文件；换手机或重装之后，用下面的"
              "「从备份文件恢复」把它挑回来。",
        "en": "You pick where it goes (Downloads, Documents or a cloud drive). "
              "Uninstalling clears the app's own data but never touches files you saved out. "
              "After reinstalling, bring it back with \"Restore from a backup file\" below.",
    },
    "backupGroupPick": {"zh": "要备份什么", "en": "What to back up"},
    "backupGroupRestore": {"zh": "换回数据", "en": "Bring data back"},
    "backupSliceAll": {"zh": "全选", "en": "Select all"},
    "backupSliceAllDesc": {
        "zh": "把下面全部内容装进一个文件",
        "en": "Everything below, in a single file",
    },
    "backupSliceStudents": {"zh": "学生名单", "en": "Students"},
    "backupSliceStudentsDesc": {
        "zh": "姓名、学号、性别、所属班级",
        "en": "Names, student numbers, genders and classes",
    },
    "backupSliceClasses": {"zh": "班级名单", "en": "Classes"},
    "backupSliceClassesDesc": {
        "zh": "班级、年级、班主任、配色与所用作息",
        "en": "Class, grade, head teacher, colour and its periods",
    },
    "backupSliceCourses": {"zh": "课程", "en": "Courses"},
    "backupSliceCoursesDesc": {
        "zh": "课程、教室、上课班级、休学与免修标记",
        "en": "Courses, rooms, classes, suspension & exemption flags",
    },
    "backupSliceTimetable": {"zh": "课表", "en": "Timetable"},
    "backupSliceTimetableDesc": {
        "zh": "每周排的课，第几天第几节上什么",
        "en": "Lessons placed by weekday and period",
    },
    "backupSliceAttendance": {"zh": "考勤记录", "en": "Attendance"},
    "backupSliceAttendanceDesc": {
        "zh": "逐条的出勤情况与备注",
        "en": "Every record, with status and notes",
    },
    "backupSliceTags": {"zh": "表现标签", "en": "Tags"},
    "backupSliceTagsDesc": {
        "zh": "标签与星级评价",
        "en": "Tags and star ratings",
    },
    "backupSliceSettings": {"zh": "偏好设置", "en": "Preferences"},
    "backupSliceSettingsDesc": {
        "zh": "默认考勤状态、风险阈值、调休安排",
        "en": "Default status, thresholds, makeup-day choices",
    },
    "backupSliceCountChip": {"zh": "{count} 条", "en": "{count}"},
    "backupSliceEmptyChip": {"zh": "空", "en": "None"},
    # 被依赖自动带上的条目：勾选框是灰的，胶囊说明"它也跟着进去了多少条"
    "backupSliceImpliedChip": {"zh": "含 {count} 条", "en": "+{count}"},
    "backupSubjectAll": {"zh": "全部数据", "en": "All data"},
    "backupSubjectMixed": {"zh": "{count}项", "en": "{count}-items"},
    "backupAction": {"zh": "备份到本机文件", "en": "Save backup to a file"},
    "backupActionBusy": {"zh": "正在整理数据…", "en": "Packing your data…"},
    "backupNoData": {
        "zh": "选中的内容里还没有数据，先录入再来备份",
        "en": "The selected items are still empty — add some data first",
    },
    "backupSaveDialogTitle": {"zh": "保存数据备份", "en": "Save data backup"},
    "backupSaved": {"zh": "备份已保存", "en": "Backup saved"},
    "backupSavedInApp": {
        "zh": "没选保存位置，备份已留在应用内，可以点右边分享出去",
        "en": "No location chosen — the backup is kept inside the app. Share it out with the button on the right",
    },
    "backupShare": {"zh": "分享", "en": "Share"},
    "backupFailed": {"zh": "备份失败：{error}", "en": "Backup failed: {error}"},
    "backupRestoreAction": {
        "zh": "从备份文件恢复",
        "en": "Restore from a backup file",
    },
    "backupRestoreActionDesc": {
        "zh": "选一个之前存出来的 .json 备份",
        "en": "Pick a .json backup you saved earlier",
    },
    "backupRestoreNote": {
        "zh": "恢复只做加和改，不删东西：备份里没有的记录会原样留着。"
              "真要从头再来，用系统设置里的「清空数据」。",
        "en": "Restoring only adds and updates — records that aren't in the backup stay as they are. "
              "To start over, use \"Clear all data\" in system settings.",
    },
    "backupRestoreEmpty": {
        "zh": "这个备份里没有可恢复的数据",
        "en": "This backup holds no data to restore",
    },
    "backupRestoreConfirmTitle": {
        "zh": "用这份备份覆盖？",
        "en": "Overwrite with this backup?",
    },
    "backupRestoreConfirmBody": {
        "zh": "这份备份是 {time} 做的，含 {slices} 项内容、共 {rows} 条记录。"
              "编号相同的记录会被备份里的内容替换，备份以外的数据不会删除。",
        "en": "Made on {time}, with {slices} item(s) and {rows} records. "
              "Records sharing a number are replaced by the backup's version; "
              "nothing outside the backup is deleted.",
    },
    "backupRestoreConfirmAction": {"zh": "恢复", "en": "Restore"},
    "backupRestoreSchemaWarn": {
        "zh": "备份来自数据库版本 {version}，与当前版本不同，恢复后请核对名单与课表。",
        "en": "The backup comes from database version {version}, not the current one — "
              "check rosters and timetable after restoring.",
    },
    "backupRestoreDone": {
        "zh": "已恢复 {rows} 条记录，切换页面后生效",
        "en": "Restored {rows} records — switch pages to see them",
    },
    "backupRestoreFailed": {
        "zh": "恢复失败，数据没有变动：{error}",
        "en": "Restore failed and nothing changed: {error}",
    },
    "backupErrorNotBackup": {
        "zh": "这个文件不是本应用的备份",
        "en": "This file isn't a backup from this app",
    },
    "backupErrorNewer": {
        "zh": "这份备份来自更新版本的应用，请先把应用更新到最新版",
        "en": "This backup comes from a newer version — update the app first",
    },
    "backupErrorBroken": {
        "zh": "备份文件读不出来，可能已经损坏",
        "en": "The backup file can't be read; it may be damaged",
    },
    # ---- 第 37 轮：学生出勤记录默认区间 ----
    "trackRangeRecent180": {
        "zh": "最近 180 天",
        "en": "Last 180 days",
    },
    # ---- 第 38 轮：考试打分 ----
    "toolExam": {"zh": "考试打分", "en": "Exam scoring"},
    "toolExamDesc": {
        "zh": "按班逐个打分，自动保存",
        "en": "Score a class one by one, auto-saved",
    },
    "examTitle": {"zh": "考试打分", "en": "Exam scoring"},
    "examNew": {"zh": "新建考试", "en": "New exam"},
    "examEmptyTitle": {"zh": "还没有考试记录", "en": "No exams yet"},
    "examEmptyBody": {
        "zh": "新建一场考试，选好班级就能逐个打分，每打完一个人自动保存。",
        "en": "Create an exam and pick a class to score students one by one; every score saves automatically.",
    },
    "examPickClassTitle": {"zh": "选择班级", "en": "Choose a class"},
    "examPickClassEmpty": {
        "zh": "还没有班级，先去「设置 → 班级管理」建一个班",
        "en": "No classes yet — create one in Settings → Class management",
    },
    "examClassStudentCount": {"zh": "{count} 人", "en": "{count} students"},
    "examListProgress": {
        "zh": "已评 {scored}/{total}",
        "en": "Scored {scored}/{total}",
    },
    "examListAverage": {"zh": "平均分 {avg}", "en": "Avg {avg}"},
    "examListNotStarted": {"zh": "还没开始打分", "en": "Not scored yet"},
    "examListFullScore": {"zh": "满分 {score}", "en": "Out of {score}"},
    "examSetupTitle": {"zh": "确认名单", "en": "Confirm roster"},
    "examSetupRoster": {"zh": "名单（{count} 人）", "en": "Roster ({count})"},
    "examSetupRosterHint": {
        "zh": "请核对名单，确认无误后设置满分并开始打分",
        "en": "Check the roster, then set the full score and start",
    },
    "examSetupNoStudents": {
        "zh": "这个班还没有学生，先去添加或导入名单",
        "en": "No students in this class yet — add or import a roster first",
    },
    "examSetupGoRoster": {"zh": "去学生名单", "en": "Open student roster"},
    "examNameLabel": {"zh": "考试名称", "en": "Exam name"},
    "examNameHint": {"zh": "如：期中考试", "en": "e.g. Midterm"},
    "examNameRequired": {"zh": "给这场考试起个名字", "en": "Give this exam a name"},
    "examFullScoreLabel": {"zh": "满分", "en": "Full score"},
    "examFullScoreInvalid": {
        "zh": "满分要是大于 0 的数字",
        "en": "Full score must be a number above 0",
    },
    "examDateLabel": {"zh": "考试日期", "en": "Exam date"},
    "examStartScoring": {
        "zh": "确认名单，开始打分",
        "en": "Confirm roster & start",
    },
    "examDefaultName": {"zh": "{month}月{day}日 考试", "en": "Exam on {month}/{day}"},
    "examScoringProgress": {
        "zh": "第 {current} / {total} 人",
        "en": "{current} of {total}",
    },
    "examScoreInvalid": {
        "zh": "分数要在 0 到 {full} 之间",
        "en": "Score must be between 0 and {full}",
    },
    "examPrevStudent": {"zh": "上一人", "en": "Previous"},
    "examNextStudent": {"zh": "下一人", "en": "Next"},
    "examFinishScoring": {"zh": "完成", "en": "Finish"},
    "examRosterButton": {"zh": "名单", "en": "Roster"},
    "examJumpTitle": {"zh": "跳到某个学生", "en": "Jump to a student"},
    "examUnscored": {"zh": "未评", "en": "Not scored"},
    "examScoreHint": {
        "zh": "留空表示暂不打分",
        "en": "Leave blank to skip for now",
    },
    "examSavedValue": {"zh": "已保存：{score}", "en": "Saved: {score}"},
    "examDetailTitle": {"zh": "成绩单", "en": "Scores"},
    "examDetailAverage": {"zh": "平均分", "en": "Average"},
    "examDetailHighest": {"zh": "最高分", "en": "Highest"},
    "examDetailLowest": {"zh": "最低分", "en": "Lowest"},
    "examDetailPassRate": {"zh": "及格率", "en": "Pass rate"},
    "examScoredLabel": {"zh": "已评", "en": "Scored"},
    "examDetailScored": {"zh": "已评 {scored}/{total}", "en": "Scored {scored}/{total}"},
    "examDetailRank": {"zh": "排名", "en": "Rank"},
    "examDetailStudent": {"zh": "学生", "en": "Student"},
    "examDetailScore": {"zh": "分数", "en": "Score"},
    "examExport": {"zh": "导出成绩单", "en": "Export scores"},
    "examContinueScoring": {"zh": "继续打分", "en": "Continue scoring"},
    "examEditScores": {"zh": "修改分数", "en": "Edit scores"},
    "examFinishedBanner": {
        "zh": "全部 {total} 人已打分，成绩已自动保存",
        "en": "All {total} students scored — saved automatically",
    },
    "examPartialBanner": {
        "zh": "已评 {scored}/{total} 人，成绩已自动保存，可随时回来继续打分",
        "en": "{scored} of {total} scored — saved automatically; come back anytime",
    },
    "examDeleteTitle": {"zh": "删除这场考试？", "en": "Delete this exam?"},
    "examDeleteBody": {
        "zh": "「{name}」以及 {count} 名学生的分数会一起删除，删了就找不回来。",
        "en": "\"{name}\" and the {count} students' scores will be deleted for good.",
    },
    "examDeleted": {"zh": "已删除", "en": "Deleted"},
    "examRename": {"zh": "重命名", "en": "Rename"},
    "examRenameTitle": {"zh": "修改考试名称", "en": "Rename exam"},
    "examRenameEmpty": {"zh": "名称不能为空", "en": "Name can't be empty"},
    "backupSliceExams": {"zh": "考试成绩", "en": "Exam scores"},
    "backupSliceExamsDesc": {
        "zh": "每场考试与每名学生的分数",
        "en": "Each exam and every student's score",
    },
}

# 需要改口径的旧键（用户规格变了，文案必须跟着走，否则和界面行为对不上）
UPDATE_KEYS = {
    # 第 6 轮：选课面板从"左右滑动"改成"对话框 + 上下滑动卡片"
    "pickCourseHint": {
        "zh": "上下滑动浏览，点一下选中，再放进这一格",
        "en": "Scroll to browse, tap to pick, then place it here",
    },
    # 第 7 轮：课表页的加课 FAB 已删（加课入口在设置页），
    # 所以这里要把「课表页点空格子即可排进这一格」这个真实入口写清楚
    "courseManagementDesc": {
        "zh": "新增课程、维护教室与上课班级（课表页点空格子即可排进这一格）",
        "en": "Add courses, edit rooms and classes (tap an empty slot in the schedule to place one)",
    },
    # 第 12 轮：拍照识别已经跑通，课表设置里那一行不再是"开发中"
    "importPhotoScheduleHint": {
        "zh": "拍照或从相册选一张课表，本机识别后自动排进课表",
        "en": "Take or pick a timetable photo — it is recognized on-device",
    },
    # 第 19 轮：「私人清单」卡片删掉后，手动记的清单只剩「待办」页那个 Tab 能进；
    # 卡片还叫「智能待办 / 考勤联动自动生成」会让人以为清单功能没了，一并说清楚。
    "toolTodo": {"zh": "待办", "en": "Todos"},
    "toolTodoDesc": {
        "zh": "智能待办与通用清单",
        "en": "Smart todos and general lists",
    },
    # 第 22 轮：「权限」这一组搬进系统设置页后只装通知相关那几项，
    # 组名跟着收窄成「通知权限」，跟组内第一行的标题对齐。
    "groupPermission": {"zh": "通知权限", "en": "Notifications"},
    # 第 23 轮：`{duration}` 展开成「17 分钟」这种带空格的短句，
    # 后面再跟一个「了」会变成「17 分钟 了」，中英之间空一格还行、
    # 两个汉字之间空一格就别扭了。去掉尾字，意思一样。
    "focusExitRemaining": {
        "zh": "距离目标只差 {duration}",
        "en": "Only {duration} to go",
    },
    # 第 23 轮:工具箱那张卡片不再是"番茄钟"了 —— 现在会真锁屏、
    # 会记名字、完成之后给成果卡,副标题得跟上。
    "toolFocusDesc": {
        "zh": "锁屏专注计时，坐满给成果卡",
        "en": "Focus timer that locks the screen — with a reward at the end",
    },
    # ---- 第 26 轮：全局去 AI 味（用户规格：标签、按钮、提示都太「AI」了） ----
    # 原则：说人话、说事实，不用感叹号、不写空泛的鼓励，也不用「一键 / 智能 / 即可」这类词。
    # 统计页那张卡按出勤率给一句话，改成**陈述实情**而不是喊口号。
    "emotionExcellent": {
        "zh": "到得很齐，基本没人缺勤",
        "en": "Good attendance — almost no absentees",
    },
    "emotionGood": {
        "zh": "出勤正常，个别人请假",
        "en": "Attendance is fine — a few people were out",
    },
    "emotionNormal": {
        "zh": "出勤一般，有几个人常缺",
        "en": "Attendance is so-so — a few students miss often",
    },
    "emotionEncourage": {
        "zh": "出勤偏低，可以看看缺勤名单",
        "en": "Attendance is low — worth checking the absent list",
    },
    # 「智能」是 AI 味最重的词，这个 Tab 其实就是「考勤联动自动生成」。
    "todoSmart": {"zh": "自动待办", "en": "Auto"},
    "toolTodoDesc": {
        "zh": "考勤自动生成的待办与手动清单",
        "en": "Todos created from attendance, plus your own lists",
    },
    "insightNoAttention": {"zh": "没有异常", "en": "No issues"},
    # 「一键」是营销词，老师做的事是"批量生成"和"清空"。
    "quickGenerateTitle": {"zh": "批量生成作息", "en": "Generate periods"},
    "clearSchedule": {"zh": "清空课表", "en": "Clear schedule"},
    # 课表页早就没有 FAB 了（第 7 轮删的），点空格子才是真实入口；
    # 旧提示还在让人"点右下角 +"，属于指错路。
    "emptyScheduleHint": {
        "zh": "本周还没排课，点任意一格就能排",
        "en": "No lessons this week. Tap any empty slot to add one",
    },
    # 点格子早就改成对话框了（不再"左右滑动挑选"），文案得跟上真实交互。
    "cellNoCourseBody": {
        "zh": "先在课程管理里建好课程，再回来点这一格挑一门排进去。",
        "en": "Create a course in course management first, then tap this slot to pick one",
    },
    "pickCourseHint": {
        "zh": "上下滑动挑一门，点它就选中",
        "en": "Scroll to find a course, tap to pick it",
    },
    "classDetailStudentsDesc": {
        "zh": "点学生就能改，右边的图标能删",
        "en": "Tap a student to edit, tap the icon to delete",
    },
    "courseManagementDesc": {
        "zh": "新增课程、维护教室与上课班级（课表页点空格子就能排课）",
        "en": "Add courses, edit rooms and classes (tap an empty slot in the schedule to place one)",
    },
    "swapModeHint": {
        "zh": "交换模式：把一个格子拖到另一个格子上，两格互换",
        "en": "Swap mode: drag one block onto another to swap them",
    },
    # 专注模式的几句话原来写得太"用力"（反问、排比、文艺断句），改成平常口气。
    "focusExitAlmostThere": {"zh": "就剩一点了", "en": "Almost there"},
    "focusExitEncourage": {
        "zh": "手机不差这几分钟，这一段先留给自己。",
        "en": "The phone can wait a few minutes. Finish this stretch",
    },
    "focusPraiseSteady": {"zh": "这一段很稳。", "en": "That was a steady one"},
    "focusPraiseComeback": {"zh": "回来了，就接着走。", "en": "Back again — keep going"},
    "focusPraiseTime": {"zh": "这段时间没白花。", "en": "That time wasn't wasted"},
    # 第 39 轮：考试打分从「按班级」改成「按课程名单」（用户纠正）。
    # 键名沿用旧的（examPickClass*）免得改动一片，文案统一说「课程」。
    "toolExamDesc": {
        "zh": "按课程名单逐个打分，自动保存",
        "en": "Score a course roster one by one, auto-saved",
    },
    "examEmptyBody": {
        "zh": "新建一场考试，选好课程就能逐个打分，每打完一个人自动保存。",
        "en": "Create an exam and pick a course to score students one by one; every score saves automatically.",
    },
    "examPickClassTitle": {"zh": "选择课程", "en": "Choose a course"},
    "examPickClassEmpty": {
        "zh": "还没有课程，先去「设置 → 课程管理」建一门课，再给它勾上班级",
        "en": "No courses yet — add one in Settings → Course management and pick its classes",
    },
    "examSetupNoStudents": {
        "zh": "这门课还没有学生，先给它勾上班级，或去相应班级添加学生",
        "en": "No students in this course yet — add classes to it, or add students to those classes",
    },
}

# 本轮不需要的键（避免留下没人用的文案）。默认状态就是"出勤"，
# 所以"全部出勤"这种批量按钮没有意义 —— 未标记的学生本来就显示为出勤，
# 老师只需要点异常的那几个。
DROP_KEYS = ["attendanceMarkAllPresent", "attendanceStatusHint",
             # 第 10 轮：工具箱去掉了「工具 / 教学成果」两个文字 Tab，改用滑动 + 圆点
             "toolboxToolsTab", "toolboxAchievementsTab",
             # 第 33 轮：工具箱从 2 页变 3 页，写死"共 2 页"的那条作废，
             # 换成带 {count} 的 toolboxSwipeHintTotal
             "toolboxSwipeHint",
             # 第 18 轮：考勤日历不再有长按提示（命中率低），这几条只服务于
             # 旧长按提示的文案随之作废；图例那一版也从"已点名"改成四项（见 NEW_KEYS）
             "attendanceRingNoRecord", "attendanceRingRate",
             "attendanceMakeupHint", "attendanceMakeupPending",
             "attendanceHolidayHint",
             "attendanceLegendMarked",
             # 第 19 轮：笔记（含 AI 拓写）、LLM 提供商整块下线；「私人清单」卡片
             # （=「待办」页通用待办 Tab 的重复入口）也去掉。下面 26 条只服务这
             # 三个功能，全库已无引用，一并清掉。
             "noteTitle", "noteEditor", "noteEmpty", "noteSaved",
             "aiExpand", "aiPolish", "aiSummarize", "aiApply", "aiDiscard",
             "aiDiffTitle", "aiOriginal", "aiResult", "aiNoProvider",
             "aiSelectTextFirst",
             "generalTodoTitle",
             "llmProviders", "llmProviderName", "llmBaseUrl", "llmApiKey",
             "llmModelName", "llmSetDefault",
             "toolNote", "toolNoteDesc",
             "toolPrivateTodo", "toolPrivateTodoDesc",
             "groupAssistant",
             # 第 22 轮：设置页重排 —— 「教学参数」「数据维护」两个组已并进
             # 系统设置页（数据清理那组改用新增的 groupClearData），
             # 「技术栈」一行按规格删除；这三条文案全库已无引用。
             "groupTeaching", "groupData", "aboutTechStack",
             # 第 23 轮：专注页整页重写。旧的"开始 / 重置 / 休息"是三个并列
             # 小图标按钮的产物；新版是"准备态 → 专注态 → 成果态"的流程，
             # 按钮文案换成了 focusStartAction / focusTakeBreak 这些更明确的说法，
             # 下面三条全库已无引用。
             # 第 26 轮：出勤摘要改为"永远有头部（时间/课程/应到/实到）"，
             # 没有异常时复制的就是头部本身，"全员出勤"这句没有独占的展示位了。
             # 同一轮："情绪价值卡片"这个标题键全库已无引用（统计页那张卡只显示
             # emotionExcellent 等四句本身），删掉免得留个没人用的营销词。
             "focusStart", "focusReset", "focusBreak",
             "summaryNoAbnormal", "emotionCard"]

PLACEHOLDERS = {
    "statRangeLabel": {
        "placeholders": {
            "from": {"type": "String"},
            "to": {"type": "String"},
        },
    },
    "statSessionCount": {
        "placeholders": {
            "count": {"type": "int"},
        },
    },
    "gridMakeupHint": {
        "placeholders": {
            "date": {"type": "String"},
            "weekday": {"type": "String"},
        },
    },
    "attendanceLongTermUntil": {
        "placeholders": {
            "status": {"type": "String"},
            "date": {"type": "String"},
        },
    },
    "attendanceLongTermSet": {
        "placeholders": {
            "name": {"type": "String"},
            "status": {"type": "String"},
            "date": {"type": "String"},
        },
    },
    "attendanceLongTermCleared": {"placeholders": {"name": {"type": "String"}}},
    "attendanceLongTermClearTitle": {"placeholders": {"status": {"type": "String"}}},
    "attendanceLongTermClearBody": {"placeholders": {"name": {"type": "String"}}},
    "attendanceLongTermLocked": {
        "placeholders": {
            "name": {"type": "String"},
            "status": {"type": "String"},
            "date": {"type": "String"},
        },
    },
    "rosterGroupCount": {"placeholders": {"count": {"type": "int"}}},
    "attendanceResumeBody": {"placeholders": {"name": {"type": "String"}}},
    "timelineEventTime": {
        "placeholders": {
            "start": {"type": "String"},
            "end": {"type": "String"},
        },
    },
    # ---- 第 13 轮 ----
    "holidayMakeupAsk": {"placeholders": {"name": {"type": "String"}}},
    "holidayMakeupResolved": {"placeholders": {"weekday": {"type": "String"}}},
    "holidayShiftSaved": {"placeholders": {"weekday": {"type": "String"}}},
    "holidayOutsideCoverage": {"placeholders": {"year": {"type": "int"}}},
    "holidayFreeCount": {"placeholders": {"count": {"type": "int"}}},
    "holidayMakeupCount": {"placeholders": {"count": {"type": "int"}}},
    "insightUnitDays": {"placeholders": {"count": {"type": "int"}}},
    "insightUnitLessons": {"placeholders": {"count": {"type": "int"}}},
    "insightUnitPeriods": {"placeholders": {"count": {"type": "int"}}},
    "insightUnitTimes": {"placeholders": {"count": {"type": "int"}}},
    "insightUnitCourses": {"placeholders": {"count": {"type": "int"}}},
    "insightUnitMinutes": {"placeholders": {"count": {"type": "int"}}},
    "insightUnitStudents": {"placeholders": {"count": {"type": "int"}}},
    "insightUnitItems": {"placeholders": {"count": {"type": "int"}}},
    "insightTodayEventsCount": {"placeholders": {"count": {"type": "int"}}},
    "yearMonth": {
        "placeholders": {
            "year": {"type": "int"},
            "month": {"type": "int"},
        }
    },
    "insightFocusMinutes": {"placeholders": {"minutes": {"type": "int"}}},
    "insightDoneOfTotal": {
        "placeholders": {
            "done": {"type": "int"},
            "total": {"type": "int"},
        }
    },
    "insightClassRate": {
        "placeholders": {
            "rate": {"type": "int"},
            "total": {"type": "int"},
        }
    },
    "insightEventWithLocation": {
        "placeholders": {
            "title": {"type": "String"},
            "location": {"type": "String"},
        }
    },
    # ---- 第 14 轮 ----
    "holidayDataSummary": {"placeholders": {"years": {"type": "String"}}},
    "holidayDataSummaryChecked": {
        "placeholders": {
            "years": {"type": "String"},
            "date": {"type": "String"},
        }
    },
    "holidaySyncUpdated": {"placeholders": {"years": {"type": "String"}}},
    "holidaySyncNotPublished": {"placeholders": {"years": {"type": "String"}}},
    # ---- 第 15 轮：应用内更新 ----
    "updateVersionWithBuild": {
        "placeholders": {
            "version": {"type": "String"},
            "code": {"type": "int"},
        },
    },
    "updateDownloadingPercent": {"placeholders": {"percent": {"type": "int"}}},
    "updateAvailableTitle": {"placeholders": {"version": {"type": "String"}}},
    "updateSizeWithDelta": {
        "placeholders": {
            "download": {"type": "String"},
            "full": {"type": "String"},
        },
    },
    "updateSizeFull": {"placeholders": {"full": {"type": "String"}}},
    "updateSavedHint": {
        "placeholders": {
            "saved": {"type": "String"},
            "percent": {"type": "int"},
        },
    },
    "updateSkipConfirmBody": {"placeholders": {"version": {"type": "String"}}},
    "updateSettingsSubtitle": {"placeholders": {"version": {"type": "String"}}},
    "updateSettingsSubtitleAvailable": {
        "placeholders": {"version": {"type": "String"}},
    },
    # ---- 第 21 轮 ----
    "quoteCardSourceBuiltIn": {"placeholders": {"count": {"type": "int"}}},
    "quoteCardSourceCustom": {"placeholders": {"path": {"type": "String"}}},
    "quoteCardSourceCustomMissing": {
        "placeholders": {"path": {"type": "String"}},
    },
    # ---- 第 23 轮：专注模式 ----
    "focusExitElapsed": {"placeholders": {"duration": {"type": "String"}}},
    "focusExitRemaining": {"placeholders": {"duration": {"type": "String"}}},
    "focusAbandonedHint": {"placeholders": {"duration": {"type": "String"}}},
    "focusStreakDays": {"placeholders": {"days": {"type": "int"}}},
    # ---- 第 26 轮：出勤摘要 ----
    "attendanceSummaryDate": {"placeholders": {
        "month": {"type": "String"},
        "day": {"type": "String"},
        "weekday": {"type": "String"},
        "time": {"type": "String"},
    }},
    "attendanceSummaryHeader": {"placeholders": {
        "date": {"type": "String"},
        "course": {"type": "String"},
        "expected": {"type": "int"},
        "actual": {"type": "int"},
    }},
    "attendanceSummaryStatusCount": {"placeholders": {
        "status": {"type": "String"},
        "count": {"type": "int"},
    }},
    "attendanceSummaryClassGroup": {"placeholders": {
        "className": {"type": "String"},
        "names": {"type": "String"},
    }},
    # ---- 第 33 轮：学生追踪 ----
    "trackAbnormalTimes": {"placeholders": {"count": {"type": "int"}}},
    "trackRatePercent": {"placeholders": {"rate": {"type": "String"}}},
    "trackStudentCount": {"placeholders": {"count": {"type": "int"}}},
    "trackTallyLine": {"placeholders": {
        "absent": {"type": "int"},
        "late": {"type": "int"},
        "early": {"type": "int"},
        "both": {"type": "int"},
        "leave": {"type": "int"},
    }},
    "trackRangeCourse": {"placeholders": {
        "from": {"type": "String"},
        "to": {"type": "String"},
        "course": {"type": "String"},
    }},
    "trackUnmarkedNote": {"placeholders": {"count": {"type": "int"}}},
    "toolboxSwipeHintTotal": {"placeholders": {"count": {"type": "int"}}},
    # ---- 第 36 轮：数据备份 ----
    "backupSliceCountChip": {"placeholders": {"count": {"type": "int"}}},
    "backupSliceImpliedChip": {"placeholders": {"count": {"type": "int"}}},
    "backupSubjectMixed": {"placeholders": {"count": {"type": "int"}}},
    "backupFailed": {"placeholders": {"error": {"type": "String"}}},
    "backupRestoreConfirmBody": {"placeholders": {
        "time": {"type": "String"},
        "slices": {"type": "int"},
        "rows": {"type": "int"},
    }},
    "backupRestoreSchemaWarn": {"placeholders": {"version": {"type": "int"}}},
    "backupRestoreDone": {"placeholders": {"rows": {"type": "int"}}},
    "backupRestoreFailed": {"placeholders": {"error": {"type": "String"}}},
    # ---- 第 38 轮：考试打分 ----
    "examClassStudentCount": {"placeholders": {"count": {"type": "int"}}},
    "examListProgress": {"placeholders": {
        "scored": {"type": "int"},
        "total": {"type": "int"},
    }},
    "examListAverage": {"placeholders": {"avg": {"type": "String"}}},
    "examListFullScore": {"placeholders": {"score": {"type": "String"}}},
    "examSetupRoster": {"placeholders": {"count": {"type": "int"}}},
    "examDefaultName": {"placeholders": {
        "month": {"type": "int"},
        "day": {"type": "int"},
    }},
    "examScoringProgress": {"placeholders": {
        "current": {"type": "int"},
        "total": {"type": "int"},
    }},
    "examScoreInvalid": {"placeholders": {"full": {"type": "String"}}},
    "examSavedValue": {"placeholders": {"score": {"type": "String"}}},
    "examDetailScored": {"placeholders": {
        "scored": {"type": "int"},
        "total": {"type": "int"},
    }},
    "examFinishedBanner": {"placeholders": {"total": {"type": "int"}}},
    "examPartialBanner": {"placeholders": {
        "scored": {"type": "int"},
        "total": {"type": "int"},
    }},
    "examDeleteBody": {"placeholders": {
        "name": {"type": "String"},
        "count": {"type": "int"},
    }},
}


def load(path):
    with io.open(path, encoding="utf-8") as fh:
        return json.load(fh)


def dump(path, data):
    with io.open(path, "w", encoding="utf-8", newline="\n") as fh:
        json.dump(data, fh, ensure_ascii=False, indent=2)
        fh.write("\n")


def main():
    for locale in ("zh", "en"):
        path = os.path.join(ROOT, "lib", "l10n", "app_%s.arb" % locale)
        data = load(path)
        for key in DROP_KEYS:
            data.pop(key, None)
            # 占位符元数据也要一起删：留下孤立的 "@xyz" 会被 gen-l10n 当成
            # "有元数据却没有对应文案"的异常
            data.pop("@" + key, None)
        for key, values in UPDATE_KEYS.items():
            assert key in data, "%s 里没有 %s，不能凭空 create" % (locale, key)
            data[key] = values[locale]
        added = []
        for key, values in NEW_KEYS.items():
            if key in UPDATE_KEYS:
                # 同一个键同时出现在两个 dict 里时，UPDATE_KEYS 就是权威
                # （它本来就是"改口径"的地方）；再拿 NEW_KEYS 的旧文案来断言，
                # 会导致"只要改这一条的文案，脚本就永远跑不过"。
                continue
            if key in data:
                assert data[key] == values[locale], (
                    "键 %s 已存在但内容不同：%r != %r" % (key, data[key], values[locale])
                )
                continue
            data[key] = values[locale]
            added.append(key)
        for key in added:
            if key in PLACEHOLDERS:
                data["@" + key] = PLACEHOLDERS[key]
        dump(path, data)
        print(
            "%s: +%d -> %d"
            % (locale, len(added), len([k for k in data if not k.startswith("@")]))
        )

    # 键对齐校验
    zh = load(os.path.join(ROOT, "lib", "l10n", "app_zh.arb"))
    en = load(os.path.join(ROOT, "lib", "l10n", "app_en.arb"))
    zh_keys = {k for k in zh if not k.startswith("@")}
    en_keys = {k for k in en if not k.startswith("@")}
    missing_en = sorted(zh_keys - en_keys)
    missing_zh = sorted(en_keys - zh_keys)
    assert not missing_en, "en 缺少：%s" % missing_en
    assert not missing_zh, "zh 缺少：%s" % missing_zh
    print("zh/en 各 %d 个键，已对齐" % len(zh_keys))


if __name__ == "__main__":
    main()
