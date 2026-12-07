#!/usr/bin/env bash
set -euo pipefail

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
CORE="$ROOT/.webui-core"
CORE_COMMIT=3f49704701d8ab665139cf3551aa9197610cbaaa
CORE_VERSION=0.7.1
MODE=${1:-all}

required=(
  module/module.prop
  module/bin/module-control
  module/bin/module-control-base
  module/bin/sortify-domain
  module/service.sh
  module/customize.sh
  module/uninstall.sh
  module/config/sortify.conf.default
  tools/package-vnext.py
  tools/test-protected-retention.sh
  tools/test-notifications-remote-retention.sh
)
for path in "${required[@]}"; do
  [[ -s "$ROOT/$path" ]] || { echo "missing=$path"; exit 1; }
done

sh -n "$ROOT/module/bin/module-control"
sh -n "$ROOT/module/bin/module-control-base"
sh -n "$ROOT/module/bin/sortify-domain"
sh -n "$ROOT/module/service.sh"
sh -n "$ROOT/module/customize.sh"
sh -n "$ROOT/module/uninstall.sh"
python3 -m py_compile "$ROOT/tools/package-vnext.py"

# Keep the next-release WebUI gates mechanically wired into both the packaging
# entrypoint and the permanent PR verifier. A workflow-only release change must
# still execute the same deterministic build, static route audit and real
# loopback HTTP integration test before it can be accepted.
grep -Fq 'python3 "$CORE/scripts/webui-release-audit.py"' "$ROOT/tools/build-release.sh"
grep -Fq 'bash "$CORE/scripts/integration-test.sh"' "$ROOT/tools/build-release.sh"
grep -Fq -- "- '.github/workflows/**'" "$ROOT/.github/workflows/vnext-source-verify.yml"
grep -Fq 'run: bash ./tools/build-release.sh' "$ROOT/.github/workflows/vnext-source-verify.yml"
echo 'release_webui_audit_wiring=PASS'
grep -Fq 'cp -a "$CORE/module/lib" "$STAGE/lib"' "$ROOT/tools/build-release.sh"
grep -Fq 'diff -qr "$STAGE/lib" "$CORE/module/lib" >/dev/null' "$ROOT/tools/build-release.sh"
echo 'webui_core_library_packaging=PASS'

# Android/Toybox compatibility: request parsing must use portable POSIX BRE and
# must not rely on GNU sed's \| alternation extension.
json_bool_line=$(grep -F 'json_bool()' "$ROOT/module/bin/module-control-base")
grep -Fq '\([a-z][a-z]*\)' <<< "$json_bool_line"
if grep -Fq '\|' <<< "$json_bool_line"; then
  echo 'toybox_json_bool_portability=FAIL'
  exit 1
fi
echo 'toybox_json_bool_portability=PASS'

if grep -Fq '4.7.1-webui-cleanup-hotfix' "$ROOT/module/bin/sortify-domain"; then
  echo 'domain_runtime_version_binding=FAIL'
  exit 1
fi
grep -Fq 'MODULE_VERSION="$(sed -n '"'"'s/^version=//p'"'"' "$MODULE_DIR/module.prop" 2>/dev/null | head -n 1)"' "$ROOT/module/bin/sortify-domain"
echo 'domain_runtime_version_binding=PASS'

grep -Fxq 'SORTIFY_DISPATCHER_REQUIRED_POLICY=v4115' "$ROOT/module/config/sortify.conf.default"
grep -Fq 'SORTIFY_PREVIEW_MAX_FILES=50' "$ROOT/module/config/sortify.conf.default"
grep -Fq 'SORTIFY_PROTECTED_RETENTION_DAYS=30' "$ROOT/module/config/sortify.conf.default"
grep -Fq 'SORTIFY_REMOTE_PROTECTED_RELEASE_MODE=marker_only' "$ROOT/module/config/sortify.conf.default"
grep -Fq 'SORTIFY_REMOTE_PROTECTED_RETENTION_DAYS=14' "$ROOT/module/config/sortify.conf.default"
grep -Fq 'SORTIFY_NTFY_MODE=all' "$ROOT/module/config/sortify.conf.default"
grep -Fq 'SORTIFY_DISPATCHER_REQUIRED_POLICY=v4115' "$ROOT/module/bin/module-control-base"
grep -Fq 'sh "$CONTROL_BASE" config-get' "$ROOT/module/customize.sh"
grep -Fq 'set_perm "$MODPATH/bin/webui-server-arm64" 0 0 0755' "$ROOT/module/customize.sh"

