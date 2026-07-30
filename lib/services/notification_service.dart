import 'package:flutter_local_notifications/flutter_local_notifications.dart';

class NotificationService {
  final FlutterLocalNotificationsPlugin _notificationsPlugin =
      FlutterLocalNotificationsPlugin();

  bool _initialized = false;
  bool? _notificationsAllowed;
  int _nextNotificationId = 1000;
  static const int _voiceToggleNotificationId = 901;

  /// Callback for voice toggle notification taps
  static void Function()? onVoiceToggleTapped;

  Future<void> init() async {
    if (_initialized) return;

    const AndroidInitializationSettings initializationSettingsAndroid =
        AndroidInitializationSettings('@mipmap/ic_launcher');

    final darwinSettings = DarwinInitializationSettings(
      requestAlertPermission: true,
      requestBadgePermission: true,
      requestSoundPermission: true,
    );

    final InitializationSettings initializationSettings =
        InitializationSettings(
      android: initializationSettingsAndroid,
      iOS: darwinSettings,
    );

    await _notificationsPlugin.initialize(
      initializationSettings,
      onDidReceiveNotificationResponse: (response) {
        if (response.payload == 'voice_toggle' &&
            onVoiceToggleTapped != null) {
          onVoiceToggleTapped!();
        }
      },
    );
    _initialized = true;
  }

  Future<bool> requestPermission() async {
    if (!_initialized) await init();
    if (_notificationsAllowed != null) return _notificationsAllowed!;

    final android = _notificationsPlugin
        .resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin
        >();
    final granted = await android?.requestNotificationsPermission();
    _notificationsAllowed = granted ?? true;
    return _notificationsAllowed!;
  }

  Future<void> showTaskCompleteNotification(String title, String body) async {
    if (!_initialized) await init();
    if (!await requestPermission()) return;

    final AndroidNotificationDetails androidPlatformChannelSpecifics =
        AndroidNotificationDetails(
      'task_completion_channel',
      'Task Completions',
      channelDescription: 'Notifications for when a task completes',
      importance: Importance.max,
      priority: Priority.high,
      playSound: true,
      enableVibration: true,
      category: AndroidNotificationCategory.status,
      styleInformation: BigTextStyleInformation(body),
    );

    final NotificationDetails platformChannelSpecifics = NotificationDetails(
      android: androidPlatformChannelSpecifics,
    );

    await _notificationsPlugin.show(
      _nextNotificationId++,
      title,
      body,
      platformChannelSpecifics,
    );
  }

  Future<void> showVoiceToggleNotification({required bool isListening}) async {
    if (!_initialized) await init();
    if (!await requestPermission()) return;

    final AndroidNotificationDetails androidPlatformChannelSpecifics =
        AndroidNotificationDetails(
      'voice_toggle_channel',
      'Quick Voice',
      channelDescription: 'Quick access to voice commands',
      importance: Importance.low,
      priority: Priority.low,
      ongoing: true,
      autoCancel: false,
      silent: true,
      category: AndroidNotificationCategory.service,
      styleInformation: BigTextStyleInformation(
        isListening
            ? 'Listening for voice commands...'
            : 'Tap to start voice command',
      ),
    );

    final NotificationDetails platformChannelSpecifics = NotificationDetails(
      android: androidPlatformChannelSpecifics,
    );

    await _notificationsPlugin.show(
      _voiceToggleNotificationId,
      isListening ? 'StrangerAgent - Listening...' : 'StrangerAgent',
      isListening
          ? 'Listening for voice commands...'
          : 'Tap to start voice command',
      platformChannelSpecifics,
      payload: 'voice_toggle',
    );
  }

  Future<void> cancelVoiceToggleNotification() async {
    await _notificationsPlugin.cancel(_voiceToggleNotificationId);
  }
}
