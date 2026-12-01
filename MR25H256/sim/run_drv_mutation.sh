#!/usr/bin/env bash
# Mutation sanity check: RTL'in (rtl/ kopyası) içine bilerek küçük hatalar konur; senaryo
# testleri (tb_mr25h256_drv) her birini yakalamalı (SONUC: BASARISIZ). rtl/'ye dokunulmaz:
# kopya üzerinde çalışılır, koşu sonunda kopya silinir. (HI8436/sim/run_drv_mutation.sh kalıbı.)
# Ayrıca negatif kontrol N1: driver ve top'taki bütün clocked process'ler SYNC reset'e
# çevrilir; reset testleri (T01, T18-T20) kalmalı ve flop kontrolü başarısız olmalı.
#   ./run_drv_mutation.sh [T_V]      (varsayılan 25.0, yavaş MISO köşesi)
set -e
cd "$(dirname "$0")"
TV=${1:-25.0}
M=$(mktemp -d mut_XXXXXX)
[ -n "$KEEP" ] || trap 'rm -rf $M' EXIT
python3 -I - $M <<'PY'
import shutil, sys, re
root = sys.argv[1]
D = 'mr25h256_drv.vhd'; T = 'mr25h256_top.vhd'
muts = {
 # M1: WRITE / WRSR sonrası WRDI gönderilmiyor (WEL açık kalır; model kötümser)
 'M1_wrdi_yok': [(D, "              if op_r(0) = '1' then               -- WRITE / WRSR: WRDI ile WEL kapatılır",
                     "              if false then")],
 # M2: adresin üst byte'ında A15 = 1
 'M2_a15_bir': [(D, "hq1 <= '0' & addr_r(14 downto 8);", "hq1 <= '1' & addr_r(14 downto 8);")],
 # M3: TRANSFER bölme sınırı bir eksik (256'lık parçada fazladan TRANSFER)
 'M3_transfer_siniri': [(D, "                  if rem_w <= 256 then", "                  if rem_w <= 255 then")],
 # M4: varlık testinde Ö-6 (iki RDSR WEL dışında aynı) kontrolü yok
 'M4_o6_kontrol_yok': [(D, "if rd1(1) = '1' and sr_cap(1) = '0' and (rd1 xor sr_cap) = x\"02\" then",
                           "if rd1(1) = '1' and sr_cap(1) = '0' then")],
 # M5: CFG_RANGE sınırı bir fazla (addr + len = 32769 kabul -> adres sarması)
 'M5_cfg_range_siniri': [(D, "if unsigned(len) = 0 or s > to_unsigned(32768, 17) then",
                             "if unsigned(len) = 0 or s > to_unsigned(32769, 17) then")],
 # M6: rd_last hiç verilmiyor
 'M6_rd_last_yok': [(D, "            if exp_cnt = 1 then\n              rd_last_r <= '1';",
                        "            if false then\n              rd_last_r <= '1';")],
 # M7: driver'ın wr_data beklemesi ilerleme timeout'una sayılıyor (yavaş kaynakta kod 8)
 'M7_prog_wr_bekleme': [(D, "progress <= cmd_hs or sdo_hs or sdi_valid or sync_valid or wr_ready_i;",
                            "progress <= cmd_hs or sdo_hs or sdi_valid or sync_valid;")],
 # M8: yapısal hatada core_rst verilmiyor
 'M8_core_rst_yok': [(D, "        ready_r    <= '0';\n        core_rst_r <= '1';",
                         "        ready_r    <= '0';\n        core_rst_r <= '0';")],
 # M9: INIT'te WAKE sonrası tRDP beklenmiyor
 'M9_trdp_yok': [(D, "          when S_TRDP =>                          -- WAKE sonrası CS high, tRDP (s.12)\n            if rdp_done = '1' then",
                     "          when S_TRDP =>\n            if true then")],
 # M13: INIT başlangıcı önceki WAKE'in tRDP'sini beklemiyor (yapısal hata sonrası ikinci WAKE erken)
 'M13_init_trdp_yok': [(D, "            if tpu_done = '1' and rdp_done = '1' then", "            if tpu_done = '1' then")],
 # M10: async reset değeri: ready reset'te '1'
 'M10_ready_reset_degeri': [(D, "      ready_r    <= '0';\n      err_r      <= '0';",
                                "      ready_r    <= '1';\n      err_r      <= '0';")],
 # M11: READ başlığında opcode yerine WRITE kodu (frame / veri yanlış)
 'M11_read_opcode': [(D, 'constant OPC_READ  : std_logic_vector(7 downto 0) := x"03";',
                         'constant OPC_READ  : std_logic_vector(7 downto 0) := x"0B";')],
 # M12: tPU 'dolmuş' olarak reset'leniyor (kısa DUT'ta tRDP 10 us < tPU 20 us -> CS tPU dolmadan düşer)
 'M12_tpu_yok': [(D, "      tpu_cnt  <= 0;\n      tpu_done <= '0';", "      tpu_cnt  <= 0;\n      tpu_done <= '1';")],
}
for name, edits in muts.items():
    d = f'{root}/{name}'; shutil.copytree('../rtl', d)
    for f, a, b in edits:
        p = f'{d}/{f}'; s = open(p, encoding='utf-8').read()
        assert s.count(a) == 1, (name, a[:60]); open(p, 'w', encoding='utf-8').write(s.replace(a, b))