if [[ -d "$CORE/.git" || -f "$CORE/.git" ]]; then
  [[ "$(git -C "$CORE" rev-parse HEAD)" == "$CORE_COMMIT" ]]
  [[ "$(tr -d '\r\n' < "$CORE/CORE_VERSION")" == "$CORE_VERSION" ]]
  python3 "$CORE/scripts/webui-release-audit.py"
fi

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
mkdir -p "$TMP/runtime/requests" "$TMP/legacy"
ENV=(MODULE_DIR="$ROOT/module" MODULE_STATE_DIR="$TMP/state" WEBUI_RUNTIME_DIR="$TMP/runtime" SORTIFY_LEGACY_MIRROR="$TMP/legacy/sortify.conf")
env "${ENV[@]}" sh "$ROOT/module/bin/module-control" capabilities > "$TMP/capabilities.json"
env "${ENV[@]}" sh "$ROOT/module/bin/module-control" capabilities-v04 > "$TMP/capabilities-v04.json"
env "${ENV[@]}" sh "$ROOT/module/bin/module-control" config-get > "$TMP/config.json"
env "${ENV[@]}" sh "$ROOT/module/bin/module-control" status > "$TMP/status.json"
python3 -m json.tool "$TMP/capabilities.json" >/dev/null
python3 -m json.tool "$TMP/capabilities-v04.json" >/dev/null
python3 -m json.tool "$TMP/config.json" >/dev/null
python3 -m json.tool "$TMP/status.json" >/dev/null
python3 - "$TMP/capabilities.json" "$TMP/capabilities-v04.json" "$TMP/config.json" "$TMP/status.json" <<'PY'
import json,sys
caps=json.load(open(sys.argv[1])); v04=json.load(open(sys.argv[2])); cfg=json.load(open(sys.argv[3])); status=json.load(open(sys.argv[4]))
assert caps['schema']=='root-module-webui.capabilities.v1'
assert caps['module']['id']=='sortify'
assert any(x['key']=='preview_max_files' for x in caps['config_fields'])
assert any(x['key']=='protected_retention_days' for x in caps['config_fields'])
assert caps['features']['notifications'] is True
assert caps['notifications']['provider']=='ntfy'
assert any(x['key']=='remote_protected_release_mode' for x in caps['config_fields'])
assert any(x['key']=='remote_protected_retention_days' for x in caps['config_fields'])
assert any(x['key']=='ntfy_mode' for x in caps['config_fields'])
assert v04['schema']=='root-module-webui.extensions.v2'
assert any(x['name']=='cleanup-review-apply' for x in v04['jobs'])
assert cfg['preview_max_files']==50
assert cfg['protected_retention_days']==30
assert cfg['remote_protected_release_mode']=='marker_only'
assert cfg['remote_protected_retention_days']==14
assert cfg['ntfy_mode']=='all'
assert status['safety']['sdd_policy_v4115'] is True
PY
cmp -s "$TMP/state/sortify.conf" "$TMP/legacy/sortify.conf"

# Default config has no custom park prefix. Contract smoke must treat that
# intentional default as not-configured instead of fabricating heimnetz__.
env "${ENV[@]}" sh "$ROOT/module/bin/sortify-domain" --contract-smoke > "$TMP/contract-smoke-default.log"
grep -Fq 'custom_prefix_configured=SKIP reason=not_configured' "$TMP/contract-smoke-default.log"
grep -Fq 'RESULT: SORTIFY_DISPATCH_CONTRACT_SMOKE_PASS rc=0' "$TMP/contract-smoke-default.log"
echo 'contract_smoke_empty_custom_prefix=PASS'

