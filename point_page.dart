import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart';
import 'package:intl/intl.dart';

const Color pointColor = Color(0xFF6FD0F1);
const Color primaryDarkColor = Color(0xFF35B7E6);
const Color bgColor = Color(0xFFF5F8FB);
const Color darkText = Color(0xFF435563);
const Color subText = Color(0xFF7D8A96);

class PointPage extends StatefulWidget {
  const PointPage({super.key});

  @override
  State<PointPage> createState() => _PointPageState();
}

class _PointPageState extends State<PointPage> {
  // ============================================================
  // AD
  // ============================================================

  RewardedAd? _rewardedAd;

  bool _isLoadingAd = true;
  bool _isRewardProcessing = false;

  final int rewardPoint = 100;
  final int dailyLimit = 10;

  // ============================================================
  // INIT / DISPOSE
  // ============================================================

  @override
  void initState() {
    super.initState();
    _loadRewardedAd();
  }

  @override
  void dispose() {
    _rewardedAd?.dispose();
    super.dispose();
  }

  // ============================================================
  // LOAD REWARDED AD
  // ============================================================

  void _loadRewardedAd() {
    if (!mounted) return;

    setState(() {
      _isLoadingAd = true;
    });

    RewardedAd.load(
      adUnitId: 'ca-app-pub-3940256099942544/5224354917',
      request: const AdRequest(),
      rewardedAdLoadCallback: RewardedAdLoadCallback(
        onAdLoaded: (ad) {
          _rewardedAd = ad;

          ad.fullScreenContentCallback =
              FullScreenContentCallback(
                onAdDismissedFullScreenContent: (ad) {
                  ad.dispose();

                  _rewardedAd = null;

                  if (mounted) {
                    _loadRewardedAd();
                  }
                },
                onAdFailedToShowFullScreenContent:
                    (ad, error) {
                  ad.dispose();

                  _rewardedAd = null;

                  if (mounted) {
                    _loadRewardedAd();
                  }
                },
              );

          if (mounted) {
            setState(() {
              _isLoadingAd = false;
            });
          }
        },
        onAdFailedToLoad: (error) {
          _rewardedAd = null;

          debugPrint(
            'RewardedAd 로드 실패: $error',
          );

          if (mounted) {
            setState(() {
              _isLoadingAd = false;
            });
          }
        },
      ),
    );
  }

  // ============================================================
  // TODAY AD COUNT
  // ============================================================

  Future<int> _getTodayAdCount() async {
    final user =
        FirebaseAuth.instance.currentUser;

    if (user == null) return 0;

    try {
      final userRef = FirebaseFirestore.instance
          .collection('users')
          .doc(user.uid);

      final doc = await userRef.get();

      final data = doc.data() ?? {};

      final profile =
      data['user_profile'] is Map
          ? Map<String, dynamic>.from(
        data['user_profile'],
      )
          : <String, dynamic>{};

      final String today =
      DateFormat('yyyy-MM-dd')
          .format(DateTime.now());

      final String resetDate =
          profile['reward_ad_reset_date']
              ?.toString() ??
              '';

      int count = 0;

      final rawCount =
      profile['daily_reward_ad_count'];

      if (rawCount is num) {
        count = rawCount.toInt();
      } else if (rawCount is String) {
        count = int.tryParse(rawCount) ?? 0;
      }

      // 날짜가 바뀌면 자동 초기화
      if (resetDate != today) {
        await userRef.set(
          {
            'user_profile': {
              'daily_reward_ad_count': 0,
              'reward_ad_reset_date': today,
            },
          },
          SetOptions(merge: true),
        );

        return 0;
      }

      return count.clamp(0, dailyLimit);
    } catch (e) {
      debugPrint(
        '광고 횟수 확인 실패: $e',
      );

      return 0;
    }
  }

  // ============================================================
  // SHOW REWARDED AD
  // ============================================================

