#!/usr/bin/env bash
# mr25h256_top (VHDL: mr25h256_drv + common spi_exec) + MR25H256 modeli: senaryo testleri T01-T26
#   GHDL ile analiz, ghdl --synth ile Verilog netlist, Icarus ile simülasyon.
#   ./run_mr25h256_drv_vhdl.sh [T_V] [SDI_DELAY] [SUBSET] [RTL_DIR]
#     T_V      : model SCK düşen -> SO gecikmesi, ns (tV + kart; varsayılan 5.0)
#     SDI_DELAY: core MISO örnekleme gecikmesi (0..3; varsayılan 0)
#     SUBSET   : 0 tam liste, 1 SDI_DELAY alt kümesi (T01, T03-T06, T22-T26)
#     RTL_DIR  : driver/top kaynak klasörü (mutation için; varsayılan ../rtl)
# Üç netlist: _s (TPU_US=20, TRDP_US=10), _v (varsayılan generic'ler, gerçek 400 us),
#   _n (kısa, DO_WAKE=false). Modül adlarına sonek eklenir (aynı core iki kez tanımlanmasın).
# Başarıda "SONUC: BASARILI" ve exit 0; aksi halde exit 1.
set -e
cd "$(dirname "$0")"
TV=${1:-5.0}; SD=${2:-0}; SUB=${3:-0}; RTL=${4:-../rtl}
TPU_S=20; TRDP_S=10
CORE=../../common/rtl/async
B=$(mktemp -d build_XXXXXX)
trap 'rm -rf $B' EXIT
ghdl -a --std=08 --workdir=$B $CORE/spi_exec_shiftreg.vhd $CORE/spi_exec.vhd \
  $RTL/mr25h256_drv.vhd $RTL/mr25h256_top.vhd
ghdl --synth --std=08 --workdir=$B -gSDI_DELAY=$SD -gTPU_US=$TPU_S -gTRDP_US=$TRDP_S \
  --out=verilog mr25h256_top > $B/net_s.v
ghdl --synth --std=08 --workdir=$B -gSDI_DELAY=$SD --out=verilog mr25h256_top > $B/net_v.v
ghdl --synth --std=08 --workdir=$B -gSDI_DELAY=$SD -gTPU_US=$TPU_S -gTRDP_US=$TRDP_S -gDO_WAKE=false \
  --out=verilog mr25h256_top > $B/net_n.v
for x in s v n; do
python3 -I - $B/net_$x.v $x <<'PY'
import re,sys
p,sfx=sys.argv[1],sys.argv[2]; s=open(p).read()
for m in set(re.findall(r'^module\s+(\w+)',s,re.M)):
    s=re.sub(r'\b'+m+r'\b', m+'_'+sfx, s)
open(p,'w').write(s)
PY
done
iverilog -g2012 -o $B/tb.vvp -s tb_mr25h256_drv -Ptb_mr25h256_drv.T_V=$TV -Ptb_mr25h256_drv.SDI_D=$SD \
  -Ptb_mr25h256_drv.SUBSET=$SUB -Ptb_mr25h256_drv.TPU_S=$TPU_S -Ptb_mr25h256_drv.TRDP_S=$TRDP_S \
  -Ptb_mr25h256_drv.NEG=${NEG:-0} \
  ../tb/tb_mr25h256_drv.v $B/net_s.v $B/net_v.v $B/net_n.v ../tb/mr25h256_model.v
vvp -n $B/tb.vvp | tee $B/out.txt
grep -q "SONUC: BASARILI" $B/out.txt
