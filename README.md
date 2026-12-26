# RV5: how a DV engineer takes it from spec to sign-off

Read `docs/SPEC.md` first. Every check below traces back to it.

## 1. Plan
| Spec item | Formal | UVM | Coverage goal |
|---|---|---|---|
| Instruction results | ast_data, ast_we | scoreboard | every instruction kind |
| Program order, branches (R3) | ast_pc, ast_fetch | scoreboard PC | taken and not taken |
| Forwarding, load-use (R1, R2) | ast_data + covers | random dependencies | kind x dependency distance |
| Memory wait (R4) | ast_bus, ast_mem, ast_store | random latency | 0, 1, 2-3, 4+ waits for LW and SW |
| Nothing hangs | ast_progress | timeout | - |

## 2. Bring-up order
1. `smoke` to catch obvious RTL mistakes.
2. `formal_nowait`: easy environment first, to get traces and covers quickly.
   **Write down every assumption you add; each one is a debt to repay.**
3. `uvm`: random programs with random memory latency.
4. `formal`: remove the temporary assumption.
5. Coverage closure, review, sign-off.

Formal uses XLEN=8 and NREG=4 (parameter reduction). The logic is the same, the state space is
far smaller. It is sound only for behaviour that does not depend on width or register count;
simulation covers the full 32-bit, 32-register build.

## 3. Planted bug 1: BEQ ignores the top bit  (found by formal in this flow)
RTL: `equal = a[XLEN-2:0] == b[XLEN-2:0]`
- `bash rv5_flow.sh uvm 1` passes. Random programs need two registers that differ ONLY in bit 31.
  12-bit immediates and random ADD/SUB almost never build such a pair.
- `bash rv5_flow.sh formal_nowait 1` fails on ast_pc. Formal treats every value as possible, so a
  short trace (build 0x80 in the 8-bit model, compare with x0) is enough.
- Debug: in the trace, find the first retired PC that differs from ref_pc, step back to the BEQ,
  compare a, b and equal.
- Fix the hole in UVM too: `bash rv5_flow.sh directed 1` fails, `directed 0` passes.
  Add operand corner values (0, -1, 0x80000000, 0x7FFFFFFF) to the plan and to coverage.
  So UVM *can* find it, once someone thinks of the case.

## 4. Planted bug 2: forwarded value lost during a memory wait  (found by UVM in this flow)
While MEM waits, the instruction in WB completes and leaves. EX must keep the value it was being
forwarded. With the bug it falls back to the old register value read in ID.
It needs: producer, a memory instruction, consumer (two apart), and at least one wait cycle.
    addi x1, x0, 5
    lw   x2, 0(x0)     # memory waits
    add  x3, x1, x1    # must use x1 = 5
- `bash rv5_flow.sh formal_nowait 2` passes: asm_nowait removes every wait cycle.
  The tell-tale sign is that cov_wait2 and cov_wait_fwd are UNREACHABLE. Never ignore that.
- `bash rv5_flow.sh uvm 2` fails in the scoreboard with a wrong result or bad store.
- `bash rv5_flow.sh formal 2` also fails once the assumption is gone.
  So formal *can* find it; the first formal setup was over-constrained.

### Seeing both stories without any licence
Run `smoke 0`, `smoke 1`, `smoke 2` first. Then, from the folder that holds the script:

    ./rv5/obj_bug1/smoke +DIRECTED=1    # bug 1: random passed, the directed corner fails on ast_pc
    ./rv5/obj_bug2/smoke +MAXWAIT=0     # bug 2: passes, the same blind spot as formal_nowait

## 5. Closing coverage
1. Run `uvm 0 50`, then `cov`. Open IMC for code coverage (block, expression, toggle, FSM)
   and functional coverage (cg, cg_mem, cg_br).
2. For each hole decide: missing stimulus (change constraints or add a test), unreachable
   (prove it with formal and waive), or dead or wrong RTL (file a bug).
   Measure the RTL only: exclude the interface and the bound checker. Waive only these, each
   with its reason:
   - PC bits [31:10]: program memory is 256 words. One width-generic adder, checked by ast_pc.
   - PC bit [0]: always 0, proven by ast_pc0.
   - PC bit [1]: 0 only because branch targets are multiples of 4 (misaligned is unsupported).
   Everything else gets stimulus, a formal unreachability proof, or a bug report.
   Random addresses can be unaligned. The testbench treats each address as its own location;
   the spec does not support misaligned access.
3. Formal side: check every cover is reachable, review the check_cov report for logic no
   assertion depends on, and record proof depth for anything that stays bounded. A bounded result
   is acceptable only if the depth exceeds the longest scenario you care about (at least the
   pipeline depth plus the wait cycles) and the reason is written down.

## 6. Sign-off checklist
- [ ] Every spec item has a passing check and a covered scenario
- [ ] Formal (no NOWAIT): no counterexample; each result marked full proof or bounded depth
- [ ] All covers reached; unreachable ones explained
- [ ] Assumptions reviewed with the designer; also checked as assertions where simulation can
- [ ] UVM regression: 0 errors over the agreed seeds, latencies 0 and large (+MAXWAIT=20)
- [ ] Code and functional coverage at target, every waiver reviewed
- [ ] Each planted bug is caught by the check that claims to catch it
- [ ] Open items listed: no traps, CSRs, interrupts, misaligned access, or other RV32I instructions
