import 'dart:async';
import 'dart:io';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:flutter_ringtone_player/flutter_ringtone_player.dart';
import 'package:geolocator/geolocator.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart';
import 'package:intl/intl.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:stayapp/point_page.dart';
import 'camera_timer_page.dart';

enum DepartureState {
  normal,
  alarm,
}
enum AlarmState {
  off,
  playing,
}

class TimerPage extends StatefulWidget {

  final double? initialLat;
  final double? initialLng;

  final int durationMinutes;
  final int? durationMinutesFromSchedule;

  final bool forceMode;
  final bool autoStarted;
  final bool freeStudy;

  final DateTime? startTime;
  final DateTime? endTime;
  final String? title;
  final String? placeName;
  final String? sessionId;


  const TimerPage({
    super.key,
    required this.sessionId,
    required this.initialLat,
    required this.initialLng,
    required this.durationMinutes,
    this.durationMinutesFromSchedule,
    this.forceMode = false,
    this.autoStarted = false,
    this.freeStudy = false,
    this.startTime,
    this.endTime,
    this.title,
    this.placeName,
  });

  @override
  State<TimerPage> createState() => _TimerPageState();
}

class _TimerPageState extends State<TimerPage> with WidgetsBindingObserver {

  Route<dynamic>? _locationWarningRoute;
  bool _gpsCheckBusy = false;
  bool _isForceExited = false;
  bool _isAlarmRunning = false;
  bool _isTimerOpen = false;
  bool _isNavigating = false;
  bool _isDepartureDialogShowing = false;
  bool _isNavigatingToArrival = false;
  bool _isTimerRunning = false;
  bool _isWaitingForArrival = true;
  bool _isLocationDialogShowing = false;
  bool _isInitializing = true;
  bool _isBannerAdReady = false;
  bool _isAlarmPlaying = false;
  bool _isSessionFinished = false;
  bool _isSnoozing = false;
  bool _isPausedByAction = false; // 미루기/포기/광고 상태 전체 통제
  bool _isAppExitHandling = false;
  bool _isAppInForeground = true;
  bool _locationStreamBusy = false;
  Timer? _locationRetryTimer;
  Timer? _locationWatchdog;
  Timer? _bannerRetryTimer;
  bool _locationPollBusy = false;
  bool _plainLocationStream = false;
  bool _locationTrackingStopped = false;
  DateTime? _lastLocationUpdate;
  bool _locationUnavailable = false;
  bool _departureNotificationSent = false;

  List<Map<String, dynamic>> _cachedSchedules = [];
  Timer? _snoozeTimer;
  DateTime? _snoozeDeadline;
  Timer? _mainTimer;
  Timer? _locationTimer;
  Timer? _alarmRepeatTimer;

  int _snoozeRemainingSeconds = 0;
  int _remainingSeconds = 0;
  int _departureCounter = 0;
  int _outOfRangeSeconds = 0;
  int _targetMinutes = 1;

  final Color pointColor = const Color(0xFF6FD0F1);
  final Color bgColor = const Color(0xFFF0F4F8);
  final Set<String> _triggeredSchedules = {};
  final double _allowedRadius = 100.0; // 오차 허용 반경(교수님 피드백 반영)
  final FlutterRingtonePlayer _ringtonePlayer = FlutterRingtonePlayer();
  final String bannerAdUnitId = 'ca-app-pub-1806802501961110/2044317820';
  final TextEditingController _reasonController = TextEditingController();
  final User? user = FirebaseAuth.instance.currentUser;
  final FlutterLocalNotificationsPlugin _notifications = FlutterLocalNotificationsPlugin();


  late final String dateKey;
  late final String _prefsKey;
  static const int _locationAlarmDelaySeconds = 5;

  DateTime? _outOfRangeStartedAt;
  double? _targetLat;
  double? _targetLng;
  double _progress = 0.0;
  double _movementDistance = 0;
  double _calibratedLat = 0;
  double _calibratedLng = 0;

  String _timeLeft = '00:00:00';
  String _activeTitle = '집중 세션';
  String? _sessionId;

  DateTime? _outStartTime;
  DateTime? _alarmSnoozeUntil;
  DateTime? _sessionStartTime;
  DateTime? _sessionEndTime; // 추가
  Position? _startPosition;

  // Undefined name 오류 해결
  bool _isCalibrated = false;
  Timer? _departureTimer;
  RewardedAd? _rewardedAd;
  BannerAd? _bannerAd;
  Position? _lastPosition;
  int _elapsedSeconds = 0;

  // 일반 모드에서 앱이 백그라운드로 이동해도 경과 시간을 정확히 계산하기 위한 기준 시각
  DateTime? _studySegmentStartedAt;
  int _studySegmentBaseSeconds = 0;

  StreamSubscription<Position>? _positionStream;


  @override
  void initState() {
    super.initState();

    WidgetsBinding.instance.addObserver(this);


    _activeTitle = widget.title ?? '집중 세션';
    _isAlarmPlaying = false;
    _isInitializing = true;
    _isSessionFinished = false;

    _sessionId = widget.sessionId ??
        DateTime.now().millisecondsSinceEpoch.toString();

    _prefsKey = _sessionId!;

    dateKey = DateFormat('yyyy-MM-dd').format(DateTime.now());

    _targetMinutes = widget.durationMinutes > 0
        ? widget.durationMinutes
        : (widget.durationMinutesFromSchedule ?? 1);

    _remainingSeconds = 0;
    _timeLeft = _formatTime(_elapsedSeconds);

    FlutterRingtonePlayer().stop();

    _targetLat = widget.initialLat;
    _targetLng = widget.initialLng;

    _initializeAppState();
  }

  @override
  Future<bool> didPopRoute() async {
    // 강제모드 공부 중에는 뒤로가기 버튼으로 TimerPage를 나갈 수 없음
    if (widget.forceMode &&
        !_isSessionFinished &&
        !_isWaitingForArrival) {
      return true;
    }

    return false;
  }



  Future<void> _initializeNotifications() async {
    await _notifications.initialize(const InitializationSettings(
      android: AndroidInitializationSettings('@mipmap/ic_launcher'),
    ));
    if (Platform.isAndroid) {
      await _notifications.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>()?.requestNotificationsPermission();
    }
    await _notifications.cancel(9998);
    await _notifications.cancel(9999);
  }

  Future<void> _failSessionForTampering(String reason) async {
    if (_isSessionFinished || !_isCalibrated) return;
    _isSessionFinished = true;
    _isPausedByAction = true;
    final pageRoute = mounted ? ModalRoute.of(context) : null;
    _forceCleanupAll();
    final warning = _locationWarningRoute;
    if (warning != null && warning.isActive) {
      warning.navigator?.removeRoute(warning);
    }
    // Firestore의 오프라인 쓰기 큐에 실패 기록을 남긴다.
    try {
      await _saveSessionResult(true, reason)
          .timeout(const Duration(seconds: 3));
    } catch (e) {
      debugPrint('실패 기록 전송 대기: $e');
    }
    if (mounted && pageRoute != null && pageRoute.isActive) {
      pageRoute.navigator?.removeRoute(pageRoute, false);
    }
  }

  Future<void> _checkLocationPermissionAndService() async {
    if (_isSessionFinished || !_isCalibrated) return;

    final serviceEnabled =
    await Geolocator.isLocationServiceEnabled();

    if (!serviceEnabled) {
      await _failSessionForTampering(
        '공부 중 GPS 위치 서비스 해제',
      );
      return;
    }

    final permission =
    await Geolocator.checkPermission();

    if (permission == LocationPermission.denied ||
        permission == LocationPermission.deniedForever) {
      await _failSessionForTampering(
        '공부 중 GPS 위치 권한 해제',
      );
    }
  }

  Future<void> _checkSessionIntegrity() async {
    if (_isSessionFinished || !_isCalibrated) return;

    // 일반 학습 모드에서는 백그라운드 GPS 제한으로 인한 오탐 실패를 막는다.
    // 앱 복귀(resumed) 직후 다시 권한과 위치 서비스를 확인한다.
    if (!widget.forceMode && !_isAppInForeground) return;

    await _checkLocationPermissionAndService();
  }

  // Android가 직접 경과시간을 표시하므로 백그라운드에서 Dart 타이머가
  // 정지해도 알림의 스톱워치는 계속 증가한다.
  Future<void> _notificationQueue = Future<void>.value();
  int _notificationRevision = 0;

  Future<void> _showStudyNotification() {
    if (!Platform.isAndroid || !mounted || _isSessionFinished ||
        !_isTimerRunning || _studySegmentStartedAt == null ||
        _isWaitingForArrival || _isSnoozing || _isPausedByAction) {
      return Future<void>.value();
    }
    final revision = ++_notificationRevision;
    final base = _studySegmentStartedAt!.subtract(
      Duration(seconds: _studySegmentBaseSeconds),
    );
    _notificationQueue = _notificationQueue.then((_) async {
      if (revision != _notificationRevision || !mounted ||
          _isSessionFinished || !_isTimerRunning ||
          _isWaitingForArrival || _isSnoozing || _isPausedByAction) return;
      try {
        await _notifications.show(
          9999,
          'STAY · 학습 중',
          '$_activeTitle · 학습 경과시간',
          NotificationDetails(android: AndroidNotificationDetails(
            'stay_study_stopwatch_v1', 'STAY 학습 스톱워치',
            channelDescription: '학습 중 누적 경과시간 표시',
            importance: Importance.low,
            priority: Priority.low,
            color: const Color(0xFF35B7E6),
            ongoing: true,
            autoCancel: false,
            onlyAlertOnce: true,
            playSound: false,
            enableVibration: false,
            showWhen: true,
            when: base.millisecondsSinceEpoch,
            usesChronometer: true,
            chronometerCountDown: false,
            visibility: NotificationVisibility.private,
          )),
        );
      } catch (e) {
        debugPrint('학습 스톱워치 알림 오류: $e');
      }
    });
    return _notificationQueue;
  }

  Future<void> _cancelTimerNotification() {
    ++_notificationRevision;
    _notificationQueue = _notificationQueue.then((_) async {
      try {
        await _notifications.cancel(9999);
      } catch (e) {
        debugPrint('타이머 알림 제거 오류: $e');
      }
    });
    return _notificationQueue;
  }

  Future<void> _initializeAppState() async {
    try { await _initializeNotifications(); } catch (e) { debugPrint('알림 초기화 오류: $e'); }
    if (!mounted) return;
    _initAds().catchError((Object e) { debugPrint('광고 초기화 오류: $e'); });
    await _initializeSession();
    if (mounted && !_isSessionFinished) _initLocationTracking();
  }

