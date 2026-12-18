import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/models/room_models.dart';
import '../data/room/me_and_u_service.dart';
import 'core_providers.dart';

final roomRelayUrlProvider = Provider<Uri?>((ref) {
  final raw = ref.watch(settingsProvider.select((s) => s.roomRelayUrl)).trim();
  if (raw.isEmpty) return null;
  final uri = Uri.tryParse(raw);
  if (uri == null ||
      !const {'ws', 'wss'}.contains(uri.scheme) ||
      uri.host.isEmpty) {
    return null;
  }
  return uri;
});
final meAndUServiceProvider = Provider<MeAndUService>((ref) {
  final service = MeAndUService(relayUrl: ref.watch(roomRelayUrlProvider));
  ref.onDispose(() => unawaited(service.dispose()));
  return service;
});
final roomStateProvider = StreamProvider<MeAndURoomState>(
  (ref) => ref.watch(meAndUServiceProvider).states,
);
final roomIsHostProvider = Provider<bool>((ref) {
  ref.watch(
    roomStateProvider.select(
      (state) => (state.value?.roomId, state.value?.hostId),
    ),
  );
  return ref.watch(meAndUServiceProvider).isHost;
});
final roomPendingJoinsProvider = StreamProvider<List<RoomParticipant>>(
  (ref) => ref.watch(meAndUServiceProvider).pendingJoins,
);
final roomJoinRequestsProvider = StreamProvider<RoomParticipant>(
  (ref) => ref.watch(meAndUServiceProvider).joinRequests,
);