  Future<void> _showRewardAd() async {
    final user =
        FirebaseAuth.instance.currentUser;

    if (user == null) {
      _showSnack('로그인이 필요합니다.');
      return;
    }

    if (_isRewardProcessing) {
      return;
    }

    final todayCount =
    await _getTodayAdCount();

    if (todayCount >= dailyLimit) {
      _showSnack(
        '오늘 광고 충전 횟수를 모두 사용했습니다.',
      );
      return;
    }

    final ad = _rewardedAd;

    if (ad == null) {
      _showSnack(
        '광고를 준비하고 있습니다. 잠시 후 다시 시도해주세요.',
      );

      _loadRewardedAd();

      return;
    }

    setState(() {
      _isRewardProcessing = true;
    });

    _rewardedAd = null;

    bool rewardEarned = false;

    ad.show(
      onUserEarnedReward:
          (ad, reward) async {
        if (rewardEarned) return;

        rewardEarned = true;

        try {
          await _grantReward(
            user.uid,
          );

          if (mounted) {
            _showSnack(
              '+$rewardPoint P가 지급되었습니다.',
            );
          }
        } catch (e) {
          debugPrint(
            '포인트 지급 실패: $e',
          );

          if (mounted) {
            _showSnack(
              '포인트 지급에 실패했습니다.',
            );
          }
        }
      },
    );

    if (mounted) {
      setState(() {
        _isRewardProcessing = false;
      });
    }
  }

  // ============================================================
  // GRANT REWARD
  // ============================================================

  Future<void> _grantReward(
      String uid,
      ) async {
    final firestore =
        FirebaseFirestore.instance;

    final profileRef = firestore
        .collection('users')
        .doc(uid)
        .collection('user_profile')
        .doc('current');

    final userRef = firestore
        .collection('users')
        .doc(uid);

    final today =
    DateFormat('yyyy-MM-dd')
        .format(DateTime.now());

    await firestore.runTransaction(
          (transaction) async {
        final profileSnapshot =
        await transaction.get(
          profileRef,
        );

        int currentPoint = 0;

        if (profileSnapshot.exists) {
          final data =
          profileSnapshot.data();

          if (data != null) {
            final rawPoint =
            data['point'];

            if (rawPoint is num) {
              currentPoint =
                  rawPoint.toInt();
            } else if (rawPoint is String) {
              currentPoint =
                  int.tryParse(
                    rawPoint.trim(),
                  ) ??
                      0;
            }
          }
        }

        final userSnapshot =
        await transaction.get(
          userRef,
        );

        final userData =
            userSnapshot.data() ?? {};

        final profileData =
        userData['user_profile']
        is Map
            ? Map<String, dynamic>.from(
          userData['user_profile'],
        )
            : <String, dynamic>{};

        String resetDate =
            profileData[
            'reward_ad_reset_date']
                ?.toString() ??
                '';

        int currentCount = 0;

        final rawCount =
        profileData[
        'daily_reward_ad_count'];

        if (rawCount is num) {
          currentCount =
              rawCount.toInt();
        } else if (rawCount is String) {
          currentCount =
              int.tryParse(rawCount) ?? 0;
        }

        if (resetDate != today) {
          currentCount = 0;
          resetDate = today;
        }

        if (currentCount >= dailyLimit) {
          throw Exception(
            'DAILY_LIMIT_REACHED',
          );
        }

        final updatedPoint =
            currentPoint + rewardPoint;

        transaction.set(
          profileRef,
          {
            'point': updatedPoint,
            'updated_at':
            FieldValue.serverTimestamp(),
          },
          SetOptions(merge: true),
        );

        transaction.set(
          userRef,
          {
            'user_profile': {
              'daily_reward_ad_count':
              currentCount + 1,
              'reward_ad_reset_date':
              resetDate,
            },
          },
          SetOptions(merge: true),
        );
      },
    );
  }

  // ============================================================
  // COMPLETE STUDY SESSION
  // ============================================================