# N1: sync reset kopyası (bütün clocked process'ler)
d = f'{root}/N1_sync_reset'; shutil.copytree('../rtl', d)
for f in (D, T):
    p = f'{d}/{f}'; s = open(p, encoding='utf-8').read()
    n = s.count("process (clk, rst_n)")
    def conv(m):   # yalnız clocked process gövdesi
        b = m.group(1)
        b = re.sub(r"(?m)^    if rst_n = '0' then$", "    if rising_edge(clk) then\n    if rst_n = '0' then", b)
        b = re.sub(r"(?m)^    elsif rising_edge\(clk\) then$", "    else", b)
        return "process (clk)" + b + "\n    end if;\n    end if;\n  end process"
    s = re.sub(r"process \(clk, rst_n\)(.*?)\n    end if;\n  end process", conv, s, flags=re.S)
    assert s.count("process (clk)") == n and n > 0 and "rising_edge(clk) then\n    if rst_n" in s
    open(p, 'w', encoding='utf-8').write(s)
PY
for m in $(ls $M); do
  ( ./run_mr25h256_drv_vhdl.sh $TV 0 0 $M/$m > $M/$m.log 2>&1; echo "rc=$?" >> $M/$m.log ) &
done
wait
./run_flop_check.sh $M/N1_sync_reset > $M/N1_flop.log 2>&1 || true
rc=0
for m in $(ls -d $M/*/ | xargs -n1 basename); do
  f=$(grep -E "^ *FAIL" $M/$m.log | sed -E 's/^ *FAIL +(T[0-9]*).*/\1/' | tr '\n' ' ')
  v=$(grep -oE "zamanlama ihlali=[0-9]+" $M/$m.log | head -1)
  if grep -q "SONUC: BASARILI" $M/$m.log; then r="KACIRILDI"; rc=1; else r="YAKALANDI"; fi
  echo "$m: MUTATION $r | kalan testler: ${f:--} | $v"
  if [ "$m" = "N1_sync_reset" ]; then
    for t in T01 T19; do echo "$f" | grep -q "$t" || { echo "   NEGATIF KONTROL: $t sync reset kopyada GECTI"; rc=1; }; done
    echo "   N1 flop kontrolu: $(grep -E 'YAPISAL KONTROL|Düz' $M/N1_flop.log | sed 's/ -> .*//' | tr '\n' ' ')"
    grep -q "YAPISAL KONTROL: BASARISIZ" $M/N1_flop.log || rc=1
  fi
done
[ -n "$KEEP" ] && echo "loglar: $M"
sha256sum ../rtl/*.vhd
[ $rc -eq 0 ] && echo "SONUC: BASARILI (butun mutation'lar yakalandi, negatif kontrol dogru)" || echo "SONUC: BASARISIZ"
exit $rc
