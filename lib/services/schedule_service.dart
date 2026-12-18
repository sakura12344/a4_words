import '../utils/date_utils.dart';
import '../models/word_progress.dart';

/// 复习结果三分法
enum ReviewResult {
  pass, // 认识
  unclear, // 模糊
  forgot, // 不认识
}

/// 复习曲线常量（§8.1）
/// DAYS：第 1、2、4、7、15、30 天共 6 次复习
const List<int> kReviewDays = [1, 2, 4, 7, 15, 30];

/// GAPS[s] = DAYS[s+1] - DAYS[s]，只允许在 stage 0..4 索引
const List<int> kReviewGaps = [1, 2, 3, 8, 15];

/// 学习/复习状态值
abstract final class ProgressStatus {
  static const int unlearned = 0;
  static const int learning = 1; // 已学待首次复习，或 stage=0 的复习中词
  static const int reviewing = 2; // stage>=1 且未毕业
  static const int mastered = 3; // 已掌握
}

/// 复习/小测/回顾统一结果编码（activity_logs.result）
abstract final class QuizResultCode {
  static const int correct = 0; // 认识/正确
  static const int unclear = 1; // 模糊
  static const int wrong = 2; // 不认识/错误
}

/// 复习算法（§8.2 纯函数）。返回复习后的进度。
///
/// 输入必须满足：
/// - word.status in (1, 2)
/// - word.stage in 0..5
///
/// P：阶段推进，间隔 GAPS[原stage]；
/// U/F：阶段不变，次日再复习。
WordProgress applyReview({
  required WordProgress word,
  required ReviewResult eval,
  required String today,
}) {
  assert(word.status == ProgressStatus.learning || word.status == ProgressStatus.reviewing);
  assert(word.stage >= 0 && word.stage <= 5);
  final before = word.stage;
  late WordProgress next;

  if (eval == ReviewResult.pass) {
    if (before == 5) {
      next = word.copyWith(
        stage: 6,
        status: ProgressStatus.mastered,
        masteredDate: today,
        nextReviewDate: null,
        lastReviewDate: today,
        reviewCount: word.reviewCount + 1,
        correctCount: word.correctCount + 1,
      );
    } else {
      next = word.copyWith(
        stage: before + 1,
        status: ProgressStatus.reviewing,
        nextReviewDate: DateUtils.addDays(today, kReviewGaps[before]),
        lastReviewDate: today,
        reviewCount: word.reviewCount + 1,
        correctCount: word.correctCount + 1,
      );
    }
  } else {
    final isUnclear = eval == ReviewResult.unclear;
    next = word.copyWith(
      stage: before,
      status: before == 0 ? ProgressStatus.learning : ProgressStatus.reviewing,
      nextReviewDate: DateUtils.addDays(today, 1),
      lastReviewDate: today,
      reviewCount: word.reviewCount + 1,
      unclearCount: word.unclearCount + (isUnclear ? 1 : 0),
      wrongCount: word.wrongCount + (isUnclear ? 0 : 1),
    );
  }
  return next;
}

/// 首次学习后的初始进度（组完成事务内使用）
WordProgress initialProgress({required int wordId, required String studyDate}) {
  return WordProgress(
    wordId: wordId,
    status: ProgressStatus.learning,
    firstLearnedDate: studyDate,
    stage: 0,
    nextReviewDate: DateUtils.addDays(studyDate, 1),
  );
}

/// 补录时按「已学日期」推算复习进度：视为该词在此前已按时复习通过。
///
/// 返回推算后的进度；若在学日期到今天的间隔已越过全部 6 个间隔，
/// 则直接视为已毕业（mastered）。
WordProgress catchUpProgress({
  required int wordId,
  required String studyDate,
  required String today,
}) {
  final elapsed = DateUtils.diffInDays(studyDate, today);
  if (elapsed <= 0) {
    return initialProgress(wordId: wordId, studyDate: studyDate);
  }

  var stage = kReviewDays.length;
  var nextDate = studyDate;
  for (var i = 0; i < kReviewDays.length; i++) {
    if (kReviewDays[i] >= elapsed) {
      stage = i;
      nextDate = DateUtils.addDays(studyDate, kReviewDays[i]);
      break;
    }
  }

  if (stage >= kReviewDays.length) {
    final lastDays = kReviewDays.last;
    return WordProgress(
      wordId: wordId,
      status: ProgressStatus.mastered,
      firstLearnedDate: studyDate,
      stage: kReviewDays.length,
      lastReviewDate: DateUtils.addDays(studyDate, lastDays),
      reviewCount: kReviewDays.length,
      correctCount: kReviewDays.length,
      masteredDate: DateUtils.addDays(studyDate, lastDays),
    );
  }

  return WordProgress(
    wordId: wordId,
    status: stage == 0 ? ProgressStatus.learning : ProgressStatus.reviewing,
    firstLearnedDate: studyDate,
    stage: stage,
    nextReviewDate: nextDate,
    lastReviewDate: stage == 0 ? null : DateUtils.addDays(studyDate, kReviewDays[stage - 1]),
    reviewCount: stage,
    correctCount: stage,
  );
}
/// 复习数学推演（用于测试：给出一系列结果，输出最终进度）
WordProgress simulateReviews({
  required WordProgress initial,
  required List<(ReviewResult, String)> events,
}) {
  var cur = initial;
  for (final (eval, day) in events) {
    cur = applyReview(word: cur, eval: eval, today: day);
  }
  return cur;
}
