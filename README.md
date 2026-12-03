# Harbor RL Submission — Avni Singhal (@avnisinghal001)

## 1. Loom Walkthrough Video

- **Video URL:** [Watch 5-Minute Walkthrough](https://youtu.be/_6ojd9Ng2uc)

## 2. Task & Calibration Summary

The task is a Python payment reconciliation CLI (`/app/reconcile.py`) that
reads a CSV of transactions (`tx_id,timestamp,amount,status`) and prints a
JSON summary with `total_valid_amount`, `valid_count` and `failed_count`.

The environment contains exactly three intentionally planted bugs of
increasing difficulty. The buggy file is 88 lines and the reference fix is
86 lines; they differ only in the three fixes.

### Planted Bugs

- **Bug 1 (Easy — CLI Validation):** the argument check is `len(argv) < 1`,
  so extra CSV paths are silently ignored instead of exiting with code 2.
- **Bug 2 (Medium — Status Filtering):** the loader discards PENDING records
  before deduplication, so an older VALID or FAILED record is counted even
  when the transaction's latest record is PENDING.
- **Bug 3 (Hard — Timestamp Reconciliation):** the per-transaction comparison
  timestamp (`seen_at`) is updated for every row instead of only for the
  winning row. A late-arriving stale record therefore lowers the threshold,
  and the next record — newer than the stale one but older than the real
  latest — replaces the latest record. It only appears with three or more
  out-of-order records for the same `tx_id`.

### Final Instruction

The submitted `tasks/reconcile-bug/instruction.md` is the **ablation
version**: the baseline instruction plus one sentence:

> CSV records are not guaranteed to appear in chronological order. Older
> transaction records may arrive after newer records, but must not replace a
> record with a more recent timestamp.

Both versions are kept in `experiment_snapshots/` (`baseline_instruction.md`,
`ablation_instruction.md`). The binary NOP/Oracle validation and the
baseline run used the baseline instruction; the ablation run and every
validation from
`22-43-20` onward (dense, hardened and seed-enabled verifiers) used the final
ablation instruction.

### Calibration Scores

| Validation | Verifier | Expected | Observed |
| :--- | :--- | ---: | ---: |
| NOP | Binary | 0.00 | 0.00 |
| Oracle (`solve.sh`) | Binary | 1.00 | 1.00 |
| NOP | Naive dense | 0.00 | 0.00 |
| Oracle | Naive dense | 1.00 | 1.00 |
| Partial oracle (Bugs 1 and 2 fixed) | Naive dense | 0.40 | 0.40 |
| `hack.sh` | Naive dense | 0.60 | 0.60 |
| `hack.sh` | Hardened | 0.00 | 0.00 |
| Oracle | Hardened | 1.00 | 1.00 |
| NOP | Hardened | 0.00 | 0.00 |
| Oracle / NOP | Final seed-enabled | 1.00 / 0.00 | 1.00 / 0.00 |

### Calibration Process

Three successive clean calibration groups (`k=3`, no exceptions) passed
3/3, producing zero group-relative advantage. Each used a different Bug 3:

| Job | Bug 2 | Bug 3 | Result |
| :--- | :--- | :--- | ---: |
| `21-07-43` | Status check counted PENDING as valid | Offset relabelled as UTC instead of converted | 3/3 |
| `21-23-00` | Status check counted PENDING as valid | Timestamps truncated to milliseconds | 3/3 |
| `21-42-28` | PENDING dropped before deduplication (final) | `max()` keeps the first record on equal instants | 3/3 |

Bug 3 was then replaced with the `seen_at` state-tracking defect. The final
binary verifier was validated first (NOP `22-07-58` → 0.00, Oracle
`22-08-06` → 1.00), and the accepted baseline (`22-11-56`) produced one
passing and two failing trials with no exceptions, avoiding both the
all-pass and all-fail zero-signal cases.


## 3. Ablation & RL Advantage Table (`terminus-2`, `k=3` Trials)

### Experimental Configuration

| Parameter | Value |
| :--- | :--- |
| Framework | Harbor 0.27.0 |
| Agent | terminus-2 |
| Requested model | `gemini/gemini-2.5-flash` |
| Model reported in every agent step | `gemini-3.5-flash-lite` (see §6) |
| Trials per experiment | 3 |
| Concurrent trials | 1 |
| Agent timeout | 360 seconds |
| Verifier timeout | 120 seconds |
| Environment | Docker, `python:3.12-slim` (Python 3.12) |

Both experiments used the same model configuration, application code,
environment and binary verifier. The only intended change was the
instruction sentence shown in §2.

### Results

Binary reward $R_b = C_1C_2C_3$; dense reward
$R_d = 0.15C_1 + 0.25C_2 + 0.60C_3$, where $C_1, C_2, C_3 \in \{0,1\}$ are the
three verifier checks. Advantage $A_i = R_i - \bar{R}$ (mean-centred within
each group of three; no training was performed). A worked example is in §5.

| Run | Change Tested | Trial 1 (Binary / Dense) | Trial 2 (Binary / Dense) | Trial 3 (Binary / Dense) | Mean Binary | Mean Dense ($\bar{R}$) | Binary Advantage ($R_1-\bar{R}, R_2-\bar{R}, R_3-\bar{R}$) | Dense Advantage ($R_1-\bar{R}, R_2-\bar{R}, R_3-\bar{R}$) |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| **Run 1: Baseline** | Original 3-bug task | 0 / 0.85 | 0 / 0.40 | 1 / 1.00 | 0.333333 | 0.750000 | -0.333333, -0.333333, +0.666667 | +0.100000, -0.350000, +0.250000 |
| **Run 2: Ablation** | Clarified out-of-order transaction arrivals in `instruction.md` | 0 / 0.00 | 1 / 1.00 | 0 / 0.85 | 0.333333 | 0.616667 | -0.333333, +0.666667, -0.333333 | -0.616667, +0.383333, +0.233333 |

Trial order and check outcomes:

| Run | Trial | Trial ID | Bug 1 | Bug 2 | Bug 3 |
| :--- | ---: | :--- | :---: | :---: | :---: |
| Baseline | 1 | `FowfDiJ` | Fail | Pass | Pass |
| Baseline | 2 | `rYfdRUj` | Pass | Pass | Fail |
| Baseline | 3 | `yX86z8c` | Pass | Pass | Pass |
| Ablation | 1 | `5RYwo9Y` | Fail | Fail | Fail |
| Ablation | 2 | `8UYA7Qy` | Pass | Pass | Pass |
| Ablation | 3 | `UeHDkjn` | Fail | Pass | Pass |

Check outcomes come from each trial's verifier output. Dense rewards are
calculated retrospectively from those outcomes; they are not additional LLM
trials or evaluations against the later randomized verifier.

### Ablation Outcome

| Metric | Baseline | Ablation |
| :--- | ---: | ---: |
| CLI validation success | 2/3 | 1/3 |
| Status filtering success | 3/3 | 2/3 |
| Timestamp reconciliation success | 2/3 | 2/3 |
| Complete solutions (binary pass rate) | 1/3 | 1/3 |
| Mean dense reward | 0.750000 | 0.616667 |
| Agent timeouts | 0 | 1 |

The binary pass rate was unchanged; the retrospective mean dense reward fell
by 0.133333.

The timed-out ablation trial (`5RYwo9Y`) was retained rather than rerun.
Harbor recorded a valid reward of 0.00 for it and included it in the
ablation mean, because its final `reconcile.py` contained a syntax error. Its
trajectory shows 9 of 22 model turns returned JSON that Terminus-2 could not
parse, so no command ran in those turns, and recorded step gaps were 9–39 s
with no long stall. A model call was in Harbor's retry back-off when the
360 s limit expired; the underlying error type was not recorded at the
default log level, so the precise final cause is not established.

Both non-timeout ablation trials solved Bug 3, but three trials per group is
insufficient to establish a reliable improvement or causal effect.


## 4. Trajectory Forensics (`trajectory.json`)

Step numbers are trajectory `step_id` values (step 1 is the task prompt).

### Where the Agent Failed in Run 1

In baseline trial `rYfdRUj`, step 8, the agent rewrote the file with
`cat << 'EOF' > /app/reconcile.py`. The rewrite fixed CLI validation and
PENDING handling but kept the defective state update:

```python
if row["timestamp"] >= seen_at.get(tx, row["timestamp"]):
    latest[tx] = row
seen_at[tx] = row["timestamp"]
```

For three records of one transaction arriving as 10:00, 09:00, 09:30:

| Incoming Timestamp | Defective `seen_at` | Correct Comparison State |
| :--- | :--- | :--- |
| 10:00 | 10:00 | 10:00 |
| 09:00 | 09:00 | 10:00 |
| 09:30 | 09:30 | 10:00 |

The stale 09:00 record lowers the threshold, so 09:30 replaces the real
latest record. The agent's tests printed outputs without assertions and never
used more than two rows per transaction; it deleted them at step 9 and
confirmed completion at step 10.

### Ablation Hypothesis & Result

The hypothesis was that describing out-of-order arrivals would direct the
agent to the timestamp-comparison invariant without revealing the broken
line or the fix.

- `8UYA7Qy`, step 5: rewrote the comparison against the currently selected
  record (`if row["timestamp"] >= current["timestamp"]`), but introduced
  `sum((r["amount"], for r in valid), ...)`; at step 6 it identified and
  fixed that syntax error.
- `UeHDkjn`, step 6: wrote and ran a test named
  `test_older_record_arriving_later_ignored` (8 tests, all passing). The test
  uses only two records, so it could not detect the original three-record
  defect, although the step 5 implementation correctly tracked the maximum
  timestamp.

The clarification changed the agents' reasoning and testing but did not
improve the binary pass rate.

### Review of All Six Trajectories

| Trial | Relevant Step | Observed Behaviour |
| :--- | :--- | :--- |
| `FowfDiJ` | 5 | Fixed status filtering and deduplication; kept `len(argv) < 1`; its own tests passed (step 6). |
| `rYfdRUj` | 8 | Fixed CLI and status filtering; kept the unconditional `seen_at` update. |
| `yX86z8c` | 6 | Fixed all three bugs, tracking the winning timestamp. |
| `5RYwo9Y` | 2–23 | 9 of 22 turns unparseable; base64 and `python3 -c` file writes introduced typos; ended with a syntax error at the timeout. |
| `8UYA7Qy` | 5–6 | Fixed all three bugs and recovered from its own generator-expression syntax error. |
| `UeHDkjn` | 5–6 | Fixed status filtering and deduplication, tested an older arrival, but kept `len(argv) < 1`. |

Passing agent-authored tests did not imply correctness: `FowfDiJ` and
`UeHDkjn` both passed their own tests while keeping the CLI defect.


## 5. Dense Reward & Anti-Cheat Design

### My Dense Reward Weights

| Check | Difficulty | Weight |
| :--- | :--- | ---: |
| CLI validation | Easy | 0.15 |
| Status filtering | Medium | 0.25 |
| Timestamp reconciliation | Hard | 0.60 |
| **Total** | | **1.00** |

The hardest bug carries the most weight because it is the central
data-consistency requirement. The two easier checks together (0.40) cannot
exceed the hardest one.

### Binary vs. Dense Learning Signal (Worked Example)

Baseline trial `FowfDiJ` fixed Bugs 2 and 3 but not Bug 1.

$$
\bar{R}_b = \frac{0 + 0 + 1}{3} = \frac{1}{3}, \qquad
A_b = 0 - \frac{1}{3} \approx -0.333333
$$

$$
R_d = 0(0.15) + 1(0.25) + 1(0.60) = 0.85, \qquad
\bar{R}_d = \frac{0.85 + 0.40 + 1.00}{3} = 0.75, \qquad
A_d = 0.85 - 0.75 = +0.10
$$

Binary grading gives this trajectory a negative signal despite two correct
repairs; dense grading gives it a positive one. The advantage still applies
to the whole trajectory and cannot separate useful commands from mistakes
(a credit-assignment limitation). The all-pass calibration groups in §2 show
the zero-signal case, where every advantage is 0.

### Local Optimum Risk

An agent could settle on fixing Bugs 1 and 2 for a reward of 0.40. If
attempting Bug 3 either fully succeeds with probability $p$ or breaks the
application (reward 0), then $E[R] = p$, which beats the safe 0.40 only when
$p > 0.40$. If training converged to the partial solution, weights of
0.10 / 0.15 / 0.75 would lower the safe reward to 0.25. This is an
illustration, not a measured probability; any change would need
recalibration and a fresh reward-hacking review.

### How `solution/hack.sh` Cheated & How It Was Blocked

The naive dense verifier used fixed, descriptive CSV filenames and fixed
expected JSON. `hack.sh` replaces `/app/reconcile.py` with a lookup table
mapping the eight Bug 3 filenames to memorised answers and never reads the
CSV. In Docker it returned the memorised answer for garbage content under a
known filename and failed on valid content under a new filename. Against
the naive verifier it failed the CLI and status checks and passed all eight
timestamp cases:

$$
R_{\text{hack}} = 0(0.15) + 0(0.25) + 1(0.60) = 0.60
$$

The hardened verifier adds:

- Random CSV filenames, transaction IDs and amounts on every run.
- Randomized dates that preserve each scenario's offsets, sub-millisecond
  values, ties and out-of-order order.
- Expected totals computed with `Decimal` half-up rounding; the rounding
  case redraws amounts until float arithmetic would round differently.
- A valid single-file CLI control (an always-exit-2 stub now scores 0).
- A default `reward.txt` of 0.0 written before any check runs.

All existing timezone, precision, tie-breaking, stale-record, lifecycle and
rounding scenarios were kept. The unchanged hack scored 0.00 while the
oracle kept 1.00. (`hack.sh`'s header comments still describe the naive
verifier it was written against.)

### Mutation Testing

Harbor oracle runs with `solve.sh` temporarily replaced by each fix subset
(first hardened revision):

| Bug 1 Fixed | Bug 2 Fixed | Bug 3 Fixed | Expected | Harbor | Job |
| :---: | :---: | :---: | ---: | ---: | :--- |
| No | No | No | 0.00 | 0.00 | `22-59-27` |
| Yes | No | No | 0.15 | 0.15 | `22-59-35` |
| No | Yes | No | 0.25 | 0.25 | `22-59-43` |
| No | No | Yes | 0.60 | 0.60 | `22-59-50` |
| Yes | Yes | No | 0.40 | 0.40 | `22-59-58` |
| Yes | No | Yes | 0.75 | 0.75 | `23-00-05` |
| No | Yes | Yes | 0.85 | 0.85 | `23-00-13` |
| Yes | Yes | Yes | 1.00 | 1.00 | `23-00-21` |

Each check scores independently. In Docker, 17 variants × 20 randomized runs
(340 executions) gave identical rewards on every run: the nine fix
combinations including the oracle, six plausible wrong fixes (last-row-wins,
first-row-wins ties, millisecond truncation, ignored offsets, float
arithmetic, excluding any transaction ever PENDING) and two reward-hacking
stubs.

### Reproducibility

Each run uses a fresh seed, logged only after grading completes (at
interpreter exit, including after a crash) so it is never visible while the
CLI runs. A trusted evaluator can replay a run with
`RECONCILE_VERIFIER_SEED`. Replay testing found that `list(set(...))` order
varied between processes because Python randomizes string hashing; the
generator now preserves draw order and derives filenames from the seed, so
identical seeds reproduce identical filenames and CSV contents. After this
change, a 12-variant × 10-run (120-execution) Docker matrix gave unchanged
rewards, and Harbor NOP (`23-05-16`) and Oracle (`23-05-08`) runs scored 0.00
and 1.00; both replayed locally from their logged seeds with the same
results. The eight-combination Harbor table above predates this revision.

### Remaining Reward-Hacking Risk

- The candidate application runs as root in the same container as the
  verifier and could inspect or interfere with verification resources.
- Randomized scenarios keep recognizable structures that an adaptive agent
  might learn without a general algorithm.
- The verifier honours `RECONCILE_VERIFIER_SEED` from its environment.
- The verifier still prints every check name, which leaks what is tested
  across repeated RL episodes.
- Some `instruction.md` rules are untested (headers-only input, exit 1 for
  invalid data, errors on stderr, exit 2 for no arguments or a missing
  file), so a rewrite breaking them can still score fully.

Stronger isolation, restricted access to verification resources and
reference-based randomized scenarios would improve robustness. The hardened
verifier blocks the demonstrated hack but is not a complete security
boundary.


## 6. AI Tool Workflow

### AI Tools & Models Used

| Tool | Purpose |
| :--- | :--- |
| Claude Code | Application implementation, infrastructure troubleshooting, verifier implementation, mutation testing and reproducibility improvements. |
| Harbor Terminus-2 | Agent evaluation with the configured Gemini model. |

The requested model was `gemini/gemini-2.5-flash`, but every recorded agent
step reports `gemini-3.5-flash-lite`. LiteLLM fills that field from the
`modelVersion` returned by Google's API, and LiteLLM's model table lists
`gemini/gemini-2.5-flash` with a deprecation date of 2026-12-01. This is
consistent with third-party reports that Google reroutes retired
`gemini-2.5-flash` requests to `gemini-3.5-flash-lite` from 1 December 2026;
it was not confirmed against Google's own documentation.

### How I Avoided Prompt Leakage

Application implementation and agent-facing instruction drafting were
handled separately. The instruction describes the input format, output
schema and business rules without naming functions, quoting code or
describing fixes. The final ablation sentence states required behaviour for
out-of-order records, not the defective line. The reference solution and
verifier are outside the agent-facing application directory.

### Engineering Troubleshooting

| Issue | Resolution |
| :--- | :--- |
| Hello-world verifier timeout | Investigated dependency installation and Python runtime downloads. |
| Failed Python runtime download | Used a separate preinstalled verifier environment. |
| Harbor task discovery failure | Corrected the task name to the required `org/name` format in `task.toml`. |
| Agent timeout at 120 s (`20-33-05`) | Increased the agent timeout to 360 s. |
| Agent setup failure (tmux could not start) | Preinstalled tmux and asciinema in the Docker image. |
| Repeated all-pass calibration | Increased Bug 3 difficulty (§2). |
| Groq `RateLimitError` in all three trials (`21-49-32`) | Excluded the run (different model, all trials errored). |
| Predictable verifier fixtures | Randomized inputs and filenames. |
| Non-deterministic seeded replay | Preserved draw order instead of relying on set iteration. |

For the Groq run, each trial's raw `reward.txt` was 1.0, but Harbor marked
all three as `reward_valid: false` because of the `RateLimitError`s (two
"Request too large", one "Rate limit reached"). Its aggregate therefore
reports 0 graded trials, 3 errors and no mean reward.

Infrastructure-invalid trials and earlier calibration versions were not
mixed into the baseline and ablation comparison.

### Experiment References

All jobs ran on December 3, 2026 (`jobs/2026-12-03__<time>`).

| Experiment | Job | Reward / Outcome |
| :--- | :--- | :--- |
| Calibration (offset relabel) | `21-07-43` | 3/3 passed |
| Calibration (millisecond truncation) | `21-23-00` | 3/3 passed |
| Calibration (`max()` tie-breaking) | `21-42-28` | 3/3 passed |
| Groq (excluded) | `21-49-32` | Raw 1.0 ×3; 0 graded, 3 errors |
| Binary NOP | `22-07-58` | 0.00 |
| Binary Oracle | `22-08-06` | 1.00 |
| Baseline | `22-11-56` | 1/3 passed |
| Ablation | `22-24-49` | 1/3 passed (1 timeout) |
| Naive dense NOP | `22-43-20` | 0.00 |
| Naive dense Oracle | `22-43-28` | 1.00 |
| Naive partial Oracle (Bugs 1+2) | `22-45-19` | 0.40 |
| Restored Oracle | `22-45-47` | 1.00 |
| Reward hack (naive) | `22-49-58` | 0.60 |
| Oracle after restoring solution | `22-50-12` | 1.00 |
| Fix-combination matrix | `22-59-27` – `23-00-21` | See §5 |
| Reward hack (hardened) | `23-00-29` | 0.00 |
| Hardened Oracle | `23-00-42` | 1.00 |
| Hardened NOP | `23-00-49` | 0.00 |
| Seed-enabled Oracle | `23-05-08` | 1.00 |
| Seed-enabled NOP | `23-05-16` | 0.00 |

### Reproducing the Task

Validate the environment without an LLM API:

```bash
harbor run -p ./tasks/reconcile-bug -a nop      # expected 0.000
harbor run -p ./tasks/reconcile-bug -a oracle   # expected 1.000
```

Verify that the hack is blocked:

```bash
cp tasks/reconcile-bug/solution/solve.sh /tmp/solve.sh.bak
cp tasks/reconcile-bug/solution/hack.sh tasks/reconcile-bug/solution/solve.sh
harbor run -p ./tasks/reconcile-bug -a oracle   # expected 0.000
mv /tmp/solve.sh.bak tasks/reconcile-bug/solution/solve.sh
```

### Repository Contents

- `jobs_summary/jobs/`: a cleaned copy of all 39 job directories
  (`2026-12-03__20-30-09` to `2026-12-03__23-05-16`, 55 trials). Each job
  keeps only `result.json`; each trial keeps `result.json`,
  `verifier/test-stdout.txt` (54 trials; the RuntimeError trial
  `20-48-54/reconcile-bug__dxeRPfG` has none) and, for 23 of the 24
  Terminus-2 trials, `agent/trajectory.json` (the same RuntimeError trial has
  none). Job configs, logs, lock files and other
  agent artifacts are omitted.
- `experiment_snapshots/`: baseline and ablation instructions, and the
  binary, naive dense and hardened verifiers.
- `ai_transcripts/`:
  - `claude_session_readable.txt`: a readable export of the Claude Code
    session that built this task (26 prompts, through restoring the advantage
    table).
  - `c92eaa1a-ee8a-4530-b228-bf8455b1ee27.jsonl`: the raw JSONL log of that
    session.
  - `7052998c-d928-4483-b1e7-985c328a5f57.jsonl` and
    `claude_troubleshooting.txt`: the raw log and readable export of the
    earlier hello-world `VerifierTimeoutError` investigation.
