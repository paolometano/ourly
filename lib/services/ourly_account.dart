import 'dart:convert';
import 'dart:math';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

class OurlyAccount {
  static const _inviteAlphabet = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
  static const _inviteLifetime = Duration(hours: 24);

  static String _newInviteCode() => List.generate(
    12,
    (_) => _inviteAlphabet[Random.secure().nextInt(_inviteAlphabet.length)],
  ).join();

  static Timestamp _inviteExpiry() =>
      Timestamp.fromDate(DateTime.now().toUtc().add(_inviteLifetime));

  static Future<void> createCouple(String uid) async {
    if (FirebaseAuth.instance.currentUser?.uid != uid) {
      throw StateError('Sign in again before creating a shared space.');
    }

    final db = FirebaseFirestore.instance;
    final userRef = db.collection('users').doc(uid);
    final coupleRef = db.collection('couples').doc();
    final inviteCode = _newInviteCode();
    final expiresAt = _inviteExpiry();
    final batch = db.batch();
    batch.set(coupleRef, {
      'memberIds': [uid],
      'inviteCode': inviteCode,
      'inviteExpiresAt': expiresAt,
      'createdAt': FieldValue.serverTimestamp(),
    });
    batch.set(db.collection('invites').doc(inviteCode), {
      'coupleId': coupleRef.id,
      'createdBy': uid,
      'createdAt': FieldValue.serverTimestamp(),
      'expiresAt': expiresAt,
    });
    batch.set(userRef, {'coupleId': coupleRef.id}, SetOptions(merge: true));
    await batch.commit();
  }

  static Future<void> joinInvite(String code) async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) throw StateError('Sign in before joining an invitation.');
    final normalizedCode = code.trim().toUpperCase();
    if (!RegExp(r'^[A-HJ-NP-Z2-9]{12}$').hasMatch(normalizedCode)) {
      throw StateError('Enter a valid 12-character invitation code.');
    }

    final db = FirebaseFirestore.instance;
    final userRef = db.collection('users').doc(user.uid);
    final inviteRef = db.collection('invites').doc(normalizedCode);
    await db.runTransaction((transaction) async {
      final userSnapshot = await transaction.get(userRef);
      final inviteSnapshot = await transaction.get(inviteRef);
      if (!inviteSnapshot.exists) {
        throw StateError('This invitation is invalid or has expired.');
      }
      final invite = inviteSnapshot.data()!;
      final coupleId = invite['coupleId'] as String?;
      final creatorId = invite['createdBy'] as String?;
      final expiresAt = invite['expiresAt'];
      if (coupleId == null || creatorId == null || expiresAt is! Timestamp) {
        throw StateError('This invitation is invalid or has expired.');
      }
      final coupleRef = db.collection('couples').doc(coupleId);
      final currentCoupleId = userSnapshot.data()?['coupleId'];
      if (currentCoupleId != null) {
        throw StateError('You are already connected to a shared space.');
      }
      if (creatorId == user.uid) {
        throw StateError('You cannot use your own invitation.');
      }
      if (expiresAt.compareTo(Timestamp.now()) <= 0) {
        throw StateError('This invitation is invalid or has expired.');
      }

      transaction.update(coupleRef, {
        'memberIds': [creatorId, user.uid],
      });
      transaction.set(userRef, {'coupleId': coupleId}, SetOptions(merge: true));
      transaction.delete(inviteRef);
    });
  }

  static Future<String> ensureInvite(String coupleId, String uid) async {
    if (FirebaseAuth.instance.currentUser?.uid != uid) {
      throw StateError('Sign in again before sharing an invitation.');
    }
    final db = FirebaseFirestore.instance;
    final coupleRef = db.collection('couples').doc(coupleId);
    final userRef = db.collection('users').doc(uid);
    return db.runTransaction((transaction) async {
      final coupleSnapshot = await transaction.get(coupleRef);
      final userSnapshot = await transaction.get(userRef);
      if (!coupleSnapshot.exists ||
          userSnapshot.data()?['coupleId'] != coupleId) {
        throw StateError('This shared space is unavailable.');
      }
      final members = List<String>.from(
        coupleSnapshot.data()?['memberIds'] ?? const <String>[],
      );
      if (members.length != 1 || members.single != uid) {
        throw StateError('Invitations are available only before pairing.');
      }

      final currentCode = coupleSnapshot.data()?['inviteCode'] as String?;
      final currentExpiry = coupleSnapshot.data()?['inviteExpiresAt'];
      DocumentSnapshot<Map<String, dynamic>>? currentInviteSnapshot;
      if (currentCode != null) {
        final currentInviteRef = db.collection('invites').doc(currentCode);
        currentInviteSnapshot = await transaction.get(currentInviteRef);
        final currentInvite = currentInviteSnapshot.data();
        if (currentInviteSnapshot.exists &&
            currentExpiry is Timestamp &&
            currentExpiry.compareTo(Timestamp.now()) > 0 &&
            currentInvite?['coupleId'] == coupleId &&
            currentInvite?['createdBy'] == uid &&
            currentInvite?['expiresAt'] == currentExpiry) {
          return currentCode;
        }
      }

      final nextCode = _newInviteCode();
      final expiresAt = _inviteExpiry();
      transaction.update(coupleRef, {
        'inviteCode': nextCode,
        'inviteExpiresAt': expiresAt,
      });
      if (currentCode != null &&
          currentCode != nextCode &&
          currentInviteSnapshot?.exists == true) {
        transaction.delete(db.collection('invites').doc(currentCode));
      }
      transaction.set(db.collection('invites').doc(nextCode), {
        'coupleId': coupleId,
        'createdBy': uid,
        'createdAt': FieldValue.serverTimestamp(),
        'expiresAt': expiresAt,
      });
      return nextCode;
    });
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
          final oldInviteRef = oldCode == null
              ? null
              : db.collection('invites').doc(oldCode);
          final oldInvite = oldInviteRef == null
              ? null
              : await tx.get(oldInviteRef);
          String? nextCode;
          Timestamp? nextExpiry;
          if (remaining.isNotEmpty) {
            nextCode = _newInviteCode();
            nextExpiry = _inviteExpiry();
            // Rules allow creation only, so a code collision aborts the whole
            // transaction instead of overwriting another couple's invitation.
          }
          tx.update(couple.reference, {
            'memberIds': remaining,
            'inviteCode': ?nextCode,
            'inviteExpiresAt': ?nextExpiry,
          });
          if (oldInviteRef != null && oldInvite?.exists == true) {
            tx.delete(oldInviteRef);
          }
          if (nextCode != null)
            tx.set(db.collection('invites').doc(nextCode), {
              'coupleId': cid,
              'createdBy': remaining.first,
              'createdAt': FieldValue.serverTimestamp(),
              'expiresAt': nextExpiry,
            });
          tx.delete(couple.reference.collection('profiles').doc(user.uid));
          tx.delete(couple.reference.collection('locations').doc(user.uid));
          tx.delete(couple.reference.collection('liveLocations').doc(user.uid));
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

  static Future<void> openCall(String uid, String coupleId) async {
    final contact = await partner(uid, coupleId);
    final phone = contact?['phone'] as String? ?? '';
    if (phone.isEmpty)
      throw Exception(
        'Ask your partner to add a phone number in Edit Profile first.',
      );
    final target = Uri(scheme: 'tel', path: phone);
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
