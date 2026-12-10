
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:intl/intl.dart';

class WriteDiaryPage extends StatefulWidget {
  final String? docId;
  final String? sessionId;
  final String? existingContent;
  final String? existingEmotion;
  final DateTime? date;
  final bool canEdit;

  const WriteDiaryPage({
    super.key,
    this.docId,
    this.sessionId,
    this.existingContent,
    this.existingEmotion,
    this.date,
    this.canEdit = true,
  });

  @override
  State<WriteDiaryPage> createState() =>
      _WriteDiaryPageState();
}

class _WriteDiaryPageState extends State<WriteDiaryPage> {
  static const Color pointColor = Color(0xFF38BDF8);

  late final TextEditingController _controller;
  late final DateTime _diaryDate;

  String _selectedStatus = '평온';
  bool _isSaving = false;

  // =====================================================
  // 라이트 모드 / 다크 모드
  // =====================================================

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

  // =====================================================
  // 감정 데이터
  // =====================================================

  final List<Map<String, dynamic>> _statusOptions = [
    {
      'label': '화남',
      'icon': Icons.fmd_bad_rounded,
      'color': Color(0xFFEF4444),
    },
    {
      'label': '뿌듯',
      'icon': Icons.stars_rounded,
      'color': Color(0xFFF59E0B),
    },
    {
      'label': '행복',
      'icon': Icons.sentiment_very_satisfied_rounded,
      'color': Color(0xFF38BDF8),
    },
    {
      'label': '즐거움',
      'icon': Icons.celebration_rounded,
      'color': Color(0xFFF472B6),
    },
    {
      'label': '우울',
      'icon': Icons.wb_cloudy_rounded,
      'color': Color(0xFF94A3B8),
    },
    {
      'label': '평온',
      'icon': Icons.spa_rounded,
      'color': Color(0xFF38BDF8),
    },
    {
      'label': '불안',
      'icon': Icons.waves_rounded,
      'color': Color(0xFF64748B),
    },
    {
      'label': '슬픔',
      'icon': Icons.water_drop_rounded,
      'color': Color(0xFF60A5FA),
    },
    {
      'label': '아픔',
      'icon': Icons.medical_services_rounded,
      'color': Color(0xFF34D399),
    },
    {
      'label': '짜증',
      'icon': Icons.bolt_rounded,
      'color': Color(0xFFFB923C),
    },
    {
      'label': '피곤',
      'icon': Icons.nights_stay_rounded,
      'color': Color(0xFF64748B),
    },
    {
      'label': '설렘',
      'icon': Icons.favorite_rounded,
      'color': Color(0xFFFB7185),
    },
  ];

  Map<String, dynamic> get _currentStatus =>
      _statusOptions.firstWhere(
            (e) => e['label'] == _selectedStatus,
        orElse: () => _statusOptions[5],
      );

  bool get _canSave =>
      widget.canEdit &&
          !_isSaving &&
          _controller.text.trim().isNotEmpty;

  // =====================================================
  // 초기화
  // =====================================================

