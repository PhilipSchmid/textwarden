#!/bin/bash
# One fresh test host per engine and a dedicated loopback JVM for LanguageTool.
set -euo pipefail

command -v languagetool-server >/dev/null || { echo "Install the Homebrew languagetool formula first." >&2; exit 1; }
run_engine() {
    TEST_RUNNER_TEXTWARDEN_MEMORY_ENGINE="$1" xcodebuild test -scheme TextWarden \
        -configuration Release ENABLE_TESTABILITY=YES -destination 'platform=macOS' \
        -parallel-testing-enabled NO -enableCodeCoverage NO \
        -only-testing:TextWardenTests/GrammarEngineComparisonTests/testEnglishMemoryFootprint \
        2>&1 | awk -v engine="$1" '
            /^GRAMMAR-MEMORY/ && $2 == engine { print; measured++ }
            /\.xcresult$|: error:|^error:|TEST (SUCCEEDED|FAILED)/ { print }
            END { if (measured != 1) exit 1 }
        '
}

run_engine Harper
port=$(python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1])')
log=$(mktemp)
languagetool-server --port "$port" >"$log" 2>&1 &
server_pid=$!
cleanup() {
    kill "$server_pid" 2>/dev/null || true
    wait "$server_pid" 2>/dev/null || true
    rm -f "$log"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
for ((attempt=0; attempt<30; attempt++)); do
    if lsof -nP -a -p "$server_pid" -iTCP:"$port" -sTCP:LISTEN >/dev/null; then
        export TEST_RUNNER_TEXTWARDEN_MEMORY_PID="$server_pid" TEST_RUNNER_TEXTWARDEN_MEMORY_PORT="$port"
        run_engine LanguageTool
        exit 0
    fi
    kill -0 "$server_pid" 2>/dev/null || break
    sleep 1
done
cat "$log" >&2
echo "The benchmark LanguageTool process did not open its port." >&2
exit 1
