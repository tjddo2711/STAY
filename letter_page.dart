import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

class ReportHistoryPage extends StatefulWidget {
  const ReportHistoryPage({super.key});

  @override
  State<ReportHistoryPage> createState() =>
      _ReportHistoryPageState();
}

class _ReportHistoryPageState
    extends State<ReportHistoryPage> {

  static const Color pointColor = Color(0xFF35B7E6);

  bool get _isDark =>
      Theme.of(context).brightness == Brightness.dark;

  Color get _backgroundColor => _isDark
      ? const Color(0xFF121212)
      : Colors.white;

  Color get _cardColor => _isDark
      ? const Color(0xFF1E1E1E)
      : Colors.white;

  Color get _textColor => _isDark
      ? const Color(0xFFE8EDF1)
      : const Color(0xFF435563);

  Color get _subColor => _isDark
      ? const Color(0xFFB0BAC2)
      : const Color(0xFF71808A);

  Color get _mutedColor => _isDark
      ? const Color(0xFF89959F)
      : const Color(0xFF94A3AD);

  Color get _borderColor => _isDark
      ? const Color(0xFF333A40)
      : const Color(0xFFE3EBF0);

  Color get _dividerColor => _isDark
      ? const Color(0xFF30363B)
      : const Color(0xFFEDF1F4);

  Color get _lightBlue => _isDark
      ? const Color(0xFF20343E)
      : const Color(0xFFEFF8FC);

  // ─────────────────────────────────────
  // Firebase 피드백 컬렉션
  // ─────────────────────────────────────

  CollectionReference<Map<String, dynamic>>?
  get _feedbackRef {

    final uid = FirebaseAuth.instance.currentUser?.uid;

    if (uid == null) return null;

    return FirebaseFirestore.instance
        .collection('users')
        .doc(uid)
        .collection('ai_feedback_diaries');
  }

  // ─────────────────────────────────────
  // 날짜 변환
  // ─────────────────────────────────────

  DateTime? _parseDate(dynamic rawDate) {
    if (rawDate is Timestamp) {
      return rawDate.toDate().toLocal();
    }

    if (rawDate is DateTime) {
      return rawDate.toLocal();
    }

    if (rawDate is String) {
      return DateTime.tryParse(rawDate)?.toLocal();
    }

    return null;
  }

  String _formatMonth(DateTime? date) {
    if (date == null) return '--월';

    return '${date.month}월';
  }

  String _formatDay(DateTime? date) {
    if (date == null) return '--';

    return date.day.toString().padLeft(2, '0');
  }

  String _formatTime(DateTime? date) {
    if (date == null) return '날짜 미지정';

    final period = date.hour < 12 ? '오전' : '오후';

    final hour = date.hour % 12 == 0
        ? 12
        : date.hour % 12;

    final minute =
    date.minute.toString().padLeft(2, '0');

    return '${date.year}년 · $period $hour:$minute';
  }

  String _formatFullDate(DateTime? date) {
    if (date == null) return '날짜 미지정';

    return DateFormat('yyyy.MM.dd HH:mm')
        .format(date);
  }

  // ─────────────────────────────────────
  // 피드백 내용 가져오기
  // ─────────────────────────────────────

  String _getContent(Map<String, dynamic> data) {
    final content =
        data['request_date']?.toString().trim() ?? '';

    if (content.isEmpty) {
      return '분석 내용이 비어 있습니다.';
    }

    return content;
  }

  // ─────────────────────────────────────
  // 스낵바
  // ─────────────────────────────────────

  void _showSnackBar(String message) {
    if (!mounted) return;

    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(message),
          behavior: SnackBarBehavior.floating,
          duration: const Duration(seconds: 2),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
      );
  }

  // ─────────────────────────────────────
  // 피드백 삭제
  // ─────────────────────────────────────

  Future<void> _deleteAiFeedback(
      String documentId,
      ) async {

    final ref = _feedbackRef;

    if (ref == null) {
      _showSnackBar('로그인이 필요합니다.');
      return;
    }

    try {
      await ref.doc(documentId).delete();

      if (!mounted) return;

      _showSnackBar('편지가 삭제되었습니다.');
    } catch (e, stackTrace) {
      debugPrint('AI 피드백 삭제 실패: $e');
      debugPrint('$stackTrace');

      if (!mounted) return;

      _showSnackBar('편지를 삭제하지 못했습니다.');
    }
  }

  // ─────────────────────────────────────
  // 삭제 확인 팝업
  // ─────────────────────────────────────

  Future<void> _showDeleteConfirmDialog(
      String documentId,
      ) async {

    if (!mounted) return;

    final shouldDelete = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          backgroundColor: _cardColor,
          surfaceTintColor: Colors.transparent,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
          ),
          title: Text(
            '편지 삭제',
            style: TextStyle(
              color: _textColor,
              fontSize: 19,
              fontWeight: FontWeight.w700,
            ),
          ),
          content: Text(
            '이 편지를 삭제하시겠습니까?\n'
                '삭제한 편지는 복구할 수 없습니다.',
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
                style: TextStyle(
                  color: _subColor,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
            TextButton(
              onPressed: () {
                Navigator.pop(dialogContext, true);
              },
              child: const Text(
                '삭제',
                style: TextStyle(
                  color: Color(0xFFEF6464),
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        );
      },
    );

    if (!mounted) return;

    if (shouldDelete == true) {
      await _deleteAiFeedback(documentId);
    }
  }

  // ─────────────────────────────────────
  // 상단 제목
  // ─────────────────────────────────────

  Widget _buildHeader() {
    return Padding(
      padding: const EdgeInsets.only(
        top: 26,
        bottom: 30,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '받은 편지함',
            style: TextStyle(
              color: _textColor,
              fontSize: 27,
              fontWeight: FontWeight.w700,
              letterSpacing: -0.8,
            ),
          ),

          const SizedBox(height: 12),

          Text(
            '지금까지 받은 학습 피드백',
            style: TextStyle(
              color: _mutedColor,
              fontSize: 14,
              fontWeight: FontWeight.w400,
            ),
          ),
        ],
      ),
    );
  }

  // ─────────────────────────────────────
  // 날짜 카드
  // ─────────────────────────────────────

  Widget _buildDateCard(DateTime? date) {
    return Container(
      width: 60,
      height: 74,
      decoration: BoxDecoration(
        color: _lightBlue,
        borderRadius: BorderRadius.circular(13),
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Text(
            _formatMonth(date),
            style: const TextStyle(
              color: pointColor,
              fontSize: 12,
              fontWeight: FontWeight.w500,
            ),
          ),

          const SizedBox(height: 3),

          Text(
            _formatDay(date),
            style: const TextStyle(
              color: pointColor,
              fontSize: 29,
              fontWeight: FontWeight.w600,
              height: 1.1,
              letterSpacing: -0.5,
            ),
          ),
        ],
      ),
    );
  }

  // ─────────────────────────────────────
  // 편지 목록 카드
  // ─────────────────────────────────────

  Widget _buildLetterCard(
      QueryDocumentSnapshot<Map<String, dynamic>> doc,
      ) {

    final data = doc.data();

    final date = _parseDate(data['created_at']);
    final content = _getContent(data);

    final preview = content
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: _cardColor,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: _borderColor,
          width: 1,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [

          // 날짜, 제목, 삭제 버튼
          Row(
            crossAxisAlignment:
            CrossAxisAlignment.center,
            children: [
              _buildDateCard(date),

              const SizedBox(width: 13),

              Expanded(
                child: Column(
                  crossAxisAlignment:
                  CrossAxisAlignment.start,
                  children: [
                    Text(
                      'STAY AI 편지',
                      style: TextStyle(
                        color: _textColor,
                        fontSize: 17,
                        fontWeight: FontWeight.w600,
                        letterSpacing: -0.3,
                      ),
                    ),

                    const SizedBox(height: 9),

                    Text(
                      _formatTime(date),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: _mutedColor,
                        fontSize: 12,
                        fontWeight: FontWeight.w400,
                      ),
                    ),
                  ],
                ),
              ),

              IconButton(
                tooltip: '편지 삭제',
                onPressed: () {
                  _showDeleteConfirmDialog(doc.id);
                },
                icon: Icon(
                  Icons.delete_outline_rounded,
                  color: _mutedColor,
                  size: 19,
                ),
              ),
            ],
          ),

          const SizedBox(height: 20),

          Divider(
            height: 1,
            thickness: 1,
            color: _dividerColor,
          ),

          const SizedBox(height: 20),

          // 편지 내용 미리보기
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () {
              _showLetterDetail(date, content);
            },
            child: SizedBox(
              width: double.infinity,
              child: Text(
                preview,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: _subColor,
                  fontSize: 14,
                  height: 1.75,
                  fontWeight: FontWeight.w400,
                  letterSpacing: -0.2,
                ),
              ),
            ),
          ),

          const SizedBox(height: 16),

          // 편지 읽기 버튼
          SizedBox(
            width: double.infinity,
            height: 49,
            child: TextButton(
              onPressed: () {
                _showLetterDetail(date, content);
              },
              style: TextButton.styleFrom(
                backgroundColor: _lightBlue,
                foregroundColor: pointColor,
                elevation: 0,
                padding: EdgeInsets.zero,
                shape: RoundedRectangleBorder(
                  borderRadius:
                  BorderRadius.circular(10),
                ),
              ),
              child: const Row(
                mainAxisAlignment:
                MainAxisAlignment.center,
                children: [
                  Text(
                    '편지 읽기',
                    style: TextStyle(
                      color: pointColor,
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                    ),
                  ),

                  SizedBox(width: 9),

                  Icon(
                    Icons.arrow_forward_rounded,
                    color: pointColor,
                    size: 16,
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ─────────────────────────────────────
  // 편지 상세 보기
  // ─────────────────────────────────────

  void _showLetterDetail(
      DateTime? date,
      String content,
      ) {

    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) {
        return Container(
          height:
          MediaQuery.of(sheetContext).size.height *
              0.85,
          decoration: BoxDecoration(
            color: _cardColor,
            borderRadius: const BorderRadius.vertical(
              top: Radius.circular(26),
            ),
          ),
          child: SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(
                24,
                12,
                24,
                20,
              ),
              child: Column(
                crossAxisAlignment:
                CrossAxisAlignment.start,
                children: [

                  // 상단 손잡이
                  Center(
                    child: Container(
                      width: 38,
                      height: 4,
                      decoration: BoxDecoration(
                        color: _borderColor,
                        borderRadius:
                        BorderRadius.circular(10),
                      ),
                    ),
                  ),

                  const SizedBox(height: 26),

                  // 편지 제목
                  Row(
                    children: [
                      _buildDateCard(date),

                      const SizedBox(width: 15),

                      Expanded(
                        child: Column(
                          crossAxisAlignment:
                          CrossAxisAlignment.start,
                          children: [
                            Text(
                              'STAY AI 편지',
                              style: TextStyle(
                                color: _textColor,
                                fontSize: 21,
                                fontWeight:
                                FontWeight.w700,
                                letterSpacing: -0.5,
                              ),
                            ),

                            const SizedBox(height: 8),

                            Text(
                              _formatFullDate(date),
                              style: TextStyle(
                                color: _mutedColor,
                                fontSize: 13,
                              ),
                            ),
                          ],
                        ),
                      ),

                      IconButton(
                        tooltip: '닫기',
                        onPressed: () {
                          Navigator.pop(sheetContext);
                        },
                        icon: Icon(
                          Icons.close_rounded,
                          color: _mutedColor,
                          size: 23,
                        ),
                      ),
                    ],
                  ),

                  const SizedBox(height: 24),

                  Divider(
                    height: 1,
                    color: _dividerColor,
                  ),

                  const SizedBox(height: 24),

                  // 전체 편지 내용
                  Expanded(
                    child: SingleChildScrollView(
                      physics:
                      const BouncingScrollPhysics(),
                      child: SizedBox(
                        width: double.infinity,
                        child: SelectableText(
                          content,
                          style: TextStyle(
                            color: _textColor,
                            fontSize: 16,
                            height: 1.8,
                            fontWeight: FontWeight.w400,
                            letterSpacing: -0.2,
                          ),
                        ),
                      ),
                    ),
                  ),

                  const SizedBox(height: 22),

                  // 닫기 버튼
                  SizedBox(
                    width: double.infinity,
                    height: 52,
                    child: ElevatedButton(
                      onPressed: () {
                        Navigator.pop(sheetContext);
                      },
                      style: ElevatedButton.styleFrom(
                        backgroundColor: pointColor,
                        foregroundColor: Colors.white,
                        elevation: 0,
                        shape: RoundedRectangleBorder(
                          borderRadius:
                          BorderRadius.circular(12),
                        ),
                      ),
                      child: const Text(
                        '닫기',
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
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
  }

  // ─────────────────────────────────────
  // 편지가 없을 때
  // ─────────────────────────────────────

  Widget _buildEmptyState() {
    return Padding(
      padding: const EdgeInsets.symmetric(
        vertical: 70,
        horizontal: 15,
      ),
      child: Column(
        children: [
          Container(
            width: 76,
            height: 76,
            decoration: BoxDecoration(
              color: _lightBlue,
              borderRadius: BorderRadius.circular(22),
            ),
            child: const Icon(
              Icons.mail_outline_rounded,
              color: pointColor,
              size: 36,
            ),
          ),

          const SizedBox(height: 22),

          Text(
            '아직 받은 편지가 없어요.',
            textAlign: TextAlign.center,
            style: TextStyle(
              color: _textColor,
              fontSize: 17,
              fontWeight: FontWeight.w600,
            ),
          ),

          const SizedBox(height: 10),

          Text(
            '학습 기록을 쌓고\n'
                'STAY AI의 피드백을 받아보세요.',
            textAlign: TextAlign.center,
            style: TextStyle(
              color: _mutedColor,
              fontSize: 14,
              height: 1.7,
            ),
          ),
        ],
      ),
    );
  }

  // ─────────────────────────────────────
  // 오류 화면
  // ─────────────────────────────────────

  Widget _buildErrorState() {
    return Padding(
      padding: const EdgeInsets.symmetric(
        vertical: 60,
      ),
      child: Column(
        children: [
          Icon(
            Icons.error_outline_rounded,
            color: _mutedColor,
            size: 38,
          ),

          const SizedBox(height: 16),

          Text(
            '편지를 불러오지 못했습니다.',
            textAlign: TextAlign.center,
            style: TextStyle(
              color: _subColor,
              fontSize: 14,
            ),
          ),

          const SizedBox(height: 12),

          TextButton(
            onPressed: () {
              setState(() {});
            },
            child: const Text(
              '다시 시도',
              style: TextStyle(
                color: pointColor,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ─────────────────────────────────────
  // Firebase 실시간 편지 목록
  // ─────────────────────────────────────

  Widget _buildLetterList() {
    final ref = _feedbackRef;

    if (ref == null) {
      return Center(
        child: Text(
          '로그인이 필요합니다.',
          style: TextStyle(
            color: _subColor,
            fontSize: 14,
          ),
        ),
      );
    }

    return StreamBuilder<
        QuerySnapshot<Map<String, dynamic>>>(
      stream: ref
          .orderBy(
        'created_at',
        descending: true,
      )
          .snapshots(),

      builder: (context, snapshot) {

        if (snapshot.hasError) {
          debugPrint(
            'AI 피드백 목록 오류: ${snapshot.error}',
          );

          return ListView(
            padding: const EdgeInsets.fromLTRB(
              18,
              0,
              18,
              30,
            ),
            children: [
              _buildHeader(),
              _buildErrorState(),
            ],
          );
        }

        if (!snapshot.hasData) {
          return Column(
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 18,
                ),
                child: _buildHeader(),
              ),

              const Expanded(
                child: Center(
                  child: CircularProgressIndicator(
                    color: pointColor,
                    strokeWidth: 2.5,
                  ),
                ),
              ),
            ],
          );
        }

        final docs = snapshot.data!.docs;

        if (docs.isEmpty) {
          return ListView(
            physics: const BouncingScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(
              18,
              0,
              18,
              30,
            ),
            children: [
              _buildHeader(),
              _buildEmptyState(),
            ],
          );
        }

        return ListView.builder(
          physics: const BouncingScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(
            18,
            0,
            18,
            30,
          ),
          itemCount: docs.length + 1,
          itemBuilder: (context, index) {

            if (index == 0) {
              return _buildHeader();
            }

            final doc = docs[index - 1];

            return Padding(
              key: ValueKey(doc.id),
              padding: const EdgeInsets.only(
                bottom: 17,
              ),
              child: _buildLetterCard(doc),
            );
          },
        );
      },
    );
  }

  // ─────────────────────────────────────
  // 전체 화면
  // ─────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: _backgroundColor,

      appBar: AppBar(
        backgroundColor: _backgroundColor,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: true,
        toolbarHeight: 58,

        leading: IconButton(
          tooltip: '뒤로 가기',
          onPressed: () {
            Navigator.maybePop(context);
          },
          icon: Icon(
            Icons.arrow_back_ios_new_rounded,
            color: _textColor,
            size: 20,
          ),
        ),

        title: const Text(
          'STAY',
          style: TextStyle(
            color: pointColor,
            fontSize: 29,
            fontWeight: FontWeight.w700,
            letterSpacing: -0.7,
          ),
        ),
      ),

      body: SafeArea(
        top: false,
        child: _buildLetterList(),
      ),
    );
  }
}