  Future<void> completeStudySession({
    required String sessionId,
    required String scheduleId,
    required int studyMinutes,
    required bool isSuccess,
  }) async {
    final user =
        FirebaseAuth.instance.currentUser;

    if (user == null) return;

    final uid = user.uid;

    final firestore =
        FirebaseFirestore.instance;

    final sessionRef = firestore
        .collection('users')
        .doc(uid)
        .collection('study_sessions')
        .doc(sessionId);

    final profileRef = firestore
        .collection('users')
        .doc(uid)
        .collection('user_profile')
        .doc('current');

    final int earnedPoints =
    isSuccess
        ? studyMinutes * 10
        : 0;

    await firestore.runTransaction(
          (transaction) async {
        final profileSnapshot =
        await transaction.get(
          profileRef,
        );

        int currentPoints = 0;

        if (profileSnapshot.exists) {
          final data =
          profileSnapshot.data();

          final rawPoint =
          data?['point'];

          if (rawPoint is num) {
            currentPoints =
                rawPoint.toInt();
          } else if (rawPoint is String) {
            currentPoints =
                int.tryParse(
                  rawPoint.trim(),
                ) ??
                    0;
          }
        }

        final updatedPoints =
            currentPoints + earnedPoints;

        transaction.update(
          sessionRef,
          {
            'study_minutes':
            studyMinutes,
            'is_success':
            isSuccess,
            'is_failed':
            !isSuccess,
            'arrival_verified':
            true,
            'end_time':
            FieldValue.serverTimestamp(),
          },
        );

        transaction.set(
          profileRef,
          {
            'point':
            updatedPoints,
            'updated_at':
            FieldValue.serverTimestamp(),
          },
          SetOptions(merge: true),
        );
      },
    );
  }

  // ============================================================
  // POINT CARD
  // ============================================================

