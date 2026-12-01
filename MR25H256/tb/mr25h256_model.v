`timescale 1ns/10ps
// ============================================================================
// mr25h256_model.v  -  Everspin MR25H256 / MR25H256A davranış modeli (TESTBENCH, sentez değil)
//
// Datasheet: Everspin MR25H256/MR25H256A Rev. 1.5 (3/2018). ANALIZ.md bölüm C "TESTBENCH MODELİ".
//
// PROTOKOL
//   * 32 KB dizi; başlangıç içeriği SEED'li rastgele (fabrika içeriği tanımsız, s.6).
//   * Status register (s.6 Tbl 3): bit7 SRWD, bit3..2 BP1..0, bit1 WEL, bit6..4/0 kullanıcı.
//     Fabrika 0x00. WEL hariç kalıcı (power_cycle'da korunur), WEL power-up'ta 0 (s.8-9).
//   * Komutlar (s.6 Tbl 2) CS ↓ ile başlar, ilk byte opcode, MSB önce, SI SCK ↑'de örneklenir.
//     WREN / WRDI / WRSR / WAKE / SLEEP CS ↑'de (tam bit sayısıyla) yürür.
//     READ / WRITE: 16 bit adres (A15 don't care, yalnız A14..A0, s.10-11), sıralı, adres
//     sayacı 0x7FFF'ten 0x0000'a sarar (n_wrap sayılır). WRITE byte'ı 8. bitinde yazılır:
//     yarım kalan byte yazılmaz.
//   * Koruma (s.7 Tbl 4-5): WEL = 0 -> dizi ve status korumalı (warn_wel0); BP blokları
//     (01 üst çeyrek 0x6000-, 10 üst yarı 0x4000-, 11 hepsi) yok sayılır (n_prot);
//     SRWD = 1 ve WP low -> status korumalı.
//   * WEL KÖTÜMSER: WRITE ve WRSR sonrası WEL 1'de kalır (datasheet söylemiyor, DS-2); yalnız
//     WRDI ve power-up 0 yapar. Böylece driver'ın WRDI gönderdiği kanıtlanır.
//   * Mod: CS ↓ anında SCK = 0 -> Mode 0, 1 -> Mode 3 (s.6). MODE3_OK = 0 iken Mode 3 ihlaldir.
//   * Uyku (s.12): SLEEP -> uyku; uykuda yalnız WAKE geçerli (diğerleri yok sayılır,
//     viol_sleepcmd). WAKE sonrası tRDP boyunca CS high olmalı (viol_trdp). Uyanık çipe WAKE:
//     datasheet tanımlamıyor (DS-1); model kötümser olarak yine tRDP ister (n_wake_awake).
//   * SO: CS high iken 'Z' (s.5 Tbl 1). Okuma bitleri SCK ↓'den T_HO sonra 'X', T_V sonra geçerli
//     (tHO / tV, s.17-18 Tbl 13).
//
// KONTROLLER (her ihlal sayılır; viol_t = zamanlama + elektriksel toplamı)
//   fSCK <= 40 MHz (SCK ↑ - ↑ >= 25 ns), tWH / tWL >= 11 ns, tCS >= 40 ns, tCSS >= 10 ns,
//   tCSH >= 10 ns (son SCK ↑ ve son SCK ↓'ye göre, iki yorum, DS-4), tSU / tH >= 5 ns,
//   Mode 0'da CS ↓ anında SCK = 1, power-up'tan tPU dolmadan CS ↓ (s.16), WAKE sonrası tRDP
//   dolmadan CS ↓ (s.12), HOLD '1' dışı (s.5), CS / SCK'de X.
//   Protokol (proto_v): A15 = 1, bit sayısı yanlış komut (n_badlen: WREN/WRDI/WAKE/SLEEP 8,
//   RDSR/WRSR 16, READ/WRITE >= 32 ve 8'in katı), bilinmeyen opcode, uykuda WAKE dışı komut,
//   WEL = 0 iken WRITE / WRSR (yok sayılır + uyarı), adres sarması.
//   n_partial: CS ↑ byte sınırında değil (s.6). Ayrı sayılır (reset testlerinde beklenir).
//
// TEST KANCALARI (TB hiyerarşik erişimle)
//   sr (başlangıç status), asleep (uykuda başlat), nodev (0 yok, 1 SO hep Z, 2 sabit 0,
//   3 sabit 1), rdsr_glitch (bir sonraki RDSR çıkışı bir kez bu maskeyle xor'lanır),
//   stuck_en/addr/bit/val (hücrede stuck-at bit, okumada), alias_en/a/b (b adresi
//   a hücresine gider), wrsr_ignore (WRSR yok sayılır), corrupt(addr, mask) (iki komut arasında
//   byte bozma), power_cycle() (WEL = 0, uyku -> standby, dizi ve status korunur, tPU yeniden).
//   Frame kaydı: fr_op / fr_bits / fr_addr / fr_tf / fr_tr [n_frames % FR_N].
// ============================================================================
module mr25h256_model #(
  parameter real T_V      = 5.0,       // SCK ↓ -> SO geçerli (tV + kart), ns
  parameter real T_HO     = 0.0,       // SCK ↓ -> eski SO bozulur (tHO), ns (< T_V)
  parameter real T_PU     = 400000.0,  // s.16 tPU, ns
  parameter real T_RDP    = 400000.0,  // s.18 tRDP, ns
  parameter integer SEED  = 1,         // dizi başlangıç içeriği
  parameter integer MODE3_OK = 0       // 0: Mode 0 bekleniyor
)(
  input  cs_n,
  input  sck,
  input  si,
  output so,
  input  wp_n,
  input  hold_n
);
  // ---- datasheet sınırları (s.17-18 Tbl 13), ns
  localparam real T_SCK_MIN = 25.0;   // 1 / 40 MHz
  localparam real T_WH = 11.0, T_WL = 11.0, T_CS = 40.0, T_CSS = 10.0, T_CSH = 10.0;
  localparam real T_SU = 5.0, T_H = 5.0;
  localparam integer FR_N = 8192;

  // ---- bellek ve status
  reg [7:0] mem [0:32767];
  reg [7:0] sr;
  reg       asleep;
  real      power_t;
  // ---- kancalar
  integer nodev; reg stuck_en; reg [14:0] stuck_addr; integer stuck_bit; reg stuck_val;
  reg alias_en; reg [14:0] alias_a, alias_b; reg wrsr_ignore; reg [7:0] rdsr_glitch;
  // ---- frame durumu
  reg in_frame, ignored, mode3;
  integer bitcnt; reg [7:0] opc; reg [15:0] adr; reg [7:0] dsh; reg [14:0] cur, rptr;
  reg [7:0] rbyte; integer wb_frame; reg wel0_flag;
  reg r_last7f, rbyte_wr, w_last7f;   // adres sarması: 0x7FFF'ten sonra byte gerçekten kullanıldı mı
  reg so_r;
  real t_csf, t_csr, t_lr, t_lf, t_si, t_wake; reg wake_pend; reg had_rise, had_fall;
  // ---- frame kaydı
  reg [7:0] fr_op [0:FR_N-1]; integer fr_bits [0:FR_N-1]; reg [15:0] fr_addr [0:FR_N-1];
  real fr_tf [0:FR_N-1]; real fr_tr [0:FR_N-1];
  integer n_frames, n_csfall;
  // ---- sayaçlar
  integer viol_t, proto_v;
  integer viol_fsck, viol_twh, viol_twl, viol_tcs, viol_tcss, viol_tcsh, viol_tsu, viol_th;
  integer viol_mode, viol_tpu, viol_trdp, viol_hold, viol_x;
  integer viol_a15, n_badlen, n_badop, viol_sleepcmd, warn_wel0, n_wrap, n_partial;
  integer n_prot, n_wbytes, n_rbytes, n_wake_awake, n_sleep, n_srprot;
  real min_per, min_twh, min_twl, min_tcs, min_tcss, min_tcsh_r, min_tcsh_f, min_tsu, min_th;
  real max_inbyte_gap;

  integer i, s;
  initial begin
    s = SEED;
    for (i = 0; i < 32768; i = i + 1) mem[i] = $random(s);
    sr = 8'h00; asleep = 0; power_t = 0.0;
    nodev = 0; stuck_en = 0; stuck_addr = 0; stuck_bit = 0; stuck_val = 0;
    alias_en = 0; alias_a = 0; alias_b = 0; wrsr_ignore = 0; rdsr_glitch = 0;
    in_frame = 0; ignored = 0; mode3 = 0; bitcnt = 0; opc = 0; adr = 0; dsh = 0; cur = 0; rptr = 0;
    rbyte = 0; wb_frame = 0; wel0_flag = 0; so_r = 1'bz; r_last7f = 0; rbyte_wr = 0; w_last7f = 0;
    t_csf = -1e9; t_csr = -1e9; t_lr = -1e9; t_lf = -1e9; t_si = -1e9; t_wake = -1e9;
    wake_pend = 0; had_rise = 0; had_fall = 0;
    n_frames = 0; n_csfall = 0; viol_t = 0; proto_v = 0;
    viol_fsck = 0; viol_twh = 0; viol_twl = 0; viol_tcs = 0; viol_tcss = 0; viol_tcsh = 0;
    viol_tsu = 0; viol_th = 0; viol_mode = 0; viol_tpu = 0; viol_trdp = 0; viol_hold = 0; viol_x = 0;
    viol_a15 = 0; n_badlen = 0; n_badop = 0; viol_sleepcmd = 0; warn_wel0 = 0; n_wrap = 0; n_partial = 0;
    n_prot = 0; n_wbytes = 0; n_rbytes = 0; n_wake_awake = 0; n_sleep = 0; n_srprot = 0;
    min_per = 1e9; min_twh = 1e9; min_twl = 1e9; min_tcs = 1e9; min_tcss = 1e9;
    min_tcsh_r = 1e9; min_tcsh_f = 1e9; min_tsu = 1e9; min_th = 1e9; max_inbyte_gap = 0.0;
  end

  // ---- SO: "çip yok" kancası > normal sürüş
  assign so = (nodev == 1) ? 1'bz : (nodev == 2) ? 1'b0 : (nodev == 3) ? 1'b1 : so_r;

  // ---- yardımcılar
  task tv(inout integer c); begin c = c + 1; viol_t = viol_t + 1; end endtask
  task pv(inout integer c); begin c = c + 1; proto_v = proto_v + 1; end endtask
  function [14:0] phys(input [14:0] a);
    phys = (alias_en && a == alias_b) ? alias_a : a;
  endfunction
  function [7:0] mem_rd(input [14:0] a);
    reg [7:0] v;
    begin
      v = mem[phys(a)];
      if (stuck_en && phys(a) == stuck_addr) v[stuck_bit] = stuck_val;
      mem_rd = v;
    end
  endfunction
  function prot(input [14:0] a);   // s.7 Tbl 4
    case (sr[3:2])
      2'b00: prot = 0;
      2'b01: prot = (a >= 15'h6000);
      2'b10: prot = (a >= 15'h4000);
      default: prot = 1;
    endcase
  endfunction

  // ---- test kancaları
  task corrupt(input [14:0] a, input [7:0] m); mem[phys(a)] = mem[phys(a)] ^ m; endtask
  task power_cycle;   // WEL = 0, uyku -> standby (s.12), dizi + status korunur, tPU yeniden
    begin
      sr[1] = 1'b0; asleep = 0; wake_pend = 0; power_t = $realtime;
      in_frame = 0; so_r = 1'bz;
    end
  endtask

  // ---- CS kenarları (yalnız 1->0 / 0->1; X sayılır)
  reg cs_p = 1'b1;
  always @(cs_n) begin
    if ($realtime > 0 && cs_n !== 1'b0 && cs_n !== 1'b1) tv(viol_x);
    if (cs_p === 1'b1 && cs_n === 1'b0) cs_fall;
    else if (cs_p === 1'b0 && cs_n === 1'b1) cs_rise;
    cs_p = cs_n;
  end

  task cs_fall;
    real t;
    begin
      t = $realtime; n_csfall = n_csfall + 1;
      if (t - power_t < T_PU) tv(viol_tpu);
      if (wake_pend && t - t_wake < T_RDP) tv(viol_trdp);
      wake_pend = 0;
      if (t - t_csr < min_tcs) min_tcs = t - t_csr;
      if (t - t_csr < T_CS) tv(viol_tcs);
      mode3 = (sck === 1'b1);
      if (mode3 && !MODE3_OK) tv(viol_mode);
      if (hold_n !== 1'b1) tv(viol_hold);
      in_frame = 1; ignored = 0; bitcnt = 0; opc = 0; adr = 0; dsh = 0; wb_frame = 0; wel0_flag = 0;
      r_last7f = 0; rbyte_wr = 0; w_last7f = 0;
      t_csf = t; had_rise = 0; had_fall = 0;
    end
  endtask

  task cs_rise;
    real t; reg ok_len;
    begin
      t = $realtime; t_csr = t;
      if (in_frame) begin
        if (had_rise) begin
          if (t - t_lr < min_tcsh_r) min_tcsh_r = t - t_lr;
          if (t - t_lr < T_CSH) tv(viol_tcsh);
        end
        if (had_fall) begin
          if (t - t_lf < min_tcsh_f) min_tcsh_f = t - t_lf;
          if (t - t_lf < T_CSH) tv(viol_tcsh);
        end
        // SCK hâlâ high iken CS kalkıyor (SCK ↓ aynı anda veya sonra): tCSH = 0 (olay sırasından bağımsız tek sayım)
        if (sck === 1'b1) begin min_tcsh_f = 0.0; tv(viol_tcsh); end
        if (bitcnt % 8 != 0) n_partial = n_partial + 1;
        // bit sayısı kontrolü (yarım byte'lı frame'ler ayrıca n_partial)
        case (opc)
          8'h06, 8'h04, 8'hAB, 8'hB9: ok_len = (bitcnt == 8);
          8'h05, 8'h01:               ok_len = (bitcnt == 16);
          8'h03, 8'h02:               ok_len = (bitcnt >= 32 && bitcnt % 8 == 0);
          default:                    ok_len = 1;
        endcase
        if (!ok_len && bitcnt % 8 == 0 && bitcnt >= 8 && !ignored) pv(n_badlen);
        if (!ignored && bitcnt >= 8) begin
          case (opc)
            8'h06: if (bitcnt == 8) sr[1] = 1'b1;                       // WREN (s.8)
            8'h04: if (bitcnt == 8) sr[1] = 1'b0;                       // WRDI (s.8)
            8'h01: if (bitcnt == 16) begin                              // WRSR (s.9, Tbl 5)
                     if (!sr[1]) pv(warn_wel0);
                     else if (sr[7] && !wp_n) n_srprot = n_srprot + 1;
                     else if (!wrsr_ignore) sr = {dsh[7:2], sr[1], dsh[0]};  // WEL kötümser: kalır
                   end
            8'hAB: if (bitcnt == 8) begin                               // WAKE (s.12)
                     if (!asleep) n_wake_awake = n_wake_awake + 1;
                     asleep = 0; wake_pend = 1; t_wake = t;
                   end
            8'hB9: if (bitcnt == 8) begin asleep = 1; n_sleep = n_sleep + 1; end
            default: ;
          endcase
        end
        fr_op[n_frames % FR_N] = opc; fr_bits[n_frames % FR_N] = bitcnt;
        fr_addr[n_frames % FR_N] = adr; fr_tf[n_frames % FR_N] = t_csf; fr_tr[n_frames % FR_N] = t;
        n_frames = n_frames + 1;
      end
      in_frame = 0;
      so_r <= #(T_HO) 1'bz;
    end
  endtask

  // ---- SCK kenarları
  reg sck_p = 1'b0;
  always @(sck) begin
    if ($realtime > 0 && sck !== 1'b0 && sck !== 1'b1) tv(viol_x);
    if (sck_p === 1'b0 && sck === 1'b1) sck_rise;
    else if (sck_p === 1'b1 && sck === 1'b0) sck_fall;
    sck_p = sck;
  end

  task sck_rise;
    real t;
    begin
      t = $realtime;
      if (in_frame && hold_n === 1'b1) begin
        if (!had_rise) begin
          if (t - t_csf < min_tcss) min_tcss = t - t_csf;
          if (t - t_csf < T_CSS) tv(viol_tcss);
        end else begin
          if (t - t_lr < min_per) min_per = t - t_lr;
          if (t - t_lr < T_SCK_MIN) tv(viol_fsck);
          if (bitcnt % 8 != 0 && t - t_lr > max_inbyte_gap) max_inbyte_gap = t - t_lr;
        end
        if (had_fall) begin
          if (t - t_lf < min_twl) min_twl = t - t_lf;
          if (t - t_lf < T_WL) tv(viol_twl);
        end
        if (t - t_si < min_tsu) min_tsu = t - t_si;
        if (t - t_si < T_SU) tv(viol_tsu);
        had_rise = 1; t_lr = t;
        // READ: sarmış byte'ın ilk biti master tarafından örneklendi -> sarma (s.10)
        if (!ignored && opc == 8'h03 && bitcnt >= 32 && (bitcnt - 24) % 8 == 0 && rbyte_wr) pv(n_wrap);
        if (!ignored) shift_in(si);
        bitcnt = bitcnt + 1;
      end
    end
  endtask

  task shift_in(input b);
    begin
      if (bitcnt < 8) begin
        opc = {opc[6:0], b};
        if (bitcnt == 7) begin
          if (asleep && opc != 8'hAB) begin pv(viol_sleepcmd); ignored = 1; end
          else case (opc)
            8'h06, 8'h04, 8'h05, 8'h01, 8'h03, 8'h02, 8'hB9, 8'hAB: ;
            default: begin pv(n_badop); ignored = 1; end
          endcase
        end
      end else if ((opc == 8'h03 || opc == 8'h02) && bitcnt < 24) begin
        adr = {adr[14:0], b};
        if (bitcnt == 23) begin
          if (adr[15]) pv(viol_a15);
          cur = adr[14:0]; rptr = adr[14:0];
        end
      end else if (opc == 8'h02) begin
        dsh = {dsh[6:0], b};
        if ((bitcnt - 24) % 8 == 7) begin            // byte tamam: yaz (s.11)
          if (!sr[1]) begin if (!wel0_flag) pv(warn_wel0); wel0_flag = 1; end
          else if (prot(cur)) n_prot = n_prot + 1;
          else begin mem[phys(cur)] = dsh; n_wbytes = n_wbytes + 1; wb_frame = wb_frame + 1; end
          if (w_last7f) pv(n_wrap);           // 0x7FFF'ten sonra yazıldı (s.11)
          w_last7f = (cur == 15'h7FFF);
          cur = cur + 1;
        end
      end else if (opc == 8'h01 && bitcnt < 16) begin
        dsh = {dsh[6:0], b};
      end
    end
  endtask

  task sck_fall;
    real t; integer idx; reg drive; reg bv;
    begin
      t = $realtime;
      if (in_frame && hold_n === 1'b1) begin
        if (had_rise) begin
          if (t - t_lr < min_twh) min_twh = t - t_lr;
          if (t - t_lr < T_WH) tv(viol_twh);
        end
        had_fall = 1; t_lf = t;
        drive = 0; bv = 1'b0;
        if (!ignored && opc == 8'h05 && bitcnt >= 8) begin        // RDSR (s.7 Şekil 4)
          idx = bitcnt - 8;
          if (idx % 8 == 0) begin rbyte = sr ^ rdsr_glitch; rdsr_glitch = 8'h00; end
          bv = rbyte[7 - idx % 8]; drive = 1;
        end else if (!ignored && opc == 8'h03 && bitcnt >= 24) begin   // READ (s.10 Şekil 8)
          idx = bitcnt - 24;
          if (idx % 8 == 0) begin
            rbyte = mem_rd(rptr); n_rbytes = n_rbytes + 1;
            rbyte_wr = r_last7f;            // bu byte 0x7FFF'ten sonra (sarmış) mı
            r_last7f = (rptr == 15'h7FFF);
            rptr = rptr + 1;
          end
          bv = rbyte[7 - idx % 8]; drive = 1;
        end
        if (drive) begin
          so_r <= #(T_HO) 1'bx;
          so_r <= #(T_V) bv;
        end
      end
    end
  endtask

  // ---- SI değişimi: tH
  always @(si) begin
    if (in_frame && had_rise) begin
      if ($realtime - t_lr < min_th) min_th = $realtime - t_lr;
      if ($realtime - t_lr < T_H) tv(viol_th);
    end
    t_si = $realtime;
  end

  // ---- HOLD sürekli '1' (s.5)
  always @(hold_n) if ($realtime > 0 && hold_n !== 1'b1) tv(viol_hold);

  // ---- rapor
  task report;
    begin
      $display("    model: frame=%0d CS-dusus=%0d yazilan=%0d okunan=%0d | status %02h WEL %0d uyku %0d",
               n_frames, n_csfall, n_wbytes, n_rbytes, sr, sr[1], asleep);
      $display("      zamanlama ihlali: fSCK=%0d tWH=%0d tWL=%0d tCS=%0d tCSS=%0d tCSH=%0d tSU=%0d tH=%0d mode=%0d tPU=%0d tRDP=%0d HOLD=%0d X=%0d -> toplam %0d",
               viol_fsck, viol_twh, viol_twl, viol_tcs, viol_tcss, viol_tcsh, viol_tsu, viol_th,
               viol_mode, viol_tpu, viol_trdp, viol_hold, viol_x, viol_t);
      $display("      protokol: A15=%0d bit-sayisi=%0d opcode=%0d uykuda-komut=%0d WEL0-yazma=%0d sarma=%0d -> toplam %0d | yarim-byte CS=%0d | BP-korumali=%0d SR-korumali=%0d uyanik-WAKE=%0d",
               viol_a15, n_badlen, n_badop, viol_sleepcmd, warn_wel0, n_wrap, proto_v, n_partial,
               n_prot, n_srprot, n_wake_awake);
      $display("      olculen min: SCK periyot %0.1f tWH %0.1f tWL %0.1f tCS %0.1f tCSS %0.1f tCSH(SCK^) %0.1f tCSH(SCKv) %0.1f tSU %0.1f tH %0.1f ns | byte ici en uzun SCK boslugu %0.1f ns",
               min_per, min_twh, min_twl, min_tcs, min_tcss, min_tcsh_r, min_tcsh_f, min_tsu, min_th, max_inbyte_gap);
    end
  endtask
endmodule
