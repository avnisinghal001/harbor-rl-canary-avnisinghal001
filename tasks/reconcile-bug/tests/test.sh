#!/bin/bash
set -e

mkdir -p /logs/verifier
# Default to 0 so a crash in the checks below can never leave the reward missing.
echo "0.0" > /logs/verifier/reward.txt

python3 <<'PY'
import atexit
import json
import os
import random
import subprocess
import sys
import tempfile
from datetime import datetime, timedelta, timezone
from decimal import ROUND_HALF_UP, Decimal
from pathlib import Path


# Fresh randomness on every run: file names, transaction ids, amounts and the
# base date all change, so outputs cannot be memorised or keyed on inputs.
# To replay a run, set RECONCILE_VERIFIER_SEED to the seed it logged.
seed = int(os.environ.get("RECONCILE_VERIFIER_SEED") or int.from_bytes(os.urandom(8), "big"))
rng = random.Random(seed)


def log_seed():
    # Runs at interpreter exit (also after a crash), i.e. only once grading is over,
    # so the seed is never visible while /app/reconcile.py is being exercised.
    print("Seed:", seed)
    sys.stdout.flush()


atexit.register(log_seed)

HEADER = "tx_id,timestamp,amount,status"
BASE = datetime(2026, 1, 1, tzinfo=timezone.utc) + timedelta(days=rng.randint(0, 330))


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


def distinct(n, draw):
    """n distinct values in draw order (a set's order would vary with PYTHONHASHSEED)."""
    values = []
    while len(values) < n:
        value = draw()
        if value not in values:
            values.append(value)
    return values


def tx_ids(n):
    return distinct(n, lambda: f"{rng.choice(['TX', 'PAY', 'CH'])}{rng.getrandbits(40):010x}")


def amounts(n):
    """n distinct random 2-decimal amounts."""
    return distinct(n, lambda: Decimal(rng.randint(100, 999_999)) / 100)


def at(day=0, hour=10, minute=0, second=0, micro=0):
    return BASE + timedelta(days=day, hours=hour, minutes=minute, seconds=second, microseconds=micro)


def ts(instant, offset="Z", precise=False):
    """Render an instant in a given offset ('Z', '+00:00', '-05:00', '+05:30', ...)."""
    spec = "microseconds" if precise else "seconds"
    if offset == "Z":
        return instant.astimezone(timezone.utc).isoformat(timespec=spec).replace("+00:00", "Z")
    sign = 1 if offset[0] == "+" else -1
    hours, minutes = offset[1:].split(":")
    tz = timezone(sign * timedelta(hours=int(hours), minutes=int(minutes)))
    return instant.astimezone(tz).isoformat(timespec=spec)


def row(tx, timestamp, amount, status):
    return f"{tx},{timestamp},{amount},{status}"


def expected(valid_amounts, valid_count, failed_count):
    total = sum(valid_amounts, Decimal("0")).quantize(Decimal("0.01"), rounding=ROUND_HALF_UP)
    return {"total_valid_amount": float(total), "valid_count": valid_count, "failed_count": failed_count}


