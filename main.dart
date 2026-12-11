import 'dart:math' as math;
import 'package:device_calendar/device_calendar.dart';
import 'package:timezone/timezone.dart' as tz;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_naver_map/flutter_naver_map.dart';
import 'package:geolocator/geolocator.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:timezone/data/latest.dart' as tzdata;
import 'package:intl/intl.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'dart:async';
import 'package:permission_handler/permission_handler.dart';
import 'package:stayapp/add_schedule_bottom_sheet.dart';
import 'package:stayapp/point_page.dart';
import 'Welcome.dart';
import 'camera_timer_page.dart';
import 'firebase_options.dart';
import 'letter_page.dart';
import 'login_page.dart';
import 'map.dart';
import 'timetable_page.dart';
import 'diary_page.dart';
import 'timer_page.dart';
import 'stats_page.dart';
import 'menu.dart';
import 'package:firebase_app_check/firebase_app_check.dart';
import 'package:flutter/foundation.dart';


bool _isCalendarSchedule(Map<String, dynamic> data) =>
    data['source'] == 'calendar' || data['calendar_event_id'] != null ||
        data['is_calendar_sync'] == true || data['is_device_calendar'] == true;

bool _isAllDayCalendarSchedule(Map<String, dynamic> data) {
  if (!_isCalendarSchedule(data)) return false;
  for (final key in ['is_all_day', 'all_day', 'allDay', 'isAllDay']) {
    final value = data[key];
    if (value == true || value == 1 || value?.toString().toLowerCase() == 'true' || value?.toString() == '1') return true;
  }

  if (data['is_all_day'] == false || data['all_day'] == false || data['allDay'] == false || data['isAllDay'] == false) return false;

  DateTime? parse(dynamic value) {
    if (value is Timestamp) return value.toDate().toLocal();
    if (value is DateTime) return value.toLocal();
    return DateTime.tryParse(value?.toString() ?? '')?.toLocal();
  }
  final start = parse(data['start_datetime'] ?? data['start_time']);
  final end = parse(data['end_datetime'] ?? data['end_time']);
  if (start == null || end == null) return false;
  return start.hour == 0 && start.minute == 0 &&
      end.hour == 0 && end.minute == 0 &&
      end.difference(start).inMinutes >= 1440;
}


List<Map<String, dynamic>> _uniqueStaySchedules(List<Map<String, dynamic>> rows) {
  DateTime? time(Map<String, dynamic> s, bool end) {
    final v = end ? (s['end_datetime'] ?? s['end_time'] ?? s['endtime'] ?? s['endTime'])
        : (s['start_datetime'] ?? s['start_time'] ?? s['starttime'] ?? s['startTime']);
    if (v is Timestamp) return v.toDate();
    if (v is DateTime) return v;
    final raw = v?.toString().trim() ?? '';
    final date = (s['date_str'] ?? s['dateStr'])?.toString() ?? '';
    return DateTime.tryParse(raw) ?? DateTime.tryParse('$date $raw');
  }
  String label(Map<String, dynamic> s) {
    final title = s['title']?.toString().trim() ?? '';
    return (title.isEmpty ? (s['subject'] ?? '').toString() : title)
        .trim().replaceAll(RegExp(r'\s+'), ' ').toLowerCase();
  }
  String id(Map<String, dynamic> s) => (s['doc_id'] ?? '').toString();
  bool terminal(Map<String, dynamic> s) =>
      ['completed','success','failed','cancelled','deleted','used','give_up','given_up','abandoned','timer_started'].contains(s['status']?.toString().trim().toLowerCase()) ||
          s['is_success'] == true || s['is_failed'] == true || s['isFinished'] == true || s['is_finished'] == true || s['timer_started'] == true ||
          (s['give_up_reason']?.toString().trim().isNotEmpty ?? false);
  bool located(Map<String, dynamic> s) =>
      (s['place_lat'] ?? s['lat'] ?? s['latitude']) != null &&
          (s['place_lng'] ?? s['lng'] ?? s['longitude']) != null;
  int score(Map<String, dynamic> s) => (terminal(s) ? 100 : 0) +
      (located(s) ? 10 : 0) + (id(s).startsWith('cal_') ? 1 : 0);
  bool same(Map<String, dynamic> a, Map<String, dynamic> b) {
    if (id(a).isNotEmpty && id(a) == id(b)) return true;
    final sa = time(a, false), sb = time(b, false);
    if (sa == null || sb == null || sa.millisecondsSinceEpoch ~/ 60000 != sb.millisecondsSinceEpoch ~/ 60000) return false;
    final ea = time(a, true), eb = time(b, true);
    final ka = a['calendar_occurrence_key']?.toString() ?? '';
    final kb = b['calendar_occurrence_key']?.toString() ?? '';
    if (ka.isNotEmpty && ka == kb) return true;
    final ia = a['calendar_event_id']?.toString() ?? '';
    final ib = b['calendar_event_id']?.toString() ?? '';
    final ca = a['calendar_id']?.toString() ?? '';
    final cb = b['calendar_id']?.toString() ?? '';
    if (ia.isNotEmpty && ia == ib && (ca.isEmpty || cb.isEmpty || ca == cb)) return true;

    return label(a).isNotEmpty && label(a) == label(b) && ea != null && eb != null &&
        ea.millisecondsSinceEpoch ~/ 60000 == eb.millisecondsSinceEpoch ~/ 60000;
  }
  final result = <Map<String, dynamic>>[];
  for (final row in rows) {
    if (_isAllDayCalendarSchedule(row)) continue;
    final matches = result.where((r) => same(r, row)).toList();
    var best = row;
    for (final old in matches) {
      if (score(old) > score(best) || (score(old) == score(best) && id(old).compareTo(id(best)) < 0)) best = old;
    }
    result.removeWhere((r) => matches.contains(r));
    result.add(best);
  }
  return result;
}

bool _manualStudyOpen = false;
const Color pointColor = Color(0xFF35B7E6);
const Color bgColor = Color(0xFFFFFFFF);
final ValueNotifier<ThemeMode> themeModeNotifier = ValueNotifier(ThemeMode.light);

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  await SystemChrome.setPreferredOrientations([
    DeviceOrientation.portraitUp,
  ]);
  await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);

  await Firebase.initializeApp(
    options: DefaultFirebaseOptions.currentPlatform,
  );

  try {
    await FirebaseAppCheck.instance.activate(
      androidProvider: kDebugMode
          ? AndroidProvider.debug
          : AndroidProvider.playIntegrity,
    );

    await FirebaseAppCheck.instance.setTokenAutoRefreshEnabled(true);

    debugPrint('Firebase App Check 초기화 완료: '
        '${kDebugMode ? "Debug (개발용)" : "Play Integrity (배포용)"}');
  } catch (e, stackTrace) {

    debugPrint('Firebase App Check 초기화 오류: $e');
    debugPrint('$stackTrace');
  }

  await MobileAds.instance.initialize();

  await FlutterNaverMap().init(
    clientId: 'gcoze7lkvx',
  );
  final prefs = await SharedPreferences.getInstance();
  final bool isDarkMode = prefs.getBool('isDarkMode') ?? false;

  themeModeNotifier.value =
  isDarkMode ? ThemeMode.dark : ThemeMode.light;

  runApp(const StayApp());



}

class StayApp extends StatelessWidget {
  const StayApp({super.key});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<ThemeMode>(
      valueListenable: themeModeNotifier,
      builder: (context, currentMode, child) {
        return MaterialApp(
          localizationsDelegates: const [
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          supportedLocales: const [
            Locale('ko', 'KR'),
            Locale('en', 'US'),
          ],
          locale: const Locale('ko', 'KR'),
          debugShowCheckedModeBanner: false,

          themeMode: currentMode,

          theme: ThemeData(
            useMaterial3: true,
            brightness: Brightness.light,
            scaffoldBackgroundColor: const Color(0xFFFFFFFF),
            canvasColor: const Color(0xFFFFFFFF),
            cardColor: Colors.white,

            appBarTheme: const AppBarTheme(
              backgroundColor: Colors.white,
              foregroundColor: Color(0xFF1E293B),
              elevation: 0,
            ),

            dialogTheme: const DialogThemeData(
              backgroundColor: Colors.white,
            ),

            bottomSheetTheme: const BottomSheetThemeData(
              backgroundColor: Colors.white,
            ),

            colorScheme: ColorScheme.fromSeed(
              seedColor: pointColor,
              brightness: Brightness.light,
            ),
          ),

          darkTheme: ThemeData(
            useMaterial3: true,
            brightness: Brightness.dark,

            scaffoldBackgroundColor: const Color(0xFF121212),
            canvasColor: const Color(0xFF121212),
            cardColor: const Color(0xFF1E1E1E),

            appBarTheme: const AppBarTheme(
              backgroundColor: Color(0xFF1E1E1E),
              foregroundColor: Colors.white,
              elevation: 0,
            ),

            dialogTheme: const DialogThemeData(
              backgroundColor: Color(0xFF1E1E1E),
            ),

            bottomSheetTheme: const BottomSheetThemeData(
              backgroundColor: Color(0xFF1E1E1E),
            ),

            colorScheme: ColorScheme.fromSeed(
              seedColor: pointColor,
              brightness: Brightness.dark,
            ),

            inputDecorationTheme: const InputDecorationTheme(
              filled: true,
              fillColor: Color(0xFF2A2A2A),
            ),
          ),

          home: const SplashCheckScreen(),
        );
      },
    );
  }
}

class SplashCheckScreen extends StatefulWidget {
  const SplashCheckScreen({super.key});

  @override
  State<SplashCheckScreen> createState() => _SplashCheckScreenState();
}

class _SplashCheckScreenState extends State<SplashCheckScreen>
    with SingleTickerProviderStateMixin {
  bool _isDarkMode = false;
  late final AnimationController _introController;
  late final Stopwatch _introClock;
  bool _routing = false;

  @override
  void initState() {
    super.initState();
    _introClock = Stopwatch()..start();
    _introController = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 2200),
    )..repeat();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _checkUser();
    });
  }

  Future<void> toggleDarkMode(bool value) async {
    setState(() {
      _isDarkMode = value;
    });


    themeModeNotifier.value =
    value ? ThemeMode.dark : ThemeMode.light;

    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('isDarkMode', value);
  }
  Future<void> _checkUser() async {
    try {
      final user = FirebaseAuth.instance.currentUser;

      if (user == null) {
        _go(const LoginPage());
        return;
      }

      final profileDoc = await FirebaseFirestore.instance
          .collection('users')
          .doc(user.uid)
          .collection('user_profile')
          .doc('current')
          .get();

      final data = profileDoc.data();

      final bool onboardingCompleted = profileDoc.exists &&
          (data?['name']?.toString().trim().isNotEmpty ?? false) &&
          (data?['goal']?.toString().trim().isNotEmpty ?? false);

      if (!onboardingCompleted) {
        _go(const WelcomePage());
      } else {
        _go(const RootScreen());
      }
    } catch (e) {
      debugPrint("초기 라우팅 오류: $e");
      _go(const LoginPage());
    }
  }

  Future<void> _go(Widget page) async {
    if (!mounted || _routing) return;
    _routing = true;
    final remaining = 1400 - _introClock.elapsedMilliseconds;
    if (remaining > 0) {
      await Future<void>.delayed(Duration(milliseconds: remaining));
    }
    if (!mounted) return;
    Navigator.pushReplacement(
      context,
      PageRouteBuilder<void>(
        pageBuilder: (_, __, ___) => page,
        transitionDuration: const Duration(milliseconds: 280),
        transitionsBuilder: (_, animation, __, child) =>
            FadeTransition(opacity: animation, child: child),
      ),
    );
  }

  @override
  void dispose() {
    _introController.dispose();
    _introClock.stop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Scaffold(
      backgroundColor: dark ? const Color(0xFF121212) : const Color(0xFFF5FAFC),
      body: Center(
        child: LayoutBuilder(builder: (context, constraints) {
          final size = (constraints.maxWidth * 0.56).clamp(100.0, 260.0).toDouble();
          return Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              AnimatedBuilder(
                animation: _introController,
                builder: (_, __) => CustomPaint(
                  size: Size.square(size),
                  painter: _StayOrbitPainter(_introController.value),
                ),
              ),
              SizedBox(height: size * 0.19),
              Text('STAY', style: TextStyle(
                color: dark ? Colors.white : const Color(0xFF17242E),
                fontSize: size * 0.26,
                fontWeight: FontWeight.w800,
                letterSpacing: size * 0.075,
                height: 1.1,
              )),
            ],
          );
        }),
      ),
    );
  }
}

class _StayOrbitPainter extends CustomPainter {
  final double progress;
  const _StayOrbitPainter(this.progress);

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final radius = size.shortestSide / 2 - 2;
    const blue = Color(0xFF00B9E8);
    for (var i = 0; i < 3; i++) {
      canvas.drawCircle(center, radius * [0.54, 0.78, 1.0][i], Paint()
        ..color = blue.withOpacity([0.85, 0.40, 0.22][i])
        ..style = PaintingStyle.stroke
        ..strokeWidth = i == 0 ? 2.0 : 1.15);
    }
    canvas.drawCircle(center, radius * 0.16, Paint()..color = blue);
    final angle = progress * 2 * math.pi;
    final orbit = center + Offset(math.cos(angle), math.sin(angle)) * (radius * 0.78);
    canvas.drawCircle(orbit, radius * 0.067, Paint()..color = blue);
  }

  @override
  bool shouldRepaint(covariant _StayOrbitPainter oldDelegate) =>
      oldDelegate.progress != progress;
}


