clear -all
set defs [list +define+FORMAL +define+XLEN=8 +define+NREG=4 +define+BUG=$::env(BUG)]
if {$::env(NOWAIT) == 1} { lappend defs +define+NOWAIT }
# formal coverage: if your version rejects the check_cov lines, see 'help check_cov'
check_cov -init
analyze -sv12 {*}$defs rtl/rv_core.sv formal/rv_checker.sv formal/rv_bind.sv
elaborate -top rv_core
clock clk
reset -expression {!rst_n}
set_prove_time_limit 1800s
prove -all
report
report -file fpv_nowait$::env(NOWAIT)_bug$::env(BUG).rpt -force
check_cov -measure
check_cov -report