# Representative stable/legacy config: preserve existing values while adding
# every vNext-owned field during normalization.
mkdir -p "$TMP/legacy-migration-state" "$TMP/legacy-migration-runtime" "$TMP/legacy-migration-mirror"
cat > "$TMP/legacy-migration-state/sortify.conf" <<'EOF'
INTERVAL=600
GUARD_LOG=1
SORTIFY_NORMAL_SORT=1
SORTIFY_SORT_MODE=manual
SORTIFY_HOLD_PROTECTED=1
SORTIFY_DISPATCHER_INTEGRATION=auto
SORTIFY_CUSTOM_PARK_PREFIXES=heimnetz__
SORTIFY_GUARD_MAX_FILES=450
SORTIFY_GUARD_STATUS_TIMEOUT=10
SORTIFY_DUPLICATE_MODE=filename
SORTIFY_LOG_MAX_KB=2048
SORTIFY_GUARD_TEMP_CLEAN_ON_SORT=1
EOF
LEGACY_ENV=(MODULE_DIR="$ROOT/module" MODULE_STATE_DIR="$TMP/legacy-migration-state" WEBUI_RUNTIME_DIR="$TMP/legacy-migration-runtime" SORTIFY_LEGACY_MIRROR="$TMP/legacy-migration-mirror/sortify.conf")
env "${LEGACY_ENV[@]}" sh "$ROOT/module/bin/module-control" config-get > "$TMP/legacy-migration.json"
grep -Fxq 'INTERVAL=600' "$TMP/legacy-migration-state/sortify.conf"
grep -Fxq 'SORTIFY_SORT_MODE=manual' "$TMP/legacy-migration-state/sortify.conf"
grep -Fxq 'SORTIFY_CUSTOM_PARK_PREFIXES=heimnetz__' "$TMP/legacy-migration-state/sortify.conf"
grep -Fxq 'SORTIFY_PREVIEW_MAX_FILES=50' "$TMP/legacy-migration-state/sortify.conf"
grep -Fxq 'SORTIFY_PROTECTED_RETENTION_DAYS=30' "$TMP/legacy-migration-state/sortify.conf"
grep -Fxq 'SORTIFY_DISPATCHER_REQUIRED_POLICY=v4115' "$TMP/legacy-migration-state/sortify.conf"
cmp -s "$TMP/legacy-migration-state/sortify.conf" "$TMP/legacy-migration-mirror/sortify.conf"
ls "$TMP/legacy-migration-state/backups"/sortify.conf.pre-normalize.* >/dev/null

cat > "$TMP/runtime/requests/apply.json" <<'JSON'
{"interval":600,"guard_log":true,"normal_sort":true,"sort_mode":"manual","hold_protected":true,"protected_retention_days":30,"remote_protected_release_mode":"marker_only","remote_protected_retention_days":14,"ntfy_mode":"all","dispatcher_integration":"auto","duplicate_mode":"filename","custom_park_prefixes":"mypark__,heimnetz__","guard_max_files":450,"guard_timeout":10,"log_max_kb":2048,"guard_temp_clean":true,"preview_max_files":75}
JSON
env "${ENV[@]}" sh "$ROOT/module/bin/module-control" config-apply "$TMP/runtime/requests/apply.json" > "$TMP/applied.json"
python3 -m json.tool "$TMP/applied.json" >/dev/null
grep -Fxq 'SORTIFY_SORT_MODE=manual' "$TMP/state/sortify.conf"
grep -Fxq 'SORTIFY_PROTECTED_RETENTION_DAYS=30' "$TMP/state/sortify.conf"
grep -Fxq 'SORTIFY_PREVIEW_MAX_FILES=75' "$TMP/state/sortify.conf"
grep -Fxq 'SORTIFY_DISPATCHER_REQUIRED_POLICY=v4115' "$TMP/state/sortify.conf"
cmp -s "$TMP/state/sortify.conf" "$TMP/legacy/sortify.conf"
ls "$TMP/state/backups"/sortify.conf.* >/dev/null

# Exercise false as well as true so extraction remains separate from boolean
# validation and writes the expected 0/1 persistent representation.
cat > "$TMP/runtime/requests/apply-false.json" <<'JSON'
{"interval":600,"guard_log":false,"normal_sort":false,"sort_mode":"manual","hold_protected":false,"protected_retention_days":30,"remote_protected_release_mode":"marker_only","remote_protected_retention_days":14,"ntfy_mode":"all","dispatcher_integration":"auto","duplicate_mode":"filename","custom_park_prefixes":"mypark__,heimnetz__","guard_max_files":450,"guard_timeout":10,"log_max_kb":2048,"guard_temp_clean":false,"preview_max_files":75}
JSON
env "${ENV[@]}" sh "$ROOT/module/bin/module-control" config-apply "$TMP/runtime/requests/apply-false.json" > "$TMP/applied-false.json"
python3 -m json.tool "$TMP/applied-false.json" >/dev/null
grep -Fxq 'GUARD_LOG=0' "$TMP/state/sortify.conf"
grep -Fxq 'SORTIFY_NORMAL_SORT=0' "$TMP/state/sortify.conf"
grep -Fxq 'SORTIFY_HOLD_PROTECTED=0' "$TMP/state/sortify.conf"
grep -Fxq 'SORTIFY_GUARD_TEMP_CLEAN_ON_SORT=0' "$TMP/state/sortify.conf"
cmp -s "$TMP/state/sortify.conf" "$TMP/legacy/sortify.conf"

