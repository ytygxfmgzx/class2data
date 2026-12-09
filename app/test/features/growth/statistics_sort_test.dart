import 'package:class2data/data/database/app_database.dart';
import 'package:class2data/domain/services/course_statistics_service.dart';
import 'package:class2data/features/growth/providers/growth_providers.dart';
import 'package:flutter_test/flutter_test.dart';

KidCourse _course(int id, String name) {
  final now = DateTime(2026, 1, 1);
  return KidCourse(
    id: id,
    childId: 1,
    name: name,
    isArchived: false,
    createdAt: now,
    updatedAt: now,
  );
}

void main() {
  group('sortCoursesByStatistics', () {
    final courses = [
      _course(1, '钢琴'),
      _course(2, '游泳'),
      _course(3, '画画'),
      _course(4, '围棋'),
    ];

    final statsMap = <int, CourseStatistics>{
      1: const CourseStatistics(
        totalDurationMinutes: 120,
        totalSpentCents: 300000,
        remainingCredits: 500,
      ),
      2: const CourseStatistics(
        totalDurationMinutes: 300,
        totalSpentCents: 150000,
        remainingCredits: 1200,
      ),
      3: const CourseStatistics(
        totalDurationMinutes: 120,
        totalSpentCents: 500000,
        remainingCredits: 200,
      ),
      // 课程 4 故意缺失统计数据，验证兜底为 0
    };

    test(
      'sorts by time ratio (duration) descending with spent tie-breaker',
      () {
        final sorted = sortCoursesByStatistics(
          courses: courses,
          statsMap: statsMap,
          sortOrder: StatisticsSortOrder.timeRatioDesc,
        );

        expect(sorted.map((c) => c.id).toList(), [2, 3, 1, 4]);
        // 不修改原始列表顺序
        expect(courses.map((c) => c.id).toList(), [1, 2, 3, 4]);
      },
    );

    test('sorts by spent ratio descending', () {
      final sorted = sortCoursesByStatistics(
        courses: courses,
        statsMap: statsMap,
        sortOrder: StatisticsSortOrder.spentRatioDesc,
      );

      expect(sorted.map((c) => c.id).toList(), [3, 1, 2, 4]);
    });

    test('sorts by remaining credits descending', () {
      final sorted = sortCoursesByStatistics(
        courses: courses,
        statsMap: statsMap,
        sortOrder: StatisticsSortOrder.remainingCreditsDesc,
      );

      expect(sorted.map((c) => c.id).toList(), [2, 1, 3, 4]);
    });

    test('preserves original order when defaultOrder is selected', () {
      final sorted = sortCoursesByStatistics(
        courses: courses,
        statsMap: statsMap,
        sortOrder: StatisticsSortOrder.defaultOrder,
      );

      expect(sorted.map((c) => c.id).toList(), [1, 2, 3, 4]);
    });
  });
}
