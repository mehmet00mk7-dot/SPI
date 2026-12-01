#!/usr/bin/env bash
# Test pattern IP mutation sanity check: rtl/ kopyasında mr25h256_test_pattern.vhd'ye bilerek küçük
# hatalar konur; tb_mr25h256_test her birini yakalamalı (SONUC: BASARISIZ). rtl/'ye dokunulmaz.
# Ayrıca N1: test IP'nin clocked process'leri SYNC reset'e çevrilir; T45 kalmalı, test_top flop
# kontrolü başarısız olmalı.
#   ./run_test_mutation.sh [T_V]      (varsayılan 25.0)   JOBS=n paralel koşu (varsayılan 4)
set -e
cd "$(dirname "$0")"
TV=${1:-25.0}; JOBS=${JOBS:-4}
M=$(mktemp -d tmut_XXXXXX)
[ -n "$KEEP" ] || trap 'rm -rf $M' EXIT
python3 -I - $M <<'PY'
import shutil, sys, re
root = sys.argv[1]
P = 'mr25h256_test_pattern.vhd'
muts = {
 # TM1: LFSR tap'i yanlış (s3 yerine s4)
 'TM1_lfsr_tap': [(P, "b := s(0) xor s(2) xor s(3) xor s(5);", "b := s(0) xor s(2) xor s(4) xor s(5);")],
 # TM2: okuma geçişinde generator bölge başına dönmüyor (yalnız yazma geçişinde)
 'TM2_gen_reset_yok': [(P, "            gen_addr <= a0_r;\n            lfsr     <= seed_r;",
                           "            if step_act(mode_r, step) = '0' then gen_addr <= a0_r; lfsr <= seed_r; end if;")],
 # TM3: uyuşmazlıkta c_fail artmıyor
 'TM3_c_fail_yok': [(P, "if cnt_fail /= (cnt_fail'range => '1') then cnt_fail <= cnt_fail + 1; end if;", "null;")],
 # TM4: FULL modda temizleme geçişleri yok (liste pattern'lerden sonra biter)
 'TM4_clear_yok': [(P, "          if idx <= 9 then return idx / 2 + 1; else return P_NONE; end if;",
                       "          if idx <= 7 then return idx / 2 + 1; else return P_NONE; end if;")],
 # TM5: P0 status kontrolü yok (status ne olursa olsun teste geçer)
 'TM5_p0_yok': [(P, "            elsif mem_sr_rdata = x\"00\" then\n              state <= T_NEXT;\n            elsif STATUS_FIX then",
                    "            elsif true then\n              state <= T_NEXT;\n            elsif STATUS_FIX then")],
 # TM6: stop yok sayılıyor
 'TM6_stop_yok': [(P, "      if state /= T_IDLE and stop = '1' then\n        stop_req <= '1';",
                      "      if false then\n        stop_req <= '1';")],
 # TM7: bypass mux test çalışırken de açık
 'TM7_bypass_her_zaman': [(P, "mux_ext <= '1' when HAS_BYPASS and bypass_sel = '1' and state = T_IDLE else '0';",
                              "mux_ext <= '1' when HAS_BYPASS and bypass_sel = '1' else '0';")],
 # TM8: first_fail her uyuşmazlıkta güncelleniyor (ilk değil son)
 'TM8_first_fail_son': [(P, "          if ff_seen = '0' then\n            ff_seen <= '1';",
                            "          if true then\n            ff_seen <= '1';")],
 # TM9: aralık kontrolü start + len = 32769'u kabul ediyor
 'TM9_cfg_siniri': [(P, "cfg_len = 0 or s > to_unsigned(32768, 17) then", "cfg_len = 0 or s > to_unsigned(32769, 17) then")],
 # TM11: karşılaştırıcı bit 7'yi maskeliyor
 'TM11_karsilastirici_bit7': [(P, "        if mem_rd_data = gen_data then", "        if mem_rd_data(6 downto 0) = gen_data(6 downto 0) then")],
 # TM10: ADDR pattern'inde üst byte xor'u yok
 'TM10_addr_pattern': [(P, "      when P_ADDR => gen_data <= std_logic_vector(gen_addr(7 downto 0)) xor\n                                 ('0' & std_logic_vector(gen_addr(14 downto 8)));",
                           "      when P_ADDR => gen_data <= std_logic_vector(gen_addr(7 downto 0));")],
}
for name, edits in muts.items():
    d = f'{root}/{name}'; shutil.copytree('../rtl', d)
    for f, a, b in edits:
        p = f'{d}/{f}'; s = open(p, encoding='utf-8').read()
        assert s.count(a) == 1, (name, a[:60]); open(p, 'w', encoding='utf-8').write(s.replace(a, b))
# N1: test IP sync reset kopyası
d = f'{root}/TN1_sync_reset'; shutil.copytree('../rtl', d)
p = f'{d}/{P}'; s = open(p, encoding='utf-8').read()
n = s.count("process (clk, rst_n)")
def conv(m):
    b = m.group(1)
    b = re.sub(r"(?m)^    if rst_n = '0' then$", "    if rising_edge(clk) then\n    if rst_n = '0' then", b)
    b = re.sub(r"(?m)^    elsif rising_edge\(clk\) then$", "    else", b)
    return "process (clk)" + b + "\n    end if;\n    end if;\n  end process"
s = re.sub(r"process \(clk, rst_n\)(.*?)\n    end if;\n  end process", conv, s, flags=re.S)
assert s.count("process (clk)") == n and n > 0
open(p, 'w', encoding='utf-8').write(s)
PY
ls $M | xargs -P $JOBS -I{} sh -c "./run_mr25h256_test_vhdl.sh $TV 0 $M/{} > $M/{}.log 2>&1; echo rc=\$? >> $M/{}.log"
./run_flop_check.sh $M/TN1_sync_reset 8 mr25h256_test_top > $M/TN1_flop.log 2>&1 || true
rc=0
for m in $(ls -d $M/*/ | xargs -n1 basename); do
  f=$(grep -E "^ *FAIL" $M/$m.log | sed -E 's/^ *FAIL +(T[0-9]+b?).*/\1/' | tr '\n' ' ')
  if grep -q "SONUC: BASARILI" $M/$m.log; then r="KACIRILDI"; rc=1; else r="YAKALANDI"; fi
  [ -z "$f" ] && { r="GECERSIZ (test calismadi)"; rc=1; tail -3 $M/$m.log; }
  echo "$m: MUTATION $r | kalan testler: ${f:--}"
  if [ "$m" = "TN1_sync_reset" ]; then
    echo "$f" | grep -q "T45" || { echo "   NEGATIF KONTROL: T45 sync reset kopyada GECTI"; rc=1; }
    echo "   TN1 flop kontrolu: $(grep -E 'YAPISAL KONTROL|Düz' $M/TN1_flop.log | sed 's/ -> .*//' | tr '\n' ' ')"
    grep -q "YAPISAL KONTROL: BASARISIZ" $M/TN1_flop.log || rc=1
  fi
done
[ -n "$KEEP" ] && echo "loglar: $M"
sha256sum ../rtl/*.vhd
[ $rc -eq 0 ] && echo "SONUC: BASARILI (butun mutation'lar yakalandi, negatif kontrol dogru)" || echo "SONUC: BASARISIZ"
exit $rc
