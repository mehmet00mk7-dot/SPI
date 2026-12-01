#!/usr/bin/env bash
# Yapısal kontrol: mr25h256_top'u ghdl --synth ile netlist'e çevirir; bütün flop'ların
# "posedge clk or posedge <rst_n'den türeyen>" biçiminde olduğunu kontrol eder
# (düz posedge clk flop = 0, türetilmiş async reset = 0; core'da onaylı p_core_resetn yolu).
# (HI8436/sim/run_flop_check.sh'den uyarlandı.)
#   ./run_flop_check.sh [RTL_DIR] [DATA_WIDTH]      (varsayılan ../rtl, 8)
set -e
cd "$(dirname "$0")"
RTL=${1:-../rtl}; DW=${2:-8}
CORE=../../common/rtl/async
B=$(mktemp -d flopchk_XXXXXX)
trap 'rm -rf $B' EXIT
ghdl -a --std=08 --workdir=$B $CORE/spi_exec_shiftreg.vhd $CORE/spi_exec.vhd \
  $RTL/mr25h256_drv.vhd $RTL/mr25h256_top.vhd
ghdl --synth --std=08 --workdir=$B -gDATA_WIDTH=$DW --out=verilog mr25h256_top > $B/net.v
echo "always blokları (sensitivity, adet):"
grep -oE "always @\([^)]*\)" $B/net.v | sed -E 's/n[0-9]+_o/<net>/' | sort | uniq -c
echo "spi_wp_n / spi_hold_n sürücüsü (sabit '1' beklenir):"
grep -E "assign (spi_wp_n|spi_hold_n) " $B/net.v
set +e
python3 -I check_flops.py $B/net.v mr25h256_top; rc=$?
python3 -I - $B/net.v <<'PY' || rc=1
# spi_wp_n / spi_hold_n: assign zinciri sabit 1'b1'e çıkmalı (flop / mantık yok)
import re,sys
s=open(sys.argv[1]).read()
top=s[s.index('module mr25h256_top'):]
asg=dict(re.findall(r'(?:assign|localparam)\s+(\w+)\s*=\s*([^;]+);',top))
ok=True
for p in ('spi_wp_n','spi_hold_n'):
    n=p; chain=[p]
    while n in asg and re.fullmatch(r'\w+',asg[n].strip()): n=asg[n].strip(); chain.append(n)
    v=asg.get(n,'?').strip(); print(f'  {" <- ".join(chain)} = {v}')
    ok = ok and v=="1'b1"
print('WP/HOLD sabit 1:', 'EVET' if ok else 'HAYIR'); sys.exit(0 if ok else 1)
PY
[ $rc -eq 0 ] && echo "SONUC: BASARILI" || echo "SONUC: BASARISIZ"
exit $rc
