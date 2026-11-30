import 'package:flutter_test/flutter_test.dart';
import 'package:keystone/background/notifier.dart';
import 'package:keystone/modules/noobwrt/alerts/alert_models.dart';
import 'package:keystone/modules/noobwrt/alerts/alert_notify_plan.dart';

AlertEvent event(int id, AlertType type) => AlertEvent(
  id: id,
  type: type,
  start: DateTime.utc(2026, 11, 28, 9),
  end: null,
  approx: false,
  detail: const {},
);

void main() {
  final plugged = event(7, AlertType.internet);

  test('nothing to say for NotifyNone', () {
    expect(alertNote(const NotifyNone(), 'AW1000'), isNull);
  });

  test('one event uses its title and the router name', () {
    final note = alertNote(NotifyOne(plugged), 'AW1000')!;
    expect(note.title, alertTitle(plugged));
    expect(note.body, 'AW1000');
    expect(note.id, Object.hash('AW1000', 7) & 0x7fffffff);
    expect(note.id, greaterThanOrEqualTo(0));
  });

  test('a summary counts the events and names the latest', () {
    final events = [plugged, event(8, AlertType.device)];
    final note = alertNote(NotifySummary(events), 'AW1000')!;
    expect(note.title, '2 events while you were away');
    expect(note.body, 'AW1000 · Latest: ${alertTitle(events.last)}');
    expect(note.id, 'AW1000'.hashCode & 0x7fffffff);
  });

  test('only the alerts payload counts as a tap', () {
    final before = alertTaps.value;
    countAlertTap('something else');
    countAlertTap(null);
    expect(alertTaps.value, before);
    countAlertTap(alertsPayload);
    expect(alertTaps.value, before + 1);
  });
}
