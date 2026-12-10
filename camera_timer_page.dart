import 'dart:async';
import 'dart:ui';

import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_ringtone_player/flutter_ringtone_player.dart';
import 'package:geolocator/geolocator.dart';
import 'package:google_mlkit_pose_detection/google_mlkit_pose_detection.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart';
import 'package:intl/intl.dart';

class CameraTimerPage extends StatefulWidget {
  final String? sessionId;

  final double? initialLat;
  final double? initialLng;
  final int durationMinutes;
  final DateTime? startTime;
  final DateTime? endTime;
  final String title;
  final bool forceMode;
  final int priorStudySeconds, priorDepartures;
  final DateTime? priorStartedAt;
  final bool preserveBaseline;

  const CameraTimerPage({
    super.key,
    this.sessionId,
    this.initialLat,
    this.initialLng,
    this.durationMinutes = 0,
    this.startTime,
    this.endTime,
    this.title = '공부',
    this.forceMode = false,
    this.priorStudySeconds = 0,
    this.priorDepartures = 0,
    this.priorStartedAt,
    this.preserveBaseline = false,
  });

  @override
  State<CameraTimerPage> createState() =>
      _CameraTimerPageState();
}

class _CameraTimerPageState
    extends State<CameraTimerPage>
    with WidgetsBindingObserver {

  CameraController? _cameraController;
  PoseDetector? _poseDetector;

  List<CameraDescription> _cameras = [];
  int _cameraIndex = 0;

  late final String _sessionId;

  final _user = FirebaseAuth.instance.currentUser;
  final _clock = Stopwatch();
  final _monotonic = Stopwatch()..start();

  late final DateTime _startedAt;

  Timer? _tick, _monitor;

  bool _finished = false;
  bool _ready = false;
  bool _busy = false;
  bool _cameraBusy = false;
  bool _locationVerified = false;
  bool _isOutOfRange = false;
  bool _frameBusy = false;
  bool _foreground = true;

  // 포인트 및 광고 처리 상태
  bool _pointProcessing = false;
  bool _adShowing = false;
  bool _finishing = false;

  static const int _penaltyPoints = 500;
  static const int _adRewardPoints = 100;

  // Android 보상형 테스트 광고 ID
  static const String _rewardedAdUnitId =
      'ca-app-pub-3940256099942544/5224354917';

  int _lastFrame = 0;
  int _lastMovement = 0;
  int _lastHeartbeat = 0;
  int _departures = 0;

  int? _outsideSince;

  double? _baselineLat;
  double? _baselineLng;

  Map<PoseLandmarkType, Offset> _previousPose = {};

  Route<dynamic>? _warningRoute;
  String? _warningKind;

  int get _elapsed => _clock.elapsed.inSeconds;

  int get _totalElapsed =>
      widget.priorStudySeconds + _elapsed;

  DocumentReference<Map<String, dynamic>>
  get _session => FirebaseFirestore.instance
      .collection('users')
      .doc(_user!.uid)
      .collection('study_sessions')
      .doc(_sessionId);

  DocumentReference<Map<String, dynamic>>
  get _profile => FirebaseFirestore.instance
      .collection('users')
      .doc(_user!.uid)
      .collection('user_profile')
      .doc('current');

  @override
  void initState() {
    super.initState();

    WidgetsBinding.instance.addObserver(this);

    _startedAt =
        widget.priorStartedAt ?? DateTime.now();

    _departures = widget.priorDepartures;

    _sessionId = widget.sessionId ??
        FirebaseFirestore.instance
            .collection('users')
            .doc()
            .id;

    unawaited(_initialize());
  }

  // ==================================================
  // 초기화
  // ==================================================

  Future<void> _initialize() async {
    try {
      await SystemChrome.setPreferredOrientations([
        DeviceOrientation.landscapeLeft,
        DeviceOrientation.landscapeRight,
      ]);

      await SystemChrome.setEnabledSystemUIMode(
        SystemUiMode.immersiveSticky,
      );

      if (_user == null) {
        throw StateError('로그인 필요');
      }

      if (widget.forceMode &&
          (widget.initialLat == null ||
              widget.initialLng == null ||
              !widget.initialLat!.isFinite ||
              !widget.initialLng!.isFinite)) {
        throw StateError('지정 장소 좌표 없음');
      }

      if (!await Geolocator.isLocationServiceEnabled()) {
        throw StateError('GPS 서비스 해제');
      }

      var permission =
      await Geolocator.checkPermission();

      if (permission == LocationPermission.denied) {
        permission =
        await Geolocator.requestPermission();
      }

      if (permission == LocationPermission.denied ||
          permission ==
              LocationPermission.deniedForever) {
        throw StateError('GPS 권한 없음');
      }

      if (!mounted || _finished) return;

      await _initializeCamera();

      if (!mounted || _finished) return;

      await _session.set({
        'date':
        DateFormat('yyyy-MM-dd').format(_startedAt),
        'subject': widget.title,
        'schedule_id': widget.sessionId,
        'start_time': _startedAt.toIso8601String(),
        'is_success': false,
        'is_failed': false,
        'study_seconds': _totalElapsed,
        'study_minutes': _totalElapsed ~/ 60,
        'departure_count': _departures,
        'force_mode': true,
        'heartbeat_at': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true))
          .timeout(const Duration(seconds: 8));

      if (!mounted || _finished) return;

      _ready = true;

      _lastFrame =
          _lastMovement = _monotonic.elapsedMilliseconds;

      _startMonitoring();

      await _checkIntegrity();

    } catch (e) {
      await _finish(
        false,
        '초기화 실패: $e',
      );
    }
  }

  void _startMonitoring() {
    _tick?.cancel();
    _monitor?.cancel();

    if (_finished || !mounted) return;

    _tick = Timer.periodic(
      const Duration(seconds: 1),
          (_) => _updateTime(),
    );

    _monitor = Timer.periodic(
      const Duration(seconds: 2),
          (_) => unawaited(_checkIntegrity()),
    );
  }

  // ==================================================
  // 카메라
  // ==================================================

  Future<void> _initializeCamera() async {
    if (_cameraBusy || _finished) return;

    _cameraBusy = true;
    _clock.stop();

    try {
      final old = _cameraController;

      _cameraController = null;

      if (mounted) {
        setState(() {});
      }

      await old?.dispose();

      _cameras = await availableCameras();

      if (_cameras.isEmpty) {
        throw StateError('카메라 없음');
      }

      if (!mounted || _finished) return;

      _cameraIndex %= _cameras.length;

      final controller = CameraController(
        _cameras[_cameraIndex],
        ResolutionPreset.high,
        enableAudio: false,
        imageFormatGroup: ImageFormatGroup.nv21,
      );

      _cameraController = controller;

      await controller.initialize();

      if (!mounted || _finished) return;

      _poseDetector ??= PoseDetector(
        options: PoseDetectorOptions(
          mode: PoseDetectionMode.stream,
        ),
      );

      _previousPose.clear();

      _lastFrame = _monotonic.elapsedMilliseconds;

      await controller.startImageStream(
        _processFrame,
      );

      if (mounted && !_finished) {
        setState(() {});
      }

    } finally {
      _cameraBusy = false;
    }
  }

  // ==================================================
  // 자세 및 움직임 분석
  // ==================================================

  Future<void> _processFrame(
      CameraImage image,
      ) async {

    if (_frameBusy ||
        _finished ||
        _cameraBusy ||
        !_foreground ||
        _adShowing ||
        _pointProcessing ||
        _finishing) {
      return;
    }

    _frameBusy = true;

    try {
      final controller = _cameraController;

      if (controller == null) return;

      final orientation = {
        DeviceOrientation.portraitUp: 0,
        DeviceOrientation.landscapeLeft: 90,
        DeviceOrientation.portraitDown: 180,
        DeviceOrientation.landscapeRight: 270,
      }[controller.value.deviceOrientation] ?? 0;

      final sensor =
          controller.description.sensorOrientation;

      final rotation =
      InputImageRotationValue.fromRawValue(
        controller.description.lensDirection ==
            CameraLensDirection.front
            ? (sensor + orientation) % 360
            : (sensor - orientation + 360) % 360,
      );

      if (rotation == null ||
          image.format.group !=
              ImageFormatGroup.nv21 ||
          image.planes.length != 1) {

        throw StateError(
          '지원되지 않는 카메라 영상 형식',
        );
      }

      final input = InputImage.fromBytes(
        bytes: image.planes.first.bytes,
        metadata: InputImageMetadata(
          size: Size(
            image.width.toDouble(),
            image.height.toDouble(),
          ),
          rotation: rotation,
          format: InputImageFormat.nv21,
          bytesPerRow:
          image.planes.first.bytesPerRow,
        ),
      );

      final poses =
      await _poseDetector!.processImage(input);

      if (_finished || !mounted) return;

      _lastFrame = _monotonic.elapsedMilliseconds;

      if (poses.isEmpty) {
        _previousPose.clear();
        return;
      }

      final next = <PoseLandmarkType, Offset>{};

      for (final entry
      in poses.first.landmarks.entries) {

        if (entry.value.likelihood < 0.6) {
          continue;
        }

        next[entry.key] = Offset(
          entry.value.x,
          entry.value.y,
        );
      }

      if (next.entries.any(
            (entry) =>
        _previousPose.containsKey(entry.key) &&
            (entry.value -
                _previousPose[entry.key]!)
                .distance >
                8,
      )) {
        _lastMovement = _lastFrame;
      }

      _previousPose = next;

    } catch (e) {
      debugPrint('영상 분석 오류: $e');

    } finally {
      _frameBusy = false;
    }
  }

  Future<void> _switchCamera() async {
    if (_cameraBusy ||
        _finished ||
        _pointProcessing ||
        _finishing ||
        _cameras.length < 2) {
      return;
    }

    _cameraIndex =
        (_cameraIndex + 1) % _cameras.length;

    try {
      await _initializeCamera();

    } catch (e) {
      await _finish(
        false,
        '카메라 전환 실패',
      );
    }
  }

  // ==================================================
  // 포인트 공통 처리
  // ==================================================

  int _parsePoint(dynamic value) {
    final int point = value is num
        ? value.toInt()
        : int.tryParse('$value') ?? 0;

    return point < 0 ? 0 : point;
  }

  Future<int> _getCurrentPoints() async {
    if (_user == null) return 0;

    final snapshot = await _profile.get(
      const GetOptions(source: Source.server),
    );

    return _parsePoint(
      snapshot.data()?['point'],
    );
  }

  void _showSnack(String message) {
    if (!mounted) return;

    ScaffoldMessenger.maybeOf(context)
        ?.showSnackBar(
      SnackBar(
        content: Text(message),
      ),
    );
  }

  // ==================================================
  // 보상형 광고
  // ==================================================

  Future<bool> _watchRewardedAd() async {
    if (_adShowing ||
        !mounted ||
        _finished) {
      return false;
    }

    _adShowing = true;

    _clock.stop();

    final completer = Completer<bool>();

    bool earned = false;
    bool loadCancelled = false;

    Timer? loadTimeout;

    RewardedAd? loadedAd;

    void complete(bool result) {
      if (!completer.isCompleted) {
        completer.complete(result);
      }
    }

    try {
      // 메인 앱에서 MobileAds.initialize()가
      // 완료되어 있어야 합니다.

      loadTimeout = Timer(
        const Duration(seconds: 30),
            () {
          loadCancelled = true;
          complete(false);
        },
      );

      RewardedAd.load(
        adUnitId: _rewardedAdUnitId,
        request: const AdRequest(),

        rewardedAdLoadCallback:
        RewardedAdLoadCallback(

          onAdLoaded: (ad) async {
            loadTimeout?.cancel();

            if (loadCancelled ||
                completer.isCompleted ||
                !mounted ||
                _finished) {

              ad.dispose();
              complete(false);
              return;
            }

            loadedAd = ad;

            ad.fullScreenContentCallback =
                FullScreenContentCallback<RewardedAd>(

                  onAdDismissedFullScreenContent:
                      (dismissedAd) {

                    dismissedAd.dispose();
                    loadedAd = null;

                    complete(earned);
                  },

                  onAdFailedToShowFullScreenContent:
                      (failedAd, error) {

                    failedAd.dispose();
                    loadedAd = null;

                    debugPrint(
                      '광고 재생 실패: $error',
                    );

                    complete(false);
                  },
                );

            try {
              await ad.show(
                onUserEarnedReward:
                    (adWithoutView, reward) {

                  earned = true;
                },
              );

            } catch (e) {
              if (loadedAd == ad) {
                ad.dispose();
                loadedAd = null;
              }

              complete(false);
            }
          },

          onAdFailedToLoad: (error) {
            loadTimeout?.cancel();

            debugPrint(
              '광고 로딩 실패: $error',
            );

            complete(false);
          },
        ),
      );

      return await completer.future;

    } catch (e) {
      debugPrint('보상형 광고 오류: $e');

      loadedAd?.dispose();

      return false;

    } finally {
      loadTimeout?.cancel();

      _adShowing = false;

      _lastFrame =
          _monotonic.elapsedMilliseconds;

      _lastMovement =
          _monotonic.elapsedMilliseconds;
    }
  }

  // ==================================================
  // 광고 1회 완료 시 100P 지급
  // ==================================================

  Future<bool> _creditAdReward(
      String rewardId,
      ) async {

    if (_user == null) return false;

    final rewardRef = FirebaseFirestore.instance
        .collection('users')
        .doc(_user!.uid)
        .collection('point_transactions')
        .doc(rewardId);

    try {
      await FirebaseFirestore.instance
          .runTransaction((tx) async {

        final rewardSnapshot =
        await tx.get(rewardRef);

        final profileSnapshot =
        await tx.get(_profile);

        // 동일 광고 지급 중복 방지
        if (rewardSnapshot.exists) return;

        final balance = _parsePoint(
          profileSnapshot.data()?['point'],
        );

        tx.set(
          _profile,
          {
            'point': balance + _adRewardPoints,
          },
          SetOptions(merge: true),
        );

        tx.set(
          rewardRef,
          {
            'type': 'rewarded_ad',
            'amount': _adRewardPoints,
            'session_id': _sessionId,
            'created_at':
            FieldValue.serverTimestamp(),
          },
        );
      });

      return true;

    } catch (e) {
      debugPrint('광고 보상 지급 실패: $e');

      return false;
    }
  }

  Future<bool> _watchAdAndEarnPoints() async {
    if (_user == null || !mounted) {
      return false;
    }

    final rewardId = FirebaseFirestore.instance
        .collection('users')
        .doc(_user!.uid)
        .collection('point_transactions')
        .doc()
        .id;

    final earned = await _watchRewardedAd();

    if (!earned) {
      _showSnack(
        '광고를 완료하지 못했습니다.',
      );

      return false;
    }

    // 동일 ID로 재시도하여 중복 지급 방지
    bool saved = false;

    for (int attempt = 0;
    attempt < 3;
    attempt++) {

      saved = await _creditAdReward(rewardId);

      if (saved) break;
    }

    if (!saved) {
      _showSnack(
        '광고 보상 저장에 실패했습니다. '
            '네트워크를 확인해 주세요.',
      );

      return false;
    }

    _showSnack('100P가 지급되었습니다.');

    return true;
  }

  // ==================================================
  // 포인트 부족 팝업
  // ==================================================

  Future<bool> _showPointShortageDialog({
    required int balance,
    required int requiredPoints,
  }) async {

    if (!mounted || _finished) return false;

    final shortage = requiredPoints - balance;

    final requiredAds =
        (shortage + _adRewardPoints - 1) ~/
            _adRewardPoints;

    final bool isDarkMode =
        Theme.of(context).brightness ==
            Brightness.dark;

    const primaryColor = Color(0xFF38BDF8);

    final backgroundColor = isDarkMode
        ? const Color(0xFF1E293B)
        : Colors.white;

    final textColor = isDarkMode
        ? Colors.white
        : const Color(0xFF202936);

    final subTextColor = isDarkMode
        ? const Color(0xFFCBD5E1)
        : const Color(0xFF64748B);

    final borderColor = isDarkMode
        ? const Color(0xFF475569)
        : const Color(0xFFE2E8F0);

    final result = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) {
        return Dialog(
          backgroundColor: backgroundColor,
          surfaceTintColor: Colors.transparent,
          elevation: 0,

          insetPadding:
          const EdgeInsets.symmetric(
            horizontal: 24,
            vertical: 20,
          ),

          shape: RoundedRectangleBorder(
            borderRadius:
            BorderRadius.circular(24),
          ),

          child: SingleChildScrollView(
            padding: const EdgeInsets.all(22),

            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [

                const Icon(
                  Icons.account_balance_wallet_outlined,
                  color: primaryColor,
                  size: 38,
                ),

                const SizedBox(height: 14),

                Text(
                  '포인트 부족',
                  style: TextStyle(
                    color: textColor,
                    fontSize: 19,
                    fontWeight: FontWeight.w700,
                  ),
                ),

                const SizedBox(height: 18),

                Container(
                  width: double.infinity,
                  padding:
                  const EdgeInsets.all(16),

                  decoration: BoxDecoration(
                    color: isDarkMode
                        ? const Color(0xFF334155)
                        : const Color(0xFFF5F7FA),

                    borderRadius:
                    BorderRadius.circular(14),
                  ),

                  child: Column(
                    children: [
                      _pointInfoRow(
                        '보유 포인트',
                        '${balance}P',
                        subTextColor,
                        textColor,
                      ),

                      const SizedBox(height: 12),

                      _pointInfoRow(
                        '필요 포인트',
                        '${requiredPoints}P',
                        subTextColor,
                        textColor,
                      ),

                      const SizedBox(height: 12),

                      _pointInfoRow(
                        '부족 포인트',
                        '${shortage}P',
                        subTextColor,
                        Colors.redAccent,
                      ),

                      const SizedBox(height: 12),

                      Divider(
                        color: borderColor,
                      ),

                      const SizedBox(height: 8),

                      _pointInfoRow(
                        '남은 광고',
                        '$requiredAds회',
                        subTextColor,
                        primaryColor,
                      ),
                    ],
                  ),
                ),

                const SizedBox(height: 16),

                Text(
                  '광고 1회 완료 시 100P가 지급됩니다.',
                  textAlign: TextAlign.center,

                  style: TextStyle(
                    color: subTextColor,
                    fontSize: 13,
                  ),
                ),

                const SizedBox(height: 20),

                SizedBox(
                  width: double.infinity,

                  child: FilledButton.icon(
                    onPressed: () {
                      Navigator.of(ctx).pop(true);
                    },

                    icon: const Icon(
                      Icons.play_circle_outline,
                      size: 20,
                    ),

                    label: const Text(
                      '광고 보기 (+100P)',
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                      ),
                    ),

                    style: FilledButton.styleFrom(
                      backgroundColor: primaryColor,
                      foregroundColor: Colors.white,
                      minimumSize: const Size(0, 48),
                      elevation: 0,

                      shape: RoundedRectangleBorder(
                        borderRadius:
                        BorderRadius.circular(12),
                      ),
                    ),
                  ),
                ),

                const SizedBox(height: 8),

                SizedBox(
                  width: double.infinity,

                  child: OutlinedButton(
                    onPressed: () {
                      Navigator.of(ctx).pop(false);
                    },

                    style: OutlinedButton.styleFrom(
                      foregroundColor: subTextColor,
                      minimumSize: const Size(0, 48),

                      side: BorderSide(
                        color: borderColor,
                      ),

                      shape: RoundedRectangleBorder(
                        borderRadius:
                        BorderRadius.circular(12),
                      ),
                    ),

                    child: const Text(
                      '취소',
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );

    return result == true;
  }

  Widget _pointInfoRow(
      String label,
      String value,
      Color labelColor,
      Color valueColor,
      ) {

    return Row(
      mainAxisAlignment:
      MainAxisAlignment.spaceBetween,

      children: [
        Text(
          label,
          style: TextStyle(
            color: labelColor,
            fontSize: 14,
          ),
        ),

        Text(
          value,
          style: TextStyle(
            color: valueColor,
            fontSize: 14,
            fontWeight: FontWeight.w700,
          ),
        ),
      ],
    );
  }

  // ==================================================
  // 필요한 포인트를 확보할 때까지 광고 충전
  // 이 함수 자체에서는 포인트를 차감하지 않음
  // ==================================================

  Future<bool> _ensurePoints(
      int requiredPoints,
      ) async {

    if (requiredPoints <= 0) return true;

    if (_pointProcessing ||
        _user == null ||
        !mounted) {
      return false;
    }

    _pointProcessing = true;

    _clock.stop();

    FlutterRingtonePlayer().stop();

    try {
      while (mounted && !_finished) {

        final balance =
        await _getCurrentPoints();

        // 포인트가 충분하면 통과
        if (balance >= requiredPoints) {
          return true;
        }

        final consent =
        await _showPointShortageDialog(
          balance: balance,
          requiredPoints: requiredPoints,
        );

        if (!consent ||
            !mounted ||
            _finished) {
          return false;
        }

        final earned =
        await _watchAdAndEarnPoints();

        if (!mounted || _finished) {
          return false;
        }

        if (!earned) {
          // 지급 실패 시 실제 잔액을 다시 확인하고
          // 부족 팝업에서 재시도하거나 취소 가능
          continue;
        }
      }

      return false;

    } catch (e) {
      debugPrint('포인트 처리 오류: $e');

      _showSnack(
        '포인트를 확인할 수 없습니다.',
      );

      return false;

    } finally {
      _pointProcessing = false;

      _lastFrame =
          _monotonic.elapsedMilliseconds;

      _lastMovement =
          _monotonic.elapsedMilliseconds;
    }
  }

  // ==================================================
  // 일반 포인트 사용 공통 함수
  // 잔액 부족 시 광고 충전 후 차감
  // ==================================================

  Future<bool> _payWithTopUp(
      int requiredPoints,
      ) async {

    if (requiredPoints < 0 ||
        _user == null) {
      return false;
    }

    if (requiredPoints == 0) return true;

    if (_finishing ||
        _finished ||
        _pointProcessing) {
      return false;
    }

    try {
      while (mounted && !_finished) {

        final ready =
        await _ensurePoints(requiredPoints);

        if (!ready) return false;

        if (!mounted || _finished) {
          return false;
        }

        final paid =
        await FirebaseFirestore.instance
            .runTransaction<bool>((tx) async {

          final snapshot =
          await tx.get(_profile);

          final balance = _parsePoint(
            snapshot.data()?['point'],
          );

          // 광고 완료 후 다른 곳에서 포인트를
          // 사용한 경우에도 마이너스 차감 금지
          if (balance < requiredPoints) {
            return false;
          }

          tx.set(
            _profile,
            {
              'point': balance - requiredPoints,
            },
            SetOptions(merge: true),
          );

          return true;
        });

        if (paid) return true;
      }

    } catch (e) {
      debugPrint('포인트 차감 오류: $e');

      _showSnack(
        '포인트 사용에 실패했습니다.',
      );
    }

    return false;
  }

  // ==================================================
  // 위치 및 무결성 검사
  // ==================================================

  Future<void> _checkIntegrity() async {
    if (_busy ||
        _finished ||
        !_ready ||
        !_foreground ||
        _adShowing ||
        _pointProcessing ||
        _finishing ||
        _warningKind == 'cancel') {
      return;
    }

    _busy = true;

    try {
      if (FirebaseAuth.instance.currentUser?.uid !=
          _user?.uid) {
        throw StateError('로그인 해제');
      }

      if (!await Geolocator.isLocationServiceEnabled()) {
        throw StateError('GPS 서비스 해제');
      }

      final permission =
      await Geolocator.checkPermission();

      if (permission == LocationPermission.denied ||
          permission == LocationPermission.deniedForever) {
        throw StateError('GPS 권한 해제');
      }

      if (_finished ||
          _pointProcessing ||
          _finishing ||
          _adShowing ||
          _warningKind == 'cancel') {
        return;
      }

      final now = _monotonic.elapsedMilliseconds;

      if (!_cameraBusy &&
          (_cameraController?.value.hasError == true ||
              _cameraController?.value.isInitialized != true ||
              now - _lastFrame > 15000)) {
        throw StateError('카메라 또는 영상 분석 중단');
      }

      if (now - _lastHeartbeat >= 15000) {
        await _session.set({
          'heartbeat_at': FieldValue.serverTimestamp(),
          'force_study_seconds': _elapsed,
          'study_seconds': _totalElapsed,
          'study_minutes': _totalElapsed ~/ 60,
          'departure_count': _departures,
        }, SetOptions(merge: true)).timeout(
          const Duration(seconds: 8),
        );

        _lastHeartbeat = _monotonic.elapsedMilliseconds;
      }

      if (_finished ||
          !mounted ||
          _pointProcessing ||
          _finishing ||
          _warningKind == 'cancel') {
        return;
      }

      final position = await Geolocator.getCurrentPosition(
        desiredAccuracy: LocationAccuracy.high,
        timeLimit: const Duration(seconds: 8),
      );

      if (_finished ||
          !mounted ||
          _pointProcessing ||
          _finishing ||
          _warningKind == 'cancel') {
        return;
      }

      if (!_locationVerified) {
        final distance =
        widget.initialLat == null ||
            widget.initialLng == null
            ? 0.0
            : Geolocator.distanceBetween(
          position.latitude,
          position.longitude,
          widget.initialLat!,
          widget.initialLng!,
        );

        if (distance > 100) {
          _warn('location', 600);
          return;
        }

        _baselineLat = widget.preserveBaseline
            ? (widget.initialLat ?? position.latitude)
            : position.latitude;

        _baselineLng = widget.preserveBaseline
            ? (widget.initialLng ?? position.longitude)
            : position.longitude;

        _locationVerified = true;

        _lastMovement = _monotonic.elapsedMilliseconds;

        _closeWarning('location');

        await _session.set({
          'arrival_verified': true,
          'gps_lat': _baselineLat,
          'gps_lng': _baselineLng,
        }, SetOptions(merge: true)).timeout(
          const Duration(seconds: 8),
        );
      } else {
        final distance = Geolocator.distanceBetween(
          position.latitude,
          position.longitude,
          _baselineLat!,
          _baselineLng!,
        );

        if (distance <= 100) {
          _outsideSince = null;
          _isOutOfRange = false;

          _closeWarning('location');
        } else {
          _outsideSince ??= _monotonic.elapsedMilliseconds;

          if (_monotonic.elapsedMilliseconds -
              _outsideSince! >=
              40000) {
            if (!_isOutOfRange) {
              _departures++;
            }

            _isOutOfRange = true;

            _warn('location', 600);
          }
        }
      }

      if (_finished ||
          !mounted ||
          _pointProcessing ||
          _finishing) {
        return;
      }

      if (_locationVerified &&
          !_isOutOfRange &&
          _warningKind == null &&
          !_cameraBusy) {

        // 10분(600,000ms) 동안 움직임이 없으면 팝업 표시
        if (_monotonic.elapsedMilliseconds -
            _lastMovement >=
            600000) {

          // 집중 확인 팝업, 응답 제한 시간 5분
          _warn('inactive', 300);

        } else {
          _clock.start();
        }
      }
    } catch (e) {
      if (!_pointProcessing &&
          !_adShowing &&
          !_finishing &&
          _warningKind != 'cancel') {
        await _finish(
          false,
          '학습 연결 또는 권한 오류: $e',
        );
      }
    } finally {
      _busy = false;
    }
  }
  // ==================================================
  // 시간
  // ==================================================

  void _updateTime() {
    if (!mounted || _finished) return;

    setState(() {});
  }

  String get _formattedTime =>
      '${(_totalElapsed ~/ 3600).toString().padLeft(2, '0')}:'
          '${((_totalElapsed % 3600) ~/ 60).toString().padLeft(2, '0')}:'
          '${(_totalElapsed % 60).toString().padLeft(2, '0')}';

  // ==================================================
  // 경고창
  // ==================================================

  void _closeWarning([String? kind]) {
    if (kind != null &&
        _warningKind != kind) {
      return;
    }

    final route = _warningRoute;

    _warningRoute = null;
    _warningKind = null;

    FlutterRingtonePlayer().stop();

    if (route != null && route.isActive) {
      route.navigator?.removeRoute(route);
    }
  }

  void _warn(
      String kind,
      int seconds,
      ) {
    if (!mounted ||
        _finished ||
        _finishing ||
        _pointProcessing ||
        _adShowing ||
        _warningKind == kind ||
        _warningKind == 'cancel') {
      return;
    }

    if (_warningKind != null) {
      if (kind != 'location') return;

      _closeWarning();
    }

    _clock.stop();

    _warningKind = kind;

    final deadline =
        _monotonic.elapsedMilliseconds + seconds * 1000;

    final location = kind == 'location';

    FlutterRingtonePlayer().playAlarm(
      looping: true,
      asAlarm: true,
    );

    final route = DialogRoute<void>(
      context: context,
      barrierDismissible: false,
      barrierColor: Colors.black.withOpacity(0.45),

      builder: (ctx) => PopScope(
        canPop: false,

        child: StreamBuilder<int>(
          stream: Stream.periodic(
            const Duration(seconds: 1),
                (i) => i,
          ),

          builder: (ctx, snapshot) {
            final left = ((deadline -
                _monotonic.elapsedMilliseconds +
                999) ~/
                1000)
                .clamp(0, seconds)
                .toInt();

            if (left == 0) {
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (_warningKind == kind &&
                    !_finishing &&
                    !_finished) {
                  unawaited(
                    _finish(
                      false,
                      location
                          ? '위치 이탈 시간 초과'
                          : '미활동 확인 시간 초과',
                    ),
                  );
                }
              });
            }

            final bool isDarkMode =
                Theme.of(ctx).brightness == Brightness.dark;

            const Color primaryColor = Color(0xFF38BDF8);
            const Color warningColor = Color(0xFFF97316);
            const Color dangerColor = Color(0xFFEF4444);

            final Color accentColor =
            location ? warningColor : primaryColor;

            final Color backgroundColor = isDarkMode
                ? const Color(0xFF1E293B)
                : Colors.white;

            final Color textColor = isDarkMode
                ? Colors.white
                : const Color(0xFF202936);

            final Color subTextColor = isDarkMode
                ? const Color(0xFFCBD5E1)
                : const Color(0xFF64748B);

            final Color softColor = isDarkMode
                ? const Color(0xFF334155)
                : const Color(0xFFF5F7FA);

            final Color borderColor = isDarkMode
                ? const Color(0xFF475569)
                : const Color(0xFFE2E8F0);

            final String title =
            location ? '장소 이탈 경고' : '집중 중이신가요?';

            final String message = location
                ? '지정 장소에서 100m 이상 벗어났습니다.\n100m 이내로 돌아오면 다시 이어서 학습할 수 있어요.'
                : '10분 동안 움직임이 감지되지 않았습니다.\n지금도 집중 중이라면 아래 버튼을 눌러 계속 진행해 주세요.';

            final String badgeText =
            location ? '위치 확인 필요' : '집중 상태 확인';

            final IconData iconData =
            location ? Icons.location_on_rounded : Icons.psychology_alt_rounded;

            return Dialog(
              backgroundColor: backgroundColor,
              surfaceTintColor: Colors.transparent,
              elevation: 0,
              insetPadding: const EdgeInsets.symmetric(
                horizontal: 24,
                vertical: 20,
              ),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(24),
              ),
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(22),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Container(
                          width: 52,
                          height: 52,
                          decoration: BoxDecoration(
                            color: accentColor.withOpacity(isDarkMode ? 0.18 : 0.10),
                            borderRadius: BorderRadius.circular(16),
                          ),
                          child: Icon(
                            iconData,
                            color: accentColor,
                            size: 28,
                          ),
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 5,
                                ),
                                decoration: BoxDecoration(
                                  color: accentColor.withOpacity(isDarkMode ? 0.18 : 0.10),
                                  borderRadius: BorderRadius.circular(999),
                                ),
                                child: Text(
                                  badgeText,
                                  style: TextStyle(
                                    color: accentColor,
                                    fontSize: 12,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                              const SizedBox(height: 8),
                              Text(
                                title,
                                style: TextStyle(
                                  color: textColor,
                                  fontSize: 20,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: -0.4,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 18),
                    Text(
                      message,
                      style: TextStyle(
                        color: subTextColor,
                        fontSize: 14,
                        height: 1.55,
                      ),
                    ),
                    const SizedBox(height: 18),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 18,
                        vertical: 18,
                      ),
                      decoration: BoxDecoration(
                        color: softColor,
                        borderRadius: BorderRadius.circular(18),
                        border: Border.all(color: borderColor),
                      ),
                      child: Column(
                        children: [
                          Text(
                            '남은 확인 시간',
                            style: TextStyle(
                              color: subTextColor,
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: 8),
                          Text(
                            '${left ~/ 60}분 ${left % 60}초',
                            style: TextStyle(
                              color: dangerColor,
                              fontSize: 30,
                              fontWeight: FontWeight.w800,
                              letterSpacing: -0.6,
                            ),
                            textAlign: TextAlign.center,
                          ),
                          const SizedBox(height: 8),
                          Text(
                            '시간 초과 시 실패 처리 및 500P 차감',
                            style: TextStyle(
                              color: subTextColor,
                              fontSize: 13,
                            ),
                            textAlign: TextAlign.center,
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 20),
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton(
                            onPressed: _finishing
                                ? null
                                : () => unawaited(
                              _finish(
                                false,
                                location
                                    ? '위치 이탈 중도 해제'
                                    : '미활동 중도 해제',
                                interactivePayment: true,
                              ),
                            ),
                            style: OutlinedButton.styleFrom(
                              foregroundColor: dangerColor,
                              minimumSize: const Size(0, 50),
                              side: BorderSide(
                                color: dangerColor.withOpacity(0.35),
                              ),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(14),
                              ),
                            ),
                            child: const Text(
                              '500P 차감',
                              style: TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ),
                        if (!location) ...[
                          const SizedBox(width: 10),
                          Expanded(
                            child: FilledButton(
                              onPressed: () {
                                if (_finishing) return;

                                _lastMovement =
                                    _monotonic.elapsedMilliseconds;

                                _closeWarning(kind);
                              },
                              style: FilledButton.styleFrom(
                                backgroundColor: primaryColor,
                                foregroundColor: Colors.white,
                                minimumSize: const Size(0, 50),
                                elevation: 0,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(14),
                                ),
                              ),
                              child: const Text(
                                '공부 중입니다',
                                style: TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );

    _warningRoute = route;

    unawaited(
      Navigator.of(
        context,
        rootNavigator: true,
      ).push(route),
    );
  }
  // ==================================================
  // 중도 해제 사유 입력
  // ==================================================

  Future<void> _cancelSession() async {
    if (_finished ||
        !mounted ||
        _warningKind != null ||
        _finishing ||
        _pointProcessing) {
      return;
    }

    _clock.stop();

    _warningKind = 'cancel';

    String reason = '';

    const Color primaryColor =
    Color(0xFF38BDF8);

    // 일반 모드에서 진행한 시간까지 포함
    final bool willDeductPoints =
    !(_ready &&
        _locationVerified &&
        !_isOutOfRange &&
        _totalElapsed >= 3600);

    try {
      await SystemChrome
          .setPreferredOrientations([
        DeviceOrientation.portraitUp,
      ]);

      await SystemChrome.setEnabledSystemUIMode(
        SystemUiMode.edgeToEdge,
      );

      if (!mounted ||
          _finished ||
          _warningKind != 'cancel') {
        return;
      }

      final bool isDarkMode =
          Theme.of(context).brightness ==
              Brightness.dark;

      final Color backgroundColor = isDarkMode
          ? const Color(0xFF1E293B)
          : Colors.white;

      final Color textColor = isDarkMode
          ? Colors.white
          : const Color(0xFF202936);

      final Color inputColor = isDarkMode
          ? const Color(0xFF334155)
          : const Color(0xFFF5F7FA);

      final Color borderColor = isDarkMode
          ? const Color(0xFF475569)
          : const Color(0xFFE2E8F0);

      final Color subTextColor = isDarkMode
          ? const Color(0xFFCBD5E1)
          : const Color(0xFF64748B);

      final route = DialogRoute<bool>(
        context: context,
        barrierDismissible: false,
        barrierColor:
        Colors.black.withOpacity(0.45),

        builder: (ctx) {

          return PopScope(
            canPop: false,

            child: Dialog(
              backgroundColor: backgroundColor,
              surfaceTintColor: Colors.transparent,
              elevation: 0,

              insetPadding:
              const EdgeInsets.symmetric(
                horizontal: 24,
                vertical: 20,
              ),

              shape: RoundedRectangleBorder(
                borderRadius:
                BorderRadius.circular(24),
              ),

              child: SingleChildScrollView(
                padding:
                const EdgeInsets.all(22),

                child: Column(
                  mainAxisSize:
                  MainAxisSize.min,

                  crossAxisAlignment:
                  CrossAxisAlignment.start,

                  children: [

                    Text(
                      '집중 해제 사유',

                      style: TextStyle(
                        fontSize: 19,
                        fontWeight:
                        FontWeight.w700,
                        color: textColor,
                        letterSpacing: -0.5,
                      ),
                    ),

                    const SizedBox(height: 18),

                    TextField(
                      onChanged: (value) {
                        reason = value;
                      },

                      minLines: 3,
                      maxLines: 5,

                      style: TextStyle(
                        fontSize: 14,
                        color: textColor,
                      ),

                      decoration:
                      InputDecoration(

                        hintText:
                        '해제 사유를 입력해 주세요.',

                        hintStyle:
                        const TextStyle(
                          fontSize: 13,
                          color:
                          Color(0xFF9CA3AF),
                        ),

                        filled: true,
                        fillColor: inputColor,

                        contentPadding:
                        const EdgeInsets.all(14),

                        border:
                        OutlineInputBorder(
                          borderRadius:
                          BorderRadius.circular(14),

                          borderSide: BorderSide(
                            color: borderColor,
                          ),
                        ),

                        enabledBorder:
                        OutlineInputBorder(
                          borderRadius:
                          BorderRadius.circular(14),

                          borderSide: BorderSide(
                            color: borderColor,
                          ),
                        ),

                        focusedBorder:
                        OutlineInputBorder(
                          borderRadius:
                          BorderRadius.circular(14),

                          borderSide:
                          const BorderSide(
                            color: primaryColor,
                            width: 1.5,
                          ),
                        ),
                      ),
                    ),

                    const SizedBox(height: 20),

                    Row(
                      children: [

                        Expanded(
                          child: OutlinedButton(

                            onPressed: () {
                              FocusScope.of(ctx)
                                  .unfocus();

                              Navigator.of(ctx)
                                  .pop(false);
                            },

                            style:
                            OutlinedButton.styleFrom(

                              foregroundColor:
                              subTextColor,

                              minimumSize:
                              const Size(0, 48),

                              side: BorderSide(
                                color: borderColor,
                              ),

                              shape:
                              RoundedRectangleBorder(
                                borderRadius:
                                BorderRadius.circular(12),
                              ),
                            ),

                            child: const Text(
                              '취소',

                              style: TextStyle(
                                fontSize: 14,
                                fontWeight:
                                FontWeight.w600,
                              ),
                            ),
                          ),
                        ),

                        const SizedBox(width: 10),

                        Expanded(
                          child: FilledButton(

                            onPressed: () {
                              FocusScope.of(ctx)
                                  .unfocus();

                              Navigator.of(ctx)
                                  .pop(true);
                            },

                            style:
                            FilledButton.styleFrom(

                              backgroundColor:
                              primaryColor,

                              foregroundColor:
                              Colors.white,

                              minimumSize:
                              const Size(0, 48),

                              elevation: 0,

                              shape:
                              RoundedRectangleBorder(
                                borderRadius:
                                BorderRadius.circular(12),
                              ),
                            ),

                            child: Text(
                              willDeductPoints
                                  ? '500P 차감'
                                  : '제출 및 종료',

                              style:
                              const TextStyle(
                                fontSize: 14,
                                fontWeight:
                                FontWeight.w700,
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
      );

      _warningRoute = route;

      final result = await Navigator.of(
        context,
        rootNavigator: true,
      ).push(route);

      if (!mounted || _finished) return;

      if (_warningRoute != route ||
          _warningKind != 'cancel') {
        return;
      }

      _warningRoute = null;

      if (result == true) {

        await _finish(
          !willDeductPoints,

          reason.trim().isEmpty
              ? '사용자 중도 해제'
              : reason.trim(),

          interactivePayment: true,
        );
      }

    } finally {

      // 광고 취소 또는 종료 실패 시
      // 기존 가로 카메라 화면 복구

      if (mounted && !_finished) {

        await SystemChrome
            .setPreferredOrientations([
          DeviceOrientation.landscapeLeft,
          DeviceOrientation.landscapeRight,
        ]);

        await SystemChrome
            .setEnabledSystemUIMode(
          SystemUiMode.immersiveSticky,
        );

        if (_warningKind == 'cancel') {
          _warningKind = null;
          _warningRoute = null;
        }

        _lastFrame =
            _monotonic.elapsedMilliseconds;

        _lastMovement =
            _monotonic.elapsedMilliseconds;

        if (_cameraController
            ?.value.isInitialized !=
            true ||
            _cameraController
                ?.value.hasError ==
                true) {

          try {
            await _initializeCamera();
          } catch (e) {
            debugPrint(
              '카메라 복구 오류: $e',
            );
          }
        }

        if (mounted && !_finished) {
          await _checkIntegrity();
        }
      }
    }
  }

  // ==================================================
  // 학습 종료 기록
  // ==================================================

  Map<String, dynamic> _buildFinishData(
      bool success,
      String reason,
      ) {

    final end = DateTime.now().toIso8601String();

    return <String, dynamic>{
      'date':
      DateFormat('yyyy-MM-dd').format(_startedAt),

      'subject': widget.title,
      'schedule_id': widget.sessionId,

      'start_time':
      _startedAt.toIso8601String(),

      'end_time': end,
      'stop_time': success ? null : end,

      'force_study_seconds': _elapsed,
      'study_seconds': _totalElapsed,
      'study_minutes': _totalElapsed ~/ 60,

      'arrival_verified': _locationVerified,
      'departure_count': _departures,

      'gps_lat': _baselineLat,
      'gps_lng': _baselineLng,

      'is_success': success,
      'is_failed': !success,

      'give_up_reason': reason,

      'heartbeat_at':
      FieldValue.serverTimestamp(),

      'created_at':
      FieldValue.serverTimestamp(),
    };
  }

  // ==================================================
  // 학습 종료 및 포인트 차감
  // ==================================================

  Future<void> _finish(
      bool success,
      String reason, {
        bool interactivePayment = false,
      }) async {

    if (_finished || _finishing) return;

    // 일반 모드와 강제 모드의 전체 누적시간 기준
    if (success && _totalElapsed < 3600) {
      success = false;
      reason = '최소 학습 시간 미달';
    }

    _finishing = true;

    _clock.stop();

    final page =
    mounted ? ModalRoute.of(context) : null;

    bool finalized = false;

    try {
      _closeWarning();

      if (_user == null) {
        finalized = true;
        return;
      }

      if (interactivePayment && !success) {

        await SystemChrome
            .setPreferredOrientations([
          DeviceOrientation.portraitUp,
        ]);

        await SystemChrome
            .setEnabledSystemUIMode(
          SystemUiMode.edgeToEdge,
        );
      }

      while (!finalized) {

        if (interactivePayment && !success) {

          // 500P가 부족하면 광고 충전
          final enough =
          await _ensurePoints(_penaltyPoints);

          if (!enough) {

            // 광고 취소 시 차감 없이
            // 기존 학습 화면으로 복귀
            return;
          }

          if (!mounted) return;
        }

        final data =
        _buildFinishData(success, reason);

        final transactionResult =
        await FirebaseFirestore.instance
            .runTransaction<String>((tx) async {

          final session =
          await tx.get(_session);

          final profile =
          await tx.get(_profile);

          // 중복 종료 및 중복 차감 방지
          if (session.data()?[
          'camera_finalized'] ==
              true) {

            return 'finalized';
          }

          final balance = _parsePoint(
            profile.data()?['point'],
          );

          if (success) {

            final reward =
                (_totalElapsed ~/ 3600) * 100;

            tx.set(
              _profile,
              {
                'point': balance + reward,
              },
              SetOptions(merge: true),
            );

            tx.set(
              _session,
              {
                ...data,

                'camera_finalized': true,

                'camera_penalty_pending':
                false,

                'pending_penalty_points': 0,

                'reward_claimed': true,
                'reward_points': reward,

                'point_delta': reward,
              },
              SetOptions(merge: true),
            );

            return 'finalized';
          }

          // =======================================
          // 포인트가 부족하면 절대 차감하지 않음
          // =======================================

          if (balance < _penaltyPoints) {

            if (interactivePayment) {

              // 광고 충전 후 다른 곳에서
              // 포인트를 사용한 경우
              // 다시 잔액 충전 진행

              return 'insufficient';
            }

            // 강제 종료, 권한 오류, 시간 초과 등
            // 자동 실패 시 차감 대기 기록

            tx.set(
              _session,
              {
                ...data,

                'camera_finalized': false,

                'camera_penalty_pending':
                true,

                'pending_penalty_points':
                _penaltyPoints,

                'reward_claimed': false,
                'reward_points': 0,

                'point_delta': 0,
              },
              SetOptions(merge: true),
            );

            return 'pending';
          }

          final newBalance =
              balance - _penaltyPoints;

          // 최종 마이너스 차단
          if (newBalance < 0) {
            return 'insufficient';
          }

          tx.set(
            _profile,
            {
              'point': newBalance,
            },
            SetOptions(merge: true),
          );

          tx.set(
            _session,
            {
              ...data,

              'camera_finalized': true,

              'camera_penalty_pending':
              false,

              'pending_penalty_points': 0,

              'reward_claimed': false,
              'reward_points': 0,

              'point_delta':
              -_penaltyPoints,
            },
            SetOptions(merge: true),
          );

          return 'finalized';
        });

        if (transactionResult ==
            'insufficient') {

          if (!interactivePayment) {
            return;
          }

          // 포인트가 부족하면 다시 광고 충전
          continue;
        }

        finalized =
            transactionResult == 'finalized' ||
                transactionResult == 'pending';

        if (transactionResult == 'pending') {
          _showSnack(
            '포인트 부족으로 차감이 보류되었습니다.',
          );
        }
      }

    } catch (e) {

      debugPrint(
        '학습 종료 처리 오류: $e',
      );

      if (interactivePayment || success) {

        _showSnack(
          '저장에 실패했습니다. '
              '다시 시도해 주세요.',
        );

        return;
      }

      // 자동 실패 기록은 유지하고
      // 네트워크 오류로 포인트가 음수가
      // 되는 일을 방지

      if (_user != null) {
        try {

          await FirebaseFirestore.instance
              .runTransaction((tx) async {

            final snapshot =
            await tx.get(_session);

            if (snapshot.data()?[
            'camera_finalized'] ==
                true) {
              return;
            }

            tx.set(
              _session,
              {
                ..._buildFinishData(
                  false,
                  reason,
                ),

                'camera_penalty_pending':
                true,

                'pending_penalty_points':
                _penaltyPoints,
              },
              SetOptions(merge: true),
            );
          });

          finalized = true;

        } catch (saveError) {
          debugPrint(
            '실패 기록 저장 오류: $saveError',
          );

          _showSnack(
            '종료 기록을 저장하지 못했습니다.',
          );
        }
      }

    } finally {

      _finishing = false;

      if (finalized) {

        _finished = true;

        _clock.stop();

        _tick?.cancel();
        _monitor?.cancel();

        _closeWarning();

        if (mounted &&
            page != null &&
            page.isActive) {

          try {
            await SystemChrome
                .setPreferredOrientations([
              DeviceOrientation.portraitUp,
            ]);

            await SystemChrome
                .setEnabledSystemUIMode(
              SystemUiMode.edgeToEdge,
            );

          } catch (e) {
            debugPrint(
              '세로 화면 복구 오류: $e',
            );
          }

          if (mounted && page.isActive) {
            page.navigator?.removeRoute(
              page,
              success,
            );
          }
        }

      } else if (mounted && !_finished) {

        // 광고 취소 시 학습 화면 복구

        _lastFrame =
            _monotonic.elapsedMilliseconds;

        _lastMovement =
            _monotonic.elapsedMilliseconds;

        try {
          await SystemChrome
              .setPreferredOrientations([
            DeviceOrientation.landscapeLeft,
            DeviceOrientation.landscapeRight,
          ]);

          await SystemChrome
              .setEnabledSystemUIMode(
            SystemUiMode.immersiveSticky,
          );

          if (_ready && _foreground) {

            await _initializeCamera();
          }

        } catch (e) {
          debugPrint(
            '학습 화면 복구 실패: $e',
          );
        }

        if (_ready) {
          _startMonitoring();

          if (!_busy) {
            unawaited(_checkIntegrity());
          }
        }

        if (mounted) {
          setState(() {});
        }
      }
    }
  }

  // ==================================================
  // 앱 생명주기
  // ==================================================

  @override
  void didChangeAppLifecycleState(
      AppLifecycleState state,
      ) {

    super.didChangeAppLifecycleState(state);

    if (_finished) return;

    _foreground =
        state == AppLifecycleState.resumed;

    // 광고 재생 중에는 앱 이탈로 판단하지 않음
    if (_adShowing) {
      _clock.stop();
      return;
    }

    if (!_ready || _finishing) return;

    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached ||
        state == AppLifecycleState.hidden) {

      _clock.stop();

      unawaited(
        _finish(
          false,
          '앱 백그라운드 또는 비정상 종료',
        ),
      );

    } else if (
    state == AppLifecycleState.resumed) {

      unawaited(_checkIntegrity());
    }
  }

  // ==================================================
  // 종료 정리
  // ==================================================

  @override
  void dispose() {

    if (_ready &&
        !_finished &&
        !_finishing &&
        _user != null) {

      _finished = true;

      _clock.stop();

      unawaited(
        FirebaseFirestore.instance
            .runTransaction((tx) async {

          final snapshot =
          await tx.get(_session);

          if (snapshot.data()?[
          'camera_finalized'] ==
              true) {
            return;
          }

          tx.set(
            _session,
            {
              'is_success': false,
              'is_failed': true,

              'give_up_reason':
              '학습 화면 비정상 종료',

              'force_study_seconds': _elapsed,
              'study_seconds': _totalElapsed,
              'study_minutes':
              _totalElapsed ~/ 60,

              'camera_penalty_pending': true,

              'pending_penalty_points':
              _penaltyPoints,
            },
            SetOptions(merge: true),
          );
        }).catchError((Object e) {
          debugPrint(
            '비정상 종료 기록 오류: $e',
          );
        }),
      );
    }

    WidgetsBinding.instance.removeObserver(this);

    _tick?.cancel();
    _monitor?.cancel();

    _clock.stop();

    FlutterRingtonePlayer().stop();

    _cameraController?.dispose();
    _poseDetector?.close();

    SystemChrome.setPreferredOrientations([
      DeviceOrientation.portraitUp,
    ]);

    SystemChrome.setEnabledSystemUIMode(
      SystemUiMode.edgeToEdge,
    );

    super.dispose();
  }

  // ==================================================
  // 기존 글래스모피즘 디자인
  // ==================================================

  Widget _buildGlassmorphismContainer({
    required Widget child,
  }) {

    return ClipRRect(
      borderRadius:
      BorderRadius.circular(15),

      child: BackdropFilter(
        filter: ImageFilter.blur(
          sigmaX: 8,
          sigmaY: 8,
        ),

        child: Container(
          padding:
          const EdgeInsets.symmetric(
            horizontal: 16,
            vertical: 8,
          ),

          decoration: BoxDecoration(
            color:
            Colors.white.withOpacity(0.15),

            border: Border.all(
              color:
              Colors.white.withOpacity(0.2),
            ),
          ),

          child: child,
        ),
      ),
    );
  }

  // ==================================================
  // 강제 모드 메인 화면
  // ==================================================

  @override
  Widget build(BuildContext context) {

    if (_cameraController == null ||
        !_cameraController!
            .value.isInitialized) {

      return PopScope(
        canPop: false,

        child: Scaffold(
          backgroundColor: Colors.black,

          body: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,

              children: [

                const Icon(
                  Icons.videocam_rounded,
                  color: Color(0xFF38BDF8),
                  size: 48,
                ),

                const SizedBox(height: 12),

                const Text(
                  'STAY · 강제 모드',

                  style: TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.bold,
                    fontSize: 20,
                  ),
                ),

                const SizedBox(height: 12),

                Text(
                  _formattedTime,

                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 32,
                  ),
                ),

                const SizedBox(height: 16),

                const CircularProgressIndicator(
                  color: Color(0xFF38BDF8),
                ),

                const SizedBox(height: 12),

                const Text(
                  '카메라 및 위치 확인 중',

                  style: TextStyle(
                    color: Colors.white70,
                  ),
                ),

                TextButton(
                  onPressed: _finished ||
                      _finishing ||
                      _pointProcessing
                      ? null
                      : _cancelSession,

                  child: const Text(
                    '중도 해제',
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return PopScope(
      canPop: false,

      onPopInvokedWithResult:
          (didPop, result) {

        if (!didPop &&
            !_finishing &&
            !_pointProcessing &&
            !_adShowing) {

          _cancelSession();
        }
      },

      child: Scaffold(
        backgroundColor: Colors.black,

        body: Stack(
          children: [

            SizedBox.expand(
              child: FittedBox(
                fit: BoxFit.cover,

                child: SizedBox(
                  width: _cameraController!
                      .value
                      .previewSize!
                      .width,

                  height: _cameraController!
                      .value
                      .previewSize!
                      .height,

                  child: CameraPreview(
                    _cameraController!,
                  ),
                ),
              ),
            ),

            SafeArea(
              child: Padding(
                padding:
                const EdgeInsets.symmetric(
                  horizontal: 20,
                  vertical: 10,
                ),

                child: Row(
                  children: [

                    _buildGlassmorphismContainer(
                      child: Row(
                        children: [

                          const Icon(
                            Icons.timer_rounded,
                            color: Colors.white,
                            size: 20,
                          ),

                          const SizedBox(width: 8),

                          Text(
                            _formattedTime,

                            style:
                            const TextStyle(
                              fontSize: 20,
                              color: Colors.white,

                              fontWeight:
                              FontWeight.bold,

                              fontFeatures: [
                                FontFeature
                                    .tabularFigures(),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),

                    const Spacer(),

                    IconButton(
                      onPressed: _cameraBusy ||
                          _finished ||
                          _finishing ||
                          _pointProcessing
                          ? null
                          : _switchCamera,

                      icon: const Icon(
                        Icons.cameraswitch_rounded,
                        color: Colors.white,
                        size: 28,
                      ),
                    ),
                  ],
                ),
              ),
            ),

            Positioned(
              bottom: 30,
              right: 20,

              child:
              FloatingActionButton.extended(

                onPressed: _finished ||
                    _finishing ||
                    _pointProcessing
                    ? null
                    : _cancelSession,

                backgroundColor:
                Colors.redAccent
                    .withOpacity(0.8),

                icon: const Icon(
                  Icons.close_rounded,
                  color: Colors.white,
                ),

                label: const Text(
                  '중도 해제',

                  style: TextStyle(
                    fontWeight:
                    FontWeight.bold,
                    color: Colors.white,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