  Widget _buildPointCard() {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return const Center(child: Text('로그인이 필요합니다.'));
    final dark = Theme.of(context).brightness == Brightness.dark;
    return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
      stream: FirebaseFirestore.instance.collection('users').doc(uid)
          .collection('user_profile').doc('current').snapshots(),
      builder: (context, snapshot) {
        final raw = snapshot.data?.data()?['point'];
        final point = raw is num ? raw.toInt() : int.tryParse('$raw') ?? 0;
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 32),
          child: Column(children: [
            Text('보유 포인트', style: TextStyle(color: dark ? Colors.white70 : subText, fontSize: 14)),
            const SizedBox(height: 12),
            Text.rich(TextSpan(children: [
              TextSpan(text: snapshot.hasError ? '조회 실패' : !snapshot.hasData ? '조회 중…' : NumberFormat('#,##0').format(point)),
              if (snapshot.hasData && !snapshot.hasError) const TextSpan(text: ' P', style: TextStyle(color: primaryDarkColor)),
            ]), style: TextStyle(fontSize: 36, fontWeight: FontWeight.w600, color: dark ? Colors.white : darkText)),
          ]),
        );
      },
    );
  }

  Widget _buildRewardSection() {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final text = dark ? Colors.white : darkText;
    final muted = dark ? Colors.white70 : subText;
    final border = dark ? const Color(0xFF334155) : const Color(0xFFE3EBF0);
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return const SizedBox.shrink();
    return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
      stream: FirebaseFirestore.instance.collection('users').doc(uid).snapshots(),
      builder: (context, snapshot) {
        final raw = snapshot.data?.data()?['user_profile'];
        final profile = raw is Map ? raw : <String, dynamic>{};
        final today = DateFormat('yyyy-MM-dd').format(DateTime.now());
        final count = (profile['reward_ad_reset_date'] == today ? (int.tryParse('${profile['daily_reward_ad_count']}') ?? 0) : 0).clamp(0, dailyLimit);
        final ready = snapshot.hasData && !snapshot.hasError;
        final exhausted = ready && count >= dailyLimit;
        return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('무료 포인트 충전', style: TextStyle(color: text, fontSize: 18, fontWeight: FontWeight.w600)),
          const SizedBox(height: 8),
          Text('광고를 보고 100P를 받아보세요.', style: TextStyle(color: muted, fontSize: 14)),
          const SizedBox(height: 18),
          Container(padding: const EdgeInsets.all(20), decoration: BoxDecoration(border: Border.all(color: border), borderRadius: BorderRadius.circular(16)), child: Column(children: [
            Row(children: [
              Expanded(child: Column(children: [Text('광고 1회당', style: TextStyle(color: muted, fontSize: 13)), const SizedBox(height: 8), const Text('+100P', style: TextStyle(color: primaryDarkColor, fontSize: 24, fontWeight: FontWeight.w600))])),
              Container(width: 1, height: 44, color: border),
              Expanded(child: Column(children: [Text('오늘 남은 횟수', style: TextStyle(color: muted, fontSize: 13)), const SizedBox(height: 8), Text(ready ? '${dailyLimit-count}회' : '—', style: TextStyle(color: text, fontSize: 24, fontWeight: FontWeight.w600))])),
            ]),
            const SizedBox(height: 28),
            Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [Text('오늘 충전 횟수', style: TextStyle(color: muted, fontSize: 14)), Text(ready ? '$count / $dailyLimit회' : snapshot.hasError ? '조회 실패' : '조회 중…', style: const TextStyle(color: primaryDarkColor, fontWeight: FontWeight.w600))]),
            const SizedBox(height: 10),
            ClipRRect(borderRadius: BorderRadius.circular(8), child: LinearProgressIndicator(value: ready ? count / dailyLimit : 0, minHeight: 7, backgroundColor: border, color: primaryDarkColor)),
            const SizedBox(height: 24),
            SizedBox(width: double.infinity, child: ElevatedButton(onPressed: !ready || exhausted || _isLoadingAd || _isRewardProcessing ? null : _showRewardAd, style: ElevatedButton.styleFrom(backgroundColor: primaryDarkColor, foregroundColor: Colors.white, elevation: 0, padding: const EdgeInsets.symmetric(vertical: 17), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12))), child: Text(exhausted ? '오늘 충전 완료' : _isRewardProcessing ? '포인트 지급 중…' : _isLoadingAd ? '광고 준비 중…' : '광고 보고 +100P', style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600)))),
            const SizedBox(height: 12),
            Text('충전 횟수는 매일 자정에 초기화됩니다.', textAlign: TextAlign.center, style: TextStyle(color: muted, fontSize: 12)),
          ])),
        ]);
      },
    );
  }

  void _showSnack(String message) {
    if (!mounted) return;

    final isDark = Theme.of(context).brightness == Brightness.dark;

    ScaffoldMessenger.of(context).hideCurrentSnackBar();

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          message,
          style: TextStyle(
            color: isDark
                ? const Color(0xFF435563)
                : Colors.white,
            fontWeight: FontWeight.w700,
          ),
        ),
        behavior: SnackBarBehavior.floating,
        backgroundColor: isDark
            ? const Color(0xFFE2E8F0)
            : darkText,
        margin: const EdgeInsets.fromLTRB(18, 0, 18, 18),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(15),
        ),
      ),
    );
  }
  // ============================================================
  // BUILD
  // ============================================================

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final background = dark ? const Color(0xFF121212) : Colors.white;
    final text = dark ? Colors.white : darkText;
    return Scaffold(
      backgroundColor: background,
      appBar: AppBar(
        backgroundColor: background, surfaceTintColor: Colors.transparent,
        foregroundColor: text, elevation: 0, centerTitle: true,
        title: const Text('포인트', style: TextStyle(fontSize: 19, fontWeight: FontWeight.w800)),
      ),
      body: SafeArea(top: false, child: ListView(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
        children: [
          _buildPointCard(),
          const Divider(height: 1, color: Color(0xFFEDF1F4)),
          const SizedBox(height: 24),
          _buildRewardSection(),
        ],
      )),
    );
  }
}
