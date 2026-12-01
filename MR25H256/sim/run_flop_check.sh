#!/usr/bin/env bash
# Yapısal kontrol: mr25h256_top'u ghdl --synth ile netlist'e çevirir; bütün flop'ların
# "posedge clk or posedge <rst_n'den türeyen>" biçiminde olduğunu kontrol eder
# (düz posedge clk flop = 0, türetilmiş async reset = 0; core'da onaylı p_core_resetn yolu).
# (HI8436/sim/run_flop_check.sh'den uyarlandı.)
#   ./run_flop_check.sh [RTL_DIR] [DATA_WIDTH] [TOP]  (varsayılan ../rtl, 8, mr25h256_top;
#                                                       TOP = mr25h256_test_top: kart test top'u)
set -e
cd "$(dirname "$0")"
RTL=${1:-../rtl}; DW=${2:-8}; TOP=${3:-mr25h256_top}
CORE=../../common/rtl/async
B=$(mktemp -d flopchk_XXXXXX)
trap 'rm -rf $B' EXIT
ghdl -a --std=08 --workdir=$B $CORE/spi_exec_shiftreg.vhd $CORE/spi_exec.vhd \
  $RTL/mr25h256_drv.vhd $RTL/mr25h256_top.vhd $RTL/mr25h256_test_pattern.vhd $RTL/mr25h256_test_top.vhd
ghdl --synth --std=08 --workdir=$B -gDATA_WIDTH=$DW --out=verilog $TOP > $B/net.v
echo "always blokları (sensitivity, adet):"
grep -oE "always @\([^)]*\)" $B/net.v | sed -E 's/n[0-9]+_o/<net>/' | sort | uniq -c
echo "spi_wp_n / spi_hold_n sürücüsü (sabit '1' beklenir):"
grep -E "assign (spi_wp_n|spi_hold_n) " $B/net.v
set +e
python3 -I check_flops.py $B/net.v $TOP; rc=$?
python3 -I - $B/net.v $TOP <<'PY' || rc=1
# spi_wp_n / spi_hold_n: mr25h256_top modülünde assign/localparam zinciri sabit 1'b1'e çıkmalı
# (flop / mantık yok). TOP = mr25h256_test_top ise test_top pinleri u_mem'in pinlerine doğrudan bağlı olmalı.
import re,sys
src=open(sys.argv[1]).read(); top=sys.argv[2]
mods=dict((m.group(1),m.group(2)) for m in re.finditer(r'^module\s+(\w+)(.*?)^endmodule',src,re.M|re.S))
def chain(body,p):
    asg=dict(re.findall(r'(?:assign|localparam)\s+(\w+)\s*=\s*([^;]+);',body)); n=p; c=[p]
    while n in asg and re.fullmatch(r'\w+',asg[n].strip()): n=asg[n].strip(); c.append(n)
    return c, asg.get(n,'?').strip()
mt=[k for k in mods if k=='mr25h256_top' or k.startswith('mr25h256_top_')][0]
ok=True
for p in ('spi_wp_n','spi_hold_n'):
    c,v=chain(mods[mt],p); print(f'  {mt.split("_1")[0]}: {" <- ".join(c)} = {v}'); ok=ok and v=="1'b1"
    if top!='mr25h256_top' and top in mods:
        c2,_=chain(mods[top],p); last=c2[-1]
        conn=re.search(r'\.'+p+r'\((\w+)\)',mods[top])
        good = conn is not None and conn.group(1)==last
        print(f'  {top}: {" <- ".join(c2)} <- u_mem.{p}: {"EVET" if good else "HAYIR"}'); ok=ok and good
print('WP/HOLD sabit 1:', 'EVET' if ok else 'HAYIR'); sys.exit(0 if ok else 1)
PY
[ $rc -eq 0 ] && echo "SONUC: BASARILI" || echo "SONUC: BASARISIZ"
exit $rc
