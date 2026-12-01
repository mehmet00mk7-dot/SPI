`timescale 1ns/10ps
// ============================================================================
// tb_mr25h256_drv.v  -  mr25h256_top (GHDL synth netlist) + mr25h256_model: senaryo testleri
//
// Yalnız driver (test pattern IP yok). ANALIZ.md G.1 (T01-T26).
// Üç DUT (netlist'ler run_mr25h256_drv_vhdl.sh'de üretilir, modül adlarına sonek eklenir):
//   u_dut  (mr25h256_top_s): TPU_US = TPU_S, TRDP_US = TRDP_S (kısaltılmış; model u_mem aynı
//                            değerlerle). Testlerin çoğu.
//   u_dutv (mr25h256_top_v): varsayılan generic'ler, gerçek tPU = tRDP = 400 us (T02).
//   u_dutn (mr25h256_top_n): kısaltılmış, DO_WAKE = false (T12b, T21b).
// Sistem tarafı girişler ortak, start / wr_valid sel ile seçilen DUT'a gider; çıkışlar sel ile
// mux'lanır. Kullanılmayan DUT'ların clock'u durdurulur (reset'te bekler).
//
// Referanslar: TB, model dizisinin başlangıç kopyasından (ref) beklenen değerleri kendisi
// hesaplar; yazmalar hem model dizisinde (doğrudan) hem okuma yoluyla kontrol edilir.
// Her işlemden sonra: model frame kaydı (opcode, bit sayısı, adres; INIT dahil), TRANSFER
// komut sayısı ve kelime toplamı (ANALIZ.md D.1), başarılı WRITE/WRSR sonrası model WEL = 0
// (model kötümser: WRDI gönderilmeseydi 1 kalırdı).
// İç sinyallere force (hata enjeksiyonu): netlist top'undaki driver <-> core kabloları (cmd_ready,
// sync, sync_valid, sdi_valid). Icarus: hierarchical force; Questa (+define+QUESTA): SignalSpy
// ($init_signal_spy / $signal_force), DUT'lar VHDL entity olarak generic'lerle örneklenir.
//
// Parametreler: T_V (model SCK ↓ -> SO, ns), SUBSET (1: SDI_DELAY alt kümesi), SDI_D (bilgi),
//   TPU_S / TRDP_S (kısa DUT generic'leri, us), NEG (bilgi: negatif köşe).
// Başarıda "SONUC: BASARILI".
// ============================================================================
// ---------------------------------------------------------------- DUT seçimi (Icarus: netlist, Questa: VHDL)
`ifdef QUESTA
  `define TOP_S mr25h256_top #(.TPU_US(TPU_S), .TRDP_US(TRDP_S), .SDI_DELAY(SDI_D))
  `define TOP_V mr25h256_top #(.SDI_DELAY(SDI_D))
  `define TOP_N mr25h256_top #(.TPU_US(TPU_S), .TRDP_US(TRDP_S), .SDI_DELAY(SDI_D), .DO_WAKE(0))
`else
  `define TOP_S mr25h256_top_s
  `define TOP_V mr25h256_top_v
  `define TOP_N mr25h256_top_n
`endif

