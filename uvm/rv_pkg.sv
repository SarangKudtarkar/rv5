package rv_pkg;
  import uvm_pkg::*;
  `include "uvm_macros.svh"

  typedef enum {K_ADD, K_SUB, K_ADDI, K_LW, K_SW, K_BEQ} kind_e;
  localparam logic [31:0] NOP = 32'h0000_0013;

  // ---------------- one random instruction ----------------
  class rv_instr extends uvm_object;
    `uvm_object_utils(rv_instr)
    rand kind_e    kind;
    rand bit [4:0] rd, rs1, rs2;
    rand int       imm;
    constraint c_kind { kind dist {K_ADD := 2, K_SUB := 2, K_ADDI := 3, K_LW := 3, K_SW := 2, K_BEQ := 2}; }
    constraint c_regs {      // mostly x0-x7 so dependencies are frequent, sometimes x8-x31
      rd  dist {[0:7] :/ 90, [8:31] :/ 10};
      rs1 dist {[0:7] :/ 90, [8:31] :/ 10};
      rs2 dist {[0:7] :/ 90, [8:31] :/ 10};
    }
    constraint c_imm  {
      (kind == K_ADDI) -> imm dist {-2048 := 1, -1 := 2, 0 := 2, 1 := 2, 2047 := 1, [-2047:2046] :/ 4};
      (kind inside {K_LW, K_SW}) -> (imm inside {[0:28]} && imm % 4 == 0);         // any base register
      (kind == K_BEQ) -> imm inside {8, 12, 16};          // forward only, so programs end
    }
    constraint c_beq  { (kind == K_BEQ) -> (rs2 == rs1) dist {1 := 4, 0 := 6}; }
    function new(string name = "rv_instr"); super.new(name); endfunction

    function logic [31:0] encode();
      logic [11:0] i = imm[11:0];
      logic [12:0] b = imm[12:0];
      case (kind)
        K_ADD:  return {7'h00, rs2, rs1, 3'b000, rd, 7'b0110011};
        K_SUB:  return {7'h20, rs2, rs1, 3'b000, rd, 7'b0110011};
        K_ADDI: return {i, rs1, 3'b000, rd, 7'b0010011};
        K_LW:   return {i, rs1, 3'b010, rd, 7'b0000011};
        K_SW:   return {i[11:5], rs2, rs1, 3'b010, i[4:0], 7'b0100011};
        default: return {b[12], b[10:5], rs2, rs1, 3'b000, b[4:1], b[11], 7'b1100011};
      endcase
    endfunction
  endclass

  // ---------------- a program ----------------
  class rv_prog extends uvm_sequence_item;
    `uvm_object_utils(rv_prog)
    logic [31:0] words[$];
    function new(string name = "rv_prog"); super.new(name); endfunction
  endclass

  class rv_random_seq extends uvm_sequence #(rv_prog);
    `uvm_object_utils(rv_random_seq)
    int unsigned length = 200;
    function new(string name = "rv_random_seq"); super.new(name); endfunction
    task body();
      rv_prog p = rv_prog::type_id::create("p");
      rv_instr it = rv_instr::type_id::create("it");
      start_item(p);
      repeat (length) begin
        if ($urandom_range(99) < 5)
          p.words.push_back({25'($urandom), $urandom_range(1) ? 7'b0001111 : 7'b0001100});  // unsupported: NOP
        else begin
          if (!it.randomize()) `uvm_fatal("RAND", "randomize failed")
          p.words.push_back(it.encode());
        end
      end
      finish_item(p);
    endtask
  endclass

  // Directed: build 0x8000_0000 by doubling, then BEQ against x0 must NOT be taken
  class rv_beq_msb_seq extends rv_random_seq;
    `uvm_object_utils(rv_beq_msb_seq)
    function new(string name = "rv_beq_msb_seq"); super.new(name); endfunction
    task body();
      rv_prog p = rv_prog::type_id::create("p");
      rv_instr it = rv_instr::type_id::create("it");
      start_item(p);
      it.kind = K_ADDI; it.rd = 1; it.rs1 = 0; it.imm = 1; p.words.push_back(it.encode());
      it.kind = K_ADD;  it.rd = 1; it.rs1 = 1; it.rs2 = 1;
      repeat (31) p.words.push_back(it.encode());
      it.kind = K_BEQ;  it.rs1 = 1; it.rs2 = 0; it.imm = 8;  p.words.push_back(it.encode());
      it.kind = K_ADDI; it.rd = 2; it.rs1 = 0; it.imm = 5;   p.words.push_back(it.encode());
      p.words.push_back(NOP);
      finish_item(p);
    endtask
  endclass

  // ---------------- driver: loads the program, runs reset, answers the data bus ----------------
  class rv_driver extends uvm_driver #(rv_prog);
    `uvm_component_utils(rv_driver)
    virtual rv_if vif;
    int unsigned max_wait = 5;
    logic [31:0] dmem [logic [31:0]];
    function new(string name, uvm_component parent); super.new(name, parent); endfunction

    function void build_phase(uvm_phase phase);
      super.build_phase(phase);
      if (!uvm_config_db#(virtual rv_if)::get(this, "", "vif", vif)) `uvm_fatal("VIF", "no interface")
      void'($value$plusargs("MAXWAIT=%d", max_wait));
    endfunction

    task run_phase(uvm_phase phase);
      rv_prog p;
      seq_item_port.get_next_item(p);
      for (int i = 0; i < 256; i++) vif.imem[i] = (i < p.words.size()) ? p.words[i] : NOP;
      vif.rst_n <= 0;
      repeat (3) @(negedge vif.clk);
      vif.rst_n <= 1;
      fork
        serve_memory();
      join_none
      if (p.words.size() > 100) begin                // one reset in the middle of a long program
        do @(vif.mon_cb); while (!(vif.mon_cb.ret_valid === 1'b1 && vif.mon_cb.ret_pc >= 600));
        @(negedge vif.clk); vif.rst_n <= 0;
        repeat (3) @(negedge vif.clk);
        vif.rst_n <= 1;
      end
      // the program is finished once an instruction past its end retires
      do @(vif.mon_cb); while (!(vif.mon_cb.ret_valid === 1'b1 && vif.mon_cb.ret_pc >= 4 * p.words.size()));
      seq_item_port.item_done();
    endtask

    task serve_memory();
      int unsigned wait_left = 0;
      bit busy = 0;
      forever begin
        @(negedge vif.clk);
        vif.dmem_ready = 0;
        vif.dmem_rdata = $urandom;                      // garbage while not ready
        if (vif.rst_n !== 1'b1) begin busy = 0; continue; end
        if (vif.dmem_req === 1'b1) begin
          if (!busy) begin busy = 1; wait_left = $urandom_range(max_wait, 0); end
          if (wait_left == 0) begin
            busy = 0;
            vif.dmem_ready = 1;
            if (vif.dmem_we) dmem[vif.dmem_addr] = vif.dmem_wdata;
            else begin                                   // unwritten memory holds random data
              if (!dmem.exists(vif.dmem_addr)) dmem[vif.dmem_addr] = $urandom;
              vif.dmem_rdata = dmem[vif.dmem_addr];
            end
          end else wait_left--;
        end
      end
    endtask
  endclass

  // ---------------- monitor ----------------
  class rv_retire extends uvm_sequence_item;
    `uvm_object_utils(rv_retire)
    logic [31:0] pc, instr, exp_instr, data, maddr, mwdata, mrdata;
    logic [4:0]  rd;
    bit          we, mem, mwe, after_reset;
    int          waits;
    function new(string name = "rv_retire"); super.new(name); endfunction
  endclass

  class rv_monitor extends uvm_monitor;
    `uvm_component_utils(rv_monitor)
    virtual rv_if vif;
    uvm_analysis_port #(rv_retire) ap;
    function new(string name, uvm_component parent); super.new(name, parent); endfunction
    function void build_phase(uvm_phase phase);
      super.build_phase(phase);
      ap = new("ap", this);
      if (!uvm_config_db#(virtual rv_if)::get(this, "", "vif", vif)) `uvm_fatal("VIF", "no interface")
    endfunction

    task run_phase(uvm_phase phase);
      bit mem = 0, mwe = 0, seen_reset = 0;
      logic [31:0] maddr, mwdata, mrdata;
      int waits = 0, done_waits = 0;
      forever begin
        @(vif.mon_cb);
        if (vif.mon_cb.rst_n !== 1'b1) begin mem = 0; waits = 0; seen_reset = 1; continue; end
        if (vif.mon_cb.ret_valid === 1'b1) begin
          rv_retire r = rv_retire::type_id::create("r");
          r.pc = vif.mon_cb.ret_pc;   r.instr = vif.mon_cb.ret_instr;
          r.exp_instr = vif.imem[r.pc[9:2]];
          r.we = vif.mon_cb.ret_we;   r.rd = vif.mon_cb.ret_rd;  r.data = vif.mon_cb.ret_data;
          r.mem = mem; r.mwe = mwe;   r.maddr = maddr; r.mwdata = mwdata; r.mrdata = mrdata;
          r.waits = done_waits;
          r.after_reset = seen_reset; seen_reset = 0;
          ap.write(r);
        end
        mem = 0;
        if (vif.mon_cb.dmem_req === 1'b1) begin
          if (vif.mon_cb.dmem_ready === 1'b1) begin
            mem = 1; mwe = vif.mon_cb.dmem_we; maddr = vif.mon_cb.dmem_addr;
            mwdata = vif.mon_cb.dmem_wdata; mrdata = vif.mon_cb.dmem_rdata;
            done_waits = waits; waits = 0;
          end else waits++;
        end
      end
    endtask
  endclass

  // ---------------- scoreboard with reference model ----------------
  class rv_scoreboard extends uvm_subscriber #(rv_retire);
    `uvm_component_utils(rv_scoreboard)
    logic [31:0] regs[32], pc = 0;
    int checked = 0, errors = 0;
    function new(string name, uvm_component parent);
      super.new(name, parent);
      foreach (regs[i]) regs[i] = 0;
    endfunction

    function void fail(string msg, rv_retire t);
      errors++;
      if (errors <= 10) `uvm_error("SCB", $sformatf("%s  pc=%h instr=%h", msg, t.pc, t.instr))
    endfunction

    function void write(rv_retire t);
      logic [31:0] i = t.instr, a, b, imm_i, imm_s, imm_b, res, next;
      bit writes = 0, is_mem = 0;
      if (t.after_reset) begin foreach (regs[k]) regs[k] = 0; pc = 0; end
      a = regs[i[19:15]]; b = regs[i[24:20]];
      imm_i = {{20{i[31]}}, i[31:20]};
      imm_s = {{20{i[31]}}, i[31:25], i[11:7]};
      imm_b = {{20{i[31]}}, i[7], i[30:25], i[11:8], 1'b0};
      next = t.pc + 4;
      checked++;
      if (t.pc !== pc)          fail($sformatf("wrong PC, expected %h", pc), t);
      if (t.instr !== t.exp_instr) fail("retired instruction differs from program", t);
      case (i[6:0])
        7'b0110011: begin writes = 1; res = i[30] ? a - b : a + b; end
        7'b0010011: begin writes = 1; res = a + imm_i; end
        7'b0000011: begin writes = 1; is_mem = 1; res = t.mrdata;
                          if (t.mwe || t.maddr !== a + imm_i) fail("bad load access", t); end
        7'b0100011: begin is_mem = 1;
                          if (!t.mwe || t.maddr !== a + imm_s || t.mwdata !== b)
                            fail($sformatf("bad store, expected [%h]=%h", a + imm_s, b), t); end
        7'b1100011: if (a == b) next = t.pc + imm_b;
        default: ;
      endcase
      if (t.mem != is_mem) fail("missing or extra memory access", t);
      if (writes && i[11:7] != 0) begin
        if (!t.we || t.rd !== i[11:7] || t.data !== res)
          fail($sformatf("wrong result, expected x%0d=%h got %h", i[11:7], res, t.data), t);
        regs[i[11:7]] = res;
      end else if (t.we) fail("unexpected register write", t);
      pc = next;
    endfunction

    function void check_phase(uvm_phase phase);
      if (checked == 0) `uvm_error("SCB", "nothing was checked")
    endfunction
    function void report_phase(uvm_phase phase);
      `uvm_info("SCB", $sformatf("instructions checked=%0d errors=%0d", checked, errors), UVM_NONE)
    endfunction
  endclass

  // ---------------- functional coverage ----------------
  class rv_coverage extends uvm_subscriber #(rv_retire);
    `uvm_component_utils(rv_coverage)
    kind_e kind;
    bit    dep1, dep2, taken, x0;
    int    waits;
    logic [4:0]  rd1 = 0, rd2 = 0;
    logic [31:0] prev_beq_next = 0, prev_pc = 0;
    bit          prev_beq = 0;

    covergroup cg;
      option.per_instance = 1;
      cp_kind:  coverpoint kind;
      cp_dep1:  coverpoint dep1;          // needs result of the previous instruction
      cp_dep2:  coverpoint dep2;          // needs result of the one before that
      cp_x0:    coverpoint x0;
      x_dep1:   cross cp_kind, cp_dep1;
      x_dep2:   cross cp_kind, cp_dep2;
    endgroup
    covergroup cg_mem;
      option.per_instance = 1;
      cp_kind:  coverpoint kind  { bins lw = {K_LW}; bins sw = {K_SW}; }
      cp_waits: coverpoint waits { bins zero = {0}; bins one = {1}; bins few = {[2:3]}; bins many = {[4:$]}; }
      x_wait:   cross cp_kind, cp_waits;
    endgroup
    covergroup cg_br;
      option.per_instance = 1;
      cp_taken: coverpoint taken;
    endgroup

    function new(string name, uvm_component parent);
      super.new(name, parent);
      cg = new(); cg_mem = new(); cg_br = new();
    endfunction

    function void write(rv_retire t);
      logic [31:0] i = t.instr;
      bit use1, use2;
      if (t.after_reset) begin rd1 = 0; rd2 = 0; prev_beq = 0; end
      if (prev_beq) begin taken = (t.pc != prev_pc + 4); cg_br.sample(); end
      if (i[6:0] inside {7'b0001111, 7'b0001100}) begin rd2 = rd1; rd1 = 0; prev_beq = 0; return; end
      case (i[6:0])
        7'b0110011: kind = i[30] ? K_SUB : K_ADD;
        7'b0010011: kind = K_ADDI;
        7'b0000011: kind = K_LW;
        7'b0100011: kind = K_SW;
        default:    kind = K_BEQ;
      endcase
      use1 = 1;
      use2 = kind inside {K_ADD, K_SUB, K_SW, K_BEQ};
      dep1 = (rd1 != 0) && ((use1 && i[19:15] == rd1) || (use2 && i[24:20] == rd1));
      dep2 = (rd2 != 0) && ((use1 && i[19:15] == rd2) || (use2 && i[24:20] == rd2));
      x0   = (kind inside {K_ADD, K_SUB, K_ADDI, K_LW}) && i[11:7] == 0;
      waits = t.waits;
      cg.sample();
      if (kind inside {K_LW, K_SW}) cg_mem.sample();
      rd2 = rd1; rd1 = t.we ? t.rd : 0;
      prev_beq = (kind == K_BEQ); prev_pc = t.pc;
    endfunction

    function void report_phase(uvm_phase phase);
      `uvm_info("COV", $sformatf("instr=%.1f%% mem_wait=%.1f%% branch=%.1f%%",
                cg.get_inst_coverage(), cg_mem.get_inst_coverage(), cg_br.get_inst_coverage()), UVM_NONE)
    endfunction
  endclass

  // ---------------- agent, env, tests ----------------
  class rv_agent extends uvm_agent;
    `uvm_component_utils(rv_agent)
    uvm_sequencer #(rv_prog) sqr;
    rv_driver drv;
    rv_monitor mon;
    function new(string name, uvm_component parent); super.new(name, parent); endfunction
    function void build_phase(uvm_phase phase);
      super.build_phase(phase);
      sqr = uvm_sequencer#(rv_prog)::type_id::create("sqr", this);
      drv = rv_driver::type_id::create("drv", this);
      mon = rv_monitor::type_id::create("mon", this);
    endfunction
    function void connect_phase(uvm_phase phase);
      drv.seq_item_port.connect(sqr.seq_item_export);
    endfunction
  endclass

  class rv_env extends uvm_env;
    `uvm_component_utils(rv_env)
    rv_agent agt;
    rv_scoreboard scb;
    rv_coverage cov;
    function new(string name, uvm_component parent); super.new(name, parent); endfunction
    function void build_phase(uvm_phase phase);
      super.build_phase(phase);
      agt = rv_agent::type_id::create("agt", this);
      scb = rv_scoreboard::type_id::create("scb", this);
      cov = rv_coverage::type_id::create("cov", this);
    endfunction
    function void connect_phase(uvm_phase phase);
      agt.mon.ap.connect(scb.analysis_export);
      agt.mon.ap.connect(cov.analysis_export);
    endfunction
  endclass

  class rv_random_test extends uvm_test;
    `uvm_component_utils(rv_random_test)
    rv_env env;
    function new(string name, uvm_component parent); super.new(name, parent); endfunction
    function void build_phase(uvm_phase phase);
      super.build_phase(phase);
      env = rv_env::type_id::create("env", this);
    endfunction
    virtual function rv_random_seq make_seq();
      return rv_random_seq::type_id::create("seq");
    endfunction
    task run_phase(uvm_phase phase);
      rv_random_seq seq = make_seq();
      phase.raise_objection(this);
      fork
        seq.start(env.agt.sqr);
        begin #200us; `uvm_fatal("TIMEOUT", "program did not finish") end
      join_any
      disable fork;
      phase.drop_objection(this);
    endtask
  endclass

  class rv_beq_msb_test extends rv_random_test;
    `uvm_component_utils(rv_beq_msb_test)
    function new(string name, uvm_component parent); super.new(name, parent); endfunction
    virtual function rv_random_seq make_seq();
      return rv_beq_msb_seq::type_id::create("seq");
    endfunction
  endclass
endpackage
