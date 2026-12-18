import 'package:flutter_test/flutter_test.dart';
import 'package:a4_words/services/schedule_service.dart';
import 'package:a4_words/utils/date_utils.dart';

void main() {
  group('catchUpProgress', () {
    const today = '2026-12-18';

    test('12-12 elapsed 6 -> stage 3 next 12-19 (not due)', () {
      final p = catchUpProgress(wordId: 1, studyDate: '2026-12-12', today: today);
      expect(p.stage, 3);
      expect(p.nextReviewDate, '2026-12-19');
    });

    test('12-13 elapsed 5 -> stage 3 next 12-20', () {
      final p = catchUpProgress(wordId: 2, studyDate: '2026-12-13', today: today);
      expect(p.stage, 3);
      expect(p.nextReviewDate, '2026-12-20');
    });

    test('12-14 elapsed 4 -> stage 2 next 12-18 due today', () {
      final p = catchUpProgress(wordId: 3, studyDate: '2026-12-14', today: today);
      expect(p.stage, 2);
      expect(p.nextReviewDate, '2026-12-18');
    });

    test('12-16 elapsed 2 -> stage 1 next 12-18 due today', () {
      final p = catchUpProgress(wordId: 4, studyDate: '2026-12-16', today: today);
      expect(p.stage, 1);
      expect(p.nextReviewDate, '2026-12-18');
    });

    test('12-17 elapsed 1 -> stage 0 next 12-18 due today', () {
      final p = catchUpProgress(wordId: 5, studyDate: '2026-12-17', today: today);
      expect(p.stage, 0);
      expect(p.nextReviewDate, '2026-12-18');
    });

    test('today -> no catch up', () {
      final p = catchUpProgress(wordId: 6, studyDate: today, today: today);
      expect(p.stage, 0);
      expect(p.nextReviewDate, DateUtils.addDays(today, 1));
    });

    test('long ago -> mastered', () {
      final p = catchUpProgress(wordId: 7, studyDate: '2026-10-01', today: today);
      expect(p.status, ProgressStatus.mastered);
      expect(p.nextReviewDate, isNull);
    });
  });
}
