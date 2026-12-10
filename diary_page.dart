
import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:intl/intl.dart';
import 'write_diary_page.dart';

class DiaryPage extends StatefulWidget {
  const DiaryPage({super.key});

  @override
  State<DiaryPage> createState() => _DiaryPageState();
}

class _DiaryPageState extends State<DiaryPage> {
  static const Color pointColor = Color(0xFF38BDF8);

  DateTime _selectedMonth = DateTime.now();

  bool get _isDark =>
      Theme.of(context).brightness == Brightness.dark;

  Color get _bgColor => _isDark
      ? const Color(0xFF121212)
      : const Color(0xFFF5F9FC);

  Color get _cardColor => _isDark
      ? const Color(0xFF1E293B)
      : Colors.white;

  Color get _textColor => _isDark
      ? const Color(0xFFF1F5F9)
      : const Color(0xFF0F172A);

  Color get _subColor => _isDark
      ? const Color(0xFF94A3B8)
      : const Color(0xFF64748B);

  Color get _borderColor => _isDark
      ? const Color(0xFF334155)
      : const Color(0xFFE2E8F0);

  CollectionReference<Map<String, dynamic>>? get _diaryRef {
    final user = FirebaseAuth.instance.currentUser;

    if (user == null) return null;

    return FirebaseFirestore.instance
        .collection('users')
        .doc(user.uid)
        .collection('study_diaries');
  }

  BoxDecoration _decoration() {
    return BoxDecoration(
      color: _cardColor,
      borderRadius: BorderRadius.circular(20),
      border: Border.all(color: _borderColor),
    );
  }

  void _changeMonth(int amount) {
    setState(() {
      _selectedMonth = DateTime(
        _selectedMonth.year,
        _selectedMonth.month + amount,
        1,
      );
    });
  }

  void _showMessage(String message) {
    if (!mounted) return;

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  IconData _emotionIcon(String emotion) {
    switch (emotion) {
      case '화남':
        return Icons.fmd_bad_rounded;
      case '뿌듯':
        return Icons.stars_rounded;
      case '행복':
        return Icons.sentiment_very_satisfied_rounded;
      case '즐거움':
        return Icons.celebration_rounded;
      case '우울':
        return Icons.wb_cloudy_rounded;
      case '불안':
        return Icons.waves_rounded;
      case '슬픔':
        return Icons.water_drop_rounded;
      case '아픔':
        return Icons.medical_services_rounded;
      case '짜증':
        return Icons.bolt_rounded;
      case '피곤':
        return Icons.nights_stay_rounded;
      case '설렘':
        return Icons.favorite_rounded;
      default:
        return Icons.spa_rounded;
    }
  }

  Color _emotionColor(String emotion) {
    switch (emotion) {
      case '화남':
        return const Color(0xFFEF4444);
      case '뿌듯':
        return const Color(0xFFF59E0B);
      case '즐거움':
        return const Color(0xFFF472B6);
      case '우울':
        return const Color(0xFF94A3B8);
      case '불안':
        return const Color(0xFF64748B);
      case '슬픔':
        return const Color(0xFF60A5FA);
      case '아픔':
        return const Color(0xFF34D399);
      case '짜증':
        return const Color(0xFFFB923C);
      case '피곤':
        return const Color(0xFF64748B);
      case '설렘':
        return const Color(0xFFFB7185);
      default:
        return pointColor;
    }
  }

  DateTime? _parseDate(dynamic value) {
    if (value is Timestamp) {
      return value.toDate().toLocal();
    }

    if (value is DateTime) {
      return value;
    }

    return DateTime.tryParse(value?.toString() ?? '');
  }

  String _dateText(DateTime? date) {
    if (date == null) return '날짜 미지정';

    const weekdays = [
      '월요일',
      '화요일',
      '수요일',
      '목요일',
      '금요일',
      '토요일',
      '일요일',
    ];

    return '${date.month}월 ${date.day}일 '
        '${weekdays[date.weekday - 1]}';
  }

  // 새 일기 작성
  Future<void> _writeDiary() async {
    if (FirebaseAuth.instance.currentUser == null) {
      _showMessage('로그인이 필요합니다.');
      return;
    }

    final result = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => WriteDiaryPage(
          date: DateTime.now(),
          canEdit: true,
        ),
      ),
    );

