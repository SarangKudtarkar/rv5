// Small non-UVM random test. The bound rv_checker is the reference.
module tb_smoke;
  logic clk = 0;
  always #5 clk = ~clk;
  logic rst_n = 0, dmem_ready = 0, dmem_req, dmem_we, ret_valid, ret_we;
  logic [31:0] imem_addr, imem_rdata, dmem_addr, dmem_wdata, dmem_rdata = 0, ret_pc, ret_data, ret_instr;
  logic [4:0] ret_rd;
  logic [31:0] imem [0:255];
  logic [31:0] dmem [0:15];
  assign imem_rdata = imem[imem_addr[9:2]];
  rv_core dut (.*);

  function automatic logic [31:0] rnd_instr();
    logic [4:0] rd = 5'($urandom % 8), rs1 = 5'($urandom % 8), rs2 = 5'($urandom % 8);
    logic [11:0] imm = 12'($urandom), off = 12'(($urandom % 8) * 4);
    logic [12:0] br = 13'(8 + ($urandom % 3) * 4);
    case ($urandom % 14)
      0, 1:    return {7'h00, rs2, rs1, 3'b000, rd, 7'b0110011};
      2, 3:    return {7'h20, rs2, rs1, 3'b000, rd, 7'b0110011};
      4, 5, 6: return {imm, rs1, 3'b000, rd, 7'b0010011};
      7, 8, 9: return {off, 5'd0, 3'b010, rd, 7'b0000011};
      10, 11:  return {off[11:5], rs2, 5'd0, 3'b010, off[4:0], 7'b0100011};
      default: begin
        if ($urandom % 10 < 4) rs2 = rs1;
        return {br[12], br[10:5], rs2, rs1, 3'b000, br[4:1], br[11], 7'b1100011};
      end
    endcase
  endfunction

  int programs = 200, max_wait = 5, directed = 0, seed = 1, retired = 0, left = 0;
  bit busy = 0;

  initial begin
    void'($value$plusargs("PROGRAMS=%d", programs));
    void'($value$plusargs("MAXWAIT=%d", max_wait));
    void'($value$plusargs("DIRECTED=%d", directed));
    void'($value$plusargs("SEED=%d", seed));
    void'($urandom(seed));
    for (int p = 0; p < programs; p++) begin
      @(negedge clk); rst_n = 0; dmem_ready = 0; busy = 0;
      for (int i = 0; i < 256; i++) imem[i] = (i < 200) ? rnd_instr() : 32'h13;
      if (directed != 0) begin                    // same as the UVM directed test
        imem[0] = 32'h00100093;                                  // addi x1,x0,1
        for (int i = 1; i <= 31; i++) imem[i] = 32'h001080b3;    // add x1,x1,x1
        imem[32] = 32'h00008463;                                 // beq x1,x0,+8
        imem[33] = 32'h00500113;                                 // addi x2,x0,5
        for (int i = 34; i < 256; i++) imem[i] = 32'h13;
      end
      for (int i = 0; i < 16; i++) dmem[i] = 0;
      repeat (3) @(negedge clk);
      rst_n = 1;
      for (int c = 0; c < 4000; c++) begin
        @(negedge clk);
        dmem_ready = 0; dmem_rdata = $urandom;
        if (dmem_req) begin
          if (!busy) begin busy = 1; left = $urandom % (max_wait + 1); end
          if (left == 0) begin
            busy = 0; dmem_ready = 1;
            if (dmem_we) dmem[dmem_addr[5:2]] = dmem_wdata;
            else dmem_rdata = dmem[dmem_addr[5:2]];
          end else left--;
        end
        if (ret_valid) retired++;
        if (ret_valid && ret_pc >= 800) break;
      end
    end
    $display("SMOKE PASS: %0d instructions checked", retired);
    $finish;
  end
endmodule