module tb_mr25h256_drv;
  parameter real T_V = 5.0;
  parameter integer SUBSET = 0;
  parameter integer SDI_D = 0;
  parameter integer TPU_S = 20;
  parameter integer TRDP_S = 10;
  parameter integer NEG = 0;
  // tHO: eski veri tV-10 ns'ye kadar, sonra tV'ye kadar 'X'. NEG köşesinde 'X' yok (T_HO = T_V):
  // örnekleme eski biti görür (yanlış ama tanımlı veri, gerçek donanım gibi); 'X'in netlist FSM'ine
  // yayılması simülasyon karamsarlığıdır, NEG'in amacı veri karşılaştırmasının hatayı yakalamasıdır.
  localparam real T_HO = (NEG != 0) ? T_V : (T_V > 10.0) ? T_V - 10.0 : 0.0;
  localparam integer MAXCLK = 5000000;                       // işlem başına 50 ms
  localparam integer WAIT_MAX = 300000;                      // frame bekleme sınırı (3 ms)
  integer wcnt;

  // ---------------------------------------------------------------- clock / reset
  reg clk = 1'b0, clk_en = 1'b0;
  always #5 if (clk_en) clk = ~clk;
  reg run_v = 1'b0, run_n = 1'b0;                 // yan DUT'ların clock'u (clk low iken değişir)
  wire clk_s = clk;
  wire clk_v = clk & run_v;
  wire clk_n = clk & run_n;
  reg rstn = 1'b1, rstn_v = 1'b1, rstn_n = 1'b1;     // t = 2 ns'de düşer (clock yokken reset kenarı)
  initial begin #2; rstn = 1'b0; rstn_v = 1'b0; rstn_n = 1'b0; end

  // ---------------------------------------------------------------- ortak girişler
  integer sel = 0;
  reg start_c = 0; reg [1:0] op_c = 0; reg [14:0] addr_c = 0; reg [15:0] len_c = 0;
  reg [7:0] srw_c = 0; reg [7:0] wr_data_c = 0; reg wr_valid_c = 0;

  // ---------------------------------------------------------------- DUT çıkışları
  wire wr_ready_0, rd_valid_0, rd_last_0, ready_0, busy_0, done_0, err_0;
  wire [7:0] rd_data_0, sr_rdata_0; wire [3:0] err_code_0;
  wire cs_0, sck_0, mosi_0, wp_0, hold_0, miso_0;
  wire wr_ready_1, rd_valid_1, rd_last_1, ready_1, busy_1, done_1, err_1;
  wire [7:0] rd_data_1, sr_rdata_1; wire [3:0] err_code_1;
  wire cs_1, sck_1, mosi_1, wp_1, hold_1, miso_1;
  wire wr_ready_2, rd_valid_2, rd_last_2, ready_2, busy_2, done_2, err_2;
  wire [7:0] rd_data_2, sr_rdata_2; wire [3:0] err_code_2;
  wire cs_2, sck_2, mosi_2, wp_2, hold_2, miso_2;

  // MISO çekmesi (kartta bilinmiyor, K-2): SO 'Z' iken zayıf seviye
  reg pull_0 = 1'b1, pull_1 = 1'b1, pull_2 = 1'b1;
  assign (weak1, weak0) miso_0 = pull_0;
  assign (weak1, weak0) miso_1 = pull_1;
  assign (weak1, weak0) miso_2 = pull_2;

  `TOP_S u_dut (.clk(clk_s), .rst_n(rstn), .start(start_c & (sel == 0)), .op(op_c), .addr(addr_c),
    .len(len_c), .wr_data(wr_data_c), .wr_valid(wr_valid_c & (sel == 0)), .wr_ready(wr_ready_0),
    .rd_data(rd_data_0), .rd_valid(rd_valid_0), .rd_last(rd_last_0), .sr_wdata(srw_c), .sr_rdata(sr_rdata_0),
    .ready(ready_0), .busy(busy_0), .done(done_0), .err(err_0), .err_code(err_code_0),
    .spi_cs_n(cs_0), .spi_sclk(sck_0), .spi_mosi(mosi_0), .spi_miso(miso_0), .spi_wp_n(wp_0), .spi_hold_n(hold_0));
  `TOP_V u_dutv (.clk(clk_v), .rst_n(rstn_v), .start(start_c & (sel == 1)), .op(op_c), .addr(addr_c),
    .len(len_c), .wr_data(wr_data_c), .wr_valid(wr_valid_c & (sel == 1)), .wr_ready(wr_ready_1),
    .rd_data(rd_data_1), .rd_valid(rd_valid_1), .rd_last(rd_last_1), .sr_wdata(srw_c), .sr_rdata(sr_rdata_1),
    .ready(ready_1), .busy(busy_1), .done(done_1), .err(err_1), .err_code(err_code_1),
    .spi_cs_n(cs_1), .spi_sclk(sck_1), .spi_mosi(mosi_1), .spi_miso(miso_1), .spi_wp_n(wp_1), .spi_hold_n(hold_1));
  `TOP_N u_dutn (.clk(clk_n), .rst_n(rstn_n), .start(start_c & (sel == 2)), .op(op_c), .addr(addr_c),
    .len(len_c), .wr_data(wr_data_c), .wr_valid(wr_valid_c & (sel == 2)), .wr_ready(wr_ready_2),
    .rd_data(rd_data_2), .rd_valid(rd_valid_2), .rd_last(rd_last_2), .sr_wdata(srw_c), .sr_rdata(sr_rdata_2),
    .ready(ready_2), .busy(busy_2), .done(done_2), .err(err_2), .err_code(err_code_2),
    .spi_cs_n(cs_2), .spi_sclk(sck_2), .spi_mosi(mosi_2), .spi_miso(miso_2), .spi_wp_n(wp_2), .spi_hold_n(hold_2));

  mr25h256_model #(.T_V(T_V), .T_HO(T_HO), .T_PU(TPU_S * 1000.0), .T_RDP(TRDP_S * 1000.0), .SEED(11))
    u_mem  (.cs_n(cs_0), .sck(sck_0), .si(mosi_0), .so(miso_0), .wp_n(wp_0), .hold_n(hold_0));
  mr25h256_model #(.T_V(T_V), .T_HO(T_HO), .T_PU(400000.0), .T_RDP(400000.0), .SEED(22))
    u_memv (.cs_n(cs_1), .sck(sck_1), .si(mosi_1), .so(miso_1), .wp_n(wp_1), .hold_n(hold_1));
  mr25h256_model #(.T_V(T_V), .T_HO(T_HO), .T_PU(TPU_S * 1000.0), .T_RDP(TRDP_S * 1000.0), .SEED(33))
    u_memn (.cs_n(cs_2), .sck(sck_2), .si(mosi_2), .so(miso_2), .wp_n(wp_2), .hold_n(hold_2));

  // ---------------------------------------------------------------- seçili DUT mux'u
  wire wr_ready_m = (sel == 0) ? wr_ready_0 : (sel == 1) ? wr_ready_1 : wr_ready_2;
  wire rd_valid_m = (sel == 0) ? rd_valid_0 : (sel == 1) ? rd_valid_1 : rd_valid_2;
  wire rd_last_m  = (sel == 0) ? rd_last_0  : (sel == 1) ? rd_last_1  : rd_last_2;
  wire [7:0] rd_data_m  = (sel == 0) ? rd_data_0  : (sel == 1) ? rd_data_1  : rd_data_2;
  wire [7:0] sr_rdata_m = (sel == 0) ? sr_rdata_0 : (sel == 1) ? sr_rdata_1 : sr_rdata_2;
  wire ready_m = (sel == 0) ? ready_0 : (sel == 1) ? ready_1 : ready_2;
  wire busy_m  = (sel == 0) ? busy_0  : (sel == 1) ? busy_1  : busy_2;
  wire done_m  = (sel == 0) ? done_0  : (sel == 1) ? done_1  : done_2;
  wire err_m   = (sel == 0) ? err_0   : (sel == 1) ? err_1   : err_2;
  wire [3:0] err_code_m = (sel == 0) ? err_code_0 : (sel == 1) ? err_code_1 : err_code_2;

  // ---------------------------------------------------------------- referans ve tamponlar
  reg [7:0] refm [0:32767];
  reg [7:0] wexp [0:32767];
  reg [7:0] rbuf [0:32767];
  integer ri = 0, n_rdlast = 0, n_done = 0, n_wr_rdy = 0;

  // okuma yakalama (seçili DUT)
  always @(negedge clk) if (rd_valid_m === 1'b1) begin
    if (ri < 32768) rbuf[ri] = rd_data_m;
    if (rd_last_m === 1'b1) n_rdlast = n_rdlast + 1;
    ri = ri + 1;
  end
  always @(negedge clk) if (done_m === 1'b1) n_done = n_done + 1;
  always @(negedge clk) if (wr_ready_m === 1'b1) n_wr_rdy = n_wr_rdy + 1;

  // yazma verisi kaynağı: gap_mode 0 boşluksuz, 1 rastgele 0..GAP_MAX clk, 2 UND_K byte sonra kes;
  // LONG_AT >= 0 ise o byte'tan önce LONG_CLKS clk boşluk
  integer wi, wlen, gap_mode, gap_cnt, und_k, long_at, long_clks, gap_max;
  initial begin wi = 0; wlen = 0; gap_mode = 0; gap_cnt = 0; und_k = 0; long_at = -1; long_clks = 0; gap_max = 0; end
  always @(posedge clk) begin
    if (wr_valid_c && wr_ready_m === 1'b1) begin
      wi = wi + 1; wr_valid_c <= 1'b0;
      gap_cnt = (gap_mode == 1) ? ({$random} % (gap_max + 1)) : 0;
      if (wi == long_at) gap_cnt = long_clks;
    end else if (!wr_valid_c && wi < wlen && !(gap_mode == 2 && wi >= und_k)) begin
      if (gap_cnt > 0) gap_cnt = gap_cnt - 1;
      else begin wr_valid_c <= 1'b1; wr_data_c <= wexp[wi]; end
    end
  end

  // ---------------------------------------------------------------- u_dut iç monitörleri
  // İç sinyal aynaları: Icarus netlist'e hierarchical, Questa SignalSpy (VHDL)
  wire m_cmd_valid, m_cmd_ready, m_core_rst; wire [15:0] m_cmd;
`ifdef QUESTA
  reg q_cmd_valid, q_cmd_ready, q_core_rst; reg [15:0] q_cmd;
  assign m_cmd_valid = q_cmd_valid; assign m_cmd_ready = q_cmd_ready; assign m_core_rst = q_core_rst; assign m_cmd = q_cmd;
  initial begin
    $init_signal_spy("/tb_mr25h256_drv/u_dut/cmd_valid", "/tb_mr25h256_drv/q_cmd_valid", 1);
    $init_signal_spy("/tb_mr25h256_drv/u_dut/cmd_ready", "/tb_mr25h256_drv/q_cmd_ready", 1);
    $init_signal_spy("/tb_mr25h256_drv/u_dut/core_rst",  "/tb_mr25h256_drv/q_core_rst", 1);
    $init_signal_spy("/tb_mr25h256_drv/u_dut/cmd",       "/tb_mr25h256_drv/q_cmd", 1);
  end
  task f_sync_valid0;  $signal_force("/tb_mr25h256_drv/u_dut/sync_valid", "0", 0, 3, -1, 0); endtask
  task r_sync_valid;   $signal_release("/tb_mr25h256_drv/u_dut/sync_valid"); endtask
  task f_cmd_ready0;   $signal_force("/tb_mr25h256_drv/u_dut/cmd_ready", "0", 0, 3, -1, 0); endtask
  task r_cmd_ready;    $signal_release("/tb_mr25h256_drv/u_dut/cmd_ready"); endtask
  task f_sync(input [7:0] v); $signal_force("/tb_mr25h256_drv/u_dut/sync", $sformatf("%b", v), 0, 3, -1, 0); endtask
  task r_sync;         $signal_release("/tb_mr25h256_drv/u_dut/sync"); endtask
  task f_sdi_valid(input v); $signal_force("/tb_mr25h256_drv/u_dut/sdi_valid", v ? "1" : "0", 0, 3, -1, 0); endtask
  task r_sdi_valid;    $signal_release("/tb_mr25h256_drv/u_dut/sdi_valid"); endtask
