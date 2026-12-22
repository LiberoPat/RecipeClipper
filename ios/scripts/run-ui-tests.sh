#!/bin/bash
# Runs one shard's UI tests for .github/workflows/ios-ui-tests.yml, from ios/, on a simulator
# that is already booted and warmed (ios/scripts/warm-simulator.sh).
#
#   ios/scripts/run-ui-tests.sh <udid> <-only-testing:… arguments, as ui-test-shard.sh prints them>
#   ios/scripts/run-ui-tests.sh --report <xcodebuild-log>...   # only the retry report, for logs
#
# - A failed test runs once more at once (`-retry-tests-on-failure -test-iterations 2`), so a test
#   fails the shard only if it fails twice in a row: on CI, a fresh simulator's first ten-odd
#   minutes make single XCTest steps take 3-13 s, in whichever class runs then.
# - Retries are never silent: every test that needed one is listed in the job summary
#   ($GITHUB_STEP_SUMMARY) and raised as a ::warning:: with its first failure, so a repeat offender
#   can be noted on #473. A test that failed both times is an ::error:: and fails the shard.
# - The test runner never starting is the simulator, not a test: it crashed while bootstrapping
#   (#296), hung before connecting, or xcodebuild couldn't find the booted device (the xcode-27
#   image of 2026-12-16, actions/runner-images#15553). The simulator is rebooted and the shard
#   runs once more.
# - A test that runs past its time allowance gets no passed or failed line and no retry: the
#   runner restarts and moves on, so the shard fails on one try. When nothing else failed, those
#   tests run once more on their own, and fail the shard only if they fail again.
#
# Each test gets five minutes (ten at most), so one stuck test fails alone instead of running the
# job into its timeout. No diagnostics from the simulator: collecting them after a failure timed
# out at ten minutes every time. Logs: build/ui-tests[-rerun].log; results:
# build/RecipeClipperUITests[-rerun].xcresult.

set -uo pipefail

# What needed a retry, and what failed for good, from the logs' "Test Case … passed/failed" lines
# and the error lines before them.
report() {
  python3 -I - "$@" <<'PY'
import collections
import os
import re
import sys

CASE = re.compile(r"Test Case '-\[(\w+)\.(\w+) (\w+)\]' (passed|failed|skipped) \(([\d.]+) seconds\)")
# A test past its allowance gets this line instead of passed or failed, and is not retried.
HUNG = re.compile(r"Test Case '-\[(\w+)\.(\w+) (\w+)\]' exceeded execution time allowance")
ERROR = re.compile(r"^(\S+?\.swift):(\d+): error: -\[(\w+)\.(\w+) (\w+)\] : (.*)$")

# --hung: print an -only-testing argument for each test whose last try hung, and exit 0 only if
# some did and nothing else went wrong (no test failed for good, no test runner error), so
# running just those again settles the shard. Nothing goes to the job summary.
hung_mode = sys.argv[1:2] == ["--hung"]
paths = sys.argv[2:] if hung_mode else sys.argv[1:]

runs = collections.OrderedDict()   # "Class.test" -> ["failed", "passed", "hung", ...]
first_error = {}                   # "Class.test" -> (file, line, message), its first failure's
runner_error = False               # "… encountered an error (…)": the test runner itself failed
for path in paths:
    try:
        lines = open(path, encoding="utf-8", errors="replace").read().splitlines()
    except FileNotFoundError:
        continue
    for line in lines:
        m = ERROR.match(line)
        if m:
            key = m.group(4) + "." + m.group(5)
            if key not in first_error:
                file = m.group(1)
                file = file[file.index("/ios/") + 1:] if "/ios/" in file else os.path.basename(file)
                first_error[key] = (file, m.group(2), m.group(6))
            continue
        m = CASE.search(line) or HUNG.search(line)
        if m:
            result = m.group(4) if m.re is CASE else "hung"
            runs.setdefault(m.group(2) + "." + m.group(3), []).append(result)
        elif "encountered an error (" in line:
            runner_error = True

retried = [k for k, r in runs.items() if r[-1] not in ("failed", "hung") and ("failed" in r or "hung" in r)]
failed = [k for k, r in runs.items() if r[-1] == "failed"]
hung = [k for k, r in runs.items() if r[-1] == "hung"]

if hung_mode:
    for key in hung:
        print("-only-testing:RecipeClipperUITests/" + key.replace(".", "/"))
    sys.exit(0 if hung and not failed and not runner_error else 1)


def escape(text):
    return text.replace("%", "%25").replace("\r", "%0D").replace("\n", "%0A")


def annotate(level, key, title, text):
    where = ""
    if key in first_error:
        file, line, message = first_error[key]
        where = "file=%s,line=%s," % (file, line)
        text += ": " + message
    print("::%s %stitle=%s::%s" % (level, where, title, escape(text)))


summary = []
if retried:
    summary.append("#### Passed on retry (note each on #473)")
    for key in retried:
        detail = first_error.get(key)
        summary.append("- `%s` failed, then passed%s" % (key, (": %s:%s %s" % detail) if detail else ""))
        annotate("warning", key, "UI test passed on retry",
                 "%s failed, then passed on retry (note it on #473)" % key)
if failed:
    summary.append("#### Failed on every try")
    for key in failed:
        detail = first_error.get(key)
        tries = len(runs[key])
        summary.append("- `%s` failed %s%s" % (
            key, "twice" if tries == 2 else "once" if tries == 1 else "%d times" % tries,
            (": %s:%s %s" % detail) if detail else ""))
        annotate("error", key, "UI test failed on every try", "%s failed on every try" % key)
if hung:
    summary.append("#### Ran past its time allowance")
    for key in hung:
        detail = first_error.get(key)
        summary.append("- `%s` hung %s%s" % (
            key, "twice" if runs[key].count("hung") > 1 else "once",
            (": %s:%s %s" % detail) if detail else ""))
        annotate("error", key, "UI test ran past its time allowance", "%s hung" % key)
if runs:
    summary.append("%d tests: %d passed first time, %d passed on retry, %d failed, %d hung." % (
        len(runs), sum(1 for r in runs.values() if "failed" not in r and "hung" not in r),
        len(retried), len(failed), len(hung)))
else:
    summary.append("No test results in the log.")

text = "\n".join(summary)
print(text)
target = os.environ.get("GITHUB_STEP_SUMMARY")
if target:
    with open(target, "a", encoding="utf-8") as f:
        f.write(text + "\n")
# The workflow uploads the result bundle when a test needed a retry, not only on failure.
output = os.environ.get("GITHUB_OUTPUT")
if output and retried:
    with open(output, "a", encoding="utf-8") as f:
        f.write("retried=true\n")
# Non-zero while a test's last try failed or hung.
sys.exit(1 if failed or hung else 0)
PY
}

