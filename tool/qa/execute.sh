#!/usr/bin/env bash
# Untrusted app code runs only in secret-free containers, offline after dependencies.
set -euo pipefail
work=$1
plan=$2
evidence=$3
trusted=$(cd "$(dirname "$0")" && pwd)
mkdir -p "$evidence"
render=$(mktemp -d)
trap 'rm -rf -- "$render"' EXIT
# Host logs are NEVER mounted into the container. A PR cannot replace them with
# links or tamper with the captured test-machine stdout after a test exits.
prepared=0
if python3 "$trusted/qa.py" prepare "$plan" "$work"; then prepared=1; fi
args=(--rm --user "$(id -u):$(id -g)" --cap-drop ALL --security-opt no-new-privileges --pids-limit 1024
      -v "$work:/work" -v "$render:/evidence" -v arrmate-qa-cache:/qa-cache)
if ! docker run "${args[@]}" arrmate-qa flutter pub get > "$evidence/dependencies.log" 2>&1; then
  python3 "$trusted/qa.py" summarize "$plan" "$evidence" 125 125 125 125 --build 125 || true
  exit 1
fi
run() { docker run "${args[@]}" --network none arrmate-qa "$@"; }
set +e
run dart run build_runner build --delete-conflicting-outputs > "$evidence/build-runner.log" 2>&1
build=$?
analyze=125; generated=125; smoke=125; api=125
if [ "$build" -eq 0 ]; then
  run flutter analyze --no-pub lib test > "$evidence/analyze.log" 2>&1
  analyze=$?
  if [ "$prepared" = 1 ]; then
    run flutter test --no-pub --machine test/qa_generated > "$evidence/tests.jsonl" 2> "$evidence/tests.stderr.log"
    generated=$?
  fi
  run bash -c 'python3 tool/e2e/mock/server.py > /evidence/media-lab-server.log 2>&1 & pid=$!; trap "kill $pid 2>/dev/null || true" EXIT; for i in $(seq 1 30); do if curl -fsS http://127.0.0.1:7878/ping >/dev/null; then exec_check=1; break; fi; sleep 1; done; test "${exec_check:-0}" = 1 && sh tool/e2e/smoke.sh' > "$evidence/media-lab.log" 2>&1
  api=$?
  # Flutter's Linux debug CMake directory is build/linux/<arch>/debug.
  # Seed only the fixed, trusted dependency; no CMake/PR code runs online.
  run bash -euc '
    case "$(uname -m)" in
      x86_64) arch=x64 ;;
      aarch64) arch=arm64 ;;
      *) echo "Unsupported Linux architecture" >&2; exit 1 ;;
    esac
    install -D /opt/qa-deps/mimalloc-2.1.2.tar.gz "build/linux/$arch/debug/mimalloc-2.1.2.tar.gz"
    exec flutter build linux --debug --no-pub -t lib/main_agent.dart --dart-define=ARRMATE_AGENT_API=true
  ' > "$evidence/linux-build.log" 2>&1
  linux_build=$?
  if [ "$linux_build" -eq 0 ]; then
    run python3 tool/e2e/agent_smoke.py --skip-build --report /evidence/linux-smoke.json --app-log /evidence/linux-app.log --mock-log /evidence/linux-mock.log > "$evidence/linux-smoke.log" 2>&1
    smoke=$?
  else
    smoke=$linux_build
  fi
fi
set -e
# Copy only expected evidence after the containers are gone. Never follow links.
python3 "$trusted/publish.py" validate "$render" --allow-missing-summary
for f in "$render"/*; do
  [ -f "$f" ] || continue
  case "$(basename "$f")" in
    *.png|linux-smoke.json|linux-app.log|linux-mock.log|media-lab-server.log) cp -- "$f" "$evidence/" ;;
    *) echo 'Unexpected container evidence file'; exit 1 ;;
  esac
done
python3 "$trusted/publish.py" validate "$evidence" --allow-missing-summary
python3 "$trusted/qa.py" summarize "$plan" "$evidence" "$analyze" "$generated" "$smoke" "$api" --build "$build"
