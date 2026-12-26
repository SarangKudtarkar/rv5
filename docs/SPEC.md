# RV5 specification (minimal)

## What it does
Runs a program one instruction after another, as seen from outside, using a 5-stage pipeline:
IF (fetch) -> ID (decode, register read) -> EX (ALU, branch) -> MEM (data access) -> WB (write back).

## Instructions (RV32I encodings)
| Instr | Effect |
|---|---|
| ADD rd,rs1,rs2 | rd = rs1 + rs2 |
| SUB rd,rs1,rs2 | rd = rs1 - rs2 |
| ADDI rd,rs1,imm | rd = rs1 + imm (12-bit signed) |
| LW rd,imm(rs1) | rd = memory[rs1 + imm] |
| SW rs2,imm(rs1) | memory[rs1 + imm] = rs2 |
| BEQ rs1,rs2,imm | if rs1 == rs2 (all bits) then PC = PC + imm, else PC + 4 |

x0 always reads 0. Any other encoding, or a register number >= NREG, does nothing (PC + 4).
No traps, no misaligned access handling, word accesses only.

## Pipeline rules
- R1 Results are forwarded from MEM and WB to EX.
- R2 An instruction that needs the result of the LW just before it waits one cycle.
- R3 BEQ is resolved in EX. When taken, the two younger instructions are discarded.
- R4 Memory wait: dmem_req, dmem_we, dmem_addr, dmem_wdata stay stable until dmem_ready.
     Read data is valid only in the cycle where dmem_ready is high. Any number of wait cycles
     is legal, and no instruction may be lost, repeated or see a wrong operand.

## Interface
- imem_addr / imem_rdata: instruction fetch, answers in the same cycle.
- dmem_*: data bus described in R4.
- ret_*: one record per completed instruction, in program order.
- rst_n: synchronous, active low. PC and all registers become 0.

## Parameters
XLEN (32 in simulation, 8 in formal), NREG (32 in simulation, 4 in formal).
