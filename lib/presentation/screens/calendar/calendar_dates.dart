import 'package:intl/intl.dart';

/// Formats a calendar section header in the order the [localeName] expects.
///
/// English keeps `Tuesday, December 15`. Portuguese and Spanish put the day
/// number before the month (`terça-feira, 15 de dezembro`).
String formatCalendarDayLabel(DateTime date, String localeName) {
  final language = localeName.split(RegExp('[_-]')).first.toLowerCase();
  final pattern = switch (language) {
    'pt' || 'es' => "EEEE, d 'de' MMMM",
    _ => 'EEEE, MMMM d',
  };
  return DateFormat(pattern, localeName).format(date);
}
