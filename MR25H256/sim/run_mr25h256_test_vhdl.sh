#!/usr/bin/env bash
# mr25h256_test_top (VHDL: mr25h256_test_pattern + mr25h256_top + common spi_exec) + MR25H256 modeli:
# test pattern IP senaryo testleri T30-T46.
#   GHDL ile analiz, ghdl --synth ile Verilog netlist, Icarus ile simülasyon.
#   ./run_mr25h256_test_vhdl.sh [T_V] [SDI_DELAY] [RTL_DIR]      (NEG=1: negatif köşe bilgisi)
#     T_V      : model SCK düşen -> SO gecikmesi, ns (tV + kart; varsayılan 5.0)
#     SDI_DELAY: core MISO örnekleme gecikmesi (0..3; varsayılan 0)
#     RTL_DIR  : kaynak klasörü (mutation için; varsayılan ../rtl)
# Üç netlist (modül adlarına sonek):
#   _a varsayılan generic'ler (USE_CFG_PORTS=false, DEF 0/32768, gerçek tPU/tRDP 400 us)
#   _b USE_CFG_PORTS=true, TPU_US=20, TRDP_US=10
#   _c _b + STATUS_FIX=true, HAS_BYPASS=false, BURST=100
# Başarıda "SONUC: BASARILI" ve exit 0; aksi halde exit 1.
set -e
cd "$(dirname "$0")"
TV=${1:-5.0}; SD=${2:-0}; RTL=${3:-../rtl}
TPU_S=20; TRDP_S=10
CORE=../../common/rtl/async
B=$(mktemp -d build_XXXXXX)
trap 'rm -rf $B' EXIT
ghdl -a --std=08 --workdir=$B $CORE/spi_exec_shiftreg.vhd $CORE/spi_exec.vhd \
  $RTL/mr25h256_drv.vhd $RTL/mr25h256_top.vhd $RTL/mr25h256_test_pattern.vhd $RTL/mr25h256_test_top.vhd
ghdl --synth --std=08 --workdir=$B -gSDI_DELAY=$SD --out=verilog mr25h256_test_top > $B/net_a.v
ghdl --synth --std=08 --workdir=$B -gSDI_DELAY=$SD -gUSE_CFG_PORTS=true -gTPU_US=$TPU_S -gTRDP_US=$TRDP_S \
  --out=verilog mr25h256_test_top > $B/net_b.v
ghdl --synth --std=08 --workdir=$B -gSDI_DELAY=$SD -gUSE_CFG_PORTS=true -gTPU_US=$TPU_S -gTRDP_US=$TRDP_S \
  -gSTATUS_FIX=true -gHAS_BYPASS=false -gBURST=100 --out=verilog mr25h256_test_top > $B/net_c.v
for x in a b c; do
python3 -I - $B/net_$x.v $x <<'PY'
import re,sys
p,sfx=sys.argv[1],sys.argv[2]; s=open(p).read()
for m in set(re.findall(r'^module\s+(\w+)',s,re.M)):
    s=re.sub(r'\b'+m+r'\b', m+'_'+sfx, s)
open(p,'w').write(s)
PY
done
iverilog -g2012 -o $B/tb.vvp -s tb_mr25h256_test -Ptb_mr25h256_test.T_V=$TV -Ptb_mr25h256_test.SDI_D=$SD \
  -Ptb_mr25h256_test.TPU_S=$TPU_S -Ptb_mr25h256_test.TRDP_S=$TRDP_S -Ptb_mr25h256_test.NEG=${NEG:-0} \
  ../tb/tb_mr25h256_test.v $B/net_a.v $B/net_b.v $B/net_c.v ../tb/mr25h256_model.v
vvp -n $B/tb.vvp | tee $B/out.txt
grep -q "SONUC: BASARILI" $B/out.txt
