/// Server identifiers are never SQLite row IDs. Use the synced member key
/// even on old deployments where the server foreign key used a number.
Future<int?> resolveCloudMemberId({
  required Object? syncUuid,
  required Object? cloudMemberId,
  required Future<String?> Function(Object) fetchMemberSyncUuid,
  required Future<int?> Function(String) findLocalBySyncUuid,
}) async {
  final suppliedKey = _uuid(syncUuid);
  if (suppliedKey != null) return findLocalBySyncUuid(suppliedKey);

  // An invalid supplied canonical ID must not make us guess another member.
  if (syncUuid != null && syncUuid != '') return null;
  final isLegacyNumber = cloudMemberId is int && cloudMemberId > 0;
  final remoteUuid = _uuid(cloudMemberId);
  if (!isLegacyNumber && remoteUuid == null) return null;
  final key = _uuid(await fetchMemberSyncUuid(remoteUuid ?? cloudMemberId!));
  if (key == null) return null;
  return findLocalBySyncUuid(key);
}

String? _uuid(Object? value) => value is String &&
        RegExp(r'^[0-9a-fA-F]{8}(-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}$')
            .hasMatch(value)
    ? value.toLowerCase()
    : null;
