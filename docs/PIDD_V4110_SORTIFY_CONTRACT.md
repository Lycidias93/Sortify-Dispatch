

<!-- SORTIFY_PIDD_V4110_CONTRACT_SPEC_20260525_START -->
# Sortify Dispatch vNext – PIDD v4.11 Contract

Date: `2026-05-25`

## Source of truth

Pixel Drop Dispatcher writes release markers under:

```text
/data/adb/pixel-drop-dispatch/integration/sortify-release/<sha256>.env
```

Sortify Dispatch only treats a protected dispatcher artifact as releasable when the marker is final and self-consistent:

```text
released=yes
authority=dispatcher
sha256=<local file sha256>
size=<local file size>
policy=v4115
pending_targets=''
```

## Hold cases

Sortify must hold protected artifacts in Download when:

- marker is missing
- marker has `released=no`
- marker has non-empty `pending_targets`
- marker policy is not `v4115`
- marker authority is not `dispatcher`
- marker SHA or size does not match the local artifact
- dispatcher integration is `on` but PIDD runtime/marker dir is unhealthy

## Compatibility

Older markers (`v4112`, `v4114`) are evidence only. They do not release artifacts through the final `v4115` gate.

`SORTIFY_DISPATCHER_INTEGRATION=off` preserves standalone Sortify behavior for users without PIDD.

## M1 marker v2 candidate (source only)

The old digest-only contract cannot distinguish files with identical bytes and different target prefixes. The paired SSH Drop Dispatcher vNext source uses a separate sortify-release-v2 directory, retaining policy=v4115. Key: SHA-256 of LF-terminated lines SDD_SORTIFY_RELEASE_V2, exact requested basename, lowercase content SHA-256, sorted unique explicit target-prefix CSV. The canonical record includes exact requested and remote filenames, digest, size, targets, done_targets, empty pending_targets, terminal identity outcome, and remote_sha_verified=yes. A valid alias uses only a parenthesized positive download suffix and the same exact target set. The consumer never evaluates marker content as shell code. Exact byte validation rejects duplicate fields, partial evidence, unexpected fields, wrong size/policy/digest/route, non-private v2 directory, unsafe marker mode and symlinks.

Before v2 activation, the legacy reader additionally requires a unique exact filename and matching normalized targets/done_targets, with an explicit empty pending_targets field. A same-SHA grant for a different file or target is not accepted. Legacy non-explicit routes without independently verifiable target prefixes are held. Once the separate private v2 directory exists, invalid or missing v2 data never falls back to legacy. The legacy directory remains for compatibility and diagnostics, and marker_or_age remains a separate explicit opt-in. The new reader does not mint or rewrite grants.

Deployment is coordinated with the dispatcher candidate: stop old writers/readers, back up historical state and markers, verify the matched pair, archive legacy grants out of old-consumer reach, then activate the private v2 directory. Old readers do not understand v2 and must not coexist with the new active writer. Rollback requires a coordinated stop and verified restoration, preserving v2 evidence and preventing unsafe legacy grants from becoming active. No stable release or device installation is implied by these source changes. The independent fixture exercises the actual marker-status CLI and real sorting using synthetic local files; Android capability and paired migration/rollback acceptance remain open.


<!-- SORTIFY_PIDD_V4110_CONTRACT_SPEC_20260525_END -->