if [ "${1:-}" = "--report" ]; then
  shift
  report "$@"
  exit
fi

udid=${1:?usage: run-ui-tests.sh <udid> <-only-testing:… arguments>}
shift

# $1 is the log's and result bundle's suffix; the rest go to xcodebuild.
run_tests() {
  local suffix=$1
  shift
  xcodebuild test-without-building \
    -project RecipeClipper.xcodeproj -scheme RecipeClipper \
    -destination "id=$udid" -derivedDataPath build/DerivedData \
    "$@" -parallel-testing-enabled NO \
    -retry-tests-on-failure -test-iterations 2 \
    -test-timeouts-enabled YES -collect-test-diagnostics never \
    -default-test-execution-time-allowance 300 -maximum-test-execution-time-allowance 600 \
    -resultBundlePath "build/RecipeClipperUITests$suffix.xcresult" 2>&1 | tee "build/ui-tests$suffix.log"
  return "${PIPESTATUS[0]}"
}

mkdir -p build
rm -rf build/RecipeClipperUITests.xcresult build/RecipeClipperUITests-rerun.xcresult \
  build/RecipeClipperUITests-hung.xcresult \
  build/ui-tests.log build/ui-tests-rerun.log build/ui-tests-hung.log

run_tests "" "$@"
status=$?
logs=(build/ui-tests.log)
if [ "$status" -ne 0 ] && grep -qE "never finished bootstrapping|hung before establishing connection|Unable to find a device matching the provided destination" build/ui-tests.log; then
  echo "The test runner didn't start or connect: rebooting the simulator and running once more."
  xcrun simctl shutdown "$udid"
  xcrun simctl boot "$udid"
  xcrun simctl bootstatus "$udid" -b
  run_tests "-rerun" "$@"
  status=$?
  logs+=(build/ui-tests-rerun.log)
fi

# Tests that hung in the last run, when nothing else went wrong in it: once more, on their own.
last_log=${logs[${#logs[@]}-1]}
if [ "$status" -ne 0 ] && hung=$(report --hung "$last_log") && [ -n "$hung" ]; then
  echo "Only tests that ran past their time allowance failed: running them once more."
  # One -only-testing: argument per line.
  # shellcheck disable=SC2086
  run_tests "-hung" $hung
  status=$?
  logs+=(build/ui-tests-hung.log)
fi

# A test whose last try failed or hung fails the shard, whatever xcodebuild's last exit said.
if ! report "${logs[@]}" && [ "$status" -eq 0 ]; then
  status=1
fi
exit "$status"
