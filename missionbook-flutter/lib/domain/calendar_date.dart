/// 按传入时区的日历字段生成日期键，调用方决定业务时区。
String calendarDate(DateTime date) =>
    '${date.year.toString().padLeft(4, '0')}-'
    '${date.month.toString().padLeft(2, '0')}-'
    '${date.day.toString().padLeft(2, '0')}';

/// 日历日期用 UTC 零点表示，避开设备时区的跳日和夏令时。
DateTime validateScheduledDate(String value) {
  if (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(value)) {
    throw ArgumentError('日期格式必须为 YYYY-MM-DD');
  }
  final date = DateTime.tryParse('${value}T00:00:00Z');
  if (date == null || calendarDate(date) != value) throw ArgumentError('日期不存在');
  return date;
}

/// 按传入时刻的日历字段和实际偏移输出，可直接作为 [parseZonedInstant] 的输入。
String formatZonedInstant(DateTime local) {
  final minutes = local.timeZoneOffset.inMinutes;
  String two(int value) => value.toString().padLeft(2, '0');
  final offset =
      '${minutes < 0 ? '-' : '+'}${two(minutes.abs() ~/ 60)}:${two(minutes.abs() % 60)}';
  final stamp = DateTime.utc(
    local.year,
    local.month,
    local.day,
    local.hour,
    local.minute,
    local.second,
    local.millisecond,
    local.microsecond,
  ).toIso8601String();
  return '${stamp.substring(0, stamp.length - 1)}$offset';
}

/// 不接受无时区或会被 DateTime.parse 自动顺延的时刻。
DateTime parseZonedInstant(String value, String label) {
  final match = RegExp(
    r'^(\d{4})-?(\d{2})-?(\d{2})[Tt ]([01]\d|2[0-3])'
    r'(?::?[0-5]\d(?::?[0-5]\d(?:[.,]\d+)?)?)? ?(?:Z|[+-](?:[01]\d|2[0-3]):[0-5]\d)$',
  ).firstMatch(value);
  if (match != null) {
    validateScheduledDate('${match[1]}-${match[2]}-${match[3]}');
    final instant = DateTime.tryParse(value);
    if (instant != null) return instant.toUtc();
  }
  throw ArgumentError('$label必须是含时区的有效 ISO8601 时刻');
}