with tempfile.TemporaryDirectory() as tmp:
    folder = Path(tmp)

    def write_csv(rows):
        path = folder / f"{rng.getrandbits(128):032x}.csv"
        path.write_text(HEADER + "\n" + "\n".join(rows) + "\n")
        return path

    def test_csv(rows, expected_output):
        return check_output(run_cli(str(write_csv(rows))), expected_output)


    # Bug 1: CLI argument validation (+ valid single-file control)

    a, b = tx_ids(2)
    a_amt, b_amt = amounts(2)
    csv1 = write_csv([
        row(a, ts(at(hour=10)), a_amt, "VALID"),
        row(b, ts(at(hour=11)), b_amt, "FAILED"),
    ])
    c, = tx_ids(1)
    csv2 = write_csv([row(c, ts(at(hour=11)), amounts(1)[0], "VALID")])

    result = run_cli(str(csv1), str(csv2))
    two_args_check = result is not None and result.returncode == 2
    valid_cli_check = check_output(run_cli(str(csv1)), expected([a_amt], 1, 1))

    check1 = two_args_check and valid_cli_check

    print("Two arguments rejected:", two_args_check)
    print("Valid CLI control:", valid_cli_check)
    print("CLI validation:", check1)


    # Bug 2: Status filtering and transaction lifecycle

    a, b, c = tx_ids(3)
    a_amt, b_amt, c_amt = amounts(3)
    status_check = test_csv(
        [
            row(a, ts(at(hour=10)), a_amt, "VALID"),
            row(b, ts(at(hour=11)), b_amt, "PENDING"),
            row(c, ts(at(hour=12)), c_amt, "FAILED"),
        ],
        expected([a_amt], 1, 1)
    )

    # VALID superseded by a newer PENDING record (hold).
    a, = tx_ids(1)
    pending_valid_check = test_csv(
        [
            row(a, ts(at(hour=10)), amounts(1)[0], "VALID"),
            row(a, ts(at(hour=11), "+02:00"), amounts(1)[0], "pending"),
        ],
        expected([], 0, 0)
    )

    # FAILED superseded by a newer PENDING record (retry).
    b, = tx_ids(1)
    pending_failed_check = test_csv(
        [
            row(b, ts(at(hour=10)), amounts(1)[0], "FAILED"),
            row(b, ts(at(hour=11), "-05:00"), amounts(1)[0], " Pending "),
        ],
        expected([], 0, 0)
    )

    # Control: PENDING followed by a newer VALID record must count.
    c, = tx_ids(1)
    c_amt = amounts(1)[0]
    pending_to_valid_check = test_csv(
        [
            row(c, ts(at(hour=10)), amounts(1)[0], "PENDING"),
            row(c, ts(at(hour=11)), c_amt, "VALID"),
        ],
        expected([c_amt], 1, 0)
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

    # Different offsets; the newer record's local date is the previous day.
    t, = tx_ids(1)
    old_amt, new_amt = amounts(2)
    timezone_check = test_csv(
        [
            row(t, ts(at(day=1, hour=1)), old_amt, "VALID"),
            row(t, ts(at(day=1, hour=3), "-05:00"), new_amt, "VALID"),
        ],
        expected([new_amt], 1, 0)
    )

    # Distinct instants within the same millisecond.
    t, = tx_ids(1)
    new_amt, old_amt = amounts(2)
    precision_check = test_csv(
        [
            row(t, ts(at(micro=900), "+00:00", precise=True), new_amt, "VALID"),
            row(t, ts(at(micro=100), "-05:00", precise=True), old_amt, "FAILED"),
        ],
        expected([new_amt], 1, 0)
    )

    # Two equal instants with different offsets: the later CSV row wins.
    t, = tx_ids(1)
    equal_timestamp_check = test_csv(
        [
            row(t, ts(at(micro=500), "+05:30", precise=True), amounts(1)[0], "VALID"),
            row(t, ts(at(micro=500), "Z", precise=True), amounts(1)[0], "FAILED"),
        ],
        expected([], 0, 1)
    )

    # Three equal latest instants and one older instant.
    t, = tx_ids(1)
    a1, a2, a3, a4 = amounts(4)
    three_way_tie_check = test_csv(
        [
            row(t, ts(at(), "-05:00"), a1, "VALID"),
            row(t, ts(at(), "+05:30"), a2, "FAILED"),
            row(t, ts(at()), a3, "VALID"),
            row(t, ts(at(hour=9, minute=59, second=59, micro=999_999), precise=True), a4, "VALID"),
        ],
        expected([a3], 1, 0)
    )

    # Out-of-order deliveries: a stale retry arrives after the latest record,
    # followed by a record that is newer than the stale one but older than the latest.

    t, = tx_ids(1)
    latest_amt, stale_amt, mid_amt = amounts(3)
    late_stale_retry_check = test_csv(
        [
            row(t, ts(at(), "+05:30"), latest_amt, "VALID"),
            row(t, ts(at(hour=9), "-05:00"), stale_amt, "FAILED"),
            row(t, ts(at(hour=9, minute=30)), mid_amt, "FAILED"),
        ],
        expected([latest_amt], 1, 0)
    )

    t, = tx_ids(1)
    latest_amt, stale_amt, tie_amt = amounts(3)
    stale_tie_check = test_csv(
        [
            row(t, ts(at()), latest_amt, "VALID"),
            row(t, ts(at(hour=9), "-05:00"), stale_amt, "FAILED"),
            row(t, ts(at(hour=9), "+05:30"), tie_amt, "FAILED"),
        ],
        expected([latest_amt], 1, 0)
    )

    t, = tx_ids(1)
    latest_amt, stale_amt, mid_amt = amounts(3)
    stale_precision_check = test_csv(
        [
            row(t, ts(at(micro=900), precise=True), latest_amt, "VALID"),
            row(t, ts(at(micro=100), "-05:00", precise=True), stale_amt, "FAILED"),
            row(t, ts(at(micro=500), "+05:30", precise=True), mid_amt, "FAILED"),
        ],
        expected([latest_amt], 1, 0)
    )

    # Interleaved tx_ids + half-up rounding. Amounts are re-drawn until float
    # arithmetic would round the total differently from Decimal half-up.
    t1, t2 = tx_ids(2)
    while True:
        t1_latest = Decimal(rng.randint(100, 99_999)) / 100 + Decimal("0.005")
        t2_latest = Decimal(rng.randint(100, 99_999)) / 100
        exact = (t1_latest + t2_latest).quantize(Decimal("0.01"), rounding=ROUND_HALF_UP)
        if round(float(t1_latest) + float(t2_latest), 2) != float(exact):
            break
    t1_stale, t1_mid, t2_old = amounts(3)
    interleaved_rounding_check = test_csv(
        [
            row(t1, ts(at()), t1_latest, "VALID"),
            row(t2, ts(at(hour=8)), t2_old, "FAILED"),
            row(t1, ts(at(hour=9)), t1_stale, "VALID"),
            row(t2, ts(at(hour=9)), t2_latest, "VALID"),
            row(t1, ts(at(hour=9, minute=30), "-05:00"), t1_mid, "VALID"),
        ],
        expected([t1_latest, t2_latest], 2, 0)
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
