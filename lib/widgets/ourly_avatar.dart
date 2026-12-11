import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

class OurlyAvatar extends StatelessWidget {
  const OurlyAvatar({
    super.key,
    required this.uid,
    this.coupleId,
    this.radius = 20,
  });
  final String uid;
  final String? coupleId;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final me = FirebaseAuth.instance.currentUser;
    final own = me?.uid == uid;
    final ref = own
        ? FirebaseFirestore.instance.collection('users').doc(uid)
        : FirebaseFirestore.instance
              .collection('couples')
              .doc(coupleId)
              .collection('profiles')
              .doc(uid);
    return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
      stream: ref.snapshots(),
      builder: (context, snapshot) {
        final colors = Theme.of(context).colorScheme;
        final profile = snapshot.data?.data();
        final url =
            (profile?['photoUrl'] as String?) ?? (own ? me?.photoURL : null);
        final name =
            (profile?['name'] as String?) ??
            (own ? me?.displayName : null) ??
            '';
        final fallback = ColoredBox(
          color: colors.primaryContainer,
          child: Center(
            child: name.trim().isEmpty
                ? Icon(
                    Icons.person_rounded,
                    color: colors.primary,
                    size: radius * 1.15,
                  )
                : Text(
                    name.trim().characters.first.toUpperCase(),
                    style: TextStyle(
                      color: colors.primary,
                      fontSize: radius * .9,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
          ),
        );
        return Semantics(
          label: own ? 'Your profile picture' : 'Partner profile picture',
          child: SizedBox.square(
            dimension: radius * 2,
            child: ClipOval(
              child: url?.isNotEmpty == true
                  ? Image.network(
                      url!,
                      fit: BoxFit.cover,
                      errorBuilder: (_, _, _) => fallback,
                      loadingBuilder: (_, child, progress) =>
                          progress == null ? child : fallback,
                    )
                  : fallback,
            ),
          ),
        );
      },
    );
  }
}

class OurlyPartnerAvatar extends StatelessWidget {
  const OurlyPartnerAvatar({
    super.key,
    required this.uid,
    required this.coupleId,
    this.radius = 20,
  });
  final String uid, coupleId;
  final double radius;
  @override
  Widget build(BuildContext context) =>
      StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
        stream: FirebaseFirestore.instance
            .collection('couples')
            .doc(coupleId)
            .snapshots(),
        builder: (context, snapshot) {
          final colors = Theme.of(context).colorScheme;
          final members = List<String>.from(
            snapshot.data?.data()?['memberIds'] ?? [],
          );
          final partner = members.where((member) => member != uid).firstOrNull;
          return partner == null
              ? CircleAvatar(
                  radius: radius,
                  backgroundColor: colors.primaryContainer,
                  child: Icon(
                    Icons.favorite_rounded,
                    color: colors.primary,
                    size: radius,
                  ),
                )
              : OurlyAvatar(uid: partner, coupleId: coupleId, radius: radius);
        },
      );
}