  Future<void> _initializeSession() async {
    try {
      if (user == null) {
        if (mounted) {
          setState(() {
            _isInitializing = false;
          });
        }
        _showSnack('로그인이 필요합니다.');
        return;
      }

      double? lat = widget.initialLat;
      double? lng = widget.initialLng;

      // 전달된 좌표가 없을 경우 세션 문서에서 장소 좌표 복구
      if (!widget.freeStudy && (lat == null ||
          lng == null ||
          !lat.isFinite ||
          !lng.isFinite ||
          (lat == 0.0 && lng == 0.0))) {
        try {
          final doc = await FirebaseFirestore.instance
              .collection('users')
              .doc(user!.uid)
              .collection('study_schedules')
              .doc(widget.sessionId)
              .get();

          if (doc.exists) {
            final data = doc.data() ?? {};

            lat = (data['lat'] as num?)?.toDouble() ??
                (data['latitude'] as num?)?.toDouble() ??
                (data['gps_lat'] as num?)?.toDouble() ??
                (data['place_lat'] as num?)?.toDouble() ??
                (data['location_lat'] as num?)?.toDouble();

            lng = (data['lng'] as num?)?.toDouble() ??
                (data['longitude'] as num?)?.toDouble() ??
                (data['gps_lng'] as num?)?.toDouble() ??
                (data['place_lng'] as num?)?.toDouble() ??
                (data['location_lng'] as num?)?.toDouble();

            final place = data['place'];

            if ((lat == null || lng == null) && place is Map) {
              lat ??= (place['lat'] as num?)?.toDouble() ??
                  (place['latitude'] as num?)?.toDouble() ??
                  (place['gps_lat'] as num?)?.toDouble();

              lng ??= (place['lng'] as num?)?.toDouble() ??
                  (place['longitude'] as num?)?.toDouble() ??
                  (place['gps_lng'] as num?)?.toDouble();
            }
          }
        } catch (e) {
          debugPrint('일정 장소 좌표 복구 오류: $e');
        }
      }

      if (!widget.freeStudy && (lat == null ||
          lng == null ||
          !lat.isFinite ||
          !lng.isFinite ||
          (lat == 0.0 && lng == 0.0))) {
        if (mounted) {
          setState(() {
            _isInitializing = false;
            _isWaitingForArrival = true;
          });
        }

        _showSnack('공부 장소 위치 정보가 없습니다.');
        return;
      }

      _targetLat = lat;
      _targetLng = lng;

      debugPrint(
        'TimerPage 장소 좌표 확정: '
            'lat=$_targetLat, lng=$_targetLng',
      );

      final bool serviceEnabled =
      await Geolocator.isLocationServiceEnabled();

      if (!serviceEnabled) {
        if (mounted) {
          setState(() {
            _isInitializing = false;
            _isWaitingForArrival = true;
          });
        }

        _showSnack('휴대폰 위치 서비스를 켜주세요.');
        return;
      }

      LocationPermission permission =
      await Geolocator.checkPermission();

      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
      }

      if (permission == LocationPermission.denied ||
          permission == LocationPermission.deniedForever) {
        if (mounted) {
          setState(() {
            _isInitializing = false;
            _isWaitingForArrival = true;
          });
        }

        _showSnack('위치 권한이 필요합니다.');
        return;
      }

      Position? currentPosition;

      try {
        currentPosition = await Geolocator.getCurrentPosition(
          desiredAccuracy: LocationAccuracy.bestForNavigation,
          timeLimit: const Duration(seconds: 10),
        );
      } catch (e) {
        debugPrint('최초 GPS 획득 실패: $e');

        if (mounted) {
          setState(() {
            _isInitializing = false;
            _isWaitingForArrival = true;
            _isTimerRunning = false;
          });
        }

        _initLocationTracking();
        return;
      }

      if (!mounted || _isSessionFinished) return;

      _isInitializing = false;
      if (widget.freeStudy) {
        _targetLat = currentPosition.latitude;
        _targetLng = currentPosition.longitude;
      }
      await _checkLocationLogic(currentPosition);
    } catch (e, stackTrace) {
      debugPrint('TimerPage 초기화 오류: $e');
      debugPrint('$stackTrace');

      if (!mounted) return;

      setState(() {
        _isInitializing = false;
        _isWaitingForArrival = true;
        _isTimerRunning = false;
      });

      _initLocationTracking();
    }
  }


  @override
  void dispose() {
    if (_isCalibrated && !_isSessionFinished) {
      _syncElapsedFromClock(rebuild: false);
      if (widget.forceMode) {
        _isSessionFinished = true;
        unawaited(_saveSessionResult(true, '학습 화면 비정상 종료')
            .catchError((Object e) { debugPrint('실패 기록 오류: $e'); }));
      } else {
        // 일반 모드는 화면이 내려가더라도 실패 처리하지 않고 현재 타이머 상태를 보존한다.
        unawaited(_saveTimerState());
      }
    }
    _stopAlarm();

    _mainTimer?.cancel();
    _mainTimer = null;

    _snoozeTimer?.cancel();
    _snoozeTimer = null;

    _locationRetryTimer?.cancel();
    _positionStream?.cancel();
    _positionStream = null;

    _locationTimer?.cancel();
    _locationTimer = null;

    _departureTimer?.cancel();
    _departureTimer = null;

    _alarmRepeatTimer?.cancel();
    _alarmRepeatTimer = null;

    _alarmLoopTimer?.cancel();
    _alarmLoopTimer = null;

    _cancelTimerNotification();

    _locationTrackingStopped = true;
    _locationWatchdog?.cancel();
    _bannerRetryTimer?.cancel();
    _bannerAd?.dispose();
    _rewardedAd?.dispose();

    WidgetsBinding.instance.removeObserver(this);

    super.dispose();
  }


  Future<void> _requestStudyEnd() async {
    if (!mounted ||
        _isSessionFinished ||
        _isNavigating ||
        _isPausedByAction ||
        _isDepartureDialogShowing) {
      return;
    }

    setState(() => _isNavigating = true);

    try {
      _syncElapsedFromClock(rebuild: false);
      await _checkSessionIntegrity();

      if (!mounted || _isSessionFinished) return;

      _syncElapsedFromClock(rebuild: false);

      // 1시간 초과 학습은 정상 종료
      if (_elapsedSeconds > 3600) {
        await _showSuccessDialog();
        return;
      }

      final dark =
          Theme.of(context).brightness == Brightness.dark;

      const blue = Color(0xFF35B7E6);

      final ink = dark
          ? Colors.white
          : const Color(0xFF435563);

      final muted = dark
          ? Colors.white70
          : const Color(0xFF84919C);

      final surface = dark
          ? const Color(0xFF334155)
          : const Color(0xFFF1F4F6);

      String reason = '';

      final entered = await showDialog<String>(
        context: context,
        barrierDismissible: false,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, update) => Dialog(
            backgroundColor:
            dark ? const Color(0xFF1E293B) : Colors.white,
            surfaceTintColor: Colors.transparent,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(20),
            ),
            insetPadding: const EdgeInsets.symmetric(
              horizontal: 24,
              vertical: 20,
            ),
            child: SingleChildScrollView(
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      '학습을 종료할까요?',
                      style: TextStyle(
                        color: ink,
                        fontSize: 19,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      '1시간 이하 종료 시 학습 실패 · 200P 차감',
                      style: TextStyle(
                        color: muted,
                        fontSize: 13,
                      ),
                    ),
                    const SizedBox(height: 14),
                    TextField(
                      minLines: 2,
                      maxLines: 2,
                      maxLength: 500,
                      cursorColor: blue,
                      onChanged: (value) {
                        update(() => reason = value.trim());
                      },
                      style: TextStyle(
                        color: ink,
                        fontSize: 14,
                      ),
                      decoration: InputDecoration(
                        hintText: '포기 사유를 입력해주세요.',
                        hintStyle: TextStyle(
                          color: muted,
                          fontSize: 13,
                        ),
                        counterText: '',
                        filled: true,
                        fillColor: surface,
                        contentPadding:
                        const EdgeInsets.all(12),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                          borderSide: BorderSide.none,
                        ),
                      ),
                    ),
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        Expanded(
                          child: TextButton(
                            onPressed: () {
                              Navigator.pop(ctx);
                            },
                            style: TextButton.styleFrom(
                              backgroundColor: surface,
                              foregroundColor: ink,
                              minimumSize: const Size(0, 44),
                              shape: RoundedRectangleBorder(
                                borderRadius:
                                BorderRadius.circular(12),
                              ),
                            ),
                            child: const Text('취소'),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: FilledButton(
                            onPressed: reason.isEmpty
                                ? null
                                : () {
                              Navigator.pop(
                                ctx,
                                reason,
                              );
                            },
                            style: FilledButton.styleFrom(
                              backgroundColor: blue,
                              foregroundColor: Colors.white,
                              minimumSize: const Size(0, 44),
                              shape: RoundedRectangleBorder(
                                borderRadius:
                                BorderRadius.circular(12),
                              ),
                            ),
                            child: const Text('포기하기'),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );

      if (!mounted ||
          _isSessionFinished ||
          entered == null ||
          entered.trim().isEmpty) {
        return;
      }

      await _checkSessionIntegrity();

      if (!mounted || _isSessionFinished) return;

      _syncElapsedFromClock(rebuild: false);

      // 사유 입력 중 1시간을 초과했다면 정상 종료
      if (_elapsedSeconds > 3600) {
        await _showSuccessDialog();
        return;
      }

      // 포인트 결제 및 광고 중 학습시간 정지
      final wasRunning = _isTimerRunning;

      _isPausedByAction = true;
      _pauseStudyTimer();

      bool paid = false;

      try {
        paid = await _payWithTopUp(200);
      } finally {
        _isPausedByAction = false;

        if (!paid &&
            mounted &&
            !_isSessionFinished &&
            wasRunning) {
          _startStudyTimer();
        }
      }

      if (!paid || !mounted || _isSessionFinished) {
        return;
      }

      // 1시간 이하 학습 실패 처리
      _isSessionFinished = true;

      _forceCleanupAll();

      try {
        await _saveSessionResult(
          true,
          entered.trim(),
        ).timeout(const Duration(seconds: 8));
      } catch (e) {
        _showSnack('실패 기록 서버 확인 지연: $e');
      }

      if (mounted) {
        Navigator.of(context).pop(false);
      }
    } finally {
      if (mounted) {
        setState(() => _isNavigating = false);
      }
    }
  }


  Future<void> _startArrivalAndTimer(Position position) async {
    if (!mounted || _isSessionFinished || _isForceExited || _isCalibrated) return;
    _calibratedLat = position.latitude;
    _calibratedLng = position.longitude;
    _startPosition = position;
    _isCalibrated = true;
    _isInitializing = false;

    if (user != null && _sessionId != null) {
      try {
        await FirebaseFirestore.instance.collection('users').doc(user!.uid)
            .collection('study_sessions').doc(_sessionId).set({
          'gps_lat': position.latitude, 'gps_lng': position.longitude,
          'arrival_verified': true,
          'is_success': false, 'is_failed': false,
          'date': dateKey, 'subject': _activeTitle,
          'start_time': DateTime.now().toIso8601String(),
          'study_minutes': 0, 'heartbeat_at': FieldValue.serverTimestamp(),
        }, SetOptions(merge: true)).timeout(const Duration(seconds: 8));
      } catch (e) { await _failSessionForTampering('학습 시작 서버 연결 실패'); return; }
    }
    await _checkSessionIntegrity();
    if (mounted && !_isSessionFinished) _handleReturnToArea();
  }

  Future<void> _initAds() async {
    await MobileAds.instance.initialize();
    if (!mounted || _isSessionFinished) return;
    _loadBannerAd();
    _loadRewardedAd();
  }

  Widget _buildPointDisplay(String uid) {
    final bool isDarkMode =
        Theme.of(context).brightness == Brightness.dark;

    final Color cardColor =
    isDarkMode ? const Color(0xFF1E1E1E) : Colors.white;

    final Color pointTextColor =
    isDarkMode ? const Color(0xFFFFB74D) : const Color(0xFFE58B00);

    final Color starBackgroundColor =
    isDarkMode
        ? Colors.orange.withOpacity(0.18)
        : Colors.orange.withOpacity(0.11);

    final Color borderColor =
    isDarkMode
        ? Colors.orange.withOpacity(0.22)
        : Colors.orange.withOpacity(0.12);

    final Color shadowColor =
    isDarkMode
        ? Colors.black.withOpacity(0.20)
        : Colors.black.withOpacity(0.035);

    return StreamBuilder<DocumentSnapshot>(
      stream: FirebaseFirestore.instance
          .collection('users')
          .doc(uid)
          .collection('user_profile')
          .doc('current')
          .snapshots(),
      builder: (context, snapshot) {
        int point = 0;

        if (snapshot.hasData && snapshot.data!.exists) {
          final profile =
          snapshot.data!.data() as Map<String, dynamic>?;

          final dynamic rawPoint = profile?['point'];

          if (rawPoint is num) {
            point = rawPoint.toInt();
          } else {
            point = int.tryParse(
              rawPoint?.toString() ?? '0',
            ) ??
                0;
          }
        }

        return Row(
          children: [
            InkWell(
              borderRadius: BorderRadius.circular(16),
              onTap: () {
                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => const PointPage(),
                  ),
                );
              },
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 13,
                  vertical: 9,
                ),
                decoration: BoxDecoration(
                  color: cardColor,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(
                    color: borderColor,
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: shadowColor,
                      blurRadius: 12,
                      offset: const Offset(0, 5),
                    ),
                  ],
                ),
                child: Row(
                  children: [
                    Container(
                      width: 28,
                      height: 28,
                      decoration: BoxDecoration(
                        color: starBackgroundColor,
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(
                        Icons.stars_rounded,
                        color: Colors.orange,
                        size: 17,
                      ),
                    ),
                    const SizedBox(width: 7),
                    Text(
                      "${NumberFormat('#,###').format(point)} P",
                      style: TextStyle(
                        fontWeight: FontWeight.w800,
                        color: pointTextColor,
                        fontSize: 13,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    super.didChangeAppLifecycleState(state);

    final bool isBackgroundState =
        state == AppLifecycleState.inactive ||
            state == AppLifecycleState.hidden ||
            state == AppLifecycleState.paused;

    if (isBackgroundState) {
      _isAppInForeground = false;

      if (_isSessionFinished || !_isCalibrated) return;

      // 일반 모드는 화면이 가려져도 실제 시작 시각을 기준으로 시간을 누적한다.
      // 백그라운드에서는 UI 갱신용 1초 타이머만 멈추고 기준 시각은 유지한다.
      if (!widget.forceMode &&
          _isTimerRunning &&
          !_isSnoozing &&
          !_isPausedByAction) {
        _syncElapsedFromClock(rebuild: false);
        _mainTimer?.cancel();
        _mainTimer = null;
        unawaited(_showStudyNotification());
        unawaited(_saveTimerState());
      }
      return;
    }

    if (state == AppLifecycleState.detached) {
      _isAppInForeground = false;

      if (_isSessionFinished || !_isCalibrated) return;

      if (widget.forceMode) {
        unawaited(_handleAppExit());
      } else {
        _syncElapsedFromClock(rebuild: false);
        _mainTimer?.cancel();
        _mainTimer = null;
        unawaited(_saveTimerState());
      }
      return;
    }

    if (state == AppLifecycleState.resumed) {
      _isAppInForeground = true;

      if (_isSessionFinished) return;
      if (_bannerAd == null) _loadBannerAd();
      if (_isSnoozing) _refreshSnoozeClock();
      unawaited(_pollLocation(force: true));
      if (!_isCalibrated) { _initLocationTracking(); return; }

      if (!widget.forceMode &&
          _isTimerRunning &&
          !_isSnoozing &&
          !_isPausedByAction) {
        // 백그라운드에 있던 시간을 실제 시각 차이로 한 번에 반영한다.
        _syncElapsedFromClock();
        _startStudyTicker();
        unawaited(_showStudyNotification());
        unawaited(_saveTimerState());
      }

      // 기존 TimerPage를 유지한 채 GPS 확인을 다시 시작한다.
      _initLocationTracking();
      if (_isAlarmRunning && !_isDepartureDialogShowing && !_isSnoozing) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && _isAlarmRunning && !_isSessionFinished) _showPointActionDialog();
        });
      }
      unawaited(_checkSessionIntegrity());
    }
  }

  Future<void> _handleAppExit() async {
    if (_isSessionFinished || _isAppExitHandling || !_isCalibrated) return;
    _isAppExitHandling = true;
    await _failSessionForTampering('앱 비정상 종료');
  }

  Future<void> _saveTimerState() async {
    if (_isTimerRunning) {
      _syncElapsedFromClock(rebuild: false);
    }

    final prefs = await SharedPreferences.getInstance();

    await prefs.setInt('remain_$_prefsKey', _remainingSeconds);
    await prefs.setInt('elapsed_$_prefsKey', _elapsedSeconds);
    await prefs.setInt('target_$_prefsKey', _targetMinutes);
    await prefs.setString(
      'last_time_$_prefsKey',
      DateTime.now().toIso8601String(),
    );
    await prefs.setBool(
      'running_$_prefsKey',
      _isTimerRunning && _studySegmentStartedAt != null,
    );
    if (_studySegmentStartedAt != null) {
      await prefs.setString(
        'segment_start_$_prefsKey',
        _studySegmentStartedAt!.toIso8601String(),
      );
      await prefs.setInt(
        'segment_base_$_prefsKey',
        _studySegmentBaseSeconds,
      );
    } else {
      await prefs.remove('segment_start_$_prefsKey');
      await prefs.setInt('segment_base_$_prefsKey', _elapsedSeconds);
    }
  }

  Future<void> _restoreTimerState() async {
    if (_isWaitingForArrival || !_isCalibrated) return;
    final prefs = await SharedPreferences.getInstance();
    _elapsedSeconds = prefs.getInt('elapsed_$_prefsKey') ?? _elapsedSeconds;
    _studySegmentBaseSeconds =
        prefs.getInt('segment_base_$_prefsKey') ?? _elapsedSeconds;

    final savedStart = prefs.getString('segment_start_$_prefsKey');
    final wasRunning = prefs.getBool('running_$_prefsKey') ?? false;

    if (wasRunning && savedStart != null) {
      _studySegmentStartedAt = DateTime.tryParse(savedStart);
      if (_studySegmentStartedAt != null) {
        _isTimerRunning = true;
        _syncElapsedFromClock();
        _startStudyTicker();
        unawaited(_showStudyNotification());
        return;
      }
    }

    _timeLeft = _formatTime(_elapsedSeconds);
  }

  // [추가된 함수] 포인트 업데이트 로직 (Firestore 트랜잭션)
  Future<void> _updateUserPoints(int amount) async {
    if (user == null) return;
    final userRef = FirebaseFirestore.instance
        .collection('users')
        .doc(user!.uid)
        .collection('user_profile')
        .doc('current');

    try {
      await FirebaseFirestore.instance.runTransaction((transaction) async {
        final snapshot = await transaction.get(userRef);

        int currentPoints = 0;
        if (snapshot.exists) {
          final data = snapshot.data();
          currentPoints = ((data?['point'] ?? data?['point'] ?? 0) as num).toInt();
        }

        final updatedPoints = currentPoints + amount;

        transaction.set(
          userRef,
          {
            'point': updatedPoints < 0 ? 0 : updatedPoints,
            'updated_at': FieldValue.serverTimestamp(),
          },
          SetOptions(merge: true),
        );
      });
    } catch (e) {
      debugPrint("포인트 변동 오류: $e");
    }
  }
  // [수정된 함수] 포기 사유 입력 다이얼로그
  // 포기 사유 입력 다이얼로그
  Future<String?> _showReasonInputDialog({required int penaltyPoints}) async {
    String reason = '';
    final dark = Theme.of(context).brightness == Brightness.dark;
    final ink = dark ? Colors.white : const Color(0xFF202124);
    final muted = dark ? Colors.white70 : const Color(0xFF84919C);
    return showDialog<String>(context: context, barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(builder: (ctx, update) => Dialog(
        backgroundColor: dark ? const Color(0xFF1E1E1E) : Colors.white,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        insetPadding: const EdgeInsets.symmetric(horizontal: 24),
        child: SingleChildScrollView(child: Padding(padding: const EdgeInsets.all(20),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text('학습을 포기할까요?', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: ink)),
            const SizedBox(height: 6),
            Text('$penaltyPoints P가 차감됩니다.', style: TextStyle(fontSize: 13, color: muted)),
            const SizedBox(height: 14),
            TextField(minLines: 2, maxLines: 3, maxLength: 500,
                onChanged: (v) => update(() => reason = v.trim()),
                style: TextStyle(fontSize: 14, color: ink),
                decoration: InputDecoration(hintText: '포기 사유를 입력해주세요.', counterText: '', filled: true,
                    fillColor: dark ? const Color(0xFF2A2A2A) : const Color(0xFFF4F6F8),
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none))),
            const SizedBox(height: 14),
            Row(children: [
              Expanded(child: TextButton(onPressed: () => Navigator.pop(ctx), child: Text('취소', style: TextStyle(color: muted)))),
              const SizedBox(width: 8),
              Expanded(child: FilledButton(onPressed: reason.isEmpty ? null : () => Navigator.pop(ctx, reason),
                  style: FilledButton.styleFrom(backgroundColor: const Color(0xFF35B7E6), foregroundColor: Colors.white,
                      minimumSize: const Size(0, 44), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12))),
                  child: const Text('포기하기'))),
            ]),
          ]),
        )),
      )),
    );
  }

  // GPS 스트림과 별도 현재 위치 재조회로 화면 거리 갱신을 유지한다.
  void _initLocationTracking() {
    if (!mounted || _isSessionFinished || _isForceExited || _locationTrackingStopped) return;
    if (!widget.freeStudy && (_targetLat == null || _targetLng == null)) return;
    if (_positionStream == null && _isAppInForeground) {
      final LocationSettings settings = Platform.isAndroid
          ? AndroidSettings(
        accuracy: LocationAccuracy.bestForNavigation,
        distanceFilter: 0,
        intervalDuration: const Duration(seconds: 2),
        foregroundNotificationConfig: _plainLocationStream ? null :
        const ForegroundNotificationConfig(
          notificationTitle: 'STAY 학습 진행 중',
          notificationText: '학습 장소 이탈을 확인합니다.',
          notificationChannelName: 'STAY 위치 감시',
          enableWakeLock: true,
          setOngoing: true,
        ),
      )
          : const LocationSettings(accuracy: LocationAccuracy.high, distanceFilter: 0);
      try {
        _positionStream = Geolocator.getPositionStream(locationSettings: settings).listen(
              (position) => unawaited(_processLocation(position)),
          onError: (Object error) {
            debugPrint('위치 스트림 오류: $error');
            _plainLocationStream = true;
            _scheduleLocationRetry();
          },
          onDone: _scheduleLocationRetry,
          cancelOnError: true,
        );
      } catch (e) {
        debugPrint('위치 스트림 시작 오류: $e');
        _plainLocationStream = true;
        _scheduleLocationRetry();
      }
    }
    _locationWatchdog ??= Timer.periodic(const Duration(seconds: 3), (_) {
      unawaited(_pollLocation());
    });
    unawaited(_pollLocation());
    // 서버 기록은 GPS 스트림과 분리해 네트워크 지연이 이탈 경보를 막지 않게 한다.
    if (_locationTimer?.isActive == true) return;
    _locationTimer = Timer.periodic(const Duration(seconds: 15), (timer) async {
      if (!mounted || _isSessionFinished || _isForceExited) { timer.cancel(); return; }
      if (_gpsCheckBusy) return;
      _gpsCheckBusy = true;
      try {
        await _checkSessionIntegrity();
        if (_isSessionFinished || !_isCalibrated || user == null || _sessionId == null) return;
        _syncElapsedFromClock(rebuild: false);
        await FirebaseFirestore.instance.collection('users').doc(user!.uid)
            .collection('study_sessions').doc(_sessionId).update({
          'heartbeat_at': FieldValue.serverTimestamp(),
          'study_minutes': _elapsedSeconds ~/ 60,
          'study_seconds': _elapsedSeconds,
          'departure_count': _departureCounter,
        }).timeout(const Duration(seconds: 8));
      } catch (e) {
        debugPrint('학습 기록 전송 지연: $e');
        if (widget.forceMode && _isAppInForeground) {
          await _failSessionForTampering('서버 연결 끊김 또는 응답 시간 초과');
        }
      } finally { _gpsCheckBusy = false; }
    });
  }

  Future<void> _processLocation(Position position) async {
    if (!mounted || _isSessionFinished || _locationTrackingStopped || _locationStreamBusy) return;
    _locationStreamBusy = true;
    try {
      await _checkLocationLogic(position);
    } catch (e) {
      debugPrint('위치 처리 오류: $e');
    } finally {
      _locationStreamBusy = false;
    }
  }

  Future<void> _pollLocation({bool force = false}) async {
    if (!mounted || !_isAppInForeground || _isSessionFinished ||
        _locationTrackingStopped || _locationPollBusy || _locationStreamBusy || _isInitializing) return;
    if (!widget.freeStudy && (_targetLat == null || _targetLng == null)) return;
    final last = _lastLocationUpdate;
    if (!force && last != null && DateTime.now().difference(last).inSeconds < 6) return;
    _locationPollBusy = true;
    try {
      final position = await Geolocator.getCurrentPosition(
        desiredAccuracy: LocationAccuracy.bestForNavigation,
        timeLimit: const Duration(seconds: 8),
      );
      await _processLocation(position);
    } catch (e) {
      debugPrint('GPS 현재 위치 재조회 실패: $e');
      if (mounted && !_isSessionFinished && !_locationTrackingStopped &&
          (_lastLocationUpdate == null || DateTime.now().difference(_lastLocationUpdate!).inSeconds >= 12)) {
        setState(() => _locationUnavailable = true);
      }
    } finally {
      _locationPollBusy = false;
    }
  }

  void _scheduleLocationRetry() {
    final old = _positionStream;
    _positionStream = null;
    old?.cancel();
    if (!mounted || _isSessionFinished || _isForceExited || _locationTrackingStopped) return;
    _locationRetryTimer?.cancel();
    _locationRetryTimer = Timer(const Duration(seconds: 3), () {
      if (mounted && !_isSessionFinished && _isAppInForeground && !_locationTrackingStopped) {
        _initLocationTracking();
        unawaited(_pollLocation(force: true));
      }
    });
  }

  Future<void> _notifyDeparture() async {
    if (_departureNotificationSent || _isSessionFinished) return;
    _departureNotificationSent = true;
    try {
      await _notifications.show(9998, 'STAY 위치 이탈 경고',
          '학습 장소에서 100m 이상 벗어났습니다. 앱으로 돌아와 주세요.',
          const NotificationDetails(android: AndroidNotificationDetails(
            'stay_departure_alarm_v2', '학습 장소 이탈 경고',
            channelDescription: '학습 장소 이탈 시 알림',
            importance: Importance.max, priority: Priority.high,
            playSound: true, enableVibration: true,
            category: AndroidNotificationCategory.alarm,
          )));
    } catch (e) { debugPrint('이탈 알림 오류: $e'); }
  }

  // 1. 포인트 체크 후 액션 수행 (미루기/포기 통합 로직)
  Future<bool> _payWithTopUp(int cost) async {
    if (user == null) return false;
    final ref = FirebaseFirestore.instance.collection('users').doc(user!.uid).collection('user_profile').doc('current');
    try {
      while (mounted && !_isSessionFinished) {
        final paid = await FirebaseFirestore.instance.runTransaction<bool>((tx) async {
          final snap = await tx.get(ref);
          final balance = int.tryParse(snap.data()?['point']?.toString() ?? '') ?? 0;
          if (balance < cost) return false;
          tx.set(ref, {'point': balance - cost}, SetOptions(merge: true));
          return true;
        });
        if (paid) return true;
        if (!mounted) return false;
        final consent = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(
          title: const Text('포인트 부족'),
          content: Text('$cost P가 필요합니다. 광고 1회 완료 시 100P를 충전합니다.'),
          actions: [TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('취소')),
            TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('광고 보기 (+100P)'))],
        ));
        if (consent != true || !mounted) return false;
        if (!await _watchRewardedAd()) { _showSnack('광고를 완료하지 못했습니다.'); return false; }
        await ref.set({'point': FieldValue.increment(100)}, SetOptions(merge: true));
      }
    } catch (e) { if (mounted) _showSnack('포인트 처리 실패: $e'); }
    return false;
  }

  Future<void> _checkPointsAndExecute(int requiredPoints, Function onSuccess) async {
    if (await _payWithTopUp(requiredPoints) && mounted) await onSuccess();
  }


