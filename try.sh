#!/bin/bash
# Compiles the bar and runs its tests, one run for each number: ./try.sh 1 2 3
# Only a part: ONLY=files, ONLY=keys or ONLY=motion before the command.
cd "$(dirname "$0")"; mkdir -p .build; rm -f .build/check .build/t*.txt
swiftc -O -suppress-warnings Sources/*.swift -o .build/check 2>&1 | grep "error:" | sort -u | head -20
[ -x .build/check ] || { echo "does not compile"; exit 1; }
[ $# -gt 0 ] || set -- 1
for s in "$@"; do (SEED=$s .build/check --test | grep -v "^ok" | cut -c1-1500 > .build/t$s.txt) & done; wait
cat .build/t*.txt | grep "passed," | sort | uniq -c
for s in "$@"; do grep -A24 "^FAIL" .build/t$s.txt | grep -v "real files" | head -c 2500; done
# Each run must have come to its end with no fault.
for s in "$@"; do grep -q ", 0 failed" .build/t$s.txt || exit 1; done
