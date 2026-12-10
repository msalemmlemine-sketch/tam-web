import 'package:flutter_test/flutter_test.dart';
import 'package:tam_mobile/services/cloud_member_identity.dart';

void main() {
  const remote = 'f1cc4ce3-4e18-480e-a752-715b3ca4ca09';
  const stable = 'f3d2b2ee-7f07-4647-b726-822380e4088c';
  test('the UUID from Auth is not cast to a local row number', () async {
    final actual = await resolveCloudMemberId(
      syncUuid: stable,
      cloudMemberId: remote,
      fetchMemberSyncUuid: (_) async => throw StateError('unexpected lookup'),
      findLocalBySyncUuid: (key) async => key == stable ? 42 : null,
    );
    expect(actual, 42);
  });

  test('missing stable link uses scoped lookup, never a coincidental local ID',
      () async {
    for (final ref in [remote, 17]) {
      final actual = await resolveCloudMemberId(
        syncUuid: null,
        cloudMemberId: ref,
        fetchMemberSyncUuid: (argument) async {
          expect(argument, ref);
          return stable;
        },
        findLocalBySyncUuid: (_) async => null,
      );
      expect(actual, isNull);
    }
  });

  test('the same cloud account resolves after the first browser pull',
      () async {
    final local = <String, int>{};
    Future<int?> resolve() => resolveCloudMemberId(
          syncUuid: null,
          cloudMemberId: remote,
          fetchMemberSyncUuid: (_) async => stable,
          findLocalBySyncUuid: (key) async => local[key],
        );
    expect(await resolve(), isNull);
    local[stable] = 52;
    expect(await resolve(), 52);
  });
}
