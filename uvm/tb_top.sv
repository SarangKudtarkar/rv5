module tb_top;
  import uvm_pkg::*;
  import rv_pkg::*;
  logic clk = 0;
  always #5 clk = ~clk;
  rv_if vif (clk);

  rv_core #(.XLEN(32), .NREG(32)) dut (
    .clk, .rst_n(vif.rst_n),
    .imem_addr(vif.imem_addr), .imem_rdata(vif.imem_rdata),
    .dmem_req(vif.dmem_req), .dmem_we(vif.dmem_we), .dmem_addr(vif.dmem_addr),
    .dmem_wdata(vif.dmem_wdata), .dmem_ready(vif.dmem_ready), .dmem_rdata(vif.dmem_rdata),
    .ret_valid(vif.ret_valid), .ret_we(vif.ret_we), .ret_pc(vif.ret_pc),
    .ret_data(vif.ret_data), .ret_instr(vif.ret_instr), .ret_rd(vif.ret_rd));

  initial begin
    uvm_config_db#(virtual rv_if)::set(null, "*", "vif", vif);
    run_test("rv_random_test");
  end
endmodule
