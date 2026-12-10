
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'inform.dart';
import 'settings_page.dart';

const Color pointColor = Color(0xFF38BDF8);
const Color subBlue = Color(0xFF0284C7);

class AppDrawer extends StatelessWidget {
  const AppDrawer({super.key});

  // =====================================================
  // 테마 색상
  // =====================================================

  bool _isDark(BuildContext context) {
    return Theme.of(context).brightness == Brightness.dark;
  }

  Color _backgroundColor(BuildContext context) {
    return _isDark(context)
        ? const Color(0xFF121212)
        : Colors.white;
  }

  Color _textColor(BuildContext context) {
    return _isDark(context)
        ? const Color(0xFFF1F5F9)
        : const Color(0xFF0F172A);
  }

  Color _subColor(BuildContext context) {
    return _isDark(context)
        ? const Color(0xFF94A3B8)
        : const Color(0xFF64748B);
  }

  Color _borderColor(BuildContext context) {
    return _isDark(context)
        ? const Color(0xFF334155)
        : const Color(0xFFE2E8F0);
  }

  Color _iconBackground(BuildContext context) {
    return _isDark(context)
        ? pointColor.withOpacity(0.12)
        : const Color(0xFFEAF7FF);
  }

  // =====================================================
  // 페이지 이동
  // =====================================================


