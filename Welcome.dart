import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

import 'main.dart' hide pointColor;
import 'map.dart';

class WelcomePage extends StatefulWidget {
  const WelcomePage({super.key});

  @override
  State<WelcomePage> createState() => _WelcomePageState();
}

class _WelcomePageState extends State<WelcomePage> {
  final _nameController = TextEditingController();
  final _goalController = TextEditingController();
  final _mbtiController = TextEditingController();

  bool _isSaving = false;
  bool _isPickingLocation = false;

  String _homeAddress = "";

  double? _homeLat;
  double? _homeLng;

  final Color pointColor = const Color(0xFF38BDF8);

  static const Set<String> _validMbtiTypes = {
    'INTJ',
    'INTP',
    'ENTJ',
    'ENTP',
    'INFJ',
    'INFP',
    'ENFJ',
    'ENFP',
    'ISTJ',
    'ISFJ',
    'ESTJ',
    'ESFJ',
    'ISTP',
    'ISFP',
    'ESTP',
    'ESFP',
  };

  // ==================================================
  // 안내 메시지
  // ==================================================

  void _showMessage(String message) {
    if (!mounted) return;

    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(message),
        ),
      );
  }

  // ==================================================
  // 좌표 변환
  // ==================================================

  double? _parseCoordinate(dynamic value) {
    if (value == null) return null;

    final double? parsed = value is num
        ? value.toDouble()
        : double.tryParse(value.toString().trim());

    if (parsed == null || !parsed.isFinite) {
      return null;
    }

    return parsed;
  }

  bool _isValidLocation(double? lat, double? lng) {
    if (lat == null || lng == null) {
      return false;
    }

    if (!lat.isFinite || !lng.isFinite) {
      return false;
    }

    if (lat < -90 || lat > 90) {
      return false;
    }

    if (lng < -180 || lng > 180) {
      return false;
    }

    if (lat == 0.0 && lng == 0.0) {
      return false;
    }

    return true;
  }

  // ==================================================
  // 집 위치 선택
  // ==================================================

  Future<void> _openHomeLocationPicker() async {
    if (_isSaving || _isPickingLocation || !mounted) {
      return;
    }

    FocusScope.of(context).unfocus();

    setState(() {
      _isPickingLocation = true;
    });

    try {
      final result = await Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => MapSelectionPage(
            startTime: TimeOfDay.now(),
            duration: 60,
            selectedDate: DateTime.now(),
            isFromCalendar: false,
            title: '집 위치 설정',
            colorValue: pointColor.value,
          ),
        ),
      );

      if (!mounted || result == null) return;

      String selectedName = '';

      double? lat;
      double? lng;

      if (result is Map) {
        final dynamic innerLocation = result['location'];

        final Map<dynamic, dynamic> targetMap =
        innerLocation is Map ? innerLocation : result;

        // 비어 있지 않은 장소명 우선 사용
        final names = [
          targetMap['name'],
          targetMap['location_name'],
          targetMap['placeName'],
          targetMap['place_name'],
          targetMap['address'],
          targetMap['title'],
          result['name'],
          result['address'],
          result['place_name'],
          result['location_name'],
          innerLocation is String ? innerLocation : null,
        ];

        for (final value in names) {
          final text = value?.toString().trim() ?? '';

          if (text.isNotEmpty) {
            selectedName = text;
            break;
          }
        }

        // 다양한 지도 반환 형식 지원
        lat = _parseCoordinate(targetMap['latitude']) ??
            _parseCoordinate(targetMap['lat']) ??
            _parseCoordinate(targetMap['place_lat']) ??
            _parseCoordinate(targetMap['home_lat']) ??
            _parseCoordinate(result['latitude']) ??
            _parseCoordinate(result['lat']) ??
            _parseCoordinate(result['place_lat']);

        lng = _parseCoordinate(targetMap['longitude']) ??
            _parseCoordinate(targetMap['lng']) ??
            _parseCoordinate(targetMap['place_lng']) ??
            _parseCoordinate(targetMap['home_lng']) ??
            _parseCoordinate(result['longitude']) ??
            _parseCoordinate(result['lng']) ??
            _parseCoordinate(result['place_lng']);
      } else if (result is String) {
        selectedName = result.trim();
      }

      // 잘못된 좌표 저장 방지
      if (!_isValidLocation(lat, lng)) {
        _showMessage(
          '위치 정보를 확인할 수 없습니다. '
              '지도에서 다시 선택해주세요.',
        );

        return;
      }

      if (selectedName.isEmpty) {
        selectedName = '선택된 위치';
      }

      if (!mounted) return;

      setState(() {
        _homeAddress = selectedName;
        _homeLat = lat;
        _homeLng = lng;
      });
    } catch (e, stackTrace) {
      debugPrint('집 위치 선택 오류: $e');
      debugPrint('$stackTrace');

      _showMessage(
        '위치를 불러오지 못했습니다. 다시 시도해주세요.',
      );
    } finally {
      if (mounted) {
        setState(() {
          _isPickingLocation = false;
        });
      }
    }
  }

  // ==================================================
  // 사용자 정보 저장 및 메인 화면 이동
  // ==================================================

  Future<void> _saveAndGoHome() async {
    if (_isSaving || _isPickingLocation || !mounted) {
      return;
    }

    final String name = _nameController.text.trim();

    final String goal = _goalController.text.trim();

    final String mbti =
    _mbtiController.text.trim().toUpperCase();

    // 필수 정보 확인
    if (name.isEmpty || goal.isEmpty || mbti.isEmpty) {
      _showMessage(
        '이름, 현재 목표, MBTI는 모두 입력해주세요!',
      );

      return;
    }

    // MBTI 유효성 검사
    if (!_validMbtiTypes.contains(mbti)) {
      _showMessage(
        '올바른 MBTI를 입력해주세요. 예: INTJ',
      );

      return;
    }

    // 집 위치 및 좌표 확인
    if (_homeAddress.isEmpty ||
        !_isValidLocation(_homeLat, _homeLng)) {
      _showMessage(
        '집 주소를 지도에서 설정해주세요!',
      );

      return;
    }

    final User? currentUser =
        FirebaseAuth.instance.currentUser;

    if (currentUser == null) {
      _showMessage(
        '로그인 정보를 확인할 수 없습니다. '
            '다시 로그인해주세요.',
      );

      return;
    }

    final String uid = currentUser.uid;

    final userRef = FirebaseFirestore.instance
        .collection('users')
        .doc(uid);

    final profileRef = userRef
        .collection('user_profile')
        .doc('current');

    // 로그인 방식 확인
    String provider = 'email';

    for (final info in currentUser.providerData) {
      if (info.providerId == 'google.com') {
        provider = 'google';
        break;
      }
    }

    FocusScope.of(context).unfocus();

    setState(() {
      _isSaving = true;
    });

    try {
      // Firestore 트랜잭션 사용
      // 기존 사용자 포인트 및 정보 초기화 방지
      await FirebaseFirestore.instance.runTransaction(
            (transaction) async {
          final snapshot =
          await transaction.get(profileRef);

          final existingData =
              snapshot.data() ?? <String, dynamic>{};

          final Map<String, dynamic> profileData = {
            'name': name,
            'mbti': mbti,
            'home_address': _homeAddress,
            'home_lat': _homeLat!,
            'home_lng': _homeLng!,
            'goal': goal,
            'provider': provider,
            'updated_at': FieldValue.serverTimestamp(),
          };

          // 이메일이 존재하는 경우에만 갱신
          if (currentUser.email != null) {
            profileData['email'] = currentUser.email!;
          } else if (!existingData.containsKey('email')) {
            profileData['email'] = '';
          }

          // 기존 포인트 유지
          // 포인트 필드가 없는 신규 사용자만 0P 설정
          if (!existingData.containsKey('point') ||
              existingData['point'] == null) {
            profileData['point'] = 0;
          }

          // 기존 성별 정보 유지
          if (!existingData.containsKey('gender')) {
            profileData['gender'] = '';
          }

          // 기존 가입 날짜 유지
          if (!existingData.containsKey('created_at') ||
              existingData['created_at'] == null) {
            profileData['created_at'] =
                FieldValue.serverTimestamp();
          }

          transaction.set(
            profileRef,
            profileData,
            SetOptions(merge: true),
          );
        },
      );

      if (!mounted) return;

      // 저장 중 로그인 계정이 변경된 경우 이동 방지
      if (FirebaseAuth.instance.currentUser?.uid != uid) {
        _showMessage(
          '로그인 상태가 변경되었습니다. '
              '다시 로그인해주세요.',
        );

        return;
      }

      Navigator.pushReplacement(
        context,
        MaterialPageRoute(
          builder: (_) => const RootScreen(),
        ),
      );
    } catch (e, stackTrace) {
      debugPrint('데이터 저장 중 오류 발생: $e');
      debugPrint('$stackTrace');

      if (!mounted) return;

      _showMessage(
        '데이터 저장에 실패했습니다. 다시 시도해주세요.',
      );
    } finally {
      if (mounted) {
        setState(() {
          _isSaving = false;
        });
      }
    }
  }

  // ==================================================
  // 컨트롤러 정리
  // ==================================================

  @override
  void dispose() {
    _nameController.dispose();
    _goalController.dispose();
    _mbtiController.dispose();

    super.dispose();
  }

  // ==================================================
  // 웰컴 화면
  // 기존 디자인 그대로 유지
  // ==================================================

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.white,
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(
            24,
            32,
            24,
            32,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'STAY.',
                style: TextStyle(
                  color: pointColor,
                  fontSize: 30,
                  fontWeight: FontWeight.w900,
                ),
              ),

              const SizedBox(height: 24),

              const Text(
                '반가워요!\n함께 시작해 볼까요?',
                style: TextStyle(
                  fontSize: 26,
                  fontWeight: FontWeight.bold,
                  color: Color(0xFF17212B),
                  height: 1.35,
                ),
              ),

              const SizedBox(height: 10),

              const Text(
                '나에게 맞는 학습 환경을 설정해 주세요.',
                style: TextStyle(
                  fontSize: 14,
                  color: Color(0xFF64748B),
                ),
              ),

              const SizedBox(height: 28),

              // 이름
              _buildInputLabel('이름'),

              _buildTextField(
                _nameController,
                '이름을 입력해 주세요.',
              ),

              const SizedBox(height: 20),

              // 현재 목표
              _buildInputLabel('현재 목표'),

              _buildTextField(
                _goalController,
                '예: 토익 900점 달성',
              ),

              const SizedBox(height: 20),

              // MBTI
              _buildInputLabel('MBTI'),

              _buildTextField(
                _mbtiController,
                '예: INTJ',
                capitalization:
                TextCapitalization.characters,
              ),

              const SizedBox(height: 20),

              // 집 주소
              _buildInputLabel('집 주소'),

              Material(
                color: Colors.white,
                shape: RoundedRectangleBorder(
                  borderRadius:
                  BorderRadius.circular(12),
                  side: BorderSide(
                    color: _homeAddress.isEmpty
                        ? const Color(0xFFE2E8F0)
                        : pointColor,
                  ),
                ),
                child: InkWell(
                  borderRadius:
                  BorderRadius.circular(12),

                  onTap: _isSaving || _isPickingLocation
                      ? null
                      : _openHomeLocationPicker,

                  child: Padding(
                    padding:
                    const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 17,
                    ),
                    child: Row(
                      children: [
                        Icon(
                          Icons.location_on_outlined,
                          color: pointColor,
                          size: 22,
                        ),

                        const SizedBox(width: 10),

                        Expanded(
                          child: Text(
                            _homeAddress.isEmpty
                                ? '집 위치 설정하기'
                                : _homeAddress,
                            style: TextStyle(
                              fontSize: 15,
                              color: _homeAddress.isEmpty
                                  ? const Color(0xFF94A3B8)
                                  : const Color(0xFF17212B),
                            ),
                          ),
                        ),

                        const Icon(
                          Icons.chevron_right_rounded,
                          color: Color(0xFF94A3B8),
                        ),
                      ],
                    ),
                  ),
                ),
              ),

              const SizedBox(height: 8),

              const Text(
                '학습 장소와의 거리 분석에 활용돼요.',
                style: TextStyle(
                  fontSize: 12,
                  color: Color(0xFF64748B),
                ),
              ),

              const SizedBox(height: 32),

              // STAY 시작하기 버튼
              SizedBox(
                width: double.infinity,
                height: 56,
                child: ElevatedButton(
                  onPressed: _isSaving || _isPickingLocation
                      ? null
                      : _saveAndGoHome,

                  style: ElevatedButton.styleFrom(
                    backgroundColor: pointColor,
                    foregroundColor: Colors.white,
                    elevation: 0,
                    shape: RoundedRectangleBorder(
                      borderRadius:
                      BorderRadius.circular(12),
                    ),
                  ),

                  child: _isSaving
                      ? const SizedBox(
                    width: 22,
                    height: 22,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                    ),
                  )
                      : const Text(
                    'STAY 시작하기',
                    style: TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ==================================================
  // 입력 항목 제목
  // ==================================================

  Widget _buildInputLabel(String label) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Text(
        label,
        style: const TextStyle(
          fontSize: 14.5,
          fontWeight: FontWeight.w600,
          color: Color(0xFF17212B),
        ),
      ),
    );
  }

  // ==================================================
  // 입력 필드
  // ==================================================

  Widget _buildTextField(
      TextEditingController controller,
      String hint, {
        TextCapitalization capitalization =
            TextCapitalization.none,
      }) {
    final border = OutlineInputBorder(
      borderRadius: BorderRadius.circular(12),
      borderSide: const BorderSide(
        color: Color(0xFFE2E8F0),
      ),
    );

    return TextField(
      controller: controller,
      enabled: !_isSaving,
      textCapitalization: capitalization,

      style: const TextStyle(
        fontSize: 15,
        color: Color(0xFF17212B),
      ),

      decoration: InputDecoration(
        hintText: hint,

        hintStyle: const TextStyle(
          fontSize: 15,
          color: Color(0xFF94A3B8),
        ),

        filled: true,
        fillColor: Colors.white,

        contentPadding:
        const EdgeInsets.symmetric(
          horizontal: 16,
          vertical: 17,
        ),

        border: border,
        enabledBorder: border,
        disabledBorder: border,

        focusedBorder: border.copyWith(
          borderSide: BorderSide(
            color: pointColor,
            width: 1.5,
          ),
        ),
      ),
    );
  }
}