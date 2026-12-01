# mr25h256_test_top (VHDL-2008: mr25h256_test_pattern + mr25h256_top + common/rtl/async/spi_exec)
# + MR25H256 modeli: Questa akışı. Tasarım tamamen VHDL; testbench ve model Verilog.
# (Bu ortamda Questa yok; GHDL synth -> Icarus akışı koşuldu: run_mr25h256_test_vhdl.sh.)
#
#   tb_mr25h256_test: T30-T46 (+ T31b). Üç DUT örneği (mixed-language generic override):
#   u_a varsayılan (USE_CFG_PORTS = false, gerçek tPU/tRDP), u_b (USE_CFG_PORTS = 1, TPU 20 / TRDP 10 us),
#   u_c (u_b + STATUS_FIX = 1, HAS_BYPASS = 0, BURST = 100).
#
# Komut satırı:  cd sim ; vsim -c -do run_questa_mr25h256_test_vhdl.do
# Timing köşeleri: T_V = 5.0 ve 25.0. NEG: T_V = 45.0 ve -gNEG=1 (beklenen BASARISIZ).
# Not: +define+QUESTA ile derlenir; core takılması enjeksiyonu $signal_force ile (+acc gerekir).

quietly set T_V    5.0
quietly set SDI_D  0
quietly set RTL    ../rtl
quietly set CORE   ../../common/rtl/async
quietly set TB     ../tb
quietly set LIB    work_mr25h256_test

if {[file exists $LIB]} { vdel -lib $LIB -all }
vlib $LIB
vmap work $LIB

vcom -2008 -work work $CORE/spi_exec_shiftreg.vhd
vcom -2008 -work work $CORE/spi_exec.vhd
vcom -2008 -work work $RTL/mr25h256_drv.vhd
vcom -2008 -work work $RTL/mr25h256_top.vhd
vcom -2008 -work work $RTL/mr25h256_test_pattern.vhd
vcom -2008 -work work $RTL/mr25h256_test_top.vhd
vlog -sv -work work +define+QUESTA $TB/mr25h256_model.v $TB/tb_mr25h256_test.v

vsim -onfinish stop -voptargs=+acc -gT_V=$T_V -gSDI_D=$SDI_D work.tb_mr25h256_test

if {![batch_mode]} {
  add wave -group test /tb_mr25h256_test/clk /tb_mr25h256_test/sel /tb_mr25h256_test/start_c \
    /tb_mr25h256_test/stop_c /tb_mr25h256_test/mode_c /tb_mr25h256_test/psel_c \
    /tb_mr25h256_test/busy_b /tb_mr25h256_test/done_b /tb_mr25h256_test/phase_b \
    /tb_mr25h256_test/c_pass_b /tb_mr25h256_test/c_fail_b /tb_mr25h256_test/test_result_b \
    /tb_mr25h256_test/test_err_b /tb_mr25h256_test/drv_err_b
  add wave -group fsm /tb_mr25h256_test/u_b/u_test/state /tb_mr25h256_test/u_b/u_test/step \
    /tb_mr25h256_test/u_b/u_test/pat_r /tb_mr25h256_test/u_b/u_test/gen_addr \
    /tb_mr25h256_test/u_b/u_test/lfsr /tb_mr25h256_test/u_b/u_test/rg_left
  add wave -group spi /tb_mr25h256_test/cs_b /tb_mr25h256_test/sck_b /tb_mr25h256_test/mosi_b /tb_mr25h256_test/miso_b
}

run -all
