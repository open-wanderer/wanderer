import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wanderer/services/asset_photo_client.dart';
import 'package:wanderer/services/photo_mutation_service.dart';

void main() {
  test(
    'the copy sweep checks the live session again inside the lock',
    () async {
      final docs = Directory.systemTemp.createTempSync('scope-switch-sweep-');
      addTearDown(() => docs.deleteSync(recursive: true));
      final picked = File('${docs.path}/pick.jpg')..writeAsBytesSync([1, 2, 3]);
      final client = Dio(BaseOptions(baseUrl: 'https://a.example/api/v1'));
      addTearDown(client.close);
      const actor = 'actor0000000001';
      const target = PhotoTarget.trail('trail0000000001');
      var epoch = 1;
      var account = 'account-a';
      var pause = false;
      var opened = 0;
      final inside = Completer<void>(), release = Completer<void>();
      final service = PhotoMutationService(
        api: client,
        canSend: (_, _) => false,
        sessionEpoch: () => epoch,
        currentAccountId: () => account,
        documentsDirectory: () async {
          if (pause && ++opened == 2) {
            inside.complete();
            await release.future;
          }
          return docs;
        },
      );
      final job = await service.apply(
        target: target,
        actorId: actor,
        newPhotos: [picked.path],
      );
      final liveCopy = File(job.pendingPaths.single);
      final reservedPart = File('${liveCopy.path}.part')..writeAsBytesSync([4]);
      final orphan = File('${liveCopy.parent.path}/orphan.jpg.part')
        ..writeAsBytesSync([5]);
      pause = true;
      final sweep = service.sweepOrphanCopies(actor);
      await inside.future;
      account = 'account-b';
      epoch++;
      release.complete();
      await sweep;
      expect(orphan.existsSync(), isTrue);
      expect(liveCopy.readAsBytesSync(), [1, 2, 3]);
      expect(reservedPart.readAsBytesSync(), [4]);

      account = 'account-a';
      epoch++;
      pause = false;
      await service.sweepOrphanCopies(actor);
      expect(orphan.existsSync(), isFalse);
      expect(reservedPart.readAsBytesSync(), [4]);
    },
  );
}