// 중도 해제 버튼을 눌렀을 때 실행되는 함수
  Future<void> _onCancelBeforeStart() async {
    if (_isSessionFinished || _isPausedByAction || !mounted) return;
    if (widget.freeStudy && !_isCalibrated) {
      _isSessionFinished = true;
      _forceCleanupAll();
      if (mounted) Navigator.of(context).pop(false);
      return;
    }
    await _giveUpFromLocation();
  }

  // 포기 사유, 차감 및 실패 기록을 하나의 트랜잭션으로 처리한다.
  Future<void> _giveUpFromLocation() async {
    if (!mounted || _isSessionFinished || _isPausedByAction ||
        user == null || _sessionId == null) return;
    final pageRoute = ModalRoute.of(context);
    final wasAlarm = _isAlarmRunning;
    final wasRunning = _isTimerRunning;
    setState(() => _isPausedByAction = true);
    _pauseStudyTimer();
    _stopAlarm();
    bool finished = false;
    try {
      final reason = await _showReasonInputDialog(penaltyPoints: 200);
      if (!mounted || _isSessionFinished || reason == null || reason.trim().isEmpty) return;
      final account = FirebaseFirestore.instance.collection('users').doc(user!.uid);
      final profile = account.collection('user_profile').doc('current');
      final session = account.collection('study_sessions').doc(_sessionId!);
      final schedule = account.collection('schedules').doc(_sessionId!);
      final now = DateTime.now();
      final beforeArrival = !_isCalibrated;
      while (mounted && !_isSessionFinished) {
        final paid = await FirebaseFirestore.instance.runTransaction<bool>((tx) async {
          final existing = await tx.get(session);
          final balanceDoc = await tx.get(profile);
          final scheduleDoc = await tx.get(schedule);
          if (existing.data()?['location_give_up_paid'] == true) return true;
          final data = balanceDoc.data();
          final balance = int.tryParse((data?['point'] ?? data?['points'] ?? 0).toString()) ?? 0;
          if (balance < 200) return false;
          tx.set(profile, {'point': balance - 200, 'points': balance - 200,
            'updated_at': FieldValue.serverTimestamp()}, SetOptions(merge: true));
          tx.set(session, {
            'schedule_id': _sessionId, 'date': dateKey, 'subject': _activeTitle,
            'place_name': widget.placeName ?? '',
            'start_time': (_sessionStartTime ?? now.subtract(Duration(seconds: _elapsedSeconds))).toIso8601String(),
            'end_time': now.toIso8601String(), 'stop_time': now.toIso8601String(),
            'study_seconds': _elapsedSeconds, 'study_minutes': _elapsedSeconds ~/ 60,
            'departure_count': _departureCounter, 'arrival_verified': !beforeArrival,
            'is_success': false, 'is_failed': true, 'give_up_reason': reason.trim(),
            'end_reason': beforeArrival ? '시작 전 포기' : '위치 이탈 포기',
            'location_give_up_paid': true, 'penalty_points': 200,
            'heartbeat_at': FieldValue.serverTimestamp(),
            'created_at': FieldValue.serverTimestamp(),
          }, SetOptions(merge: true));
          if (scheduleDoc.exists) {
            tx.set(schedule, {'status': 'failed', 'is_failed': true,
              'timer_started': true, 'give_up_reason': reason.trim(),
              'updated_at': FieldValue.serverTimestamp()}, SetOptions(merge: true));
          }
          return true;
        });
        if (paid) {
          finished = true;
          _isSessionFinished = true;
          final warning = _locationWarningRoute;
          _locationWarningRoute = null;
          _forceCleanupAll();
          if (warning != null && warning.isActive) warning.navigator?.removeRoute(warning);
          if (mounted && pageRoute != null && pageRoute.isActive) {
            pageRoute.navigator?.removeRoute(pageRoute, false);
          }
          return;
        }
        if (!mounted) return;
        final consent = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(
          title: const Text('포인트 부족'),
          content: const Text('200P가 필요합니다. 광고 1회 완료 시 100P가 충전됩니다.'),
          actions: [TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('취소')),
            TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('광고 보기 (+100P)'))],
        ));
        if (consent != true || !mounted) return;
        if (!await _watchRewardedAd()) { if (mounted) _showSnack('광고를 완료하지 못했습니다.'); return; }
        await FirebaseFirestore.instance.runTransaction((tx) async {
          final snap = await tx.get(profile);
          final data = snap.data();
          final balance = int.tryParse((data?['point'] ?? data?['points'] ?? 0).toString()) ?? 0;
          tx.set(profile, {'point': balance + 100, 'points': balance + 100}, SetOptions(merge: true));
        });
      }
    } catch (e) {
      if (mounted) _showSnack('학습 포기 처리 실패. 다시 시도해 주세요.');
      debugPrint('위치 포기 처리 오류: $e');
    } finally {
      if (!finished && mounted && !_isSessionFinished) {
        setState(() => _isPausedByAction = false);
        if (wasAlarm) _startAlarm();
        else if (wasRunning) _startStudyTimer();
        unawaited(_pollLocation(force: true));
      }
    }
  }

  Future<void> _checkLocationLogic(Position position) async {
    if (!mounted || _isForceExited || _isSessionFinished || _locationTrackingStopped) return;
    if (!position.latitude.isFinite || !position.longitude.isFinite ||
        position.latitude.abs() > 90 || position.longitude.abs() > 180 ||
        DateTime.now().difference(position.timestamp).inSeconds > 30) {
      if (_lastLocationUpdate == null || DateTime.now().difference(_lastLocationUpdate!).inSeconds >= 12) {
        setState(() => _locationUnavailable = true);
      }
      return;
    }
    final previous = _lastPosition;
    if (previous != null && position.timestamp.isBefore(previous.timestamp)) return;
    _lastPosition = position;
    if (widget.freeStudy && !_isCalibrated) { _targetLat = position.latitude; _targetLng = position.longitude; }
    if (_targetLat == null || _targetLng == null) return;
    // 최초 도착 지점이 아닌 지정된 학습 장소를 계속 기준으로 사용한다.
    // 자유 학습의 경우 최초 GPS 위치가 _targetLat/_targetLng에 저장된다.
    final distance = Geolocator.distanceBetween(
        _targetLat!, _targetLng!,
        position.latitude, position.longitude);
    setState(() {
      _movementDistance = distance;
      _lastLocationUpdate = position.timestamp;
      _locationUnavailable = false;
      _isInitializing = false;
    });
    // 광고/포인트 처리 중에도 거리는 표시하되 기존 경고·결제 상태는 건드리지 않는다.
    if (_isPausedByAction) return;

    // 미루기 중에도 GPS를 계속 확인한다. 100m 이내이면 아래의
    // 도착/복귀 로직이 즉시 스톱워치를 시작한다.
    // 10분이 지났고 여전히 밖이면 기존 위치 이탈 경고를 다시 표시한다.
    if (_isSnoozing && distance > _allowedRadius &&
        _snoozeDeadline != null &&
        !DateTime.now().isBefore(_snoozeDeadline!)) {
      _snoozeTimer?.cancel();
      _snoozeTimer = null;
      _snoozeDeadline = null;
      setState(() {
        _isSnoozing = false;
        _snoozeRemainingSeconds = 0;
      });
      _outOfRangeStartedAt = DateTime.now().subtract(
        const Duration(seconds: _locationAlarmDelaySeconds),
      );
    }
    if (!_isCalibrated) {
      if (distance <= _allowedRadius) {
        await _startArrivalAndTimer(position);
      } else {
        _isWaitingForArrival = true;
        _pauseStudyTimer();
        if (!_isSnoozing) _startAlarmAndDialog();
      }
      return;
    }
    if (distance <= _allowedRadius) {
      if (_isAlarmRunning || _isSnoozing || !_isTimerRunning || _isDepartureDialogShowing) {
        _handleReturnToArea();
      } else {
        _outOfRangeStartedAt = null;
        _outStartTime = null;
        _outOfRangeSeconds = 0;
      }
      return;
    }
    _outOfRangeStartedAt ??= DateTime.now();
    _outOfRangeSeconds = DateTime.now().difference(_outOfRangeStartedAt!).inSeconds;
    if (_outOfRangeSeconds >= _locationAlarmDelaySeconds && !_isSnoozing) {
      if (!_isAlarmRunning) _departureCounter++;
      _startAlarmAndDialog();
    }
  }

  Future<bool> _onWillPop() async {
    if (widget.forceMode &&
        !_isSessionFinished &&
        !_isWaitingForArrival) {
      return false;
    }

    return true;
  }


  Future<void> _saveSessionResult(bool isFailed, String reason) async {
    _syncElapsedFromClock(rebuild: false);
    final uid = user?.uid ?? FirebaseAuth.instance.currentUser?.uid;
    if (uid == null || _sessionId == null) return;

    final sessionRef = FirebaseFirestore.instance
        .collection('users')
        .doc(uid)
        .collection('study_sessions')
        .doc(_sessionId);

    final now = DateTime.now();
    final actualMinutes = _elapsedSeconds ~/ 60;

    // 시작 시간이 없으면 현재 시간 기준 시작 혹은 계산된 시간으로 대체
    final startTimeStr = _sessionStartTime?.toIso8601String() ??
        now.subtract(Duration(seconds: _elapsedSeconds)).toIso8601String();
    final endTimeStr = now.toIso8601String();

    await sessionRef.set({
      'schedule_id': _sessionId,                     // 연결된 일정 ID
      'date': dateKey,                               // yyyy-MM-dd
      'subject': _activeTitle,                       // 공부 과목
      'place_name': widget.placeName ?? '',          // 공부 장소명
      'place_address': '',                           // 장소 주소 (기본값 설정)
      'start_time': startTimeStr,                    // 시작 시간
      'end_time': endTimeStr,                        // 종료 시간
      'study_minutes': actualMinutes,                // 실제 공부시간 (분 단위)
      'gps_lat': _calibratedLat,                     // 실제 GPS 위도
      'gps_lng': _calibratedLng,                     // 실제 GPS 경도
      'distance_from_home': _movementDistance.toInt(), // 집/기준점과의 거리
      'departure_count': _departureCounter,          // 자리 이탈 횟수
      'arrival_verified': _isCalibrated,             // 도착 여부
      'is_success': !isFailed,
      'study_seconds': _elapsedSeconds,
      'heartbeat_at': FieldValue.serverTimestamp(),                       // 성공 여부
      'is_failed': isFailed,                         // 실패 여부
      'stop_time': isFailed ? endTimeStr : null,     // 중단 시간
      'give_up_reason': isFailed ? reason : '',      // 포기/실패 이유
      'created_at': FieldValue.serverTimestamp(),
    }, SetOptions(merge: true));
  }

  void _evaluateCachedSchedules() async {
    if (!mounted) return;
    if (_isTimerOpen || _isNavigating) return;
    if (_cachedSchedules.isEmpty) return;

    final now = DateTime.now();
    final todayStr = DateFormat('yyyy-MM-dd').format(now);

    for (final data in _cachedSchedules) {
      final String docId =
          data['doc_id']?.toString() ??
              data['id']?.toString() ??
              data['event_id']?.toString() ??
              data['eventId']?.toString() ??
              '';

      if (docId.isEmpty) continue;
      if (_triggeredSchedules.contains(docId)) continue;

      final String status =
          data['status']?.toString() ?? '';

      if (status == 'completed' ||
          status == 'cancelled' ||
          status == 'deleted') {
        continue;
      }

      if (data['isFinished'] == true ||
          data['is_finished'] == true) {
        continue;
      }

      double? lat =
          (data['lat'] as num?)?.toDouble() ??
              (data['latitude'] as num?)?.toDouble() ??
              (data['gps_lat'] as num?)?.toDouble() ??
              (data['place_lat'] as num?)?.toDouble() ??
              (data['location_lat'] as num?)?.toDouble();

      double? lng =
          (data['lng'] as num?)?.toDouble() ??
              (data['longitude'] as num?)?.toDouble() ??
              (data['gps_lng'] as num?)?.toDouble() ??
              (data['place_lng'] as num?)?.toDouble() ??
              (data['location_lng'] as num?)?.toDouble();

      final dynamic placeData = data['place'];

      if ((lat == null || lng == null) && placeData is Map) {
        lat ??=
            (placeData['lat'] as num?)?.toDouble() ??
                (placeData['latitude'] as num?)?.toDouble() ??
                (placeData['gps_lat'] as num?)?.toDouble();

        lng ??=
            (placeData['lng'] as num?)?.toDouble() ??
                (placeData['longitude'] as num?)?.toDouble() ??
                (placeData['gps_lng'] as num?)?.toDouble();
      }

      if (lat == null || lng == null) {
        try {
          final scheduleDoc = await FirebaseFirestore.instance
              .collection('users')
              .doc(user?.uid)
              .collection('study_schedules')
              .doc(docId)
              .get();

          if (scheduleDoc.exists) {
            final scheduleData = scheduleDoc.data() ?? {};

            lat ??=
                (scheduleData['lat'] as num?)?.toDouble() ??
                    (scheduleData['latitude'] as num?)?.toDouble() ??
                    (scheduleData['gps_lat'] as num?)?.toDouble() ??
                    (scheduleData['place_lat'] as num?)?.toDouble() ??
                    (scheduleData['location_lat'] as num?)?.toDouble();

            lng ??=
                (scheduleData['lng'] as num?)?.toDouble() ??
                    (scheduleData['longitude'] as num?)?.toDouble() ??
                    (scheduleData['gps_lng'] as num?)?.toDouble() ??
                    (scheduleData['place_lng'] as num?)?.toDouble() ??
                    (scheduleData['location_lng'] as num?)?.toDouble();

            final dynamic firestorePlace =
            scheduleData['place'];

            if ((lat == null || lng == null) &&
                firestorePlace is Map) {
              lat ??=
                  (firestorePlace['lat'] as num?)?.toDouble() ??
                      (firestorePlace['latitude'] as num?)?.toDouble() ??
                      (firestorePlace['gps_lat'] as num?)?.toDouble();

              lng ??=
                  (firestorePlace['lng'] as num?)?.toDouble() ??
                      (firestorePlace['longitude'] as num?)?.toDouble() ??
                      (firestorePlace['gps_lng'] as num?)?.toDouble();
            }
          }
        } catch (e) {
          debugPrint('일정 장소 좌표 조회 오류: $e');
        }
      }

      if (lat == null ||
          lng == null ||
          !lat.isFinite ||
          !lng.isFinite ||
          (lat == 0.0 && lng == 0.0)) {
        debugPrint('❌ 일정 장소 좌표 없음: docId=$docId');
        continue;
      }

      final bool isForceMode =
          data['force'] == true ||
              data['is_force_mode'] == true ||
              data['forceMode'] == true;

      String dateStr =
          data['date_str']?.toString() ??
              data['dateStr']?.toString() ??
              '';

      DateTime? dbStartDateTime;
      DateTime? dbEndDateTime;

      final dynamic rawStartDate =
          data['start_datetime'] ??
              data['startDateTime'];

      final dynamic rawEndDate =
          data['end_datetime'] ??
              data['endDateTime'];

      if (rawStartDate is Timestamp) {
        dbStartDateTime = rawStartDate.toDate();
      } else if (rawStartDate is DateTime) {
        dbStartDateTime = rawStartDate;
      }

      if (rawEndDate is Timestamp) {
        dbEndDateTime = rawEndDate.toDate();
      } else if (rawEndDate is DateTime) {
        dbEndDateTime = rawEndDate;
      }

      if (dateStr.isEmpty && dbStartDateTime != null) {
        dateStr =
            DateFormat('yyyy-MM-dd').format(dbStartDateTime);
      }

      if (dateStr.isNotEmpty &&
          dateStr != todayStr) {
        continue;
      }

      DateTime? startDT = dbStartDateTime;
      DateTime? endDT = dbEndDateTime;

      if (startDT == null) {
        final String startTimeStr =
            data['start_time']?.toString() ??
                data['startTime']?.toString() ??
                data['starttime']?.toString() ??
                '';

        if (startTimeStr.isEmpty) continue;

        try {
          startDT = DateTime.parse(
            '$todayStr ${_normalizeTime(startTimeStr)}',
          );
        } catch (_) {
          continue;
        }
      }

      if (endDT == null) {
        final String endTimeStr =
            data['end_time']?.toString() ??
                data['endTime']?.toString() ??
                data['endtime']?.toString() ??
                '';

        if (endTimeStr.isNotEmpty) {
          try {
            endDT = DateTime.parse(
              '$todayStr ${_normalizeTime(endTimeStr)}',
            );
          } catch (_) {}
        }
      }

      final diffSec =
          now.difference(startDT).inSeconds;

      if (diffSec < -5) continue;

      if (endDT != null && !endDT.isAfter(now)) {
        _triggeredSchedules.add(docId);
        continue;
      }

      int duration = 0;

      if (endDT != null) {
        duration =
            endDT.difference(startDT).inMinutes;
      }

      if (duration <= 0) {
        duration = _parseDurationMinutes(
          data['duration_minutes'] ??
              data['durationMinutes'] ??
              data['target_minutes'] ??
              data['targetMinutes'] ??
              data['duration'],
        );
      }

      if (duration <= 0) continue;

      int remainingSeconds;

      if (endDT != null) {
        remainingSeconds =
            endDT.difference(now).inSeconds;
      } else {
        remainingSeconds = duration * 60;
      }

      if (remainingSeconds <= 0) {
        _triggeredSchedules.add(docId);
        continue;
      }

      final String title =
          data['title']?.toString() ??
              data['subject']?.toString() ??
              '집중 세션';

      final String placeName =
          data['place_name']?.toString() ??
              data['placeName']?.toString() ??
              (data['place'] is String
                  ? data['place'].toString()
                  : '') ??
              '';

      _triggeredSchedules.add(docId);

      setState(() {
        _isNavigating = true;
        _isTimerOpen = true;
      });

      await Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => TimerPage(
            sessionId: docId,
            initialLat: lat,
            initialLng: lng,
            durationMinutes:
            (remainingSeconds ~/ 60)
                .clamp(1, 999999),
            durationMinutesFromSchedule: duration,
            startTime: startDT,
            endTime: endDT,
            title: title,
            placeName: placeName,
            forceMode: isForceMode,
            autoStarted: true,
          ),
        ),
      );

      if (!mounted) return;

      setState(() {
        _isTimerOpen = false;
        _isNavigating = false;
      });

      break;
    }
  }

  String _normalizeTime(String input) {
    // "9:5" → "09:05"
    final parts = input.split(':');
    if (parts.length != 2) return input;

    final hour = int.tryParse(parts[0]) ?? 0;
    final minute = int.tryParse(parts[1]) ?? 0;

    final hh = hour.toString().padLeft(2, '0');
    final mm = minute.toString().padLeft(2, '0');

    return '$hh:$mm';
  }

  int _parseDurationMinutes(dynamic value) {
    if (value == null) return 0;
    if (value is int) return value;
    if (value is String) {
      return int.tryParse(value) ?? 0;
    }
    return 0;
  }


  Future<void> _enterCameraMode() async {
    if (!mounted || _isSessionFinished || _isNavigating || !_isTimerRunning ||
        !_isCalibrated || _isSnoozing || _isAlarmRunning || _isPausedByAction || user == null) return;
    _isNavigating = true;
    const blue = Color(0xFF38BDF8);
    final selected = await showDialog<bool>(context: context, barrierDismissible: false,
        builder: (ctx) => Dialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(28)),
          child: Padding(padding: const EdgeInsets.all(24), child: Column(
            mainAxisSize: MainAxisSize.min, children: [
            Container(width: 72, height: 72, decoration: BoxDecoration(color: blue.withOpacity(.12), borderRadius: BorderRadius.circular(24)), child: const Icon(Icons.videocam_rounded, color: blue, size: 36)),
            const SizedBox(height: 18),
            const Text('강제 모드 시작', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
            const SizedBox(height: 8),
            const Text('지금까지의 학습 시간을 그대로 이어갑니다.', textAlign: TextAlign.center),
            const SizedBox(height: 20),
            Container(width: double.infinity, padding: const EdgeInsets.all(16), decoration: BoxDecoration(color: blue.withOpacity(.08), borderRadius: BorderRadius.circular(16)), child: const Column(children: [
              ListTile(dense: true, leading: Icon(Icons.timer_outlined, color: blue), title: Text('강제 모드 최소 1시간 학습')),
              ListTile(dense: true, leading: Icon(Icons.lock_outline, color: blue), title: Text('일반 모드 복귀 불가')),
              ListTile(dense: true, leading: Icon(Icons.warning_amber_rounded, color: blue), title: Text('1시간 미만 종료 시 500P 차감')),
            ])),
            const SizedBox(height: 20),
            SizedBox(width: double.infinity, height: 52, child: FilledButton(onPressed: () => Navigator.pop(ctx, true), style: FilledButton.styleFrom(backgroundColor: blue, foregroundColor: Colors.white, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16))), child: const Text('강제 모드 시작', style: TextStyle(fontWeight: FontWeight.bold)))),
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('취소')),
          ],
          )),
        ));
    if (!mounted) return;
    if (selected != true || _isSessionFinished || !_isTimerRunning || _isAlarmRunning || _isPausedByAction || _movementDistance > _allowedRadius) {
      _isNavigating = false; return;
    }
    _isSessionFinished = true;
    _forceCleanupAll();
    final result = await Navigator.of(context).push<bool>(MaterialPageRoute<bool>(builder: (_) => CameraTimerPage(
      sessionId: _sessionId, initialLat: _calibratedLat, initialLng: _calibratedLng,
      durationMinutes: 0, title: _activeTitle, forceMode: true,
      priorStudySeconds: _elapsedSeconds, priorDepartures: _departureCounter,
      priorStartedAt: _sessionStartTime, preserveBaseline: true,
    )));
    if (mounted) Navigator.of(context).pop(result == true);
  }

  void _syncElapsedFromClock({bool rebuild = true}) {
    if (!_isTimerRunning || _studySegmentStartedAt == null) return;

    final int updatedSeconds = _studySegmentBaseSeconds +
        DateTime.now().difference(_studySegmentStartedAt!).inSeconds;
    if (updatedSeconds <= _elapsedSeconds) return;

    _elapsedSeconds = updatedSeconds;
    _timeLeft = _formatTime(_elapsedSeconds);
    _progress = (_elapsedSeconds % 3600) / 3600;

    if (rebuild && mounted) {
      setState(() {});
    }
  }

  void _startStudyTicker() {
    _mainTimer?.cancel();
    _mainTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted ||
          !_isTimerRunning ||
          _isSessionFinished ||
          _isPausedByAction ||
          _isSnoozing) {
        timer.cancel();
        return;
      }
      _syncElapsedFromClock();
    });
  }

  void _startStudyTimer() {
    if (!mounted ||
        _isSessionFinished ||
        _isTimerRunning ||
        _isWaitingForArrival ||
        !_isCalibrated ||
        _isSnoozing ||
        _isPausedByAction) {
      return;
    }

    _mainTimer?.cancel();
    _sessionStartTime ??= DateTime.now();
    _studySegmentBaseSeconds = _elapsedSeconds;
    _studySegmentStartedAt = DateTime.now();

    setState(() => _isTimerRunning = true);
    unawaited(_showStudyNotification());
    if (_isAppInForeground || widget.forceMode) _startStudyTicker();
    unawaited(_saveTimerState());
  }

  void _startAlarm() {
    if (_isSessionFinished ||
        _isPausedByAction) {
      return;
    }

    _isAlarmRunning = true;

    if (!_isAlarmPlaying) {
      _isAlarmPlaying = true;

      try {
        FlutterRingtonePlayer().playAlarm(
          asAlarm: true,
          looping: false,
          volume: 1.0,
        );
      } catch (e) {
        debugPrint(
          '알람 재생 오류: $e',
        );
      }
    }

    _alarmLoopTimer ??= Timer.periodic(
      const Duration(seconds: 30),
          (timer) {
        if (_isSessionFinished ||
            !_isAlarmRunning ||
            !_isAlarmPlaying ||
            _isPausedByAction) {
          timer.cancel();
          _alarmLoopTimer = null;
          return;
        }

        try {
          FlutterRingtonePlayer().playAlarm(
            asAlarm: true,
            looping: false,
            volume: 1.0,
          );
        } catch (e) {
          debugPrint(
            '반복 알람 재생 오류: $e',
          );
        }
      },
    );

    if (mounted) {
      setState(() {
        _isAlarmRunning = true;
        _isAlarmPlaying = true;
      });
    }
  }


  void _showPointActionDialog() {
    if (!mounted || _isDepartureDialogShowing || _isSessionFinished ||
        _isSnoozing || _isNavigatingToArrival || _isPausedByAction) return;
    _isDepartureDialogShowing = true;
    final waiting = _isWaitingForArrival;
    showDialog<void>(context: context, barrierDismissible: false,
      barrierColor: Colors.black.withOpacity(0.48), builder: (ctx) {
        _locationWarningRoute = ModalRoute.of(ctx);
        final dark = Theme.of(ctx).brightness == Brightness.dark;
        final ink = dark ? Colors.white : const Color(0xFF202124);
        final muted = dark ? Colors.white70 : const Color(0xFF84919C);
        const blue = Color(0xFF35B7E6);
        return PopScope(canPop: false, child: Dialog(
          backgroundColor: dark ? const Color(0xFF1E1E1E) : Colors.white,
          surfaceTintColor: Colors.transparent,
          insetPadding: const EdgeInsets.symmetric(horizontal: 24),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
          child: Padding(padding: const EdgeInsets.all(20), child: Column(
            mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            const Icon(Icons.location_on_outlined, color: blue, size: 30),
            const SizedBox(height: 10),
            Text(waiting ? '지정 장소에 도착해주세요' : '학습 장소로 돌아와 주세요',
                textAlign: TextAlign.center, style: TextStyle(color: ink, fontSize: 18, fontWeight: FontWeight.w700)),
            const SizedBox(height: 6),
            Text(widget.placeName?.trim().isNotEmpty == true ? widget.placeName!.trim() : '지정된 학습 장소',
                textAlign: TextAlign.center, style: TextStyle(color: muted, fontSize: 13)),
            const SizedBox(height: 10),
            Text(waiting ? '100m 이내 도착 시 학습이 시작됩니다.' : '100m 이내 복귀 시 학습이 이어집니다.',
                textAlign: TextAlign.center, style: TextStyle(color: muted, fontSize: 12)),
            const SizedBox(height: 20),
            FilledButton(onPressed: () async {
              if (_isSessionFinished || _isPausedByAction) return;
              setState(() => _isPausedByAction = true);
              _stopAlarm();
              bool paid = false;
              try { paid = await _payWithTopUp(50); }
              finally { if (mounted) setState(() => _isPausedByAction = false); }
              if (!mounted || _isSessionFinished) return;
              if (!paid) { _startAlarm(); return; }
              if (ctx.mounted && ModalRoute.of(ctx)?.isCurrent == true) {
                final route = ModalRoute.of(ctx);
                if (route != null && route.isActive) route.navigator?.removeRoute(route);
              }
              await _startMiniTimer();
            }, style: FilledButton.styleFrom(backgroundColor: blue, foregroundColor: Colors.white,
                minimumSize: const Size(0, 46), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12))),
                child: const Text('10분 미루기 (-50P)')),
            const SizedBox(height: 6),
            TextButton(onPressed: _giveUpFromLocation,
                child: const Text('학습 포기하기 (-200P)', style: TextStyle(color: Colors.redAccent))),
          ],
          )),
        ));
      },
    ).then((_) {
      _isDepartureDialogShowing = false;
      _locationWarningRoute = null;
    });
  }

  Future<void> _startMiniTimer() async {
    if (!mounted || _isSessionFinished) return;
    _snoozeTimer?.cancel();
    _pauseStudyTimer();
    _stopAlarm();

    _outOfRangeStartedAt = null;
    _outStartTime = null;
    _outOfRangeSeconds = 0;
    _snoozeDeadline = DateTime.now().add(const Duration(minutes: 10));

    setState(() {
      _isPausedByAction = false;
      _isSnoozing = true;
      _snoozeRemainingSeconds = 600;
      _isTimerRunning = false;
    });

    // 미루기 화면에서도 기존 위치 스트림/재조회가 계속 작동한다.
    // 앱이 일시 정지되어도 실제 종료 시각을 기준으로 남은 시간을 계산한다.
    _snoozeTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted || _isSessionFinished || !_isSnoozing) {
        timer.cancel();
        if (identical(_snoozeTimer, timer)) _snoozeTimer = null;
        return;
      }
      _refreshSnoozeClock();
    });
    _initLocationTracking();
    unawaited(_pollLocation(force: true));
  }

  void _refreshSnoozeClock() {
    final deadline = _snoozeDeadline;
    if (!mounted || _isSessionFinished || !_isSnoozing || deadline == null) return;
    final remainingMs = deadline.difference(DateTime.now()).inMilliseconds;
    final remaining = remainingMs <= 0 ? 0 : (remainingMs + 999) ~/ 1000;
    if (_snoozeRemainingSeconds != remaining) {
      setState(() => _snoozeRemainingSeconds = remaining);
    }
    if (remaining == 0 && !_isPausedByAction) {
      // 위치 확인 전에는 공부 시간을 재개하지 않는다.
      // 다음 유효 GPS 좌표에서 복귀 또는 이탈 경고를 결정한다.
      unawaited(_pollLocation(force: true));
    }
  }

  void _handleReturnToArea() {
    if (!mounted || _isSessionFinished) return;
    _stopAlarm();
    _outOfRangeStartedAt = null;
    _outStartTime = null;
    _outOfRangeSeconds = 0;
    final route = _locationWarningRoute;
    _locationWarningRoute = null;
    if (route != null && route.isActive) route.navigator?.removeRoute(route);
    _isDepartureDialogShowing = false;
    _isLocationDialogShowing = false;
    _isNavigatingToArrival = false;
    _snoozeTimer?.cancel();
    _snoozeTimer = null;
    _snoozeDeadline = null;
    setState(() {
      _isWaitingForArrival = false;
      _isSnoozing = false;
      _snoozeRemainingSeconds = 0;
      _isPausedByAction = false;
    });
    _startStudyTimer();
  }

  void _startAlarmAndDialog() {
    if (_isSessionFinished ||
        _isPausedByAction ||
        _isDepartureDialogShowing ||
        _isNavigatingToArrival) {
      return;
    }

    if (_isWaitingForArrival ||
        (_isCalibrated &&
            _outOfRangeStartedAt != null)) {
      _pauseStudyTimer();
    }

    _startAlarm();
    unawaited(_notifyDeparture());

    if (mounted && _isAppInForeground &&
        !_isDepartureDialogShowing &&
        !_isSessionFinished) {
      _showPointActionDialog();
    }
  }


