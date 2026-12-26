bind rv_core rv_checker #(.XLEN(XLEN), .NREG(NREG)) u_chk (
  .clk, .rst_n, .imem_addr, .imem_rdata, .dmem_req, .dmem_we, .dmem_ready,
  .dmem_addr, .dmem_wdata, .dmem_rdata, .ret_valid, .ret_we, .ret_pc, .ret_data,
  .ret_instr, .ret_rd, .load_use(load_use), .flush(flush), .stall_mem(stall_mem),
  .fwd_mem(idex.valid && (fwd_mem_a || fwd_mem_b)),
  .fwd_wb(idex.valid && (fwd_wb_a || fwd_wb_b)));
