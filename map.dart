import 'package:flutter/material.dart';
import 'package:flutter_naver_map/flutter_naver_map.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:geolocator/geolocator.dart';
import 'package:geocoding/geocoding.dart' as geo;
import 'dart:convert';
import 'package:http/http.dart' as http;

class MapSelectionPage extends StatefulWidget {
  final TimeOfDay startTime;
  final int duration;
  final DateTime selectedDate;
  final bool isFromCalendar;
  final String? title;
  final int? colorValue;

  const MapSelectionPage({
    super.key,
    required this.startTime,
    required this.duration,
    required this.selectedDate,
    required this.isFromCalendar,
    this.title,
    this.colorValue,
  });

  @override
  State<MapSelectionPage> createState() =>
      _MapSelectionPageState();
}

class _MapSelectionPageState
    extends State<MapSelectionPage> {
  NaverMapController? _mapController;

  NLatLng? selectedLocation;

  static const String _searchEndpoint =
  String.fromEnvironment('PLACE_SEARCH_URL');

  bool _searching = false;
  bool _favoriteBusy = false;
  int _selectionVersion = 0;
  int _mapTapVersion = 0;

  String selectedName = '지도를 탭하여 장소를 선택하세요';
  String selectedAddress = '';

  bool isFavorite = false;
  String? currentFavoriteDocId;

  NLatLng _initialCenter =
  const NLatLng(36.6285, 127.4563);

  bool _isLoadingLocation = true;

  final Color pointColor = const Color(0xFF38BDF8);

  final TextEditingController _searchController =
  TextEditingController();

  bool get _isDark =>
      Theme.of(context).brightness == Brightness.dark;

  Color get _backgroundColor => _isDark
      ? const Color(0xFF0F172A)
      : Colors.white;

  Color get _cardColor => _isDark
      ? const Color(0xFF1E293B)
      : Colors.white;

  Color get _textColor => _isDark
      ? Colors.white
      : const Color(0xFF435563);

  Color get _subColor => _isDark
      ? Colors.white70
      : const Color(0xFF84919C);

  Color get _borderColor => _isDark
      ? const Color(0xFF334155)
      : const Color(0xFFE5EDF2);

  CollectionReference<Map<String, dynamic>>?
  get _favoriteRef {
    final uid = FirebaseAuth.instance.currentUser?.uid;

    if (uid == null) return null;

    return FirebaseFirestore.instance
        .collection('users')
        .doc(uid)
        .collection('favorite_locations');
  }

  @override
  void initState() {
    super.initState();
    _initLocation();
    geo.setLocaleIdentifier('ko_KR');
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  // ─────────────────────────────
  // 초기 위치
  // ─────────────────────────────

  Future<void> _initLocation() async {
    try {
      final enabled =
      await Geolocator.isLocationServiceEnabled();

      if (!enabled) return;

      LocationPermission permission =
      await Geolocator.checkPermission();

      if (permission == LocationPermission.denied) {
        permission =
        await Geolocator.requestPermission();
      }

      if (permission == LocationPermission.whileInUse ||
          permission == LocationPermission.always) {
        final position =
        await Geolocator.getCurrentPosition(
          desiredAccuracy: LocationAccuracy.best,
        ).timeout(const Duration(seconds: 10));

        if (!mounted) return;

        setState(() {
          _initialCenter = NLatLng(
            position.latitude,
            position.longitude,
          );
        });
      }
    } catch (e) {
      debugPrint('초기 위치 조회 실패: $e');
    } finally {
      if (mounted) {
        setState(() {
          _isLoadingLocation = false;
        });
      }
    }
  }

  void _onMapReady(NaverMapController controller) {
    _mapController = controller;

    if (selectedLocation != null) {
      _updateMarker();
    }
  }

  Future<void> _moveToCurrent() async {
    try {
      final enabled =
      await Geolocator.isLocationServiceEnabled();

      if (!enabled) {
        _showSnackBar('위치 서비스를 켜주세요.');
        return;
      }

      LocationPermission permission =
      await Geolocator.checkPermission();

      if (permission == LocationPermission.denied) {
        permission =
        await Geolocator.requestPermission();
      }

      if (permission == LocationPermission.denied ||
          permission == LocationPermission.deniedForever) {
        _showSnackBar('위치 권한을 허용해주세요.');
        return;
      }

      final position =
      await Geolocator.getCurrentPosition(
        desiredAccuracy: LocationAccuracy.best,
      ).timeout(const Duration(seconds: 10));

      if (!mounted) return;

      final cameraUpdate = NCameraUpdate.withParams(
        target: NLatLng(
          position.latitude,
          position.longitude,
        ),
        zoom: 16,
      )..setAnimation(
        duration: const Duration(milliseconds: 600),
      );

      await _mapController?.updateCamera(cameraUpdate);
    } catch (e) {
      _showSnackBar('현재 위치를 확인하지 못했습니다.');
      debugPrint('현재 위치 오류: $e');
    }
  }

  void _showSnackBar(String message) {
    if (!mounted) return;

    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(message),
          behavior: SnackBarBehavior.floating,
        ),
      );
  }

  // ─────────────────────────────
  // 좌표 및 주소 처리
  // ─────────────────────────────

  bool _validCoordinates(double lat, double lng) {
    return lat.isFinite &&
        lng.isFinite &&
        lat >= -90 &&
        lat <= 90 &&
        lng >= -180 &&
        lng <= 180;
  }

  String _removeHtmlTags(String text) {
    return text
        .replaceAll(RegExp(r'<[^>]*>'), '')
        .replaceAll('&amp;', '&')
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&quot;', '"')
        .replaceAll('&#39;', "'")
        .trim();
  }

  Future<String> _getAddress(
      double latitude,
      double longitude,
      ) async {
    try {
      final placemarks =
      await geo.placemarkFromCoordinates(
        latitude,
        longitude,
      ).timeout(const Duration(seconds: 6));

      if (placemarks.isEmpty) return '';

      final p = placemarks.first;

      final parts = <String>[
        p.administrativeArea ?? '',
        p.locality ?? '',
        p.subLocality ?? '',
        p.thoroughfare ?? '',
        p.subThoroughfare ?? '',
      ];

      final unique = <String>[];

      for (final part in parts) {
        final value = part.trim();

        if (value.isNotEmpty &&
            !unique.contains(value)) {
          unique.add(value);
        }
      }

      return unique.join(' ');
    } catch (e) {
      debugPrint('주소 변환 실패: $e');
      return '';
    }
  }

  // ─────────────────────────────
  // 장소 검색
  // ─────────────────────────────

  Future<void> _searchPlace(String query) async {
    final keyword = query.trim();

    if (keyword.isEmpty || _searching) return;

    FocusScope.of(context).unfocus();

    setState(() => _searching = true);

    try {
      final results = await _searchFromServer(keyword);

      if (!mounted) return;

      if (results.isEmpty) {
        _showSnackBar('검색 결과가 없습니다.');
        return;
      }

      await _showPlaceList(results);
    } catch (e) {
      if (!mounted) return;

      _showSnackBar('장소 검색 실패: $e');
    } finally {
      if (mounted) {
        setState(() => _searching = false);
      }
    }
  }

  // ─────────────────────────────
  // 서버 장소 검색
  // ─────────────────────────────

  Future<List<Map<String, dynamic>>> _searchFromServer(
      String keyword,
      ) async {
    const clientId = String.fromEnvironment('NAVER_CLIENT_ID');
    const clientSecret = String.fromEnvironment('NAVER_CLIENT_SECRET');

    if (clientId.isEmpty || clientSecret.isEmpty) {
      throw StateError('네이버 API 인증키가 설정되지 않았습니다.');
    }

    final uri = Uri.https(
      'naverapihub.apigw.ntruss.com',
      '/search/v1/local',
      {
        'query': keyword.trim(),
        'display': '5',
        'start': '1',
        'sort': 'random',
        'format': 'json',
      },
    );

    final response = await http.get(
      uri,
      headers: {
        'X-NCP-APIGW-API-KEY-ID': clientId,
        'X-NCP-APIGW-API-KEY': clientSecret,
      },
    ).timeout(const Duration(seconds: 12));

    if (response.statusCode != 200) {
      throw StateError('검색 오류: ${response.statusCode}');
    }

    final body = jsonDecode(
      utf8.decode(response.bodyBytes),
    ) as Map<String, dynamic>;

    final items = body['items'] as List? ?? [];
    final results = <Map<String, dynamic>>[];

    for (final raw in items) {
      if (raw is! Map) continue;

      final x = double.tryParse('${raw['mapx']}');
      final y = double.tryParse('${raw['mapy']}');

      if (x == null || y == null) continue;

      final longitude = x.abs() > 180 ? x / 1e7 : x;
      final latitude = y.abs() > 90 ? y / 1e7 : y;

      if (!_validCoordinates(latitude, longitude)) {
        continue;
      }

      final roadAddress =
          raw['roadAddress']?.toString() ?? '';

      final address =
          raw['address']?.toString() ?? '';

      results.add({
        'title': _removeHtmlTags(
          raw['title']?.toString() ?? keyword,
        ),
        'address': roadAddress.isNotEmpty
            ? roadAddress
            : address,
        'latitude': latitude,
        'longitude': longitude,
        'source': '장소 검색',
      });
    }

    return results;
  }
  // ─────────────────────────────
  // 서버 없이 주소 검색
  // ─────────────────────────────

  Future<List<Map<String, dynamic>>>
  _searchFromGeocoding(String keyword) async {
    final results = <Map<String, dynamic>>[];

    List<geo.Location> locations = [];

    try {
      locations = await geo.locationFromAddress(
        keyword,
      ).timeout(const Duration(seconds: 10));
    } catch (e) {
      debugPrint('첫 번째 주소 검색 실패: $e');
    }

    if (locations.isEmpty &&
        !keyword.contains('대한민국')) {
      try {
        locations = await geo.locationFromAddress(
          '대한민국 $keyword',
        ).timeout(const Duration(seconds: 10));
      } catch (e) {
        debugPrint('두 번째 주소 검색 실패: $e');
      }
    }

    for (final location in locations.take(5)) {
      final lat = location.latitude;
      final lng = location.longitude;

      if (!_validCoordinates(lat, lng)) continue;

      // 국내 주소 검색
      if (lat < 33 ||
          lat > 39 ||
          lng < 124 ||
          lng > 132) {
        continue;
      }

      final address = await _getAddress(lat, lng);

      results.add({
        'title': address.isNotEmpty ? address : keyword,
        'address': address,
        'latitude': lat,
        'longitude': lng,
        'source': '주소 검색',
      });
    }

    return results;
  }

  // ─────────────────────────────
  // 검색 결과 목록
  // ─────────────────────────────

  Future<void> _showPlaceList(
      List<Map<String, dynamic>> items,
      ) async {
    if (!mounted) return;

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: _cardColor,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(
          top: Radius.circular(24),
        ),
      ),
      builder: (sheetContext) {
        return SafeArea(
          child: SizedBox(
            height:
            MediaQuery.of(sheetContext).size.height *
                0.65,
            child: Column(
              children: [
                const SizedBox(height: 12),

                Container(
                  width: 38,
                  height: 4,
                  decoration: BoxDecoration(
                    color: _borderColor,
                    borderRadius:
                    BorderRadius.circular(10),
                  ),
                ),

                Padding(
                  padding: const EdgeInsets.fromLTRB(
                    22, 22, 16, 18,
                  ),
                  child: Row(
                    children: [
                      Text(
                        '장소 검색 결과',
                        style: TextStyle(
                          color: _textColor,
                          fontSize: 20,
                          fontWeight: FontWeight.w700,
                        ),
                      ),

                      const SizedBox(width: 8),

                      Text(
                        '${items.length}개',
                        style: TextStyle(
                          color: pointColor,
                          fontSize: 14,
                        ),
                      ),

                      const Spacer(),

                      IconButton(
                        onPressed: () {
                          Navigator.pop(sheetContext);
                        },
                        icon: Icon(
                          Icons.close,
                          color: _subColor,
                        ),
                      ),
                    ],
                  ),
                ),

                Divider(
                  height: 1,
                  color: _borderColor,
                ),

                Expanded(
                  child: ListView.separated(
                    itemCount: items.length,
                    separatorBuilder: (_, __) =>
                        Divider(
                          height: 1,
                          indent: 70,
                          color: _borderColor,
                        ),
                    itemBuilder: (_, index) {
                      final item = items[index];

                      final title =
                          item['title']?.toString() ??
                              '이름 없음';

                      final address =
                          item['address']?.toString() ??
                              '';

                      final source =
                          item['source']?.toString() ??
                              '';

                      return ListTile(
                        contentPadding:
                        const EdgeInsets.symmetric(
                          horizontal: 20,
                          vertical: 10,
                        ),

                        leading: Container(
                          width: 42,
                          height: 42,
                          decoration: BoxDecoration(
                            color:
                            pointColor.withOpacity(
                              0.12,
                            ),
                            borderRadius:
                            BorderRadius.circular(12),
                          ),
                          child: Icon(
                            source == '즐겨찾기'
                                ? Icons.star_rounded
                                : Icons.location_on_outlined,
                            color: pointColor,
                          ),
                        ),

                        title: Text(
                          title,
                          maxLines: 2,
                          overflow:
                          TextOverflow.ellipsis,
                          style: TextStyle(
                            color: _textColor,
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                          ),
                        ),

                        subtitle: Padding(
                          padding:
                          const EdgeInsets.only(
                            top: 5,
                          ),
                          child: Column(
                            crossAxisAlignment:
                            CrossAxisAlignment.start,
                            children: [
                              if (address.isNotEmpty)
                                Text(
                                  address,
                                  style: TextStyle(
                                    color: _subColor,
                                    fontSize: 12,
                                  ),
                                ),

                              const SizedBox(height: 4),

                              Text(
                                source,
                                style: TextStyle(
                                  color: pointColor,
                                  fontSize: 11,
                                ),
                              ),
                            ],
                          ),
                        ),

                        trailing: Icon(
                          Icons.chevron_right,
                          color: _subColor,
                        ),

                        onTap: () {
                          Navigator.pop(sheetContext);

                          _onLocationSelected(
                            NLatLng(
                              (item['latitude'] as num)
                                  .toDouble(),
                              (item['longitude'] as num)
                                  .toDouble(),
                            ),
                            title,
                            address: address,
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
  }

  // ─────────────────────────────
  // 장소 선택
  // ─────────────────────────────

  void _onLocationSelected(
      NLatLng latlng,
      String name, {
        String address = '',
      }) {
    if (!mounted) return;

    _selectionVersion++;
    _mapTapVersion++;

    setState(() {
      selectedLocation = latlng;
      selectedName = name;
      selectedAddress = address;

      isFavorite = false;
      currentFavoriteDocId = null;

      _searchController.text = name;
    });

    _checkFavoriteStatus(latlng);
    _updateMarker();
  }

  Future<void> _updateMarker() async {
    final location = selectedLocation;
    final controller = _mapController;

    if (location == null || controller == null) {
      return;
    }

    final version = _selectionVersion;

    try {
      await controller.clearOverlays();

      if (!mounted ||
          version != _selectionVersion) return;

      final marker = NMarker(
        id: 'selected',
        position: location,
      );

      await controller.addOverlay(marker);

      if (!mounted ||
          version != _selectionVersion) return;

      final infoWindow = NInfoWindow.onMarker(
        id: 'info',
        text: selectedName,
      );

      marker.openInfoWindow(infoWindow);

      final cameraUpdate =
      NCameraUpdate.withParams(
        target: location,
        zoom: 16,
      )..setAnimation(
        duration:
        const Duration(milliseconds: 500),
      );

      await controller.updateCamera(cameraUpdate);
    } catch (e) {
      debugPrint('지도 마커 오류: $e');
    }
  }

  // ─────────────────────────────
  // 즐겨찾기 확인
  // ─────────────────────────────

  Future<void> _checkFavoriteStatus(
      NLatLng latlng,
      ) async {
    final ref = _favoriteRef;

    if (ref == null) return;

    final version = _selectionVersion;

    try {
      final snapshot = await ref
          .where(
        'latitude',
        isEqualTo: latlng.latitude,
      )
          .where(
        'longitude',
        isEqualTo: latlng.longitude,
      )
          .get();

      if (!mounted ||
          version != _selectionVersion) return;

      setState(() {
        isFavorite = snapshot.docs.isNotEmpty;

        currentFavoriteDocId = isFavorite
            ? snapshot.docs.first.id
            : null;
      });
    } catch (e) {
      debugPrint('즐겨찾기 확인 실패: $e');
    }
  }

  // ─────────────────────────────
  // 즐겨찾기 목록
  // ─────────────────────────────

  Future<void> _showFavoriteList() async {
    final ref = _favoriteRef;

    if (ref == null) {
      _showSnackBar('로그인이 필요합니다.');
      return;
    }

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: _cardColor,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(
          top: Radius.circular(24),
        ),
      ),
      builder: (sheetContext) {
        return SafeArea(
          child: SizedBox(
            height:
            MediaQuery.of(sheetContext).size.height *
                0.55,
            child: Column(
              children: [
                const SizedBox(height: 12),

                Container(
                  width: 38,
                  height: 4,
                  decoration: BoxDecoration(
                    color: _borderColor,
                    borderRadius:
                    BorderRadius.circular(10),
                  ),
                ),

                Padding(
                  padding: const EdgeInsets.all(22),
                  child: Row(
                    children: [
                      Text(
                        '즐겨찾는 장소',
                        style: TextStyle(
                          color: _textColor,
                          fontSize: 20,
                          fontWeight: FontWeight.w700,
                        ),
                      ),

                      const Spacer(),

                      IconButton(
                        onPressed: () {
                          Navigator.pop(sheetContext);
                        },
                        icon: Icon(
                          Icons.close,
                          color: _subColor,
                        ),
                      ),
                    ],
                  ),
                ),

                Divider(
                  height: 1,
                  color: _borderColor,
                ),

                Expanded(
                  child: StreamBuilder<
                      QuerySnapshot<Map<String, dynamic>>>(
                    stream: ref
                        .orderBy(
                      'created_at',
                      descending: true,
                    )
                        .snapshots(),

                    builder: (_, snapshot) {
                      if (snapshot.hasError) {
                        return const Center(
                          child: Text(
                            '즐겨찾기를 불러오지 못했습니다.',
                          ),
                        );
                      }

                      if (!snapshot.hasData) {
                        return Center(
                          child:
                          CircularProgressIndicator(
                            color: pointColor,
                          ),
                        );
                      }

                      final docs = snapshot.data!.docs;

                      if (docs.isEmpty) {
                        return Center(
                          child: Text(
                            '저장된 즐겨찾기가 없습니다.',
                            style: TextStyle(
                              color: _subColor,
                            ),
                          ),
                        );
                      }

                      return ListView.separated(
                        itemCount: docs.length,

                        separatorBuilder: (_, __) =>
                            Divider(
                              height: 1,
                              indent: 65,
                              color: _borderColor,
                            ),

                        itemBuilder: (_, index) {
                          final data =
                          docs[index].data();

                          final name =
                              data['location_name']
                                  ?.toString() ??
                                  '이름 없음';

                          final address =
                              data['address']
                                  ?.toString() ??
                                  '';

                          return ListTile(
                            contentPadding:
                            const EdgeInsets.symmetric(
                              horizontal: 20,
                              vertical: 6,
                            ),

                            leading: Icon(
                              Icons.star_rounded,
                              color: pointColor,
                            ),

                            title: Text(
                              name,
                              style: TextStyle(
                                color: _textColor,
                                fontWeight:
                                FontWeight.w600,
                              ),
                            ),

                            subtitle: Text(
                              address,
                              style: TextStyle(
                                color: _subColor,
                                fontSize: 12,
                              ),
                            ),

                            trailing: Icon(
                              Icons.chevron_right,
                              color: _subColor,
                            ),

                            onTap: () {
                              final lat = double.tryParse(
                                '${data['latitude']}',
                              );

                              final lng = double.tryParse(
                                '${data['longitude']}',
                              );

                              if (lat == null ||
                                  lng == null ||
                                  !_validCoordinates(
                                    lat,
                                    lng,
                                  )) {
                                _showSnackBar(
                                  '저장된 좌표가 올바르지 않습니다.',
                                );
                                return;
                              }

                              Navigator.pop(sheetContext);

                              _onLocationSelected(
                                NLatLng(lat, lng),
                                name,
                                address: address,
                              );
                            },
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
  }

  // ─────────────────────────────
  // 즐겨찾기 저장 및 삭제
  // ─────────────────────────────

  Future<void> _toggleFavorite() async {
    final location = selectedLocation;
    final ref = _favoriteRef;

    if (location == null ||
        ref == null ||
        _favoriteBusy) return;

    final version = _selectionVersion;
    final name = selectedName;
    final address = selectedAddress;
    final favoriteId = currentFavoriteDocId;

    setState(() => _favoriteBusy = true);

    try {
      if (isFavorite && favoriteId != null) {
        await ref.doc(favoriteId).delete();

        if (!mounted ||
            version != _selectionVersion) return;

        setState(() {
          isFavorite = false;
          currentFavoriteDocId = null;
        });

        _showSnackBar('$name 즐겨찾기 해제');
      } else {
        final doc = await ref.add({
          'location_name': name,
          'address': address,
          'latitude': location.latitude,
          'longitude': location.longitude,
          'created_at': FieldValue.serverTimestamp(),
        });

        if (!mounted ||
            version != _selectionVersion) return;

        setState(() {
          isFavorite = true;
          currentFavoriteDocId = doc.id;
        });

        _showSnackBar('$name 즐겨찾기 저장 완료');
      }
    } catch (e) {
      _showSnackBar('즐겨찾기 저장에 실패했습니다.');
      debugPrint('즐겨찾기 저장 오류: $e');
    } finally {
      if (mounted) {
        setState(() => _favoriteBusy = false);
      }
    }
  }

  // ─────────────────────────────
  // 장소 이름 수정
  // ─────────────────────────────

  Future<void> _editPlaceNickname() async {
    String nickname = selectedName;

    final result = await showDialog<String>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          backgroundColor: _cardColor,
          surfaceTintColor: Colors.transparent,

          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
          ),

          title: Text(
            '장소 이름 수정',
            style: TextStyle(
              color: _textColor,
              fontSize: 19,
              fontWeight: FontWeight.w700,
            ),
          ),

          content: TextFormField(
            initialValue: nickname,
            autofocus: true,
            cursorColor: pointColor,
            maxLength: 100,

            onChanged: (value) {
              nickname = value;
            },

            style: TextStyle(
              color: _textColor,
              fontSize: 15,
            ),

            decoration: InputDecoration(
              hintText: '예: 학교 도서관',
              counterText: '',

              filled: true,
              fillColor: _isDark
                  ? const Color(0xFF283548)
                  : const Color(0xFFF5F7F9),

              border: OutlineInputBorder(
                borderRadius:
                BorderRadius.circular(12),
                borderSide: BorderSide.none,
              ),

              focusedBorder: OutlineInputBorder(
                borderRadius:
                BorderRadius.circular(12),
                borderSide: BorderSide(
                  color: pointColor,
                ),
              ),
            ),
          ),

          actions: [
            TextButton(
              onPressed: () {
                Navigator.pop(dialogContext);
              },
              child: Text(
                '취소',
                style: TextStyle(color: _subColor),
              ),
            ),

            FilledButton(
              onPressed: () {
                if (nickname.trim().isEmpty) return;

                Navigator.pop(
                  dialogContext,
                  nickname.trim(),
                );
              },

              style: FilledButton.styleFrom(
                backgroundColor: pointColor,
                foregroundColor: Colors.white,
              ),

              child: const Text('확인'),
            ),
          ],
        );
      },
    );

    if (!mounted ||
        result == null ||
        result.trim().isEmpty) return;

    setState(() {
      selectedName = result.trim();
      _searchController.text = selectedName;
    });

    await _updateMarker();
  }

  // ─────────────────────────────
  // 선택한 위치 반환
  // ─────────────────────────────

  void _save() {
    if (selectedLocation == null) {
      _showSnackBar('장소를 선택해주세요.');
      return;
    }

    Navigator.pop(context, {
      'location': {
        'name': selectedName,
        'address': selectedAddress,
        'latitude': selectedLocation!.latitude,
        'longitude': selectedLocation!.longitude,
      },
    });
  }

  // ─────────────────────────────
  // 지도 직접 선택
  // ─────────────────────────────

  Future<void> _selectMapLocation(
      NLatLng latlng,
      ) async {
    final version = ++_mapTapVersion;

    final address = await _getAddress(
      latlng.latitude,
      latlng.longitude,
    );

    if (!mounted ||
        version != _mapTapVersion) return;

    _onLocationSelected(
      latlng,
      address.isNotEmpty
          ? address
          : '선택한 위치',
      address: address,
    );
  }

  // ─────────────────────────────
  // 검색창
  // ─────────────────────────────

  Widget _buildSearchBar() {
    return Container(
      height: 56,

      decoration: BoxDecoration(
        color: _cardColor,
        borderRadius: BorderRadius.circular(15),

        border: Border.all(
          color: _borderColor,
        ),

        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.06),
            blurRadius: 12,
            offset: const Offset(0, 3),
          ),
        ],
      ),

      child: Row(
        children: [
          IconButton(
            tooltip: '즐겨찾기',

            onPressed: _showFavoriteList,

            icon: Icon(
              Icons.star_rounded,
              color: pointColor,
            ),
          ),

          Container(
            width: 1,
            height: 24,
            color: _borderColor,
          ),

          const SizedBox(width: 12),

          Expanded(
            child: TextField(
              controller: _searchController,
              cursorColor: pointColor,
              textInputAction: TextInputAction.search,
              onSubmitted: _searchPlace,

              style: TextStyle(
                color: _textColor,
                fontSize: 14,
              ),

              decoration: InputDecoration(
                hintText: '지역명 또는 장소 검색',

                hintStyle: TextStyle(
                  color: _subColor,
                  fontSize: 13,
                ),

                border: InputBorder.none,
                enabledBorder: InputBorder.none,
                focusedBorder: InputBorder.none,
                isDense: true,
                contentPadding: EdgeInsets.zero,
              ),
            ),
          ),

          IconButton(
            tooltip: '검색',

            onPressed: _searching
                ? null
                : () {
              _searchPlace(
                _searchController.text,
              );
            },

            icon: _searching
                ? SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(
                color: pointColor,
                strokeWidth: 2,
              ),
            )
                : Icon(
              Icons.search_rounded,
              color: pointColor,
              size: 23,
            ),
          ),
        ],
      ),
    );
  }

  // ─────────────────────────────
  // 현재 위치 버튼
  // ─────────────────────────────

  Widget _buildCurrentLocationButton() {
    return Material(
      color: _cardColor,
      elevation: 2,

      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: _borderColor),
      ),

      child: SizedBox(
        width: 46,
        height: 46,

        child: IconButton(
          tooltip: '현재 위치',
          onPressed: _moveToCurrent,

          icon: Icon(
            Icons.my_location_rounded,
            color: pointColor,
            size: 22,
          ),
        ),
      ),
    );
  }

  // ─────────────────────────────
  // 선택 장소 카드
  // ─────────────────────────────

  Widget _buildSelectedLocationCard() {
    return Container(
      width: double.infinity,

      padding: const EdgeInsets.all(18),

      decoration: BoxDecoration(
        color: _cardColor,
        borderRadius: BorderRadius.circular(20),

        border: Border.all(
          color: _borderColor,
        ),

        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.08),
            blurRadius: 15,
            offset: const Offset(0, 3),
          ),
        ],
      ),

      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(
                width: 40,
                height: 40,

                decoration: BoxDecoration(
                  color: pointColor.withOpacity(0.12),
                  borderRadius:
                  BorderRadius.circular(12),
                ),

                child: Icon(
                  Icons.location_on_outlined,
                  color: pointColor,
                  size: 23,
                ),
              ),

              const SizedBox(width: 12),

              Expanded(
                child: InkWell(
                  onTap: _editPlaceNickname,

                  child: Column(
                    crossAxisAlignment:
                    CrossAxisAlignment.start,

                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              selectedName,
                              maxLines: 2,

                              overflow:
                              TextOverflow.ellipsis,

                              style: TextStyle(
                                color: _textColor,
                                fontSize: 17,
                                fontWeight:
                                FontWeight.w600,
                              ),
                            ),
                          ),

                          const SizedBox(width: 6),

                          Icon(
                            Icons.edit_outlined,
                            color: _subColor,
                            size: 16,
                          ),
                        ],
                      ),

                      const SizedBox(height: 6),

                      Text(
                        selectedAddress.isEmpty
                            ? '주소 정보 없음'
                            : selectedAddress,

                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,

                        style: TextStyle(
                          color: _subColor,
                          fontSize: 12,
                          height: 1.5,
                        ),
                      ),
                    ],
                  ),
                ),
              ),

              IconButton(
                tooltip: isFavorite
                    ? '즐겨찾기 해제'
                    : '즐겨찾기 저장',

                onPressed:
                _favoriteBusy ? null : _toggleFavorite,

                icon: Icon(
                  isFavorite
                      ? Icons.star_rounded
                      : Icons.star_border_rounded,
                  color: pointColor,
                  size: 28,
                ),
              ),
            ],
          ),

          const SizedBox(height: 20),

          SizedBox(
            height: 52,

            child: FilledButton(
              onPressed: _save,

              style: FilledButton.styleFrom(
                backgroundColor: pointColor,
                foregroundColor: Colors.white,
                elevation: 0,

                shape: RoundedRectangleBorder(
                  borderRadius:
                  BorderRadius.circular(13),
                ),
              ),

              child: const Text(
                '이 위치 선택',

                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ─────────────────────────────
  // 전체 화면
  // ─────────────────────────────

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

        leading: IconButton(
          onPressed: () {
            Navigator.pop(context);
          },

          icon: Icon(
            Icons.arrow_back_ios_new_rounded,
            color: _textColor,
            size: 20,
          ),
        ),

        title: Text(
          '장소 지정',

          style: TextStyle(
            color: _textColor,
            fontSize: 19,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),

      body: _isLoadingLocation
          ? Center(
        child: CircularProgressIndicator(
          color: pointColor,
        ),
      )
          : Stack(
        children: [
          // 네이버 지도
          Positioned.fill(
            child: NaverMap(
              options: NaverMapViewOptions(
                locationButtonEnable: false,
                consumeSymbolTapEvents: true,

                initialCameraPosition:
                NCameraPosition(
                  target: _initialCenter,
                  zoom: 15,
                ),
              ),

              onMapReady: _onMapReady,

              onSymbolTapped: (symbol) async {
                final version = ++_mapTapVersion;

                final address = await _getAddress(
                  symbol.position.latitude,
                  symbol.position.longitude,
                );

                if (!mounted ||
                    version != _mapTapVersion) {
                  return;
                }

                _onLocationSelected(
                  symbol.position,
                  symbol.caption,
                  address: address,
                );
              },

              onMapTapped: (point, latlng) {
                _selectMapLocation(latlng);
              },
            ),
          ),

          // 상단 검색창
          Positioned(
            top: 12,
            left: 16,
            right: 16,

            child: _buildSearchBar(),
          ),

          // 현재 위치 버튼
          Positioned(
            top: 82,
            right: 16,

            child:
            _buildCurrentLocationButton(),
          ),

          // 선택한 장소
          if (selectedLocation != null)
            Positioned(
              left: 16,
              right: 16,

              bottom:
              MediaQuery.of(context)
                  .padding
                  .bottom +
                  16,

              child:
              _buildSelectedLocationCard(),
            ),
        ],
      ),
    );
  }
}