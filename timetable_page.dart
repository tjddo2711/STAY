import 'dart:async';
import 'dart:math' as math;
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:intl/intl.dart';
import 'package:timezone/data/latest.dart' as tzdata;
import 'camera_timer_page.dart';
import 'map.dart';
import 'package:device_calendar/device_calendar.dart';
import 'package:timezone/timezone.dart' as tz;

const Color pointColor = Color(0xFF38BDF8);
const Color bgGrey = Color(0xFFF4F6F8);
const Color cardWhite = Colors.white;

const List<Color> kAppPaletteColors = [
  Color(0xFFDCEFFC), Color(0xFFB9E6FC), Color(0xFFD9E7FA),
  Color(0xFFC7F0EC), Color(0xFFE9F3FC),
];
Color _cottonColor(Color color) {
  if (kAppPaletteColors.any((c) => c.value == color.value)) return color;
  const legacy = <int, int>{0xFF91CFF1:0,0xFFEBA8BB:1,0xFFF2D29B:2,0xFFA0D8C5:3,0xFF9DBCE8:4,0xFF38BDF8:0,0xFFE57373:1,0xFF66BB6A:3,
    0xFFFF9500:2,0xFF7986CB:4,0xFF5856D6:4,0xFF4DB6AC:3,
    0xFFBA68C8:1,0xFF81C784:3,0xFFFF8A65:2,0xFFF06292:1};
  return kAppPaletteColors[legacy[color.value] ?? (color.value % kAppPaletteColors.length)];
}

class TimetablePage extends StatefulWidget {
  const TimetablePage({super.key});

  @override
  State<TimetablePage> createState() => _TimetablePageState();
}

