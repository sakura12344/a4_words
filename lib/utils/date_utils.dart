/// 本地日历日期工具。所有业务日期使用本地日期字符串 YYYY-MM-DD。
class DateUtils {
  DateUtils._();

  /// 本地日期字符串 YYYY-MM-DD -> DateTime（本地时间午夜）
  static DateTime parse(String date) {
    final parts = date.split('-');
    return DateTime(int.parse(parts[0]), int.parse(parts[1]), int.parse(parts[2]));
  }

  /// DateTime -> YYYY-MM-DD
  static String format(DateTime dt) {
    final m = dt.month.toString().padLeft(2, '0');
    final d = dt.day.toString().padLeft(2, '0');
    return '${dt.year}-$m-$d';
  }

  /// 今天（本地日期）
  static String today([DateTime? now]) {
    final n = now ?? DateTime.now();
    return format(n);
  }

  /// 本地日期字符串 + n 天（严格按年月日构造再做日历加法，跨月/跨年/闰年安全）
  static String addDays(String date, int days) {
    final dt = parse(date);
    return format(dt.add(Duration(days: days)));
  }

  /// 计算两个 YYYY-MM-DD 字符串之间的整数天数差（b - a）
  static int diffInDays(String a, String b) {
    return parse(b).difference(parse(a)).inDays;
  }

  /// 是否同一天
  static bool sameDay(String a, String b) => a == b;
}