#!/usr/bin/env bash
# ANALIZ.md ölçümleri: önerilen MR25H256 paketlerinin spi_exec ile zamanlaması ve MISO penceresi.
#   ./run_olcum.sh            (CS_T = 0 ve 1 paket listesi, SDI_DELAY 0/1/2 için SO_DLY taraması)
# Core'a dokunmaz; netlist geçici klasörde üretilir.
set -e
cd "$(dirname "$0")"
C=../../../common/rtl/async
B=$(mktemp -d)
ghdl -a --std=08 --workdir=$B $C/spi_exec_shiftreg.vhd $C/spi_exec.vhd
for d in 00 01 10; do
  ghdl --synth --std=08 --workdir=$B -gNUM_OF_CS=1 -gDATA_WIDTH=8 -gDEFAULT_CLK_DIV=2 -gSDI_DELAY=$d \
    --out=verilog spi_exec > $B/net_$d.v
done
for t in 0 1; do
  iverilog -g2012 -o $B/m.vvp -Ptb_meas.CS_T=$t tb_meas.v $B/net_00.v
  vvp -n $B/m.vvp | grep -vE "finish"
done
echo "MISO penceresi (CS_T=1): SO_DLY = SCK düşen kenarı (FPGA pini) -> SO değişimi (FPGA pini)"
for d in 00 01 10; do
  echo " SDI_DELAY=$d"
  for s in 0 5 10 20 25 30 35 39 40 45 49 50 55 59 60; do
    iverilog -g2012 -o $B/m.vvp -Ptb_meas.CS_T=1 -Ptb_meas.MODE=1 -Ptb_meas.SO_DLY=$s.0 tb_meas.v $B/net_$d.v
    echo "  SO_DLY=$s ns -> $(vvp -n $B/m.vvp | grep RESULT)"
  done
done
rm -rf $B
