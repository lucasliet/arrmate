import 'package:arrmate/presentation/screens/calendar/calendar_dates.dart';
import 'package:arrmate/presentation/screens/calendar/providers/calendar_provider.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';

void main() {
  setUpAll(() async {
    await initializeDateFormatting('pt_BR');
    await initializeDateFormatting('en');
  });

  test('movie release dates keep the UTC calendar day', () {
    final event = CalendarEvent(
      releaseDate: DateTime.utc(2026, 12, 15),
      type: CalendarEventType.cinema,
    );

    expect(event.calendarDay, DateTime(2026, 12, 15));
    expect(event.showsClockTime, isFalse);
  });

  test('episode air times keep a local clock', () {
    final event = CalendarEvent(
      releaseDate: DateTime.utc(2026, 12, 15, 2),
      type: CalendarEventType.episode,
    );

    final local = event.releaseDate.toLocal();
    expect(event.calendarDay, DateTime(local.year, local.month, local.day));
    expect(event.showsClockTime, isTrue);
  });

  test('Portuguese headers put the day before the month', () {
    final label = formatCalendarDayLabel(DateTime(2026, 12, 15), 'pt_BR');

    expect(label.toLowerCase(), contains('15 de dezembro'));
    expect(label.toLowerCase(), isNot(contains('dezembro 15')));
  });
}
