part of 'trail_photo_rehydration_test.dart';

void _captureReviewTests(
  Store Function() store,
  Directory Function() directory,
) {
  testWidgets(
    'Task 3 review UX-01: add then remove a transient pending waypoint pick and save only privacy',
    (tester) async {
      final h = await _CaptureEditorTest.start(
        tester,
        store(),
        directory(),
        withRidge: true,
        ridgePhoto: true,
      );
      try {
        h.peer.failRidge = true;
        await tester.runAsync(h.sync.drainIfOnline);
        final ridge = h.row.waypoints.last;
        final storedPick = resolveStoredPhotoPath(ridge.localPhotos.single);
        await h.editor.open();
        await h.appendPointPhoto('Ridge');
        await h.removeLastPointPhoto('Ridge');
        final draft = h.cards.last.waypoint;
        expect(draft.localKey, _ridgeKey);
        expect(draft.localPhotos, [storedPick]);
        expect(draft.removedPendingPhotos, [h.editor.c.path]);
        h.editor.form.fields['public']!.didChange(false);
        await h.editor.save(ToastType.success);
        expect(h.peer.edits.single.fields['public'], 'false');
        expect(h.row.public, isFalse);
        expect(h.row.waypoints.last.obxId, ridge.obxId);
        expect(File(storedPick).readAsBytesSync(), _png);
        expect(h.peer.childWrites, ['PUT Scenic bend', 'PUT Ridge']);
        expect(h.peer.uploads, isEmpty);
        // Removing the real, managed capture source still refuses all of Save.
        await h.removeLastPointPhoto('Ridge');
        h.editor.form.fields['name']!.didChange('Still unsaved');
        await h.editor.save(ToastType.error, clean: false);
        expect(
          h.editor.lastToast?.text,
          contains('Discard these unsaved edits'),
        );
        expect(h.peer.edits, hasLength(1));
        expect(h.row.name, 'Recorded route');
        expect(File(storedPick).readAsBytesSync(), _png);
      } finally {
        await h.close();
      }
    },
  );

  testWidgets(
    'Task 3 review T3-01: pre-stamp append does not recompute a retained waypoint’s null distance',
    (tester) async {
      final h = await _CaptureEditorTest.start(
        tester,
        store(),
        directory(),
        scenicDistance: null,
      );
      final create = h.peer.createGate = _HeldResponse();
      try {
        await h.editor.open();
        await h.duringDrain(create, () async {
          await h.appendPointPhoto('Scenic bend');
          await h.editor.save(ToastType.success);
          expect(h.row.waypoints.single.distanceFromStart, isNull);
          expect(h.peer.edits, isEmpty);
        });
        expect(h.peer.childWrites, ['PUT Scenic bend']);
        expect(h.peer.children[_scenicId]?['distance_from_start'], isNull);
        expect(h.peer.uploads.single.target, _scenicId);
      } finally {
        await h.close();
      }
    },
  );

  testWidgets(
    'Task 3 review UX-05: Save waits for the photo-to-waypoint picker and EXIF feedback',
    (tester) async {
      final h = await _CaptureEditorTest.start(
        tester,
        store(),
        directory(),
        draft: true,
      );
      final pick = Completer<List<XFile>>();
      try {
        h.peer.offline = true;
        await h.editor.open();
        final l10n = AppLocalizations.of(tester.element(h.editor.saveButton))!;
        final fromPhotos = find.text(l10n.from_photos);
        await tester.ensureVisible(fromPhotos);
        await h.editor.frames();
        h.editor._images.picks = pick.future;
        await tester.tap(fromPhotos);
        await h.editor.frames();
        final save = find.ancestor(
          of: h.editor.saveButton,
          matching: find.byType(IconButton),
        );
        final disabled = tester.widget<IconButton>(save).onPressed == null;
        await tester.tap(h.editor.saveButton);
        pick.complete([XFile(h.editor.c.path)]); // real file, no GPS EXIF
        await tester.runAsync(
          () => h.editor._until(
            () => h.editor.lastToast?.text == l10n.photos_skipped_no_gps(1),
            'finish EXIF processing',
          ),
        );
        expect(disabled, isTrue);
        expect(find.byTooltip(l10n.save), findsOneWidget);
        expect(h.row.syncState, TrailSyncState.draft);
        expect(h.peer.create, isEmpty);
        expect(tester.widget<IconButton>(save).onPressed, isNotNull);
      } finally {
        if (!pick.isCompleted) pick.complete([]);
        await tester.pump(const Duration(seconds: 5)); // EXIF feedback toast
        await h.close();
      }
    },
  );

  testWidgets(
    'Task 3 review UX-02: show only the editor’s confirmed new Asset beside a queued local pick',
    (tester) async {
      final h = await _CaptureEditorTest.start(
        tester,
        store(),
        directory(),
        withRoutePhoto: true,
        withRidge: true,
      );
      try {
        h.peer.failRoutePhotos = true;
        h.peer.failRidge = true;
        await tester.runAsync(h.sync.drainIfOnline);
        final old = resolveStoredPhotoPath(h.row.localPhotos.single);
        await h.editor.open();
        await h.editor.pick([h.editor.c]);
        h.peer.failRoutePhotos = false;
        await h.editor.save(ToastType.success);
        expect(h.peer.uploads.map((part) => part.name), ['B.png', 'C.png']);
        expect(h.editor.tiles, unorderedEquals([old, _b]));
        expect(resolveStoredPhotoPath(h.row.localPhotos.single), old);
        expect(File(old).readAsBytesSync(), _png);
        expect(h.peer.photos[_routeId]?.map(photoAssetId), [_a, _b]);
        await h.editor.remove(_b);
        await h.editor.save(ToastType.success);
        expect(h.peer.photoDeletes, [_b]);
        expect(h.peer.photos[_routeId]?.map(photoAssetId), [_a]);
        expect(h.editor.tiles, [old]);
      } finally {
        await h.close();
      }
    },
  );

  testWidgets(
    'Task 3 review UX-03: a live capture’s queued photo removal gets truthful refusal',
    (tester) async {
      final h = await _CaptureEditorTest.start(
        tester,
        store(),
        directory(),
        withRoutePhoto: true,
      );
      try {
        h.peer.failRoutePhotos = true;
        await tester.runAsync(h.sync.drainIfOnline);
        final old = resolveStoredPhotoPath(h.row.localPhotos.single);
        await h.editor.open();
        await h.editor.remove(old);
        await h.editor.save(ToastType.error, clean: false);
        expect(h.editor.lastToast?.text, contains('Queued photo changes'));
        expect(h.editor.lastToast?.text, isNot(contains('upload it')));
        expect(h.peer.edits, isEmpty);
        expect(File(old).readAsBytesSync(), _png);
      } finally {
        await h.close();
      }
    },
  );

  testWidgets(
    'Task 3 review FUNC T3-02: a prior editor copy delivered by background is not a missing new pick',
    (tester) async {
      var now = DateTime.utc(2026);
      final h = await _CaptureEditorTest.start(
        tester,
        store(),
        directory(),
        withRidge: true,
        photoClock: () => now,
      );
      try {
        h.peer.failRidge = true;
        await tester.runAsync(h.sync.drainIfOnline);
        await h.editor.open();
        final editor = h.editor.state;
        h.peer.failRoutePhotos = true;
        await h.editor.pick([h.editor.b]);
        await h.editor.save(ToastType.warning);
        final managed = (await h.editor.pending()).single;
        expect(managed, isNot(h.editor.b.path));
        expect(h.editor.tiles, [managed]);
        expect(File(managed).readAsBytesSync(), _png);

        h.peer.failRoutePhotos = false;
        now = now.add(const Duration(minutes: 5));
        await tester.runAsync(
          () => h.editor.journal.drain(_actor, sweep: false),
        );
        expect(File(managed).existsSync(), isFalse);
        expect(h.peer.uploads.map((p) => p.name), ['B.png']);
        expect(h.peer.photos[_routeId]?.map(photoAssetId), [_a]);
        expect(h.editor.tiles, [managed]);
        h.editor.form.fields['name']!.didChange(
          'Rename after background delivery',
        );
        await h.editor.save(ToastType.success);
        expect(h.editor.state, same(editor));
        expect(
          h.peer.edits.last.fields['name'],
          'Rename after background delivery',
        );
        expect(h.peer.uploads, hasLength(1));
        expect(h.editor.tiles, [_a]);
        expect(h.row.localPhotos, isEmpty);

        await h.editor.pick([h.editor.b]);
        h.editor.b.deleteSync(); // same basename, not the managed receipt
        h.editor.form.fields['name']!.didChange('Still missing');
        await h.editor.save(ToastType.error, clean: false);
        expect(h.editor.lastToast?.text, contains('selected photo'));
        expect(h.peer.edits, hasLength(2));
        expect(h.peer.uploads, hasLength(1));
      } finally {
        await h.close();
      }
    },
  );

  testWidgets(
    'Task 3 review FUNC T3-02: an undelivered managed path is still a missing photo',
    (tester) async {
      final h = await _CaptureEditorTest.start(
        tester,
        store(),
        directory(),
        withRidge: true,
      );
      try {
        h.peer.failRidge = true;
        await tester.runAsync(h.sync.drainIfOnline);
        await h.editor.open();
        h.peer.failRoutePhotos = true;
        await h.editor.pick([h.editor.b]);
        await h.editor.save(ToastType.warning);
        final managed = (await h.editor.pending()).single;
        File(managed).deleteSync();
        h.editor.form.fields['name']!.didChange(
          'Not accepted without a receipt',
        );
        await h.editor.save(ToastType.error, clean: false);
        expect(h.editor.lastToast?.text, contains('selected photo'));
        expect(h.peer.edits, hasLength(1));
        expect(h.peer.uploads, isEmpty);
        expect(h.row.name, 'Recorded route');
      } finally {
        await h.close();
      }
    },
  );

  for (final german in [false, true]) {
    testWidgets(
      'Task 3 review UX-07: after failed child DELETE the editor directs to the web before another Save${german ? ' (DE)' : ''}',
      (tester) async {
        final h = await _CaptureEditorTest.start(
          tester,
          store(),
          directory(),
          withRidge: true,
          locale: german ? const Locale('de') : const Locale('en'),
        );
        try {
          h.peer.failRidge = true;
          await tester.runAsync(h.sync.drainIfOnline);
          await h.editor.open();
          await h.removePoint('Scenic bend');
          h.editor.form.fields['name']!.didChange('New server name');
          h.peer.failChildDelete = true;
          await h.editor.save(ToastType.warning);
          final partial = h.editor.lastToast?.text;
          h.editor.form.fields['name']!.didChange('Do not POST again');
          await h.editor.save(ToastType.error, clean: false);
          expect(partial, contains(german ? 'Web-App' : 'web app'));
          expect(h.peer.edits, hasLength(1));
          expect(h.peer.childWrites, [
            'PUT Scenic bend',
            'PUT Ridge',
            'DELETE $_scenicId',
          ]);
          expect(h.peer.children.keys, [_scenicId]);
          expect(h.row.waypoints.first.id, _scenicId);
          expect(
            h.editor.lastToast?.text,
            german
                ? allOf(
                    contains(
                      'In diesem Editor kannst du nichts mehr speichern.',
                    ),
                    contains(
                      'Schließe ihn und prüfe die Route und ihre Wegpunkte',
                    ),
                    contains(
                      'in der Weboberfläche deines Servers, bevor du die Route erneut öffnest',
                    ),
                  )
                : allOf(
                    contains('No further saves are possible in this editor.'),
                    contains('Close it and check the route and waypoints'),
                    contains(
                      'in the server’s web interface before reopening the route',
                    ),
                  ),
          );
          if (german) {
            await tester.tap(find.byType(BackButtonIcon));
            await h.editor.frames();
            expect(
              find.text('Ungespeicherte Änderungen verwerfen?'),
              findsOneWidget,
            );
          }
        } finally {
          await h.close();
        }
      },
    );
  }

  testWidgets(
    'Task 3 review DI-T3-01: a post-acceptance copy failure cannot revert the next GPX save',
    (tester) async {
      const tag = Tag(id: 'tag000000000001', name: 'Forest');
      final h = await _CaptureEditorTest.start(
        tester,
        store(),
        directory(),
        withRidge: true,
        ridgePhoto: true,
        tags: [tag],
      );
      try {
        h.peer.failRidge = true;
        await tester.runAsync(h.sync.drainIfOnline);
        final ridge = h.row.waypoints.last;
        final pending = resolveStoredPhotoPath(ridge.localPhotos.single);
        await h.editor.open();
        await h.changeTrack();
        await h.editor.pick([h.editor.c]);
        h.editor.form.fields['name']!.didChange('Accepted before copy');
        h.editor.form.fields['public']!.didChange(false);
        h.peer.editStats = {
          'distance': 4321.0,
          'elevation_gain': 62.0,
          'elevation_loss': 19.0,
          'duration': 654.0,
          'moving_duration': null,
        };
        final post = h.peer.editGate = _HeldResponse();
        Trail? atPhotoAdmission;
        await h.editor.save(
          null,
          clean: false,
          during: () async {
            try {
              await h.editor._until(
                () => post.arrived.isCompleted,
                'metadata POST accepted by peer',
              );
              h.editor.c.deleteSync();
              h.editor._paths.beforeDocuments = () async {
                h.editor._paths.beforeDocuments = null;
                atPhotoAdmission = h.row.toModel();
              };
            } finally {
              post.finish();
            }
          },
        );
        final firstOutcome = h.editor.lastToast;
        final accepted = h.peer.edits.single.gpx!;
        final ownedAfterFailure = h.row.toModel();
        final childAfterFailure = h.row.waypoints.last;
        expect(accepted, contains('47.1'));
        expect(h.peer.route['name'], 'Accepted before copy');
        expect(h.peer.uploads, isEmpty);
        expect(h.peer.childWrites, ['PUT Scenic bend', 'PUT Ridge']);
        h.peer.editGate = null;
        h.peer.editStats = null;
        h.editor._router.pop();
        await h.editor.frames();
        await h.editor.open();
        h.editor.form.fields['name']!.didChange('Rename after reopening');
        await h.editor.save(ToastType.success);
        expect(
          h.peer.edits.last.gpx,
          accepted,
          reason: 'the second POST must not revert the first',
        );
        expect(firstOutcome?.type, ToastType.warning);
        expect(firstOutcome?.text, contains('Route details saved'));
        expect(firstOutcome?.text, contains('couldn’t confirm'));
        expect(atPhotoAdmission?.expand?.gpxData, accepted);
        expect(atPhotoAdmission?.distance, 4321);
        expect(ownedAfterFailure.name, 'Accepted before copy');
        expect(ownedAfterFailure.public, isFalse);
        expect(ownedAfterFailure.expand?.tags, [tag]);
        expect(ownedAfterFailure.expand?.gpxData, accepted);
        expect(ownedAfterFailure.distance, 4321);
        expect(ownedAfterFailure.elevationGain, 62);
        expect(ownedAfterFailure.elevationLoss, 19);
        expect(ownedAfterFailure.duration, 654);
        expect(ownedAfterFailure.movingDuration, isNull);
        expect(ownedAfterFailure.maxLat, 47.1);
        expect(ownedAfterFailure.minLon, 8);
        expect(h.peer.edits.last.fields['distance'], '4321.0');
        expect(h.peer.edits.last.fields, isNot(contains('moving_duration')));
        expect(childAfterFailure.obxId, ridge.obxId);
        expect(childAfterFailure.id, ridge.id);
        expect(childAfterFailure.localPhotos, ridge.localPhotos);
        expect(File(pending).readAsBytesSync(), _png);
        expect(h.peer.childWrites, ['PUT Scenic bend', 'PUT Ridge']);
      } finally {
        await h.close();
      }
    },
  );

  testWidgets(
    'Task 3 review DI-T3-01: failed final journal cleanup preserves the mounted editor’s confirmed child',
    (tester) async {
      final h = await _CaptureEditorTest.start(
        tester,
        store(),
        directory(),
        withRidge: true,
      );
      var faults = 0;
      try {
        h.peer.failRidge = true;
        await tester.runAsync(h.sync.drainIfOnline);
        await h.editor.open();
        final originalEditor = h.editor.state;
        final l10n = AppLocalizations.of(tester.element(h.editor.saveButton))!;
        final create = find.text(l10n.create_waypoint);
        await tester.ensureVisible(create);
        await h.editor.frames();
        await tester.tap(create);
        await h.editor.frames();
        await tester.tap(find.text('Use new waypoint'));
        await h.editor.frames();
        await h.editor.pick([h.editor.b]);
        h.peer.beforeChildReply = (name) {
          if (name != 'New child' || faults > 0) return;
          h.editor._paths.beforeDocuments = () async {
            h.editor._paths.beforeDocuments = null;
            faults++;
            throw const FileSystemException(
              'test: cannot read the journal during final acknowledgement',
            );
          };
        };
        await h.editor.save(null, clean: null);
        final notice = h.editor.lastToast;
        expect(faults, 1);
        expect(h.peer.uploads, hasLength(1));
        expect(
          h.peer.children.values.where((p) => p['name'] == 'New child'),
          hasLength(1),
        );
        final childAfterAck = h.cards
            .singleWhere((card) => card.waypoint.name == 'New child')
            .waypoint;
        h.editor.form.fields['name']!.didChange('Second Save in this editor');
        await h.editor.save(ToastType.success);
        expect(h.editor.state, same(originalEditor));
        expect(h.peer.childWrites, [
          'PUT Scenic bend',
          'PUT Ridge',
          'PUT New child',
        ]);
        expect(h.peer.uploads, hasLength(1));
        expect(childAfterAck.id, _ridgeId);
        expect(notice?.type, ToastType.warning);
        expect(notice?.text, contains('photo cleanup'));
        expect(h.row.waypoints.map((child) => child.name), [
          'Scenic bend',
          'Ridge',
        ]);
      } finally {
        await h.close();
      }
    },
  );

  Future<void> expectQueuedRetryRuns(_CaptureEditorTest h) async {
    await h.tester.runAsync(() async {
      try {
        await h.editor._until(
          () => h.store.box<TrailEntity>().getAll().isEmpty,
          'leased Retry retires the exact row',
          timeout: const Duration(seconds: 3),
        );
      } on TimeoutException {
        // Keep the assertion on actual wire writes, not on a waiter API.
      }
    });
    expect(h.peer.childWrites, ['PUT Scenic bend', 'PUT Ridge', 'PUT Ridge']);
    expect(h.peer.create, hasLength(1));
    expect(h.store.box<TrailEntity>().getAll(), isEmpty);
  }

  testWidgets(
    'Task 3 review T3-02: explicit Retry survives a dismissed editor’s held POST',
    (tester) async {
      final h = await _CaptureEditorTest.start(
        tester,
        store(),
        directory(),
        withRidge: true,
      );
      final post = h.peer.editGate = _HeldResponse();
      try {
        h.peer.failRidge = true;
        await tester.runAsync(h.sync.drainIfOnline);
        await h.editor.open();
        h.editor.form.fields['name']!.didChange(
          'Edited before returning to details',
        );
        final save = h.editor.saveButton;
        await tester.runAsync(() async {
          await tester.tap(save);
          await h.editor._until(
            () => post.arrived.isCompleted,
            'editor POST held',
          );
          h.editor._router.pop();
          await h.editor.frames();
          h.peer.failRidge = false;
          // The detail Retry action's actual entry point, awaited to prove
          // the tap has returned while the editor still holds the lease.
          await h.sync.retry(_captureKey);
          await h.sync.retry(_captureKey);
          expect(h.peer.childWrites, ['PUT Scenic bend', 'PUT Ridge']);
          post.finish();
        });
        expect(find.byType(TrailCreateScreen), findsNothing);
        await expectQueuedRetryRuns(h);
        expect(h.peer.route['name'], 'Edited before returning to details');
      } finally {
        post.finish();
        await h.close();
      }
    },
  );

  testWidgets(
    'Task 3 review T3-02: a previously probed Retry parks when its capture becomes leased',
    (tester) async {
      final h = await _CaptureEditorTest.start(
        tester,
        store(),
        directory(),
        withRidge: true,
      );
      final post = h.peer.editGate = _HeldResponse();
      final health = _HeldResponse();
      try {
        h.peer.failRidge = true;
        await tester.runAsync(h.sync.drainIfOnline);
        await h.editor.open();
        h.peer.healthGate = health;
        var retryFinished = false;
        await tester.runAsync(() async {
          unawaited(
            h.sync.retry(_captureKey).whenComplete(() => retryFinished = true),
          );
          await h.editor._until(
            () => health.arrived.isCompleted,
            'manual Retry health held',
          );
        });
        h.editor.form.fields['name']!.didChange(
          'Lease while health is pending',
        );
        await h.editor.save(
          ToastType.success,
          during: () async {
            try {
              await h.editor._until(
                () => post.arrived.isCompleted,
                'editor POST held',
              );
              h.peer.failRidge = false;
              h.peer.healthGate = null;
              health.finish();
              await h.editor._until(
                () => retryFinished,
                'online manual pass completed while the lease is held',
                timeout: const Duration(seconds: 4),
              );
              expect(h.peer.childWrites, ['PUT Scenic bend', 'PUT Ridge']);
            } finally {
              post.finish();
            }
          },
        );
        await expectQueuedRetryRuns(h);
      } finally {
        health.finish();
        post.finish();
        await h.close();
      }
    },
  );

  testWidgets(
    'Task 3 review T3-02: a late-arriving old pass cannot replace the latest parked Retry',
    (tester) async {
      final h = await _CaptureEditorTest.start(
        tester,
        store(),
        directory(),
        withRidge: true,
      );
      final post = h.peer.editGate = _HeldResponse();
      final health = _HeldResponse();
      try {
        h.peer.failRidge = true;
        await tester.runAsync(h.sync.drainIfOnline);
        await h.editor.open();
        h.peer.healthGate = health;
        var oldFinished = false;
        await tester.runAsync(() async {
          unawaited(
            h.sync.retry(_captureKey).whenComplete(() => oldFinished = true),
          );
          await h.editor._until(
            () => health.arrived.isCompleted,
            'older Retry health held',
          );
        });
        h.editor.form.fields['name']!.didChange('Newer Retry during Save');
        await h.editor.save(
          ToastType.success,
          during: () async {
            try {
              await h.editor._until(
                () => post.arrived.isCompleted,
                'editor POST held',
              );
              // The older request can't be replayed with this newer stamp.
              h.store.box<WaypointEntity>().put(
                h.row.waypoints.first..id = 'waypoint0000009',
              );
              await h.sync.retry(_captureKey);
              h.peer.failRidge = false;
              h.peer.healthGate = null;
              health.finish();
              await h.editor._until(
                () => oldFinished,
                'older Retry reached lease',
              );
              expect(h.peer.childWrites, ['PUT Scenic bend', 'PUT Ridge']);
            } finally {
              post.finish();
            }
          },
        );
        await expectQueuedRetryRuns(h);
      } finally {
        post.finish();
        health.finish();
        await h.close();
      }
    },
  );

  for (final guard in [
    'sign-in epoch',
    'physical row',
    'waypoint stamp',
    'offline',
  ]) {
    testWidgets(
      'Task 3 review T3-02 guard: parked Retry cannot bypass a changed $guard',
      (tester) async {
        final h = await _CaptureEditorTest.start(
          tester,
          store(),
          directory(),
          withRidge: true,
        );
        final post = h.peer.editGate = _HeldResponse();
        final offlineHealth = _HeldResponse();
        try {
          h.peer.failRidge = true;
          await tester.runAsync(h.sync.drainIfOnline);
          final initialProbes = h.peer.healthRequests;
          final attempts = h.row.syncAttempts;
          final deadline = h.row.syncNextAttemptAt;
          await h.editor.open();
          h.editor.form.fields['name']!.didChange('Edited during Retry');
          final acceptsEdit = guard == 'waypoint stamp' || guard == 'offline';
          await h.editor.save(
            acceptsEdit ? ToastType.success : ToastType.error,
            clean: acceptsEdit,
            during: () async {
              try {
                await h.editor._until(
                  () => post.arrived.isCompleted,
                  'editor POST held',
                );
                await h.sync.retry(_captureKey);
                expect(
                  h.peer.healthRequests,
                  initialProbes,
                  reason: 'do not probe while parked',
                );
                h.peer.failRidge = false;
                switch (guard) {
                  case 'sign-in epoch':
                    h.editor._container
                        .read(apiProvider.notifier)
                        .renewSession();
                  case 'physical row':
                    final box = h.store.box<TrailEntity>();
                    final replacement = h.row;
                    box.remove(replacement.obxId);
                    box.put(replacement..obxId = 0);
                  case 'waypoint stamp':
                    h.store.box<WaypointEntity>().put(
                      h.row.waypoints.first..id = 'waypoint0000009',
                    );
                  case 'offline':
                    h.peer.offline = true;
                    h.peer.healthGate = offlineHealth;
                }
              } finally {
                post.finish();
              }
            },
          );
          await tester.runAsync(() async {
            if (guard == 'offline') {
              await h.editor._until(
                () => offlineHealth.arrived.isCompleted,
                'released Retry health',
              );
              offlineHealth.finish();
              await h.editor._until(
                () => !h.editor._container.read(onlineStatusProvider),
                'offline pass finished',
              );
              h.peer.offline = false;
            }
            // Allows even an erroneously scheduled renewed pass to run. An
            // ordinary drain must not inherit the bypass from an invalid tap.
            await h.sync.drainIfOnline();
          });
          expect(
            h.peer.healthRequests,
            initialProbes + (guard == 'offline' ? 1 : 0),
          );
          expect(h.peer.childWrites, ['PUT Scenic bend', 'PUT Ridge']);
          expect(h.row.syncAttempts, attempts);
          expect(h.row.syncNextAttemptAt, deadline);
          expect(
            h.row.name,
            acceptsEdit ? 'Edited during Retry' : 'Recorded route',
          );
        } finally {
          post.finish();
          offlineHealth.finish();
          await h.close();
        }
      },
    );
  }
}