class _TimetablePageState extends State<TimetablePage>
    with TickerProviderStateMixin, WidgetsBindingObserver {
  int _dataVersion = 0;
  static const Color _mainStayColor = Color(0xFF38BDF8);
  static const double _hourHeight = 52.0;
  static const double _timeColumnWidth = 42.0;
  static const int _initialPage = 1000;

  late PageController _pageController;
  Timer? _calendarTimer;
  int _calendarRequest = 0;
  Future<void> _calendarQueue = Future<void>.value();
  String? _calendarWarning;
  String? _loadedCalendarWeekKey;
  final Map<String, Set<String>> _verifiedCalendarsByWeek = {};
  final Set<String> _startedOccurrences = {};
  bool _isOpeningTimer = false;

  final FirebaseFirestore _firestore =
      FirebaseFirestore.instance;

  final DeviceCalendarPlugin _calendarPlugin =
  DeviceCalendarPlugin();

  final List<Map<String, dynamic>>
  _deviceCalendarAllDay = [];

  final List<Map<String, dynamic>>
  _deviceCalendarTimed = [];

  String? uid;

  late DateTime _baseMonday;

  DateTime _currentBaseMonday = DateTime.now().subtract(
    Duration(days: DateTime.now().weekday - 1),
  );

  DateTime _getWeekStart(DateTime date) {
    final normalized = DateTime(
      date.year,
      date.month,
      date.day,
    );

    return normalized.subtract(
      Duration(days: normalized.weekday % 7),
    );
  }

  List<int> _selectedRepeatDays = [];
  DateTime? _repeatEndDate;

  final List<Color> _availableColors = kAppPaletteColors;


  DateTime _normalizeEventTime(DateTime dateTime) {
    return tz.TZDateTime.from(
      dateTime,
      tz.getLocation('Asia/Seoul'),
    );
  }

  @override
  void initState() {
    super.initState();

    WidgetsBinding.instance.addObserver(this);

    _calendarTimer = Timer.periodic(const Duration(minutes: 1), (timer) {
      if (mounted) {
        setState(() {});
        _checkAndStartTimer();
      }
    });

    uid = FirebaseAuth.instance.currentUser?.uid;

    tzdata.initializeTimeZones();
    tz.setLocalLocation(tz.getLocation('Asia/Seoul'));

    _baseMonday = _getWeekStart(DateTime.now());
    _currentBaseMonday = _baseMonday;

    _pageController = PageController(initialPage: _initialPage);


    WidgetsBinding.instance.addPostFrameCallback((_) {
      _loadSamsungCalendarEvents(_currentBaseMonday);
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && mounted) {
      _loadSamsungCalendarEvents(_currentBaseMonday);
    }
  }


  final Map<String, Color> _titleColorCache = {};

  String _normalizeEventTitle(String text) {
    return text
        .replaceAll(
      RegExp(
        r'(오전|오후)?\s*\d{1,2}\s*(:\s*\d{2}|시(\s*\d{1,2}\s*분)?)',
        caseSensitive: false,
      ),
      '',
    )
        .replaceAll(
      RegExp(r'\d{1,4}[-./]\d{1,2}[-./]\d{1,4}'),
      '',
    )
        .replaceAll(
      RegExp(r'[\(\[\{]\s*\d{1,2}\s*:\s*\d{2}\s*[\)\]\}]'),
      '',
    )
        .replaceAll(
      RegExp(r'[^\w\sㄱ-ㅎㅏ-ㅣ가-힣]'),
      '',
    )
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim()
        .toLowerCase();
  }

  bool _isTitleSimilar(String title1, String title2) {
    final t1 = _normalizeEventTitle(title1);
    final t2 = _normalizeEventTitle(title2);

    if (t1.isEmpty || t2.isEmpty) {
      return title1.trim().toLowerCase() == title2.trim().toLowerCase();
    }

    if (t1 == t2) {
      return true;
    }

    final minLen = math.min(t1.length, t2.length);

    if (minLen >= 3) {
      if (t1.contains(t2) || t2.contains(t1)) {
        return true;
      }
    }

    final words1 = t1
        .split(RegExp(r'\s+'))
        .where((word) => word.isNotEmpty)
        .toSet();

    final words2 = t2
        .split(RegExp(r'\s+'))
        .where((word) => word.isNotEmpty)
        .toSet();

    if (words1.isNotEmpty && words2.isNotEmpty) {
      final intersection = words1.intersection(words2);

      for (final word in intersection) {
        if (word.length >= 2) {
          return true;
        }
      }
    }

    final maxLen = math.max(t1.length, t2.length);

    if (maxLen == 0) {
      return true;
    }

    final distance = _levenshteinDistance(t1, t2);
    final similarity = (maxLen - distance) / maxLen;

    return similarity >= 0.6;
  }

  int _levenshteinDistance(String s1, String s2) {
    if (s1 == s2) {
      return 0;
    }

    if (s1.isEmpty) {
      return s2.length;
    }

    if (s2.isEmpty) {
      return s1.length;
    }

    List<int> previous =
    List<int>.generate(s2.length + 1, (index) => index);

    List<int> current =
    List<int>.filled(s2.length + 1, 0);

    for (int i = 0; i < s1.length; i++) {
      current[0] = i + 1;

      for (int j = 0; j < s2.length; j++) {
        final cost = s1[i] == s2[j] ? 0 : 1;

        current[j + 1] = math.min(
          current[j] + 1,
          math.min(
            previous[j + 1] + 1,
            previous[j] + cost,
          ),
        );
      }

      final temp = previous;
      previous = current;
      current = temp;
    }

    return previous[s2.length];
  }

  Color _generateColorFromTitle(
      String title, [
        List<String>? existingTitles,
      ]) {
    if (title.trim().isEmpty) {
      return _mainStayColor;
    }

    final normalizedTitle = _normalizeEventTitle(title);

    if (normalizedTitle.isEmpty) {
      return _mainStayColor;
    }

    if (_titleColorCache.containsKey(normalizedTitle)) {
      return _titleColorCache[normalizedTitle]!;
    }

    for (final entry in _titleColorCache.entries) {
      if (_isTitleSimilar(normalizedTitle, entry.key)) {
        _titleColorCache[normalizedTitle] = entry.value;
        return entry.value;
      }
    }

    if (existingTitles != null) {
      for (final existingTitle in existingTitles) {
        final normalizedExisting =
        _normalizeEventTitle(existingTitle);

        if (normalizedExisting.isEmpty) {
          continue;
        }

        if (_isTitleSimilar(normalizedTitle, normalizedExisting)) {
          final existingColor =
          _titleColorCache[normalizedExisting];

          if (existingColor != null) {
            _titleColorCache[normalizedTitle] = existingColor;
            return existingColor;
          }
        }
      }
    }

    int hash = 0;

    for (final codeUnit in normalizedTitle.codeUnits) {
      hash = (hash * 31 + codeUnit) & 0xFFFFFFFF;
    }

    final color =
    kAppPaletteColors[hash.abs() % kAppPaletteColors.length];

    _titleColorCache[normalizedTitle] = color;

    return color;
  }

  int _toColorInt(
      dynamic v, [
        String? title,
        List<String>? existingTitles,
      ]) {
    if (v != null) {
      if (v is int) {
        return v;
      }

      if (v is String) {
        if (v.startsWith('0x')) {
          final parsed = int.tryParse(v);

          if (parsed != null) {
            return parsed;
          }
        }

        final parsed = int.tryParse(v);

        if (parsed != null) {
          return parsed;
        }
      }

      if (v is Color) {
        return v.value;
      }
    }

    if (title != null && title.trim().isNotEmpty) {
      return _generateColorFromTitle(
        title,
        existingTitles,
      ).value;
    }

    return _mainStayColor.value;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);

    _pageController.dispose();
    _calendarTimer?.cancel();
    _calendarRequest++;

    super.dispose();
  }

  String _p(int n) => n.toString().padLeft(2, '0');
  String _dateStr(DateTime d) => DateFormat('yyyy-MM-dd').format(d);
  DateTime _getDateFromIdx(int idx) {
    return _baseMonday.add(Duration(days: (idx - _initialPage) * 7));
  }

  double? _readScheduleCoordinate(dynamic value) {
    if (value == null) return null;

    if (value is num) {
      final double result = value.toDouble();
      return result.isFinite ? result : null;
    }

    final double? result = double.tryParse(
      value.toString().trim(),
    );

    if (result == null || !result.isFinite) {
      return null;
    }

    return result;
  }

  DateTime? _parseScheduleDateTimeForRoot(
      dynamic value,
      String dateStr,
      ) {
    if (value == null) return null;

    if (value is DateTime) {
      return _normalizeEventTime(value);
    }

    if (value is Timestamp) {
      return _normalizeEventTime(value.toDate());
    }

    final String raw = value.toString().trim();

    if (raw.isEmpty) return null;

    final DateTime? isoDateTime = DateTime.tryParse(raw);

    if (isoDateTime != null) {
      return _normalizeEventTime(isoDateTime);
    }

    final RegExp timeRegex = RegExp(
      r'^(\d{1,2}):(\d{2})(?::(\d{2}))?$',
    );

    final match = timeRegex.firstMatch(raw);

    if (match == null) {
      return null;
    }

    final int hour =
        int.tryParse(match.group(1) ?? '') ?? 0;

    final int minute =
        int.tryParse(match.group(2) ?? '') ?? 0;

    final int second =
        int.tryParse(match.group(3) ?? '') ?? 0;

    final DateTime? baseDate =
    DateTime.tryParse(dateStr);

    if (baseDate == null) {
      return null;
    }

    if (hour > 24 || minute > 59 || second > 59 ||
        (hour == 24 && (minute != 0 || second != 0))) return null;
    return tz.TZDateTime(tz.local, baseDate.year, baseDate.month,
        baseDate.day, hour, minute, second);
  }

  DateTime _repairCalendarEnd(DateTime start, DateTime? end,
      {required bool allDay, int? durationMinutes}) {
    if (end != null && end.isAfter(start)) return end;
    if (allDay) return start.add(const Duration(days: 1));
    if (end != null && end.isBefore(start) &&
        start.year == end.year && start.month == end.month &&
        start.day == end.day) {
      return end.add(const Duration(days: 1));
    }
    return start.add(Duration(minutes: math.max(1, durationMinutes ?? 1)));
  }

  DateTime? _readGridTime(Map<String, dynamic> data, String date,
      {required bool end}) {
    final keys = end
        ? ['end_datetime', 'end_time', 'endtime', 'endTime']
        : ['start_datetime', 'start_time', 'starttime', 'startTime'];
    for (final key in keys) {
      final parsed = _parseScheduleDateTimeForRoot(data[key], date);
      if (parsed != null) return parsed;
    }
    return null;
  }

  int? _storedDuration(Map<String, dynamic> data) {
    for (final key in ['duration_minutes', 'target_minutes',
      'durationMinutes', 'targetMinutes']) {
      final value = int.tryParse('${data[key] ?? ''}');
      if (value != null && value > 0) return value;
    }
    return null;
  }

  Future<void> _checkAndStartTimer() async {
    if (!mounted || _isOpeningTimer) return;
    final DateTime now = DateTime.now();
    final String todayStr = _dateStr(now);

    final todaySchedules = _deviceCalendarTimed.where(
          (schedule) =>
      schedule['dateStr']?.toString() == todayStr,
    );

    for (final schedule in todaySchedules) {
      final dynamic startValue =
          schedule['start_time'] ??
              schedule['start_datetime'] ??
              schedule['startTime'] ??
              schedule['starttime'];

      final DateTime? startTime =
      _parseScheduleDateTimeForRoot(
        startValue,
        todayStr,
      );

      if (startTime == null) {
        continue;
      }

      final bool isSameMinute =
          startTime.year == now.year &&
              startTime.month == now.month &&
              startTime.day == now.day &&
              startTime.hour == now.hour &&
              startTime.minute == now.minute;

      if (!isSameMinute) {
        continue;
      }

      final String scheduleId =
          schedule['docId']?.toString() ??
              schedule['calendar_event_id']?.toString() ??
              schedule['doc_id']?.toString() ??
              schedule['eventId']?.toString() ??
              schedule['event_id']?.toString() ??
              '';

      if (scheduleId.isEmpty) {
        continue;
      }

      final int duration =
          int.tryParse(
            schedule['duration_minutes']?.toString() ?? '',
          ) ??
              int.tryParse(
                schedule['durationMinutes']?.toString() ?? '',
              ) ??
              int.tryParse(
                schedule['target_minutes']?.toString() ?? '',
              ) ??
              int.tryParse(
                schedule['targetMinutes']?.toString() ?? '',
              ) ??
              60;

      final double? latitude =
          _readScheduleCoordinate(
            schedule['place_lat'],
          ) ??
              _readScheduleCoordinate(
                schedule['placeLat'],
              ) ??
              _readScheduleCoordinate(
                schedule['lat'],
              ) ??
              _readScheduleCoordinate(
                schedule['gps_lat'],
              ) ??
              _readScheduleCoordinate(
                schedule['gpsLat'],
              ) ??
              _readScheduleCoordinate(
                schedule['latitude'],
              );

      final double? longitude =
          _readScheduleCoordinate(
            schedule['place_lng'],
          ) ??
              _readScheduleCoordinate(
                schedule['placeLng'],
              ) ??
              _readScheduleCoordinate(
                schedule['lng'],
              ) ??
              _readScheduleCoordinate(
                schedule['gps_lng'],
              ) ??
              _readScheduleCoordinate(
                schedule['gpsLng'],
              ) ??
              _readScheduleCoordinate(
                schedule['longitude'],
              );

      final String title =
          schedule['title']?.toString() ??
              schedule['name']?.toString() ??
              '공부';

      final DateTime? endTime =
      _parseScheduleDateTimeForRoot(
        schedule['end_time'] ??
            schedule['end_datetime'] ??
            schedule['endTime'] ??
            schedule['endtime'],
        todayStr,
      );

      debugPrint('======================================');
      debugPrint('🚀 캘린더 → CameraTimerPage');
      debugPrint('sessionId : $scheduleId');
      debugPrint('title     : $title');
      debugPrint('duration  : $duration');
      debugPrint('startTime : $startTime');
      debugPrint('endTime   : $endTime');
      debugPrint('latitude  : $latitude');
      debugPrint('longitude : $longitude');
      debugPrint('======================================');

      if (!_startedOccurrences.add(scheduleId)) continue;
      _isOpeningTimer = true;
      try {
        await Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => CameraTimerPage(
              sessionId: scheduleId,
              initialLat: latitude,
              initialLng: longitude,
              durationMinutes: duration,
              startTime: startTime,
              endTime: endTime,
              title: title,
              forceMode: true,
            ),
          ),
        );
      } catch (e) {
        _startedOccurrences.remove(scheduleId);
        debugPrint('학습 화면 이동 실패: $e');
      } finally {
        _isOpeningTimer = false;
      }

      break;
    }
  }


  void _openScheduleDetail(
      Map<String, dynamic> data,
      ) {
    final Map<String, dynamic> scheduleData =
    Map<String, dynamic>.from(data);

    final bool isPlaceCleared =
        scheduleData['place_cleared'] == true &&
            (scheduleData['place_name']?.toString().trim() ?? '')
                .isEmpty;

    if (isPlaceCleared) {
      scheduleData.addAll({
        'place_name': '',
        'placeName': '',
        'place': '',
        'location_name': '',
        'locationName': '',
        'location': '',

        'place_address': '',
        'placeAddress': '',
        'address': '',

        'place_lat': null,
        'place_lng': null,
        'placeLat': null,
        'placeLng': null,

        'latitude': null,
        'longitude': null,
        'lat': null,
        'lng': null,

        'gps_lat': null,
        'gps_lng': null,
        'gpsLat': null,
        'gpsLng': null,
      });
    }

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) {
        return ScheduleDetailSheet(
          schedule: scheduleData,
          onUpdated: () async {
            await _loadSamsungCalendarEvents(
              _currentBaseMonday,
            );

            if (!mounted) return;

            setState(() {
              _dataVersion++;
            });
          },
        );
      },
    );
  }

  Future<void> _showManualTimetableSheet() async {
    final result = await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) {
        return const _TimetableAddSheet();
      },
    );

    if (result != true) {
      return;
    }

    await _loadSamsungCalendarEvents(
      _currentBaseMonday,
    );

    if (!mounted) return;

    setState(() {
      _dataVersion++;
    });
  }




  Future<void> _loadSamsungCalendarEvents(DateTime targetMonday) {
    final request = ++_calendarRequest;
    final task = _calendarQueue.then((_) async {
      if (!mounted || request != _calendarRequest) return;
      await _syncCalendarWeek(targetMonday, request);
    });
    _calendarQueue = task;
    return task;
  }

  Future<void> _syncCalendarWeek(DateTime weekStart, int request) async {
    final userId = uid;
    if (userId == null) return;
    final weekEnd = weekStart.add(const Duration(days: 7));
    final allDay = <Map<String, dynamic>>[];
    final timed = <Map<String, dynamic>>[];
    final seen = <String>{};
    var failures = 0;
    final verified = <String>{};
    try {
      final permission = await _calendarPlugin.requestPermissions();
      if (permission.data != true) throw StateError('캘린더 읽기 권한이 필요합니다.');
      final result = await _calendarPlugin.retrieveCalendars();
      final calendars = result.data;
      if (calendars == null) throw StateError('캘린더 목록을 읽지 못했습니다.');
      final ref = _firestore.collection('users').doc(userId).collection('schedules');
      for (final calendar in calendars) {
        final cid = calendar.id?.toString() ?? '';
        if (cid.isEmpty) continue;
        try {
          final response = await _calendarPlugin.retrieveEvents(calendar.id,
              RetrieveEventsParams(startDate: weekStart.subtract(const Duration(days: 2)),
                  endDate: weekEnd.add(const Duration(days: 2))));
          if (response.data == null || !response.isSuccess) { failures++; continue; }
          verified.add(cid);
          for (final event in response.data!) {
            if (event.start == null) continue;
            final rawStart = event.start!;
            final rawEnd = event.end;
            final isAllDay = event.allDay == true;
            DateTime dateOnly(DateTime d) => DateTime(d.year, d.month, d.day);
            final start = isAllDay ? dateOnly(rawStart) : _normalizeEventTime(rawStart);
            final end = _repairCalendarEnd(start,
                rawEnd == null ? null : (isAllDay ? dateOnly(rawEnd) : _normalizeEventTime(rawEnd)),
                allDay: isAllDay);
            if (!start.isBefore(weekEnd) || !end.isAfter(weekStart)) continue;
            final eid = event.eventId?.toString() ?? '';
            final title = (event.title ?? '').trim();
            final key = '${Uri.encodeComponent(cid)}_${Uri.encodeComponent(eid.isEmpty ? title : eid)}_${start.millisecondsSinceEpoch}';
            if (!seen.add(key)) continue;
            final id = 'cal_$key';
            final data = <String, dynamic>{
              'docId': id, 'calendar_id': cid, 'calendar_event_id': eid,
              'calendar_occurrence_key': key, 'is_calendar_sync': true,
              'is_device_calendar': true, 'is_all_day': isAllDay,
              'title': title.isEmpty ? '제목 없음' : title,
              'location_name': event.location ?? '',
              'dateStr': _dateStr(start), 'starttime': DateFormat('HH:mm').format(start),
              'endtime': DateFormat('HH:mm').format(end),
              'start_datetime': DateFormat('yyyy-MM-dd HH:mm:ss').format(start),
              'end_datetime': DateFormat('yyyy-MM-dd HH:mm:ss').format(end),
              'target_minutes': math.max(1, end.difference(start).inMinutes),
              'duration_minutes': math.max(1, end.difference(start).inMinutes),
              'start': start, 'end': end,
            };
            if (isAllDay) { allDay.add(data); } else { timed.add(data); }
          }
        } catch (e) { failures++; debugPrint('캘린더 $cid 조회 실패: $e'); }
      }
      if (!mounted || request != _calendarRequest) return;
      setState(() {
        _verifiedCalendarsByWeek[_dateStr(weekStart)] = verified;
        _loadedCalendarWeekKey = _dateStr(weekStart);
        _deviceCalendarAllDay..clear()..addAll(allDay);
        _deviceCalendarTimed..clear()..addAll(timed);
        _calendarWarning = failures > 0 ? '일부 캘린더 조회 실패 ($failures개)' : null;
        _dataVersion++;
      });
      final existing = await ref.get();
      final old = {for (final d in existing.docs) d.id: d.data()};
      var batch = _firestore.batch();
      var count = 0;
      Future<void> flush() async {
        if (count == 0) return;
        await batch.commit(); batch = _firestore.batch(); count = 0;
      }
      for (final event in [...allDay, ...timed]) {
        if (!mounted || request != _calendarRequest) return;
        final id = event['docId'] as String;
        final data = Map<String, dynamic>.from(event)..remove('docId')..remove('start')..remove('end');
        final previous = old[id];
        if (previous == null) {
          for (final entry in old.entries) {
            final v = entry.value;
            if (v['is_calendar_sync'] == true && v['calendar_id'] == data['calendar_id'] &&
                v['calendar_event_id'] == data['calendar_event_id'] && v['dateStr'] == data['dateStr']) {
              for (final field in ['place_name','place_address','place_lat','place_lng','latitude','longitude','force','is_forced_mode','is_alarm_enabled','ui_color']) {
                if (v.containsKey(field)) data[field] = v[field];
              }
              break;
            }
          }
        }
        batch.set(ref.doc(id), data, SetOptions(merge: true));
        if (++count >= 400) await flush();
      }
      await flush();
    } catch (e) {
      debugPrint('캘린더 동기화 실패: $e');
      if (mounted && request == _calendarRequest) setState(() { _calendarWarning = '캘린더 동기화 실패: $e'; });
    }
  }

  @override
  Widget build(BuildContext context) {
    if (uid == null) {
      return const Scaffold(
        body: Center(child: Text('로그인 필요')),
      );
    }

    final dark =
        Theme.of(context).brightness == Brightness.dark;

    final ink =
    dark ? Colors.white : const Color(0xFF203448);

    final surface =
    dark ? const Color(0xFF121212) : Colors.white;

    final end = _currentBaseMonday.add(
      const Duration(days: 6),
    );

    return Scaffold(
      backgroundColor: surface,

      appBar: AppBar(
        backgroundColor: surface,
        foregroundColor: ink,
        elevation: 0,
        surfaceTintColor: Colors.transparent,
        centerTitle: true,

        title: const Text(
          'STAY',
          style: TextStyle(
            color: _mainStayColor,
            fontSize: 28,
            fontWeight: FontWeight.w800,
          ),
        ),

        leading: IconButton(
          tooltip: '이번 주로 이동',
          icon: const Icon(Icons.calendar_month_outlined),
          onPressed: _jumpCloudToday,
        ),
        actions: [
          IconButton(
            tooltip: '캘린더 동기화',
            icon: const Icon(Icons.sync_rounded),
            onPressed: () =>
                _loadSamsungCalendarEvents(
                  _currentBaseMonday,
                ),
          ),
        ],
      ),

      floatingActionButton: FloatingActionButton(
        heroTag: 'stay_timetable_add',
        backgroundColor: _mainStayColor,
        foregroundColor: Colors.white,
        tooltip: '새 일정',
        elevation: 2,
        shape: const CircleBorder(),
        onPressed: _showManualTimetableSheet,
        child: const Icon(Icons.add_rounded),
      ),

      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 12, 12),
            child: Row(
              children: [
                Expanded(child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(DateFormat('M월').format(end),
                        style: TextStyle(color: ink, fontSize: 24, fontWeight: FontWeight.w800)),
                    const SizedBox(height: 4),
                    Text('${DateFormat('MM.dd').format(_currentBaseMonday)} – ${DateFormat('MM.dd').format(end)}',
                        style: TextStyle(color: dark ? Colors.white70 : const Color(0xFF8B9BAA), fontSize: 12)),
                  ],
                )),

              ],
            ),
          ),

          if (_calendarWarning != null)
            Padding(
              padding: const EdgeInsets.all(8),
              child: Text(
                _calendarWarning!,
                style: const TextStyle(
                  color: Colors.orange,
                  fontSize: 12,
                ),
              ),
            ),

          _buildWeekdayHeader(),

          Divider(
            height: 1,
            color: dark
                ? const Color(0xFF334155)
                : const Color(0xFFEAF0F5),
          ),

          Expanded(
            child: PageView.builder(
              controller: _pageController,

              onPageChanged: (idx) {
                final week = _getDateFromIdx(idx);

                setState(() {
                  _currentBaseMonday = week;
                });

                _loadSamsungCalendarEvents(week);
              },

              itemBuilder: (_, idx) {
                return _buildGridScroll(
                  _getDateFromIdx(idx),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  void _moveCloudWeek(int offset) {
    if (!_pageController.hasClients) return;
    final page = (_pageController.page ?? _initialPage.toDouble()).round() + offset;
    if (page < 0) return;
    _pageController.animateToPage(page, duration: const Duration(milliseconds: 220), curve: Curves.easeOut);
  }

  void _jumpCloudToday() {
    if (!_pageController.hasClients) return;
    final week = _getWeekStart(DateTime.now());
    final target = _initialPage + week.difference(_baseMonday).inDays ~/ 7;
    if (target < 0) return;
    if ((_pageController.page ?? -1).round() == target) {
      _loadSamsungCalendarEvents(week);
    } else {
      _pageController.jumpToPage(target);
    }
  }

  Widget _buildWeekdayHeader() {
    final dark =
        Theme.of(context).brightness == Brightness.dark;

    final today = _dateStr(DateTime.now());

    const labels = [
      '일', '월', '화', '수', '목', '금', '토'
    ];

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Row(
        children: [
          const SizedBox(width: _timeColumnWidth),

          ...List.generate(7, (i) {
            final day = _currentBaseMonday.add(
              Duration(days: i),
            );

            final selected = _dateStr(day) == today;

            final color = i == 0
                ? const Color(0xFFE57373)
                : i == 6
                ? const Color(0xFF38BDF8)
                : dark
                ? Colors.white70
                : const Color(0xFF8B9BAA);

            return Expanded(
              child: Column(
                children: [
                  Text(
                    labels[i],
                    style: TextStyle(
                      color: color,
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                    ),
                  ),

                  const SizedBox(height: 5),

                  Container(
                    width: 30,
                    height: 30,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: selected
                          ? _mainStayColor
                          : Colors.transparent,
                      shape: BoxShape.circle,
                    ),
                    child: Text(
                      '${day.day}',
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                        color: selected
                            ? Colors.white
                            : dark
                            ? Colors.white
                            : const Color(0xFF203448),
                      ),
                    ),
                  ),
                ],
              ),
            );
          }),
        ],
      ),
    );
  }


  Widget _buildGridScroll(DateTime monday) {
    return StreamBuilder<QuerySnapshot>(
      stream: _firestore
          .collection('users')
          .doc(uid)
          .collection('schedules')
          .snapshots(),
      builder: (context, snapshot) {
        final weekEnd = monday.add(const Duration(days: 7));
        final weekKey = _dateStr(monday);
        final hasLiveWeek = _loadedCalendarWeekKey == weekKey;
        final live = hasLiveWeek
            ? [..._deviceCalendarTimed, ..._deviceCalendarAllDay]
            : <Map<String, dynamic>>[];
        final db = <Map<String, dynamic>>[];
        for (final doc in snapshot.data?.docs ?? <QueryDocumentSnapshot>[]) {
          final raw = doc.data();
          if (raw is! Map<String, dynamic>) continue;
          final data = <String, dynamic>{...raw, 'docId': doc.id};
          final date = (data['dateStr'] ?? data['date_str'])?.toString() ?? '';
          final start = _readGridTime(data, date, end: false);
          if (start == null) continue;
          final rawEnd = _readGridTime(data, date, end: true);
          final end = _repairCalendarEnd(start, rawEnd,
              allDay: data['is_all_day'] == true,
              durationMinutes: _storedDuration(data) ?? 60);
          data['start'] = start; data['end'] = end;
          db.add(data);
        }
        final merged = <Map<String, dynamic>>[];
        final used = <String>{};
        for (final event in live) {
          final id = event['docId'].toString();
          final matches = db.where((d) => d['docId'] == id ||
              (d['is_calendar_sync'] == true && d['calendar_id'] == event['calendar_id'] &&
                  d['calendar_event_id'] == event['calendar_event_id'] && d['dateStr'] == event['dateStr'] && d['starttime'] == event['starttime'])).toList();
          used.addAll(matches.map((d) => d['docId'].toString()));
          final exact = matches.where((d) => d['docId'] == id).toList();
          merged.add({... (exact.isNotEmpty ? exact.first : matches.isNotEmpty ? matches.first : <String, dynamic>{}), ...event});
        }
        merged.addAll(db.where((d) => !used.contains(d['docId'].toString()) &&
            !(d['is_calendar_sync'] == true && hasLiveWeek &&
                (_verifiedCalendarsByWeek[weekKey]?.contains(d['calendar_id']?.toString()) ?? false))));
        final allDay = <Map<String, dynamic>>[];
        final mergedSchedules = <Map<String, dynamic>>[];
        for (final data in merged) {
          final start = data['start'] as DateTime;
          final end = data['end'] as DateTime;
          if (!start.isBefore(weekEnd) || !end.isAfter(monday)) continue;
          if (data['is_all_day'] == true) { allDay.add(data); continue; }
          for (var i = 0; i < 7; i++) {
            final gridDay = monday.add(Duration(days: i));
            final day = tz.TZDateTime(tz.local, gridDay.year, gridDay.month, gridDay.day);
            final next = tz.TZDateTime(tz.local, day.year, day.month, day.day + 1);
            final a = start.isBefore(day) ? day : start;
            final b = end.isAfter(next) ? next : end;
            if (!b.isAfter(a)) continue;
            final startMinute = a.difference(day).inMinutes.clamp(0, 1439).toInt();
            final endMinute = ((b.difference(day).inMilliseconds + 59999) ~/ 60000)
                .clamp(startMinute + 1, 1440).toInt();
            mergedSchedules.add({...data,
              '_displayDateStr': _dateStr(gridDay),
              '_displayStartTime': DateFormat('HH:mm').format(a),
              '_displayEndTime': b.isAtSameMomentAs(next) ? '24:00' : DateFormat('HH:mm').format(b),
              'layoutStart': startMinute,
              'layoutEnd': endMinute,
              'ui_color': _toColorInt(data['ui_color'], data['title']?.toString()),
            });
          }
        }
        final contentHeight = 24 * _hourHeight;

        return SingleChildScrollView(

          physics: const BouncingScrollPhysics(),
          child: Column(
            children: [
              _buildAllDayWeeklyBar(monday, allDay),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _buildTimelineGuide(),
                  ...List.generate(7, (i) {
                    final targetDate =
                    _dateStr(monday.add(Duration(days: i)));

                    final dayDocs = mergedSchedules
                        .where((d) => d['_displayDateStr'] == targetDate)
                        .toList();

                    return Expanded(
                      child: SizedBox(
                        height: contentHeight,
                        child: _buildDayStack(dayDocs, monday.add(Duration(days: i))),
                      ),
                    );
                  }),
                ],
              ),
            ],
          ),
        );
      },
    );
  }
  List<Map<String, dynamic>> _layoutDayEvents(List<Map<String, dynamic>> events) {
    int minute(dynamic value) {
      final parts = value.toString().split(':');
      return (int.tryParse(parts.first) ?? 0) * 60 +
          (parts.length > 1 ? int.tryParse(parts[1]) ?? 0 : 0);
    }
    final sorted = events.map((e) {
      final start = (e['layoutStart'] as int? ?? minute(e['starttime']))
          .clamp(0, 1439).toInt();
      final end = (e['layoutEnd'] as int? ?? minute(e['endtime']))
          .clamp(start + 1, 1440).toInt();
      final minMinutes = (20 / _hourHeight * 60).ceil();
      final visualStart = math.min(start, 1440 - minMinutes);
      final visualEnd = math.min(1440, math.max(end, visualStart + minMinutes));
      return <String, dynamic>{...e,
        'layoutStart': visualStart, 'layoutEnd': visualEnd,
      };
    }).toList()..sort((a,b) => (a['layoutStart'] as int).compareTo(b['layoutStart'] as int));
    final group = <Map<String, dynamic>>[];
    final ends = <int>[];
    int groupEnd = -1;
    void finishGroup() {
      for (final e in group) {
        e['laneCount'] = ends.length;
        int span = 1;
        for (int lane = (e['lane'] as int) + 1; lane < ends.length; lane++) {
          if (group.any((other) => other['lane'] == lane &&
              (other['layoutStart'] as int) < (e['layoutEnd'] as int) &&
              (other['layoutEnd'] as int) > (e['layoutStart'] as int))) break;
          span++;
        }
        e['laneSpan'] = span;
      }
      group.clear(); ends.clear();
    }
    for (final e in sorted) {
      final start = e['layoutStart'] as int;
      final end = e['layoutEnd'] as int;
      if (group.isNotEmpty && start >= groupEnd) { finishGroup(); groupEnd = -1; }
      int lane = ends.indexWhere((v) => v <= start);
      if (lane < 0) { lane = ends.length; ends.add(end); } else { ends[lane] = end; }
      e['lane'] = lane;
      group.add(e);
      groupEnd = math.max(groupEnd, end);
    }
    finishGroup();
    return sorted;
  }

  List<Map<String, dynamic>> _layoutAllDayEvents(
      List<Map<String, dynamic>> events,
      DateTime monday,
      ) {
    final List<Map<String, dynamic>> normalized = [];

    final weekStart = DateTime(
      monday.year,
      monday.month,
      monday.day,
    );

    for (final e in events) {
      final DateTime start = e['start'];
      final DateTime end = e['end'];

      final startDate = DateTime(
        start.year,
        start.month,
        start.day,
      );

      final endDate = DateTime(
        end.year,
        end.month,
        end.day,
      );

      final bool endIsMidnight =
          end.hour == 0 &&
              end.minute == 0 &&
              end.second == 0;

      final lastDate = endIsMidnight &&
          endDate.isAfter(startDate)
          ? endDate.subtract(const Duration(days: 1))
          : endDate;

      final weekEnd = weekStart.add(const Duration(days: 6));

      if (lastDate.isBefore(weekStart) ||
          startDate.isAfter(weekEnd)) {
        continue;
      }

      final visibleStart =
      startDate.isBefore(weekStart) ? weekStart : startDate;

      final visibleEnd =
      lastDate.isAfter(weekEnd) ? weekEnd : lastDate;

      final int startOffset =
          visibleStart.difference(weekStart).inDays;

      final int endOffset =
          visibleEnd.difference(weekStart).inDays;

      normalized.add({
        ...e,
        'startIndex': startOffset.clamp(0, 6),
        'endIndex': endOffset.clamp(0, 6),
      });
    }

    normalized.sort(
          (a, b) => a['startIndex'].compareTo(b['startIndex']),
    );

    final List<List<Map<String, dynamic>>> lanes = [];

    for (final event in normalized) {
      bool placed = false;

      for (int i = 0; i < lanes.length; i++) {
        final bool conflict = lanes[i].any((existing) =>
        !(event['endIndex'] < existing['startIndex'] ||
            event['startIndex'] > existing['endIndex']));

        if (!conflict) {
          event['lane'] = i;
          lanes[i].add(event);
          placed = true;
          break;
        }
      }

      if (!placed) {
        event['lane'] = lanes.length;
        lanes.add([event]);
      }
    }

    return normalized;
  }

  Widget _buildAllDayWeeklyBar(
      DateTime monday, List<Map<String, dynamic>> allDay,
      ) {
    final bool isDark =
        Theme.of(context).brightness == Brightness.dark;

    final Color backgroundColor =
    isDark
        ? const Color(0xFF121212)
        : Colors.white;

    return LayoutBuilder(
      builder: (context, constraints) {
        final double totalWidth =
            constraints.maxWidth;

        final double dayWidth =
            (totalWidth - _timeColumnWidth) / 7;

        final layout =
        _layoutAllDayEvents(
          allDay,
          monday,
        );

        const double itemHeight = 22;
        const double gap = 4;

        int maxLane = 0;

        for (final e in layout) {
          final int lane = e['lane'] as int;

          if (lane > maxLane) {
            maxLane = lane;
          }
        }

        final double dynamicHeight =
        layout.isEmpty
            ? 0
            : ((maxLane + 1) *
            (itemHeight + gap)) +
            10;

        return Container(
          color: backgroundColor,
          child: SizedBox(
            height: dynamicHeight,
            child: Stack(
              children: layout.map(
                    (e) {
                  final int start =
                  e['startIndex'];

                  final int end =
                  e['endIndex'];

                  final int lane =
                      e['lane'] ?? 0;

                  final title =
                      e['title'] ?? "";

                  final colorVal =
                  _toColorInt(
                    e['ui_color'],
                    title,
                  );

                  return Positioned(
                    left:
                    _timeColumnWidth +
                        (start * dayWidth),
                    width:
                    ((end - start + 1) *
                        dayWidth) -
                        2.0,
                    top:
                    lane *
                        (itemHeight + gap),
                    height: itemHeight,
                    child: GestureDetector(
                      onTap: () =>
                          _openScheduleDetail(e),
                      child: Container(
                        decoration:
                        BoxDecoration(
                          color: _cottonColor(Color(colorVal)),
                          borderRadius:
                          BorderRadius.circular(
                            4,
                          ),
                        ),
                        padding:
                        const EdgeInsets.symmetric(
                          horizontal: 4,
                          vertical: 2,
                        ),
                        alignment:
                        Alignment.topLeft,
                        child: Text(
                          title,
                          maxLines: 1,
                          overflow:
                          TextOverflow.ellipsis,
                          style:
                          const TextStyle(
                            fontSize: 10,
                            color: Color(0xFF294454),
                            fontWeight:
                            FontWeight.bold,
                            height: 1.1,
                          ),
                        ),
                      ),
                    ),
                  );
                },
              ).toList(),
            ),
          ),
        );
      },
    );
  }
  Widget _buildTimelineGuide() {
    final bool isDark =
        Theme.of(context).brightness == Brightness.dark;

    final Color timeTextColor =
    isDark ? Colors.white70 : const Color(0xFF8B9BAA);

    return Column(
      children: List.generate(
        24,
            (i) => Container(
          height: _hourHeight,
          width: _timeColumnWidth,
          alignment: Alignment.topCenter,
          padding: const EdgeInsets.only(top: 8),
          child: Text(
            "${_p(i)}:00",
            style: TextStyle(
              fontSize: 11,
              color: timeTextColor,
              fontWeight: FontWeight.w800,
            ),
          ),
        ),
      ),
    );
  }
  Widget _buildDayStack(List<Map<String, dynamic>> dayDocs, DateTime day) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final grid = dark ? const Color(0xFF283747) : const Color(0xFFEAF0F5);
    final now = DateTime.now();
    final isToday = DateUtils.isSameDay(day, now);
    final layout = _layoutDayEvents(dayDocs);
    return LayoutBuilder(builder: (context, constraints) {
      final width = constraints.maxWidth;
      return Stack(clipBehavior: Clip.hardEdge, children: [
        Column(children: List.generate(24, (i) => Container(height: _hourHeight,
            decoration: BoxDecoration(color: isToday ? _mainStayColor.withOpacity(dark ? .10 : .065) : Colors.transparent,
                border: Border(bottom: BorderSide(color: grid), right: BorderSide(color: grid)))))),
        ...layout.map((data) {
          final top = (data['layoutStart'] as int) / 60 * _hourHeight;
          final height = ((data['layoutEnd'] as int) - (data['layoutStart'] as int)) / 60 * _hourHeight;
          final unit = width / (data['laneCount'] as int);
          final cardWidth = unit * (data['laneSpan'] as int);
          final title = (data['title'] ?? '').toString();
          final location = (data['place_name'] ?? data['location_name'] ?? data['location'] ?? '').toString().trim();
          final color = _cottonColor(Color(_toColorInt(data['ui_color'], title)));
          final h = math.max(1.0, height - 1);
          final w = math.max(1.0, cardWidth - 2);
          final ink = const Color(0xFF203448);
          return Positioned(top: top, left: (data['lane'] as int) * unit + 1, width: w, height: h,
              child: GestureDetector(onTap: () => _openScheduleDetail(data), child: Container(
                clipBehavior: Clip.hardEdge,
                decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(7)),
                child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Expanded(child: LayoutBuilder(builder: (context, c) {
                    if (c.maxHeight < 12 || c.maxWidth < 5) return const SizedBox.shrink();
                    final showTime = h >= 46 && w >= 40;
                    final showLocation = h >= 78 && w >= 40 && location.isNotEmpty;
                    return Padding(padding: EdgeInsets.symmetric(horizontal: w >= 30 ? 3 : 1, vertical: h >= 20 ? 3 : 0), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      if (showTime) Text('${data['_displayStartTime'] ?? data['starttime']}', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 9, color: ink.withOpacity(.7), height: 1.1)),
                      Flexible(child: Text(title, maxLines: math.max(1, ((h - (showTime ? 12 : 0) - (showLocation ? 12 : 0) - 6) / 12).floor()), overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 10, height: 1.15, fontWeight: FontWeight.w700, color: ink))),
                      if (showLocation) Text(location, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 9, height: 1.1, color: ink.withOpacity(.65))),
                    ]));
                  })),
                ]),
              )));
        }),
        if (isToday) Positioned(
          top: (now.hour + now.minute / 60) * _hourHeight,
          left: 0, right: 0,
          child: IgnorePointer(child: Row(children: [
            Container(width: 6, height: 6, decoration: const BoxDecoration(color: _mainStayColor, shape: BoxShape.circle)),
            Expanded(child: Container(height: 1.5, color: _mainStayColor)),
          ])),
        ),
      ]);
    });
  }
}


