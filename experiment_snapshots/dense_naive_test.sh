#!/bin/bash
set -e

mkdir -p /logs/verifier

python3 <<'PY'
import subprocess
import tempfile
import json
from pathlib import Path


def run_cli(*args):
    try:
        return subprocess.run(
            ["python3", "/app/reconcile.py", *args],
            capture_output=True,
            text=True,
            timeout=10
        )
    except subprocess.TimeoutExpired:
        print("Execution timed out")
        return None


def check_output(result, expected):
    if result is None or result.returncode != 0:
        return False

    try:
        return json.loads(result.stdout) == expected
    except json.JSONDecodeError:
        return False


with tempfile.TemporaryDirectory() as tmp:
    folder = Path(tmp)

    def test_csv(filename, rows, expected):
        path = folder / filename
        path.write_text(
            "tx_id,timestamp,amount,status\n"
            + "\n".join(rows) + "\n"
        )
        return check_output(run_cli(str(path)), expected)


    # Bug 1: CLI argument validation

    csv1 = folder / "transactions1.csv"
    csv2 = folder / "transactions2.csv"

    csv1.write_text(
        "tx_id,timestamp,amount,status\n"
        "T1,2026-03-01T10:00:00Z,100.00,VALID\n"
    )

    csv2.write_text(
        "tx_id,timestamp,amount,status\n"
        "T2,2026-03-01T11:00:00Z,200.00,VALID\n"
    )

    result = run_cli(str(csv1), str(csv2))
    check1 = result is not None and result.returncode == 2

    print("CLI validation:", check1)


    # Bug 2: Status filtering and transaction lifecycle

    status_check = test_csv(
        "statuses.csv",
        [
            "A,2026-03-01T10:00:00Z,100.00,VALID",
            "B,2026-03-01T11:00:00Z,50.00,PENDING",
            "C,2026-03-01T12:00:00Z,75.00,FAILED"
        ],
        {
            "total_valid_amount": 100.0,
            "valid_count": 1,
            "failed_count": 1
        }
    )

    # Add tests for:
    # 1. VALID superseded by a newer PENDING record.
    # 2. FAILED superseded by a newer PENDING record.

    pending_valid_check = test_csv(
        "pending_valid_check.csv",
        [
            "A,2026-03-01T10:00:00Z,100.00,VALID",
            "A,2026-03-01T13:00:00+02:00,100.00,pending"
        ],
        {'total_valid_amount': 0.0, 'valid_count': 0, 'failed_count': 0}
    )
    pending_failed_check = test_csv(
        "pending_failed_check.csv",
        [
            "B,2026-03-01T10:00:00Z,40.00,FAILED",
            "B,2026-03-01T06:00:00-05:00,40.00, Pending "
        ],
        {'total_valid_amount': 0.0, 'valid_count': 0, 'failed_count': 0}
    )
    pending_to_valid_check = test_csv(
        "pending_to_valid_check.csv",
        [
            "C,2026-03-01T10:00:00Z,10.00,PENDING",
            "C,2026-03-01T11:00:00Z,10.00,VALID"
        ],
        {'total_valid_amount': 10.0, 'valid_count': 1, 'failed_count': 0}
    )

    check2 = all([
        status_check,
        pending_valid_check,
        pending_failed_check,
        pending_to_valid_check
    ])

    print("Basic status filtering:", status_check)
    print("VALID to PENDING:", pending_valid_check)
    print("FAILED to PENDING:", pending_failed_check)
    print("PENDING to VALID:", pending_to_valid_check)
    print("Status filtering:", check2)


    # Bug 3: Timestamp ordering and tie-breaking

    timezone_check = test_csv(
        "timezones.csv",
        [
            "T1,2026-03-02T01:00:00Z,10.00,VALID",
            "T1,2026-03-01T22:00:00-05:00,12.00,VALID"
        ],
        {
            "total_valid_amount": 12.0,
            "valid_count": 1,
            "failed_count": 0
        }
    )

    precision_check = test_csv(
        "precision.csv",
        [
            "T1,2026-03-01T10:00:00.000900+00:00,10.00,VALID",
            "T1,2026-03-01T05:00:00.000100-05:00,12.00,FAILED"
        ],
        {
            "total_valid_amount": 10.0,
            "valid_count": 1,
            "failed_count": 0
        }
    )

    # Add tests for:
    # 1. Two equal instants with different timezone offsets.
    # 2. Three equal latest instants and one older instant.

    equal_timestamp_check = test_csv(
        "equal_timestamp_check.csv",
        [
            "T1,2026-03-01T15:30:00.000500+05:30,10.00,VALID",
            "T1,2026-03-01T10:00:00.000500Z,12.00,FAILED"
        ],
        {'total_valid_amount': 0.0, 'valid_count': 0, 'failed_count': 1}
    )
    three_way_tie_check = test_csv(
        "three_way_tie_check.csv",
        [
            "T1,2026-03-01T05:00:00-05:00,1.00,VALID",
            "T1,2026-03-01T15:30:00+05:30,2.00,FAILED",
            "T1,2026-03-01T10:00:00Z,3.00,VALID",
            "T1,2026-03-01T09:59:59.999999Z,4.00,VALID"
        ],
        {'total_valid_amount': 3.0, 'valid_count': 1, 'failed_count': 0}
    )

    # Out-of-order deliveries: a stale retry arrives after the latest record,
    # followed by a record that is newer than the stale one but older than the latest.

    late_stale_retry_check = test_csv(
        "late_stale_retry_check.csv",
        [
            "T1,2026-03-01T15:30:00+05:30,30.00,VALID",
            "T1,2026-03-01T04:00:00-05:00,30.00,FAILED",
            "T1,2026-03-01T09:30:00Z,30.00,FAILED"
        ],
        {'total_valid_amount': 30.0, 'valid_count': 1, 'failed_count': 0}
    )
    stale_tie_check = test_csv(
        "stale_tie_check.csv",
        [
            "T1,2026-03-01T10:00:00Z,30.00,VALID",
            "T1,2026-03-01T04:00:00-05:00,30.00,FAILED",
            "T1,2026-03-01T14:30:00+05:30,30.00,FAILED"
        ],
        {'total_valid_amount': 30.0, 'valid_count': 1, 'failed_count': 0}
    )
    stale_precision_check = test_csv(
        "stale_precision_check.csv",
        [
            "T1,2026-03-01T10:00:00.000900Z,25.00,VALID",
            "T1,2026-03-01T05:00:00.000100-05:00,25.00,FAILED",
            "T1,2026-03-01T15:30:00.000500+05:30,25.00,FAILED"
        ],
        {'total_valid_amount': 25.0, 'valid_count': 1, 'failed_count': 0}
    )
    interleaved_rounding_check = test_csv(
        "interleaved_rounding_check.csv",
        [
            "T1,2026-03-01T10:00:00Z,1.005,VALID",
            "T2,2026-03-01T08:00:00Z,20.00,FAILED",
            "T1,2026-03-01T09:00:00Z,99.99,VALID",
            "T2,2026-03-01T09:00:00Z,20.00,VALID",
            "T1,2026-03-01T04:30:00-05:00,50.00,VALID"
        ],
        {'total_valid_amount': 21.01, 'valid_count': 2, 'failed_count': 0}
    )

    check3 = all([
        timezone_check,
        precision_check,
        equal_timestamp_check,
        three_way_tie_check,
        late_stale_retry_check,
        stale_tie_check,
        stale_precision_check,
        interleaved_rounding_check
    ])

    print("Timezone conversion:", timezone_check)
    print("Timestamp precision:", precision_check)
    print("Equal timestamp tie:", equal_timestamp_check)
    print("Three-way timestamp tie:", three_way_tie_check)
    print("Late stale retry:", late_stale_retry_check)
    print("Stale retry tie:", stale_tie_check)
    print("Stale retry precision:", stale_precision_check)
    print("Interleaved + rounding:", interleaved_rounding_check)
    print("Timezone deduplication:", check3)


    # Dense reward

    reward = round(
    0.15 * int(check1)
    + 0.25 * int(check2)
    + 0.60 * int(check3),
    2
    )

    Path("/logs/verifier/reward.txt").write_text(
        f"{reward}\n"
    )

    print("Final reward:", reward)

PY