    if (!mounted) return;

    if (result == true) {
      setState(() {
        _selectedMonth = DateTime.now();
      });
    }
  }

  // 기존 일기 열기
  Future<void> _openDiary(
      QueryDocumentSnapshot<Map<String, dynamic>> doc, {
        bool canEdit = false,
      }) async {
    final data = doc.data();

    final date = _parseDate(data['date']);

    if (canEdit && date == null) {
      _showMessage('일기의 날짜 정보를 확인할 수 없습니다.');
      return;
    }

    await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => WriteDiaryPage(
          docId: doc.id,
          sessionId: data['session_id']?.toString(),
          existingContent:
          data['study_review']?.toString() ?? '',
          existingEmotion:
          data['emotion']?.toString() ?? '평온',
          date: date,
          canEdit: canEdit,
        ),
      ),
    );
  }

  // 일기 삭제
  Future<void> _deleteDiary(
      QueryDocumentSnapshot<Map<String, dynamic>> doc,
      ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          backgroundColor: _cardColor,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(24),
          ),
          title: Text(
            '일기 삭제',
            style: TextStyle(
              color: _textColor,
              fontSize: 19,
              fontWeight: FontWeight.w700,
            ),
          ),
          content: Text(
            '작성한 일기를 삭제하시겠습니까?\n'
                '삭제한 일기는 복구할 수 없습니다.',
            style: TextStyle(
              color: _subColor,
              fontSize: 14,
              height: 1.6,
            ),
          ),
          actions: [
            TextButton(
              onPressed: () {
                Navigator.pop(dialogContext, false);
              },
              child: Text(
                '취소',
                style: TextStyle(color: _subColor),
              ),
            ),
            TextButton(
              onPressed: () {
                Navigator.pop(dialogContext, true);
              },
              child: const Text(
                '삭제',
                style: TextStyle(
                  color: Color(0xFFEF4444),
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ],
        );
      },
    );

    if (confirmed != true || !mounted) return;

    try {
      await doc.reference.delete();
      _showMessage('일기가 삭제되었습니다.');
    } catch (e) {
      debugPrint('일기 삭제 오류: $e');
      _showMessage('일기를 삭제하지 못했습니다.');
    }
  }

  // 상단 제목

  Widget _buildHeader() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(2, 4, 2, 0),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'NEUROSTAY DIARY',
                  style: TextStyle(
                    color: pointColor,
                    fontSize: 11,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 1.5,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  '학습 일기',
                  style: TextStyle(
                    color: _textColor,
                    fontSize: 27,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -1,
                  ),
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: '일기 검색',
            onPressed: _showDiarySearch,
            icon: Icon(
              Icons.search_rounded,
              color: _textColor,
              size: 27,
            ),
          ),
        ],
      ),
    );
  }


  Future<void> _showDiarySearch() async {
    final ref = _diaryRef;

    if (ref == null) {
      _showMessage('로그인이 필요합니다.');
      return;
    }

    String keyword = '';

    final selected =
    await showModalBottomSheet<
        QueryDocumentSnapshot<Map<String, dynamic>>>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) {
        return StatefulBuilder(
          builder: (context, setSheetState) {
            return Container(
              height: MediaQuery.of(context).size.height * 0.85,
              padding: EdgeInsets.only(
                left: 20,
                right: 20,
                top: 12,
                bottom: MediaQuery.of(context).viewInsets.bottom,
              ),
              decoration: BoxDecoration(
                color: _cardColor,
                borderRadius: const BorderRadius.vertical(
                  top: Radius.circular(28),
                ),
              ),
              child: SafeArea(
                top: false,
                child: Column(
                  children: [
                    Container(
                      width: 36,
                      height: 4,
                      decoration: BoxDecoration(
                        color: _borderColor,
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                    const SizedBox(height: 20),

                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            '일기 검색',
                            style: TextStyle(
                              color: _textColor,
                              fontSize: 21,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                        IconButton(
                          onPressed: () {
                            Navigator.pop(sheetContext);
                          },
                          icon: Icon(
                            Icons.close_rounded,
                            color: _subColor,
                          ),
                        ),
                      ],
                    ),

                    const SizedBox(height: 14),

                    TextField(
                      autofocus: true,
                      cursorColor: pointColor,
                      style: TextStyle(
                        color: _textColor,
                        fontSize: 15,
                      ),
                      onChanged: (value) {
                        setSheetState(() {
                          keyword = value.trim().toLowerCase();
                        });
                      },
                      decoration: InputDecoration(
                        hintText: '내용, 날짜, 감정 검색',
                        hintStyle: TextStyle(
                          color: _subColor,
                          fontSize: 14,
                        ),
                        prefixIcon: const Icon(
                          Icons.search_rounded,
                          color: pointColor,
                        ),
                        filled: true,
                        fillColor: _bgColor,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(15),
                          borderSide: BorderSide.none,
                        ),
                        enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(15),
                          borderSide: BorderSide(
                            color: _borderColor,
                          ),
                        ),
                        focusedBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(15),
                          borderSide: const BorderSide(
                            color: pointColor,
                            width: 1.5,
                          ),
                        ),
                      ),
                    ),

                    const SizedBox(height: 18),

                    Expanded(
                      child: StreamBuilder<
                          QuerySnapshot<Map<String, dynamic>>>(
                        stream: ref
                            .orderBy('date', descending: true)
                            .snapshots(),
                        builder: (context, snapshot) {
                          if (snapshot.hasError) {
                            return Center(
                              child: Text(
                                '일기를 불러오지 못했습니다.',
                                style: TextStyle(color: _subColor),
                              ),
                            );
                          }

                          if (!snapshot.hasData) {
                            return const Center(
                              child: CircularProgressIndicator(
                                color: pointColor,
                              ),
                            );
                          }

                          if (keyword.isEmpty) {
                            return Center(
                              child: Text(
                                '검색어를 입력해 주세요.',
                                style: TextStyle(
                                  color: _subColor,
                                  fontSize: 14,
                                ),
                              ),
                            );
                          }

                          final results =
                          snapshot.data!.docs.where((doc) {
                            final data = doc.data();

                            final content =
                            (data['study_review'] ?? '')
                                .toString()
                                .toLowerCase();

                            final emotion =
                            (data['emotion'] ?? '')
                                .toString()
                                .toLowerCase();

                            final date =
                            (data['date'] ?? '')
                                .toString()
                                .toLowerCase();

                            final formattedDate =
                            _dateText(_parseDate(data['date']));

                            return content.contains(keyword) ||
                                emotion.contains(keyword) ||
                                date.contains(keyword) ||
                                formattedDate.contains(keyword);
                          }).toList();

                          if (results.isEmpty) {
                            return Center(
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    Icons.search_off_rounded,
                                    color: _subColor,
                                    size: 42,
                                  ),
                                  const SizedBox(height: 12),
                                  Text(
                                    '검색 결과가 없습니다.',
                                    style: TextStyle(
                                      color: _subColor,
                                      fontSize: 14,
                                    ),
                                  ),
                                ],
                              ),
                            );
                          }

                          return ListView.separated(
                            keyboardDismissBehavior:
                            ScrollViewKeyboardDismissBehavior
                                .onDrag,
                            itemCount: results.length,
                            separatorBuilder: (_, __) =>
                            const SizedBox(height: 10),
                            itemBuilder: (context, index) {
                              final doc = results[index];
                              final data = doc.data();

                              final emotion =
                                  data['emotion']?.toString() ??
                                      '평온';

                              final content =
                                  data['study_review']?.toString() ??
                                      '';

                              final date = _parseDate(data['date']);
                              final color = _emotionColor(emotion);

                              return Material(
                                color: _bgColor,
                                borderRadius:
                                BorderRadius.circular(16),
                                child: InkWell(
                                  borderRadius:
                                  BorderRadius.circular(16),
                                  onTap: () {
                                    Navigator.pop(
                                      sheetContext,
                                      doc,
                                    );
                                  },
                                  child: Padding(
                                    padding: const EdgeInsets.all(15),
                                    child: Row(
                                      children: [
                                        Container(
                                          width: 44,
                                          height: 44,
                                          decoration: BoxDecoration(
                                            color:
                                            color.withOpacity(0.12),
                                            borderRadius:
                                            BorderRadius.circular(13),
                                          ),
                                          child: Icon(
                                            _emotionIcon(emotion),
                                            color: color,
                                            size: 23,
                                          ),
                                        ),

                                        const SizedBox(width: 12),

                                        Expanded(
                                          child: Column(
                                            crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                            children: [
                                              Text(
                                                _dateText(date),
                                                style: TextStyle(
                                                  color: _textColor,
                                                  fontSize: 14,
                                                  fontWeight:
                                                  FontWeight.w700,
                                                ),
                                              ),
                                              const SizedBox(height: 5),
                                              Text(
                                                content,
                                                maxLines: 2,
                                                overflow:
                                                TextOverflow.ellipsis,
                                                style: TextStyle(
                                                  color: _subColor,
                                                  fontSize: 13,
                                                  height: 1.5,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),

                                        Icon(
                                          Icons.chevron_right_rounded,
                                          color: _subColor,
                                          size: 19,
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              );
                            },
                          );
                        },
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );

    if (!mounted || selected == null) return;

    await _openDiary(selected);
  }


  // 오늘의 일기 작성 카드
  Widget _buildWriteCard() {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: _writeDiary,
        borderRadius: BorderRadius.circular(22),
        child: Ink(
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            gradient: const LinearGradient(
              colors: [
                Color(0xFF38BDF8),
                Color(0xFF0EA5E9),
              ],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
            borderRadius: BorderRadius.circular(22),
          ),
          child: Row(
            children: [
              Container(
                width: 52,
                height: 52,
                decoration: BoxDecoration(
                  color: Colors.white.withOpacity(0.2),
                  borderRadius: BorderRadius.circular(17),
                ),
                child: const Icon(
                  Icons.edit_note_rounded,
                  size: 31,
                  color: Colors.white,
                ),
              ),
              const SizedBox(width: 15),
              const Expanded(
                child: Column(
                  crossAxisAlignment:
                  CrossAxisAlignment.start,
                  children: [
                    Text(
                      '오늘의 일기 작성',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 17,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    SizedBox(height: 6),
                    Text(
                      '오늘 하루를 기록해 보세요.',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
              ),
              const Icon(
                Icons.add_rounded,
                color: Colors.white,
                size: 27,
              ),
            ],
          ),
        ),
      ),
    );
  }

  // 월 이동
  Widget _buildMonthSelector() {
    final now = DateTime.now();

    final isCurrentMonth =
        _selectedMonth.year == now.year &&
            _selectedMonth.month == now.month;

    return Container(
      decoration: _decoration(),
      padding: const EdgeInsets.symmetric(
        horizontal: 8,
        vertical: 5,
      ),
      child: Row(
        children: [
          IconButton(
            tooltip: '이전 달',
            onPressed: () => _changeMonth(-1),
            icon: Icon(
              Icons.chevron_left_rounded,
              color: _textColor,
            ),
          ),
          Expanded(
            child: Text(
              '${_selectedMonth.year}년 '
                  '${_selectedMonth.month}월',
              textAlign: TextAlign.center,
              style: TextStyle(
                color: _textColor,
                fontSize: 17,
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
          IconButton(
            tooltip: '다음 달',
            onPressed: isCurrentMonth
                ? null
                : () => _changeMonth(1),
            icon: Icon(
              Icons.chevron_right_rounded,
              color: isCurrentMonth
                  ? _subColor.withOpacity(0.3)
                  : _textColor,
            ),
          ),
        ],
      ),
    );
  }

  // 월간 기록 요약
  Widget _buildSummary(
      List<QueryDocumentSnapshot<Map<String, dynamic>>> docs,
      ) {
    final recordedDates = docs
        .map((doc) => doc.data()['date']?.toString() ?? '')
        .where((date) => date.isNotEmpty)
        .toSet();

    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: 18,
        vertical: 20,
      ),
      decoration: _decoration(),
      child: Row(
        children: [
          Expanded(
            child: _summaryItem(
              icon: Icons.menu_book_rounded,
              title: '작성한 일기',
              value: '${docs.length}개',
            ),
          ),
          Container(
            width: 1,
            height: 50,
            color: _borderColor,
          ),
          Expanded(
            child: _summaryItem(
              icon: Icons.calendar_month_rounded,
              title: '기록한 날짜',
              value: '${recordedDates.length}일',
            ),
          ),
        ],
      ),
    );
  }

  Widget _summaryItem({
    required IconData icon,
    required String title,
    required String value,
  }) {
    return Column(
      children: [
        Icon(
          icon,
          color: pointColor,
          size: 22,
        ),
        const SizedBox(height: 9),
        Text(
          title,
          style: TextStyle(
            color: _subColor,
            fontSize: 12,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          value,
          style: TextStyle(
            color: _textColor,
            fontSize: 23,
            fontWeight: FontWeight.w800,
          ),
        ),
      ],
    );
  }

  // 일기 카드
  Widget _buildDiaryCard(
      QueryDocumentSnapshot<Map<String, dynamic>> doc,
      ) {
    final data = doc.data();

    final emotion =
        data['emotion']?.toString() ?? '평온';

    final content =
        data['study_review']?.toString() ?? '';

    final date = _parseDate(data['date']);

    final color = _emotionColor(emotion);

    final hasSession =
        (data['session_id']?.toString() ?? '')
            .trim()
            .isNotEmpty;

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      decoration: _decoration(),
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(20),
        child: InkWell(
          onTap: () => _openDiary(doc),
          borderRadius: BorderRadius.circular(20),
          child: Padding(
            padding: const EdgeInsets.all(17),
            child: Column(
              crossAxisAlignment:
              CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      width: 47,
                      height: 47,
                      decoration: BoxDecoration(
                        color: color.withOpacity(0.12),
                        borderRadius:
                        BorderRadius.circular(15),
                      ),
                      child: Icon(
                        _emotionIcon(emotion),
                        color: color,
                        size: 25,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment:
                        CrossAxisAlignment.start,
                        children: [
                          Text(
                            _dateText(date),
                            style: TextStyle(
                              color: _textColor,
                              fontSize: 15,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 5),
                          Text(
                            emotion,
                            style: TextStyle(
                              color: color,
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    ),
                    PopupMenuButton<String>(
                      tooltip: '일기 관리',
                      color: _cardColor,
                      icon: Icon(
                        Icons.more_horiz_rounded,
                        color: _subColor,
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius:
                        BorderRadius.circular(14),
                      ),
                      onSelected: (value) {
                        if (value == 'edit') {
                          _openDiary(doc, canEdit: true);
                        } else if (value == 'delete') {
                          _deleteDiary(doc);
                        }
                      },
                      itemBuilder: (_) => [
                        const PopupMenuItem(
                          value: 'edit',
                          child: Row(
                            children: [
                              Icon(
                                Icons.edit_outlined,
                                size: 18,
                              ),
                              SizedBox(width: 10),
                              Text('수정하기'),
                            ],
                          ),
                        ),
                        const PopupMenuItem(
                          value: 'delete',
                          child: Row(
                            children: [
                              Icon(
                                Icons.delete_outline,
                                size: 18,
                                color: Color(0xFFEF4444),
                              ),
                              SizedBox(width: 10),
                              Text(
                                '삭제하기',
                                style: TextStyle(
                                  color: Color(0xFFEF4444),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                Text(
                  content.isEmpty
                      ? '작성된 내용이 없습니다.'
                      : content,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: _textColor,
                    fontSize: 14,
                    height: 1.7,
                  ),
                ),
                const SizedBox(height: 14),
                Divider(
                  height: 1,
                  color: _borderColor,
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Icon(
                      hasSession
                          ? Icons.link_rounded
                          : Icons.notes_rounded,
                      color: _subColor,
                      size: 15,
                    ),
                    const SizedBox(width: 5),
                    Expanded(
                      child: Text(
                        hasSession
                            ? '학습 세션 연결'
                            : '학습 일기',
                        style: TextStyle(
                          color: _subColor,
                          fontSize: 11,
                        ),
                      ),
                    ),
                    Text(
                      '${NumberFormat('#,###').format(content.characters.length)}자',
                      style: TextStyle(
                        color: _subColor,
                        fontSize: 11,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Icon(
                      Icons.chevron_right_rounded,
                      color: _subColor,
                      size: 17,
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  // 일기가 없을 때
  Widget _buildEmpty() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(
        horizontal: 20,
        vertical: 38,
      ),
      decoration: _decoration(),
      child: Column(
        children: [
          Container(
            width: 68,
            height: 68,
            decoration: BoxDecoration(
              color: pointColor.withOpacity(0.1),
              borderRadius: BorderRadius.circular(23),
            ),
            child: const Icon(
              Icons.auto_stories_rounded,
              color: pointColor,
              size: 32,
            ),
          ),
          const SizedBox(height: 17),
          Text(
            '아직 작성한 일기가 없어요',
            style: TextStyle(
              color: _textColor,
              fontSize: 16,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            '이번 달의 학습 기록을 남겨 보세요.',
            textAlign: TextAlign.center,
            style: TextStyle(
              color: _subColor,
              fontSize: 13,
            ),
          ),
        ],
      ),
    );
  }

  // Firebase 실시간 일기 목록

  Widget _buildDiaryList() {
    final ref = _diaryRef;

    if (ref == null) {
      return Padding(
        padding: const EdgeInsets.all(30),
        child: Center(
          child: Text(
            '로그인이 필요합니다.',
            style: TextStyle(color: _subColor),
          ),
        ),
      );
    }

    final start = DateTime(
      _selectedMonth.year,
      _selectedMonth.month,
      1,
    );

    final end = DateTime(
      _selectedMonth.year,
      _selectedMonth.month + 1,
      1,
    );

    final startStr = DateFormat('yyyy-MM-dd').format(start);
    final endStr = DateFormat('yyyy-MM-dd').format(end);

    return StreamBuilder<
        QuerySnapshot<Map<String, dynamic>>>(
      stream: ref
          .where(
        'date',
        isGreaterThanOrEqualTo: startStr,
      )
          .where(
        'date',
        isLessThan: endStr,
      )
          .orderBy('date', descending: true)
          .snapshots(),
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              children: [
                const Icon(
                  Icons.error_outline_rounded,
                  color: Color(0xFFEF4444),
                  size: 30,
                ),
                const SizedBox(height: 12),
                Text(
                  '일기를 불러오지 못했습니다.',
                  style: TextStyle(color: _subColor),
                ),
                TextButton(
                  onPressed: () => setState(() {}),
                  child: const Text(
                    '다시 시도',
                    style: TextStyle(color: pointColor),
                  ),
                ),
              ],
            ),
          );
        }

        if (!snapshot.hasData) {
          return const Padding(
            padding: EdgeInsets.all(40),
            child: Center(
              child: CircularProgressIndicator(
                color: pointColor,
              ),
            ),
          );
        }

        final docs = snapshot.data!.docs;

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const SizedBox(height: 6),

            Row(
              children: [
                Text(
                  '지난 기록',
                  style: TextStyle(
                    color: _textColor,
                    fontSize: 17,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const Spacer(),
                Text(
                  '총 ${docs.length}개',
                  style: TextStyle(
                    color: _subColor,
                    fontSize: 12,
                  ),
                ),
              ],
            ),

            const SizedBox(height: 14),

            if (docs.isEmpty)
              _buildEmpty()
            else
              ...docs.map(_buildDiaryCard),
          ],
        );
      },
    );
  }

  // 전체 일기 화면
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: _bgColor,
      body: SafeArea(
        bottom: false,
        child: SingleChildScrollView(
          physics: const BouncingScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(
            20,
            18,
            20,
            30,
          ),
          child: Column(
            crossAxisAlignment:
            CrossAxisAlignment.stretch,
            children: [
              _buildHeader(),
              const SizedBox(height: 24),
              _buildWriteCard(),
              const SizedBox(height: 20),
              _buildMonthSelector(),
              const SizedBox(height: 14),
              _buildDiaryList(),
              const SizedBox(height: 15),
            ],
          ),
        ),
      ),
    );
  }
}