class _TimetableAddSheet extends StatefulWidget {
  const _TimetableAddSheet();

  @override
  State<_TimetableAddSheet> createState() => _TimetableAddSheetState();
}

class _TimetableAddSheetState extends State<_TimetableAddSheet> {
  bool _isSubmitting = false;
  static const Color _mainStayColor = Color(0xFF38BDF8);
  List<int> _selectedRepeatDays = [];
  DateTime? _repeatEndDate;
  final List<Color> _availableColors = kAppPaletteColors;

  Color _generateColorFromTitle(String title) {
    if (title.isEmpty) return _mainStayColor;
    int hash = 0;
    for (var c in title.trim().toLowerCase().codeUnits) {
      hash = (hash * 31 + c) & 0xFFFFFFFF;
    }
    return _availableColors[hash.abs() % _availableColors.length];
  }

  late final List<Map<String, dynamic>> _editingItems = [
    {
      'title': '',
      'subject': '',
      'dateStr': DateFormat('yyyy-MM-dd').format(DateTime.now()),
      'starttime': '09:00',
      'endtime': '10:00',
      'location_name': '',
      'place_address': '',
      'place_type': '기타',
      'latitude': null,
      'longitude': null,
      'ui_color': _mainStayColor.value,
      'is_alarm_enabled': true,
      'is_all_day': false,
    }
  ];

