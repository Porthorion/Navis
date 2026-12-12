#!/usr/bin/env bash
# Sourced R2 transport; caller loads release.env without tracing credentials.
s3_url() { echo "https://${R2_ACCOUNT_ID}.r2.cloudflarestorage.com/${R2_BUCKET}/${R2_PREFIX}/$1"; }
s3_curl() {
  curl -sS --aws-sigv4 "aws:amz:auto:s3" --user "${R2_ACCESS_KEY_ID}:${R2_SECRET_ACCESS_KEY}" "$@"
}

# PUT a file with cache/sha metadata. Needs DRY_RUN, WORK_DIR and R2_PREFIX from the caller.
upload() {
  local file="$1" key="$2" content_type="$3" cache_control="$4" sha="$5" status
  if [[ "${DRY_RUN}" == true ]]; then
    echo "DRY-RUN PUT ${R2_PREFIX}/${key}"
    return
  fi
  status="$(s3_curl -o "${WORK_DIR}/upload.out" -w '%{http_code}' -T "${file}" \
    -H "Content-Type: ${content_type}" \
    -H "Cache-Control: ${cache_control}" \
    -H "x-amz-meta-sha256: ${sha}" \
    "$(s3_url "${key}")")"
  if [[ "${status}" != "200" ]]; then
    echo "Error: upload of ${key} failed (${status}): $(cat "${WORK_DIR}/upload.out")" >&2
    return 1
  fi
}
