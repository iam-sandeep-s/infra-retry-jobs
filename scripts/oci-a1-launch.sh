#!/usr/bin/env bash
set -uo pipefail

: "${COMPARTMENT_ID:?}" "${AD_NAME:?}" "${SUBNET_ID:?}" "${IMAGE_ID:?}" "${SSH_PUBLIC_KEY:?}"

NAME="${INSTANCE_NAME:-oci-a1-instance}"
OCPUS="${OCPUS:-2}"
MEMORY_GB="${MEMORY_GB:-12}"
BOOT_GB="${BOOT_GB:-50}"
ATTEMPTS="${ATTEMPTS:-3}"
INTERVAL="${INTERVAL:-90}"
START_HOUR=$(date -u +%-H)
START_MIN=$(date -u +%-M)

notify() {
  [ -n "${TG_BOT_TOKEN:-}" ] || return 0
  curl -fsS --max-time 10 -X POST "https://api.telegram.org/bot${TG_BOT_TOKEN}/sendMessage" \
    --data-urlencode "chat_id=${TG_CHAT_ID}" \
    --data-urlencode "text=$1" >/dev/null || true
}

is_auth_error() { grep -qiE "NotAuthenticated|NotAuthorizedOrNotFound|\"status\": 40[13]" <<< "$1"; }

fail() {
  echo "::error::$1"
  notify "[OCI A1] ERROR: $1"
  exit 1
}

existing=$(oci compute instance list --compartment-id "$COMPARTMENT_ID" --display-name "$NAME" \
  --query 'length(data[?"lifecycle-state" != `TERMINATED`])' --raw-output 2>&1)
rc=$?
if [ $rc -ne 0 ]; then
  is_auth_error "$existing" && fail "OCI authentication/authorization failed."
  fail "Instance lookup failed: $existing"
fi

: "${existing:=0}" # the CLI prints nothing when the list is empty

if [ "$existing" != "0" ]; then
  echo "Instance '$NAME' already exists."
  notify "[OCI A1] Instance '$NAME' exists. Disabling workflow."
  gh workflow disable oci-a1-retry.yml || true
  exit 0
fi

metadata=$(jq -nc --arg k "$SSH_PUBLIC_KEY" '{ssh_authorized_keys:$k}')
shape_config=$(jq -nc --argjson o "$OCPUS" --argjson m "$MEMORY_GB" '{ocpus:$o,memoryInGBs:$m}')
source_details=$(jq -nc --arg i "$IMAGE_ID" --argjson s "$BOOT_GB" \
  '{sourceType:"image",imageId:$i,bootVolumeSizeInGBs:$s,bootVolumeVpusPerGB:10}')

for i in $(seq 1 "$ATTEMPTS"); do
  echo "Attempt $i/$ATTEMPTS"
  out=$(oci compute instance launch --no-retry \
    --compartment-id "$COMPARTMENT_ID" \
    --availability-domain "$AD_NAME" \
    --display-name "$NAME" \
    --shape VM.Standard.A1.Flex \
    --shape-config "$shape_config" \
    --source-details "$source_details" \
    --subnet-id "$SUBNET_ID" \
    --assign-public-ip true \
    --metadata "$metadata" \
    --availability-config '{"recoveryAction":"RESTORE_INSTANCE"}' \
    --instance-options '{"areLegacyImdsEndpointsDisabled":true}' \
    --is-pv-encryption-in-transit-enabled true 2>&1)
  rc=$?

  if [ $rc -eq 0 ]; then
    echo "Instance launch accepted."
    notify "[OCI A1] SUCCESS: '$NAME' launched. Check the OCI console for the public IP. Disabling workflow."
    gh workflow disable oci-a1-retry.yml || true
    exit 0
  fi

  if is_auth_error "$out"; then
    fail "OCI authentication/authorization failed."
  fi

  if grep -qiE "Out of host capacity|Out of capacity|TooManyRequests|InternalError|\"status\": (429|500|502|503)" <<< "$out"; then
    reason=$(sed -n '/^{/,$p' <<< "$out" | jq -r '"\(.status) \(.code): \(.message)"' 2>/dev/null)
    echo "Retryable: ${reason:-unparsed error}"
    if [ "$i" -lt "$ATTEMPTS" ]; then
      sleep "$INTERVAL"
      [[ "$reason" == 429* ]] && sleep "$INTERVAL"
    fi
    continue
  fi

  fail "Launch failed: $out"
done

# Heartbeat roughly every 6 hours (UTC), keyed on run start since runs last ~4 min
if [ $(( START_HOUR % 6 )) -eq 0 ] && [ "$START_MIN" -lt 5 ]; then
  notify "[OCI A1] Still retrying; out of capacity."
fi

# Cron alone proved unreliable on a new repo; the concurrency group queues this behind the current run.
gh workflow run oci-a1-retry.yml || true
exit 0