  Future<void> _openMapSelection(
      Map<String, dynamic> item,
      ) async {
    final DateTime targetDate =
        DateTime.tryParse(
          item['dateStr']?.toString() ?? '',
        ) ??
            DateTime.now();

    final result = await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => MapSelectionPage(
          startTime: const TimeOfDay(
            hour: 9,
            minute: 0,
          ),
          duration: 60,
          selectedDate: targetDate,
          isFromCalendar: true,
          title: item['title']?.toString() ?? '',
          colorValue:
          item['ui_color'] is int
              ? item['ui_color'] as int
              : const Color(0xFF38BDF8).value,
        ),
      ),
    );

    if (!mounted || result == null) return;

    if (result is! Map) {
      debugPrint('❌ MapSelectionPage 결과가 Map이 아닙니다.');
      debugPrint('result = $result');
      return;
    }

    final dynamic rawLocation = result['location'];

    if (rawLocation is! Map) {
      debugPrint('❌ location 데이터가 없습니다.');
      debugPrint('result = $result');
      return;
    }

    final String placeName =
        rawLocation['name']?.toString() ?? '';

    final String placeAddress =
        rawLocation['address']?.toString() ?? '';

    final double? latitude =
    double.tryParse(
      rawLocation['latitude']?.toString() ?? '',
    );

    final double? longitude =
    double.tryParse(
      rawLocation['longitude']?.toString() ?? '',
    );

    debugPrint('========== 장소 선택 ==========');
    debugPrint('name: $placeName');
    debugPrint('address: $placeAddress');
    debugPrint('latitude: $latitude');
    debugPrint('longitude: $longitude');

    setState(() {
      item['place_name'] = placeName;
      item['place_address'] = placeAddress;
      item['place_lat'] = latitude;
      item['place_lng'] = longitude;

      item['location_name'] = placeName;
      item['location'] = placeName;
    });

    debugPrint('✅ 장소가 화면 데이터에 반영되었습니다.');
  }

  Future<DateTime?> _showCustomDatePicker(
      DateTime initialDate,
      ) async {
    DateTime tempDate = initialDate;

    return showDialog<DateTime>(
      context: context,
      builder: (context) {
        final bool isDark =
            Theme.of(context).brightness ==
                Brightness.dark;

        final Color dialogBackground =
        isDark
            ? const Color(0xFF121212)
            : Colors.white;

        final Color textColor =
        isDark
            ? Colors.white
            : Colors.black87;

        final Color cancelColor =
        isDark
            ? Colors.white70
            : Colors.grey;

        return Dialog(
          backgroundColor: dialogBackground,
          shape: RoundedRectangleBorder(
            borderRadius:
            BorderRadius.circular(20),
          ),
          child: Container(
            padding: const EdgeInsets.all(16),
            width: 320,
            decoration: BoxDecoration(
              color: dialogBackground,
              borderRadius:
              BorderRadius.circular(20),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  "날짜 선택",
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.bold,
                    color: textColor,
                  ),
                ),

                const SizedBox(height: 12),

                SizedBox(
                  height: 320,
                  child: CalendarDatePicker(
                    initialDate: tempDate,
                    firstDate: DateTime(2025),
                    lastDate: DateTime(2035),
                    onDateChanged: (picked) {
                      tempDate = picked;
                    },
                  ),
                ),

                Row(
                  mainAxisAlignment:
                  MainAxisAlignment.end,
                  children: [
                    TextButton(
                      onPressed: () =>
                          Navigator.pop(
                            context,
                            null,
                          ),
                      child: Text(
                        "취소",
                        style: TextStyle(
                          color: cancelColor,
                        ),
                      ),
                    ),

                    ElevatedButton(
                      style:
                      ElevatedButton.styleFrom(
                        backgroundColor:
                        _mainStayColor,
                      ),
                      onPressed: () =>
                          Navigator.pop(
                            context,
                            tempDate,
                          ),
                      child: const Text(
                        "확인",
                        style: TextStyle(
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Future<String?> _showCustomTimePicker(
      String initialTimeStr,
      ) async {
    final parts = initialTimeStr.split(':');

    int selectedHour =
    parts.isNotEmpty
        ? int.tryParse(parts[0]) ?? 9
        : 9;

    int selectedMinute =
    parts.length > 1
        ? int.tryParse(parts[1]) ?? 0
        : 0;

    selectedHour = selectedHour.clamp(0, 23);
    selectedMinute =
        (selectedMinute ~/ 5) * 5;

    return showDialog<String>(
      context: context,
      builder: (dialogContext) {
        final isDark =
            Theme.of(dialogContext).brightness ==
                Brightness.dark;

        final dialogBackground = isDark
            ? const Color(0xFF121212)
            : Colors.white;

        final textColor = isDark
            ? Colors.white
            : Colors.black87;

        final iconColor = isDark
            ? Colors.white
            : Colors.black87;

        final cancelColor = isDark
            ? Colors.white70
            : Colors.grey;

        return StatefulBuilder(
          builder: (
              context,
              setDialogState,
              ) {
            final formattedHour =
            selectedHour
                .toString()
                .padLeft(2, '0');

            final formattedMinute =
            selectedMinute
                .toString()
                .padLeft(2, '0');

            return Dialog(
              backgroundColor: dialogBackground,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(24),
              ),
              child: Container(
                width: 300,
                padding: const EdgeInsets.all(24),
                decoration: BoxDecoration(
                  color: dialogBackground,
                  borderRadius: BorderRadius.circular(24),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      '시간 선택',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                        color: textColor,
                      ),
                    ),

                    const SizedBox(height: 20),

                    Row(
                      mainAxisAlignment:
                      MainAxisAlignment.center,
                      children: [
                        Column(
                          children: [
                            IconButton(
                              icon: Icon(
                                Icons.keyboard_arrow_up,
                                color: iconColor,
                              ),
                              onPressed: () {
                                setDialogState(() {
                                  selectedHour =
                                      (selectedHour + 1) % 24;
                                });
                              },
                            ),
                            Text(
                              formattedHour,
                              style: TextStyle(
                                fontSize: 24,
                                fontWeight: FontWeight.bold,
                                color: textColor,
                              ),
                            ),
                            IconButton(
                              icon: Icon(
                                Icons.keyboard_arrow_down,
                                color: iconColor,
                              ),
                              onPressed: () {
                                setDialogState(() {
                                  selectedHour =
                                      (selectedHour - 1 + 24) % 24;
                                });
                              },
                            ),
                          ],
                        ),

                        Text(
                          ':',
                          style: TextStyle(
                            fontSize: 24,
                            fontWeight: FontWeight.bold,
                            color: textColor,
                          ),
                        ),

                        Column(
                          children: [
                            IconButton(
                              icon: Icon(
                                Icons.keyboard_arrow_up,
                                color: iconColor,
                              ),
                              onPressed: () {
                                setDialogState(() {
                                  selectedMinute =
                                      (selectedMinute + 5) % 60;
                                });
                              },
                            ),
                            Text(
                              formattedMinute,
                              style: TextStyle(
                                fontSize: 24,
                                fontWeight: FontWeight.bold,
                                color: textColor,
                              ),
                            ),
                            IconButton(
                              icon: Icon(
                                Icons.keyboard_arrow_down,
                                color: iconColor,
                              ),
                              onPressed: () {
                                setDialogState(() {
                                  selectedMinute =
                                      (selectedMinute - 5 + 60) % 60;
                                });
                              },
                            ),
                          ],
                        ),
                      ],
                    ),

                    const SizedBox(height: 24),

                    Row(
                      mainAxisAlignment:
                      MainAxisAlignment.end,
                      children: [
                        TextButton(
                          onPressed: () {
                            Navigator.pop(
                              dialogContext,
                              null,
                            );
                          },
                          child: Text(
                            '취소',
                            style: TextStyle(
                              color: cancelColor,
                            ),
                          ),
                        ),

                        ElevatedButton(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: _mainStayColor,
                          ),
                          onPressed: () {
                            Navigator.pop(
                              dialogContext,
                              '$formattedHour:$formattedMinute',
                            );
                          },
                          child: const Text(
                            '확인',
                            style: TextStyle(
                              color: Colors.white,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }


  void _showRepeatDayPicker() async {
    final baseDate =
        DateTime.tryParse(
          _editingItems.first['dateStr']?.toString() ?? '',
        ) ??
            DateTime.now();

    final normalizedBaseDate = DateTime(
      baseDate.year,
      baseDate.month,
      baseDate.day,
    );

    List<int> tempSelectedDays =
    List<int>.from(_selectedRepeatDays);

    DateTime tempEndDate =
        _repeatEndDate ??
            normalizedBaseDate;

    const days = [
      '월',
      '화',
      '수',
      '목',
      '금',
      '토',
      '일',
    ];

    await showDialog(
      context: context,
      builder: (dialogContext) {
        return StatefulBuilder(
          builder: (
              context,
              setDialogState,
              ) {
            final isValid =
                tempSelectedDays.isNotEmpty &&
                    !tempEndDate.isBefore(
                      normalizedBaseDate,
                    );

            return AlertDialog(
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(20),
              ),
              title: const Text(
                '반복 요일 선택',
                style: TextStyle(
                  fontWeight: FontWeight.bold,
                  fontSize: 18,
                ),
              ),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment:
                CrossAxisAlignment.start,
                children: [
                  const Text(
                    '반복할 요일',
                    style: TextStyle(
                      fontWeight: FontWeight.bold,
                    ),
                  ),

                  const SizedBox(height: 12),

                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: List.generate(
                      7,
                          (index) {
                        final dayIndex = index + 1;
                        final selected =
                        tempSelectedDays.contains(
                          dayIndex,
                        );

                        return FilterChip(
                          label: Text(days[index]),
                          selected: selected,
                          selectedColor:
                          _mainStayColor.withOpacity(0.3),
                          checkmarkColor:
                          _mainStayColor,
                          onSelected: (value) {
                            setDialogState(() {
                              if (value) {
                                if (!tempSelectedDays
                                    .contains(dayIndex)) {
                                  tempSelectedDays
                                      .add(dayIndex);
                                }
                              } else {
                                tempSelectedDays
                                    .remove(dayIndex);
                              }

                              tempSelectedDays.sort();
                            });
                          },
                        );
                      },
                    ),
                  ),

                  const SizedBox(height: 24),

                  const Text(
                    '반복 기간',
                    style: TextStyle(
                      fontWeight: FontWeight.bold,
                    ),
                  ),

                  const SizedBox(height: 10),

                  InkWell(
                    borderRadius:
                    BorderRadius.circular(14),
                    onTap: () async {
                      final picked =
                      await _showCustomDatePicker(
                        tempEndDate,
                      );

                      if (picked == null) return;

                      final normalized = DateTime(
                        picked.year,
                        picked.month,
                        picked.day,
                      );

                      if (normalized.isBefore(
                        normalizedBaseDate,
                      )) {
                        _showSnack(
                          '시작일 이후의 날짜를 선택해주세요.',
                        );
                        return;
                      }

                      setDialogState(() {
                        tempEndDate = normalized;
                      });
                    },
                    child: Container(
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 14,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.grey.shade100,
                        borderRadius:
                        BorderRadius.circular(14),
                      ),
                      child: Row(
                        children: [
                          const Icon(
                            Icons.calendar_today_outlined,
                            color: Colors.grey,
                            size: 20,
                          ),

                          const SizedBox(width: 12),

                          Expanded(
                            child: Text(
                              '${DateFormat(
                                'yyyy년 M월 d일 (E)',
                                'ko_KR',
                              ).format(tempEndDate)}까지',
                              style: const TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ),

                          const Icon(
                            Icons.chevron_right,
                            color: Colors.grey,
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
              actions: [
                TextButton(
                  onPressed: () {
                    Navigator.pop(dialogContext);
                  },
                  child: const Text(
                    '취소',
                    style: TextStyle(
                      color: Colors.grey,
                    ),
                  ),
                ),

                ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: isValid
                        ? _mainStayColor
                        : Colors.grey,
                  ),
                  onPressed: !isValid
                      ? null
                      : () {
                    setState(() {
                      _selectedRepeatDays =
                      List<int>.from(
                        tempSelectedDays,
                      );

                      _repeatEndDate =
                          tempEndDate;
                    });

                    Navigator.pop(
                      dialogContext,
                    );
                  },
                  child: const Text(
                    '확인',
                    style: TextStyle(
                      color: Colors.white,
                    ),
                  ),
                ),
              ],
            );
          },
        );
      },
    );
  }


  Future<void> _submitSchedules() async {
    if (!mounted || _isSubmitting) return;
    final uid =
        FirebaseAuth.instance.currentUser?.uid;

    if (uid == null) {
      _showSnack('로그인이 필요합니다.');
      return;
    }

    _isSubmitting = true;
    try {
      final firestore =
          FirebaseFirestore.instance;

      final schedulesRef = firestore
          .collection('users')
          .doc(uid)
          .collection('schedules');

      final batch = firestore.batch();

      DateTime makeDateTime(
          DateTime date,
          String time,
          ) {
        final parts = time.split(':');

        final hour =
        parts.isNotEmpty
            ? int.tryParse(parts[0]) ?? 0
            : 0;

        final minute =
        parts.length > 1
            ? int.tryParse(parts[1]) ?? 0
            : 0;

        return DateTime(
          date.year,
          date.month,
          date.day,
          hour == 24 && minute == 0 ? 24 : hour.clamp(0, 23),
          minute.clamp(0, 59),
        );
      }

      for (final item in _editingItems) {
        final title =
        (item['title'] ?? '')
            .toString()
            .trim();

        if (title.isEmpty) {
          _showSnack('일정 제목을 입력해주세요.');
          return;
        }

        final subject =
        (item['subject'] ?? '')
            .toString()
            .trim();

        final placeName =
        (
            item['place_name'] ??
                item['location_name'] ??
                item['location'] ??
                ''
        )
            .toString()
            .trim();

        final placeAddress =
        (item['place_address'] ?? '')
            .toString()
            .trim();

        final latitude =
            item['place_lat'] ??
                item['latitude'];

        final longitude =
            item['place_lng'] ??
                item['longitude'];

        final placeDistance =
        item['place_distance'];

        final uiColor =
        _toColorInt(item['ui_color']);

        final force =
            item['is_forced_mode'] == true;

        final alarmEnabled =
            item['is_alarm_enabled'] != false;

        final isAllDay =
            item['is_all_day'] == true;

        final startTime =
        (item['starttime'] ?? '09:00')
            .toString();

        final endTime =
        (item['endtime'] ?? '10:00')
            .toString();

        final baseDate =
            DateTime.tryParse(
              (item['dateStr'] ?? '')
                  .toString(),
            ) ??
                DateTime.now();

        final normalizedBaseDate =
        DateTime(
          baseDate.year,
          baseDate.month,
          baseDate.day,
        );

        final selectedEndDate = DateTime.tryParse(
          item['endDateStr']?.toString() ?? '',
        ) ?? normalizedBaseDate;
        final dayOffset = DateTime.utc(
          selectedEndDate.year, selectedEndDate.month, selectedEndDate.day,
        ).difference(DateTime.utc(
          normalizedBaseDate.year, normalizedBaseDate.month, normalizedBaseDate.day,
        )).inDays;

        if (dayOffset < 0) {
          _showSnack('종료 날짜는 시작 날짜보다 빠를 수 없습니다.');
          return;
        }

        final isRepeating =
            _selectedRepeatDays.isNotEmpty &&
                _repeatEndDate != null;

        final List<DateTime> targetDates = [];

        if (isRepeating) {
          final endDate = DateTime(
            _repeatEndDate!.year,
            _repeatEndDate!.month,
            _repeatEndDate!.day,
          );

          var current =
              normalizedBaseDate;

          while (!current.isAfter(endDate)) {
            if (_selectedRepeatDays
                .contains(current.weekday)) {
              targetDates.add(current);
            }

            current = current.add(
              const Duration(days: 1),
            );
          }
        } else {
          targetDates.add(
            normalizedBaseDate,
          );
        }

        if (targetDates.isEmpty) {
          _showSnack('반복 기간에 해당하는 일정이 없습니다.');
          return;
        }

        for (final targetDate
        in targetDates) {
          final startDateTime = isAllDay
              ? DateTime(targetDate.year, targetDate.month, targetDate.day)
              : makeDateTime(targetDate, startTime);
          final occurrenceEndDate = DateTime(
            targetDate.year, targetDate.month, targetDate.day + dayOffset,
          );

          DateTime endDateTime;

          if (isAllDay) {
            endDateTime = DateTime(
              occurrenceEndDate.year,
              occurrenceEndDate.month,
              occurrenceEndDate.day + 1,
            );
          } else {
            endDateTime =
                makeDateTime(
                  occurrenceEndDate,
                  endTime,
                );

            if (!endDateTime.isAfter(
              startDateTime,
            )) {
              endDateTime =
                  endDateTime.add(
                    const Duration(days: 1),
                  );
            }
          }

          final targetMinutes = endDateTime.difference(startDateTime).inMinutes;
          final dateStr =
          DateFormat('yyyy-MM-dd')
              .format(targetDate);

          final docRef =
          schedulesRef.doc();

          batch.set(
            docRef,
            {
              'title': title,
              'subject': subject,

              'dateStr': dateStr,

              'startTime': startTime,
              'endTime': endTime,

              'starttime': startTime,
              'endtime': endTime,

              'start_datetime':
              Timestamp.fromDate(
                startDateTime,
              ),
              'end_datetime':
              Timestamp.fromDate(
                endDateTime,
              ),

              'durationMinutes':
              targetMinutes,
              'target_minutes':
              targetMinutes,

              'location_name':
              placeName,
              'location':
              placeName,
              'place_name':
              placeName,
              'place_address':
              placeAddress,
              'place_distance':
              placeDistance,

              'latitude': latitude,
              'longitude': longitude,
              'place_lat': latitude,
              'place_lng': longitude,

              'ui_color': uiColor,

              'force': force,
              'is_forced_mode': force,

              'is_alarm_enabled':
              alarmEnabled,
              'is_all_day': isAllDay,

              'isFinished': false,
              'status': 'scheduled',

              'repeat_enabled':
              isRepeating,
              'repeat_days':
              isRepeating
                  ? List<int>.from(
                _selectedRepeatDays,
              )
                  : <int>[],

              'repeat_end_date':
              isRepeating
                  ? Timestamp.fromDate(
                DateTime(
                  _repeatEndDate!.year,
                  _repeatEndDate!.month,
                  _repeatEndDate!.day,
                ),
              )
                  : null,

              'created_at':
              FieldValue.serverTimestamp(),
              'updated_at':
              FieldValue.serverTimestamp(),
            },
          );
        }
      }

      await batch.commit();

      if (!mounted) return;

      Navigator.pop(
        context,
        true,
      );
    } catch (e, stackTrace) {
      debugPrint(
        '❌ schedules 저장 오류: $e',
      );
      debugPrint('$stackTrace');

      if (mounted) {
        _showSnack(
          '일정 저장에 실패했습니다.',
        );
      }
    } finally {
      _isSubmitting = false;
    }
  }

  void _showSnack(String message) {
    if (!mounted) return;

    final isDark =
        Theme.of(context).brightness ==
            Brightness.dark;

    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(
            message,
            style: TextStyle(
              color: isDark
                  ? Colors.black
                  : Colors.white,
            ),
          ),
          backgroundColor: isDark
              ? Colors.white
              : const Color(0xFF323232),
          behavior:
          SnackBarBehavior.floating,
        ),
      );
  }

  void _showColorPickerPopup(int index) {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) {
        return Container(
          padding: const EdgeInsets.all(24),
          decoration: const BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.vertical(
              top: Radius.circular(24),
            ),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment:
            CrossAxisAlignment.start,
            children: [
              const Text(
                '일정 색상 선택',
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.bold,
                ),
              ),

              const SizedBox(height: 16),

              GridView.builder(
                shrinkWrap: true,
                physics:
                const NeverScrollableScrollPhysics(),
                gridDelegate:
                const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 5,
                  mainAxisSpacing: 12,
                  crossAxisSpacing: 12,
                ),
                itemCount:
                _availableColors.length,
                itemBuilder: (
                    context,
                    colorIdx,
                    ) {
                  final color =
                  _availableColors[colorIdx];

                  final isSelected =
                      _toColorInt(
                        _editingItems[index]
                        ['ui_color'],
                      ) ==
                          color.value;

                  return GestureDetector(
                    onTap: () {
                      setState(() {
                        _editingItems[index]
                        ['ui_color'] =
                            color.value;
                      });

                      Navigator.pop(
                        sheetContext,
                      );
                    },
                    child: Container(
                      decoration: BoxDecoration(
                        color: color,
                        shape: BoxShape.circle,
                        border: isSelected
                            ? Border.all(
                          color: Colors.black,
                          width: 3,
                        )
                            : null,
                      ),
                      child: isSelected
                          ? const Icon(
                        Icons.check,
                        color: Colors.white,
                        size: 20,
                      )
                          : null,
                    ),
                  );
                },
              ),

              const SizedBox(height: 16),
            ],
          ),
        );
      },
    );
  }


  @override
  Widget build(BuildContext context) {
    final bool isDark =
        Theme.of(context).brightness == Brightness.dark;

    final Color backgroundColor =
    isDark
        ? const Color(0xFF121212)
        : Colors.white;

    final Color handleColor =
    isDark
        ? const Color(0xFF555555)
        : Colors.grey.shade300;

    final Color textColor =
    isDark
        ? Colors.white
        : Colors.black87;

    return Container(
      constraints: BoxConstraints(
        maxHeight:
        MediaQuery.of(context).size.height * 0.9,
      ),
      decoration: BoxDecoration(
        color: backgroundColor,
        borderRadius: const BorderRadius.vertical(
          top: Radius.circular(30),
        ),
      ),
      child: SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(height: 12),

            Container(
              width: 50,
              height: 5,
              decoration: BoxDecoration(
                color: handleColor,
                borderRadius:
                BorderRadius.circular(10),
              ),
            ),

            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.symmetric(
                  horizontal: 20,
                  vertical: 20,
                ),
                child: Column(
                  crossAxisAlignment:
                  CrossAxisAlignment.start,
                  children: [
                    Text(
                      "새 일정 추가",
                      style: TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.bold,
                        color: textColor,
                      ),
                    ),

                    const SizedBox(height: 15),

                    ...List.generate(
                      _editingItems.length,
                          (i) => _buildItemCard(i),
                    ),

                    const SizedBox(height: 20),

                    _buildSubmitButton(),

                    const SizedBox(height: 20),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildItemCard(int index) {
    final item = _editingItems[index];

    if (item['endDateStr'] == null) {
      item['endDateStr'] = item['dateStr'];
    }

    final targetDate =
        DateTime.tryParse(
          item['dateStr']?.toString() ?? '',
        ) ??
            DateTime.now();

    final endDate =
        DateTime.tryParse(
          item['endDateStr']?.toString() ?? '',
        ) ??
            targetDate;

    final isAlarmEnabled =
        item['is_alarm_enabled'] != false;

    final isForcedMode =
        item['is_forced_mode'] == true;

    final isAllDay =
        item['is_all_day'] == true;

    final locationName =
    (item['location_name'] ?? '')
        .toString()
        .trim();

    final isDark =
        Theme.of(context).brightness ==
            Brightness.dark;

    final cardBackground = isDark
        ? const Color(0xFF121212)
        : Colors.white;

    final textColor = isDark
        ? Colors.white
        : Colors.black87;

    final secondaryTextColor = isDark
        ? Colors.white70
        : Colors.black87;

    final greyColor = isDark
        ? Colors.white54
        : Colors.grey;

    final dividerColor = isDark
        ? const Color(0xFF3A3A3A)
        : const Color(0xFFE3EDF5);

    return Container(
      margin: const EdgeInsets.only(
        bottom: 16,
      ),
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: cardBackground,
        borderRadius: BorderRadius.circular(20),
        boxShadow: isDark
            ? null
            : [
          BoxShadow(
            color: Colors.black.withOpacity(0.05),
            blurRadius: 10,
            offset: const Offset(0, 4),
          ),
        ],
        border: Border.all(
          color: isDark
              ? const Color(0xFF333333)
              : Colors.grey.shade100,
        ),
      ),
      child: Column(
        crossAxisAlignment:
        CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: TextEditingController(
                    text: item['title']?.toString() ?? '',
                  )..selection = TextSelection.fromPosition(
                    TextPosition(
                      offset:
                      (item['title']?.toString() ?? '')
                          .length,
                    ),
                  ),
                  onChanged: (value) {
                    item['title'] = value;

                    if (value.trim().isNotEmpty) {
                      final generatedColor =
                      _generateColorFromTitle(value);

                      if (item['ui_color'] !=
                          generatedColor.value) {
                        setState(() {
                          item['ui_color'] =
                              generatedColor.value;
                        });
                      }
                    } else {
                      setState(() {});
                    }
                  },
                  decoration: InputDecoration(
                    hintText: '제목',
                    border: InputBorder.none,
                    hintStyle: TextStyle(
                      color: isDark
                          ? Colors.white54
                          : Colors.grey,
                      fontSize: 20,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  style: TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.bold,
                    color: textColor,
                  ),
                ),
              ),

              const SizedBox(width: 12),

              _colorPicker(index),
            ],
          ),

          Container(
            height: 1,
            color: dividerColor,
            margin: const EdgeInsets.symmetric(
              vertical: 8,
            ),
          ),

          const SizedBox(height: 6),

          Row(
            mainAxisAlignment:
            MainAxisAlignment.spaceBetween,
            children: [
              GestureDetector(
                onTap: () async {
                  final picked =
                  await _showCustomDatePicker(
                    targetDate,
                  );

                  if (picked == null) return;

                  final pickedDate = DateTime(
                    picked.year,
                    picked.month,
                    picked.day,
                  );

                  setState(() {
                    item['dateStr'] =
                        DateFormat('yyyy-MM-dd')
                            .format(pickedDate);

                    final currentEndDate =
                    DateTime.tryParse(
                      item['endDateStr']
                          ?.toString() ??
                          '',
                    );

                    if (currentEndDate == null ||
                        pickedDate.isAfter(
                          currentEndDate,
                        )) {
                      item['endDateStr'] =
                      item['dateStr'];
                    }
                  });
                },
                child: Column(
                  crossAxisAlignment:
                  CrossAxisAlignment.start,
                  children: [
                    Text(
                      DateFormat(
                        'M월 d일 (E)',
                        'ko_KR',
                      ).format(targetDate),
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.bold,
                        color: textColor,
                      ),
                    ),

                    if (!isAllDay) ...[
                      const SizedBox(height: 15),

                      GestureDetector(
                        onTap: () async {
                          final pickedTime =
                          await _showCustomTimePicker(
                            item['starttime']
                                ?.toString() ??
                                '09:00',
                          );

                          if (pickedTime == null) {
                            return;
                          }

                          setState(() {
                            item['starttime'] =
                                pickedTime;
                          });
                        },
                        child: Text(
                          _formatTimeOfDay(
                            item['starttime']
                                ?.toString() ??
                                '09:00',
                          ),
                          style: TextStyle(
                            fontSize: 15,
                            color:
                            secondaryTextColor,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),

              Icon(
                Icons.arrow_forward,
                color: greyColor,
                size: 18,
              ),

              GestureDetector(
                onTap: () async {
                  final picked =
                  await _showCustomDatePicker(
                    endDate,
                  );

                  if (picked == null) return;

                  setState(() {
                    item['endDateStr'] =
                        DateFormat('yyyy-MM-dd')
                            .format(picked);
                  });
                },
                child: Column(
                  crossAxisAlignment:
                  CrossAxisAlignment.end,
                  children: [
                    if (!isAllDay) ...[
                      const SizedBox(height: 15),

                      GestureDetector(
                        onTap: () async {
                          final pickedTime =
                          await _showCustomTimePicker(
                            item['endtime']
                                ?.toString() ??
                                '10:00',
                          );

                          if (pickedTime == null) {
                            return;
                          }

                          setState(() {
                            item['endtime'] =
                                pickedTime;
                          });
                        },
                        child: Text(
                          _formatTimeOfDay(
                            item['endtime']
                                ?.toString() ??
                                '10:00',
                          ),
                          style: TextStyle(
                            fontSize: 15,
                            color:
                            secondaryTextColor,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),

          Container(
            height: 1,
            color: dividerColor,
            margin: const EdgeInsets.symmetric(
              vertical: 16,
            ),
          ),

          InkWell(
            onTap: () => _openMapSelection(item),
            child: Padding(
              padding: const EdgeInsets.symmetric(
                vertical: 6,
              ),
              child: Row(
                children: [
                  Icon(
                    Icons.location_on_outlined,
                    color: greyColor,
                    size: 22,
                  ),

                  const SizedBox(width: 14),

                  Expanded(
                    child: Text(
                      locationName.isEmpty
                          ? '장소'
                          : locationName,
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w500,
                        color: locationName.isEmpty
                            ? greyColor
                            : textColor,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),

          Container(
            height: 1,
            color: dividerColor,
            margin: const EdgeInsets.symmetric(
              vertical: 12,
            ),
          ),

          InkWell(
            onTap: _showRepeatDayPicker,
            child: Padding(
              padding: const EdgeInsets.symmetric(
                vertical: 6,
              ),
              child: Row(
                children: [
                  Icon(
                    Icons.repeat,
                    color: greyColor,
                    size: 22,
                  ),

                  const SizedBox(width: 14),

                  Expanded(
                    child: _buildRepeatSummary(),
                  ),

                  Icon(
                    Icons.chevron_right,
                    color: greyColor,
                  ),
                ],
              ),
            ),
          ),

          Container(
            height: 1,
            color: dividerColor,
            margin: const EdgeInsets.symmetric(
              vertical: 12,
            ),
          ),

          InkWell(
            onTap: () {
              setState(() {
                item['is_forced_mode'] =
                !isForcedMode;
              });
            },
            child: Padding(
              padding: const EdgeInsets.symmetric(
                vertical: 6,
              ),
              child: Row(
                children: [
                  Icon(
                    Icons.lock_outline,
                    color: isForcedMode
                        ? _mainStayColor
                        : greyColor,
                    size: 22,
                  ),

                  const SizedBox(width: 14),

                  Expanded(
                    child: Text(
                      isForcedMode
                          ? '강제모드 적용됨'
                          : '강제모드 미적용',
                      style: TextStyle(
                        fontSize: 16,
                        color: isForcedMode
                            ? textColor
                            : greyColor,
                        fontWeight:
                        FontWeight.w500,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),

          Container(
            height: 1,
            color: dividerColor,
            margin: const EdgeInsets.symmetric(
              vertical: 12,
            ),
          ),

          InkWell(
            onTap: () {
              setState(() {
                item['is_alarm_enabled'] =
                !isAlarmEnabled;
              });
            },
            child: Padding(
              padding: const EdgeInsets.symmetric(
                vertical: 6,
              ),
              child: Row(
                children: [
                  Icon(
                    isAlarmEnabled
                        ? Icons.notifications_active
                        : Icons.notifications_off_outlined,
                    color: isAlarmEnabled
                        ? _mainStayColor
                        : greyColor,
                    size: 22,
                  ),

                  const SizedBox(width: 14),

                  Expanded(
                    child: Text(
                      isAlarmEnabled
                          ? '시작 30분 전 알림'
                          : '알림 해제됨',
                      style: TextStyle(
                        fontSize: 16,
                        color: isAlarmEnabled
                            ? textColor
                            : greyColor,
                        fontWeight:
                        FontWeight.w500,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }


  Widget _buildRepeatSummary() {
    final bool isDark =
        Theme.of(context).brightness == Brightness.dark;

    final Color normalTextColor =
    isDark
        ? Colors.white
        : Colors.black87;

    if (_selectedRepeatDays.isEmpty) {
      return Text(
        '반복',
        style: TextStyle(
          fontSize: 16,
          color: normalTextColor,
          fontWeight: FontWeight.w500,
        ),
      );
    }

    const days = [
      '월',
      '화',
      '수',
      '목',
      '금',
      '토',
      '일',
    ];

    final dayText = _selectedRepeatDays
        .where((day) => day >= 1 && day <= 7)
        .map((day) => days[day - 1])
        .join(', ');

    final endText = _repeatEndDate == null
        ? ''
        : ' ~ ${DateFormat(
      'M월 d일',
      'ko_KR',
    ).format(_repeatEndDate!)}';

    return Text(
      '매주 $dayText$endText',
      style: const TextStyle(
        fontSize: 16,
        color: _mainStayColor,
        fontWeight: FontWeight.w500,
      ),
    );
  }


  String _formatTimeOfDay(String timeStr) {
    try {
      final parts = timeStr.split(':');
      int hour = int.parse(parts[0]);
      int minute = int.parse(parts[1]);
      String period = hour < 12 ? "오전" : "오후";
      if (hour == 0) {
        hour = 12;
      } else if (hour > 12) {
        hour -= 12;
      }
      return "$period $hour:${_p(minute)}";
    } catch (_) {
      return timeStr;
    }
  }

  Widget _colorPicker(int index) {
    final Color color = Color(
      _toColorInt(
        _editingItems[index]['ui_color'],
      ),
    );

    return GestureDetector(
      onTap: () => _showColorPickerPopup(index),
      child: Container(
        width: 24,
        height: 24,
        decoration: BoxDecoration(
          color: color,
          shape: BoxShape.circle,
        ),
      ),
    );
  }


  int _toColorInt(dynamic value) {
    if (value == null) {
      return const Color(0xFF38BDF8).value;
    }

    if (value is int) {
      return value;
    }

    if (value is Color) {
      return value.value;
    }

    return int.tryParse(value.toString()) ??
        const Color(0xFF38BDF8).value;
  }


  String _p(int n) => n.toString().padLeft(2, '0');



  Widget _buildSubmitButton() {
    return SizedBox(
      width: double.infinity,
      height: 52,
      child: ElevatedButton(
        onPressed: _submitSchedules,
        style: ElevatedButton.styleFrom(
          backgroundColor: _mainStayColor,
          foregroundColor: Colors.white,
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
        ),
        child: const Text(
          "일정 저장하기",
          style: TextStyle(
            color: Colors.white,
            fontSize: 16,
            fontWeight: FontWeight.bold,
          ),
        ),
      ),
    );
  }}






class ScheduleDetailSheet extends StatefulWidget {
  final Map<String, dynamic> schedule;
  final VoidCallback onUpdated;

  const ScheduleDetailSheet({
    super.key,
    required this.schedule,
    required this.onUpdated,
  });

  @override
  State<ScheduleDetailSheet> createState() => _ScheduleDetailSheetState();
}

class _ScheduleDetailSheetState extends State<ScheduleDetailSheet> {
  late int _currentColor;
  late bool _isForcedMode;
  bool _isLoading = false;

  final List<Color> _availableColors = kAppPaletteColors;

  late TextEditingController _titleController;
  late TextEditingController _locationController;

  String? _selectedPlaceAddress;
  double? _selectedLatitude;
  double? _selectedLongitude;

  @override
  void initState() {
    super.initState();

    final dynamic savedColor = widget.schedule['ui_color'];

    if (savedColor is int) {
      _currentColor = savedColor;
    } else {
      _currentColor =
          int.tryParse(savedColor?.toString() ?? '') ??
              const Color(0xFF38BDF8).value;
    }

    final dynamic forcedValue =
        widget.schedule['force'] ??
            widget.schedule['is_forced_mode'] ??
            widget.schedule['is_strict'] ??
            widget.schedule['isStrictMode'] ??
            false;

    _isForcedMode = forcedValue == true;

    String firstValidText(List<dynamic> values) {
      for (final value in values) {
        if (value == null || value is Map) continue;

        final result = value.toString().trim();

        if (result.isNotEmpty &&
            result.toLowerCase() != 'null' &&
            result != '장소 추가' &&
            result != '장소 미지정') {
          return result;
        }
      }

      return '';
    }

    double? firstValidCoordinate(
        List<dynamic> values, {
          required bool isLatitude,
        }) {
      for (final value in values) {
        if (value == null) continue;

        final parsed = value is num
            ? value.toDouble()
            : double.tryParse(value.toString().trim());

        if (parsed == null || !parsed.isFinite) {
          continue;
        }

        if (isLatitude && (parsed < -90 || parsed > 90)) {
          continue;
        }

        if (!isLatitude && (parsed < -180 || parsed > 180)) {
          continue;
        }

        return parsed;
      }

      return null;
    }

    final dynamic rawLocation = widget.schedule['location'];

    final Map<dynamic, dynamic> locationData =
    rawLocation is Map ? rawLocation : {};

    _titleController = TextEditingController(
      text: widget.schedule['title']?.toString() ?? '',
    );

    final String savedPlaceName = firstValidText([
      widget.schedule['place_name'],
      widget.schedule['placeName'],
      widget.schedule['place'],
      locationData['name'],
      widget.schedule['location_name'],
      widget.schedule['locationName'],
      rawLocation is String ? rawLocation : null,
      widget.schedule['place_address'],
      locationData['address'],
    ]);

    _locationController = TextEditingController(
      text: savedPlaceName,
    );

    final String savedAddress = firstValidText([
      widget.schedule['place_address'],
      widget.schedule['placeAddress'],
      locationData['address'],
      widget.schedule['address'],
    ]);

    _selectedPlaceAddress =
    savedAddress.isEmpty ? null : savedAddress;

    _selectedLatitude = firstValidCoordinate(
      [
        widget.schedule['place_lat'],
        widget.schedule['placeLat'],
        widget.schedule['latitude'],
        widget.schedule['lat'],
        locationData['latitude'],
        locationData['lat'],
      ],
      isLatitude: true,
    );

    _selectedLongitude = firstValidCoordinate(
      [
        widget.schedule['place_lng'],
        widget.schedule['placeLng'],
        widget.schedule['longitude'],
        widget.schedule['lng'],
        locationData['longitude'],
        locationData['lng'],
      ],
      isLatitude: false,
    );

    debugPrint('========== 일정 장소 불러오기 ==========');
    debugPrint('장소명: $savedPlaceName');
    debugPrint('======================================');
  }


  @override
  void dispose() {
    _titleController.dispose();
    _locationController.dispose();
    super.dispose();
  }

  Future<void> _openMapSelection() async {
    if (!mounted || _isLoading) return;

    final Map<String, dynamic> item = widget.schedule;

    final bool hasLocation =
        _locationController.text.trim().isNotEmpty ||
            _selectedLatitude != null ||
            _selectedLongitude != null;

    if (hasLocation) {
      final action = await showDialog<String>(
        context: context,
        builder: (dialogContext) {
          final bool isDark =
              Theme.of(dialogContext).brightness ==
                  Brightness.dark;

          const Color accent = Color(0xFF38BDF8);

          final Color backgroundColor = isDark
              ? const Color(0xFF121212)
              : Colors.white;

          final Color textColor = isDark
              ? Colors.white
              : const Color(0xFF17212B);

          final Color mutedColor = isDark
              ? const Color(0xFFA1A1AA)
              : const Color(0xFF8493A5);

          final Color surfaceColor = isDark
              ? const Color(0xFF202020)
              : const Color(0xFFF4F9FC);

          final String currentPlace =
          _locationController.text.trim();

          return Dialog(
            backgroundColor: backgroundColor,
            surfaceTintColor: Colors.transparent,
            insetPadding: const EdgeInsets.symmetric(
              horizontal: 28,
              vertical: 24,
            ),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(26),
            ),
            child: SingleChildScrollView(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(
                  24, 26, 24, 14,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 58,
                      height: 58,
                      decoration: BoxDecoration(
                        color: accent.withOpacity(
                          isDark ? 0.16 : 0.10,
                        ),
                        borderRadius:
                        BorderRadius.circular(18),
                      ),
                      child: const Icon(
                        Icons.location_on_outlined,
                        color: accent,
                        size: 30,
                      ),
                    ),

                    const SizedBox(height: 16),

                    Text(
                      '장소 설정',
                      style: TextStyle(
                        color: textColor,
                        fontSize: 20,
                        fontWeight: FontWeight.w800,
                      ),
                    ),



                    const SizedBox(height: 22),

                    Material(
                      color: surfaceColor,
                      borderRadius:
                      BorderRadius.circular(14),
                      clipBehavior: Clip.antiAlias,
                      child: InkWell(
                        borderRadius:
                        BorderRadius.circular(14),

                        onTap: () {
                          Navigator.pop(
                            dialogContext,
                            'change',
                          );
                        },

                        child: Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(14),
                          child: Column(
                            crossAxisAlignment:
                            CrossAxisAlignment.start,
                            children: [
                              Text(
                                '현재 지정된 장소',
                                style: TextStyle(
                                  color: mutedColor,
                                  fontSize: 12,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),

                              const SizedBox(height: 10),

                              Row(
                                children: [
                                  const Icon(
                                    Icons.location_on_outlined,
                                    color: accent,
                                    size: 22,
                                  ),

                                  const SizedBox(width: 8),

                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                      CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          currentPlace.isEmpty
                                              ? '지정된 위치'
                                              : currentPlace,
                                          maxLines: 2,
                                          overflow:
                                          TextOverflow.ellipsis,
                                          style: TextStyle(
                                            color: textColor,
                                            fontSize: 15,
                                            fontWeight:
                                            FontWeight.w700,
                                          ),
                                        ),

                                        if ((_selectedPlaceAddress ?? '')
                                            .trim()
                                            .isNotEmpty) ...[
                                          const SizedBox(
                                            height: 5,
                                          ),

                                          Text(
                                            _selectedPlaceAddress!,
                                            maxLines: 2,
                                            overflow:
                                            TextOverflow.ellipsis,
                                            style: TextStyle(
                                              color: mutedColor,
                                              fontSize: 11,
                                              height: 1.4,
                                            ),
                                          ),
                                        ],
                                      ],
                                    ),
                                  ),

                                  const SizedBox(width: 8),

                                  const Icon(
                                    Icons.chevron_right_rounded,
                                    color: accent,
                                    size: 24,
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),

                    const SizedBox(height: 22),

                    SizedBox(
                      width: double.infinity,
                      height: 50,
                      child: TextButton.icon(
                        onPressed: () {
                          Navigator.pop(
                            dialogContext,
                            'remove',
                          );
                        },

                        icon: const Icon(
                          Icons.location_off_outlined,
                          size: 20,
                        ),

                        label: const Text(
                          '장소 지정 해제',
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                          ),
                        ),

                        style: TextButton.styleFrom(
                          backgroundColor: isDark
                              ? const Color(0xFF281B1B)
                              : const Color(0xFFFFF5F5),
                          foregroundColor:
                          const Color(0xFFEF6666),
                          shape: RoundedRectangleBorder(
                            borderRadius:
                            BorderRadius.circular(13),
                          ),
                        ),
                      ),
                    ),

                    const SizedBox(height: 8),

                    SizedBox(
                      width: double.infinity,
                      height: 42,
                      child: TextButton(
                        onPressed: () {
                          Navigator.pop(dialogContext);
                        },

                        style: TextButton.styleFrom(
                          foregroundColor: mutedColor,
                        ),

                        child: const Text(
                          '취소',
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      );

      if (!mounted || action == null) return;

      if (action == 'remove') {
        await _clearSelectedPlace();
        return;
      }

      if (action != 'change') return;
    }


    final DateTime targetDate =
        DateTime.tryParse(
          item['dateStr']?.toString() ?? '',
        ) ??
            DateTime.now();

    final String startTime =
        item['starttime']?.toString() ?? '09:00';

    final List<String> timeParts =
    startTime.split(':');

    final int hour =
        int.tryParse(
          timeParts.isNotEmpty ? timeParts[0] : '09',
        ) ??
            9;

    final int minute =
        int.tryParse(
          timeParts.length > 1 ? timeParts[1] : '00',
        ) ??
            0;

    final result = await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => MapSelectionPage(
          startTime: TimeOfDay(
            hour: hour.clamp(0, 23).toInt(),
            minute: minute.clamp(0, 59).toInt(),
          ),
          duration: 60,
          selectedDate: targetDate,
          isFromCalendar: true,
          title: _titleController.text,
          colorValue: _currentColor,
        ),
      ),
    );

    if (!mounted || result == null) return;

    if (result is! Map) return;

    final dynamic rawLocation = result['location'];

    if (rawLocation is! Map) return;

    final String placeName =
        rawLocation['name']?.toString().trim() ?? '';

    final String placeAddress =
        rawLocation['address']?.toString().trim() ?? '';

    final double? latitude = double.tryParse(
      rawLocation['latitude']?.toString() ?? '',
    );

    final double? longitude = double.tryParse(
      rawLocation['longitude']?.toString() ?? '',
    );

    if (placeName.isEmpty ||
        latitude == null ||
        longitude == null ||
        !latitude.isFinite ||
        !longitude.isFinite ||
        latitude < -90 ||
        latitude > 90 ||
        longitude < -180 ||
        longitude > 180) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            '장소 정보를 확인할 수 없습니다.',
          ),
        ),
      );

      return;
    }

    setState(() {
      _locationController.text = placeName;

      _selectedPlaceAddress = placeAddress;
      _selectedLatitude = latitude;
      _selectedLongitude = longitude;

      item['place_name'] = placeName;
      item['place_address'] = placeAddress;
      item['place_lat'] = latitude;
      item['place_lng'] = longitude;

      item['location_name'] = placeName;
      item['location'] = placeName;
      item['latitude'] = latitude;
      item['longitude'] = longitude;

      item['place_cleared'] = false;
    });
  }
  Future<void> _clearSelectedPlace() async {
    if (!mounted || _isLoading) return;

    final uid = FirebaseAuth.instance.currentUser?.uid;

    final String docId =
        widget.schedule['docId']?.toString().trim() ?? '';

    if (uid == null || docId.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('일정 정보를 찾을 수 없습니다.'),
        ),
      );
      return;
    }

    setState(() {
      _isLoading = true;
    });

    try {
      final scheduleRef = FirebaseFirestore.instance
          .collection('users')
          .doc(uid)
          .collection('schedules')
          .doc(docId);

      final Map<String, dynamic> clearData = {
        'place_name': '',
        'placeName': '',
        'place': '',
        'location_name': '',
        'locationName': '',
        'location': '',

        'place_address': '',
        'placeAddress': '',
        'address': '',

        'place_lat': null,
        'place_lng': null,
        'placeLat': null,
        'placeLng': null,

        'latitude': null,
        'longitude': null,
        'lat': null,
        'lng': null,

        'gps_lat': null,
        'gps_lng': null,
        'gpsLat': null,
        'gpsLng': null,

        'place_cleared': true,
        'updated_at': FieldValue.serverTimestamp(),
      };

      await scheduleRef.update(clearData);

      if (!mounted) return;

      setState(() {
        _locationController.clear();

        _selectedPlaceAddress = '';
        _selectedLatitude = null;
        _selectedLongitude = null;

        widget.schedule.addAll(clearData);
      });

      widget.onUpdated();

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('장소 지정이 해제되었습니다.'),
        ),
      );
    } catch (e, stackTrace) {
      debugPrint('장소 지정 해제 실패: $e');
      debugPrint('$stackTrace');

      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            '장소 지정 해제에 실패했습니다. 다시 시도해주세요.',
          ),
        ),
      );
    } finally {
      if (mounted) {
        setState(() {
          _isLoading = false;
        });
      }
    }
  }


  void _showColorPickerPopup() {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (context) {
        return Container(
          padding: const EdgeInsets.all(24),
          decoration: const BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text("일정 색상 변경", style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
              const SizedBox(height: 16),
              GridView.builder(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 5,
                  mainAxisSpacing: 12,
                  crossAxisSpacing: 12,
                ),
                itemCount: _availableColors.length,
                itemBuilder: (context, colorIdx) {
                  final color = _availableColors[colorIdx];
                  final isSelected = _currentColor == color.value;
                  return GestureDetector(
                    onTap: () {
                      setState(() {
                        _currentColor = color.value;
                      });
                      Navigator.pop(context);
                    },
                    child: Container(
                      decoration: BoxDecoration(
                        color: color,
                        shape: BoxShape.circle,
                        border: isSelected ? Border.all(color: Colors.black, width: 3) : null,
                      ),
                      child: isSelected ? const Icon(Icons.check, color: Colors.white, size: 20) : null,
                    ),
                  );
                },
              ),
              const SizedBox(height: 16),
            ],
          ),
        );
      },
    );
  }

  Future<void> _updateScheduleChanges(BuildContext context) async {
    final uid = FirebaseAuth.instance.currentUser?.uid;

    if (uid == null || _isLoading) return;

    setState(() {
      _isLoading = true;
    });

    try {
      final firestore = FirebaseFirestore.instance;

      final schedulesRef = firestore
          .collection('users')
          .doc(uid)
          .collection('schedules');

      DocumentReference<Map<String, dynamic>>? scheduleRef;

      final candidates = <String>[
        widget.schedule['docId']?.toString().trim() ?? '',
        widget.schedule['scheduleId']?.toString().trim() ?? '',
        widget.schedule['documentId']?.toString().trim() ?? '',
        widget.schedule['schedule_id']?.toString().trim() ?? '',
        widget.schedule['id']?.toString().trim() ?? '',
      ].where((id) => id.isNotEmpty).toSet().toList();

      for (final id in candidates) {
        final ref = schedulesRef.doc(id);
        final snapshot = await ref.get();

        if (snapshot.exists) {
          scheduleRef = ref;
          break;
        }
      }

      if (scheduleRef == null) {
        final calendarEventId =
            widget.schedule['calendar_event_id']?.toString().trim() ?? '';

        if (calendarEventId.isNotEmpty) {
          final query = await schedulesRef
              .where(
            'calendar_event_id',
            isEqualTo: calendarEventId,
          )
              .get();

          final calendarId = widget.schedule['calendar_id']?.toString();
          final date = (widget.schedule['dateStr'] ??
              widget.schedule['date_str'])?.toString();
          final start = (widget.schedule['starttime'] ??
              widget.schedule['startTime'])?.toString();

          final matches = query.docs.where((doc) {
            final data = doc.data();
            return calendarId != null &&
                calendarId.isNotEmpty &&
                date != null &&
                date.isNotEmpty &&
                start != null &&
                start.isNotEmpty &&
                data['calendar_id']?.toString() == calendarId &&
                (data['dateStr'] ?? data['date_str'])?.toString() == date &&
                (data['starttime'] ?? data['startTime'])?.toString() == start;
          }).toList();

          if (matches.length == 1) {
            scheduleRef = matches.single.reference;
          }
        }
      }

      if (!mounted || !context.mounted) return;

      if (scheduleRef == null) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('기존 일정을 찾을 수 없습니다.'),
          ),
        );
        return;
      }

      final existingSnapshot = await scheduleRef.get();
      if (!mounted || !context.mounted) return;

      if (!existingSnapshot.exists) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('기존 일정을 찾을 수 없습니다.'),
          ),
        );
        return;
      }

      final existingData =
          existingSnapshot.data() ?? <String, dynamic>{};

      final bool isRepeating =
          existingData['repeat_enabled'] == true;

      String? editScope;

      if (isRepeating) {
        editScope = await showDialog<String>(
          context: context,
          builder: (dialogContext) {
            final bool isDark =
                Theme.of(dialogContext).brightness == Brightness.dark;

            final Color titleColor =
            isDark ? Colors.white : Colors.black87;

            final Color contentColor =
            isDark ? Colors.white70 : Colors.black87;

            final Color cancelColor =
            isDark ? Colors.white70 : Colors.black87;

            return AlertDialog(
              backgroundColor:
              isDark ? const Color(0xFF121212) : Colors.white,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(20),
              ),
              title: Text(
                '반복 일정 수정',
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.bold,
                  color: titleColor,
                ),
              ),
              content: Text(
                '수정할 범위를 선택해주세요.',
                style: TextStyle(
                  color: contentColor,
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () {
                    Navigator.pop(
                      dialogContext,
                      'this',
                    );
                  },
                  child: Text(
                    '이번 일정만',
                    style: TextStyle(
                      color: cancelColor,
                    ),
                  ),
                ),
                ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor:
                    const Color(0xFF38BDF8),
                  ),
                  onPressed: () {
                    Navigator.pop(
                      dialogContext,
                      'this_and_future',
                    );
                  },
                  child: const Text(
                    '이번 일정 포함 앞으로 모든 일정',
                    style: TextStyle(
                      color: Colors.white,
                    ),
                  ),
                ),
              ],
            );
          },
        );

        if (editScope == null) return;
      } else {
        editScope = 'this';
      }

      final String title =
      _titleController.text.trim();

      final String placeName =
      _locationController.text.trim();

      final String placeAddress =
      (_selectedPlaceAddress ??
          existingData['place_address'] ??
          '')
          .toString()
          .trim();

      final double? placeLat =
          _selectedLatitude ??
              double.tryParse(
                existingData['place_lat']?.toString() ?? '',
              );

      final double? placeLng =
          _selectedLongitude ??
              double.tryParse(
                existingData['place_lng']?.toString() ?? '',
              );

      final Map<String, dynamic> updateData = {
        'title': title,
        'force': _isForcedMode,
        'is_forced_mode': _isForcedMode,
        'ui_color': _currentColor,
        'place_name': placeName,
        'location_name': placeName,
        'location': placeName,
        'place_address': placeAddress,
        'place_lat': placeLat,
        'place_lng': placeLng,
        'latitude': placeLat,
        'longitude': placeLng,
        'updated_at': FieldValue.serverTimestamp(),
      };

      if (editScope == 'this') {
        await scheduleRef.set(
          updateData,
          SetOptions(merge: true),
        );
      } else {
        final allSchedules =
        await schedulesRef.get();

        final String currentDate =
            existingData['dateStr']?.toString() ??
                existingData['date_str']?.toString() ??
                '';

        final String currentTitle =
            existingData['title']?.toString() ?? '';

        final String currentStartTime =
            existingData['startTime']?.toString() ??
                existingData['starttime']?.toString() ??
                '';

        final String currentEndTime =
            existingData['endTime']?.toString() ??
                existingData['endtime']?.toString() ??
                '';

        final List<int> repeatDays =
            (existingData['repeat_days'] as List?)
                ?.map(
                  (e) =>
              int.tryParse(e.toString()) ?? 0,
            )
                .where(
                  (e) => e >= 1 && e <= 7,
            )
                .toList() ??
                [];

        final dynamic repeatEndDate =
        existingData['repeat_end_date'];

        final batch = firestore.batch();

        for (final doc in allSchedules.docs) {
          final data = doc.data();

          if (data['repeat_enabled'] != true) {
            continue;
          }

          final String scheduleDate =
              data['dateStr']?.toString() ??
                  data['date_str']?.toString() ??
                  '';

          if (scheduleDate.compareTo(currentDate) < 0) {
            continue;
          }

          final String scheduleTitle =
              data['title']?.toString() ?? '';

          final String scheduleStartTime =
              data['startTime']?.toString() ??
                  data['starttime']?.toString() ??
                  '';

          final String scheduleEndTime =
              data['endTime']?.toString() ??
                  data['endtime']?.toString() ??
                  '';

          final List<int> scheduleRepeatDays =
              (data['repeat_days'] as List?)
                  ?.map(
                    (e) =>
                int.tryParse(e.toString()) ?? 0,
              )
                  .where(
                    (e) => e >= 1 && e <= 7,
              )
                  .toList() ??
                  [];

          bool sameRepeatEndDate = true;

          if (repeatEndDate != null &&
              data['repeat_end_date'] != null) {
            final Timestamp? a =
            repeatEndDate is Timestamp
                ? repeatEndDate
                : null;

            final Timestamp? b =
            data['repeat_end_date'] is Timestamp
                ? data['repeat_end_date']
                : null;

            if (a != null && b != null) {
              sameRepeatEndDate =
                  a.toDate().year ==
                      b.toDate().year &&
                      a.toDate().month ==
                          b.toDate().month &&
                      a.toDate().day ==
                          b.toDate().day;
            }
          }

          final bool sameRepeatGroup =
              scheduleTitle == currentTitle &&
                  scheduleStartTime ==
                      currentStartTime &&
                  scheduleEndTime ==
                      currentEndTime &&
                  scheduleRepeatDays.length ==
                      repeatDays.length &&
                  scheduleRepeatDays.toSet().containsAll(
                    repeatDays,
                  ) &&
                  repeatDays.toSet().containsAll(
                    scheduleRepeatDays,
                  ) &&
                  sameRepeatEndDate;

          if (!sameRepeatGroup) {
            continue;
          }

          batch.set(
            doc.reference,
            updateData,
            SetOptions(merge: true),
          );
        }

        await batch.commit();
      }

      widget.schedule['docId'] = scheduleRef.id;
      widget.schedule['title'] = title;
      widget.schedule['force'] = _isForcedMode;
      widget.schedule['is_forced_mode'] = _isForcedMode;
      widget.schedule['ui_color'] = _currentColor;
      widget.schedule['place_name'] = placeName;
      widget.schedule['location_name'] = placeName;
      widget.schedule['location'] = placeName;
      widget.schedule['place_address'] = placeAddress;
      widget.schedule['place_lat'] = placeLat;
      widget.schedule['place_lng'] = placeLng;

      widget.onUpdated();

      if (mounted) {
        Navigator.pop(context, true);
      }
    } catch (e, stackTrace) {
      debugPrint('❌ 일정 업데이트 실패: $e');
      debugPrint('$stackTrace');
    } finally {
      if (mounted) {
        setState(() {
          _isLoading = false;
        });
      }
    }
  }

  Future<void> _deleteSchedule(BuildContext context) async {
    if (widget.schedule['is_calendar_sync'] == true || widget.schedule['is_device_calendar'] == true) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('삼성 캘린더 원본에서 일정을 삭제해 주세요.')));
      return;
    }

    final uid = FirebaseAuth.instance.currentUser?.uid;

    if (uid == null) return;

    final String? docId =
        widget.schedule['docId']?.toString() ??
            widget.schedule['calendar_event_id']?.toString();

    if (docId == null || docId.isEmpty) return;

    try {
      final firestore = FirebaseFirestore.instance;

      final schedulesRef = firestore
          .collection('users')
          .doc(uid)
          .collection('schedules');

      final docRef = schedulesRef.doc(docId);

      final snapshot = await docRef.get();

      if (!snapshot.exists) return;

      final data =
          snapshot.data() ?? <String, dynamic>{};

      final bool isRepeating =
          data['repeat_enabled'] == true;

      String? deleteScope;

      if (isRepeating) {
        deleteScope = await showDialog<String>(
          context: context,
          builder: (dialogContext) {
            final bool isDark =
                Theme.of(dialogContext).brightness == Brightness.dark;

            final Color titleColor =
            isDark ? Colors.white : Colors.black87;

            final Color contentColor =
            isDark ? Colors.white70 : Colors.black87;

            final Color cancelColor =
            isDark ? Colors.redAccent : Colors.red;

            return AlertDialog(
              backgroundColor:
              isDark ? const Color(0xFF121212) : Colors.white,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(20),
              ),
              title: Text(
                '반복 일정 삭제',
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.bold,
                  color: titleColor,
                ),
              ),
              content: Text(
                '반복 일정입니다.\n삭제할 범위를 선택해주세요.',
                style: TextStyle(
                  color: contentColor,
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () {
                    Navigator.pop(
                      dialogContext,
                      'this',
                    );
                  },
                  child: Text(
                    '이번 일정만',
                    style: TextStyle(
                      color: cancelColor,
                    ),
                  ),
                ),
                ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.red,
                  ),
                  onPressed: () {
                    Navigator.pop(
                      dialogContext,
                      'this_and_future',
                    );
                  },
                  child: const Text(
                    '이번 일정 포함 앞으로 모든 일정',
                    style: TextStyle(
                      color: Colors.white,
                    ),
                  ),
                ),
              ],
            );
          },
        );

        if (deleteScope == null) return;
      } else {
        deleteScope = 'this';
      }

      if (deleteScope == 'this') {
        await docRef.delete();
      } else {
        final allSchedules =
        await schedulesRef.get();

        final String currentDate =
            data['dateStr']?.toString() ??
                data['date_str']?.toString() ??
                '';

        final String currentTitle =
            data['title']?.toString() ?? '';

        final String currentStartTime =
            data['startTime']?.toString() ??
                data['starttime']?.toString() ??
                '';

        final String currentEndTime =
            data['endTime']?.toString() ??
                data['endtime']?.toString() ??
                '';

        final List<int> repeatDays =
            (data['repeat_days'] as List?)
                ?.map(
                  (e) =>
              int.tryParse(e.toString()) ?? 0,
            )
                .where(
                  (e) => e >= 1 && e <= 7,
            )
                .toList() ??
                [];

        final dynamic repeatEndDate =
        data['repeat_end_date'];

        final batch = firestore.batch();

        for (final doc in allSchedules.docs) {
          final schedule = doc.data();

          if (schedule['repeat_enabled'] != true) {
            continue;
          }

          final String scheduleDate =
              schedule['dateStr']?.toString() ??
                  schedule['date_str']?.toString() ??
                  '';

          if (scheduleDate.compareTo(currentDate) < 0) {
            continue;
          }

          final String scheduleTitle =
              schedule['title']?.toString() ?? '';

          final String scheduleStartTime =
              schedule['startTime']?.toString() ??
                  schedule['starttime']?.toString() ??
                  '';

          final String scheduleEndTime =
              schedule['endTime']?.toString() ??
                  schedule['endtime']?.toString() ??
                  '';

          final List<int> scheduleRepeatDays =
              (schedule['repeat_days'] as List?)
                  ?.map(
                    (e) =>
                int.tryParse(e.toString()) ?? 0,
              )
                  .where(
                    (e) => e >= 1 && e <= 7,
              )
                  .toList() ??
                  [];

          bool sameRepeatEndDate = true;

          if (repeatEndDate != null &&
              schedule['repeat_end_date'] != null) {
            final Timestamp? a =
            repeatEndDate is Timestamp
                ? repeatEndDate
                : null;

            final Timestamp? b =
            schedule['repeat_end_date']
            is Timestamp
                ? schedule['repeat_end_date']
                : null;

            if (a != null && b != null) {
              sameRepeatEndDate =
                  a.toDate().year ==
                      b.toDate().year &&
                      a.toDate().month ==
                          b.toDate().month &&
                      a.toDate().day ==
                          b.toDate().day;
            }
          }

          final bool sameRepeatGroup =
              scheduleTitle == currentTitle &&
                  scheduleStartTime ==
                      currentStartTime &&
                  scheduleEndTime ==
                      currentEndTime &&
                  scheduleRepeatDays.length ==
                      repeatDays.length &&
                  scheduleRepeatDays.toSet().containsAll(
                    repeatDays,
                  ) &&
                  repeatDays.toSet().containsAll(
                    scheduleRepeatDays,
                  ) &&
                  sameRepeatEndDate;

          if (!sameRepeatGroup) {
            continue;
          }

          batch.delete(doc.reference);
        }

        await batch.commit();
      }

      final calendarEventId =
      widget.schedule['calendar_event_id']
          ?.toString();

      final calendarId =
      widget.schedule['calendar_id']?.toString();

      if (calendarEventId != null &&
          calendarEventId.isNotEmpty &&
          calendarId != null &&
          calendarId.isNotEmpty) {
        try {
          final plugin = DeviceCalendarPlugin();

          debugPrint("기기 원본 일정 삭제는 삼성 캘린더에서 진행하세요.");
        } catch (e) {
          debugPrint(
            '기기 캘린더 삭제 오류: $e',
          );
        }
      }

      if (context.mounted) {
        Navigator.pop(context, true);
      }
    } catch (e, stackTrace) {
      debugPrint('❌ 일정 삭제 오류: $e');
      debugPrint('$stackTrace');
    }
  }


  Future<void> _savePlaceChanges({
    required String placeName,
    required String placeAddress,
    required dynamic latitude,
    required dynamic longitude,
  }) async {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return;

    final String? docId =
        widget.schedule['docId']?.toString() ??
            widget.schedule['calendar_event_id']?.toString();

    if (docId == null || docId.isEmpty) return;

    await FirebaseFirestore.instance
        .collection('users')
        .doc(uid)
        .collection('schedules')
        .doc(docId)
        .set({
      'place_name': placeName,
      'location_name': placeName,
      'location': placeName,
      'place_address': placeAddress,
      'place_lat': latitude,
      'place_lng': longitude,
      'updated_at': FieldValue.serverTimestamp(),
    }, SetOptions(merge: true));
  }

  @override
  Widget build(BuildContext context) {
    final bool isDark =
        Theme.of(context).brightness == Brightness.dark;

    final Color sheetBackground =
    isDark ? const Color(0xFF121212) : Colors.white;

    final Color fieldBackground =
    isDark ? const Color(0xFF223346) : const Color(0xFFF5F9FC);

    final Color borderColor =
    isDark ? const Color(0xFF3A3A3A) : const Color(0xFFE3EDF5);

    final Color titleColor =
    isDark ? Colors.white : Colors.black87;

    final Color hintColor =
    isDark ? Colors.white54 : Colors.grey;

    final Color iconColor =
    isDark ? Colors.white60 : Colors.grey;

    final Color handleColor =
    isDark ? const Color(0xFF555555) : Colors.grey.shade300;

    final Color colorBorder =
    isDark ? const Color(0xFF555555) : Colors.grey.shade300;

    final bool isDeviceCalendar =
        widget.schedule['is_device_calendar'] == true ||
            widget.schedule['is_samsung'] == true ||
            (widget.schedule['calendar_event_id'] != null &&
                widget.schedule['calendar_event_id']
                    .toString()
                    .isNotEmpty);

    return Container(
      padding: const EdgeInsets.fromLTRB(24, 12, 24, 24),
      decoration: BoxDecoration(
        color: sheetBackground,
        borderRadius: const BorderRadius.vertical(
          top: Radius.circular(28),
        ),
      ),
      child: SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 40,
                  height: 4,
                  margin: const EdgeInsets.only(bottom: 20),
                  decoration: BoxDecoration(
                    color: handleColor,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),

              Row(
                children: [
                  Expanded(
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: fieldBackground,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: borderColor,
                        ),
                      ),
                      child: TextField(
                        controller: _titleController,
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.bold,
                          color: titleColor,
                        ),
                        decoration: InputDecoration(
                          hintText: "일정 제목 입력",
                          hintStyle: TextStyle(
                            color: hintColor,
                          ),
                          border: InputBorder.none,
                          isDense: true,
                        ),
                      ),
                    ),
                  ),

                  if (!isDeviceCalendar) ...[
                    const SizedBox(width: 8),
                    IconButton(
                      icon: const Icon(
                        Icons.delete_outline,
                        color: Colors.redAccent,
                      ),
                      onPressed: () => _deleteSchedule(context),
                    ),
                  ],
                ],
              ),

              const SizedBox(height: 20),

              Row(
                children: [
                  Text(
                    "일정 색상",
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.bold,
                      color: titleColor,
                    ),
                  ),
                  const Spacer(),
                  GestureDetector(
                    onTap: _showColorPickerPopup,
                    child: Container(
                      width: 28,
                      height: 28,
                      decoration: BoxDecoration(
                        color: Color(_currentColor),
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: colorBorder,
                          width: 1,
                        ),
                      ),
                    ),
                  ),
                ],
              ),

              const SizedBox(height: 16),

              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 4,
                ),
                decoration: BoxDecoration(
                  color: fieldBackground,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: borderColor,
                  ),
                ),
                child: TextField(
                  controller: _locationController,
                  readOnly: true,
                  onTap: _openMapSelection,
                  style: TextStyle(
                    fontSize: 15,
                    color: titleColor,
                  ),
                  decoration: InputDecoration(
                    icon: Icon(
                      Icons.location_on_outlined,
                      color: iconColor,
                      size: 20,
                    ),
                    hintText: "장소 추가",
                    hintStyle: TextStyle(
                      color: hintColor,
                    ),
                    border: InputBorder.none,
                    isDense: true,
                  ),
                ),
              ),

              const SizedBox(height: 16),

              SwitchListTile(
                title: Text(
                  "강제모드 (일정 집중)",
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.bold,
                    color: titleColor,
                  ),
                ),
                value: _isForcedMode,
                activeColor: const Color(0xFF38BDF8),
                contentPadding: EdgeInsets.zero,
                onChanged: (val) {
                  setState(() {
                    _isForcedMode = val;
                  });
                },
              ),

              const SizedBox(height: 24),

              SizedBox(
                width: double.infinity,
                height: 48,
                child: ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF38BDF8),
                    foregroundColor: Colors.white,
                    elevation: 0,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  onPressed: _isLoading
                      ? null
                      : () => _updateScheduleChanges(context),
                  child: _isLoading
                      ? const CircularProgressIndicator(
                    color: Colors.white,
                  )
                      : const Text(
                    "저장하기",
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.bold,
                      color: Colors.white,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }}
