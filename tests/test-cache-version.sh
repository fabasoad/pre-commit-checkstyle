#!/usr/bin/env sh

TESTS_DIR=$(dirname $(realpath "$0"))
ROOT_DIR=$(dirname "${TESTS_DIR}")
SRC_DIR="${ROOT_DIR}/src"

# Creates a temporary consumer directory with stub "java" and "curl"
# binaries, so that no download and no real checkstyle run are needed.
# The java stub reports the version encoded in the jar file name
# (checkstyle-<version>.jar). The curl stub records every requested URL
# in ${stub_dir}/curl.log and creates the output file.
prepare_stub() {
  stub_dir=$(mktemp -d)
  mkdir -p "${stub_dir}/bin"
  mkdir -p "${stub_dir}/.fabasoad/pre-commit-checkstyle/bin"
  printf '%s\n' '#!/usr/bin/env sh' \
    'jar_path="${2}"' \
    'for arg in "$@"; do' \
    '  if [ "${arg}" = "--version" ]; then' \
    '    version=$(basename "${jar_path}" | sed "s/^checkstyle-//" | sed "s/\.jar$//")' \
    '    echo "Checkstyle version: ${version}"' \
    '    exit 0' \
    '  fi' \
    'done' \
    'exit 0' > "${stub_dir}/bin/java"
  printf '%s\n' '#!/usr/bin/env sh' \
    'url=""' \
    'output_path=""' \
    'prev_arg=""' \
    'for arg in "$@"; do' \
    '  if [ "${prev_arg}" = "-o" ]; then' \
    '    output_path="${arg}"' \
    '  fi' \
    '  case "${arg}" in' \
    '    http*) url="${arg}" ;;' \
    '  esac' \
    '  prev_arg="${arg}"' \
    'done' \
    'echo "${url}" >> "${CURL_LOG}"' \
    'mkdir -p "$(dirname "${output_path}")"' \
    'touch "${output_path}"' > "${stub_dir}/bin/curl"
  chmod +x "${stub_dir}/bin/java" "${stub_dir}/bin/curl"
}

run_hook() {
  output=$(cd "${stub_dir}" && \
    CURL_LOG="${stub_dir}/curl.log" \
    PATH="${stub_dir}/bin:${PATH}" "${SRC_DIR}/main.sh" "$@" \
    2>&1 >/dev/null)
  echo "${output}"
}

assert_contains() {
  test_name="${1}"
  haystack="${2}"
  needle="${3}"

  case "${haystack}" in
    *"${needle}"*)
      echo "[PASS] ${test_name}"
      ;;
    *)
      echo "[FAIL] ${test_name}"
      echo "Expected to contain: ${needle}"
      echo "Actual: ${haystack}"
      exit 1
      ;;
  esac
}

assert_not_contains() {
  test_name="${1}"
  haystack="${2}"
  needle="${3}"

  case "${haystack}" in
    *"${needle}"*)
      echo "[FAIL] ${test_name}"
      echo "Expected not to contain: ${needle}"
      echo "Actual: ${haystack}"
      exit 1
      ;;
    *)
      echo "[PASS] ${test_name}"
      ;;
  esac
}

test_stale_cached_jar_is_not_reused() {
  prepare_stub
  touch "${stub_dir}/.fabasoad/pre-commit-checkstyle/bin/checkstyle-10.21.2.jar"
  output=$(run_hook "checkstyle" \
    "--hook-args=--checkstyle-version=10.21.3 --clean-cache=false" \
    "--checkstyle-args=-c config.xml" \
    "src/main/java/com/example/Foo.java")
  assert_contains "test_stale_cached_jar_is_not_reused (path): $*" \
    "${output}" \
    "Checkstyle path: ${stub_dir}/.fabasoad/pre-commit-checkstyle/bin/checkstyle-10.21.3.jar"
  assert_contains "test_stale_cached_jar_is_not_reused (download): $*" \
    "$(cat "${stub_dir}/curl.log")" \
    "checkstyle-10.21.3/checkstyle-10.21.3-all.jar"
  rm -rf "${stub_dir}"
}

test_cached_requested_version_is_reused() {
  prepare_stub
  touch "${stub_dir}/.fabasoad/pre-commit-checkstyle/bin/checkstyle-10.21.2.jar"
  touch "${stub_dir}/.fabasoad/pre-commit-checkstyle/google_checks-10.21.2.xml"
  output=$(run_hook "checkstyle-google" \
    "--hook-args=--checkstyle-version=10.21.2 --clean-cache=false" \
    "src/main/java/com/example/Foo.java")
  assert_contains "test_cached_requested_version_is_reused (path): $*" \
    "${output}" \
    "Checkstyle path: ${stub_dir}/.fabasoad/pre-commit-checkstyle/bin/checkstyle-10.21.2.jar"
  if [ -f "${stub_dir}/curl.log" ]; then
    echo "[FAIL] test_cached_requested_version_is_reused (no download): $*"
    echo "Expected no downloads, actual: $(cat "${stub_dir}/curl.log")"
    exit 1
  fi
  echo "[PASS] test_cached_requested_version_is_reused (no download): $*"
  rm -rf "${stub_dir}"
}

test_stale_cached_config_is_not_reused() {
  prepare_stub
  touch "${stub_dir}/.fabasoad/pre-commit-checkstyle/bin/checkstyle-10.21.3.jar"
  touch "${stub_dir}/.fabasoad/pre-commit-checkstyle/google_checks-10.21.2.xml"
  output=$(run_hook "checkstyle-google" \
    "--hook-args=--checkstyle-version=10.21.3 --clean-cache=false" \
    "src/main/java/com/example/Foo.java")
  assert_contains "test_stale_cached_config_is_not_reused (arguments): $*" \
    "${output}" \
    "google_checks-10.21.3.xml"
  assert_not_contains "test_stale_cached_config_is_not_reused (no stale config): $*" \
    "${output}" \
    "google_checks-10.21.2.xml"
  assert_contains "test_stale_cached_config_is_not_reused (download): $*" \
    "$(cat "${stub_dir}/curl.log")" \
    "refs/tags/checkstyle-10.21.3/src/main/resources/google_checks.xml"
  rm -rf "${stub_dir}"
}

main() {
  echo "Testing $(basename "$0")..."
  test_stale_cached_jar_is_not_reused
  test_cached_requested_version_is_reused
  test_stale_cached_config_is_not_reused
  echo "[PASS] Total 3 tests passed\n"
}

main "$@"