class RootScreen extends StatefulWidget {
  const RootScreen({super.key});
  @override
  State<RootScreen> createState() => _RootScreenState();
}

class _RootScreenState extends State<RootScreen> with WidgetsBindingObserver {
  int _selectedIndex = 0;
  bool _statsVisited = false;
  bool _isNavigating = false;
  bool _isTimerOpen = false;
  StreamSubscription<QuerySnapshot>? _scheduleSubscription;
  List<Map<String, dynamic>> _cachedSchedules = [];
  final Set<String> _triggeredSchedules = {};
  List<Map<String, dynamic>> _allSchedules = [];
  late final List<Widget> _pages;
  final GlobalKey<_HomePageState> _homeKey = GlobalKey<_HomePageState>();
  final FlutterLocalNotificationsPlugin _notifications = FlutterLocalNotificationsPlugin();
  Timer? _secondTimer;


  @override
  void initState() {
    super.initState();

    _pages = [
      HomePage(key: _homeKey),
      const TimetablePage(),
      const StatsPage(),
      const DiaryPage(),
    ];

    WidgetsBinding.instance.addObserver(this);

    _initNotifications();
    _listenSchedules();
    _startTimerLoop();
  }
  @override
  void dispose() {
    _secondTimer?.cancel();
    _scheduleSubscription?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  Future<void> _schedule30MinuteNotification(
      Map<String, dynamic> schedule,
      ) async {
    try {
      final String scheduleId =
          schedule['doc_id']?.toString().trim() ?? '';

      if (scheduleId.isEmpty) {
        debugPrint('🔔 알림 취소: scheduleId 없음');
        return;
      }

      final DateTime? startTime = _parseScheduleDateTime(
        schedule['start_datetime'] ?? schedule['start_time'],
        dateStr: schedule['date_str']?.toString(),
      );

      if (startTime == null) {
        debugPrint('🔔 알림 취소: 시작 시간 파싱 실패');
        return;
      }

      final DateTime notificationTime =
      startTime.subtract(const Duration(minutes: 30));

      if (!notificationTime.isAfter(DateTime.now())) {
        debugPrint(
          '🔔 알림 취소: 이미 지난 시간 $notificationTime',
        );
        return;
      }

      String title = '일정';
      final dynamic titleValue = schedule['title'] ?? schedule['subject'];
      if (titleValue != null && titleValue.toString().trim().isNotEmpty) {
        title = titleValue.toString().trim();
      }

      String location = '';
      final dynamic locValue = schedule['place_name'] ??
          schedule['location_name'] ??
          schedule['spot_name'] ??
          schedule['location'] ??
          schedule['place'] ??
          schedule['venue'];

      if (locValue != null && locValue.toString().trim().isNotEmpty) {
        location = locValue.toString().trim();
      }

      final String startText = DateFormat('HH:mm').format(startTime);

      final String notificationTitle = '[30분 전] $title';
      final String notificationBody = location.isNotEmpty
          ? '시간: $startText\n장소: $location'
          : '시간: $startText';

      final int notificationId = scheduleId.hashCode.abs() % 2147483647;

      const NotificationDetails notificationDetails = NotificationDetails(
        android: AndroidNotificationDetails(
          'schedule_reminder',
          '일정 알림',
          channelDescription: '일정 시작 30분 전 알림',
          importance: Importance.max,
          priority: Priority.high,
          icon: 'ic_notification',
          styleInformation: BigTextStyleInformation(''),
          showWhen: true,
        ),
        iOS: DarwinNotificationDetails(
          presentAlert: true,
          presentBadge: true,
          presentSound: true,
        ),
      );

      final tz.TZDateTime scheduledDate = tz.TZDateTime.from(
        notificationTime,
        tz.local,
      );

      await _notifications.cancel(notificationId);

      await _notifications.zonedSchedule(
        notificationId,
        notificationTitle,
        notificationBody,
        scheduledDate,
        notificationDetails,
        uiLocalNotificationDateInterpretation:
        UILocalNotificationDateInterpretation.absoluteTime,
        androidScheduleMode: AndroidScheduleMode.exactAllowWhileIdle,
        payload: scheduleId,
      );

      debugPrint(
        '🔔 30분 전 알림 예약 성공!\n'
            '제목: $title\n'
            '시간: $startText\n'
            '장소명: ${location.isNotEmpty ? location : "미지정"}\n'
            '예약 시각: $scheduledDate',
      );
    } catch (e, stackTrace) {
      debugPrint('❌ 30분 전 알림 예약 오류: $e');
      debugPrint('$stackTrace');
    }
  }

  Future<void> _initNotifications() async {
    tzdata.initializeTimeZones();

    const androidSettings = AndroidInitializationSettings(
      '@mipmap/ic_launcher',
    );

    const iosSettings = DarwinInitializationSettings(
      requestAlertPermission: false,
      requestBadgePermission: false,
      requestSoundPermission: false,
    );

    const settings = InitializationSettings(
      android: androidSettings,
      iOS: iosSettings,
    );

    await _notifications.initialize(settings);

    await _notifications
        .resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin>()
        ?.requestNotificationsPermission();

    await _notifications
        .resolvePlatformSpecificImplementation<
        IOSFlutterLocalNotificationsPlugin>()
        ?.requestPermissions(
      alert: true,
      badge: true,
      sound: true,
    );
  }

  Future<bool> _isAtDesignatedLocation(
      double? targetLat,
      double? targetLng,
      ) async {
    if (targetLat == null || targetLng == null) {
      return true;
    }

    try {
      bool serviceEnabled = await Geolocator.isLocationServiceEnabled();

      if (!serviceEnabled) {
        debugPrint('❌ 위치 서비스가 꺼져 있음');
        return false;
      }

      LocationPermission permission =
      await Geolocator.checkPermission();

      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
      }

      if (permission == LocationPermission.denied ||
          permission == LocationPermission.deniedForever) {
        debugPrint('❌ 위치 권한 없음');
        return false;
      }

      final position = await Geolocator.getCurrentPosition(
        desiredAccuracy: LocationAccuracy.high,
      );

      const double allowedDistance = 100.0;

      final distance = Geolocator.distanceBetween(
        position.latitude,
        position.longitude,
        targetLat,
        targetLng,
      );

      debugPrint('==============================');
      debugPrint('📍 위치 검사');
      debugPrint('현재 위치: ${position.latitude}, ${position.longitude}');
      debugPrint('지정 위치: $targetLat, $targetLng');
      debugPrint('거리: ${distance.toStringAsFixed(1)}m');
      debugPrint('허용 거리: ${allowedDistance}m');
      debugPrint('현재 위치 일치: ${distance <= allowedDistance}');
      debugPrint('==============================');

      return distance <= allowedDistance;
    } catch (e) {
      debugPrint('❌ 위치 확인 오류: $e');

      return false;
    }
  }


  void _startTimerLoop() {
    _secondTimer?.cancel();
    _secondTimer = Timer.periodic(
      const Duration(seconds: 1),
          (_) {
        if (!mounted) return;
        if (_isTimerOpen || _isNavigating || _manualStudyOpen) return;
        _evaluateCachedSchedules();
      },
    );
  }


  Future<void> _evaluateCachedSchedules() async {
    if (!mounted) return;
    if (_isTimerOpen || _isNavigating || _manualStudyOpen) return;
    if (_cachedSchedules.isEmpty) return;

    final now = DateTime.now();
    final todayDate = DateTime(
      now.year,
      now.month,
      now.day,
    );
    final todayStr = DateFormat('yyyy-MM-dd').format(now);

    final home = _homeKey.currentState;
    final liveById = <String, Map<String, dynamic>>{
      if (home != null)
        for (final row in home._upcomingHomeSchedules())
          if (row['doc_id'] != null) row['doc_id'].toString(): row,
    };
    final effectiveSchedules = <Map<String, dynamic>>[];
    for (final stored in _cachedSchedules) {
      if (!_isCalendarSchedule(stored) || home == null) {
        effectiveSchedules.add(stored);
        continue;
      }
      final start = home._homeStart(stored);
      final dateKey = start == null ? '' : DateFormat('yyyy-MM-dd').format(start);
      final verified = home._homeCalendarUid == FirebaseAuth.instance.currentUser?.uid &&
          ((home._homeCompleteByDate[dateKey] ?? false) ||
              (home._homeVerifiedByDate[dateKey]?.contains(stored['calendar_id']?.toString()) ?? false));
      final latest = liveById[stored['doc_id']?.toString()];
      if (latest != null) {
        effectiveSchedules.add(latest);
      } else if (!verified && !home._homeCalendarBusy) {
        effectiveSchedules.add(stored);
      }
    }
    for (final data in effectiveSchedules) {
      if (!mounted) return;
      if (_isTimerOpen || _isNavigating || _manualStudyOpen) return;

      final String scheduleId =
          data['doc_id']?.toString() ??
              data['calendar_event_id']?.toString() ??
              data['eventId']?.toString() ??
              data['event_id']?.toString() ??
              '';

      if (scheduleId.isEmpty) {
        continue;
      }

      if (_triggeredSchedules.contains(scheduleId)) {
        continue;
      }

      final String status =
          data['status']?.toString().toLowerCase().trim() ?? '';

      if (status == 'timer_started' ||
          status == 'completed' ||
          status == 'cancelled' ||
          status == 'deleted' ||
          status == 'failed' ||
          status == 'used') {
        _triggeredSchedules.add(scheduleId);

        debugPrint(
          '⏭️ 이미 사용된 일정 → 타이머 실행하지 않음\n'
              'scheduleId: $scheduleId\n'
              'status: $status',
        );

        continue;
      }

      final String giveUpReason =
          data['give_up_reason']?.toString().trim() ?? '';

      if (giveUpReason.isNotEmpty) {
        _triggeredSchedules.add(scheduleId);

        debugPrint(
          '⏭️ 이미 포기한 일정 → 타이머 실행하지 않음\n'
              'scheduleId: $scheduleId',
        );

        continue;
      }

      final String dateStr =
          data['date_str']?.toString() ??
              data['dateStr']?.toString() ??
              '';

      if (dateStr.isNotEmpty) {
        final DateTime? parsedDate =
        DateTime.tryParse(dateStr);

        if (parsedDate != null) {
          final DateTime targetDate = DateTime(
            parsedDate.year,
            parsedDate.month,
            parsedDate.day,
          );

          if (targetDate.isBefore(todayDate)) {
            _triggeredSchedules.add(scheduleId);
            continue;
          }

          if (targetDate.isAfter(todayDate)) {
            continue;
          }
        }
      }

      final dynamic startValue =
          data['start_datetime'] ??
              data['start_time'] ??
              data['startTime'] ??
              data['starttime'] ??
              data['startTimeStr'];

      final DateTime? startTime =
      _parseScheduleDateTime(
        startValue,
        dateStr: dateStr.isNotEmpty
            ? dateStr
            : todayStr,
      );

      if (startTime == null) {
        debugPrint(
          '⚠️ 일정 시작시간 파싱 실패: $scheduleId',
        );
        continue;
      }

      final dynamic endValue =
          data['end_datetime'] ??
              data['end_time'] ??
              data['endTime'] ??
              data['endtime'] ??
              data['endTimeStr'];

      final DateTime? endTime =
      _parseScheduleDateTime(
        endValue,
        dateStr: dateStr.isNotEmpty
            ? dateStr
            : todayStr,
      );

      if (now.isBefore(startTime)) {
        continue;
      }

      if (endTime != null &&
          !now.isBefore(endTime)) {
        _triggeredSchedules.add(scheduleId);
        continue;
      }

      double? readCoordinate(dynamic value) {
        if (value == null) return null;

        if (value is num) {
          final double result = value.toDouble();
          return result.isFinite ? result : null;
        }

        final double? result =
        double.tryParse(value.toString().trim());

        if (result == null || !result.isFinite) {
          return null;
        }

        return result;
      }

      final double? lat =
          readCoordinate(data['place_lat']) ??
              readCoordinate(data['placeLat']) ??
              readCoordinate(data['lat']) ??
              readCoordinate(data['gps_lat']) ??
              readCoordinate(data['gpsLat']) ??
              readCoordinate(data['latitude']);

      final double? lng =
          readCoordinate(data['place_lng']) ??
              readCoordinate(data['placeLng']) ??
              readCoordinate(data['lng']) ??
              readCoordinate(data['gps_lng']) ??
              readCoordinate(data['gpsLng']) ??
              readCoordinate(data['longitude']);

      if (lat == null || lng == null) {
        debugPrint(
          '⏭️ 장소 미지정 → 자동 실행하지 않음\n'
              'scheduleId: $scheduleId',
        );
        continue;
      }

      int duration = 0;

      if (endTime != null) {
        duration =
            endTime.difference(startTime).inMinutes;
      }

      if (duration <= 0) {
        duration = _parseDurationMinutes(
          data['target_minutes'] ??
              data['duration_minutes'] ??
              data['durationMinutes'] ??
              data['targetMinutes'],
        );
      }

      if (duration <= 0) {
        duration = 60;
      }

      final bool forceMode =
          data['force'] == true ||
              data['forceMode'] == true ||
              data['is_force_mode'] == true ||
              data['type']?.toString() == 'force';

      final String title =
          data['title']?.toString() ??
              data['subject']?.toString() ??
              data['name']?.toString() ??
              '공부';

      debugPrint('======================================');
      debugPrint('🚀 일정 타이머 실행');
      debugPrint('scheduleId : $scheduleId');
      debugPrint('title      : $title');
      debugPrint('startTime  : $startTime');
      debugPrint('endTime    : $endTime');
      debugPrint('duration   : $duration');
      debugPrint('forceMode  : $forceMode');
      debugPrint('latitude   : $lat');
      debugPrint('longitude  : $lng');
      debugPrint('======================================');

      _triggeredSchedules.add(scheduleId);

      try {
        final user = FirebaseAuth.instance.currentUser;

        if (user != null) {
          await FirebaseFirestore.instance
              .collection('users')
              .doc(user.uid)
              .collection('schedules')
              .doc(scheduleId)
              .set({
            'status': 'timer_started',
            'timer_started': true,
            'timer_started_at': FieldValue.serverTimestamp(),
            'updated_at': FieldValue.serverTimestamp(),
          }, SetOptions(merge: true));
        }
      } catch (e) {
        debugPrint(
          '⚠️ 타이머 실행 상태 저장 오류: $e',
        );
      }

      if (!mounted) return;

      setState(() {
        _isNavigating = true;
        _isTimerOpen = true;
      });

      try {
        if (!forceMode) {
          await Navigator.push(
            context,
            MaterialPageRoute(
              builder: (_) => TimerPage(
                sessionId: scheduleId,
                initialLat: lat,
                initialLng: lng,
                durationMinutes: duration,
                startTime: startTime,
                endTime: endTime,
                title: title,
                forceMode: false,
              ),
            ),
          );
        } else {
          await Navigator.push(
            context,
            MaterialPageRoute(
              builder: (_) => CameraTimerPage(
                sessionId: scheduleId,
                initialLat: lat,
                initialLng: lng,
                durationMinutes: duration,
                startTime: startTime,
                endTime: endTime,
                title: title,
                forceMode: true,
              ),
            ),
          );
        }
      } catch (e, stackTrace) {
        debugPrint(
          '❌ 일정 타이머 화면 이동 오류: $e',
        );
        debugPrint('$stackTrace');
      }

      if (!mounted) return;

      setState(() {
        _isTimerOpen = false;
        _isNavigating = false;
      });

      break;
    }
  }  int _parseDurationMinutes(dynamic value) {
    if (value == null) return 0;
    if (value is int) return value;
    if (value is double) return value.toInt();
    if (value is String) {
      final cleaned = value.replaceAll(RegExp(r'[^0-9]'), '');
      return int.tryParse(cleaned) ?? 0;
    }
    return 0;
  }