# A killed/timed-out previous base apply can leave the old empty config.lock
# behind. A subsequent save must self-heal that stale lock while keeping the
# wrapper-level apply guard bounded and serialized.
mkdir "$TMP/runtime/config.lock"
env "${ENV[@]}" sh "$ROOT/module/bin/module-control" config-apply "$TMP/runtime/requests/apply.json" > "$TMP/stale-lock-applied.json"
python3 -m json.tool "$TMP/stale-lock-applied.json" >/dev/null
[[ ! -d "$TMP/runtime/config.lock" ]]
[[ ! -d "$TMP/runtime/config-apply.guard" ]]

cat > "$TMP/runtime/requests/reject.json" <<'JSON'
{"interval":600,"guard_log":true,"normal_sort":true,"sort_mode":"manual","hold_protected":true,"protected_retention_days":30,"remote_protected_release_mode":"marker_only","remote_protected_retention_days":14,"ntfy_mode":"all","dispatcher_integration":"auto","duplicate_mode":"filename","custom_park_prefixes":"target-pi3__","guard_max_files":450,"guard_timeout":10,"log_max_kb":2048,"guard_temp_clean":true,"preview_max_files":75}
JSON
if env "${ENV[@]}" sh "$ROOT/module/bin/module-control" config-apply "$TMP/runtime/requests/reject.json" >/dev/null 2>&1; then
  echo 'reserved_prefix_reject=FAIL'
  exit 1
fi

echo 'adapter_json_contract=PASS'
echo 'settings_apply_atomic=PASS'
echo 'settings_boolean_false_roundtrip=PASS'
echo 'settings_backup=PASS'
echo 'rollback_config_mirror=PASS'
echo 'legacy_config_normalization=PASS'
echo 'stale_config_lock_recovery=PASS'
echo 'installer_webui_server_mode=PASS'
echo 'reserved_prefix_reject=PASS'
bash "$ROOT/tools/test-notifications-remote-retention.sh"
bash "$ROOT/tools/test-protected-retention.sh"
bash "$ROOT/tools/test-sort-single-pass-performance.sh"
PYTHONDONTWRITEBYTECODE=1 python3 "$ROOT/tools/test-dispatcher-marker-v2.py"

cat > "$TMP/runtime/requests/action-failure.json" <<'JSON'
{"dry_run":false}
JSON
cat > "$TMP/runtime/requests/apply-required-sdd.json" <<'JSON'
{"interval":600,"guard_log":true,"normal_sort":true,"sort_mode":"manual","hold_protected":true,"protected_retention_days":30,"remote_protected_release_mode":"marker_only","remote_protected_retention_days":14,"ntfy_mode":"all","dispatcher_integration":"on","duplicate_mode":"filename","custom_park_prefixes":"","guard_max_files":450,"guard_timeout":10,"log_max_kb":2048,"guard_temp_clean":true,"preview_max_files":75}
JSON
env "${ENV[@]}" sh "$ROOT/module/bin/module-control" config-apply "$TMP/runtime/requests/apply-required-sdd.json" >/dev/null
if env "${ENV[@]}" sh "$ROOT/module/bin/module-control" action-file sort-now "$TMP/runtime/requests/action-failure.json" >/dev/null 2>&1; then
  echo 'sort_now_direct_apply_reject=FAIL'
  exit 1
fi
if env "${ENV[@]}" sh "$ROOT/module/bin/module-control" job-run sort-now > "$TMP/sort-job-failure.out" 2>&1; then
  echo 'sort_now_job_semantic_failure=FAIL'
  exit 1
fi
grep -Fiq 'dispatcher integration required' "$TMP/sort-job-failure.out"
echo 'sort_now_direct_apply_reject=PASS'
echo 'sort_now_job_semantic_failure=PASS'
echo 'sdd_policy_v4115=PASS'
echo 'preview_max_files_surface=PASS'
[[ "$MODE" == --source-only || "$MODE" == all ]] || { echo "invalid_mode=$MODE"; exit 2; }
echo 'RESULT: SORTIFY_VNEXT_SOURCE_VERIFY_DONE outcome=success workflow_exit_code=0'