  void _openPage(BuildContext context, Widget page) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => page,
      ),
    );
  }

  // =====================================================
  // 상단 로고 및 닫기 버튼
  // =====================================================

  Widget _buildTopBar(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        22,
        12,
        12,
        8,
      ),
      child: Row(
        children: [
          const Expanded(
            child: Text(
              'NEUROSTAY',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: pointColor,
                fontSize: 23,
                fontWeight: FontWeight.w900,
                letterSpacing: 0.5,
              ),
            ),
          ),

          IconButton(
            tooltip: '메뉴 닫기',
            onPressed: () {
              Navigator.of(context).pop();
            },
            icon: Icon(
              Icons.close_rounded,
              color: _subColor(context),
              size: 25,
            ),
          ),
        ],
      ),
    );
  }

  // =====================================================
  // 사용자 프로필 카드
  // =====================================================


  Widget _buildProfileCard(
      BuildContext context,
      String name,
      String email, {
        required bool isLoggedIn,
      }) {
    final isDark = _isDark(context);

    return Container(
      width: double.infinity,
      margin: const EdgeInsets.symmetric(
        horizontal: 18,
      ),
      padding: const EdgeInsets.symmetric(
        horizontal: 17,
        vertical: 20,
      ),
      decoration: BoxDecoration(
        color: isDark
            ? const Color(0xFF172A3A)
            : const Color(0xFFF0F9FF),
        borderRadius: BorderRadius.circular(22),
        border: Border.all(
          color: isDark
              ? pointColor.withOpacity(0.18)
              : const Color(0xFFDCEFFA),
        ),
      ),
      child: Row(
        children: [
          Container(
            width: 54,
            height: 54,
            decoration: BoxDecoration(
              color: isDark
                  ? pointColor.withOpacity(0.16)
                  : const Color(0xFFD9F2FF),
              shape: BoxShape.circle,
            ),
            child: const Icon(
              Icons.person_rounded,
              color: pointColor,
              size: 32,
            ),
          ),

          const SizedBox(width: 13),

          Expanded(
            child: Column(
              crossAxisAlignment:
              CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  isLoggedIn ? '${name}님' : '게스트',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: _textColor(context),
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.5,
                  ),
                ),

                const SizedBox(height: 6),

                Text(
                  email,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: _subColor(context),
                    fontSize: 12,
                    fontWeight: FontWeight.w400,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // =====================================================
  // 메뉴 구분 제목
  // =====================================================

  Widget _buildSectionTitle(
      BuildContext context,
      String title,
      ) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        12,
        8,
        12,
        10,
      ),
      child: Text(
        title,
        style: TextStyle(
          color: _subColor(context),
          fontSize: 12,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }

  // =====================================================
  // 개별 메뉴
  // =====================================================

  Widget _drawerItem(
      BuildContext context,
      IconData icon,
      String title,
      VoidCallback? onTap,
      ) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 5),
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(15),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(15),
          splashColor: pointColor.withOpacity(0.12),
          highlightColor: pointColor.withOpacity(0.06),
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: 10,
              vertical: 10,
            ),
            child: Row(
              children: [
                Container(
                  width: 41,
                  height: 41,
                  decoration: BoxDecoration(
                    color: _iconBackground(context),
                    borderRadius:
                    BorderRadius.circular(13),
                  ),
                  child: Icon(
                    icon,
                    color: onTap != null
                        ? pointColor
                        : _subColor(context),
                    size: 23,
                  ),
                ),

                const SizedBox(width: 13),

                Expanded(
                  child: Text(
                    title,
                    style: TextStyle(
                      color: onTap != null
                          ? _textColor(context)
                          : _subColor(context),
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),

                Icon(
                  Icons.chevron_right_rounded,
                  color: _subColor(context)
                      .withOpacity(0.65),
                  size: 21,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  // =====================================================
  // 도움말 팝업
  // =====================================================

  void _showHelp(BuildContext context) {
    showDialog<void>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          backgroundColor:
          _backgroundColor(dialogContext),
          surfaceTintColor: Colors.transparent,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(24),
          ),
          titlePadding: const EdgeInsets.fromLTRB(
            24,
            24,
            24,
            0,
          ),
          title: Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: _iconBackground(dialogContext),
                  borderRadius:
                  BorderRadius.circular(12),
                ),
                child: const Icon(
                  Icons.help_outline_rounded,
                  color: pointColor,
                  size: 24,
                ),
              ),

              const SizedBox(width: 12),

              Expanded(
                child: Text(
                  '도움말',
                  style: TextStyle(
                    color: _textColor(dialogContext),
                    fontSize: 19,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ],
          ),

          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment:
              CrossAxisAlignment.start,
              children: [
                _helpItem(
                  dialogContext,
                  Icons.home_outlined,
                  '홈',
                  '현재 학습 상태와 주요 기능을 '
                      '확인할 수 있습니다.',
                ),

                _helpItem(
                  dialogContext,
                  Icons.calendar_month_outlined,
                  '일정',
                  '학습 일정을 등록하고 관리할 수 있습니다.',
                ),

                _helpItem(
                  dialogContext,
                  Icons.bar_chart_rounded,
                  '통계',
                  '누적 학습시간과 학습 기록을 '
                      '확인할 수 있습니다.',
                ),

                _helpItem(
                  dialogContext,
                  Icons.menu_book_outlined,
                  '일기',
                  '하루의 학습 내용과 감정을 '
                      '기록할 수 있습니다.',
                ),

                _helpItem(
                  dialogContext,
                  Icons.settings_outlined,
                  '앱 설정',
                  '앱에서 제공하는 설정을 '
                      '변경할 수 있습니다.',
                ),
              ],
            ),
          ),

          actionsPadding: const EdgeInsets.fromLTRB(
            24,
            0,
            24,
            20,
          ),

          actions: [
            SizedBox(
              width: double.infinity,
              height: 48,
              child: ElevatedButton(
                onPressed: () {
                  Navigator.pop(dialogContext);
                },
                style: ElevatedButton.styleFrom(
                  backgroundColor: pointColor,
                  foregroundColor: Colors.white,
                  elevation: 0,
                  shape: RoundedRectangleBorder(
                    borderRadius:
                    BorderRadius.circular(13),
                  ),
                ),
                child: const Text(
                  '확인',
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _helpItem(
      BuildContext context,
      IconData icon,
      String title,
      String description,
      ) {
    return Padding(
      padding: const EdgeInsets.symmetric(
        vertical: 10,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            icon,
            color: pointColor,
            size: 22,
          ),

          const SizedBox(width: 12),

          Expanded(
            child: Column(
              crossAxisAlignment:
              CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    color: _textColor(context),
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                  ),
                ),

                const SizedBox(height: 5),

                Text(
                  description,
                  style: TextStyle(
                    color: _subColor(context),
                    fontSize: 12,
                    height: 1.6,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // =====================================================
  // 하단 앱 버전
  // =====================================================

  Widget _buildFooter(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        22,
        10,
        22,
        20,
      ),
      child: Column(
        children: [
          Divider(
            height: 1,
            thickness: 1,
            color: _borderColor(context),
          ),

          const SizedBox(height: 20),

          const Text(
            'NEUROSTAY',
            style: TextStyle(
              color: pointColor,
              fontSize: 13,
              fontWeight: FontWeight.w800,
              letterSpacing: 1.4,
            ),
          ),

          const SizedBox(height: 6),

          Text(
            'Version 1.0.0',
            style: TextStyle(
              color: _subColor(context),
              fontSize: 11,
              letterSpacing: 0.5,
            ),
          ),
        ],
      ),
    );
  }

  // =====================================================
  // 전체 메뉴 구성
  // =====================================================

  Widget _buildDrawerContent(
      BuildContext context, {
        required String name,
        required String email,
        required bool isLoggedIn,
      }) {
    return Column(
      children: [
        Expanded(
          child: ListView(
            padding: EdgeInsets.zero,
            physics: const BouncingScrollPhysics(),
            children: [
              _buildTopBar(context),

              const SizedBox(height: 12),

              _buildProfileCard(
                context,
                name,
                email,
                isLoggedIn: isLoggedIn,
              ),

              const SizedBox(height: 26),

              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                ),
                child: Column(
                  crossAxisAlignment:
                  CrossAxisAlignment.start,
                  children: [
                    _buildSectionTitle(
                      context,
                      '계정',
                    ),

                    _drawerItem(
                      context,
                      Icons.person_outline_rounded,
                      '내 정보 수정',
                      isLoggedIn
                          ? () {
                        _openPage(
                          context,
                          const InformPage(),
                        );
                      }
                          : null,
                    ),

                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 13,
                      ),
                      child: Divider(
                        height: 1,
                        thickness: 1,
                        color: _borderColor(context),
                      ),
                    ),

                    _buildSectionTitle(
                      context,
                      '서비스',
                    ),

                    _drawerItem(
                      context,
                      Icons.settings_outlined,
                      '앱 설정',
                          () {
                        _openPage(
                          context,
                          const SettingsPage(),
                        );
                      },
                    ),

                    _drawerItem(
                      context,
                      Icons.help_outline_rounded,
                      '도움말',
                          () {
                        _showHelp(context);
                      },
                    ),
                  ],
                ),
              ),

              const SizedBox(height: 20),
            ],
          ),
        ),

        _buildFooter(context),
      ],
    );
  }

  // =====================================================
  // Firebase 사용자 프로필
  // =====================================================

  Widget _buildUserContent(
      BuildContext context,
      User user,
      ) {
    final profileRef = FirebaseFirestore.instance
        .collection('users')
        .doc(user.uid)
        .collection('user_profile')
        .doc('current');

    return StreamBuilder<
        DocumentSnapshot<Map<String, dynamic>>>(
      stream: profileRef.snapshots(),
      builder: (context, snapshot) {
        final data = snapshot.data?.data();

        final profileName =
            data?['name']?.toString().trim() ?? '';

        final authName =
            user.displayName?.trim() ?? '';

        final profileEmail =
            data?['email']?.toString().trim() ?? '';

        final authEmail =
            user.email?.trim() ?? '';

        final String name = profileName.isNotEmpty
            ? profileName
            : authName.isNotEmpty
            ? authName
            : '사용자';

        final String email = authEmail.isNotEmpty
            ? authEmail
            : profileEmail.isNotEmpty
            ? profileEmail
            : '이메일 정보 없음';

        return _buildDrawerContent(
          context,
          name: name,
          email: email,
          isLoggedIn: true,
        );
      },
    );
  }

  // =====================================================
  // 전체 Drawer
  // =====================================================

  @override
  Widget build(BuildContext context) {
    final screenWidth =
        MediaQuery.of(context).size.width;

    final double drawerWidth =
    (screenWidth * 0.84)
        .clamp(0.0, 340.0)
        .toDouble();

    return Drawer(
      width: drawerWidth,
      backgroundColor: _backgroundColor(context),
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.only(
          topRight: Radius.circular(26),
          bottomRight: Radius.circular(26),
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: SafeArea(
        child: StreamBuilder<User?>(
          stream: FirebaseAuth.instance.authStateChanges(),
          initialData: FirebaseAuth.instance.currentUser,
          builder: (context, snapshot) {
            final user = snapshot.data;

            if (user == null) {
              return _buildDrawerContent(
                context,
                name: '게스트',
                email: '로그인이 필요합니다.',
                isLoggedIn: false,
              );
            }

            return _buildUserContent(
              context,
              user,
            );
          },
        ),
      ),
    );
  }
}
