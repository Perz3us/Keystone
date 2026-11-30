import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:keystone/modules/noobwrt/alerts/alert_models.dart';
import 'package:keystone/modules/noobwrt/alerts/alert_notify_plan.dart';

const alertsPayload = 'alerts';

final alertTaps = ValueNotifier<int>(0);

final _notes = FlutterLocalNotificationsPlugin();
Future<void>? _started;

class AlertNote {
  const AlertNote(this.id, this.title, this.body);

  final int id;
  final String title;
  final String body;
}

AlertNote? alertNote(NotifyPlan plan, String routerName) {
  const positive = 0x7fffffff;
  switch (plan) {
    case NotifyNone():
      return null;
    case NotifyOne(:final event):
      return AlertNote(
        Object.hash(routerName, event.id) & positive,
        alertTitle(event),
        routerName,
      );
    case NotifySummary(:final events):
      final latest = alertTitle(events.last);
      return AlertNote(
        routerName.hashCode & positive,
        '${events.length} events while you were away',
        '$routerName · Latest: $latest',
      );
  }
}

void countAlertTap(String? payload) {
  if (payload == alertsPayload) alertTaps.value += 1;
}

Future<void> initNotifications() {
  const smallIcon = AndroidInitializationSettings('ic_stat_keystone');
  final run = _started ??= _notes.initialize(
    settings: const InitializationSettings(android: smallIcon),
    onDidReceiveNotificationResponse: (tap) => countAlertTap(tap.payload),
  );
  return run.onError((Object e, StackTrace st) {
    _started = null;
    Error.throwWithStackTrace(e, st);
  });
}

Future<void> listenForAlertTaps() async {
  await initNotifications();
  final opened = await _notes.getNotificationAppLaunchDetails();
  if (opened == null || !opened.didNotificationLaunchApp) return;
  countAlertTap(opened.notificationResponse?.payload);
}

AndroidFlutterLocalNotificationsPlugin? _onAndroid() {
  return _notes
      .resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin
      >();
}

Future<bool> notificationsAllowed() async {
  final android = _onAndroid();
  if (android == null) return false;
  return await android.areNotificationsEnabled() ?? false;
}

Future<bool> askForNotifications() async {
  final android = _onAndroid();
  if (android == null) return false;
  return await android.requestNotificationsPermission() ?? false;
}

Future<void> showAlerts(NotifyPlan plan, String routerName) async {
  final note = alertNote(plan, routerName);
  if (note == null) return;
  await initNotifications();
  const about = 'Outages, new devices, data and signal';
  const channel = AndroidNotificationDetails(
    'keystone_alerts',
    'Router alerts',
    channelDescription: about,
  );
  await _notes.show(
    id: note.id,
    title: note.title,
    body: note.body,
    notificationDetails: const NotificationDetails(android: channel),
    payload: alertsPayload,
  );
}