// 5. 보상형 광고 로직 (반환 타입 수정 완료)
  Future<bool> _watchRewardedAd() async {
    final completer = Completer<bool>();

    if (_rewardedAd == null) {
      RewardedAd.load(
        adUnitId: 'ca-app-pub-3940256099942544/5224354917',
        request: const AdRequest(),
        rewardedAdLoadCallback: RewardedAdLoadCallback(
          onAdLoaded: (ad) {
            _rewardedAd = ad;
            _showAdInternal(completer);
          },
          onAdFailedToLoad: (error) {
            completer.complete(false);
          },
        ),
      );
    } else {
      _showAdInternal(completer);
    }

    return completer.future;
  }// 기존 _stopAlarm 함수 전체 삭제 후 교체

  void _showAdInternal(Completer<bool> completer) {
    bool earned = false;
    _rewardedAd!.fullScreenContentCallback = FullScreenContentCallback(
      onAdDismissedFullScreenContent: (ad) {
        ad.dispose();
        _rewardedAd = null;
        _loadRewardedAd();
        if (!completer.isCompleted) completer.complete(earned);
      },
      onAdFailedToShowFullScreenContent: (ad, err) {
        ad.dispose();
        _rewardedAd = null;
        _loadRewardedAd();
        if (!completer.isCompleted) completer.complete(false);
      },
    );

    _rewardedAd!.show(
      onUserEarnedReward: (ad, reward) {
        earned = true;
      },
    );
  }

  void _stopAlarm() {
    _departureNotificationSent = false;
    _isAlarmRunning = false;
    _isAlarmPlaying = false;
    _notifications.cancel(9998).catchError((Object e) { debugPrint('$e'); });

    _alarmLoopTimer?.cancel();
    _alarmLoopTimer = null;

    _alarmRepeatTimer?.cancel();
    _alarmRepeatTimer = null;

    try {
      FlutterRingtonePlayer().stop();
    } catch (e) {
      debugPrint(
        '알람 중지 오류: $e',
      );
    }


  }
  void _pauseStudyTimer() {
    _syncElapsedFromClock(rebuild: false);

    _mainTimer?.cancel();
    _mainTimer = null;

    _isTimerRunning = false;
    _studySegmentStartedAt = null;
    _studySegmentBaseSeconds = _elapsedSeconds;

    _cancelTimerNotification();
    unawaited(_saveTimerState());
  }

  Timer? _alarmLoopTimer;

  void _showNeedPointDialog({
    required int requiredPoint,
    required Function onAction,
  }) {
    final bool isDarkMode =
        Theme.of(context).brightness == Brightness.dark;

    final Color dialogBackground =
    isDarkMode
        ? const Color(0xFF1E1E1E)
        : Colors.white;

    final Color titleColor =
    isDarkMode
        ? Colors.white
        : Colors.black87;

    final Color contentColor =
    isDarkMode
        ? Colors.white70
        : Colors.grey.shade700;

    final Color cancelColor =
    isDarkMode
        ? Colors.white70
        : Colors.grey.shade600;

    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        backgroundColor: dialogBackground,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(24.0),
        ),
        titlePadding: const EdgeInsets.fromLTRB(24, 24, 24, 0),
        contentPadding: const EdgeInsets.fromLTRB(24, 16, 24, 16),
        actionsPadding: const EdgeInsets.fromLTRB(20, 0, 20, 20),

        title: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: Colors.amber.withOpacity(0.1),
                shape: BoxShape.circle,
              ),
              child: const Icon(
                Icons.monetization_on_rounded,
                color: Colors.amber,
                size: 26,
              ),
            ),

            const SizedBox(width: 12),

            Text(
              "포인트 부족",
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.bold,
                color: titleColor,
              ),
            ),
          ],
        ),

        content: Text(
          "해당 기능을 수행하기 위한 포인트가 부족합니다.\n"
              "광고를 시청하고 포인트를 충전하시겠습니까?",
          style: TextStyle(
            fontSize: 14,
            color: contentColor,
            height: 1.4,
          ),
        ),

        actions: [
          Row(
            children: [
              Expanded(
                child: TextButton(
                  style: TextButton.styleFrom(
                    foregroundColor: cancelColor,
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  onPressed: () => Navigator.pop(ctx),
                  child: const Text(
                    "취소",
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),

              const SizedBox(width: 8),

              Expanded(
                child: ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.blueAccent,
                    foregroundColor: Colors.white,
                    elevation: 0,
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  onPressed: () {
                    Navigator.pop(ctx);
                    _showRewardedAdAndReward(onAction);
                  },
                  child: const Text(
                    "광고 시청",
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
  void _showRewardedAdAndReward(Function onAction) {
    if (_rewardedAd != null) {
      _rewardedAd!.fullScreenContentCallback = FullScreenContentCallback(
        onAdDismissedFullScreenContent: (ad) {
          ad.dispose();
          _loadRewardedAd();
        },
        onAdFailedToShowFullScreenContent: (ad, err) {
          ad.dispose();
          _loadRewardedAd();
        },
      );
      _rewardedAd!.show(onUserEarnedReward: (ad, reward) async {
        await _updateUserPoints(100);
        onAction();
      });
    } else {
      _loadRewardedAd();
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text("광고가 준비되지 않았습니다. 잠시 후 다시 시도해주세요.")),
      );
    }
  }
  void _showRewardedAdAndExecute(Function onSuccess) {
    setState(() {
      _isPausedByAction = true;
    });
    _stopAlarm();

    _watchRewardedAd().then((success) {
      setState(() {
        _isPausedByAction = false;
      });
      if (success) {
        onSuccess();
      } else {
        _showSnack("광고 시청에 실패했거나 취소되었습니다.");
      }
    });
  }


// [통합본] 현재 포인트 조회
  Future<int> _getCurrentPoints() async {
    if (user == null) return 0;

    try {
      final doc = await FirebaseFirestore.instance
          .collection('users')
          .doc(user!.uid)
          .collection('user_profile')
          .doc('current')
          .get();

      if (doc.exists) {
        final data = doc.data();

        return ((data?['point'] ?? 0) as num)
            .toInt();
      }
    } catch (e) {
      debugPrint(
        "포인트 조회 오류: $e",
      );
    }

    return 0;
  }



  void _forceCleanupAll() {
    _locationTrackingStopped = true;
    _locationWatchdog?.cancel();
    _locationWatchdog = null;
    _bannerRetryTimer?.cancel();
    _syncElapsedFromClock(rebuild: false);
    _mainTimer?.cancel();
    _mainTimer = null;

    _snoozeTimer?.cancel();
    _snoozeTimer = null;

    _locationTimer?.cancel();
    _locationTimer = null;

    _departureTimer?.cancel();
    _departureTimer = null;

    _alarmRepeatTimer?.cancel();
    _alarmRepeatTimer = null;

    _alarmLoopTimer?.cancel();
    _alarmLoopTimer = null;

    _locationRetryTimer?.cancel();
    _positionStream?.cancel();
    _positionStream = null;

    _stopAlarm();

    _cancelTimerNotification();

    _isTimerRunning = false;
    _isSnoozing = false;
    _snoozeDeadline = null;
    _isDepartureDialogShowing = false;
    _isLocationDialogShowing = false;
  }


  String _formatTime(int seconds) {
    final hours = seconds ~/ 3600;
    final minutes = (seconds % 3600) ~/ 60;
    final secs = seconds % 60;
    if (hours > 0) {
      return '${hours.toString().padLeft(2, '0')}:${minutes.toString().padLeft(2, '0')}:${secs.toString().padLeft(2, '0')}';
    }
    return '00:${minutes.toString().padLeft(2, '0')}:${secs.toString().padLeft(2, '0')}';
  }

  int _calculatePoints(int minutes) {
    int hours = minutes ~/ 60; // 정수 나눗셈을 통해 시간 단위만 산출 (예: 119분 / 60 = 1시간)
    return hours * 100;
  }


  void _showSnack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }



  Future<void> _showSuccessDialog() async {
    if (_isSessionFinished || !mounted) return;
    _syncElapsedFromClock(rebuild: false);

    try {
      await _checkSessionIntegrity();
      if (_isSessionFinished || !mounted) return;
      await _saveSessionResult(false, '').timeout(const Duration(seconds: 8));
    } catch (_) {
      await _failSessionForTampering('학습 종료 중 서버 연결 실패');
      return;
    }
    _isSessionFinished = true;
    _forceCleanupAll();

    await _cancelTimerNotification();

    if (!mounted) return;

    final int points = (_elapsedSeconds ~/ 3600) * 100;

    final bool isDark =
        Theme.of(context).brightness == Brightness.dark;

    const Color skyBlue = Color(0xFF38BDF8);
    const Color lightBlue = Color(0xFF7DD3FC);
    const Color gold = Color(0xFFEBA32C);

    final Color dialogColor = isDark
        ? const Color(0xFF1E293B)
        : Colors.white;

    final Color titleColor = isDark
        ? Colors.white
        : const Color(0xFF172B40);

    final Color subColor = isDark
        ? const Color(0xFF94A3B8)
        : const Color(0xFF8492A6);

    final Color cardColor = isDark
        ? const Color(0xFF24364A)
        : const Color(0xFFF0F9FF);

    final Color borderColor = isDark
        ? const Color(0xFF3A4C60)
        : const Color(0xFFDCE7EF);

    final String pointText =
    NumberFormat('#,###').format(points);

    final String doublePointText =
    NumberFormat('#,###').format(points * 2);

    final doubleReward = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      barrierColor: Colors.black.withOpacity(0.45),
      builder: (ctx) {
        return PopScope(
          canPop: false,
          child: Dialog(
            backgroundColor: dialogColor,
            surfaceTintColor: Colors.transparent,
            elevation: 0,
            insetPadding: const EdgeInsets.symmetric(
              horizontal: 28,
              vertical: 24,
            ),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(28),
            ),
            child: SingleChildScrollView(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(
                  24, 28, 24, 22,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [

                    // 학습 완료 아이콘
                    Container(
                      width: 90,
                      height: 90,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: skyBlue.withOpacity(0.12),
                      ),
                      child: Center(
                        child: Container(
                          width: 64,
                          height: 64,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            gradient: const LinearGradient(
                              begin: Alignment.topLeft,
                              end: Alignment.bottomRight,
                              colors: [
                                lightBlue,
                                skyBlue,
                              ],
                            ),
                            boxShadow: [
                              BoxShadow(
                                color: skyBlue.withOpacity(0.25),
                                blurRadius: 18,
                                offset: const Offset(0, 5),
                              ),
                            ],
                          ),
                          child: const Icon(
                            Icons.check_rounded,
                            size: 42,
                            color: Colors.white,
                          ),
                        ),
                      ),
                    ),

                    const SizedBox(height: 18),

                    // 완료 제목
                    Text(
                      '학습 완료!',
                      style: TextStyle(
                        fontSize: 24,
                        fontWeight: FontWeight.w800,
                        color: titleColor,
                        letterSpacing: -0.8,
                      ),
                    ),

                    const SizedBox(height: 7),

                    Text(
                      '오늘도 집중하느라 수고했어요.',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 13,
                        color: subColor,
                        fontWeight: FontWeight.w500,
                      ),
                    ),

                    const SizedBox(height: 24),

                    // 학습 결과 카드
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(20),
                      decoration: BoxDecoration(
                        color: cardColor,
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Column(
                        children: [
                          Row(
                            mainAxisAlignment:
                            MainAxisAlignment.center,
                            children: [
                              const Icon(
                                Icons.schedule_rounded,
                                color: skyBlue,
                                size: 17,
                              ),
                              const SizedBox(width: 6),
                              Text(
                                '총 학습 시간',
                                style: TextStyle(
                                  fontSize: 13,
                                  color: subColor,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ],
                          ),

                          const SizedBox(height: 10),

                          FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              _formatTime(_elapsedSeconds),
                              style: TextStyle(
                                fontSize: 32,
                                fontWeight: FontWeight.w800,
                                color: titleColor,
                                letterSpacing: 0.5,
                              ),
                            ),
                          ),

                          const SizedBox(height: 15),

                          Divider(
                            height: 1,
                            thickness: 1,
                            color: borderColor,
                          ),

                          const SizedBox(height: 15),

                          // 획득 포인트
                          Row(
                            children: [
                              Container(
                                width: 34,
                                height: 34,
                                decoration: BoxDecoration(
                                  color: gold.withOpacity(0.12),
                                  shape: BoxShape.circle,
                                ),
                                child: const Icon(
                                  Icons.stars_rounded,
                                  color: gold,
                                  size: 22,
                                ),
                              ),

                              const SizedBox(width: 9),

                              Text(
                                '획득 포인트',
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                  color: subColor,
                                ),
                              ),

                              const SizedBox(width: 8),

                              Expanded(
                                child: FittedBox(
                                  fit: BoxFit.scaleDown,
                                  alignment: Alignment.centerRight,
                                  child: Text(
                                    '+$pointText P',
                                    style: const TextStyle(
                                      fontSize: 20,
                                      fontWeight: FontWeight.w800,
                                      color: gold,
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),

                    const SizedBox(height: 22),

                    // 광고 시청 후 2배 적립
                    if (points > 0) ...[
                      SizedBox(
                        width: double.infinity,
                        child: Material(
                          color: Colors.transparent,
                          borderRadius: BorderRadius.circular(16),
                          clipBehavior: Clip.antiAlias,
                          child: Ink(
                            decoration: BoxDecoration(
                              gradient: const LinearGradient(
                                colors: [
                                  lightBlue,
                                  skyBlue,
                                ],
                              ),
                              borderRadius:
                              BorderRadius.circular(16),
                            ),
                            child: InkWell(
                              onTap: () {
                                Navigator.pop(ctx, true);
                              },
                              child: Padding(
                                padding:
                                const EdgeInsets.symmetric(
                                  vertical: 15,
                                  horizontal: 10,
                                ),
                                child: Column(
                                  children: [
                                    Row(
                                      mainAxisAlignment:
                                      MainAxisAlignment.center,
                                      children: [
                                        const Icon(
                                          Icons.play_circle_outline_rounded,
                                          color: Colors.white,
                                          size: 22,
                                        ),

                                        const SizedBox(width: 7),

                                        Flexible(
                                          child: Text(
                                            '광고 보고 $doublePointText P 받기',
                                            textAlign:
                                            TextAlign.center,
                                            style: const TextStyle(
                                              fontSize: 15,
                                              fontWeight:
                                              FontWeight.w800,
                                              color: Colors.white,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),

                                    const SizedBox(height: 4),

                                    Text(
                                      '포인트 2배 적립',
                                      style: TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.w500,
                                        color: Colors.white
                                            .withOpacity(0.9),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),

                      const SizedBox(height: 10),
                    ],

                    // 기본 포인트 받기
                    SizedBox(
                      width: double.infinity,
                      height: 50,
                      child: OutlinedButton(
                        onPressed: () {
                          Navigator.pop(ctx, false);
                        },
                        style: OutlinedButton.styleFrom(
                          backgroundColor: points == 0
                              ? skyBlue
                              : Colors.transparent,
                          foregroundColor: points == 0
                              ? Colors.white
                              : subColor,
                          side: BorderSide(
                            color: points == 0
                                ? skyBlue
                                : borderColor,
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius:
                            BorderRadius.circular(15),
                          ),
                        ),
                        child: Text(
                          points == 0
                              ? '확인'
                              : '$pointText P 받기',
                          style: const TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );

    // 기존 광고 보상 처리
    bool earned = false;

    if (doubleReward == true) {
      try {
        earned = await _watchRewardedAd();
      } catch (_) {}
    }

    final reward = points * (earned ? 2 : 1);

    // 기존 학습 기록 및 포인트 저장
    try {

      if (user != null && _sessionId != null) {
        final root = FirebaseFirestore.instance
            .collection('users')
            .doc(user!.uid);

        final session = root
            .collection('study_sessions')
            .doc(_sessionId);

        final profile = root
            .collection('user_profile')
            .doc('current');

        await FirebaseFirestore.instance
            .runTransaction((tx) async {
          final s = await tx.get(session);
          final p = await tx.get(profile);

          if (s.data()?['reward_claimed'] == true) return;

          final current = int.tryParse(
            p.data()?['point']?.toString() ?? '',
          ) ??
              0;

          tx.set(
            profile,
            {'point': current + reward},
            SetOptions(merge: true),
          );

          tx.set(
            session,
            {
              'reward_claimed': true,
              'reward_points': reward,
              'study_seconds': _elapsedSeconds,
            },
            SetOptions(merge: true),
          );
        });
      }
    } catch (e) {
      _showSnack('학습 기록 또는 포인트 저장 실패: $e');

      if (mounted) {
        setState(() => _isSessionFinished = false);
      }

      return;
    }

    if (mounted) {
      Navigator.of(context).pop(true);
    }
  }

  final uid = FirebaseAuth.instance.currentUser?.uid;

  Future<void> _markForceSessionFailed(
      String reason,
      String sessionId,
      ) async {
    if (_isSessionFinished) return;

    if (sessionId.isEmpty) return;

    final uid =
        FirebaseAuth.instance.currentUser?.uid;

    if (uid == null) return;

    final sessionRef = FirebaseFirestore.instance
        .collection('users')
        .doc(uid)
        .collection('study_sessions')
        .doc(sessionId);

    final userRef = FirebaseFirestore.instance
        .collection('users')
        .doc(uid)
        .collection('user_profile')
        .doc('current');

    try {
      await FirebaseFirestore.instance.runTransaction(
            (transaction) async {
          final sessionSnapshot =
          await transaction.get(sessionRef);

          if (!sessionSnapshot.exists) {
            return;
          }

          final data =
          sessionSnapshot.data() as Map<String, dynamic>;

          // 이미 성공/실패 처리된 세션이면
          // 절대로 다시 100P 차감하지 않음
          if (data['is_failed'] == true ||
              data['is_success'] == true) {
            return;
          }

          final userSnapshot =
          await transaction.get(userRef);

          final userData =
              userSnapshot.data()
              as Map<String, dynamic>? ??
                  {};

          final currentPoint =
              (userData['point'] as num?)
                  ?.toInt() ??
                  0;

          final newPoint =
          (currentPoint - 100)
              .clamp(0, 999999999);

          transaction.set(
            sessionRef,
            {
              'is_success': false,
              'is_failed': true,
              'stop_time':
              FieldValue.serverTimestamp(),
              'give_up_reason': reason,
              'failed_point': 100,
              'updated_at':
              FieldValue.serverTimestamp(),
            },
            SetOptions(merge: true),
          );

          transaction.set(
            userRef,
            {
              'point': newPoint,
              'updated_at':
              FieldValue.serverTimestamp(),
            },
            SetOptions(merge: true),
          );
        },
      );

      _isSessionFinished = true;

      _mainTimer?.cancel();
      _mainTimer = null;

      _snoozeTimer?.cancel();
      _snoozeTimer = null;

      _stopAlarm();

      await _cancelTimerNotification();

      debugPrint(
        '===== 강제 실패 처리 완료 =====',
      );
      debugPrint(
        '사유: $reason',
      );
      debugPrint(
        '차감 포인트: 100P',
      );
    } catch (e) {
      debugPrint(
        '강제 세션 실패 처리 오류: $e',
      );
    }
  }

  void _finishFinal() {
    _forceCleanupAll();
    if (mounted) {
      Navigator.of(context).pushNamedAndRemoveUntil('/', (route) => false);
    }
  }


  void _loadBannerAd() {
    if (!mounted || _isSessionFinished || _bannerAd != null) return;
    _bannerRetryTimer?.cancel();
    final banner = BannerAd(
      adUnitId: kDebugMode && Platform.isAndroid
          ? 'ca-app-pub-3940256099942544/6300978111'
          : bannerAdUnitId,
      size: AdSize.banner,
      request: const AdRequest(),
      listener: BannerAdListener(
        onAdLoaded: (ad) {
          if (!mounted || _isSessionFinished || !identical(_bannerAd, ad)) {
            if (identical(_bannerAd, ad)) _bannerAd = null;
            ad.dispose();
            return;
          }
          setState(() => _isBannerAdReady = true);
        },
        onAdFailedToLoad: (ad, err) {
          debugPrint('배너 광고 로딩 실패: ${err.code} / ${err.message}');
          if (!identical(_bannerAd, ad)) return;
          ad.dispose();
          _bannerAd = null;
          if (!mounted || _isSessionFinished) return;
          setState(() => _isBannerAdReady = false);
          _bannerRetryTimer?.cancel();
          _bannerRetryTimer = Timer(const Duration(seconds: 30), () {
            if (mounted && !_isSessionFinished && _isAppInForeground) _loadBannerAd();
          });
        },
      ),
    );
    _bannerAd = banner;
    banner.load().catchError((Object e) {
      debugPrint('배너 광고 요청 오류: $e');
      if (!identical(_bannerAd, banner)) return;
      _bannerAd = null;
      banner.dispose();
      if (!mounted || _isSessionFinished) return;
      setState(() => _isBannerAdReady = false);
      _bannerRetryTimer?.cancel();
      _bannerRetryTimer = Timer(const Duration(seconds: 30), () {
        if (mounted && !_isSessionFinished && _isAppInForeground) _loadBannerAd();
      });
    });
  }

  Future<void> _loadRewardedAd() async {
    RewardedAd.load(
      adUnitId: 'ca-app-pub-3940256099942544/5224354917',
      request: const AdRequest(),
      rewardedAdLoadCallback: RewardedAdLoadCallback(
        onAdLoaded: (ad) => _rewardedAd = ad,
        onAdFailedToLoad: (_) => _rewardedAd = null,
      ),
    );
  }


  @override
  Widget build(BuildContext context) {
    final bool isDark =
        Theme.of(context).brightness == Brightness.dark;

    const Color skyBlue = Color(0xFF38BDF8);

    final Color backgroundColor = isDark
        ? const Color(0xFF101827)
        : const Color(0xFFF4F9FC);

    final Color cardColor = isDark
        ? const Color(0xFF1E293B)
        : Colors.white;

    final Color textColor = isDark
        ? Colors.white
        : const Color(0xFF1C2737);

    final Color subColor = isDark
        ? const Color(0xFF94A3B8)
        : const Color(0xFF929CA6);

    final Color statusColor = _isSnoozing
        ? Colors.orange
        : (_isWaitingForArrival || _isAlarmRunning)
        ? Colors.redAccent
        : skyBlue;

    final String statusText = _isSnoozing
        ? '미루기 진행 중'
        : _isWaitingForArrival
        ? '장소 이동 대기 중'
        : _isAlarmRunning
        ? '위치 이탈 경고'
        : _isTimerRunning
        ? '학습 중'
        : '학습 대기 중';


    // 1시간마다 원형 진행률 초기화
    final double progressValue = (
        _isSnoozing
            ? _snoozeRemainingSeconds / 600
            : (_elapsedSeconds % 3600) / 3600
    ).clamp(0.0, 1.0).toDouble();

    return PopScope(
      canPop: false,

      onPopInvokedWithResult: (
          bool didPop,
          dynamic result,
          ) {
        debugPrint('집중 세션 중 뒤로가기 차단');
      },

      child: Scaffold(
        backgroundColor: backgroundColor,
        resizeToAvoidBottomInset: false,
        bottomNavigationBar: _isBannerAdReady && _bannerAd != null && !_isSessionFinished
            ? SafeArea(
          top: false,
          child: SizedBox(
            height: _bannerAd!.size.height.toDouble(),
            child: Center(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: SizedBox(
                  width: _bannerAd!.size.width.toDouble(),
                  height: _bannerAd!.size.height.toDouble(),
                  child: AdWidget(ad: _bannerAd!),
                ),
              ),
            ),
          ),
        )
            : null,

        // =====================================
        // 상단 STAY 로고
        // =====================================
        appBar: AppBar(
          automaticallyImplyLeading: false,
          backgroundColor: backgroundColor,
          surfaceTintColor: Colors.transparent,
          elevation: 0,
          scrolledUnderElevation: 0,
          toolbarHeight: 48,
          centerTitle: true,

          title: const Row(
            mainAxisSize: MainAxisSize.min,

            children: [
              Text(
                'STAY',

                style: TextStyle(
                  color: skyBlue,
                  fontSize: 19,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 0.4,
                ),
              ),
            ],
          ),
        ),

        body: _isInitializing
            ? const Center(
          child: CircularProgressIndicator(
            color: skyBlue,
            strokeWidth: 3,
          ),
        )
            : SafeArea(
          top: false,

          child: LayoutBuilder(
            builder: (context, constraints) {
              final double contentWidth =
              (constraints.maxWidth - 44)
                  .clamp(0.0, 420.0)
                  .toDouble();

              final double timerSize =
              (contentWidth * 0.83)
                  .clamp(0.0, 310.0)
                  .toDouble();

              final double ringWidth =
                  timerSize * 0.045;

              return SingleChildScrollView(
                physics: const ClampingScrollPhysics(),

                padding: const EdgeInsets.fromLTRB(
                  22, 12, 22, 18,
                ),

                child: Center(
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      maxWidth: contentWidth,

                      minHeight:
                      (constraints.maxHeight - 30)
                          .clamp(0.0, double.infinity)
                          .toDouble(),
                    ),

                    child: Column(
                      mainAxisAlignment:
                      MainAxisAlignment.spaceBetween,

                      children: [

                        Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            // =====================================
                            // 학습 장소 카드
                            // =====================================
                            Container(
                              width: double.infinity,

                              padding:
                              const EdgeInsets.symmetric(
                                horizontal: 13,
                                vertical: 12,
                              ),

                              decoration: BoxDecoration(
                                color: cardColor,
                                borderRadius:
                                BorderRadius.circular(18),

                                boxShadow: [
                                  BoxShadow(
                                    color: Colors.black
                                        .withOpacity(0.012),
                                    blurRadius: 12,
                                    offset: const Offset(0, 3),
                                  ),
                                ],
                              ),

                              child: Row(
                                children: [
                                  Container(
                                    width: 40,
                                    height: 40,

                                    decoration: BoxDecoration(
                                      color: statusColor
                                          .withOpacity(0.08),

                                      borderRadius:
                                      BorderRadius.circular(14),
                                    ),

                                    child: Icon(
                                      _isSnoozing
                                          ? Icons.timer_outlined
                                          : Icons.location_on_outlined,

                                      color: statusColor,
                                      size: 22,
                                    ),
                                  ),

                                  const SizedBox(width: 12),

                                  Expanded(
                                    child: Column(
                                      mainAxisSize:
                                      MainAxisSize.min,

                                      crossAxisAlignment:
                                      CrossAxisAlignment.start,

                                      children: [
                                        Text(
                                          _isSnoozing
                                              ? '10분 미루기 진행 중'
                                              : _isWaitingForArrival
                                              ? '장소 이동 대기 중'
                                              : '학습 장소',

                                          style: TextStyle(
                                            fontSize: 15,
                                            fontWeight:
                                            FontWeight.w600,
                                            color: textColor,
                                          ),
                                        ),

                                        const SizedBox(height: 5),

                                        Text(
                                          _locationUnavailable
                                              ? '기준 위치와의 거리 · GPS 재연결 중'
                                              : _lastLocationUpdate == null
                                              ? '기준 위치와의 거리 · GPS 확인 중'
                                              : '기준 위치와의 거리 ${_movementDistance.toStringAsFixed(1)}m',

                                          style: TextStyle(
                                            fontSize: 12,
                                            color: subColor,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),

                                ],
                              ),
                            ),

                            if (_isNavigatingToArrival &&
                                _isWaitingForArrival &&
                                !_isSnoozing) ...[
                              Container(
                                width: double.infinity,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 14,
                                  vertical: 13,
                                ),
                                decoration: BoxDecoration(
                                  color: skyBlue.withOpacity(
                                    isDark ? 0.13 : 0.10,
                                  ),
                                  borderRadius: BorderRadius.circular(16),
                                  border: Border.all(
                                    color: skyBlue.withOpacity(0.28),
                                  ),
                                ),
                                child: Row(
                                  children: [
                                    const Icon(
                                      Icons.directions_walk_rounded,
                                      color: skyBlue,
                                      size: 23,
                                    ),
                                    const SizedBox(width: 10),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            '지정 장소로 이동 중',
                                            style: TextStyle(
                                              color: textColor,
                                              fontSize: 13,
                                              fontWeight: FontWeight.w700,
                                            ),
                                          ),
                                          const SizedBox(height: 3),
                                          Text(
                                            '100m 이내 도착 시 자동으로 스톱워치가 시작돼요.',
                                            style: TextStyle(
                                              color: subColor,
                                              fontSize: 11,
                                              height: 1.35,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                    TextButton(
                                      onPressed: () {
                                        if (_isDepartureDialogShowing ||
                                            _isSessionFinished) {
                                          return;
                                        }
                                        setState(() {
                                          _isNavigatingToArrival = false;
                                        });
                                        _showPointActionDialog();
                                      },
                                      child: const Text(
                                        '옵션',
                                        style: TextStyle(
                                          color: skyBlue,
                                          fontWeight: FontWeight.w800,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(height: 16),
                            ],

                          ],
                        ),

                        Center(
                          child:
                          SizedBox(
                            width: timerSize,
                            height: timerSize,

                            child: Stack(
                              alignment: Alignment.center,

                              children: [

                                // 흰색 원형 내부
                                Container(
                                  width:
                                  timerSize - ringWidth * 2,

                                  height:
                                  timerSize - ringWidth * 2,

                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    color: cardColor,
                                  ),
                                ),

                                // 실제 원형 진행 바
                                // 12시 방향부터 시계 방향
                                Positioned.fill(
                                  child:
                                  TweenAnimationBuilder<double>(
                                    key: ValueKey(
                                      '${_isSnoozing}_${_elapsedSeconds ~/ 3600}',
                                    ),

                                    tween: Tween<double>(
                                      end: progressValue,
                                    ),

                                    duration: const Duration(
                                      milliseconds: 200,
                                    ),

                                    builder: (
                                        context,
                                        value,
                                        child,
                                        ) {
                                      return CircularProgressIndicator(
                                        value: value,

                                        strokeWidth: ringWidth,

                                        strokeCap:
                                        StrokeCap.round,

                                        // 별도로 만든 원형 배경 사용
                                        backgroundColor:
                                        Colors.transparent,

                                        // Material 테마에 의한
                                        // 원형 바 간격 및 위치 차이 방지
                                        strokeAlign: -1,

                                        valueColor:
                                        AlwaysStoppedAnimation<
                                            Color>(
                                          statusColor,
                                        ),
                                      );
                                    },
                                  ),
                                ),

                                // =====================================
                                // 원 내부 학습 정보
                                // =====================================
                                SizedBox(
                                  width: timerSize * 0.78,
                                  height: timerSize * 0.72,

                                  child: FittedBox(
                                    fit: BoxFit.scaleDown,

                                    child: Column(
                                      mainAxisSize:
                                      MainAxisSize.min,

                                      children: [

                                        // 학습 상태
                                        Row(
                                          mainAxisSize:
                                          MainAxisSize.min,

                                          children: [
                                            Container(
                                              width: 8,
                                              height: 8,

                                              decoration:
                                              BoxDecoration(
                                                color: statusColor,
                                                shape:
                                                BoxShape.circle,
                                              ),
                                            ),

                                            const SizedBox(
                                              width: 9,
                                            ),

                                            Text(
                                              statusText,

                                              style: TextStyle(
                                                fontSize: 14,
                                                fontWeight:
                                                FontWeight.w500,
                                                color: statusColor,
                                              ),
                                            ),
                                          ],
                                        ),

                                        const SizedBox(height: 16),

                                        // 누적 학습 시간
                                        Text(
                                          _isSnoozing
                                              ? _formatTime(
                                            _snoozeRemainingSeconds,
                                          )
                                              : _formatTime(
                                            _elapsedSeconds,
                                          ),

                                          style: TextStyle(
                                            fontSize: 46,
                                            fontWeight:
                                            FontWeight.w800,

                                            color: textColor,
                                            letterSpacing: -1.8,
                                            height: 1.1,
                                          ),
                                        ),

                                        if (_isSnoozing) ...[
                                          const SizedBox(height: 8),
                                          Text(
                                            _snoozeRemainingSeconds == 0
                                                ? 'GPS 위치 확인 중'
                                                : '미루기 남은 시간',
                                            style: TextStyle(
                                              fontSize: 13,
                                              color: subColor,
                                            ),
                                          ),
                                          const SizedBox(height: 6),
                                        ],
                                      ],
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),

                        ),

                        // =====================================
                        // 하단 버튼
                        // =====================================
                        Column(
                          mainAxisSize: MainAxisSize.min,

                          crossAxisAlignment:
                          CrossAxisAlignment.stretch,

                          children: [

                            // 강제 모드는 일반 스톱워치 화면에서만 표시한다.
                            if (!_isSnoozing) ...[
                              OutlinedButton.icon(
                                onPressed: _isTimerRunning && !_isSessionFinished && !_isSnoozing && !_isAlarmRunning && !_isPausedByAction ? _enterCameraMode : null,
                                icon: const Icon(Icons.videocam_outlined),
                                label: const Text('강제 모드'),
                                style: OutlinedButton.styleFrom(foregroundColor: skyBlue,
                                    minimumSize: const Size.fromHeight(50),
                                    side: BorderSide(color: skyBlue),
                                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16))),
                              ),
                              const SizedBox(height: 10),
                            ],
                            // 학습 종료 버튼
                            ConstrainedBox(
                              constraints:
                              const BoxConstraints(
                                minHeight: 56,
                              ),

                              child: ElevatedButton.icon(
                                onPressed: (_isSessionFinished || _isPausedByAction)
                                    ? null
                                    : (_isCalibrated
                                    ? _requestStudyEnd
                                    : _onCancelBeforeStart),

                                icon: Icon(
                                  _isCalibrated
                                      ? Icons.check_circle_outline
                                      : Icons.close_rounded,

                                  size: 19,
                                ),

                                label: Text(
                                  _isCalibrated
                                      ? '학습 종료'
                                      : '포기하기',

                                  style: const TextStyle(
                                    fontSize: 16,
                                    fontWeight:
                                    FontWeight.w700,

                                    letterSpacing: 0.2,
                                  ),
                                ),

                                style:
                                ElevatedButton.styleFrom(
                                  backgroundColor: _isCalibrated
                                      ? skyBlue
                                      : Colors.redAccent,

                                  foregroundColor:
                                  Colors.white,

                                  elevation: 0,

                                  shadowColor:
                                  Colors.transparent,

                                  disabledBackgroundColor:
                                  Colors.grey
                                      .withOpacity(0.2),

                                  padding:
                                  const EdgeInsets.symmetric(
                                    horizontal: 16,
                                    vertical: 15,
                                  ),

                                  shape: RoundedRectangleBorder(
                                    borderRadius:
                                    BorderRadius.circular(16),
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }

}
