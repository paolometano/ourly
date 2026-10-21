import 'dart:convert';
import 'dart:math';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

class OurlyAccount {
  static Future<void> joinInvite(String code) async {
    await FirebaseFunctions.instanceFor(region: 'asia-southeast1')
        .httpsCallable('joinOurlyCouple')
        .call<void>({'code': code.trim().toUpperCase()});
  }

  static Future<void> deleteAccount() async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null)
      throw Exception('Sign in again before deleting your account.');
    await user.getIdToken(true);
    final db = FirebaseFirestore.instance;
    final userRef = db.collection('users').doc(user.uid);
    // Firestore rules require all private/shared profile cleanup and self-removal
    // in this transaction. No paid Cloud Function is needed on the Spark plan.
    await db.runTransaction((tx) async {
      final profile = await tx.get(userRef);
      final cid = profile.data()?['coupleId'] as String?;
      DocumentSnapshot<Map<String, dynamic>>? couple;
      if (cid != null) couple = await tx.get(db.collection('couples').doc(cid));
      if (couple != null && couple.exists) {
        final members = List<String>.from(couple.data()?['memberIds'] ?? []);
        if (members.contains(user.uid)) {
          final remaining = members.where((id) => id != user.uid).toList();
          final oldCode = couple.data()?['inviteCode'] as String?;
          String? nextCode;
          if (remaining.isNotEmpty) {
            const alphabet = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
            nextCode = List.generate(
              8,
              (_) => alphabet[Random.secure().nextInt(alphabet.length)],
            ).join();
            // Rules allow creation only, so a code collision aborts the whole
            // transaction instead of overwriting another couple's invitation.
          }
          tx.update(couple.reference, {
            'memberIds': remaining,
            'inviteCode': ?nextCode,
          });
          if (oldCode != null) tx.delete(db.collection('invites').doc(oldCode));
          if (nextCode != null)
            tx.set(db.collection('invites').doc(nextCode), {
              'coupleId': cid,
              'createdBy': remaining.first,
            });
          tx.delete(couple.reference.collection('profiles').doc(user.uid));
          tx.delete(couple.reference.collection('locations').doc(user.uid));
        }
      }
      tx.delete(userRef);
    });
    // Auth deletion requires the password/Google reauthentication performed by
    // the confirmation flow. If it fails, leave the session available to retry.
    try {
      await user.delete();
    } on FirebaseAuthException {
      throw Exception(
        'Your shared-space access was removed, but sign-in account deletion did not finish. Confirm your sign-in and try Delete Account again.',
      );
    }
  }

  static Future<void> syncProfile(User user, {String? coupleId}) async {
    final ref = FirebaseFirestore.instance.collection('users').doc(user.uid);
    final existing = (await ref.get()).data() ?? {};
    final rawName = (user.displayName ?? existing['name'] as String? ?? 'You')
        .trim();
    final name = rawName.isEmpty
        ? 'You'
        : String.fromCharCodes(rawName.runes.take(60));
    final storedPhoto = existing['photoUrl'] as String? ?? '';
    final photo = storedPhoto.isNotEmpty ? storedPhoto : user.photoURL ?? '';
    await ref.set({
      'name': name,
      'email': user.email ?? '',
      'photoUrl': photo,
      'updatedAt': FieldValue.serverTimestamp(),
    }, SetOptions(merge: true));
    final cid = coupleId ?? existing['coupleId'] as String?;
    if (cid != null) {
      await FirebaseFirestore.instance
          .collection('couples')
          .doc(cid)
          .collection('profiles')
          .doc(user.uid)
          .set({
            'uid': user.uid,
            'name': name,
            'photoUrl': photo,
            'phone': existing['phone'] as String? ?? '',
            'videoCallUrl': existing['videoCallUrl'] as String? ?? '',
            'updatedAt': FieldValue.serverTimestamp(),
          });
    }
  }

  static Future<Map<String, dynamic>?> partner(
    String uid,
    String coupleId,
  ) async {
    final db = FirebaseFirestore.instance;
    final couple = await db.collection('couples').doc(coupleId).get();
    final members = List<String>.from(couple.data()?['memberIds'] ?? []);
    final id = members.where((member) => member != uid).firstOrNull;
    return id == null
        ? null
        : (await db
                  .collection('couples')
                  .doc(coupleId)
                  .collection('profiles')
                  .doc(id)
                  .get())
              .data();
  }

  static Future<void> openCall(
    String uid,
    String coupleId, {
    bool video = false,
  }) async {
    final contact = await partner(uid, coupleId);
    Uri target;
    if (video) {
      final link = contact?['videoCallUrl'] as String? ?? '';
      target = Uri.parse(link.isEmpty ? 'https://meet.google.com/new' : link);
      if (target.scheme != 'https' || target.host.isEmpty)
        throw Exception('The video call link must use HTTPS.');
    } else {
      final phone = contact?['phone'] as String? ?? '';
      if (phone.isEmpty)
        throw Exception(
          'Ask your partner to add a phone number in Edit Profile first.',
        );
      target = Uri(scheme: 'tel', path: phone);
    }
    if (!await launchUrl(target, mode: LaunchMode.externalApplication)) {
      throw Exception('No app on this device can open this call.');
    }
  }

  static Object? exportValue(Object? value) {
    if (value is Timestamp) return value.toDate().toUtc().toIso8601String();
    if (value is Map)
      return value.map((key, item) => MapEntry('$key', exportValue(item)));
    if (value is Iterable) return value.map(exportValue).toList();
    return value;
  }

  static Future<void> exportData(String uid) async {
    final db = FirebaseFirestore.instance;
    final user = await db.collection('users').doc(uid).get();
    final profile = Map<String, dynamic>.from(user.data() ?? {})
      ..remove('fcmTokens');
    final cid = profile['coupleId'] as String?;
    final result = <String, dynamic>{
      'exportedAt': DateTime.now().toUtc().toIso8601String(),
      'profile': profile,
    };
    if (cid != null) {
      final couple = db.collection('couples').doc(cid);
      result['couple'] = (await couple.get()).data();
      for (final kind in ['messages', 'plans', 'notes', 'memories']) {
        result[kind] = (await couple.collection(kind).get()).docs
            .map((doc) => {'id': doc.id, ...doc.data()})
            .toList();
      }
    }
    // Current coordinates, partner contacts, and push tokens are not exported.
    final bytes = utf8.encode(
      const JsonEncoder.withIndent('  ').convert(exportValue(result)),
    );
    await SharePlus.instance.share(
      ShareParams(
        files: [XFile.fromData(bytes, mimeType: 'application/json')],
        fileNameOverrides: [
          'ourly-export-${DateTime.now().toIso8601String().split('T').first}.json',
        ],
        subject: 'Ourly data export',
      ),
    );
  }
}