  void _forceRefresh() {
    if (mounted) setState(() {});
  }

  Future<void> saveSchedule({
    required Map<String, dynamic> location,
    required DateTime startTime,
    required int duration,
    required String subject,
  }) async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) return;

    final uid = user.uid;

    double? latitude;
    double? longitude;
    String placeName = location["name"]?.toString().trim() ?? "";
    String placeAddress = location["address"]?.toString().trim() ?? "";

    if (placeName.isEmpty && placeAddress.isEmpty) {
      try {
        bool serviceEnabled = await Geolocator.isLocationServiceEnabled();
        if (serviceEnabled) {
          LocationPermission permission = await Geolocator.checkPermission();
          if (permission == LocationPermission.denied) {
            permission = await Geolocator.requestPermission();
          }
          if (permission == LocationPermission.denied || permission == LocationPermission.deniedForever) {
            debugPrint('❌ 위치 권한 없음');
          } else {
            final position = await Geolocator.getCurrentPosition(
              desiredAccuracy: LocationAccuracy.high,
            );
            latitude = position.latitude;
            longitude = position.longitude;
            placeName = "현재 위치";
            placeAddress = "현재 위치 좌표 기준";
          }
        }
      } catch (e) {
        debugPrint('❌ 현재 위치 가져오기 오류: $e');
      }
    } else {
      final dynamic rawLat = location["latitude"] ?? location["lat"];
      final dynamic rawLng = location["longitude"] ?? location["lng"];

      if (rawLat is num) {
        latitude = rawLat.toDouble();
      } else {
        latitude = double.tryParse(rawLat?.toString() ?? '');
      }

      if (rawLng is num) {
        longitude = rawLng.toDouble();
      } else {
        longitude = double.tryParse(rawLng?.toString() ?? '');
      }
    }

    debugPrint('==============================');
    debugPrint('일정 저장');
    debugPrint('장소: $placeName');
    debugPrint('주소: $placeAddress');
    debugPrint('latitude: $latitude');
    debugPrint('longitude: $longitude');
    debugPrint('duration: $duration');
    debugPrint('==============================');

    await FirebaseFirestore.instance
        .collection("users")
        .doc(uid)
        .collection("schedules")
        .add({
      "title": subject,
      "subject": subject,

      "place_name": placeName,
      "place_address": placeAddress,

      "place_lat": latitude,
      "place_lng": longitude,

      "target_minutes": duration,

      "start_datetime": Timestamp.fromDate(startTime),
      "end_datetime": Timestamp.fromDate(
        startTime.add(
          Duration(minutes: duration),
        ),
      ),

      "force": false,

      "created_at": FieldValue.serverTimestamp(),
      "updated_at": FieldValue.serverTimestamp(),
    });
  }


  void _listenSchedules() {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) return;

    _scheduleSubscription?.cancel();
    _scheduleSubscription = FirebaseFirestore.instance
        .collection('users')
        .doc(user.uid)
        .collection('schedules')
        .snapshots()
        .listen((snapshot) {
      final List<Map<String, dynamic>> schedules = _uniqueStaySchedules(snapshot.docs.map((doc) {
        return {
          ...doc.data(),
          'doc_id': doc.id,
        };
      }).where((data) => !_isAllDayCalendarSchedule(data)).toList());

      schedules.sort((a, b) {
        final aTime = _parseScheduleDateTime(
          a['start_time'] ?? a['start_datetime'],
          dateStr: a['date_str']?.toString(),
        ) ??
            DateTime(2099);

        final bTime = _parseScheduleDateTime(
          b['start_time'] ?? b['start_datetime'],
          dateStr: b['date_str']?.toString(),
        ) ??
            DateTime(2099);

        return aTime.compareTo(bTime);
      });

      _cachedSchedules = schedules;

      for (final schedule in schedules) {
        _schedule30MinuteNotification(schedule);
      }

      _evaluateCachedSchedules();
    });
  }
  DateTime? _parseScheduleDateTime(dynamic value, {String? dateStr}) {
    try {
      if (value == null) return null;
      if (value is Timestamp) return value.toDate();
      if (value is DateTime) return value;

      final String text = value.toString().trim();
      final iso = DateTime.tryParse(text);
      if (iso != null) return iso.toLocal();

      final targetDate = dateStr ?? DateFormat('yyyy-MM-dd').format(DateTime.now());

      if (RegExp(r'^\d{1,2}:\d{2}$').hasMatch(text)) {
        final parts = text.split(':');
        return DateTime(
          int.parse(targetDate.substring(0, 4)),
          int.parse(targetDate.substring(5, 7)),
          int.parse(targetDate.substring(8, 10)),
          int.parse(parts[0]),
          int.parse(parts[1]),
        );
      }
      return null;
    } catch (e) {
      return null;
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _evaluateCachedSchedules();
    }
  }


  Future<void> _deleteScheduleImmediately(String scheduleId) async {
    try {
      final user = FirebaseAuth.instance.currentUser;
      if (user == null) return;

      final bool isDark =
          Theme.of(context).brightness == Brightness.dark;

      final Color dialogBackground =
      isDark ? const Color(0xFF1E1E1E) : Colors.white;

      final Color primaryText =
      isDark ? Colors.white : const Color(0xFF111827);

      final Color secondaryText =
      isDark ? Colors.white70 : Colors.black87;

      final targetSchedule = _allSchedules.firstWhere(
            (item) => item['doc_id']?.toString() == scheduleId,
        orElse: () => {},
      );

      final String source = targetSchedule['source'] ?? '';

      if (source == 'calendar') {
        if (mounted) {
          setState(() {});

          showDialog(
            context: context,
            builder: (BuildContext context) {
              return AlertDialog(
                backgroundColor: dialogBackground,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(20),
                ),
                title: Text(
                  "캘린더 일정 삭제 안내",
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.bold,
                    color: primaryText,
                  ),
                ),
                content: Text(
                  "삼성 캘린더 연동 일정은 삼성 캘린더 앱에서 삭제해 주세요.",
                  style: TextStyle(
                    fontSize: 14,
                    color: secondaryText,
                  ),
                ),
                actions: [
                  ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: pointColor,
                      foregroundColor: Colors.white,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                    onPressed: () => Navigator.of(context).pop(),
                    child: const Text(
                      "확인",
                      style: TextStyle(color: Colors.white),
                    ),
                  ),
                ],
              );
            },
          );
        }
        return;
      }

      await FirebaseFirestore.instance
          .collection('users')
          .doc(user.uid)
          .collection('schedules')
          .doc(scheduleId)
          .delete();

      if (mounted) {
        setState(() {
          _allSchedules.removeWhere(
                (item) => item['doc_id']?.toString() == scheduleId,
          );
        });
      }

      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor:
          isDark ? const Color(0xFF2A2A2A) : null,
          content: Text(
            '일정이 삭제되었습니다.',
            style: TextStyle(
              color: isDark ? Colors.white : Colors.white,
            ),
          ),
        ),
      );
    } catch (e) {
      debugPrint("일정 삭제 오류 : $e");
    }
  }


  @override
  Widget build(BuildContext context) {
    final bool isDark =
        Theme.of(context).brightness == Brightness.dark;

    final Color screenBackground =
    isDark ? const Color(0xFF121212) : bgColor;

    final Color navigationBackground =
    isDark ? const Color(0xFF1E1E1E) : Colors.white;

    return Scaffold(
      resizeToAvoidBottomInset: false,
      extendBody: false,

      backgroundColor: screenBackground,

      body: IndexedStack(index: _selectedIndex, children: [
        for (int i = 0; i < _pages.length; i++)
          if (i != 2 || _statsVisited || _selectedIndex == 2) _pages[i] else const SizedBox.shrink(),
      ]),

      bottomNavigationBar: SafeArea(
        top: false,
        child: Container(
          decoration: BoxDecoration(
            color: navigationBackground,
            border: Border(top: BorderSide(color: isDark ? Colors.white12 : const Color(0xFFEDF0F2))),
          ),
          child: BottomAppBar(
            color: navigationBackground,
            elevation: 0,
            padding: EdgeInsets.zero,
            child: SizedBox(
              height: 84,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceAround,
                children: [
                  _buildNavButton(Icons.home_rounded, "홈", 0),
                  _buildNavButton(Icons.bar_chart_rounded, "통계", 2),
                  InkWell(onTap: () async { setState(() => _selectedIndex = 0); await _homeKey.currentState?._startFreeStudy(); },child: Column(mainAxisAlignment: MainAxisAlignment.center,children:[Container(width:54,height:54,decoration:const BoxDecoration(color:pointColor,shape:BoxShape.circle),child:const Icon(Icons.play_circle_outline_rounded,color:Colors.white,size:27)),const SizedBox(height:4),const Text('집중 시작',style:TextStyle(color:pointColor,fontSize:10))])),
                  _buildNavButton(Icons.calendar_month_rounded, "시간표", 1),
                  _buildNavButton(Icons.menu_book_rounded, "일기", 3),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }


  Widget _buildNavButton(
      IconData icon,
      String label,
      int index,
      ) {
    final bool isSelected = _selectedIndex == index;
    final bool isDark =
        Theme.of(context).brightness == Brightness.dark;

    return InkWell(
      borderRadius: BorderRadius.circular(18),
      onTap: () {
        setState(() {
          _selectedIndex = index;
          if (index == 0) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted) _homeKey.currentState?._refreshHomeCalendar();
            });
          }
          if (index == 2) _statsVisited = true;
        });
      },
      child: SizedBox(
        width: 58,
        height: 60,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              width: isSelected ? 42 : 34,
              height: 30,
              decoration: BoxDecoration(
                color: isSelected
                    ? pointColor.withOpacity(0.14)
                    : Colors.transparent,
                borderRadius: BorderRadius.circular(15),
              ),
              child: Icon(
                icon,
                color: isSelected
                    ? pointColor
                    : isDark
                    ? Colors.white54
                    : const Color(0xFF9AA5AE),
                size: isSelected ? 23 : 21,
              ),
            ),
            const SizedBox(height: 3),
            Text(
              label,
              style: TextStyle(
                color: isSelected
                    ? isDark
                    ? Colors.white
                    : const Color(0xFF303B43)
                    : isDark
                    ? Colors.white54
                    : const Color(0xFF9AA5AE),
                fontSize: 10,
                fontWeight:
                isSelected ? FontWeight.w800 : FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
    );
  }

}



class HomePage extends StatefulWidget {
  const HomePage({super.key});
  @override
  State<HomePage> createState() => _HomePageState();
}
class _HomePageState extends State<HomePage> with WidgetsBindingObserver {
  Stream<DocumentSnapshot<Map<String, dynamic>>>? _profileStream;
  StreamSubscription<QuerySnapshot<Map<String, dynamic>>>? _attendanceSubscription;
  bool _attendanceBusy = false;

  void _initAttendance() {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return;
    final userRef = FirebaseFirestore.instance.collection('users').doc(uid);
    _profileStream = userRef.collection('user_profile').doc('current').snapshots();
    _attendanceSubscription = userRef.collection('study_sessions').snapshots().listen(
          (_) => _refreshAttendance(),
      onError: (Object error) => debugPrint('출석 조회 오류: $error'),
    );
  }

  Future<void> _refreshAttendance() async {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null || _attendanceBusy || !mounted) return;
    _attendanceBusy = true;
    try {
      final now = DateTime.now();
      final today = DateFormat('yyyy-MM-dd').format(now);
      final yesterday = DateFormat('yyyy-MM-dd').format(DateTime(now.year, now.month, now.day - 1));
      final userRef = FirebaseFirestore.instance.collection('users').doc(uid);
      final profileRef = userRef.collection('user_profile').doc('current');
      final profile = await profileRef.get();
      if (!profile.exists || profile.data()?['last_attendance_date'] == today) return;
      final sessions = await userRef.collection('study_sessions').where('date', isEqualTo: today).get();
      int minutes = 0;
      for (final doc in sessions.docs) {
        final data = doc.data();
        if (data['is_success'] == true && data['is_failed'] != true) {
          minutes += (data['study_minutes'] as num?)?.toInt() ?? 0;
        }
      }
      if (minutes < 60 || !mounted || FirebaseAuth.instance.currentUser?.uid != uid) return;
      if (DateFormat('yyyy-MM-dd').format(DateTime.now()) != today) return;
      await FirebaseFirestore.instance.runTransaction((tx) async {
        final snap = await tx.get(profileRef);
        final data = snap.data();
        if (data == null || data['last_attendance_date'] == today) return;
        final streak = (data['current_streak'] as num?)?.toInt() ?? 0;
        tx.update(profileRef, {
          'current_streak': data['last_attendance_date'] == yesterday ? streak + 1 : 1,
          'last_attendance_date': today,
        });
      });
    } catch (e) {
      debugPrint('출석 처리 오류: $e');
    } finally {
      _attendanceBusy = false;
    }
  }

  int _schedulePage = 0;
  String _scheduleSignature = '';
  final PageController _studyPager = PageController();
  Timer? _scheduleRefreshTimer;
  Timer? _timelineClockTimer;
  final DeviceCalendarPlugin _homeCalendarPlugin = DeviceCalendarPlugin();
  Timer? _homeCalendarTimer;
  bool _homeCalendarBusy = false;
  bool _homeCalendarPending = false;
  bool _homeCalendarForeground = true;
  String? _homeCalendarDate;
  String? _homeCalendarUid;
  final Map<String, Set<String>> _homeVerifiedByDate = {};
  final Map<String, bool> _homeCompleteByDate = {};
  bool _homeCalendarPermissionGranted = false;
  List<Map<String, dynamic>> _homeLiveCalendar = [];

  final PageController _pageController = PageController(initialPage: 1000);
  final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey<ScaffoldState>();

  final ScrollController _homeScrollController = ScrollController();
  double _timelineMinContentHeight = 0;
  double _timelineDragDistance = 0;
  DateTime _displayDate = DateTime.now();
  DateTime _baseDate = DateTime.now();

  List<Map<String, dynamic>> _allSchedules = [];
  final Set<String> _triggeredSchedules = {};
  bool _isLoadingSchedules = true;
  StreamSubscription<QuerySnapshot>? _scheduleStream;


  @override
  void initState() {
    super.initState();

    WidgetsBinding.instance.addObserver(this);
    _homeCalendarForeground = WidgetsBinding.instance.lifecycleState == null ||
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
    _refreshHomeCalendar();
    _homeCalendarTimer = Timer.periodic(const Duration(seconds: 5), (_) {
      if (_homeCalendarForeground) _refreshHomeCalendar();
    });

    _startRealtimeScheduleSync();
    _initAttendance();
    _scheduleRefreshTimer = Timer.periodic(const Duration(seconds: 30), (_) { if (mounted) { setState(() {}); _refreshAttendance(); } });

    var previousTime = DateTime.now();
    _timelineClockTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      final now = DateTime.now();
      final before = previousTime;
      previousTime = now;
      if (!_homeCalendarForeground) return;
      if (!DateUtils.isSameDay(before, now) || now.isBefore(before) ||
          _todaySchedules().any((schedule) {
            final end = _homeEnd(schedule);
            return end != null && end.isAfter(before) && !end.isAfter(now);
          })) {
        setState(() {});
      }
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _homeCalendarTimer?.cancel();
    _scheduleStream?.cancel();
    _attendanceSubscription?.cancel();
    _scheduleRefreshTimer?.cancel();
    _timelineClockTimer?.cancel();
    _homeScrollController.dispose();
    _studyPager.dispose();
    _pageController.dispose();
    super.dispose();
  }




  void _startRealtimeScheduleSync() async {
    final user = FirebaseAuth.instance.currentUser;

    if (user == null) {
      if (mounted) {
        setState(() {
          _isLoadingSchedules = false;
          _allSchedules = [];
        });
      }
      return;
    }

    _scheduleStream?.cancel();

    _scheduleStream = FirebaseFirestore.instance
        .collection('users')
        .doc(user.uid)
        .collection('schedules')
        .snapshots()
        .listen((snapshot) {
      final List<Map<String, dynamic>> firestoreSchedules = [];

      for (final doc in snapshot.docs) {
        final data = doc.data();

        if (data.isEmpty || _isAllDayCalendarSchedule(data)) continue;

        final Map<String, dynamic> schedule = {
          ...data,
          'doc_id': doc.id,
        };

        final dynamic rawLat =
            data['place_lat'] ??
                data['lat'] ??
                data['gps_lat'] ??
                data['latitude'];

        final dynamic rawLng =
            data['place_lng'] ??
                data['lng'] ??
                data['gps_lng'] ??
                data['longitude'];

        double? lat;
        double? lng;

        if (rawLat is num) {
          lat = rawLat.toDouble();
        } else if (rawLat != null) {
          lat = double.tryParse(rawLat.toString().trim());
        }

        if (rawLng is num) {
          lng = rawLng.toDouble();
        } else if (rawLng != null) {
          lng = double.tryParse(rawLng.toString().trim());
        }

        schedule['lat'] = lat;
        schedule['lng'] = lng;

        schedule['place_name'] =
        data['place_name']?.toString().trim().isNotEmpty == true
            ? data['place_name']
            : data['location_name']?.toString().trim().isNotEmpty == true
            ? data['location_name']
            : data['place_address'] ?? '';

        firestoreSchedules.add(schedule);
      }

      firestoreSchedules.sort((a, b) {
        final aTime = _parseScheduleDateTime(
          a['start_time'] ?? a['start_datetime'],
          dateStr: a['date_str'],
        ) ??
            DateTime(2099);

        final bTime = _parseScheduleDateTime(
          b['start_time'] ?? b['start_datetime'],
          dateStr: b['date_str'],
        ) ??
            DateTime(2099);

        return aTime.compareTo(bTime);
      });

      if (!mounted) return;

      setState(() {
        _allSchedules = _uniqueStaySchedules(firestoreSchedules);
        _isLoadingSchedules = false;
      });
    }, onError: (error) {
      if (!mounted) return;

      setState(() {
        _isLoadingSchedules = false;
      });

      debugPrint('스케줄 동기화 중 오류 발생: $error');
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _homeCalendarForeground = state == AppLifecycleState.resumed;
    if (_homeCalendarForeground && mounted) {
      setState(() {});
      _refreshHomeCalendar();
    }
  }

  Future<void> _refreshHomeCalendar() async {
    if (!mounted || !_homeCalendarForeground) return;
    if (_homeCalendarBusy) {
      _homeCalendarPending = true;
      return;
    }
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return;
    _homeCalendarBusy = true;
    try {
      final permission = await _homeCalendarPlugin.hasPermissions();
      if (!mounted || FirebaseAuth.instance.currentUser?.uid != uid) return;
      if (permission.data != true) {
        setState(() {
          _homeCalendarPermissionGranted = false;
          _homeCalendarDate = null;
          _homeLiveCalendar.clear();
          _homeVerifiedByDate.clear();
          _homeCompleteByDate.clear();
        });
        return;
      }
      if (!_homeCalendarPermissionGranted) {
        setState(() => _homeCalendarPermissionGranted = true);
      }
      final now = DateTime.now();
      final today = DateTime(now.year, now.month, now.day);
      final chosen = DateTime(_displayDate.year, _displayDate.month, _displayDate.day);
      final selected = chosen.isBefore(today) ? today : chosen;
      final horizon = DateTime(today.year, today.month, today.day + 30);
      final days = <DateTime>{
        for (int i = -1; i < 30; i++) DateTime(today.year, today.month, today.day + i),
        selected,
        for (final row in _allSchedules)
          if (_isCalendarSchedule(row) && _homeStart(row) != null &&
              !_homeStart(row)!.isBefore(horizon) && !_closed(row))
            DateTime(_homeStart(row)!.year, _homeStart(row)!.month, _homeStart(row)!.day),
      };
      final orderedDays = days.toList()..sort();
      final ranges = <List<DateTime>>[];
      for (final day in orderedDays) {
        if (ranges.isEmpty || !DateUtils.isSameDay(day, DateTime(
            ranges.last.last.year, ranges.last.last.month, ranges.last.last.day + 1))) {
          ranges.add([day]);
        } else {
          ranges.last.add(day);
        }
      }
      final result = await _homeCalendarPlugin.retrieveCalendars();
      if (!result.isSuccess || result.data == null) return;
      final live = <Map<String, dynamic>>[];
      final verifiedByDate = <String, Set<String>>{};
      final completeByDate = <String, bool>{};
      final seen = <String>{};
      for (final range in ranges) {
        final first = range.first;
        final last = range.last;
        final rangeEnd = DateTime(last.year, last.month, last.day + 1);
        final keys = range.map((day) => DateFormat('yyyy-MM-dd').format(day)).toSet();
        final verified = <String>{};
        bool complete = true;
        for (final calendar in result.data!) {
          final cid = calendar.id?.toString() ?? '';
          if (cid.isEmpty) { complete = false; continue; }
          try {
            final response = await _homeCalendarPlugin.retrieveEvents(
              calendar.id,
              RetrieveEventsParams(startDate: first, endDate: rangeEnd),
            );
            if (!response.isSuccess || response.data == null) {
              complete = false;
              continue;
            }
            verified.add(cid);
            for (final event in response.data!) {
              if (event.allDay == true || event.start == null) continue;
              final start = event.start!.toLocal();
              final dayKey = DateFormat('yyyy-MM-dd').format(start);
              if (!keys.contains(dayKey)) continue;
              var end = event.end?.toLocal() ?? start.add(const Duration(minutes: 1));
              if (!end.isAfter(start)) end = start.add(const Duration(minutes: 1));
              final eid = event.eventId?.toString() ?? '';
              final rawTitle = (event.title ?? '').trim();
              final title = rawTitle.isEmpty ? '제목 없음' : rawTitle;
              final key = '${Uri.encodeComponent(cid)}_${Uri.encodeComponent(eid.isEmpty ? rawTitle : eid)}_${start.millisecondsSinceEpoch}';
              if (!seen.add(key)) continue;
              final location = event.location?.toString().trim() ?? '';
              live.add(<String, dynamic>{
                'doc_id': 'cal_$key',
                'calendar_id': cid,
                'calendar_event_id': eid,
                'calendar_occurrence_key': key,
                'source': 'calendar',
                'is_calendar_sync': true,
                'is_device_calendar': true,
                'is_all_day': false,
                'title': title,
                'subject': '캘린더',
                'location_name': location,
                'place_name': location,
                'place_address': location,
                'start_time': start.toIso8601String(),
                'end_time': end.toIso8601String(),
                'start_datetime': start.toIso8601String(),
                'end_datetime': end.toIso8601String(),
                'date_str': dayKey,
                'dateStr': dayKey,
                'starttime': DateFormat('HH:mm').format(start),
                'endtime': DateFormat('HH:mm').format(end),
                'target_minutes': end.difference(start).inMinutes,
                'duration_minutes': end.difference(start).inMinutes,
              });
            }
          } catch (e) {
            complete = false;
            debugPrint('홈 캘린더 $cid 조회 실패: $e');
          }
        }
        for (final dayKey in keys) {
          verifiedByDate[dayKey] = Set<String>.of(verified);
          completeByDate[dayKey] = complete;
        }
        if (!complete && _homeCalendarUid == uid) {
          live.addAll(_homeLiveCalendar.where((row) =>
          keys.contains(row['date_str']) &&
              !verified.contains(row['calendar_id']?.toString())));
        }
      }
      if (!mounted || FirebaseAuth.instance.currentUser?.uid != uid) return;
      final current = DateTime.now();
      if (!DateUtils.isSameDay(current, today)) {
        _homeCalendarPending = true;
        return;
      }
      final currentSelected = DateTime(_displayDate.year, _displayDate.month, _displayDate.day);
      if (!DateUtils.isSameDay(currentSelected.isBefore(today) ? today : currentSelected, selected)) {
        _homeCalendarPending = true;
        return;
      }
      setState(() {
        _homeCalendarDate = verifiedByDate.keys.join('|');
        _homeCalendarUid = uid;
        _homeVerifiedByDate..clear()..addAll(verifiedByDate);
        _homeCompleteByDate..clear()..addAll(completeByDate);
        _homeLiveCalendar = live;
      });
    } catch (e) {
      debugPrint('홈 삼성 캘린더 조회 실패: $e');
    } finally {
      _homeCalendarBusy = false;
      if (mounted) setState(() {});
      if (_homeCalendarPending) {
        _homeCalendarPending = false;
        if (mounted && _homeCalendarForeground) _refreshHomeCalendar();
      }
    }
  }

  Future<void> _loadSamsungCalendar() => _refreshHomeCalendar();

  Color _scheduleColor(dynamic value) {
    if (value is int) return Color(value);
    if (value is String) {
      if (value.startsWith('0x')) {
        return Color(int.parse(value));
      }
      final parsed = int.tryParse(value);
      if (parsed != null) return Color(parsed);
    }
    return pointColor;
  }

  Color _parseColor(dynamic data) {
    final rawColor = data['color'] ?? data['ui_color'] ?? data['calendar_color'] ?? data['calendar_event_color'];
    return _scheduleColor(rawColor);
  }

  double? _parseCoordinate(dynamic value) {
    if (value == null) return null;

    if (value is num) {
      final result = value.toDouble();

      if (result.isFinite) {
        return result;
      }

      return null;
    }

    final result = double.tryParse(
      value.toString().trim(),
    );

    if (result == null || !result.isFinite) {
      return null;
    }

    return result;
  }

  Future<void> _navigateToTimer(
      Map<String, dynamic> schedule, {
        bool startNow = false,
      }) async {
    if (!mounted) return;

    if (startNow && !_isScheduleInProgress(schedule)) {
      _showScheduleStartBlockedMessage(schedule);
      return;
    }

    final String scheduleId =
        schedule['doc_id']?.toString().trim() ?? '';

    if (scheduleId.isEmpty) return;


    try {
      final user = FirebaseAuth.instance.currentUser;

      if (user != null) {
        final firestore = FirebaseFirestore.instance;


        final scheduleDoc = await firestore
            .collection('users')
            .doc(user.uid)
            .collection('schedules')
            .doc(scheduleId)
            .get();

        if (scheduleDoc.exists) {
          final data = scheduleDoc.data();

          if (data != null) {
            final String status =
                data['status']?.toString().trim().toLowerCase() ?? '';

            final bool isFailedStatus =
                status == 'failed' ||
                    status == 'cancelled' ||
                    status == 'give_up' ||
                    status == 'given_up' ||
                    status == 'abandoned' ||
                    status == 'deleted';

            final bool isGivenUp =
                data['is_success'] == false ||
                    data['isSuccess'] == false ||
                    (data['isFinished'] == true &&
                        data['is_success'] == false) ||
                    (data['isFinished'] == true &&
                        data['isSuccess'] == false);

            if (isFailedStatus || isGivenUp) {
              debugPrint(
                '🚫 이미 포기/실패한 일정 → TimerPage 이동 차단\n'
                    'scheduleId: $scheduleId\n'
                    'status: $status',
              );

              if (mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(
                    content: Text('이미 포기한 일정입니다.'),
                    duration: Duration(seconds: 2),
                  ),
                );
              }

              return;
            }
          }
        }


        final sessionDoc = await firestore
            .collection('users')
            .doc(user.uid)
            .collection('study_sessions')
            .doc(scheduleId)
            .get();

        if (sessionDoc.exists) {
          final sessionData = sessionDoc.data();

          if (sessionData != null) {
            final String sessionStatus =
                sessionData['status']?.toString().trim().toLowerCase() ?? '';

            final bool sessionFailed =
                sessionStatus == 'failed' ||
                    sessionStatus == 'cancelled' ||
                    sessionStatus == 'give_up' ||
                    sessionStatus == 'given_up' ||
                    sessionStatus == 'abandoned';

            final bool sessionNotSuccess =
                sessionData['is_success'] == false ||
                    sessionData['isSuccess'] == false;

            if (sessionFailed || sessionNotSuccess) {
              debugPrint(
                '🚫 study_sessions에 이미 포기 기록 존재 → '
                    'TimerPage 이동 차단\n'
                    'scheduleId: $scheduleId\n'
                    'status: $sessionStatus',
              );

              if (mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(
                    content: Text('이미 포기한 일정입니다.'),
                    duration: Duration(seconds: 2),
                  ),
                );
              }

              return;
            }
          }
        }
      }
    } catch (e, stackTrace) {
      debugPrint('❌ 포기한 일정 확인 오류: $e');
      debugPrint('$stackTrace');
    }

    final int duration = _getDurationMinutes(schedule);

    double? parse(dynamic value) {
      if (value == null) return null;

      if (value is num) {
        final double v = value.toDouble();
        return v.isFinite ? v : null;
      }

      final double? v =
      double.tryParse(value.toString().trim());

      return v != null && v.isFinite ? v : null;
    }

    double? placeLat =
        parse(schedule['place_lat']) ??
            parse(schedule['placeLat']) ??
            parse(schedule['lat']) ??
            parse(schedule['gps_lat']) ??
            parse(schedule['gpsLat']) ??
            parse(schedule['latitude']);

    double? placeLng =
        parse(schedule['place_lng']) ??
            parse(schedule['placeLng']) ??
            parse(schedule['lng']) ??
            parse(schedule['gps_lng']) ??
            parse(schedule['gpsLng']) ??
            parse(schedule['longitude']);

    String placeName =
        schedule['place_name']?.toString().trim() ?? '';

    if (placeName.isEmpty) {
      placeName =
          schedule['location_name']?.toString().trim() ?? '';
    }

    if (placeName.isEmpty) {
      placeName =
          schedule['place_address']?.toString().trim() ?? '';
    }


    try {
      final user = FirebaseAuth.instance.currentUser;

      if (user != null) {
        final doc = await FirebaseFirestore.instance
            .collection('users')
            .doc(user.uid)
            .collection('schedules')
            .doc(scheduleId)
            .get();

        if (doc.exists) {
          final data = doc.data();

          if (data != null) {
            final String status =
                data['status']?.toString().trim().toLowerCase() ?? '';

            final bool isFailedStatus =
                status == 'failed' ||
                    status == 'cancelled' ||
                    status == 'give_up' ||
                    status == 'given_up' ||
                    status == 'abandoned' ||
                    status == 'deleted';

            final bool isGivenUp =
                data['is_success'] == false ||
                    data['isSuccess'] == false;

            if (isFailedStatus || isGivenUp) {
              debugPrint(
                '🚫 최신 일정 상태가 포기 상태 → TimerPage 이동 차단',
              );

              if (mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(
                    content: Text('이미 포기한 일정입니다.'),
                    duration: Duration(seconds: 2),
                  ),
                );
              }

              return;
            }

            placeLat ??= parse(data['place_lat']);
            placeLng ??= parse(data['place_lng']);

            placeLat ??= parse(data['placeLat']);
            placeLng ??= parse(data['placeLng']);

            placeLat ??= parse(data['lat']);
            placeLng ??= parse(data['lng']);

            placeLat ??= parse(data['gps_lat']);
            placeLng ??= parse(data['gps_lng']);

            placeLat ??= parse(data['latitude']);
            placeLng ??= parse(data['longitude']);

            if (placeName.isEmpty) {
              placeName =
                  data['place_name']?.toString().trim() ?? '';
            }

            if (placeName.isEmpty) {
              placeName =
                  data['location_name']?.toString().trim() ?? '';
            }

            if (placeName.isEmpty) {
              placeName =
                  data['place_address']?.toString().trim() ?? '';
            }
          }
        }
      }
    } catch (e) {
      debugPrint('Firestore 일정 조회 오류: $e');
    }


    if (!startNow) {
      if (!mounted) return;

      final DateTime? startTime = _parseScheduleDateTime(
        schedule['start_datetime'] ?? schedule['start_time'],
        dateStr: schedule['date_str']?.toString(),
      );

      final DateTime selectedDate = startTime ?? DateTime.now();

      final TimeOfDay selectedStartTime = startTime != null
          ? TimeOfDay(
        hour: startTime.hour,
        minute: startTime.minute,
      )
          : TimeOfDay.now();

      int colorValue = const Color(0xFF35B7E6).value;

      final dynamic savedColor = schedule['ui_color'] ??
          schedule['color'] ??
          schedule['calendar_color'];

      if (savedColor is int) {
        colorValue = savedColor;
      } else if (savedColor != null) {
        colorValue = int.tryParse(savedColor.toString()) ??
            const Color(0xFF35B7E6).value;
      }

      final dynamic result = await Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => MapSelectionPage(
            startTime: selectedStartTime,
            duration: duration,
            selectedDate: selectedDate,
            isFromCalendar: true,
            title: schedule['title']?.toString() ??
                schedule['subject']?.toString() ??
                '공부',
            colorValue: colorValue,
          ),
        ),
      );

      if (!mounted || result == null) return;

      if (result is! Map) {
        debugPrint('❌ 장소 선택 결과가 Map이 아닙니다.');
        return;
      }

      final dynamic rawLocation = result['location'];

      if (rawLocation is! Map) {
        debugPrint('❌ 장소 선택 결과에 location이 없습니다.');
        return;
      }

      final String selectedPlaceName =
          rawLocation['name']?.toString().trim() ?? '';

      final String selectedAddress =
          rawLocation['address']?.toString().trim() ?? '';

      final double? selectedLat = parse(rawLocation['latitude']);
      final double? selectedLng = parse(rawLocation['longitude']);

      if (selectedLat == null || selectedLng == null || selectedPlaceName.isEmpty) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('장소를 다시 선택해주세요.'),
            ),
          );
        }
        return;
      }

      try {
        final user = FirebaseAuth.instance.currentUser;
        if (user == null) return;

        await FirebaseFirestore.instance
            .collection('users')
            .doc(user.uid)
            .collection('schedules')
            .doc(scheduleId)
            .set({
          if (_isCalendarSchedule(schedule)) ...{
            for (final field in ['calendar_id','calendar_event_id','calendar_occurrence_key',
              'source','is_calendar_sync','is_device_calendar','is_all_day','title','subject',
              'start_time','end_time','start_datetime','end_datetime','date_str','dateStr',
              'starttime','endtime','target_minutes','duration_minutes'])
              if (schedule.containsKey(field)) field: schedule[field],
          },
          'place_cleared': false,
          'place_name': selectedPlaceName,
          'location_name': selectedPlaceName,
          'location': selectedPlaceName,
          'place_address': selectedAddress,
          'place_lat': selectedLat,
          'place_lng': selectedLng,
          'lat': selectedLat,
          'lng': selectedLng,
          'updated_at': FieldValue.serverTimestamp(),
        }, SetOptions(merge: true));

        schedule['place_name'] = selectedPlaceName;
        schedule['location_name'] = selectedPlaceName;
        schedule['location'] = selectedPlaceName;
        schedule['place_address'] = selectedAddress;
        schedule['place_lat'] = selectedLat;
        schedule['place_lng'] = selectedLng;
        schedule['lat'] = selectedLat;
        schedule['lng'] = selectedLng;

        if (mounted) {
          setState(() {});
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('장소가 성공적으로 변경/지정되었습니다.'),
            ),
          );
        }
      } catch (e, stackTrace) {
        debugPrint('❌ 일정 장소 저장 오류: $e');
        debugPrint('$stackTrace');

        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('장소 저장에 실패했습니다.'),
            ),
          );
        }
      }
      return;
    }


    if (placeLat == null || placeLng == null) {
      if (!mounted) return;

      final DateTime? startTime = _parseScheduleDateTime(
        schedule['start_datetime'] ?? schedule['start_time'],
        dateStr: schedule['date_str']?.toString(),
      );

      final DateTime selectedDate = startTime ?? DateTime.now();

      final TimeOfDay selectedStartTime = startTime != null
          ? TimeOfDay(
        hour: startTime.hour,
        minute: startTime.minute,
      )
          : TimeOfDay.now();

      int colorValue = const Color(0xFF35B7E6).value;

      final dynamic savedColor = schedule['ui_color'] ??
          schedule['color'] ??
          schedule['calendar_color'];

      if (savedColor is int) {
        colorValue = savedColor;
      } else if (savedColor != null) {
        colorValue = int.tryParse(savedColor.toString()) ??
            const Color(0xFF35B7E6).value;
      }

      final bool shouldSelectPlace = await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (dialogContext) {
          final bool isDark =
              Theme.of(dialogContext).brightness == Brightness.dark;

          return AlertDialog(
            backgroundColor:
            isDark ? const Color(0xFF1E1E1E) : Colors.white,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(20),
            ),
            title: Text(
              '장소 미지정',
              style: TextStyle(
                fontWeight: FontWeight.w700,
                color: isDark ? Colors.white : const Color(0xFF202124),
              ),
            ),
            content: Text(
              '타이머를 시작하려면 장소를 먼저 지정해야 합니다.\n장소를 지정하시겠습니까?',
              style: TextStyle(
                fontSize: 14,
                height: 1.5,
                color: isDark ? Colors.white70 : const Color(0xFF666666),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext, false),
                child: Text(
                  '취소',
                  style: TextStyle(
                    color: isDark ? Colors.white70 : Colors.grey.shade700,
                  ),
                ),
              ),
              ElevatedButton(
                onPressed: () => Navigator.pop(dialogContext, true),
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF35B7E6),
                  foregroundColor: Colors.white,
                  elevation: 0,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                child: const Text(
                  '장소 지정',
                  style: TextStyle(fontWeight: FontWeight.w700),
                ),
              ),
            ],
          );
        },
      ) ??
          false;

      if (!shouldSelectPlace || !mounted) return;

      final dynamic result = await Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => MapSelectionPage(
            startTime: selectedStartTime,
            duration: duration,
            selectedDate: selectedDate,
            isFromCalendar: true,
            title: schedule['title']?.toString() ??
                schedule['subject']?.toString() ??
                '공부',
            colorValue: colorValue,
          ),
        ),
      );

      if (!mounted || result == null || result is! Map) return;

      final dynamic rawLocation = result['location'];
      if (rawLocation is! Map) return;

      final String selectedPlaceName =
          rawLocation['name']?.toString().trim() ?? '';
      final String selectedAddress =
          rawLocation['address']?.toString().trim() ?? '';
      final double? selectedLat = parse(rawLocation['latitude']);
      final double? selectedLng = parse(rawLocation['longitude']);

      if (selectedLat == null || selectedLng == null || selectedPlaceName.isEmpty) {
        return;
      }

      try {
        final user = FirebaseAuth.instance.currentUser;
        if (user == null) return;

        await FirebaseFirestore.instance
            .collection('users')
            .doc(user.uid)
            .collection('schedules')
            .doc(scheduleId)
            .set({
          if (_isCalendarSchedule(schedule)) ...{
            for (final field in ['calendar_id','calendar_event_id','calendar_occurrence_key',
              'source','is_calendar_sync','is_device_calendar','is_all_day','title','subject',
              'start_time','end_time','start_datetime','end_datetime','date_str','dateStr',
              'starttime','endtime','target_minutes','duration_minutes'])
              if (schedule.containsKey(field)) field: schedule[field],
          },
          'place_cleared': false,
          'place_name': selectedPlaceName,
          'location_name': selectedPlaceName,
          'location': selectedPlaceName,
          'place_address': selectedAddress,
          'place_lat': selectedLat,
          'place_lng': selectedLng,
          'lat': selectedLat,
          'lng': selectedLng,
          'updated_at': FieldValue.serverTimestamp(),
        }, SetOptions(merge: true));

        placeLat = selectedLat;
        placeLng = selectedLng;
        placeName = selectedPlaceName;

        if (mounted) setState(() {});
      } catch (e) {
        debugPrint('❌ 일정 장소 저장 오류: $e');
        return;
      }
    }

    if (placeLat == null || placeLng == null) return;

    if (!_isScheduleInProgress(schedule)) {
      _showScheduleStartBlockedMessage(schedule);
      return;
    }

    debugPrint('======================================');
    debugPrint('🚀 시작하기 실행 → TimerPage 이동');
    debugPrint('scheduleId : $scheduleId');
    debugPrint('placeName  : $placeName');
    debugPrint('latitude   : $placeLat');
    debugPrint('longitude  : $placeLng');
    debugPrint('======================================');

    try {
      await Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => TimerPage(
            sessionId: scheduleId,
            initialLat: placeLat,
            initialLng: placeLng,
            durationMinutes: duration,
            durationMinutesFromSchedule: duration,
            forceMode: true,
            autoStarted: false,
            startTime: _parseScheduleDateTime(
              schedule['start_datetime'] ?? schedule['start_time'],
              dateStr: schedule['date_str']?.toString(),
            ),
            endTime: _parseScheduleDateTime(
              schedule['end_datetime'] ?? schedule['end_time'],
              dateStr: schedule['date_str']?.toString(),
            ),
            title: _title(schedule),
            placeName: placeName.isNotEmpty ? placeName : null,
          ),
        ),
      );
    } catch (e, stackTrace) {
      debugPrint('❌ TimerPage 이동 오류: $e');
      debugPrint('$stackTrace');
    }
  }
  void _openDrawer() {
    _scaffoldKey.currentState?.openDrawer();
  }

  BoxDecoration _neuBox({
    Color? color,
    double radius = 25,
  }) {
    final bool isDark =
        Theme.of(context).brightness == Brightness.dark;

    final Color backgroundColor = color ??
        (isDark
            ? const Color(0xFF1E1E1E)
            : Colors.white);

    return BoxDecoration(
      color: backgroundColor,
      borderRadius: BorderRadius.circular(radius),
      boxShadow: [
        BoxShadow(
          color: isDark
              ? Colors.black.withOpacity(0.35)
              : Colors.black.withOpacity(0.055),
          blurRadius: 20,
          offset: const Offset(0, 8),
        ),
      ],
    );
  }

  String _getDateTitle(DateTime date) {
    final now = DateTime.now();

    final bool isToday =
        date.year == now.year &&
            date.month == now.month &&
            date.day == now.day;

    return isToday ? "오늘 일정" : "${DateFormat('M월 d일').format(date)} 일정";
  }

  int _getDurationMinutes(Map<String, dynamic> data) {
    final raw =
        data['target_minutes'] ??
            data['duration_minutes'] ??
            data['duration'] ??
            data['study_time'] ??
            data['time'] ??
            60;

    if (raw is int) return raw;
    if (raw is double) return raw.toInt();

    if (raw is String) {
      final cleaned = raw.replaceAll(RegExp(r'[^0-9]'), '');
      return int.tryParse(cleaned) ?? 60;
    }

    return 60;
  }


  DateTime? _parseScheduleDateTime(dynamic value, {String? dateStr}) {
    try {
      if (value == null) return null;
      if (value is Timestamp) return value.toDate();
      if (value is DateTime) return value;

      final String text = value.toString().trim();
      if (text.isEmpty) return null;

      final iso = DateTime.tryParse(text);
      if (iso != null) return iso.toLocal();

      if (RegExp(r'^\d{1,2}:\d{2}$').hasMatch(text)) {
        final date = DateTime.tryParse(dateStr ?? '') ?? DateTime.now();
        final parts = text.split(':');
        return DateTime(date.year, date.month, date.day, int.parse(parts[0]), int.parse(parts[1]));
      }
      return null;
    } catch (e) {
      debugPrint("시간 변환 오류 : $e");
      return null;
    }
  }


  Future<void> _deleteScheduleImmediately(String scheduleId) async {
    try {
      final user = FirebaseAuth.instance.currentUser;
      if (user == null) return;

      final targetSchedule = _allSchedules.firstWhere(
            (item) => item['doc_id']?.toString() == scheduleId,
        orElse: () => {},
      );

      final String source = targetSchedule['source'] ?? '';

      if (source == 'calendar') {
        if (mounted) {
          setState(() {});

          showDialog(
            context: context,
            builder: (BuildContext context) {
              return AlertDialog(
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
                title: const Text(
                  "캘린더 일정 삭제 안내",
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                ),
                content: const Text(
                  "삼성 캘린더 연동 일정은 삼성 캘린더 앱에서 삭제해 주세요.",
                  style: TextStyle(fontSize: 14, color: Colors.black87),
                ),
                actions: [
                  ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: pointColor,
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    ),
                    onPressed: () => Navigator.of(context).pop(),
                    child: const Text("확인", style: TextStyle(color: Colors.white)),
                  ),
                ],
              );
            },
          );
        }
        return;
      }

      await FirebaseFirestore.instance
          .collection('users')
          .doc(user.uid)
          .collection('schedules')
          .doc(scheduleId)
          .delete();

      if (mounted) {
        setState(() {
          _allSchedules.removeWhere((item) => item['doc_id']?.toString() == scheduleId);
        });
      }

      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('일정이 삭제되었습니다.')),
      );
    } catch (e) {
      debugPrint("일정 삭제 오류 : $e");
    }
  }


  String _normalizeTime(String time) {
    final t = time.trim();
    if (RegExp(r'^\d{1,2}:\d{2}$').hasMatch(t)) {
      final parts = t.split(':');
      return "${parts[0].padLeft(2, '0')}:${parts[1].padLeft(2, '0')}";
    }
    if (RegExp(r'^\d{3,4}$').hasMatch(t)) {
      final padded = t.padLeft(4, '0');
      return "${padded.substring(0, 2)}:${padded.substring(2, 4)}";
    }
    return t;
  }


  bool _running = false;

  Future<void> _startFreeStudy() async {
    if (_running) return;
    setState(() => _running = true);
    _manualStudyOpen = true;
    try {
      await Navigator.of(context).push(MaterialPageRoute(builder: (_) => TimerPage(
        sessionId: FirebaseFirestore.instance.collection('users').doc().id,
        initialLat: null, initialLng: null, durationMinutes: 0,
        title: '자유 집중 학습', placeName: '현재 위치', freeStudy: true,
      )));
    } finally { _manualStudyOpen = false; if (mounted) setState(() => _running = false); }
  }

  DateTime? _homeStart(Map<String, dynamic> s) => _parseScheduleDateTime(s['start_datetime'] ?? s['start_time'] ?? s['starttime'], dateStr: (s['date_str'] ?? s['dateStr'])?.toString());
  DateTime? _homeEnd(Map<String, dynamic> s) => _parseScheduleDateTime(s['end_datetime'] ?? s['end_time'] ?? s['endtime'], dateStr: (s['date_str'] ?? s['dateStr'])?.toString()) ?? _homeStart(s)?.add(Duration(minutes: _getDurationMinutes(s)));

  bool _isScheduleInProgress(Map<String, dynamic> schedule, {DateTime? referenceTime}) {
    final start = _homeStart(schedule);
    final end = _homeEnd(schedule);
    if (start == null || end == null || !end.isAfter(start)) return false;

    final now = referenceTime ?? DateTime.now();
    return !now.isBefore(start) && now.isBefore(end);
  }

  void _showScheduleStartBlockedMessage(Map<String, dynamic> schedule) {
    if (!mounted) return;

    final start = _homeStart(schedule);
    final end = _homeEnd(schedule);
    final now = DateTime.now();
    String message;

    if (start == null || end == null || !end.isAfter(start)) {
      message = '일정의 시작 및 종료 시간을 확인할 수 없습니다.';
    } else if (now.isBefore(start)) {
      message = '학습 시작 시간은 ${DateFormat('M월 d일 HH:mm').format(start)}입니다.';
    } else {
      message = '학습 가능 시간이 종료되었습니다.';
    }

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message), duration: const Duration(seconds: 2)),
    );
  }

  bool _done(Map<String, dynamic> s) => ['completed','success'].contains(s['status']?.toString().toLowerCase()) || s['is_success'] == true;
  bool _closed(Map<String, dynamic> s) => _done(s) || s['isFinished'] == true || s['is_finished'] == true || s['is_failed'] == true || ['failed','cancelled','deleted','used','give_up','given_up','abandoned','timer_started'].contains(s['status']?.toString().toLowerCase()) || (s['give_up_reason']?.toString().trim().isNotEmpty ?? false);
  String _title(Map<String,dynamic> s) {
    final title = s['title']?.toString().trim() ?? '';
    if (title.isNotEmpty) return title;
    final subject = s['subject']?.toString().trim() ?? '';
    return subject.isNotEmpty ? subject : '학습';
  }
  bool _hasLeadingScheduleTime(String title) {
    return RegExp(r'^\s*(?:[01]?\d|2[0-3]):[0-5]\d(?!\d)')
        .hasMatch(title);
  }

  String _place(Map<String,dynamic> s) {
    for (final key in ['place_name','location_name','location']) {
      final v = s[key]?.toString().trim() ?? '';
      if (v.isNotEmpty) return v;
    }
    return '장소 미지정';
  }
  List<Map<String, dynamic>> _todaySchedules([
    DateTime? targetDate,
  ]) {
    final now = DateTime.now();
    final date = targetDate ?? now;

    final dateKey =
    DateFormat('yyyy-MM-dd').format(date);

    final todayKey =
    DateFormat('yyyy-MM-dd').format(now);

    final uid = FirebaseAuth.instance.currentUser?.uid;

    final stored = _allSchedules.where((s) {
      final start = _homeStart(s);

      return !_isAllDayCalendarSchedule(s) &&
          start != null &&
          DateUtils.isSameDay(start, date);
    }).toList();

    final cachedDates =
        _homeCalendarDate?.split('|') ?? <String>[];

    if (_homeCalendarUid != uid ||
        !cachedDates.contains(todayKey) ||
        !cachedDates.contains(dateKey)) {
      final fallback = _homeCalendarPermissionGranted && _homeCalendarBusy
          ? stored.where((s) => !_isCalendarSchedule(s)).toList()
          : stored;
      return fallback
        ..sort(
              (a, b) => _homeStart(a)!
              .compareTo(_homeStart(b)!),
        );
    }

    final merged = stored.where((s) {
      if (!_isCalendarSchedule(s)) return true;

      final cid =
          s['calendar_id']?.toString() ?? '';

      final complete = _homeCompleteByDate[dateKey] ?? false;
      final verified = _homeVerifiedByDate[dateKey] ?? <String>{};
      return !complete && !verified.contains(cid);
    }).toList();

    final liveEvents = _homeLiveCalendar.where((event) {
      final start = _homeStart(event);

      return start != null &&
          DateUtils.isSameDay(start, date);
    });

    for (final event in liveEvents) {
      final eid =
          event['calendar_event_id']?.toString() ?? '';

      final cid =
          event['calendar_id']?.toString() ?? '';

      final key = event['calendar_occurrence_key'];

      final matches = stored.where((old) {
        if (!_isCalendarSchedule(old)) return false;

        if (old['doc_id'] == event['doc_id'] ||
            (key != null &&
                old['calendar_occurrence_key'] == key)) {
          return true;
        }

        final oldCid =
            old['calendar_id']?.toString() ?? '';

        final oldStart = _homeStart(old);
        final newStart = _homeStart(event);

        return eid.isNotEmpty &&
            old['calendar_event_id']?.toString() == eid &&
            (oldCid.isEmpty || oldCid == cid) &&
            oldStart != null &&
            newStart != null &&
            oldStart.millisecondsSinceEpoch ~/ 60000 ==
                newStart.millisecondsSinceEpoch ~/ 60000;
      }).toList();

      final old = matches.isEmpty
          ? <String, dynamic>{}
          : _uniqueStaySchedules(matches).first;

      final current = <String, dynamic>{
        ...old,
        ...event,
      };

      if (old['doc_id'] != null) {
        current['doc_id'] = old['doc_id'];
      }

      if (old['place_cleared'] == true) {
        current['place_name'] = '';
        current['location_name'] = '';
        current['place_address'] = '';
        current['location'] = '';
        for (final field in ['place_lat','place_lng','placeLat','placeLng','lat','lng','latitude','longitude','gps_lat','gps_lng','gpsLat','gpsLng']) {
          current[field] = null;
        }
      } else if (_parseCoordinate(old['place_lat'] ?? old['lat'] ?? old['latitude']) != null &&
          _parseCoordinate(old['place_lng'] ?? old['lng'] ?? old['longitude']) != null) {
        for (final field in [
          'place_name',
          'place_address',
          'location_name',
        ]) {
          final value =
              old[field]?.toString().trim() ?? '';

          if (value.isNotEmpty) {
            current[field] = old[field];
          }
        }
      }

      merged.removeWhere(
            (s) => matches.contains(s) ||
            s['doc_id'] == current['doc_id'],
      );

      merged.add(current);
    }

    return _uniqueStaySchedules(merged)
      ..sort(
            (a, b) => _homeStart(a)!
            .compareTo(_homeStart(b)!),
      );
  }


  String _duration(int minutes) => '${minutes ~/ 60 > 0 ? '${minutes ~/ 60}시간' : ''}${minutes % 60 > 0 ? ' ${minutes % 60}분' : ''}'.trim();
  Widget _todayStudy(String uid, Color ink, Color muted) {
    final date = DateFormat('yyyy-MM-dd').format(DateTime.now());
    final scheduledMinutes = _todaySchedules().where((s)=>!['cancelled','deleted'].contains(s['status']?.toString().toLowerCase())).fold<int>(0,(sum,s){final a=_homeStart(s); final b=_homeEnd(s); final m=a!=null&&b!=null?b.difference(a).inMinutes:0; return sum+(m>0?m:0);});
    return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
      key: ValueKey('daily-goal-$uid'),
      stream: _profileStream,
      builder: (context, goalSnapshot) {
        final profile = goalSnapshot.data?.data();
        final savedGoal = num.tryParse('${profile?['daily_goal_minutes'] ?? ''}');
        final planned = profile?['daily_goal_date'] == date &&
            savedGoal != null && savedGoal.isFinite &&
            savedGoal >= 5 && savedGoal <= 1440
            ? savedGoal.toInt()
            : scheduledMinutes;
        return StreamBuilder<QuerySnapshot<Map<String,dynamic>>>(
            stream: FirebaseFirestore.instance.collection('users').doc(uid).collection('study_sessions').where('date',isEqualTo:date).snapshots(),
            builder:(context,snapshot){
              int seconds=0;
              for(final doc in snapshot.data?.docs ?? <QueryDocumentSnapshot<Map<String,dynamic>>>[]){
                final d=doc.data();
                if ((d['is_success']==true)==(d['is_failed']==true)) continue;
                final raw=num.tryParse('${d['study_seconds'] ?? ''}');
                final minutes=num.tryParse('${d['study_minutes'] ?? 0}')??0;
                final value=raw!=null&&raw>0?raw:minutes*60;
                if(value.isFinite&&value>0) seconds+=value.toInt();
              }
              final ready=snapshot.hasData&&!snapshot.hasError;
              final ratio=planned>0?seconds/(planned*60):0.0;
              final clock=[seconds~/3600,(seconds~/60)%60,seconds%60].map((v)=>v.toString().padLeft(2,'0')).join(' : ');
              return Padding(padding:const EdgeInsets.symmetric(vertical:24),child:Column(children:[
                Text('오늘의 학습시간',style:TextStyle(color:muted,fontSize:14)),
                const SizedBox(height:12),
                InkWell(
                  borderRadius: BorderRadius.circular(12),
                  onTap: () => _editDailyGoal(uid, date, planned),
                  child: FittedBox(fit:BoxFit.scaleDown,child:Text(ready?clock:'-- : -- : --',style:TextStyle(color:ink,fontSize:42,fontWeight:FontWeight.w500))),
                ),
                const SizedBox(height:12),
                Wrap(alignment:WrapAlignment.center,spacing:10,children:[Text(ready&&planned>0?'목표 달성률 ${(ratio*100).round()}%':'목표 달성률 --',style:const TextStyle(color:pointColor,fontSize:13)),Text(planned>0?'목표 ${_duration(planned)}':'목표 일정 없음',style:TextStyle(color:muted,fontSize:13))]),
                const SizedBox(height:12),
                Padding(padding:const EdgeInsets.symmetric(horizontal:24),child:ClipRRect(borderRadius:BorderRadius.circular(8),child:LinearProgressIndicator(value:ready?ratio.clamp(0.0,1.0).toDouble():0,minHeight:5,color:pointColor,backgroundColor:pointColor.withOpacity(.12)))),
                if(snapshot.hasError) Text('학습 기록을 불러오지 못했습니다.',style:TextStyle(color:muted,fontSize:12)),
              ]));
            });
      },
    );
  }

  bool _dailyGoalDialogOpen = false;

  Future<void> _editDailyGoal(String uid, String date, int planned) async {
    if (!mounted || _dailyGoalDialogOpen) return;
    _dailyGoalDialogOpen = true;
    try {
      final selected = await showDialog<int>(
        context: context,
        builder: (_) => _DailyGoalDialog(initialMinutes: planned),
      );
      if (selected == null || !mounted ||
          FirebaseAuth.instance.currentUser?.uid != uid) return;
      await FirebaseFirestore.instance
          .collection('users').doc(uid)
          .collection('user_profile').doc('current')
          .set({
        'daily_goal_date': date,
        'daily_goal_minutes': selected,
      }, SetOptions(merge: true));
    } catch (e) {
      debugPrint('목표 저장 실패: $e');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('목표 저장 실패')),
        );
      }
    } finally {
      _dailyGoalDialogOpen = false;
    }
  }

  List<Map<String, dynamic>> _upcomingHomeSchedules() {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final dates = <DateTime>{today};
    for (final row in [..._allSchedules, ..._homeLiveCalendar]) {
      final start = _homeStart(row);
      final end = _homeEnd(row);
      if (start != null && end != null && end.isAfter(now)) {
        dates.add(DateTime(start.year, start.month, start.day));
      }
    }
    return _uniqueStaySchedules([
      for (final date in dates) ..._todaySchedules(date),
    ]);
  }

  Widget _homeSchedulePager(Color ink, Color muted) {
    final now = DateTime.now();

    final schedules = _upcomingHomeSchedules().where((s) {
      final a = _homeStart(s);
      final b = _homeEnd(s);

      return !_isAllDayCalendarSchedule(s) &&
          !_closed(s) &&
          a != null &&
          b != null &&
          b.isAfter(now) &&
          b.isAfter(a);
    }).toList()
      ..sort(
            (a, b) => _homeStart(a)!.compareTo(_homeStart(b)!),
      );

    final signature = schedules
        .map((s) => "${s['doc_id']}:${_homeStart(s)}")
        .join('|');

    if (signature != _scheduleSignature) {
      _scheduleSignature = signature;
      _schedulePage = 0;

      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _studyPager.hasClients) {
          _studyPager.jumpToPage(0);
        }
      });
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Text(
              '다음 학습',
              style: TextStyle(
                color: ink,
                fontSize: 20,
                fontWeight: FontWeight.w700,
              ),
            ),
            const Spacer(),
            Text(
              schedules.isEmpty
                  ? '0 / 0'
                  : '${_schedulePage + 1} / ${schedules.length}',
              style: TextStyle(
                color: muted,
                fontSize: 13,
              ),
            ),
          ],
        ),

        const SizedBox(height: 16),

        if (schedules.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(
              vertical: 24,
            ),
            child: Text(
              _isLoadingSchedules
                  ? '일정 불러오는 중...'
                  : '예정된 일정이 없습니다.',
              style: TextStyle(color: muted),
            ),
          )
        else
          SizedBox(
            height: 232,
            child: PageView.builder(
              controller: _studyPager,
              itemCount: schedules.length,
              onPageChanged: (v) {
                setState(() => _schedulePage = v);
              },
              itemBuilder: (context, i) {
                final s = schedules[i];
                final a = _homeStart(s)!;
                final b = _homeEnd(s)!;

                final canStart = _isScheduleInProgress(
                  s,
                  referenceTime: now,
                );

                final startLabel = canStart
                    ? '학습 시작하기'
                    : '시작 시간에 이용 가능';

                final dateText = DateUtils.isSameDay(a, b)
                    ? DateFormat('M/d').format(a)
                    : '${DateFormat('M/d').format(a)} – '
                    '${DateFormat('M/d').format(b)}';

                final startTimeText = DateFormat('HH:mm').format(a);
                final scheduleTitle = _title(s);
                final hasLeadingTime = _hasLeadingScheduleTime(scheduleTitle);

                return Container(
                  padding: const EdgeInsets.all(18),
                  decoration: BoxDecoration(
                    border: Border.all(
                      color: muted.withOpacity(.23),
                    ),
                    borderRadius: BorderRadius.circular(22),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [

                      Row(
                        children: [
                          const Icon(
                            Icons.access_time_rounded,
                            color: pointColor,
                            size: 18,
                          ),

                          const SizedBox(width: 8),

                          Expanded(
                            child: Text(
                              hasLeadingTime
                                  ? '$dateText · $startTimeText'
                                  : dateText,
                              style: TextStyle(
                                color: muted,
                                fontSize: 13,
                              ),
                            ),
                          ),

                          Text(
                            '${_duration(b.difference(a).inMinutes)} 예정',
                            style: const TextStyle(
                              color: pointColor,
                              fontSize: 12,
                            ),
                          ),
                        ],
                      ),


                      Expanded(
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: Text(
                            hasLeadingTime
                                ? scheduleTitle
                                : '$startTimeText $scheduleTitle',
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: ink,
                              fontSize: 23,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ),

                      InkWell(
                        onTap: () => _navigateToTimer(
                          s,
                          startNow: false,
                        ),
                        child: Row(
                          children: [
                            Icon(
                              Icons.location_on_outlined,
                              color: muted,
                              size: 18,
                            ),
                            const SizedBox(width: 8),


                            Expanded(
                              child: Text(
                                _place(s),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: muted,
                                  fontSize: 14,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),

                      const SizedBox(height: 16),

                      SizedBox(
                        width: double.infinity,
                        height: 49,
                        child: ElevatedButton.icon(
                          onPressed: canStart
                              ? () => _navigateToTimer(
                            s,
                            startNow: true,
                          )
                              : null,
                          icon: const Icon(
                            Icons.play_circle_outline,
                          ),
                          label: Text(
                            startLabel,
                            style: const TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: pointColor,
                            foregroundColor: Colors.white,
                            disabledBackgroundColor:
                            muted.withOpacity(.16),
                            disabledForegroundColor: muted,
                            elevation: 0,
                            shape: RoundedRectangleBorder(
                              borderRadius:
                              BorderRadius.circular(13),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
      ],
    );
  }


  bool _timelineDone(Map<String, dynamic> schedule, DateTime now) {
    final end = _homeEnd(schedule);
    return _done(schedule) || (end != null && !now.isBefore(end));
  }

  String _timelineTitle(Map<String, dynamic> schedule) {
    final title = _title(schedule);
    final start = _homeStart(schedule);
    if (start == null) return title;

    final match = RegExp(r'^\s*([01]?\d|2[0-3]):([0-5]\d)(?!\d)')
        .firstMatch(title);
    if (match == null ||
        int.tryParse(match.group(1)!) != start.hour ||
        int.tryParse(match.group(2)!) != start.minute) {
      return title;
    }

    final displayTitle = title.substring(match.end).trimLeft();
    return displayTitle.isEmpty ? '학습' : displayTitle;
  }

  Widget _todayTimeline(Color ink, Color muted) {
    final now = DateTime.now();

    final today = DateTime(
      now.year,
      now.month,
      now.day,
    );

    final selectedDate = DateTime(
      _displayDate.year,
      _displayDate.month,
      _displayDate.day,
    );

    final displayDate = selectedDate.isBefore(today)
        ? today
        : selectedDate;

    final bool isToday =
    DateUtils.isSameDay(displayDate, today);

    const weekdays = [
      '월', '화', '수', '목', '금', '토', '일',
    ];

    final schedules = _todaySchedules(displayDate);

    final String dateLabel =
        '${displayDate.month}월 '
        '${displayDate.day}일 '
        '${weekdays[displayDate.weekday - 1]}요일';

    final double direction =
    displayDate.isBefore(_baseDate) &&
        !DateUtils.isSameDay(displayDate, _baseDate)
        ? -1.0
        : 1.0;

    void moveDay(int offset) {
      if (!mounted) return;

      final nextDate = DateTime(
        displayDate.year,
        displayDate.month,
        displayDate.day + offset,
      );

      if (nextDate.isBefore(today)) return;

      final scroll = _homeScrollController.hasClients
          ? _homeScrollController.position : null;
      final minimum = scroll != null && scroll.hasContentDimensions
          ? math.max(0.0, scroll.viewportDimension + scroll.pixels - 38.0)
          : 0.0;
      setState(() {
        _timelineMinContentHeight = minimum;
        _baseDate = displayDate;
        _displayDate = nextDate;
      });

      _refreshHomeCalendar();
    }

    return GestureDetector(
      behavior: HitTestBehavior.opaque,

      onHorizontalDragStart: (_) {
        _timelineDragDistance = 0;
      },

      onHorizontalDragUpdate: (details) {
        _timelineDragDistance += details.delta.dx;
      },

      onHorizontalDragCancel: () {
        _timelineDragDistance = 0;
      },

      onHorizontalDragEnd: (details) {
        final velocity =
            details.primaryVelocity ?? 0;

        if (_timelineDragDistance < -45 || velocity < -350) {
          moveDay(1);
        } else if (
        _timelineDragDistance > 45 || velocity > 350) {
          moveDay(-1);
        }

        _timelineDragDistance = 0;
      },

      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [

          Row(
            children: [
              Expanded(
                child: Text(
                  isToday
                      ? '오늘의 일정'
                      : dateLabel,
                  style: TextStyle(
                    color: ink,
                    fontSize: 20,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),

              Text(
                '${schedules.where((s) => _timelineDone(s, now)).length} / ${schedules.length} 완료',
                style: TextStyle(
                  color: muted,
                  fontSize: 13,
                ),
              ),
            ],
          ),

          const SizedBox(height: 12),

          ClipRect(
            child: AnimatedSwitcher(
              duration:
              const Duration(milliseconds: 300),

              reverseDuration:
              const Duration(milliseconds: 300),

              switchInCurve: Curves.easeOutCubic,
              switchOutCurve: Curves.easeInCubic,

              transitionBuilder: (child, animation) {
                final childKey = child.key;

                final childDate =
                childKey is ValueKey<DateTime>
                    ? childKey.value
                    : displayDate;

                final bool isIncoming =
                DateUtils.isSameDay(
                  childDate,
                  displayDate,
                );

                final double slideDirection =
                isIncoming
                    ? direction
                    : childDate.isBefore(displayDate)
                    ? -1.0
                    : 1.0;

                final slideAnimation = Tween<Offset>(
                  begin: Offset(slideDirection, 0),
                  end: Offset.zero,
                ).animate(animation);

                final fadeAnimation = Tween<double>(
                  begin: 0.65,
                  end: 1.0,
                ).animate(animation);

                return SlideTransition(
                  position: slideAnimation,
                  child: FadeTransition(
                    opacity: fadeAnimation,
                    child: child,
                  ),
                );
              },

              layoutBuilder: (
                  currentChild,
                  previousChildren,
                  ) {
                return Stack(
                  alignment: Alignment.topCenter,
                  clipBehavior: Clip.none,
                  children: [
                    for (final previous in previousChildren)
                      Positioned(top: 0, left: 0, right: 0,
                          child: IgnorePointer(child: previous)),
                    if (currentChild != null) currentChild,
                  ],
                );
              },

              child: Column(
                key: ValueKey<DateTime>(displayDate),

                children: [

                  if (schedules.isEmpty)
                    Padding(
                      padding: const EdgeInsets.all(20),
                      child: Text(
                        _homeCalendarBusy && _homeCalendarPermissionGranted &&
                            !(_homeCalendarDate?.split('|').contains(DateFormat('yyyy-MM-dd').format(displayDate)) ?? false)
                            ? '일정을 불러오는 중입니다.'
                            : isToday
                            ? '오늘 예정된 일정이 없습니다.'
                            : '예정된 일정이 없습니다.',
                        style: TextStyle(
                          color: muted,
                        ),
                      ),
                    ),

                  for (
                  int i = 0;
                  i < schedules.length;
                  i++
                  ) ...[
                    if (i > 0)
                      Divider(
                        color: muted.withOpacity(.12),
                        height: 1,
                      ),

                    Padding(
                      padding:
                      const EdgeInsets.symmetric(
                        vertical: 18,
                      ),

                      child: Row(
                        children: [

                          SizedBox(
                            width: 54,
                            child: Text(
                              DateFormat('HH:mm').format(
                                _homeStart(schedules[i])!,
                              ),
                              style: TextStyle(
                                color: (_timelineDone(schedules[i], now) ||
                                    _closed(schedules[i]))
                                    ? muted
                                    : pointColor,
                                fontSize: 13,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ),

                          Expanded(
                            child: Column(
                              crossAxisAlignment:
                              CrossAxisAlignment.start,

                              children: [
                                Text(
                                  _timelineTitle(schedules[i]),
                                  style: TextStyle(
                                    color: ink,
                                    fontSize: 15,
                                    fontWeight:
                                    FontWeight.w600,
                                  ),
                                ),

                                const SizedBox(height: 6),

                                Text(
                                  '${_homeEnd(schedules[i]) == null ? '--:--' : DateFormat('HH:mm').format(_homeEnd(schedules[i])!)} 종료 · ${_place(schedules[i])}',
                                  style: TextStyle(
                                    color: muted,
                                    fontSize: 12,
                                  ),
                                ),
                              ],
                            ),
                          ),

                          const SizedBox(width: 8),

                          Icon(
                            _timelineDone(
                              schedules[i],
                              now,
                            )
                                ? Icons.check_rounded
                                : _closed(schedules[i])
                                ? Icons.cancel_outlined
                                : Icons.circle,

                            color: _timelineDone(
                              schedules[i],
                              now,
                            )
                                ? pointColor
                                : muted.withOpacity(.4),

                            size: 19,
                          ),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context){
    final uid=FirebaseAuth.instance.currentUser?.uid;
    final dark=Theme.of(context).brightness==Brightness.dark;
    final ink=dark?Colors.white:const Color(0xFF435563);
    final muted=dark?Colors.white70:const Color(0xFF84919C);
    return Scaffold(key:_scaffoldKey,drawer:const AppDrawer(),backgroundColor:dark?const Color(0xFF121212):Colors.white,body:SafeArea(bottom:false,child:SingleChildScrollView(controller:_homeScrollController,padding:const EdgeInsets.fromLTRB(18,10,18,28),child:ConstrainedBox(constraints:BoxConstraints(minHeight:_timelineMinContentHeight),child:Column(children:[
      Row(children:[IconButton(onPressed:_openDrawer,icon:Icon(Icons.sort_rounded,color:ink,size:27)),const Expanded(child:Center(child:Text('STAY',style:TextStyle(color:pointColor,fontSize:29,fontWeight:FontWeight.w800)))),IconButton(onPressed:()=>Navigator.push(context,MaterialPageRoute(builder:(_)=>const ReportHistoryPage())),icon:Icon(Icons.mail_outline_rounded,color:ink,size:27))]),
      const SizedBox(height:18),if(uid!=null)_buildPointDisplay(uid),const SizedBox(height:12),if(uid!=null)_todayStudy(uid,ink,muted),Divider(color:muted.withOpacity(.14)),const SizedBox(height:24),_homeSchedulePager(ink,muted),const SizedBox(height:26),_todayTimeline(ink,muted),const SizedBox(height:28),
    ])))));
  }

  Widget _buildPointDisplay(String uid) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final muted = dark ? Colors.white70 : const Color(0xFF666666);
    return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
      stream: _profileStream,
      builder: (context, snapshot) {
        final profile = snapshot.data?.data();
        final points = (profile?['point'] as num?)?.toInt();
        final now = DateTime.now();
        final today = DateFormat('yyyy-MM-dd').format(now);
        final yesterday = DateFormat('yyyy-MM-dd').format(DateTime(now.year, now.month, now.day - 1));
        final last = profile?['last_attendance_date']?.toString() ?? '';
        final streak = last == today || last == yesterday ? (profile?['current_streak'] as num?)?.toInt() ?? 0 : 0;
        final weekdays = ['월','화','수','목','금','토','일'];
        return Row(children: [
          Text('${now.month}월 ${now.day}일 ${weekdays[now.weekday - 1]}요일', style: TextStyle(color: muted, fontSize: 13)),
          const SizedBox(width: 12),
          Expanded(child: Align(alignment: Alignment.centerRight, child: FittedBox(fit: BoxFit.scaleDown, child: Row(children: [
            InkWell(onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const PointPage())), child: Row(children: [
              const Icon(Icons.star_border_rounded, color: Color(0xFFC7A24C), size: 21),
              const SizedBox(width: 4),
              Text(points == null ? '-- P' : '${NumberFormat('#,###').format(points)} P', style: TextStyle(color: dark ? const Color(0xFFE6C779) : const Color(0xFFA78A39), fontWeight: FontWeight.w700, fontSize: 14)),
            ])),
            const SizedBox(width: 9),
            const Icon(Icons.local_fire_department_outlined, color: Color(0xFFE18C50), size: 21),
            const SizedBox(width: 4),
            Text(profile == null ? '--일' : '$streak일', style: TextStyle(color: muted, fontSize: 14)),
          ])))),
        ]);
      },
    );
  }

}

class _DailyGoalDialog extends StatefulWidget {
  const _DailyGoalDialog({required this.initialMinutes});

  final int initialMinutes;

  @override
  State<_DailyGoalDialog> createState() => _DailyGoalDialogState();
}

class _DailyGoalDialogState extends State<_DailyGoalDialog> {
  late int hours;
  late int minutes;
  late final FixedExtentScrollController hourController;
  late final FixedExtentScrollController minuteController;

  @override
  void initState() {
    super.initState();
    final initial = (widget.initialMinutes > 0 ? widget.initialMinutes : 240)
        .clamp(5, 1440).toInt();
    hours = initial ~/ 60;
    minutes = (initial % 60) ~/ 5 * 5;
    hourController = FixedExtentScrollController(initialItem: hours);
    minuteController = FixedExtentScrollController(initialItem: minutes ~/ 5);
  }

  @override
  void dispose() {
    hourController.dispose();
    minuteController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final background = isDark ? const Color(0xFF1E1E1E) : Colors.white;
    final textColor = isDark ? Colors.white : const Color(0xFF435563);
    final subColor = isDark ? Colors.white54 : const Color(0xFF9AA5AE);
    final total = hours * 60 + minutes;

    Widget picker({required FixedExtentScrollController controller,
      required int count, required int multiplier, required int selected,
      required String unit, required ValueChanged<int> onChanged}) {
      return CupertinoPicker(
        scrollController: controller,
        itemExtent: 48,
        diameterRatio: 1.4,
        magnification: 1.1,
        useMagnifier: true,
        selectionOverlay: Container(
          decoration: BoxDecoration(
            color: pointColor.withOpacity(0.1),
            borderRadius: BorderRadius.circular(12),
          ),
        ),
        onSelectedItemChanged: onChanged,
        children: List.generate(count, (i) => Center(
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              '${(i * multiplier).toString().padLeft(2, '0')} $unit',
              style: TextStyle(
                fontSize: 23,
                fontWeight: FontWeight.w500,
                color: selected == i * multiplier ? pointColor : subColor,
              ),
            ),
          ),
        )),
      );
    }

    return Dialog(
      backgroundColor: background,
      surfaceTintColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(horizontal: 30),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
      child: SingleChildScrollView(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(22, 26, 22, 22),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('오늘의 목표시간', style: TextStyle(
                fontSize: 21, fontWeight: FontWeight.w700, color: textColor,
              )),
              const SizedBox(height: 8),
              Text('오늘 얼마나 공부할 계획인가요?',
                  style: TextStyle(fontSize: 13, color: subColor)),
              const SizedBox(height: 22),
              Divider(height: 1, color: isDark ? Colors.white12 : const Color(0xFFEDF0F2)),
              const SizedBox(height: 12),
              SizedBox(height: 156, child: Row(children: [
                Expanded(child: picker(controller: hourController,
                    count: 25, multiplier: 1, selected: hours, unit: '시간',
                    onChanged: (i) => setState(() => hours = i))),
                const SizedBox(width: 12),
                Expanded(child: picker(controller: minuteController,
                    count: 12, multiplier: 5, selected: minutes, unit: '분',
                    onChanged: (i) => setState(() => minutes = i * 5))),
              ])),
              const SizedBox(height: 22),
              Row(children: [
                Expanded(child: SizedBox(height: 48, child: OutlinedButton(
                  onPressed: () => Navigator.pop(context),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: subColor,
                    side: BorderSide(color: isDark ? Colors.white24 : const Color(0xFFE3E9ED)),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                  child: const Text('취소', style: TextStyle(fontSize: 15)),
                ))),
                const SizedBox(width: 10),
                Expanded(child: SizedBox(height: 48, child: FilledButton(
                  onPressed: total >= 5 && total <= 1440
                      ? () => Navigator.pop(context, total) : null,
                  style: FilledButton.styleFrom(
                    backgroundColor: pointColor,
                    foregroundColor: Colors.white,
                    elevation: 0,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                  child: const Text('저장', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
                ))),
              ]),
            ],
          ),
        ),
      ),
    );
  }
}
