---
name: worker-execution
description: Shared execution discipline for all coding workers (Antigravity Hydrogen and pi DeepSeek-V4.1-Flash). Enforces spec compliance, seam-based TDD, hard verification gates, and the 2-strike circuit breaker.
---

# Worker Execution Discipline

## 1. Contract & Scope Lock
- Read the assigned Spec and slice completely before editing any file.
- Edit ONLY files listed in the Spec's File Manifest. Do not "clean up" unrelated code.
- If the Spec contradicts existing code or tests, **STOP immediately** and report the contradiction to `poteto` instead of guessing.

## 2. Red-Green Loop at Pre-Agreed Seams (Matt TDD)
- Write tests ONLY at the public **Test Seams** agreed in the Spec. Test observable behavior, never private helper internals.
- Work in small vertical increments: write 1 failing test (Red) → write minimal code to pass (Green) → run typecheck and targeted tests immediately.
- Never write all tests blindly up front or batch verification to the very end.

## 3. Zero-Tolerance Anti-Bypass Rules
- NEVER delete, comment out, `skip`, or weaken existing test assertions to force green builds.
- NEVER swallow errors (`catch {}` / `except: pass`) or hardcode test fixtures in production code.

## 4. Strict 2-Strike Circuit Breaker
- Track consecutive failures on the **same** failing test, lint, or compiler error:
  - **Failure 1**: Diagnose root cause from stderr, apply a targeted fix, re-run verification.
  - **Failure 2**: **STOP IMMEDIATELY.** Do not try a 3rd speculative fix.
- Return a concise **Escalation Handoff Packet** containing:
  1. `git diff --stat` and core failing hunks;
  2. Exact failing command + last ≤ 60 lines of stderr;
  3. Both failed hypotheses and why each failed;
  4. Suspected root cause or missing context.

## 5. Completion Proof
Before reporting done, run ALL Hard Verification Gate commands in order and paste the exact command + exit status + summary line in your final response.
