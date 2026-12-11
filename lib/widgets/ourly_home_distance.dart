import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';

import '../services/ourly_home_locations.dart';
import '../services/ourly_location.dart';
import 'ourly_avatar.dart';
import 'ourly_home_map_page.dart';
import 'ourly_home_map_view.dart';

class OurlyHomeLocationsCard extends StatelessWidget {
  const OurlyHomeLocationsCard({
    super.key,
    required this.uid,
    required this.coupleId,
    required this.partnerUid,
    required this.onTap,
    this.pinStream,
    this.avatarBuilder,
  });

  final String uid, coupleId;
  final String? partnerUid;
  final VoidCallback onTap;
  final Stream<Map<String, OurlyHomePin>>? pinStream;
  final Widget Function(String uid, String? coupleId, double radius)?
  avatarBuilder;

  Widget _avatar(String avatarUid, double radius) =>
      avatarBuilder?.call(avatarUid, coupleId, radius) ??
      OurlyAvatar(uid: avatarUid, coupleId: coupleId, radius: radius);

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return StreamBuilder<Map<String, OurlyHomePin>>(
      stream: pinStream ?? OurlyHomeLocations().watch(coupleId),
      builder: (context, snapshot) {
        final pins = snapshot.hasError
            ? const <String, OurlyHomePin>{}
            : snapshot.data ?? const <String, OurlyHomePin>{};
        final mine = pins[uid];
        final candidatePartner = partnerUid == null ? null : pins[partnerUid!];
        final partner = candidatePartner?.shared == true
            ? candidatePartner
            : null;
        final visiblePins = <String, OurlyHomePin>{
          uid: ?mine,
          if (partner != null && partnerUid != null) partnerUid!: partner,
        };
        final distance = mine == null || partner == null
            ? null
            : OurlyHomeLocations.distanceKm(mine, partner);

        String yourStatus = mine == null
            ? 'Not set'
            : '${mine.latitude.toStringAsFixed(4)}, ${mine.longitude.toStringAsFixed(4)}';
        String partnerStatus = partnerUid == null
            ? 'Partner unavailable'
            : (partner == null
                  ? 'Not set'
                  : '${partner.latitude.toStringAsFixed(4)}, ${partner.longitude.toStringAsFixed(4)}');
        String? stateMessage;
        if (snapshot.connectionState == ConnectionState.waiting &&
            !snapshot.hasData) {
          yourStatus = 'Loading...';
          partnerStatus = 'Loading...';
        } else if (snapshot.hasError) {
          yourStatus = 'Unavailable';
          partnerStatus = 'Unavailable';
          stateMessage = 'Home locations could not be loaded';
        } else if (mine == null && partner == null) {
          stateMessage = 'Set a home pin to get started';
        } else if (mine == null) {
          stateMessage = 'Your home pin is not set';
        } else if (partnerUid == null) {
          stateMessage = 'Partner unavailable';
        } else if (partner == null) {
          stateMessage = "Partner's home pin is not set";
        }

        return Card(
          key: const Key('home-locations-card'),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Container(
                        width: 40,
                        height: 40,
                        decoration: BoxDecoration(
                          color: colors.primary.withValues(alpha: .11),
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: Icon(
                          Icons.home_work_outlined,
                          color: colors.primary,
                        ),
                      ),
                      const SizedBox(width: 12),
                      const Expanded(
                        child: Text(
                          'Our Home Locations',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                      const Icon(Icons.chevron_right_rounded),
                    ],
                  ),
                  const SizedBox(height: 12),
                  SizedBox(
                    height: 178,
                    child: snapshot.hasError
                        ? Center(child: Text(stateMessage!))
                        : (mine == null && partner == null)
                        ? Center(
                            child: Text(
                              stateMessage ?? 'Set a home pin to get started',
                              textAlign: TextAlign.center,
                            ),
                          )
                        : OurlyHomeMapView(
                            uid: uid,
                            coupleId: coupleId,
                            partnerUid: partnerUid,
                            pins: visiblePins,
                            compact: true,
                          ),
                  ),
                  const SizedBox(height: 10),
                  _HomePinStatus(
                    key: const Key('your-home-status'),
                    label: 'Your Home',
                    status: yourStatus,
                    available: mine != null,
                    avatar: _avatar(uid, 18),
                  ),
                  const SizedBox(height: 7),
                  _HomePinStatus(
                    key: const Key('partner-home-status'),
                    label: "Partner's Home",
                    status: partnerStatus,
                    available: partner != null,
                    avatar: partnerUid == null
                        ? null
                        : _avatar(partnerUid!, 18),
                  ),
                  if (distance != null) ...[
                    const Divider(height: 20),
                    Text(
                      '${distance.toStringAsFixed(1)} km home-to-home',
                      key: const Key('home-locations-distance'),
                      style: TextStyle(
                        color: colors.primary,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ] else if (stateMessage != null &&
                      (mine != null || partner != null)) ...[
                    const SizedBox(height: 10),
                    Text(
                      stateMessage,
                      key: const Key('home-locations-message'),
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class _HomePinStatus extends StatelessWidget {
  const _HomePinStatus({
    super.key,
    required this.label,
    required this.status,
    required this.available,
    this.avatar,
  });

  final String label, status;
  final bool available;
  final Widget? avatar;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      avatar ??
          Icon(
            available ? Icons.check_circle_rounded : Icons.circle_outlined,
            size: 17,
            color: available
                ? Theme.of(context).colorScheme.primary
                : Theme.of(context).colorScheme.outline,
          ),
      const SizedBox(width: 10),
      Expanded(
        child: Text(label, style: const TextStyle(fontWeight: FontWeight.w600)),
      ),
      const SizedBox(width: 8),
      Flexible(
        child: Text(
          status,
          textAlign: TextAlign.end,
          overflow: TextOverflow.ellipsis,
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ),
      const SizedBox(width: 4),
      const Icon(Icons.chevron_right_rounded, size: 20),
    ],
  );
}

class OurlyHomeDistanceSection extends StatefulWidget {
  const OurlyHomeDistanceSection({
    super.key,
    required this.uid,
    required this.coupleId,
    required this.partnerUid,
    this.locationStream,
    this.homePinStream,
    this.autoInitialize = true,
    this.initialSharingState = OurlyLocationSharingState.sharing,
    this.onShare,
    this.onStop,
    this.onOpenSettings,
    this.onOpenHomeMap,
  });

  final String uid, coupleId;
  final String? partnerUid;
  final Stream<Map<String, Map<String, dynamic>>>? locationStream;
  final Stream<Map<String, OurlyHomePin>>? homePinStream;
  final bool autoInitialize;
  final OurlyLocationSharingState initialSharingState;
  final VoidCallback? onShare, onStop, onOpenSettings;
  final VoidCallback? onOpenHomeMap;

  @override
  State<OurlyHomeDistanceSection> createState() =>
      _OurlyHomeDistanceSectionState();
}

class _OurlyHomeDistanceSectionState extends State<OurlyHomeDistanceSection> {
  Timer? _freshnessClock;
  OurlyForegroundLocationSharing? _sharing;

  OurlyLocationSharingState get _sharingState =>
      _sharing?.state ?? widget.initialSharingState;

  @override
  void initState() {
    super.initState();
    if (widget.autoInitialize && widget.locationStream != null) {
      _sharing = OurlyForegroundLocationSharing.obtain(
        widget.uid,
        widget.coupleId,
      )..addListener(_sharingChanged);
      unawaited(_sharing!.initialize());
    }
    _freshnessClock = Timer.periodic(const Duration(seconds: 15), (_) {
      if (mounted) setState(() {});
    });
  }

  void _sharingChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _freshnessClock?.cancel();
    final sharing = _sharing;
    if (sharing != null) {
      sharing.removeListener(_sharingChanged);
      unawaited(sharing.release());
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.locationStream == null) return _buildHomeDistance(context);
    final colors = Theme.of(context).colorScheme;
    final stream =
        widget.locationStream ??
        FirebaseFirestore.instance
            .collection('couples')
            .doc(widget.coupleId)
            .collection('liveLocations')
            .snapshots()
            .map(
              (snapshot) => {
                for (final doc in snapshot.docs) doc.id: doc.data(),
              },
            );
    return StreamBuilder<Map<String, Map<String, dynamic>>>(
      stream: stream,
      builder: (context, snapshot) {
        final locations = snapshot.data ?? const {};
        final status = _status(locations, snapshot.hasError);
        final action = _action();
        return Semantics(
          label: 'Distance Between Us. ${status.message}',
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Row(
              children: [
                Container(
                  width: 34,
                  height: 34,
                  decoration: BoxDecoration(
                    color: colors.primary.withValues(alpha: .10),
                    borderRadius: BorderRadius.circular(11),
                  ),
                  child: Icon(
                    Icons.location_on_outlined,
                    color: colors.primary,
                    size: 19,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Distance Between Us',
                        style: TextStyle(fontWeight: FontWeight.w700),
                      ),
                      Text(
                        status.message,
                        key: const Key('home-distance-status'),
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
                TextButton(
                  key: const Key('home-map-action'),
                  onPressed:
                      widget.onOpenHomeMap ??
                      () => Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => OurlyHomeMapPage(
                            uid: widget.uid,
                            coupleId: widget.coupleId,
                            partnerUid: widget.partnerUid,
                          ),
                        ),
                      ),
                  child: const Text('Home map'),
                ),
                if (action != null)
                  TextButton(
                    key: const Key('home-location-action'),
                    onPressed: action.$2,
                    child: Text(action.$1),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildHomeDistance(BuildContext context) =>
      StreamBuilder<Map<String, OurlyHomePin>>(
        stream:
            widget.homePinStream ?? OurlyHomeLocations().watch(widget.coupleId),
        builder: (context, snapshot) {
          final pins = snapshot.data ?? const <String, OurlyHomePin>{};
          final mine = pins[widget.uid];
          final partner = widget.partnerUid == null
              ? null
              : pins[widget.partnerUid!];
          final distance = mine == null || partner == null
              ? null
              : OurlyHomeLocations.distanceKm(mine, partner);
          final message = snapshot.hasError
              ? 'Home distance unavailable'
              : snapshot.connectionState == ConnectionState.waiting &&
                    !snapshot.hasData
              ? 'Loading home distance…'
              : distance == null
              ? 'Set both home locations to calculate distance'
              : '${distance.toStringAsFixed(1)} km';
          final colors = Theme.of(context).colorScheme;
          return Semantics(
            label: 'Distance Between Us. $message',
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Container(
                        width: 40,
                        height: 40,
                        decoration: BoxDecoration(
                          color: colors.primary.withValues(alpha: .11),
                          borderRadius: BorderRadius.circular(13),
                        ),
                        child: Icon(
                          Icons.location_on_outlined,
                          color: colors.primary,
                        ),
                      ),
                      const SizedBox(width: 12),
                      const Expanded(
                        child: Text(
                          'Distance Between Us',
                          style: TextStyle(fontWeight: FontWeight.w800),
                        ),
                      ),
                      TextButton(
                        key: const Key('home-map-action'),
                        onPressed:
                            widget.onOpenHomeMap ??
                            () => Navigator.push(
                              context,
                              MaterialPageRoute(
                                builder: (_) => OurlyHomeMapPage(
                                  uid: widget.uid,
                                  coupleId: widget.coupleId,
                                  partnerUid: widget.partnerUid,
                                ),
                              ),
                            ),
                        child: const Text('Home map'),
                      ),
                    ],
                  ),
                  Padding(
                    padding: const EdgeInsets.only(left: 52),
                    child: Text(
                      message,
                      key: const Key('home-distance-status'),
                      style: TextStyle(
                        fontSize: distance == null ? 13 : 28,
                        height: 1.1,
                        color: distance == null ? null : colors.primary,
                        fontWeight: distance == null
                            ? FontWeight.w500
                            : FontWeight.w900,
                      ),
                    ),
                  ),
                  if (distance != null) ...[
                    const SizedBox(height: 12),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 10,
                      ),
                      decoration: BoxDecoration(
                        color: colors.primaryContainer.withValues(alpha: .45),
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: const Text(
                        "That's okay, distance just makes our story more special. ❤",
                        textAlign: TextAlign.center,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          );
        },
      );

  OurlyHomeDistanceStatus _status(
    Map<String, Map<String, dynamic>> locations,
    bool hasError,
  ) {
    if (hasError) {
      return const OurlyHomeDistanceStatus('Location unavailable');
    }
    switch (_sharingState) {
      case OurlyLocationSharingState.checking:
      case OurlyLocationSharingState.starting:
        return const OurlyHomeDistanceStatus('Updating location…');
      case OurlyLocationSharingState.permissionRequired:
      case OurlyLocationSharingState.permissionBlocked:
        return const OurlyHomeDistanceStatus(
          'Enable location to see your distance',
        );
      case OurlyLocationSharingState.backgroundPermissionRequired:
        return const OurlyHomeDistanceStatus(
          'Allow location all the time for 24/7 sharing',
        );
      case OurlyLocationSharingState.consentRequired:
        return const OurlyHomeDistanceStatus(
          'Share location to see your distance',
        );
      case OurlyLocationSharingState.unavailable:
        return const OurlyHomeDistanceStatus('Location unavailable');
      case OurlyLocationSharingState.sharing:
        final now = DateTime.now();
        final mine = locations[widget.uid];
        final partner = widget.partnerUid == null
            ? null
            : locations[widget.partnerUid!];
        if (mine == null || OurlyLocationFix.fromData(mine, now) == null) {
          return const OurlyHomeDistanceStatus('Updating location…');
        }
        if (partner == null || partner['sharingEnabled'] != true) {
          return const OurlyHomeDistanceStatus(
            "Waiting for partner's location",
          );
        }
        if (OurlyLocationFix.fromData(partner, now) == null) {
          return const OurlyHomeDistanceStatus('Updating location…');
        }
        return OurlyHomeDistanceStatus.fromLocations(
          locations: locations,
          uid: widget.uid,
          partnerUid: widget.partnerUid,
          now: now,
        );
    }
  }

  (String, VoidCallback)? _action() {
    final sharing = _sharing;
    final share =
        widget.onShare ??
        (sharing == null ? null : () => unawaited(sharing.share()));
    final stop =
        widget.onStop ??
        (sharing == null ? null : () => unawaited(sharing.stop()));
    final settings =
        widget.onOpenSettings ??
        (sharing == null ? null : () => unawaited(_explainBackgroundAccess()));
    return switch (_sharingState) {
      OurlyLocationSharingState.permissionRequired when share != null => (
        'Start Sharing',
        () => unawaited(_explainBeforeSharing(share)),
      ),
      OurlyLocationSharingState.permissionBlocked when settings != null => (
        'Settings',
        settings,
      ),
      OurlyLocationSharingState.backgroundPermissionRequired
          when settings != null =>
        ('Allow 24/7', settings),
      OurlyLocationSharingState.consentRequired ||
      OurlyLocationSharingState.unavailable when share != null => (
        'Start Sharing',
        () => unawaited(_explainBeforeSharing(share)),
      ),
      OurlyLocationSharingState.sharing when stop != null => (
        'Stop Sharing',
        stop,
      ),
      _ => null,
    };
  }

  Future<void> _explainBackgroundAccess() async {
    final sharing = _sharing;
    if (sharing == null || !mounted) return;
    final proceed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Allow 24/7 location sharing?'),
        content: const Text(
          'Ourly needs “Allow all the time” location access to keep your '
          'partner distance current while the app is minimized or your screen '
          'is locked. Android will always show an ongoing notification while '
          'sharing. You can stop at any time.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Not now'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Open settings'),
          ),
        ],
      ),
    );
    if (proceed == true) await sharing.openSettings();
  }

  Future<void> _explainBeforeSharing(VoidCallback share) async {
    if (!mounted) return;
    final proceed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Start live location sharing?'),
        content: const Text(
          'Ourly will request precise location and, on Android, “Allow all '
          'the time” access so sharing can continue in the background. A '
          'persistent notification is shown while sharing. You can stop at '
          'any time. Force-stop or revoked permission stops updates.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Not now'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Continue'),
          ),
        ],
      ),
    );
    if (proceed == true) share();
  }
}