  @override
  void initState() {
    super.initState();

    _diaryDate = widget.date ?? DateTime.now();

    _controller = TextEditingController(
      text: widget.existingContent ?? '',
    );

    _controller.addListener(_onContentChanged);

    if (widget.existingEmotion != null &&
        _statusOptions.any(
              (e) => e['label'] == widget.existingEmotion,
        )) {
      _selectedStatus = widget.existingEmotion!;
    }

    // 새 일기 작성 시 감정 선택창 표시
    if (widget.docId == null && widget.canEdit) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          _showEmotionPicker();
        }
      });
    }
  }

  void _onContentChanged() {
    if (!mounted) return;
    setState(() {});
  }

  @override
  void dispose() {
    _controller.removeListener(_onContentChanged);
    _controller.dispose();
    super.dispose();
  }

  // =====================================================
  // 날짜 형식
  // =====================================================

  String _formatDate(DateTime date) {
    const weekdays = [
      '월요일',
      '화요일',
      '수요일',
      '목요일',
      '금요일',
      '토요일',
      '일요일',
    ];

    return '${date.year}년 '
        '${date.month}월 '
        '${date.day}일 '
        '${weekdays[date.weekday - 1]}';
  }

  // =====================================================
  // 공통 카드 디자인
  // =====================================================

  BoxDecoration _cardDecoration({
    double radius = 22,
  }) {
    return BoxDecoration(
      color: _cardColor,
      borderRadius: BorderRadius.circular(radius),
      border: Border.all(
        color: _borderColor,
        width: 1,
      ),
      boxShadow: _isDark
          ? []
          : [
        BoxShadow(
          color: const Color(0xFF64748B)
              .withOpacity(0.035),
          blurRadius: 16,
          offset: const Offset(0, 4),
        ),
      ],
    );
  }

  // =====================================================
  // 감정 선택창
  // =====================================================

  Future<void> _showEmotionPicker() async {
    if (!widget.canEdit || _isSaving) return;

    FocusScope.of(context).unfocus();

    final selected = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (sheetContext) {
        return Container(
          height: MediaQuery.of(sheetContext).size.height *
              0.72,
          decoration: BoxDecoration(
            color: _cardColor,
            borderRadius: const BorderRadius.vertical(
              top: Radius.circular(30),
            ),
          ),
          child: SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(
                22,
                12,
                22,
                16,
              ),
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

                  const SizedBox(height: 22),

                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          '오늘의 마음 상태',
                          style: TextStyle(
                            fontSize: 21,
                            fontWeight: FontWeight.w800,
                            color: _textColor,
                            letterSpacing: -0.5,
                          ),
                        ),
                      ),

                      IconButton(
                        tooltip: '닫기',
                        onPressed: () {
                          Navigator.pop(sheetContext);
                        },
                        icon: Icon(
                          Icons.close_rounded,
                          color: _subColor,
                          size: 23,
                        ),
                      ),
                    ],
                  ),

                  const SizedBox(height: 16),

                  Expanded(
                    child: GridView.builder(
                      padding: const EdgeInsets.only(
                        bottom: 10,
                      ),
                      gridDelegate:
                      const SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: 3,
                        mainAxisSpacing: 12,
                        crossAxisSpacing: 12,
                        childAspectRatio: 1.08,
                      ),
                      itemCount: _statusOptions.length,
                      itemBuilder: (context, index) {
                        final option = _statusOptions[index];

                        final String label =
                        option['label'] as String;

                        final IconData icon =
                        option['icon'] as IconData;

                        final Color color =
                        option['color'] as Color;

                        final bool isSelected =
                            _selectedStatus == label;

                        return Material(
                          color: Colors.transparent,
                          borderRadius:
                          BorderRadius.circular(18),
                          child: InkWell(
                            borderRadius:
                            BorderRadius.circular(18),
                            onTap: () {
                              Navigator.pop(
                                sheetContext,
                                label,
                              );
                            },
                            child: AnimatedContainer(
                              duration: const Duration(
                                milliseconds: 180,
                              ),
                              decoration: BoxDecoration(
                                color: isSelected
                                    ? pointColor.withOpacity(
                                  0.12,
                                )
                                    : _bgColor,
                                borderRadius:
                                BorderRadius.circular(18),
                                border: Border.all(
                                  color: isSelected
                                      ? pointColor
                                      : _borderColor,
                                  width: isSelected ? 1.6 : 1,
                                ),
                              ),
                              child: Stack(
                                children: [
                                  Center(
                                    child: Column(
                                      mainAxisSize:
                                      MainAxisSize.min,
                                      children: [
                                        Container(
                                          width: 43,
                                          height: 43,
                                          decoration:
                                          BoxDecoration(
                                            color: color
                                                .withOpacity(
                                              0.12,
                                            ),
                                            borderRadius:
                                            BorderRadius
                                                .circular(
                                              14,
                                            ),
                                          ),
                                          child: Icon(
                                            icon,
                                            color: color,
                                            size: 27,
                                          ),
                                        ),

                                        const SizedBox(
                                          height: 9,
                                        ),

                                        Text(
                                          label,
                                          style: TextStyle(
                                            fontSize: 13,
                                            color: _textColor,
                                            fontWeight:
                                            isSelected
                                                ? FontWeight
                                                .w800
                                                : FontWeight
                                                .w500,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),

                                  if (isSelected)
                                    const Positioned(
                                      top: 8,
                                      right: 8,
                                      child: Icon(
                                        Icons.check_circle,
                                        color: pointColor,
                                        size: 16,
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );

    if (!mounted || selected == null) return;

    setState(() {
      _selectedStatus = selected;
    });
  }

  // =====================================================
  // 메시지 표시
  // =====================================================

  void _showMessage(
      String message, {
        bool isError = false,
      }) {
    if (!mounted) return;

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          message,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 14,
            fontWeight: FontWeight.w500,
          ),
        ),
        backgroundColor: isError
            ? const Color(0xFFEF4444)
            : const Color(0xFF0284C7),
        behavior: SnackBarBehavior.floating,
        margin: const EdgeInsets.all(16),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
        ),
      ),
    );
  }

  // =====================================================
  // Firebase 일기 저장
  // =====================================================

  Future<void> _saveDiary() async {
    if (!_canSave) return;

    final user = FirebaseAuth.instance.currentUser;

    if (user == null) {
      _showMessage(
        '로그인이 필요합니다.',
        isError: true,
      );
      return;
    }

    final content = _controller.text.trim();

    final date = DateFormat(
      'yyyy-MM-dd',
    ).format(_diaryDate);

    FocusScope.of(context).unfocus();

    setState(() {
      _isSaving = true;
    });

    try {
      final collection = FirebaseFirestore.instance
          .collection('users')
          .doc(user.uid)
          .collection('study_diaries');

      final diaryRef = widget.docId != null
          ? collection.doc(widget.docId)
          : collection.doc();

      final Map<String, dynamic> data = {
        'date': date,
        'study_review': content,
        'emotion': _selectedStatus,
      };

      // 기존 일기 수정 시 연결된 세션 ID 보존
      if (widget.sessionId != null) {
        data['session_id'] = widget.sessionId;
      } else if (widget.docId == null) {
        data['session_id'] = '';
      }

      await diaryRef.set(
        data,
        SetOptions(merge: true),
      );

      if (!mounted) return;

      _showMessage('학습 일기가 저장되었습니다.');

      Navigator.pop(context, true);
    } catch (e) {
      debugPrint('일기 저장 오류: $e');

      if (!mounted) return;

      _showMessage(
        '일기를 저장하지 못했습니다.',
        isError: true,
      );
    } finally {
      if (mounted) {
        setState(() {
          _isSaving = false;
        });
      }
    }
  }

  // =====================================================
  // 상단 날짜 및 제목
  // =====================================================

  Widget _buildHeader() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        3,
        6,
        3,
        2,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(
                Icons.calendar_today_rounded,
                color: pointColor,
                size: 15,
              ),

              const SizedBox(width: 7),

              Expanded(
                child: Text(
                  _formatDate(_diaryDate),
                  style: TextStyle(
                    color: _subColor,
                    fontSize: 13,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
            ],
          ),

          const SizedBox(height: 12),

          Text(
            !widget.canEdit
                ? '학습 기록'
                : widget.docId == null
                ? '오늘의 기록'
                : '학습 기록 수정',
            style: TextStyle(
              fontSize: 27,
              fontWeight: FontWeight.w800,
              letterSpacing: -1,
              color: _textColor,
            ),
          ),
        ],
      ),
    );
  }

  // =====================================================
  // 감정 표시 카드
  // =====================================================


  Widget _buildEmotionCard() {
    final Color color = _currentStatus['color'] as Color;
    final IconData icon = _currentStatus['icon'] as IconData;

    return Container(
      decoration: _cardDecoration(radius: 16),
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(16),
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: widget.canEdit && !_isSaving
              ? _showEmotionPicker
              : null,
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: 14,
              vertical: 12,
            ),
            child: Row(
              children: [
                AnimatedContainer(
                  duration: const Duration(milliseconds: 200),
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(
                    color: color.withOpacity(0.12),
                    borderRadius: BorderRadius.circular(11),
                  ),
                  child: Icon(
                    icon,
                    color: color,
                    size: 23,
                  ),
                ),

                const SizedBox(width: 12),

                Expanded(
                  child: Text(
                    '오늘의 감정',
                    style: TextStyle(
                      color: _textColor,
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),

                Text(
                  _selectedStatus,
                  style: TextStyle(
                    color: _textColor,
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                  ),
                ),

                if (widget.canEdit) ...[
                  const SizedBox(width: 8),
                  Icon(
                    Icons.chevron_right_rounded,
                    color: _subColor,
                    size: 20,
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  // =====================================================
  // 일기 입력 카드
  // =====================================================

  Widget _buildDiaryCard() {
    return Container(
      decoration: _cardDecoration(),
      padding: const EdgeInsets.fromLTRB(
        20,
        19,
        20,
        15,
      ),
      child: Column(
        crossAxisAlignment:
        CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: pointColor.withOpacity(0.12),
                  borderRadius:
                  BorderRadius.circular(11),
                ),
                child: const Icon(
                  Icons.edit_note_rounded,
                  color: pointColor,
                  size: 24,
                ),
              ),

              const SizedBox(width: 10),

              Expanded(
                child: Text(
                  '학습 기록',
                  style: TextStyle(
                    color: _textColor,
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),

          const SizedBox(height: 16),

          Divider(
            height: 1,
            thickness: 1,
            color: _borderColor,
          ),

          const SizedBox(height: 18),

          TextField(
            controller: _controller,
            readOnly: !widget.canEdit || _isSaving,
            minLines: 10,
            maxLines: null,
            keyboardType: TextInputType.multiline,
            textInputAction: TextInputAction.newline,
            cursorColor: pointColor,
            style: TextStyle(
              color: _textColor,
              fontSize: 18,
              height: 1.8,
              fontWeight: FontWeight.w400,
            ),
            decoration: InputDecoration(
              hintText: '오늘 하루를 자유롭게 기록해 보세요.',
              hintStyle: TextStyle(
                color: _subColor.withOpacity(0.65),
                fontSize: 15,
                height: 1.8,
              ),
              border: InputBorder.none,
              enabledBorder: InputBorder.none,
              focusedBorder: InputBorder.none,
              disabledBorder: InputBorder.none,
              filled: false,
              isCollapsed: true,
              contentPadding: EdgeInsets.zero,
            ),
          ),

          const SizedBox(height: 18),

          Divider(
            height: 1,
            thickness: 1,
            color: _borderColor,
          ),

          const SizedBox(height: 13),

          Row(
            children: [
              Icon(
                Icons.notes_rounded,
                size: 16,
                color: _subColor,
              ),

              const SizedBox(width: 6),

              Text(
                '학습 일기',
                style: TextStyle(
                  color: _subColor,
                  fontSize: 12,
                ),
              ),

              const Spacer(),

              Text(
                '${NumberFormat('#,###').format(
                  _controller.text.characters.length,
                )}자',
                style: TextStyle(
                  color: _subColor,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  // =====================================================
  // AI 피드백 안내 카드
  // =====================================================

  Widget _buildAIInfoCard() {
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: 15,
        vertical: 15,
      ),
      decoration: BoxDecoration(
        color: _isDark
            ? pointColor.withOpacity(0.08)
            : const Color(0xFFEAF7FF),
        borderRadius: BorderRadius.circular(17),
        border: Border.all(
          color: pointColor.withOpacity(0.16),
        ),
      ),
      child: Row(
        children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: pointColor.withOpacity(0.14),
              borderRadius: BorderRadius.circular(11),
            ),
            child: const Icon(
              Icons.auto_awesome_rounded,
              color: pointColor,
              size: 21,
            ),
          ),

          const SizedBox(width: 12),

          Expanded(
            child: Text(
              '작성한 일기는 AI 학습 피드백에 활용돼요.',
              style: TextStyle(
                color: _isDark
                    ? const Color(0xFFBAE6FD)
                    : const Color(0xFF0369A1),
                fontSize: 12,
                height: 1.6,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
        ],
      ),
    );
  }

  // =====================================================
  // 저장 버튼
  // =====================================================

  Widget _buildSaveButton() {
    return SizedBox(
      width: double.infinity,
      height: 56,
      child: ElevatedButton(
        onPressed: _canSave ? _saveDiary : null,
        style: ElevatedButton.styleFrom(
          backgroundColor: pointColor,
          foregroundColor: Colors.white,
          disabledBackgroundColor: _isDark
              ? const Color(0xFF334155)
              : const Color(0xFFDCE7EF),
          disabledForegroundColor:
          const Color(0xFF94A3B8),
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(17),
          ),
        ),
        child: _isSaving
            ? const SizedBox(
          width: 22,
          height: 22,
          child: CircularProgressIndicator(
            strokeWidth: 2.3,
            color: Colors.white,
          ),
        )
            : Row(
          mainAxisAlignment:
          MainAxisAlignment.center,
          children: [
            const Icon(
              Icons.check_rounded,
              size: 21,
            ),

            const SizedBox(width: 8),

            Text(
              widget.docId == null
                  ? '기록 저장하기'
                  : '수정 내용 저장하기',
              style: const TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
      ),
    );
  }

  // =====================================================
  // 전체 화면
  // =====================================================

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: _bgColor,
      resizeToAvoidBottomInset: true,

      appBar: AppBar(
        backgroundColor: _bgColor,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: true,

        leading: IconButton(
          tooltip: '뒤로 가기',
          onPressed: _isSaving
              ? null
              : () {
            Navigator.pop(context);
          },
          icon: Icon(
            Icons.arrow_back_ios_new_rounded,
            color: _textColor,
            size: 19,
          ),
        ),

        title: Text(
          widget.canEdit
              ? '학습 일기'
              : '일기 상세',
          style: TextStyle(
            color: _textColor,
            fontSize: 17,
            fontWeight: FontWeight.w700,
            letterSpacing: -0.4,
          ),
        ),

        actions: [
          if (widget.canEdit)
            Padding(
              padding: const EdgeInsets.only(
                right: 10,
              ),
              child: TextButton(
                onPressed: _canSave
                    ? _saveDiary
                    : null,
                child: Text(
                  '완료',
                  style: TextStyle(
                    color: _canSave
                        ? (_isDark
                        ? pointColor
                        : const Color(0xFF0284C7))
                        : _subColor.withOpacity(0.5),
                    fontSize: 15,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            )
          else
            const SizedBox(width: 56),
        ],
      ),

      body: SafeArea(
        top: false,
        child: SingleChildScrollView(
          physics: const BouncingScrollPhysics(),
          keyboardDismissBehavior:
          ScrollViewKeyboardDismissBehavior.onDrag,
          padding: const EdgeInsets.fromLTRB(
            20,
            12,
            20,
            28,
          ),
          child: Column(
            crossAxisAlignment:
            CrossAxisAlignment.stretch,
            children: [
              _buildHeader(),

              const SizedBox(height: 24),

              _buildEmotionCard(),

              const SizedBox(height: 16),

              _buildDiaryCard(),

              const SizedBox(height: 16),

              _buildAIInfoCard(),

              if (widget.canEdit) ...[
                const SizedBox(height: 24),

                _buildSaveButton(),
              ],

              const SizedBox(height: 8),
            ],
          ),
        ),
      ),
    );
  }
}
