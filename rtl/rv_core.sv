`ifndef BUG
  `define BUG 0
`endif
`ifndef XLEN
  `define XLEN 32
`endif
`ifndef NREG
  `define NREG 32
`endif

module rv_core #(parameter int XLEN = `XLEN, parameter int NREG = `NREG) (
  input  logic            clk, rst_n,
  output logic [XLEN-1:0] imem_addr,
  input  logic [31:0]     imem_rdata,
  output logic            dmem_req, dmem_we,
  output logic [XLEN-1:0] dmem_addr, dmem_wdata,
  input  logic            dmem_ready,
  input  logic [XLEN-1:0] dmem_rdata,
  output logic            ret_valid, ret_we,
  output logic [XLEN-1:0] ret_pc, ret_data,
  output logic [31:0]     ret_instr,
  output logic [4:0]      ret_rd
);
  localparam int RW = $clog2(NREG);

  typedef struct packed {
    logic            valid, add, sub, addi, lw, sw, beq, we;
    logic [4:0]      rd, rs1, rs2;
    logic [XLEN-1:0] pc, imm;
    logic [31:0]     instr;
  } ctl_t;

  // ---------------- pipeline registers ----------------
  logic [XLEN-1:0] pc;
  logic            ifid_valid;
  logic [XLEN-1:0] ifid_pc;
  logic [31:0]     ifid_instr;
  ctl_t            idex, exmem, memwb;
  logic [XLEN-1:0] idex_a, idex_b, exmem_alu, exmem_b, memwb_data;
  logic [XLEN-1:0] rf [NREG];

  // ---------------- ID ----------------
  ctl_t id;
  logic [31:0] imm32;
  logic        use_rs1, use_rs2;
  always_comb begin
    logic [6:0] opc; logic [2:0] f3; logic [6:0] f7;
    logic       rd_ok, r1_ok, r2_ok;
    opc = ifid_instr[6:0]; f3 = ifid_instr[14:12]; f7 = ifid_instr[31:25];
    id = '0;
    id.valid = ifid_valid;  id.pc = ifid_pc;  id.instr = ifid_instr;
    id.rd = ifid_instr[11:7]; id.rs1 = ifid_instr[19:15]; id.rs2 = ifid_instr[24:20];
    rd_ok = int'(id.rd) < NREG; r1_ok = int'(id.rs1) < NREG; r2_ok = int'(id.rs2) < NREG;
    id.add  = opc == 7'b0110011 && f3 == 0 && f7 == 7'h00 && rd_ok && r1_ok && r2_ok;
    id.sub  = opc == 7'b0110011 && f3 == 0 && f7 == 7'h20 && rd_ok && r1_ok && r2_ok;
    id.addi = opc == 7'b0010011 && f3 == 0 && rd_ok && r1_ok;
    id.lw   = opc == 7'b0000011 && f3 == 3'b010 && rd_ok && r1_ok;
    id.sw   = opc == 7'b0100011 && f3 == 3'b010 && r1_ok && r2_ok;
    id.beq  = opc == 7'b1100011 && f3 == 0 && r1_ok && r2_ok;
    id.we   = (id.add | id.sub | id.addi | id.lw) && id.rd != 0;
    if (id.sw)       imm32 = {{20{ifid_instr[31]}}, ifid_instr[31:25], ifid_instr[11:7]};
    else if (id.beq) imm32 = {{20{ifid_instr[31]}}, ifid_instr[7], ifid_instr[30:25], ifid_instr[11:8], 1'b0};
    else             imm32 = {{20{ifid_instr[31]}}, ifid_instr[31:20]};
    id.imm  = XLEN'(imm32);
    use_rs1 = id.add | id.sub | id.addi | id.lw | id.sw | id.beq;
    use_rs2 = id.add | id.sub | id.sw | id.beq;
  end

  // register read, with write-through from WB
  wire [XLEN-1:0] id_a = (memwb.valid && memwb.we && memwb.rd == id.rs1) ? memwb_data : rf[id.rs1[RW-1:0]];
  wire [XLEN-1:0] id_b = (memwb.valid && memwb.we && memwb.rd == id.rs2) ? memwb_data : rf[id.rs2[RW-1:0]];

  // ---------------- hazards ----------------
  wire stall_mem = dmem_req && !dmem_ready;
  wire load_use  = idex.valid && idex.lw && idex.we && ifid_valid &&
                   ((use_rs1 && id.rs1 == idex.rd) || (use_rs2 && id.rs2 == idex.rd));

  // ---------------- EX ----------------
  wire fwd_mem_a = exmem.valid && exmem.we && !exmem.lw && exmem.rd == idex.rs1;
  wire fwd_mem_b = exmem.valid && exmem.we && !exmem.lw && exmem.rd == idex.rs2;
  wire fwd_wb_a  = memwb.valid && memwb.we && memwb.rd == idex.rs1;
  wire fwd_wb_b  = memwb.valid && memwb.we && memwb.rd == idex.rs2;
  wire [XLEN-1:0] a = fwd_mem_a ? exmem_alu : fwd_wb_a ? memwb_data : idex_a;
  wire [XLEN-1:0] b = fwd_mem_b ? exmem_alu : fwd_wb_b ? memwb_data : idex_b;

  wire [XLEN-1:0] alu = idex.add ? a + b : idex.sub ? a - b : a + idex.imm;
  wire equal = (`BUG == 1) ? (a[XLEN-2:0] == b[XLEN-2:0])     // BUG 1: top bit ignored
                           : (a == b);
  wire flush = idex.valid && idex.beq && equal && !stall_mem;

  // ---------------- MEM ----------------
  assign dmem_req   = exmem.valid && (exmem.lw || exmem.sw);
  assign dmem_we    = exmem.sw;
  assign dmem_addr  = exmem_alu;
  assign dmem_wdata = exmem_b;
  assign imem_addr  = pc;

  // ---------------- WB / retire ----------------
  assign ret_valid = memwb.valid;
  assign ret_pc    = memwb.pc;
  assign ret_instr = memwb.instr;
  assign ret_we    = memwb.valid && memwb.we;
  assign ret_rd    = memwb.rd;
  assign ret_data  = memwb_data;

  always_ff @(posedge clk) begin
    if (!rst_n) begin
      pc <= '0; ifid_valid <= 0; ifid_pc <= '0; ifid_instr <= '0;
      idex <= '0; exmem <= '0; memwb <= '0;
      idex_a <= '0; idex_b <= '0; exmem_alu <= '0; exmem_b <= '0; memwb_data <= '0;
      for (int i = 0; i < NREG; i++) rf[i] <= '0;
    end else begin
      if (ret_we) rf[memwb.rd[RW-1:0]] <= memwb_data;

      if (stall_mem) begin
        memwb <= '0;                                   // nothing completes while waiting
        // the producer in WB leaves now, so EX must keep the forwarded values
        if (`BUG != 2) begin idex_a <= a; idex_b <= b; end   // BUG 2: values are lost
      end else begin
        memwb      <= exmem;
        memwb_data <= exmem.lw ? dmem_rdata : exmem_alu;
        exmem      <= idex;
        exmem_alu  <= alu;
        exmem_b    <= b;
        if (flush) begin
          pc <= idex.pc + idex.imm; ifid_valid <= 0; idex <= '0;
        end else if (load_use) begin
          idex <= '0;                                  // bubble, IF and ID hold
        end else begin
          pc         <= pc + XLEN'(4);
          ifid_valid <= 1; ifid_pc <= pc; ifid_instr <= imem_rdata;
          idex       <= id; idex_a <= id_a; idex_b <= id_b;
        end
      end
    end
  end
endmodule