`else
  assign m_cmd_valid = u_dut.cmd_valid; assign m_cmd_ready = u_dut.cmd_ready;
  assign m_core_rst = u_dut.core_rst; assign m_cmd = u_dut.cmd;
  task f_sync_valid0;  force u_dut.sync_valid = 1'b0; endtask
  task r_sync_valid;   release u_dut.sync_valid; endtask
  task f_cmd_ready0;   force u_dut.cmd_ready = 1'b0; endtask
  task r_cmd_ready;    release u_dut.cmd_ready; endtask
  task f_sync(input [7:0] v); force u_dut.sync = v; endtask
  task r_sync;         release u_dut.sync; endtask
  task f_sdi_valid(input v); force u_dut.sdi_valid = v; endtask
  task r_sdi_valid;    release u_dut.sdi_valid; endtask
`endif

  integer n_xfer, n_xwords, n_corerst;
  initial begin n_xfer = 0; n_xwords = 0; n_corerst = 0; end
  always @(posedge clk_s) begin
    if (m_cmd_valid === 1'b1 && m_cmd_ready === 1'b1 && m_cmd[14:12] == 3'b000) begin
      n_xfer = n_xfer + 1; n_xwords = n_xwords + m_cmd[7:0] + 1;
    end
    if (m_core_rst === 1'b1) n_corerst = n_corerst + 1;
  end

  // ---------------------------------------------------------------- test altyapısı
  integer n_pass = 0, n_fail = 0, n_wel_chk = 0, n_cmp_bytes = 0, n_part_exp = 0, n_rd_bad = 0, n_tcsh_exp = 0;
  reg tst_ok;
  reg last_err; reg [3:0] last_code; real t_start, t_dur;
  integer fr0, x0, w0, cr0;

  task tbeg(input [8*120:1] name); begin tst_ok = 1; $display("\n--- %0s", name); end endtask
  task chk(input c, input [8*120:1] msg); begin if (c !== 1'b1) begin tst_ok = 0; $display("    HATA: %0s", msg); end end endtask
  task tend(input [8*120:1] name);
    begin
      if (tst_ok) begin n_pass = n_pass + 1; $display("  PASS  %0s", name); end
      else begin n_fail = n_fail + 1; $display("  FAIL  %0s", name); end
    end
  endtask

  task clks(input integer n); repeat (n) @(posedge clk); endtask

  task prep_wr(input integer l);
    integer k; begin for (k = 0; k < l; k = k + 1) wexp[k] = $random; end
  endtask

  // işlem başlat + done bekle (seçili DUT)
  task do_op(input [1:0] o, input [14:0] a, input [15:0] l, input [7:0] s);
    integer to; begin
      ri = 0; n_rdlast = 0; wi = 0; gap_cnt = 0; wlen = (o == 2'b01) ? l : 0;
      @(negedge clk); op_c = o; addr_c = a; len_c = l; srw_c = s; start_c = 1'b1;
      @(negedge clk); start_c = 1'b0; t_start = $realtime - 10.0;
      to = 0;
      while (to < MAXCLK) begin
        @(posedge clk); #1;
        if (done_m === 1'b1) to = MAXCLK + 1; else to = to + 1;
      end
      t_dur = $realtime - 1.0 - t_start;
      last_err = err_m; last_code = err_code_m;
      @(negedge clk); #1;                 // negedge monitörleri (done / rd sayaçları) bu done'ı saysın
      if (to == MAXCLK) $display("    HATA: done gelmedi (op %0d)", o);
      wlen = 0; wr_valid_c = 1'b0;
    end
  endtask

  // beklenen frame dizisi (u_dut / u_mem)
  reg [7:0] e_op [0:15]; integer e_bits [0:15]; integer e_adr [0:15]; integer ne;
  task e_add(input [7:0] o, input integer b, input integer a); begin e_op[ne] = o; e_bits[ne] = b; e_adr[ne] = a; ne = ne + 1; end endtask
  task e_init; begin e_add(8'hAB, 8, -1); e_add(8'h06, 8, -1); e_add(8'h05, 16, -1); e_add(8'h04, 8, -1); e_add(8'h05, 16, -1); end endtask
  task e_opseq(input [1:0] o, input [14:0] a, input integer l);
    begin
      case (o)
        2'b00: e_add(8'h03, 24 + 8 * l, a);
        2'b01: begin e_add(8'h06, 8, -1); e_add(8'h02, 24 + 8 * l, a); e_add(8'h04, 8, -1); end
        2'b10: e_add(8'h05, 16, -1);
        2'b11: begin e_add(8'h06, 8, -1); e_add(8'h01, 16, -1); e_add(8'h04, 8, -1); end
      endcase
    end
  endtask
  task chk_frames;
    integer k, f; begin
      chk(u_mem.n_frames - fr0 == ne, "frame sayisi beklenenden farkli");
      if (u_mem.n_frames - fr0 != ne) $display("      frame %0d, beklenen %0d", u_mem.n_frames - fr0, ne);
      for (k = 0; k < ne && k < u_mem.n_frames - fr0; k = k + 1) begin
        f = (fr0 + k) % 8192;
        if (u_mem.fr_op[f] !== e_op[k] || u_mem.fr_bits[f] !== e_bits[k] ||
            (e_adr[k] >= 0 && u_mem.fr_addr[f] !== e_adr[k])) begin
          tst_ok = 0;
          $display("    HATA: frame %0d: op %02h bit %0d adres %04h (beklenen %02h %0d %0h)", k,
                   u_mem.fr_op[f], u_mem.fr_bits[f], u_mem.fr_addr[f], e_op[k], e_bits[k], e_adr[k]);
        end
      end
    end
  endtask

  function integer nchunk(input integer l); nchunk = (l + 255) / 256; endfunction

  // u_dut üzerinde kontrollü işlem: frame'ler, TRANSFER sayısı, veri, WEL
  task op_chk(input [1:0] o, input [14:0] a, input [15:0] l, input [7:0] s);
    integer k, ex, ew, bad; reg init; begin
      init = (ready_0 !== 1'b1);
      fr0 = u_mem.n_frames; x0 = n_xfer; w0 = n_xwords;
      if (o == 2'b01) prep_wr(l);
      do_op(o, a, l, s);
      chk(last_err === 1'b0, "beklenmeyen err");
      if (last_err !== 1'b0) $display("      err_code %h", last_code);
      ne = 0; if (init) e_init; e_opseq(o, a, l); chk_frames;
      ex = init ? 7 : 0; ew = init ? 7 : 0;
      case (o)
        2'b00: begin ex = ex + 1 + nchunk(l); ew = ew + 3 + l; end
        2'b01: begin ex = ex + 3 + nchunk(l); ew = ew + 5 + l; end
        2'b10: begin ex = ex + 2; ew = ew + 2; end
        2'b11: begin ex = ex + 3; ew = ew + 4; end
      endcase
      chk(n_xfer - x0 == ex && n_xwords - w0 == ew, "TRANSFER sayisi / kelime toplami (D.1)");
      if (n_xfer - x0 != ex || n_xwords - w0 != ew)
        $display("      TRANSFER %0d (beklenen %0d), kelime %0d (beklenen %0d)", n_xfer - x0, ex, n_xwords - w0, ew);
      if (o == 2'b01) begin
        bad = 0;
        for (k = 0; k < l; k = k + 1) begin
          if (u_mem.mem[a + k] !== wexp[k]) bad = bad + 1;
          refm[a + k] = wexp[k];
        end
        chk(bad == 0, "model dizisi yazilan veriyle ayni degil");
        if (bad) $display("      %0d byte farkli", bad);
      end
      if (o == 2'b00) begin
        bad = 0;
        for (k = 0; k < l; k = k + 1) if (rbuf[k] !== refm[a + k]) begin
          if (bad < 3) $display("      okuma farki adres %04h: %02h (beklenen %02h)", a + k, rbuf[k], refm[a + k]);
          bad = bad + 1;
        end
        n_cmp_bytes = n_cmp_bytes + l; n_rd_bad = n_rd_bad + bad;
        chk(bad == 0 && ri == l && n_rdlast == 1, "okuma verisi / rd_valid sayisi / rd_last");
        if (ri != l || n_rdlast != 1) $display("      rd_valid %0d (beklenen %0d), rd_last %0d", ri, l, n_rdlast);
      end
      if (o == 2'b10) chk(sr_rdata_0 === u_mem.sr, "sr_rdata model status ile ayni degil");
      if (o[0] == 1'b1) begin
        n_wel_chk = n_wel_chk + 1;
        chk(u_mem.sr[1] === 1'b0, "islem sonunda model WEL = 1 (WRDI yok)");
      end
      chk(ready_0 === 1'b1 && busy_0 === 1'b0, "ready / busy");
    end
  endtask

  // hatalı işlem bekleniyor (u_dut)
  task op_err(input [1:0] o, input [14:0] a, input [15:0] l, input [3:0] code);
    begin
      fr0 = u_mem.n_frames;
      if (o == 2'b01) prep_wr(l);
      do_op(o, a, l, 8'h00);
      chk(last_err === 1'b1 && last_code === code, "beklenen hata kodu");
      $display("      err=%0d err_code=%h (beklenen %h), sure %0.2f us", last_err, last_code, code, t_dur / 1000.0);
    end
  endtask

  task reset_dut(input integer us_after);
    begin
      @(negedge clk); rstn = 1'b0; clks(3); @(negedge clk); rstn = 1'b1;
      if (us_after > 0) #(us_after * 1000.0);
    end
  endtask

  // ---------------------------------------------------------------- testler
  integer k, j, tv0, pv0, p0, cs0, lens [0:5], adrs [0:2], bad, d0, nf, f;
  real tf, t_rel;
  reg [14:0] aa;

  initial begin
    lens[0] = 1; lens[1] = 2; lens[2] = 255; lens[3] = 256; lens[4] = 257; lens[5] = 4096;
    #1; for (k = 0; k < 32768; k = k + 1) refm[k] = u_mem.mem[k];
    $display("tb_mr25h256_drv: T_V = %0.1f ns (T_HO %0.1f), SDI_DELAY = %0d, SUBSET = %0d, kisa DUT tPU = %0d us tRDP = %0d us%0s",
             T_V, T_HO, SDI_D, SUBSET, TPU_S, TRDP_S, NEG ? "  [NEGATIF KOSE]" : "");

    // ---------------- T01
    tbeg("T01 reset sonrasi cikislar (clock yokken / varken), start'siz SPI trafigi yok");
    #49;
    chk(cs_0 === 1 && sck_0 === 0 && wp_0 === 1 && hold_0 === 1 && cs_1 === 1 && cs_2 === 1 &&
        wp_1 === 1 && hold_1 === 1 && wp_2 === 1 && hold_2 === 1, "clock yokken reset: pin degerleri");
    chk(ready_0 === 0 && busy_0 === 0 && done_0 === 0 && err_0 === 0 && wr_ready_0 === 0 && rd_valid_0 === 0,
        "clock yokken reset: durum cikislari");
    clk_en = 1; #200;
    chk(cs_0 === 1 && sck_0 === 0 && wp_0 === 1 && hold_0 === 1, "clock varken reset: pin degerleri");
    @(negedge clk); rstn = 1'b1;
    #((TPU_S + 10) * 1000.0);
    chk(u_mem.n_csfall == 0 && ready_0 === 0 && busy_0 === 0, "start'siz CS dusmedi");
    chk(wp_0 === 1 && hold_0 === 1, "WP / HOLD '1'");
    tend("T01 reset sonrasi cikislar, WP/HOLD '1', start'siz SPI trafigi yok");

    // ---------------- T02 (gerçek tPU / tRDP)
    if (SUBSET == 0) begin
      tbeg("T02 ilk start (RDSR), gercek tPU = tRDP = 400 us (u_dutv)");
      sel = 1; @(negedge clk); run_v = 1; clks(2); @(negedge clk); rstn_v = 1'b1; t_rel = $realtime;
      do_op(2'b10, 0, 0, 0);
      f = u_memv.n_frames;
      $display("    start -> done %0.2f us, frame %0d:", t_dur / 1000.0, f);
      for (k = 0; k < f; k = k + 1)
        $display("      %0d: op %02h bit %0d  CS v %0.2f us  CS ^ %0.2f us", k, u_memv.fr_op[k], u_memv.fr_bits[k],
                 u_memv.fr_tf[k] / 1000.0, u_memv.fr_tr[k] / 1000.0);
      chk(f == 6 && u_memv.fr_op[0] == 8'hAB && u_memv.fr_op[1] == 8'h06 && u_memv.fr_op[2] == 8'h05 &&
          u_memv.fr_op[3] == 8'h04 && u_memv.fr_op[4] == 8'h05 && u_memv.fr_op[5] == 8'h05, "INIT + RDSR frame sirasi");
      chk(u_memv.fr_tf[0] - t_rel >= 400000.0 && u_memv.fr_tf[0] >= 400000.0, "ilk CS dusus >= tPU (rst_n ve power-up'tan)");
      chk(u_memv.fr_tf[1] - u_memv.fr_tr[0] >= 400000.0, "WAKE CS ^ -> sonraki CS v >= tRDP");
      chk(last_err === 0 && ready_1 === 1 && sr_rdata_1 === 8'h00 && n_done == 1, "ready = 1, sr_rdata = 00, tek done");
      $display("    err %0d ready %0d sr_rdata %02h done sayisi %0d", last_err, ready_1, sr_rdata_1, n_done);
      chk(u_memv.viol_t == 0 && u_memv.proto_v == 0, "model ihlal 0 (tPU, tRDP dahil)");
      $display("    ilk CS dusus %0.2f us (rst_n kalkisindan %0.2f us), WAKE CS^ -> CS v %0.2f us",
               u_memv.fr_tf[0] / 1000.0, (u_memv.fr_tf[0] - t_rel) / 1000.0, (u_memv.fr_tf[1] - u_memv.fr_tr[0]) / 1000.0);
      @(negedge clk); rstn_v = 1'b0; @(negedge clk); run_v = 0;
      sel = 0;
      tend("T02 INIT: tPU boyunca CS yok, WAKE + tRDP, varlik testi, ready, sr_rdata = 00");
    end
    sel = 0; n_done = 0;

    // ---------------- T03
    tbeg("T03 WRSR / RDSR (ilk islem INIT ile)");
    op_chk(2'b11, 0, 0, 8'h70); chk(u_mem.sr === 8'h70, "status 70");
    op_chk(2'b10, 15'h7FFF, 16'h0000, 0); chk(sr_rdata_0 === 8'h70, "RDSR 70");
    op_chk(2'b11, 0, 0, 8'h0C); op_chk(2'b10, 0, 0, 0); chk(sr_rdata_0 === 8'h0C && u_mem.sr === 8'h0C, "BP = 11");
    op_chk(2'b11, 0, 0, 8'h80); op_chk(2'b10, 0, 0, 0); chk(sr_rdata_0 === 8'h80, "SRWD = 1 (WP high)");
    op_chk(2'b11, 0, 0, 8'h81); op_chk(2'b10, 0, 0, 0); chk(sr_rdata_0 === 8'h81, "SRWD = 1 iken WRSR (WP high, Tbl 5) + bit 0");
    op_chk(2'b11, 0, 0, 8'h00); tf = t_dur;
    op_chk(2'b10, 0, 0, 0); chk(sr_rdata_0 === 8'h00 && u_mem.sr === 8'h00, "status 00");
    $display("    sureler (start -> done): WRSR %0.2f us, RDSR %0.2f us", tf / 1000.0, t_dur / 1000.0);
    tend("T03 WRSR / RDSR: WREN-WRSR-WRDI ayri CS, sonra WEL = 0, geri okuma");

    // ---------------- T04 / T05
    tbeg("T04 WRITE / READ: len 1, 2, 255, 256, 257, 4096; adres 0x0000, sona dayali, rastgele");
    p0 = u_mem.proto_v;
    for (k = 0; k < 6; k = k + 1) begin
      adrs[0] = 0; adrs[1] = 32768 - lens[k]; adrs[2] = {$random} % (32768 - lens[k] + 1);
      for (j = 0; j < 3; j = j + 1) begin
        op_chk(2'b01, adrs[j], lens[k], 0);
        if (k == 5 && j == 0) $display("    WRITE 4096: %0.2f us", t_dur / 1000.0);
        op_chk(2'b00, adrs[j], lens[k], 0);
        if (k == 5 && j == 0) $display("    READ 4096: %0.2f us", t_dur / 1000.0);
        if (k == 3 && j == 0) $display("    READ 256: %0.2f us (ANALIZ D.2: 124,74)", t_dur / 1000.0);
      end
    end
    chk(u_mem.viol_a15 == 0, "A15 = 0");
    chk(u_mem.proto_v == p0, "model protokol hatasi yok");
    tend("T04 WRITE/READ uzunluklar + adresler, TRANSFER bolunmesi, CS byte sinirinda, A15 = 0, WEL = 0");

    tbeg("T05 bolge sonu: addr + len = 32768 kabul, adres sarmasi yok");
    op_chk(2'b01, 15'h7FFF, 1, 0); op_chk(2'b00, 15'h7FFF, 1, 0);
    op_chk(2'b01, 15'h7F00, 256, 0); op_chk(2'b00, 15'h7F00, 256, 0);
    chk(u_mem.n_wrap == 0, "model adres sarmasi 0");
    tend("T05 bolge sonu (0x7FFF/1, 0x7F00/256), sarma yok");

    // ---------------- T06
    tbeg("T06 tek islemde WRITE 32768 + READ 32768");
    op_chk(2'b01, 0, 16'h8000, 0); $display("    WRITE 32768: %0.2f us (ANALIZ D.2: 15734,80)", t_dur / 1000.0);
    op_chk(2'b00, 0, 16'h8000, 0); $display("    READ 32768: %0.2f us (ANALIZ D.2: 15733,04)", t_dur / 1000.0);
    tend("T06 32 KB tek CS araliginda yazma + okuma");

    if (SUBSET == 0) begin
      // ---------------- T07
      tbeg("T07 CFG_RANGE: len 0, len > 32768, addr + len > 32768");
      cs0 = u_mem.n_csfall; d0 = n_wr_rdy;
      for (k = 0; k < 6; k = k + 1) begin
        case (k)
          0: begin aa = 0;       len_c = 0;     end
          1: begin aa = 0;       len_c = 32769; end
          2: begin aa = 15'h7FFF; len_c = 2;    end
          3: begin aa = 15'h4000; len_c = 16'h4001; end
          4: begin aa = 1;       len_c = 32768; end
          5: begin aa = 0;       len_c = 16'hFFFF; end
        endcase
        j = len_c;
        do_op(2'b00, aa, j, 0); chk(last_err === 1 && last_code === 4'h1 && t_dur < 100.0, "READ -> kod 1, hemen done");
        do_op(2'b01, aa, j, 0); chk(last_err === 1 && last_code === 4'h1 && t_dur < 100.0, "WRITE -> kod 1, hemen done");
        $display("    addr %04h len %0d: kod %h, done %0.0f ns", aa, j, last_code, t_dur);
      end
      chk(u_mem.n_csfall == cs0, "model hic CS gormedi");
      chk(n_wr_rdy == d0, "wr_ready hic verilmedi");
      chk(ready_0 === 1, "ready degismedi");
      op_chk(2'b10, 15'h7FFF, 16'h0000, 0); op_chk(2'b11, 15'h7FFF, 16'hFFFF, 8'h00);
      tend("T07 CFG_RANGE -> kod 1, SPI yok, ready degismez; RDSR/WRSR addr/len yok sayar");

      // ---------------- T08
      tbeg("T08 busy iken start yok sayilir (4 islem tipi)");
      for (k = 0; k < 4; k = k + 1) begin
        n_done = 0; fr0 = u_mem.n_frames;
        case (k) 0: aa = 15'h1000; default: aa = 15'h2000; endcase
        if (k == 1) prep_wr(300);
        fork
          do_op(k[1:0], aa, 300, 8'h00);
          begin
            clks(20);
            for (j = 0; j < 4; j = j + 1) begin
              @(negedge clk);
              if (busy_m === 1'b1) begin
                start_c = 1; op_c = j[1:0]; addr_c = 15'h5555; len_c = 7; srw_c = 8'h8C;
                @(negedge clk); start_c = 0; op_c = k[1:0]; addr_c = aa; len_c = 300; srw_c = 0;
              end
              clks(13);
            end
          end
        join
        clks(20);
        ne = 0; e_opseq(k[1:0], aa, 300); chk_frames;
        chk(n_done == 1 && last_err === 0, "tek done, hata yok");
        $display("    op %0d: done sayisi %0d, err %0d, sure %0.2f us", k, n_done, last_err, t_dur / 1000.0);
        if (k == 1) for (j = 0; j < 300; j = j + 1) refm[aa + j] = wexp[j];
      end
      chk(u_mem.sr === 8'h00, "status degismedi (araya giren WRSR 8C yok sayildi)");
      tend("T08 busy iken start yok sayilir");

      // ---------------- T09
      tbeg("T09 wr_valid bosluklari: rastgele 0..120 clk + byte 150 oncesi 50 us");
      gap_mode = 1; gap_max = 120; long_at = 150; long_clks = 5000;
      op_chk(2'b01, 15'h0300, 300, 0);
      $display("    WRITE 300 (bosluklu): %0.2f us, model byte ici en uzun SCK boslugu %0.1f ns",
               t_dur / 1000.0, u_mem.max_inbyte_gap);
      gap_mode = 0; long_at = -1;
      op_chk(2'b00, 15'h0300, 300, 0);
      chk(u_mem.max_inbyte_gap < 100.0, "SCLK yalniz byte sinirinda durdu");
      tend("T09 SCLK byte sinirinda durur, veri dogru, PROG_TO tetiklenmez");

      // ---------------- T10
      tbeg("T10 WR_UNDERRUN: 100 byte sonra wr_valid kesilir");
      p0 = u_mem.n_partial; cr0 = n_corerst; fr0 = u_mem.n_frames;
      prep_wr(300); gap_mode = 2; und_k = 100;
      do_op(2'b01, 15'h0500, 300, 0);
      gap_mode = 0;
      $display("      err=%0d kod=%h sure %0.2f us, core_rst %0d clk", last_err, last_code, t_dur / 1000.0, n_corerst - cr0);
      chk(last_err === 1 && last_code === 4'h5, "kod 5");
      chk(n_corerst - cr0 == 4, "core_rst 4 clk");
      chk(cs_0 === 1 && ready_0 === 0, "CS high, ready = 0");
      chk(u_mem.n_partial == p0, "CS byte sinirinda kalkti");
      nf = u_mem.n_frames - fr0; f = (u_mem.n_frames - 1) % 8192;
      chk(nf == 2 && u_mem.fr_op[f] == 8'h02 && u_mem.fr_bits[f] == 24 + 8 * 100, "frame: WREN + WRITE (24 + 800 bit)");
      bad = 0;
      for (k = 0; k < 300; k = k + 1) begin
        if (k < 100 && u_mem.mem[15'h0500 + k] !== wexp[k]) bad = bad + 1;
        if (k >= 100 && u_mem.mem[15'h0500 + k] !== refm[15'h0500 + k]) bad = bad + 1;
        if (k < 100) refm[15'h0500 + k] = wexp[k];
      end
      chk(bad == 0, "ilk 100 byte yazildi, gerisi degismedi");
      $display("    model WEL = %0d (WRDI gonderilmedi; kotumser model)", u_mem.sr[1]);
      // kurtarma (T17 parçası): INIT, tPU yok
      fr0 = u_mem.n_frames;
      op_chk(2'b00, 15'h0500, 300, 0);
      f = fr0 % 8192;
      $display("    kurtarma: start -> ilk CS v %0.2f us (tPU tekrarlanmaz)", (u_mem.fr_tf[f] - t_start) / 1000.0);
      chk(u_mem.fr_tf[f] - t_start < 2000.0, "kurtarmada tPU beklenmedi");
      tend("T10 WR_UNDERRUN: kod 5, core_rst, CS byte sinirinda, yazilan byte'lar kalir, INIT ile kurtarma");

      // ---------------- T11
      tbeg("T11 NO_DEVICE: SO = Z (pull-up / pull-down), sabit 0, sabit 1, RDSR1 bit4 bozuk (O-6)");
      for (k = 0; k < 5; k = k + 1) begin
        case (k)
          0: begin u_mem.nodev = 1; pull_0 = 1; end
          1: begin u_mem.nodev = 1; pull_0 = 0; end
          2: begin u_mem.nodev = 2; pull_0 = 1; end
          3: begin u_mem.nodev = 3; pull_0 = 1; end
          4: begin u_mem.nodev = 0; pull_0 = 1; end   // WEL bitleri tutar, bit 4 farklı: yalnız Ö-6 yakalar
        endcase
        reset_dut(0); d0 = n_wr_rdy; fr0 = u_mem.n_frames;
        if (k == 4) u_mem.rdsr_glitch = 8'h10;
        op_err(2'b01, 15'h0000, 16, 4'h2);
        chk(ready_0 === 0, "ready = 0");
        chk(n_wr_rdy == d0, "wr_ready hic verilmedi");
        ne = 0; e_init; chk_frames;
        chk(u_mem.sr[1] === 1'b0, "WREN gonderildiyse WRDI de gitti (WEL = 0)");
        $display("    durum %0d: sr_rdata %02h", k, sr_rdata_0);
      end
      u_mem.nodev = 0; pull_0 = 1;
      op_chk(2'b10, 0, 0, 0);
      tend("T11 cip yok (Z/0/1) ve tutarsiz RDSR (O-6) -> kod 2, ready = 0, yazma yok; cip gelince INIT");

      // ---------------- T12
      tbeg("T12 uykuda baslatilan model: DO_WAKE = true kurtarir, DO_WAKE = false -> NO_DEVICE");
      u_mem.asleep = 1; p0 = u_mem.viol_sleepcmd;
      reset_dut(0); op_chk(2'b10, 0, 0, 0);
      chk(u_mem.asleep == 0 && u_mem.viol_sleepcmd == p0, "WAKE ile uyandi, uykuda komut yok");
      sel = 2; u_memn.asleep = 1; @(negedge clk); run_n = 1; clks(2); @(negedge clk); rstn_n = 1'b1;
      do_op(2'b10, 0, 0, 0);
      $display("    DO_WAKE = false: err %0d kod %h, model uykuda-komut %0d (bu testte beklenen)",
               last_err, last_code, u_memn.viol_sleepcmd);
      chk(last_err === 1 && last_code === 4'h2 && u_memn.viol_sleepcmd > 0, "DO_WAKE = false: kod 2");
      chk(u_memn.n_frames == 4, "WAKE yok, 4 frame (WREN RDSR WRDI RDSR)");
      sel = 0;
      tend("T12 uyku: WAKE ile kurtarma (s.12); WAKE'siz driver uyuyan cipi goremez");

      // ---------------- T13
      tbeg("T13 PROGRESS_TIMEOUT: (a) SYNC gelmiyor, (b) core komut kabul etmiyor");
      cr0 = n_corerst;
      fork
        do_op(2'b00, 15'h0100, 64, 0);
        begin
          wcnt = 0; while (!(u_mem.in_frame === 1'b1 && u_mem.opc === 8'h03) && wcnt < WAIT_MAX) begin @(negedge clk); wcnt = wcnt + 1; end
          if (wcnt >= WAIT_MAX) begin tst_ok = 0; $display("    HATA: beklenen frame gelmedi (zaman asimi)"); end
          f_sync_valid0; end
      join
      r_sync_valid;
      $display("    (a) err %0d kod %h, sure %0.2f us, core_rst %0d clk", last_err, last_code, t_dur / 1000.0, n_corerst - cr0);
      chk(last_err === 1 && last_code === 4'h8 && n_corerst - cr0 == 4 && cs_0 === 1 && ready_0 === 0, "(a) kod 8, core_rst 4 clk");
      cr0 = n_corerst; cs0 = u_mem.n_csfall;
      f_cmd_ready0;
      do_op(2'b10, 0, 0, 0);
      r_cmd_ready;
      $display("    (b) err %0d kod %h, sure %0.2f us, core_rst %0d clk", last_err, last_code, t_dur / 1000.0, n_corerst - cr0);
      chk(last_err === 1 && last_code === 4'h8 && n_corerst - cr0 == 4 && u_mem.n_csfall == cs0, "(b) kod 8, CS dusmedi");
      op_chk(2'b10, 0, 0, 0);
      tend("T13 core takilmasi -> kod 8 + core_rst + kurtarma");

      // ---------------- T14
      tbeg("T14 yanlis SYNC id -> kod 9; (b) WAKE paketinde hata + hemen yeniden start");
      f_sync(8'hEE);
      do_op(2'b10, 0, 0, 0);
      r_sync;
      chk(last_err === 1 && last_code === 4'h9 && ready_0 === 0, "kod 9");
      $display("    err %0d kod %h", last_err, last_code);
      op_chk(2'b10, 0, 0, 0);
      // (b) hata WAKE paketinde (CS kalktıktan sonra): hemen gelen start'taki ikinci WAKE tRDP'yi beklemeli
      reset_dut(TPU_S + 1);               // ready = 0, tPU dolmuş: start -> hemen WAKE
      fr0 = u_mem.n_frames; tv0 = u_mem.viol_trdp;
      f_sync(8'hEE);
      do_op(2'b10, 0, 0, 0);
      r_sync;
      chk(last_err === 1 && last_code === 4'h9 && u_mem.n_frames - fr0 == 1 && u_mem.fr_op[fr0 % 8192] == 8'hAB,
          "(b) WAKE paketinde kod 9");
      j = fr0 % 8192;                     // hatalı WAKE frame'i (op_chk fr0'ı değiştirir)
      op_chk(2'b10, 0, 0, 0);
      f = (j + 1) % 8192;
      $display("    (b) WAKE (hata) CS ^ -> ikinci WAKE CS v: %0.2f us (tRDP %0d us), model tRDP ihlali +%0d",
               (u_mem.fr_tf[f] - u_mem.fr_tr[j]) / 1000.0, TRDP_S, u_mem.viol_trdp - tv0);
      chk(u_mem.fr_op[j] == 8'hAB && u_mem.fr_op[f] == 8'hAB && u_mem.fr_tf[f] - u_mem.fr_tr[j] >= TRDP_S * 1000.0 &&
          u_mem.viol_trdp == tv0, "(b) ikinci WAKE tRDP dolduktan sonra");
      tend("T14 yanlis SYNC id -> kod 9, kurtarma; WAKE'teki hatadan sonra ikinci WAKE tRDP'yi bekler");

      // ---------------- T15
      tbeg("T15 beklenmeyen sdi (WRITE paketinde, byte ortasinda, SCK low) -> kod A");
      op_chk(2'b10, 0, 0, 0);
      prep_wr(32); p0 = u_mem.n_partial;
      fork
        do_op(2'b01, 15'h0600, 32, 0);
        begin
          wcnt = 0; while (!(u_mem.in_frame === 1'b1 && u_mem.opc === 8'h02 && u_mem.bitcnt == 24 + 8 * 5 + 4) && wcnt < WAIT_MAX) begin @(negedge clk); wcnt = wcnt + 1; end
          if (wcnt >= WAIT_MAX) begin tst_ok = 0; $display("    HATA: beklenen frame gelmedi (zaman asimi)"); end
          if (wcnt < WAIT_MAX) @(negedge sck_0); @(negedge clk); f_sdi_valid(1'b1); @(negedge clk); r_sdi_valid;
        end
      join
      chk(last_err === 1 && last_code === 4'hA && ready_0 === 0, "kod A");
      j = u_mem.wb_frame;
      $display("    err %0d kod %h, abort'ta tamamlanan byte %0d, yarim byte'li CS +%0d", last_err, last_code, j, u_mem.n_partial - p0);
      chk(u_mem.n_partial == p0 + 1 && j == 5, "abort byte ortasinda: 5 tam byte + yarim byte (beklenen, DS-5)");
      bad = 0;
      for (k = 0; k < 32; k = k + 1) begin
        if (k < j && u_mem.mem[15'h0600 + k] !== wexp[k]) bad = bad + 1;
        if (k >= j && u_mem.mem[15'h0600 + k] !== refm[15'h0600 + k]) bad = bad + 1;
        if (k < j) refm[15'h0600 + k] = wexp[k];
      end
      chk(bad == 0, "tamamlanan byte'lar yazili, yarim byte yazilmamis");
      n_part_exp = n_part_exp + 1;
      op_chk(2'b10, 0, 0, 0);
      // (c) enjeksiyon SCK high anında: core_rst CS'yi SCK high iken kaldırır -> tCSH = 0
      //     (yalnız abort yolu; beklenen ihlal, açıkça sayılır)
      prep_wr(32); p0 = u_mem.n_partial; tv0 = u_mem.viol_tcsh; j = u_mem.viol_t;
      fork
        do_op(2'b01, 15'h0640, 32, 0);
        begin
          wcnt = 0; while (!(u_mem.in_frame === 1'b1 && u_mem.opc === 8'h02 && u_mem.bitcnt == 24 + 8 * 3 + 2) && wcnt < WAIT_MAX) begin @(negedge clk); wcnt = wcnt + 1; end
          if (wcnt >= WAIT_MAX) begin tst_ok = 0; $display("    HATA: beklenen frame gelmedi (zaman asimi)"); end
          if (wcnt < WAIT_MAX) @(posedge sck_0); @(negedge clk); f_sdi_valid(1'b1); @(negedge clk); r_sdi_valid;
        end
      join
      $display("    (c) SCK high: err %0d kod %h, tamamlanan byte %0d, yarim byte'li CS +%0d, tCSH ihlali +%0d (zamanlama toplam +%0d)",
               last_err, last_code, u_mem.wb_frame, u_mem.n_partial - p0, u_mem.viol_tcsh - tv0, u_mem.viol_t - j);
      chk(last_err === 1 && last_code === 4'hA, "(c) kod A");
      chk(u_mem.viol_tcsh - tv0 == 1 && u_mem.viol_t - j == 1, "(c) tCSH ihlali = 1 (yalniz abort yolu, beklenen)");
      chk(u_mem.n_partial == p0 + 1 && u_mem.wb_frame == 3, "(c) 3 tam byte + yarim byte'li CS +1 (beklenen)");
      bad = 0;
      for (k = 0; k < 32; k = k + 1) begin
        if (k < 3 && u_mem.mem[15'h0640 + k] !== wexp[k]) bad = bad + 1;
        if (k >= 3 && u_mem.mem[15'h0640 + k] !== refm[15'h0640 + k]) bad = bad + 1;
        if (k < 3) refm[15'h0640 + k] = wexp[k];
      end
      chk(bad == 0, "(c) tamamlanan byte'lar yazili, yarim byte yazilmamis");
      n_part_exp = n_part_exp + 1; n_tcsh_exp = n_tcsh_exp + 1;
      op_chk(2'b10, 0, 0, 0);
      tend("T15 beklenmeyen sdi -> kod A, kurtarma; (c) SCK high'ta abort: tCSH ihlali 1 (beklenen)");

      // ---------------- T16
      tbeg("T16 eksik sdi (READ paketinde) -> kod B");
      fork
        do_op(2'b00, 15'h0600, 16, 0);
        begin
          wcnt = 0; while (!(u_mem.in_frame === 1'b1 && u_mem.opc === 8'h03) && wcnt < WAIT_MAX) begin @(negedge clk); wcnt = wcnt + 1; end
          if (wcnt >= WAIT_MAX) begin tst_ok = 0; $display("    HATA: beklenen frame gelmedi (zaman asimi)"); end
          f_sdi_valid(1'b0); end
      join
      r_sdi_valid;
      chk(last_err === 1 && last_code === 4'hB && ready_0 === 0, "kod B");
      $display("    err %0d kod %h", last_err, last_code);
      tend("T16 eksik sdi -> kod B");

      // ---------------- T17
      tbeg("T17 yapisal hata sonrasi start: INIT (WAKE + varlik testi, tPU yok) + islem");
      fr0 = u_mem.n_frames;
      op_chk(2'b00, 15'h0600, 16, 0);
      f = fr0 % 8192;
      $display("    start -> ilk CS v %0.2f us", (u_mem.fr_tf[f] - t_start) / 1000.0);
      chk(u_mem.fr_tf[f] - t_start < 2000.0, "tPU tekrarlanmadi");
      tend("T17 yapisal hata (5/8/9/A/B) sonrasi INIT + islem basarili");

      // ---------------- T18
      tbeg("T18 reset WRITE burst ortasinda (byte 101'in 3. biti)");
      p0 = u_mem.n_partial; prep_wr(256);
      fork
        begin
          ri = 0; wi = 0; wlen = 256;
          @(negedge clk); op_c = 2'b01; addr_c = 15'h2000; len_c = 256; start_c = 1;
          @(negedge clk); start_c = 0;
        end
        begin
          wcnt = 0; while (!(u_mem.in_frame === 1'b1 && u_mem.opc === 8'h02 && u_mem.bitcnt == 24 + 8 * 100 + 3) && wcnt < WAIT_MAX) begin @(negedge clk); wcnt = wcnt + 1; end
          if (wcnt >= WAIT_MAX) begin tst_ok = 0; $display("    HATA: beklenen frame gelmedi (zaman asimi)"); end
          if (wcnt < WAIT_MAX) @(negedge sck_0); #15; rstn = 1'b0; #1;
          chk(cs_0 === 1 && sck_0 === 0 && wp_0 === 1 && hold_0 === 1, "reset aninda CS high, SCK 0, WP/HOLD 1");
          chk(busy_0 === 0 && ready_0 === 0 && wr_ready_0 === 0, "reset aninda busy/ready/wr_ready 0");
        end
      join
      wlen = 0; wr_valid_c = 0;
      #100; @(negedge clk); rstn = 1'b1; t_rel = $realtime;
      chk(u_mem.n_partial == p0 + 1, "model: tek yarim byte'li CS (reset, beklenen)");
      bad = 0;
      for (k = 0; k < 256; k = k + 1) begin
        if (k < 100 && u_mem.mem[15'h2000 + k] !== wexp[k]) bad = bad + 1;
        if (k >= 100 && u_mem.mem[15'h2000 + k] !== refm[15'h2000 + k]) bad = bad + 1;
        if (k < 100) refm[15'h2000 + k] = wexp[k];
      end
      chk(bad == 0, "tamamlanan 100 byte yazildi, yarim byte yazilmadi");
      n_part_exp = n_part_exp + 1;
      fr0 = u_mem.n_frames;
      op_chk(2'b00, 15'h2000, 256, 0);
      f = fr0 % 8192;
      $display("    reset kalkisi -> ilk CS v %0.2f us (tPU %0d us)", (u_mem.fr_tf[f] - t_rel) / 1000.0, TPU_S);
      chk(u_mem.fr_tf[f] - t_rel >= TPU_S * 1000.0, "reset sonrasi tPU beklendi");
      tend("T18 reset frame ortasinda: CS aninda high, tamamlanan byte'lar yazili, yarim byte yazilmamis");

      // ---------------- T19
      tbeg("T19 reset clock dururken (WRITE, byte 11'in 5. biti)");
      p0 = u_mem.n_partial; prep_wr(64);
      fork
        begin
          ri = 0; wi = 0; wlen = 64;
          @(negedge clk); op_c = 2'b01; addr_c = 15'h3000; len_c = 64; start_c = 1;
          @(negedge clk); start_c = 0;
        end
        begin
          wcnt = 0; while (!(u_mem.in_frame === 1'b1 && u_mem.opc === 8'h02 && u_mem.bitcnt == 24 + 8 * 10 + 5) && wcnt < WAIT_MAX) begin @(negedge clk); wcnt = wcnt + 1; end
          if (wcnt >= WAIT_MAX) begin tst_ok = 0; $display("    HATA: beklenen frame gelmedi (zaman asimi)"); end
          if (wcnt < WAIT_MAX) @(negedge sck_0); #12; clk_en = 0; #200;
          rstn = 1'b0; #1;
          chk(cs_0 === 1 && sck_0 === 0 && wp_0 === 1 && hold_0 === 1, "clock yokken reset: CS high, SCK 0, WP/HOLD 1");
          chk(busy_0 === 0 && ready_0 === 0, "clock yokken reset: busy/ready 0");
          #300; clk_en = 1;
        end
      join
      wlen = 0; wr_valid_c = 0;
      clks(5); @(negedge clk); rstn = 1'b1;
      chk(u_mem.n_partial == p0 + 1, "model: tek yarim byte'li CS (beklenen)");
      bad = 0;
      for (k = 0; k < 64; k = k + 1) begin
        if (k < 10 && u_mem.mem[15'h3000 + k] !== wexp[k]) bad = bad + 1;
        if (k >= 10 && u_mem.mem[15'h3000 + k] !== refm[15'h3000 + k]) bad = bad + 1;
        if (k < 10) refm[15'h3000 + k] = wexp[k];
      end
      chk(bad == 0, "tamamlanan 10 byte yazildi, yarim byte yazilmadi");
      n_part_exp = n_part_exp + 1;
      op_chk(2'b00, 15'h3000, 64, 0);
      tend("T19 reset clock dururken: cikislar clock'suz guvenli");

      // ---------------- T20
      tbeg("T20 1 clock'luk reset (READ ortasinda)");
      p0 = u_mem.n_partial;
      fork
        begin
          ri = 0;
          @(negedge clk); op_c = 2'b00; addr_c = 15'h0000; len_c = 512; start_c = 1;
          @(negedge clk); start_c = 0;
        end
        begin
          wcnt = 0; while (!(u_mem.in_frame === 1'b1 && u_mem.opc === 8'h03 && u_mem.bitcnt == 24 + 8 * 20 + 2) && wcnt < WAIT_MAX) begin @(negedge clk); wcnt = wcnt + 1; end
          if (wcnt >= WAIT_MAX) begin tst_ok = 0; $display("    HATA: beklenen frame gelmedi (zaman asimi)"); end
          if (wcnt < WAIT_MAX) @(negedge sck_0); #13; rstn = 1'b0; #1;
          chk(cs_0 === 1 && sck_0 === 0 && busy_0 === 0 && ready_0 === 0 && rd_valid_0 === 0, "1 clk reset: cikislar guvenli");
          #9; rstn = 1'b1;
        end
      join
      chk(u_mem.n_partial == p0 + 1, "model: tek yarim byte'li CS (beklenen)");
      n_part_exp = n_part_exp + 1;
      op_chk(2'b00, 15'h0000, 512, 0);
      tend("T20 1 clock'luk reset, ardindan INIT + islem");

      // ---------------- T21
      tbeg("T21 power-cycle kancasi: WEL = 0, dizi + status korunur, tPU yeniden");
      op_chk(2'b11, 0, 0, 8'h70);
      op_chk(2'b01, 15'h4000, 16, 0);
      @(negedge clk); u_mem.sr[1] = 1'b1;         // WEL'i elle 1 yap: power-cycle 0 yapmalı
      tv0 = u_mem.viol_t;
      u_mem.power_cycle; rstn = 1'b0; clks(3); @(negedge clk); rstn = 1'b1;
      chk(u_mem.sr === 8'h70, "power-cycle: status korundu, WEL = 0");
      op_chk(2'b10, 0, 0, 0); chk(sr_rdata_0 === 8'h70, "RDSR 70");
      op_chk(2'b00, 15'h4000, 16, 0);
      bad = 0; for (k = 0; k < 32768; k = k + 1) if (u_mem.mem[k] !== refm[k]) bad = bad + 1;
      chk(bad == 0, "dizi korundu (tam karsilastirma)");
      chk(u_mem.viol_t == tv0, "model tPU ihlali yok (driver tPU bekledi)");
      op_chk(2'b11, 0, 0, 8'h00);
      // (b) uyurken power-cycle -> standby (s.12): WAKE'siz driver çalışır
      sel = 2;
      chk(u_memn.asleep == 1, "u_memn uykuda");
      u_memn.power_cycle; rstn_n = 1'b0; clks(3); @(negedge clk); rstn_n = 1'b1;
      do_op(2'b10, 0, 0, 0);
      chk(last_err === 0 && ready_2 === 1 && u_memn.asleep == 0, "uyurken power-cycle -> standby, DO_WAKE = false INIT basarili");
      $display("    (b) err %0d ready %0d", last_err, ready_2);
      @(negedge clk); rstn_n = 1'b0; @(negedge clk); run_n = 0;
      sel = 0;
      tend("T21 power-cycle: WEL 0, dizi/status korunur, tPU yeniden; uyurken power-cycle -> standby");
    end

    // ---------------- özet testleri
    tbeg("T22 WEL kotumser model kaniti");
    chk(n_wel_chk > 0, "kontrol yapildi");
    $display("    basarili WRITE/WRSR sonrasi WEL = 0 kontrolu: %0d islem", n_wel_chk);
    tend("T22 her basarili WRITE/WRSR sonrasi model WEL = 0 (WRDI gonderildi)");

    tbeg("T23 MISO zamanlama kosesi");
    $display("    T_V = %0.1f ns, SDI_DELAY = %0d: okuma karsilastirmasi %0d byte, uyusmayan %0d", T_V, SDI_D, n_cmp_bytes, n_rd_bad);
    chk(n_cmp_bytes > 0 && n_rd_bad == 0, "butun okumalar referansla ayni");
    tend("T23 MISO kosesi: butun okumalar referansla ayni");

    tbeg("T24 model zamanlama ihlalleri");
    u_mem.report;
    if (SUBSET == 0) begin u_memv.report; u_memn.report; end
    chk(u_mem.viol_t == n_tcsh_exp && u_mem.viol_tcsh == n_tcsh_exp && u_memv.viol_t == 0 && u_memn.viol_t == 0,
        "zamanlama ihlali 0 (beklenen T15(c) abort tCSH haric)");
    $display("    beklenen ihlal: tCSH %0d (T15(c) abort yolu); gerisi 0 olmali", n_tcsh_exp);
    tend("T24 fSCK, tWH/tWL, tCS, tCSS/tCSH, tSU/tH, mod, tPU, tRDP, HOLD, X ihlali = 0 (abort yolu beklenen tCSH haric)");

    tbeg("T25 komut / CS yapisi");
    chk(u_mem.proto_v == 0, "u_mem protokol hatasi 0");
    chk(u_memv.proto_v == 0, "u_memv protokol hatasi 0");
    chk(u_memn.proto_v == u_memn.viol_sleepcmd, "u_memn: yalniz T12b'deki uykuda-komut (beklenen)");
    chk(u_mem.n_partial == n_part_exp, "yarim byte'li CS yalniz reset testlerinde");
    $display("    yarim byte'li CS: %0d (beklenen %0d: T15 / T15(c) abort, T18-T20 reset)", u_mem.n_partial, n_part_exp);
    tend("T25 tek komut / CS, bit sayilari, opcode, A15, sarma, WEL0 yazma = 0");

    if (SUBSET == 1) begin
      tbeg("T26 SDI_DELAY alt kumesi");
      chk(SDI_D == 1, "SDI_DELAY = 1 ile kosuldu");
      tend("T26 SDI_DELAY = 1: T01, T03-T06 gecti");
    end

    $display("\nTOPLAM: %0d test gecti, %0d kaldi | zamanlama ihlali=%0d (beklenen %0d)  ->  SONUC: %0s",
             n_pass, n_fail, u_mem.viol_t + u_memv.viol_t + u_memn.viol_t, n_tcsh_exp, (n_fail == 0) ? "BASARILI" : "BASARISIZ");
    $finish;
  end

  // güvenlik: toplam simülasyon süresi
  initial begin #400_000_000; $display("HATA: global timeout -> SONUC: BASARISIZ"); $finish; end
endmodule
