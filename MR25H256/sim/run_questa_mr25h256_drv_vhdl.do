# mr25h256_top (VHDL-2008: mr25h256_drv + common/rtl/async/spi_exec) + MR25H256 modeli: Questa akışı
# Tasarım tamamen VHDL; yalnız testbench ve MR25H256 modeli Verilog.
# (Bu ortamda Questa yok; GHDL synth -> Icarus akışı koşuldu: run_mr25h256_drv_vhdl.sh.)
#
#   tb_mr25h256_drv: T01-T25 (SUBSET = 1: T01, T03-T06, T22-T26). Üç DUT örneği:
#   u_dut (TPU_US = 20, TRDP_US = 10), u_dutv (varsayılan, gerçek 400 us), u_dutn (kısa, DO_WAKE = false).
#   mixed-language generic override; DUT'lar VHDL entity mr25h256_top.
#
# Komut satırı:  cd sim ; vsim -c -do run_questa_mr25h256_drv_vhdl.do
# GUI:           cd sim ; vsim -do run_questa_mr25h256_drv_vhdl.do
# Timing köşeleri: T_V = 5.0 ve 25.0 (SCK düşen -> SO, model). NEG: T_V = 45.0 (beklenen BASARISIZ).
# SDI_DELAY alt kümesi: SDI_D = 1, SUBSET = 1.
#
# Not: testbench +define+QUESTA ile derlenir; iç sinyallere SignalSpy
# ($init_signal_spy / $signal_force) ile erişir, bu yüzden +acc gerekir.

quietly set T_V    5.0
quietly set SDI_D  0
quietly set SUBSET 0
quietly set RTL    ../rtl
quietly set CORE   ../../common/rtl/async
quietly set TB     ../tb
quietly set LIB    work_mr25h256_vhdl

if {[file exists $LIB]} { vdel -lib $LIB -all }
vlib $LIB
vmap work $LIB

# 1) Ortak SPI core (VHDL çevirisi, async reset)
vcom -2008 -work work $CORE/spi_exec_shiftreg.vhd
vcom -2008 -work work $CORE/spi_exec.vhd

# 2) Driver ve top (VHDL-2008)
vcom -2008 -work work $RTL/mr25h256_drv.vhd
vcom -2008 -work work $RTL/mr25h256_top.vhd

# 3) MR25H256 modeli ve testbench (Verilog / SystemVerilog sözdizimi)
vlog -sv -work work +define+QUESTA $TB/mr25h256_model.v $TB/tb_mr25h256_drv.v

# 4) Simülasyon
vsim -onfinish stop -voptargs=+acc -gT_V=$T_V -gSDI_D=$SDI_D -gSUBSET=$SUBSET work.tb_mr25h256_drv

if {![batch_mode]} {
  add wave -group sys /tb_mr25h256_drv/clk /tb_mr25h256_drv/rstn /tb_mr25h256_drv/start_c \
    /tb_mr25h256_drv/op_c /tb_mr25h256_drv/addr_c /tb_mr25h256_drv/len_c \
    /tb_mr25h256_drv/wr_data_c /tb_mr25h256_drv/wr_valid_c /tb_mr25h256_drv/wr_ready_0 \
    /tb_mr25h256_drv/rd_data_0 /tb_mr25h256_drv/rd_valid_0 /tb_mr25h256_drv/rd_last_0 \
    /tb_mr25h256_drv/ready_0 /tb_mr25h256_drv/busy_0 /tb_mr25h256_drv/done_0 \
    /tb_mr25h256_drv/err_0 /tb_mr25h256_drv/err_code_0 /tb_mr25h256_drv/sr_rdata_0
  add wave -group spi /tb_mr25h256_drv/cs_0 /tb_mr25h256_drv/sck_0 /tb_mr25h256_drv/mosi_0 \
    /tb_mr25h256_drv/miso_0 /tb_mr25h256_drv/wp_0 /tb_mr25h256_drv/hold_0
  add wave -group drv /tb_mr25h256_drv/u_dut/u_drv/state /tb_mr25h256_drv/u_dut/u_drv/pk_st \
    /tb_mr25h256_drv/u_dut/u_drv/pk_idx /tb_mr25h256_drv/u_dut/u_drv/pk_kind \
    /tb_mr25h256_drv/u_dut/u_drv/rem_w /tb_mr25h256_drv/u_dut/u_drv/exp_cnt \
    /tb_mr25h256_drv/u_dut/u_drv/wr_left /tb_mr25h256_drv/u_dut/u_drv/prog_cnt \
    /tb_mr25h256_drv/u_dut/u_drv/stall_cnt /tb_mr25h256_drv/u_dut/core_rst
  add wave -group model /tb_mr25h256_drv/u_mem/bitcnt /tb_mr25h256_drv/u_mem/opc \
    /tb_mr25h256_drv/u_mem/sr /tb_mr25h256_drv/u_mem/viol_t /tb_mr25h256_drv/u_mem/n_frames
}

run -all
