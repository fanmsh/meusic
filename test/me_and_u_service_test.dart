import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:meusic/data/innertube/json_read.dart';
import 'package:meusic/data/models/room_models.dart';
import 'package:meusic/data/models/track.dart';
import 'package:meusic/data/room/me_and_u_service.dart';

void main() {
  test('room handshake, safe queue descriptors, inbound echo suppression and drift', () async {
    final relay = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final accepted = Completer<WebSocket>();
    final wire = StreamController<JsonMap>();
    final listener = relay.listen((request) async {
      final socket = await WebSocketTransformer.upgrade(request);
      socket.listen((frame) {
        if (frame is String && !wire.isClosed) {
          wire.add(object(jsonDecode(frame)));
        }
      });
      accepted.complete(socket);
    });
    final userNow = DateTime.fromMillisecondsSinceEpoch(100000);
    final service = MeAndUService(
      relayUrl: Uri.parse('ws://127.0.0.1:${relay.port}/ws'),
      now: () => userNow,
    );
    final incoming = StreamIterator(wire.stream);
    addTearDown(() async {
      await service.dispose();
      await incoming.cancel();
      await wire.close();
      await listener.cancel();
      await relay.close(force: true);
    });

    Future<JsonMap> read() async {
      expect(
        await incoming.moveNext().timeout(const Duration(seconds: 3)),
        isTrue,
      );
      return incoming.current;
    }

    await service.create('Host');
    final target = await accepted.future;
    expect(await read(), {'type': 'create_room', 'username': 'Host'});
    final ready = service.states.firstWhere(
      (s) => s.syncStatus == RoomSyncStatus.synced,
    );
    target.add(
      jsonEncode({
        'type': 'room_created',
        'room_code': 'FIXTURE',
        'user_id': 'host',
        'session_token': 'fixture-token',
        'state': {
          'room_code': 'FIXTURE',
          'host_id': 'host',
          'users': [
            {'user_id': 'host', 'username': 'Host', 'is_connected': true},
          ],
          'queue': [],
        },
      }),
    );
    await ready.timeout(const Duration(seconds: 3));
    expect(service.isHost, isTrue);
    final catalog = Track(
      id: 'aTrackId001',
      title: 'Catalog',
      source: TrackSource.ytMusic,
      artworkUrl: 'https://fixture.googlevideo.com/private?signature=forbidden',
    );
    final local = Track(
      id: 'LOCAL:42',
      title: 'Local',
      source: TrackSource.local,
      localUri: 'content://media/external/audio/42',
    );
    await service.applyRemote(
      () async => service.publish(RoomPlaybackAction.pause),
    );
    service.publish(
      RoomPlaybackAction.changeTrack,
      current: catalog,
      queue: [catalog, local],
      playing: true,
    );
    final command = await read();
    expect(command['kind'], 'change_track');
    expect(array(command['queue']).map((row) => object(row)['id']), [
      'aTrackId001',
    ]);
    expect(jsonEncode(command), isNot(contains('signature')));
    expect(jsonEncode(command), isNot(contains('content://')));
    final snapshot = MeAndURoomState(
      roomId: 'FIXTURE',
      hostId: 'host',
      serverEpochMs: 99000,
      positionMs: 4000,
      playing: true,
    );
    expect(
      service.driftCorrection(
        const Duration(milliseconds: 4250),
        snapshot: snapshot,
      ),
      isNull,
    );
    expect(
      service.driftCorrection(
        const Duration(milliseconds: 4249),
        snapshot: snapshot,
      ),
      const Duration(seconds: 5),
    );
    expect(
      service.driftCorrection(
        Duration.zero,
        snapshot: snapshot,
        buffering: true,
      ),
      isNull,
    );
    await service.leave();
    expect(await read(), {'type': 'leave_room'});
  });

  test(
    'service without relayUrl stays unconfigured and does not connect',
    () async {
      var connectCalls = 0;
      final service = MeAndUService(
        connect: (_) {
          connectCalls++;
          throw StateError('connect should not be called');
        },
      );
      addTearDown(service.dispose);
      expect(service.hasRelayUrl, isFalse);
      await service.create('Host');
      expect(connectCalls, 0);
      expect(service.state.syncStatus, RoomSyncStatus.unavailable);
    },
  );
}
