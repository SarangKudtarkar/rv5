interface rv_if (input logic clk);
  logic        rst_n = 0;
  logic [31:0] imem_addr, imem_rdata;
  logic        dmem_req, dmem_we, dmem_ready = 0;
  logic [31:0] dmem_addr, dmem_wdata, dmem_rdata = 0;
  logic        ret_valid, ret_we;
  logic [31:0] ret_pc, ret_data, ret_instr;
  logic [4:0]  ret_rd;
  logic [31:0] imem [0:255];
  assign imem_rdata = imem[imem_addr[9:2]];

  clocking mon_cb @(posedge clk);
    default input #1step;
    input rst_n, dmem_req, dmem_we, dmem_ready, dmem_addr, dmem_wdata, dmem_rdata,
          ret_valid, ret_we, ret_pc, ret_data, ret_instr, ret_rd;
  endclocking
endinterface
