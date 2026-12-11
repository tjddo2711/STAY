import 'package:firebase_core/firebase_core.dart' show FirebaseOptions;
import 'package:flutter/foundation.dart'
    show defaultTargetPlatform, kIsWeb, TargetPlatform;

class DefaultFirebaseOptions {
  static FirebaseOptions get currentPlatform {
    if (kIsWeb) {
      return web;
    }

    switch (defaultTargetPlatform) {
      case TargetPlatform.android:
        return android;
      case TargetPlatform.iOS:
        return ios;
      case TargetPlatform.macOS:
        return macos;
      case TargetPlatform.windows:
        return windows;
      case TargetPlatform.linux:
        throw UnsupportedError(
          'DefaultFirebaseOptions have not been configured for linux - '
              'you can reconfigure this by running the FlutterFire CLI again.',
        );
      default:
        throw UnsupportedError(
          'DefaultFirebaseOptions are not supported for this platform.',
        );
    }
  }

  static const FirebaseOptions web = FirebaseOptions(
    apiKey: 'AIzaSyBt36Pz95PjQ5edHbgeTOPyxnCWa9OTRjM',
    appId: '1:810117261873:web:ec2fb37a6b42747d508310',
    messagingSenderId: '810117261873',
    projectId: 'stayapp-53491',
    authDomain: 'stayapp-53491.firebaseapp.com',
    storageBucket: 'stayapp-53491.firebasestorage.app',
    measurementId: 'G-HN6HNT6VZP',
  );

  static const FirebaseOptions android = FirebaseOptions(
    apiKey: 'AIzaSyCJUjI_ObbDgv0RUOxq_W_CpHTzbecmElA',
    appId: '1:810117261873:android:31e476d1181a09a1508310',
    messagingSenderId: '810117261873',
    projectId: 'stayapp-53491',
    storageBucket: 'stayapp-53491.firebasestorage.app',
  );

  static const FirebaseOptions ios = FirebaseOptions(
    apiKey: 'AIzaSyDAXqOePnmHYsibx3w1wYcmSJnhVgXqq6A',
    appId: '1:810117261873:ios:2259f3bd55c49ee0508310',
    messagingSenderId: '810117261873',
    projectId: 'stayapp-53491',
    storageBucket: 'stayapp-53491.firebasestorage.app',
    iosBundleId: 'com.example.stayapp',
  );

  static const FirebaseOptions macos = FirebaseOptions(
    apiKey: 'AIzaSyDAXqOePnmHYsibx3w1wYcmSJnhVgXqq6A',
    appId: '1:810117261873:ios:2259f3bd55c49ee0508310',
    messagingSenderId: '810117261873',
    projectId: 'stayapp-53491',
    storageBucket: 'stayapp-53491.firebasestorage.app',
    iosBundleId: 'com.example.stayapp',
  );

  static const FirebaseOptions windows = FirebaseOptions(
    apiKey: 'AIzaSyBt36Pz95PjQ5edHbgeTOPyxnCWa9OTRjM',
    appId: '1:810117261873:web:3e3d7001867a02a0508310',
    messagingSenderId: '810117261873',
    projectId: 'stayapp-53491',
    authDomain: 'stayapp-53491.firebaseapp.com',
    storageBucket: 'stayapp-53491.firebasestorage.app',
    measurementId: 'G-2RFLX2BDN7',
  );
}

class StudySession {
  final String userId;
  final String sessionId;
  final DateTime startTime;
  final DateTime endTime;
  final int targetMinutes;
  final int actualMinutes;
  final String subject;
  final String location;
  final String status;
  final String? failReason;

  StudySession({
    required this.userId,
    required this.sessionId,
    required this.startTime,
    required this.endTime,
    required this.targetMinutes,
    required this.actualMinutes,
    required this.subject,
    required this.location,
    required this.status,
    this.failReason,
  });

  Map<String, dynamic> toMap() {
    return {
      'userId': userId,
      'start_time': startTime,
      'end_time': endTime,
      'target_minutes': targetMinutes,
      'actual_minutes': actualMinutes,
      'subject': subject,
      'location': location,
      'status': status,
      'fail_reason': failReason,
      'created_at': DateTime.now(),
    };
  }
}