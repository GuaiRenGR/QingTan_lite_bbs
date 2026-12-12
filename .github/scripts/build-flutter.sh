set -euo pipefail

log="$RUNNER_TEMP/flutter-build.log"
if ! flutter build "$@" 2>&1 | tee "$log"; then
  awk '
    /What went wrong:|CMake Error|error:|^e: |^Error:|^ERROR:|^FAILURE:|^> / {remaining = 4}
    remaining > 0 && NF && count < 16 {
      remaining--
      count++
      gsub(/%/, "%25")
      gsub(/\r/, "")
      print "::error::" substr($0, 1, 400)
    }
  ' "$log"
  exit 1
fi
