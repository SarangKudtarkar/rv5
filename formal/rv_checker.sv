// End-to-end checker: an independent reference model compared at retirement.
// Used by formal, and bound into simulation as well.
module rv_checker #(parameter int XLEN = 32, parameter int NREG = 32) (
  input logic clk, rst_n,
  input logic [XLEN-1:0] imem_addr, input logic [31:0] imem_rdata,
  input logic dmem_req, dmem_we, dmem_ready,
  input logic [XLEN-1:0] dmem_addr, dmem_wdata, dmem_rdata,
  input logic ret_valid, ret_we,
  input logic [XLEN-1:0] ret_pc, ret_data,
  input logic [31:0] ret_instr, input logic [4:0] ret_rd,
  input logic load_use, flush, stall_mem, fwd_mem, fwd_wb
);
  logic [XLEN-1:0] ref_pc;
  logic [XLEN-1:0] ref_rf [32];

  wire [4:0] rd = ret_instr[11:7], rs1 = ret_instr[19:15], rs2 = ret_instr[24:20];
  logic add, sub, addi, lw, sw, beq;
  always_comb begin
    {add, sub, addi, lw, sw, beq} = '0;
    casez (ret_instr)
      32'b0000000_?????_?????_000_?????_0110011: add  = int'(rd) < NREG && int'(rs1) < NREG && int'(rs2) < NREG;
      32'b0100000_?????_?????_000_?????_0110011: sub  = int'(rd) < NREG && int'(rs1) < NREG && int'(rs2) < NREG;
      32'b????????????_?????_000_?????_0010011:  addi = int'(rd) < NREG && int'(rs1) < NREG;
      32'b????????????_?????_010_?????_0000011:  lw   = int'(rd) < NREG && int'(rs1) < NREG;
      32'b???????_?????_?????_010_?????_0100011: sw   = int'(rs1) < NREG && int'(rs2) < NREG;
      32'b???????_?????_?????_000_?????_1100011: beq  = int'(rs1) < NREG && int'(rs2) < NREG;
      default: ;
    endcase
  end

  wire [XLEN-1:0] va = ref_rf[rs1], vb = ref_rf[rs2];
  wire [XLEN-1:0] imm_i = XLEN'($signed(ret_instr[31:20]));
  wire [XLEN-1:0] imm_s = XLEN'($signed({ret_instr[31:25], ret_instr[11:7]}));
  wire [XLEN-1:0] imm_b = XLEN'($signed({ret_instr[31], ret_instr[7], ret_instr[30:25], ret_instr[11:8], 1'b0}));
  wire [XLEN-1:0] ea = va + (sw ? imm_s : imm_i);

  // the bus transfer that completed one cycle before retirement
  logic hs_q, we_q;
  logic [XLEN-1:0] addr_q, wdata_q, rdata_q;
  always_ff @(posedge clk) begin
    hs_q    <= rst_n && dmem_req && dmem_ready;
    we_q    <= dmem_we;
    addr_q  <= dmem_addr;
    wdata_q <= dmem_wdata;
    rdata_q <= dmem_rdata;
  end

  wire exp_we = (add | sub | addi | lw) && rd != 0;
  wire [XLEN-1:0] exp_data = add ? va + vb : sub ? va - vb : addi ? va + imm_i : rdata_q;

  always_ff @(posedge clk) begin
    if (!rst_n) begin
      ref_pc <= '0;
      for (int i = 0; i < 32; i++) ref_rf[i] <= '0;
    end else if (ret_valid) begin
      if (exp_we) ref_rf[rd] <= exp_data;
      ref_pc <= (beq && va == vb) ? ret_pc + imm_b : ret_pc + XLEN'(4);
    end
  end

  default clocking cb @(posedge clk); endclocking

  ast_pc0:    assert property (disable iff (!rst_n) imem_addr[0] == 1'b0);   // backs a waiver
  ast_pc:     assert property (disable iff (!rst_n) ret_valid |-> ret_pc == ref_pc);
  ast_we:     assert property (disable iff (!rst_n) ret_valid |-> ret_we == exp_we);
  ast_data:   assert property (disable iff (!rst_n)
                ret_valid && exp_we |-> ret_rd == rd && ret_data == exp_data);
  ast_mem:    assert property (disable iff (!rst_n)
                ret_valid && (lw || sw) |-> hs_q && we_q == sw && addr_q == ea);
  ast_store:  assert property (disable iff (!rst_n) ret_valid && sw |-> wdata_q == vb);
  ast_no_mem: assert property (disable iff (!rst_n) ret_valid && !(lw || sw) |-> !hs_q);
  ast_bus:    assert property (disable iff (!rst_n)
                dmem_req && !dmem_ready |=>
                dmem_req && $stable(dmem_we) && $stable(dmem_addr) && $stable(dmem_wdata));

  cov_fwd_mem:  cover property (disable iff (!rst_n) fwd_mem);
  cov_fwd_wb:   cover property (disable iff (!rst_n) fwd_wb);
  cov_load_use: cover property (disable iff (!rst_n) load_use && !stall_mem);
  cov_taken:    cover property (disable iff (!rst_n) flush);
  cov_wait2:    cover property (disable iff (!rst_n) stall_mem && $past(stall_mem));
  cov_wait_fwd: cover property (disable iff (!rst_n) stall_mem && fwd_wb);
  cov_retire_lw: cover property (disable iff (!rst_n) ret_valid && lw);

`ifdef FORMAL
  // symbolic address: whatever is stored there must be what retires from there
  logic [XLEN-1:0] sym_addr;
  logic [31:0]     sym_instr;
  asm_sym_a: assume property (1'b1 |=> $stable(sym_addr));
  asm_sym_i: assume property (1'b1 |=> $stable(sym_instr));
  asm_imem:  assume property (imem_addr == sym_addr |-> imem_rdata == sym_instr);
  ast_fetch: assert property (disable iff (!rst_n)
               ret_valid && ret_pc == sym_addr |-> ret_instr == sym_instr);

  // environment
  asm_fair:  assume property (s_eventually dmem_ready);
  `ifdef NOWAIT
  asm_nowait: assume property (dmem_ready);     // over-constraint, on purpose
  `endif
  ast_progress: assert property (disable iff (!rst_n) s_eventually ret_valid);
`endif
endmodule
