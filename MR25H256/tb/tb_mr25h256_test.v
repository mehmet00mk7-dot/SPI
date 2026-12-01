`timescale 1ns/10ps
// ============================================================================
// tb_mr25h256_test.v  -  mr25h256_test_top (GHDL synth netlist) + mr25h256_model: test IP testleri
//
// ANALIZ.md G.2 (T30-T46). Üç DUT (run_mr25h256_test_vhdl.sh netlist'leri, modül adına sonek):
//   u_a (_a): varsayılan generic'ler: USE_CFG_PORTS = false, DEF 0 / 32768, BURST 256, gerçek
//             tPU = tRDP = 400 us, STATUS_FIX = false, HAS_BYPASS = true. T30 (32 KB FULL ALL).
//   u_b (_b): USE_CFG_PORTS = true, TPU_US = TPU_S, TRDP_US = TRDP_S. Testlerin çoğu.
//   u_c (_c): u_b + STATUS_FIX = true, HAS_BYPASS = false, BURST = 100 (256'nın katı olmayan burst).
// Her DUT'un kendi modeli (u_ma, u_mb, u_mc; tPU / tRDP DUT ile aynı). Kullanılmayan DUT'un clock'u durur.
//
// REFERANS: TB, koşu başında model dizisinin kopyasından (refm) ve model kancalarından (aliasing,
// stuck-at, komutlar arası bozma) beklenen c_pass / c_fail / first_fail_* ve koşu sonu bellek
// içeriğini kendi hesaplar (sabit sayı yazılmaz). Pattern tanımları (ANALIZ.md C, Ö-10): 0x55, 0xAA,
// ADDR = a[7:0] ^ {0, a[14:8]}, LFSR = 16 bit Fibonacci (s0^s2^s3^s5), byte başına 8 adım,
// i. byte = s_{i+1}[7:0], seed 0 -> 0xACE1. Temiz koşularda her yazma geçişinden sonra (okuma geçişi
// başlarken) model bölgesi pattern ile birebir karşılaştırılır ("snapshot").
// İç sinyale force (core takılması): Icarus hierarchical, Questa $signal_force.
//
// Parametreler: T_V (model SCK v -> SO), SDI_D (bilgi), TPU_S / TRDP_S (kısa DUT, us), NEG (bilgi).
// Başarıda "SONUC: BASARILI".
// ============================================================================
`ifdef QUESTA
  `define TOP_A mr25h256_test_top #(.SDI_DELAY(SDI_D))
  `define TOP_B mr25h256_test_top #(.USE_CFG_PORTS(1), .TPU_US(TPU_S), .TRDP_US(TRDP_S), .SDI_DELAY(SDI_D))
  `define TOP_C mr25h256_test_top #(.USE_CFG_PORTS(1), .TPU_US(TPU_S), .TRDP_US(TRDP_S), .SDI_DELAY(SDI_D), .STATUS_FIX(1), .HAS_BYPASS(0), .BURST(100))
`else
  `define TOP_A mr25h256_test_top_a
  `define TOP_B mr25h256_test_top_b
  `define TOP_C mr25h256_test_top_c
`endif

module tb_mr25h256_test;
  parameter real T_V = 5.0;
  parameter integer SDI_D = 0;
  parameter integer TPU_S = 20;
  parameter integer TRDP_S = 10;
  parameter integer NEG = 0;
  localparam real T_HO = (NEG != 0) ? T_V : (T_V > 10.0) ? T_V - 10.0 : 0.0;
  localparam integer MAXCLK = 20000000;   // koşu başına 200 ms

  // ---------------------------------------------------------------- clock / reset
  reg clk = 1'b0, clk_en = 1'b0;
  always #5 if (clk_en) clk = ~clk;
  reg run_a = 1'b0, run_b = 1'b1, run_c = 1'b0;
  wire clk_a = clk & run_a, clk_b = clk & run_b, clk_c = clk & run_c;
  reg rstn_a = 1'b1, rstn_b = 1'b1, rstn_c = 1'b1;
  initial begin #2; rstn_a = 1'b0; rstn_b = 1'b0; rstn_c = 1'b0; end

  // ---------------------------------------------------------------- ortak girişler
  integer sel = 1;                 // 0: u_a, 1: u_b, 2: u_c
  reg start_c = 0, stop_c = 0; reg [1:0] mode_c = 0; reg [2:0] psel_c = 0; reg [15:0] seed_c = 0;
  reg [14:0] saddr_c = 0; reg [15:0] slen_c = 0; reg bypass_c = 0;
  reg xstart_c = 0; reg [1:0] xop_c = 0; reg [14:0] xaddr_c = 0; reg [15:0] xlen_c = 0;
  reg [7:0] xwdata_c = 0; reg xwvalid_c = 0; reg [7:0] xsrw_c = 0;

  // ---------------------------------------------------------------- DUT'lar
  `define DUT_PORTS(S, K) \
    wire [31:0] c_pass_``S, c_fail_``S; wire test_result_``S, busy_``S, done_``S; \
    wire [2:0] phase_``S, pat_cur_``S; wire [3:0] test_err_``S, drv_err_``S; \
    wire [14:0] ff_addr_``S; wire [7:0] ff_exp_``S, ff_act_``S; \
    wire xwready_``S, xrvalid_``S, xrlast_``S, xready_``S, xbusy_``S, xdone_``S, xerr_``S; \
    wire [7:0] xrdata_``S, xsrr_``S; wire [3:0] xerrc_``S; \
    wire cs_``S, sck_``S, mosi_``S, miso_``S, wp_``S, hold_``S;
  `DUT_PORTS(a, 0)
  `DUT_PORTS(b, 1)
  `DUT_PORTS(c, 2)

  reg pull_a = 1'b1, pull_b = 1'b1, pull_c = 1'b1;
  assign (weak1, weak0) miso_a = pull_a;
  assign (weak1, weak0) miso_b = pull_b;
  assign (weak1, weak0) miso_c = pull_c;

  `define DUT_INST(TOP, U, S, K, CK, RS) \
  TOP U (.clk(CK), .rst_n(RS), .start(start_c & (sel == K)), .stop(stop_c & (sel == K)), .mode(mode_c), \
    .pattern_sel(psel_c), .seed(seed_c), .start_addr(saddr_c), .len(slen_c), \
    .c_pass(c_pass_``S), .c_fail(c_fail_``S), .test_result(test_result_``S), .busy(busy_``S), .done(done_``S), \
    .phase(phase_``S), .pat_cur(pat_cur_``S), .test_err(test_err_``S), .drv_err_code(drv_err_``S), \
    .first_fail_addr(ff_addr_``S), .first_fail_exp(ff_exp_``S), .first_fail_act(ff_act_``S), \
    .bypass(bypass_c), .ext_start(xstart_c & (sel == K)), .ext_op(xop_c), .ext_addr(xaddr_c), .ext_len(xlen_c), \
    .ext_wr_data(xwdata_c), .ext_wr_valid(xwvalid_c & (sel == K)), .ext_wr_ready(xwready_``S), \
    .ext_rd_data(xrdata_``S), .ext_rd_valid(xrvalid_``S), .ext_rd_last(xrlast_``S), .ext_sr_wdata(xsrw_c), \
    .ext_sr_rdata(xsrr_``S), .ext_ready(xready_``S), .ext_busy(xbusy_``S), .ext_done(xdone_``S), \
    .ext_err(xerr_``S), .ext_err_code(xerrc_``S), \
    .spi_cs_n(cs_``S), .spi_sclk(sck_``S), .spi_mosi(mosi_``S), .spi_miso(miso_``S), .spi_wp_n(wp_``S), .spi_hold_n(hold_``S));
  `DUT_INST(`TOP_A, u_a, a, 0, clk_a, rstn_a)
  `DUT_INST(`TOP_B, u_b, b, 1, clk_b, rstn_b)
  `DUT_INST(`TOP_C, u_c, c, 2, clk_c, rstn_c)

  mr25h256_model #(.T_V(T_V), .T_HO(T_HO), .T_PU(400000.0), .T_RDP(400000.0), .SEED(101))
    u_ma (.cs_n(cs_a), .sck(sck_a), .si(mosi_a), .so(miso_a), .wp_n(wp_a), .hold_n(hold_a));
  mr25h256_model #(.T_V(T_V), .T_HO(T_HO), .T_PU(TPU_S * 1000.0), .T_RDP(TRDP_S * 1000.0), .SEED(202))
    u_mb (.cs_n(cs_b), .sck(sck_b), .si(mosi_b), .so(miso_b), .wp_n(wp_b), .hold_n(hold_b));
  mr25h256_model #(.T_V(T_V), .T_HO(T_HO), .T_PU(TPU_S * 1000.0), .T_RDP(TRDP_S * 1000.0), .SEED(303))
    u_mc (.cs_n(cs_c), .sck(sck_c), .si(mosi_c), .so(miso_c), .wp_n(wp_c), .hold_n(hold_c));

  // ---------------------------------------------------------------- seçili DUT mux'u
  `define MUX(N) ((sel == 0) ? N``_a : (sel == 1) ? N``_b : N``_c)
  wire [31:0] c_pass_m = `MUX(c_pass), c_fail_m = `MUX(c_fail);
  wire result_m = `MUX(test_result), busy_m = `MUX(busy), done_m = `MUX(done);
  wire [2:0] phase_m = `MUX(phase), patc_m = `MUX(pat_cur);
  wire [3:0] terr_m = `MUX(test_err), derr_m = `MUX(drv_err);
  wire [14:0] ffa_m = `MUX(ff_addr); wire [7:0] ffe_m = `MUX(ff_exp), ffx_m = `MUX(ff_act);
  wire xwready_m = `MUX(xwready), xrvalid_m = `MUX(xrvalid), xrlast_m = `MUX(xrlast);
  wire xready_m = `MUX(xready), xbusy_m = `MUX(xbusy), xdone_m = `MUX(xdone), xerr_m = `MUX(xerr);
  wire [7:0] xrdata_m = `MUX(xrdata), xsrr_m = `MUX(xsrr); wire [3:0] xerrc_m = `MUX(xerrc);
  wire cs_m = `MUX(cs), sck_m = `MUX(sck);

  // ---------------------------------------------------------------- model erişimi (seçili)
  function [7:0] mm(input [14:0] a);
    case (sel) 0: mm = u_ma.mem[a]; 1: mm = u_mb.mem[a]; default: mm = u_mc.mem[a]; endcase
  endfunction
  function integer m_frames(input integer d);
    case (sel) 0: m_frames = u_ma.n_frames; 1: m_frames = u_mb.n_frames; default: m_frames = u_mc.n_frames; endcase
  endfunction
  function integer m_csfall(input integer d);
    case (sel) 0: m_csfall = u_ma.n_csfall; 1: m_csfall = u_mb.n_csfall; default: m_csfall = u_mc.n_csfall; endcase
  endfunction
  function integer m_wbytes(input integer d);
    case (sel) 0: m_wbytes = u_ma.n_wbytes; 1: m_wbytes = u_mb.n_wbytes; default: m_wbytes = u_mc.n_wbytes; endcase
  endfunction
  function [7:0] m_frop(input integer k);
    case (sel) 0: m_frop = u_ma.fr_op[k % 8192]; 1: m_frop = u_mb.fr_op[k % 8192]; default: m_frop = u_mc.fr_op[k % 8192]; endcase
  endfunction
  function integer m_frbits(input integer k);
    case (sel) 0: m_frbits = u_ma.fr_bits[k % 8192]; 1: m_frbits = u_mb.fr_bits[k % 8192]; default: m_frbits = u_mc.fr_bits[k % 8192]; endcase
  endfunction
  function [7:0] m_sr(input integer d);
    case (sel) 0: m_sr = u_ma.sr; 1: m_sr = u_mb.sr; default: m_sr = u_mc.sr; endcase
  endfunction
  task m_set_sr(input [7:0] v); case (sel) 0: u_ma.sr = v; 1: u_mb.sr = v; default: u_mc.sr = v; endcase endtask
  task m_corrupt(input [14:0] a, input [7:0] mk); case (sel) 0: u_ma.corrupt(a, mk); 1: u_mb.corrupt(a, mk); default: u_mc.corrupt(a, mk); endcase endtask
  task m_power_cycle; case (sel) 0: u_ma.power_cycle; 1: u_mb.power_cycle; default: u_mc.power_cycle; endcase endtask

  // kancalar: TB aynası + model
  reg h_alias_en = 0; reg [14:0] h_alias_a = 0, h_alias_b = 0;
  reg h_stuck_en = 0; reg [14:0] h_stuck_addr = 0; integer h_stuck_bit = 0; reg h_stuck_val = 0;
  task hooks_apply;
    begin
      case (sel)
        0: begin u_ma.alias_en = h_alias_en; u_ma.alias_a = h_alias_a; u_ma.alias_b = h_alias_b;
                 u_ma.stuck_en = h_stuck_en; u_ma.stuck_addr = h_stuck_addr; u_ma.stuck_bit = h_stuck_bit; u_ma.stuck_val = h_stuck_val; end
        1: begin u_mb.alias_en = h_alias_en; u_mb.alias_a = h_alias_a; u_mb.alias_b = h_alias_b;
                 u_mb.stuck_en = h_stuck_en; u_mb.stuck_addr = h_stuck_addr; u_mb.stuck_bit = h_stuck_bit; u_mb.stuck_val = h_stuck_val; end
        default: begin u_mc.alias_en = h_alias_en; u_mc.alias_a = h_alias_a; u_mc.alias_b = h_alias_b;
                 u_mc.stuck_en = h_stuck_en; u_mc.stuck_addr = h_stuck_addr; u_mc.stuck_bit = h_stuck_bit; u_mc.stuck_val = h_stuck_val; end
      endcase
    end
  endtask
  task hooks_clear; begin h_alias_en = 0; h_stuck_en = 0; hooks_apply; end endtask

  // core takılması (u_b içindeki driver <-> core cmd_ready)
`ifdef QUESTA
  task f_cmd_ready0; $signal_force("/tb_mr25h256_test/u_b/u_mem/cmd_ready", "0", 0, 3, -1, 0); endtask
  task r_cmd_ready;  $signal_release("/tb_mr25h256_test/u_b/u_mem/cmd_ready"); endtask
`else
  task f_cmd_ready0; force u_b.u_mem.cmd_ready = 1'b0; endtask
  task r_cmd_ready;  release u_b.u_mem.cmd_ready; endtask
`endif

  // ---------------------------------------------------------------- referans
  reg [7:0] refm [0:32767];
  function [15:0] step8(input [15:0] s_in);
    integer k; reg [15:0] s; reg b;
    begin s = s_in; for (k = 0; k < 8; k = k + 1) begin b = s[0] ^ s[2] ^ s[3] ^ s[5]; s = {b, s[15:1]}; end step8 = s; end
  endfunction
  function [14:0] phys(input [14:0] a); phys = (h_alias_en && a == h_alias_b) ? h_alias_a : a; endfunction
  function [7:0] rd_ref(input [14:0] a);
    reg [7:0] v; begin v = refm[phys(a)]; if (h_stuck_en && phys(a) == h_stuck_addr) v[h_stuck_bit] = h_stuck_val; rd_ref = v; end
  endfunction
  // pattern değeri; lf = s_{i+1}
  function [7:0] patv(input integer code, input [14:0] a, input [15:0] lf);
    case (code)
      1: patv = 8'h55; 2: patv = 8'hAA; 3: patv = a[7:0] ^ {1'b0, a[14:8]}; 4: patv = lf[7:0];
      default: patv = 8'h00;   // 5: CLEAR_VALUE (varsayılan 0x00)
    endcase
  endfunction
  // geçiş listesi (RTL'den bağımsız yazılmış)
  integer st_n; integer st_pat [0:15]; integer st_act [0:15];
  task steps(input [1:0] m, input [2:0] p);
    integer pp; begin
      pp = (p == 0) ? 3 : p; st_n = 0;
      if (m == 0 && p == 0) begin
        for (st_n = 0; st_n < 10; st_n = st_n + 1) begin st_pat[st_n] = st_n / 2 + 1; st_act[st_n] = st_n % 2; end
      end else if (m == 0) begin
        st_pat[0] = pp; st_act[0] = 0; st_pat[1] = pp; st_act[1] = 1; st_pat[2] = 5; st_act[2] = 0; st_pat[3] = 5; st_act[3] = 1; st_n = 4;
      end else if (m == 1) begin
        st_pat[0] = pp; st_act[0] = 0; st_n = 1;
      end else begin
        st_pat[0] = pp; st_act[0] = 1; st_pat[1] = 5; st_act[1] = 0; st_pat[2] = 5; st_act[2] = 1; st_n = 3;
      end
    end
  endtask
  task ref_sync; integer k; begin for (k = 0; k < 32768; k = k + 1) refm[k] = mm(k); end endtask
  // beklenenler
  integer e_pass, e_fail; reg [14:0] e_ffa; reg [7:0] e_ffe, e_ffx;
  task ref_run(input [1:0] m, input [2:0] p, input [15:0] sd, input [14:0] a0, input [15:0] l,
               input integer corr_step, input [14:0] corr_a, input [7:0] corr_m);
    integer s, i; reg [15:0] lf; reg [14:0] a; reg [7:0] d, v; begin
      e_pass = 0; e_fail = 0; e_ffa = 0; e_ffe = 0; e_ffx = 0;
      steps(m, p);
      for (s = 0; s < st_n; s = s + 1) begin
        lf = (sd == 0) ? 16'hACE1 : sd;
        for (i = 0; i < l; i = i + 1) begin
          a = a0 + i; lf = step8(lf); d = patv(st_pat[s], a, lf);
          if (st_act[s] == 0) refm[phys(a)] = d;
          else begin
            v = rd_ref(a);
            if (v === d) e_pass = e_pass + 1;
            else begin if (e_fail == 0) begin e_ffa = a; e_ffe = d; e_ffx = v; end e_fail = e_fail + 1; end
          end
        end
        if (s == corr_step) refm[phys(corr_a)] = refm[phys(corr_a)] ^ corr_m;
      end
    end
  endtask

  // ---------------------------------------------------------------- snapshot: okuma geçişi başlarken bölge = pattern
  reg snap_en = 0; reg [14:0] snap_a0; reg [15:0] snap_len, snap_seed; integer n_snap = 0, n_snap_bad = 0;
  reg [2:0] phase_p = 0;
  always @(negedge clk) begin
    if (snap_en && phase_m !== phase_p && (phase_m == 3'd3 || phase_m == 3'd5)) snap_check;
    phase_p = phase_m;
  end
  task snap_check;
    integer i, code, bad; reg [15:0] lf; reg [14:0] a; begin
      code = (phase_m == 3'd5) ? 5 : patc_m; lf = (snap_seed == 0) ? 16'hACE1 : snap_seed; bad = 0;
      for (i = 0; i < snap_len; i = i + 1) begin
        a = snap_a0 + i; lf = step8(lf);
        if (mm(a) !== patv(code, a, lf)) begin
          if (bad < 2) $display("      snapshot farki: pattern %0d adres %04h model %02h beklenen %02h", code, a, mm(a), patv(code, a, lf));
          bad = bad + 1;
        end
      end
      n_snap = n_snap + 1; if (bad) n_snap_bad = n_snap_bad + 1;
    end
  endtask

  // ---------------------------------------------------------------- test altyapısı
  integer n_pass = 0, n_fail = 0;
  reg tst_ok;
  task tbeg(input [8*120:1] name); begin tst_ok = 1; $display("\n--- %0s", name); end endtask
  task chk(input c, input [8*120:1] msg); begin if (c !== 1'b1) begin tst_ok = 0; $display("    HATA: %0s", msg); end end endtask
  task tend(input [8*120:1] name);
    begin
      if (tst_ok) begin n_pass = n_pass + 1; $display("  PASS  %0s", name); end
      else begin n_fail = n_fail + 1; $display("  FAIL  %0s", name); end
    end
  endtask
  task clks(input integer n); repeat (n) @(posedge clk); endtask

  integer n_done = 0;
  always @(negedge clk) if (done_m === 1'b1) n_done = n_done + 1;

  // koşu sonucu
  reg [31:0] r_pass, r_fail; reg r_result; reg [3:0] r_terr, r_derr; reg [2:0] r_phase;
  reg [14:0] r_ffa; reg [7:0] r_ffe, r_ffx; real t_start, t_dur;

  task start_test(input [1:0] m, input [2:0] p, input [15:0] sd, input [14:0] a0, input [15:0] l);
    begin
      @(negedge clk); mode_c = m; psel_c = p; seed_c = sd; saddr_c = a0; slen_c = l; start_c = 1'b1;
      @(negedge clk); start_c = 1'b0; t_start = $realtime - 10.0;
    end
  endtask
  task wait_done;
    integer to; begin
      to = 0;
      while (to < MAXCLK) begin @(posedge clk); #1; if (done_m === 1'b1) to = MAXCLK + 1; else to = to + 1; end
      if (to == MAXCLK) $display("    HATA: done gelmedi");
      t_dur = $realtime - 1.0 - t_start;
      @(negedge clk); #1;
      r_pass = c_pass_m; r_fail = c_fail_m; r_result = result_m; r_terr = terr_m; r_derr = derr_m;
      r_phase = phase_m; r_ffa = ffa_m; r_ffe = ffe_m; r_ffx = ffx_m;
    end
  endtask
  task run_test(input [1:0] m, input [2:0] p, input [15:0] sd, input [14:0] a0, input [15:0] l);
    begin start_test(m, p, sd, a0, l); wait_done; end
  endtask
  task show;
    $display("    sonuc: c_pass %0d c_fail %0d test_result %0d test_err %0d drv_err %h phase %0d ilk fail %04h/%02h/%02h, %0.2f us",
             r_pass, r_fail, r_result, r_terr, r_derr, r_phase, r_ffa, r_ffe, r_ffx, t_dur / 1000.0);
  endtask
  // referansla karşılaştırma + koşu sonu bellek (32 KB) refm ile aynı
  task chk_ref;
    integer k, bad; begin
      show;
      $display("    beklenen: c_pass %0d c_fail %0d ilk fail %04h/%02h/%02h", e_pass, e_fail, e_ffa, e_ffe, e_ffx);
      chk(r_pass == e_pass && r_fail == e_fail, "c_pass / c_fail referansla ayni");
      chk(r_result === ((e_fail == 0 && r_terr == 0) ? 1'b1 : 1'b0), "test_result");
      if (e_fail > 0) chk(r_ffa === e_ffa && r_ffe === e_ffe && r_ffx === e_ffx, "first_fail_addr/exp/act");
      else chk(r_ffa === 0 && r_ffe === 0 && r_ffx === 0, "first_fail_* = 0");
      chk(r_terr === 4'h0 && r_phase === (e_fail == 0 ? 3'd6 : 3'd7), "test_err 0, phase 6/7");
      bad = 0; for (k = 0; k < 32768; k = k + 1) if (mm(k) !== refm[k]) bad = bad + 1;
      chk(bad == 0, "model dizisi (32 KB) referansla ayni");
      if (bad) $display("      %0d byte farkli", bad);
    end
  endtask
  task chk_region_val(input [14:0] a0, input [15:0] l, input [7:0] v);
    integer k, bad; begin bad = 0; for (k = 0; k < l; k = k + 1) if (mm(a0 + k) !== v) bad = bad + 1;
      chk(bad == 0, "bolge tamamen CLEAR_VALUE"); end
  endtask
  // temiz koşu: referans + snapshot
  task clean_run(input [1:0] m, input [2:0] p, input [15:0] sd, input [14:0] a0, input [15:0] l);
    integer sb; begin
      ref_sync; ref_run(m, p, sd, a0, l, -1, 0, 0);
      snap_a0 = a0; snap_len = l; snap_seed = sd; sb = n_snap_bad; snap_en = 1;
      run_test(m, p, sd, a0, l);
      snap_en = 0;
      chk_ref;
      chk(n_snap_bad == sb, "yazma gecisleri sonrasi bolge = pattern (snapshot)");
    end
  endtask
  task dut_reset(input integer k);
    begin
      @(negedge clk);
      case (k) 0: rstn_a = 0; 1: rstn_b = 0; default: rstn_c = 0; endcase
      clks(3); @(negedge clk);
      case (k) 0: rstn_a = 1; 1: rstn_b = 1; default: rstn_c = 1; endcase
    end
  endtask
  task use_dut(input integer k);
    begin
      @(negedge clk); sel = k; run_a = (k == 0); run_b = (k == 1); run_c = (k == 2);
      clks(2); @(negedge clk);
      case (k) 0: rstn_a = 1; 1: rstn_b = 1; default: rstn_c = 1; endcase
    end
  endtask
  // sınırlı faz bekleme (test erken biterse asılı kalmaz)
  task wait_phase(input [2:0] p);
    integer w; begin
      w = 0; while (phase_m !== p && w < 3000000) begin @(negedge clk); w = w + 1; end
      if (w >= 3000000) begin tst_ok = 0; $display("    HATA: phase %0d gelmedi", p); end
    end
  endtask
  function integer cnt_ops(input integer f0, input [7:0] o);   // f0'dan beri o opcode'lu frame
    integer k, n; begin n = 0; for (k = f0; k < m_frames(0); k = k + 1) if (m_frop(k) == o) n = n + 1; cnt_ops = n; end
  endfunction

  // ---------------------------------------------------------------- ext (bypass) işlemleri
  reg [7:0] xw [0:4095]; reg [7:0] xr [0:4095]; integer xwi = 0, xwlen = 0, xri = 0;
  always @(posedge clk) begin
    if (xwvalid_c && xwready_m === 1'b1) begin xwi = xwi + 1; xwvalid_c <= 1'b0; end
    else if (!xwvalid_c && xwi < xwlen) begin xwvalid_c <= 1'b1; xwdata_c <= xw[xwi]; end
  end
  always @(negedge clk) if (xrvalid_m === 1'b1) begin if (xri < 4096) xr[xri] = xrdata_m; xri = xri + 1; end
  reg x_err; reg [3:0] x_code;
  task ext_op(input [1:0] o, input [14:0] a, input [15:0] l, input [7:0] s);
    integer to; begin
      xwi = 0; xri = 0; xwlen = (o == 2'b01) ? l : 0;
      @(negedge clk); xop_c = o; xaddr_c = a; xlen_c = l; xsrw_c = s; xstart_c = 1;
      @(negedge clk); xstart_c = 0;
      to = 0; while (to < 2000000) begin @(posedge clk); #1; if (xdone_m === 1'b1) to = 2000001; else to = to + 1; end
      if (to == 2000000) $display("    HATA: ext done gelmedi");
      x_err = xerr_m; x_code = xerrc_m; xwlen = 0;
      @(negedge clk);
    end
  endtask

  // ---------------------------------------------------------------- testler
  integer k, j, f0, cs0, w0, d0, bad, vt0, np0, np_exp = 0;
  reg [14:0] aa; reg [15:0] lf;

  initial begin
    $display("tb_mr25h256_test: T_V = %0.1f ns (T_HO %0.1f), SDI_DELAY = %0d, kisa DUT tPU = %0d us tRDP = %0d us%0s",
             T_V, T_HO, SDI_D, TPU_S, TRDP_S, NEG ? "  [NEGATIF KOSE]" : "");
    lf = step8(16'hACE1); $write("    LFSR (seed 0 -> ACE1) ilk byte'lar:");
    for (k = 0; k < 6; k = k + 1) begin $write(" %02h", lf[7:0]); lf = step8(lf); end $display("");
    #20; clk_en = 1; clks(5);

    // ---------------- T30
    tbeg("T30 FULL / ALL / 32 KB (u_a: USE_CFG_PORTS = false, DEF 0/32768, gercek tPU/tRDP)");
    use_dut(0);
    // portlara anlamsız bölge: yok sayılmalı (DEF_* kullanılır)
    ref_sync; ref_run(2'b00, 3'b000, 16'h0000, 15'h0000, 16'h8000, -1, 0, 0);
    snap_a0 = 0; snap_len = 16'h8000; snap_seed = 0; snap_en = 1;
    run_test(2'b00, 3'b000, 16'h0000, 15'h1234, 16'h0005);
    snap_en = 0;
    chk_ref;
    chk(r_pass == 5 * 32768 && r_fail == 0 && r_result === 1'b1, "c_pass = 5 x 32768, c_fail 0, test_result 1");
    chk(n_snap == 5 && n_snap_bad == 0, "5 yazma gecisi sonrasi bolge = pattern");
    chk_region_val(0, 16'h8000, 8'h00);
    chk(u_ma.viol_t == 0 && u_ma.proto_v == 0 && u_ma.n_partial == 0, "model ihlali 0");
    $display("    32 KB FULL ALL sure (start -> done, INIT dahil): %0.3f ms; snapshot %0d", t_dur / 1e6, n_snap);
    u_ma.report;
    tend("T30 FULL ALL 32 KB: c_pass 163840, c_fail 0, test_result 1, bolge 0x00, ihlal 0");

    use_dut(1);
    @(negedge clk); rstn_a = 0; @(negedge clk); run_a = 0;

    // ---------------- T31
    tbeg("T31 tek tek pattern'ler, kucuk bolgeler (u_b)");
    clean_run(2'b00, 3'b001, 0, 15'h1234, 700);   chk(r_pass == 1400, "0x55: c_pass = 2 x 700");
    clean_run(2'b00, 3'b010, 0, 15'h7D00, 16'h0300); chk(r_pass == 2 * 16'h0300, "0xAA, 0x7FFF'te biten bolge");
    clean_run(2'b00, 3'b011, 0, 15'h0101, 513);   chk(r_pass == 1026, "ADDR");
    clean_run(2'b00, 3'b100, 0, 15'h2000, 600);   chk(r_pass == 1200, "LFSR seed 0 (-> ACE1)");
    clean_run(2'b00, 3'b100, 16'h1D2C, 15'h7C00, 1024); chk(r_pass == 2048, "LFSR seed 1D2C, 0x7FFF'te biten");
    clean_run(2'b00, 3'b000, 16'h0007, 15'h0F00, 300); chk(r_pass == 1500, "ALL kucuk bolge");
    chk(u_mb.n_wrap == 0, "adres sarmasi yok");
    tend("T31 0x55, 0xAA, ADDR, LFSR (2 seed), ALL; start_addr != 0, 0x7FFF'te biten bolge; snapshot");

    // ---------------- T32
    tbeg("T32 USE_CFG_PORTS false / true");
    chk(1'b1, "");
    $display("    false: T30 (u_a) portlarda 0x1234/5 varken DEF 0/32768 kullanildi (c_pass 163840)");
    $display("    true : T31 (u_b) portlardaki bolgeler kullanildi, bolge disi degismedi (32 KB karsilastirma)");
    tend("T32 USE_CFG_PORTS: false -> DEF_*, true -> portlar");

    // ---------------- T33
    tbeg("T33 kalicilik: WRITE_ONLY -> power-cycle + DUT reset -> CHECK_CLEAR");
    for (j = 0; j < 2; j = j + 1) begin
      if (j == 0) begin aa = 15'h3000; lf = 0; end else begin aa = 15'h3800; lf = 16'hBEEF; end
      ref_sync; ref_run(2'b01, (j == 0) ? 3'b000 : 3'b100, lf, aa, 400, -1, 0, 0);
      run_test(2'b01, (j == 0) ? 3'b000 : 3'b100, lf, aa, 400); chk_ref;
      chk(r_pass == 0 && r_fail == 0 && r_result === 1'b1, "WRITE_ONLY: sayaclar 0, test_result 1");
      m_power_cycle; dut_reset(1);
      chk(u_mb.sr[1] === 1'b0, "power-cycle: WEL 0");
      ref_sync; ref_run(2'b10, (j == 0) ? 3'b000 : 3'b100, lf, aa, 400, -1, 0, 0);
      run_test(2'b10, (j == 0) ? 3'b000 : 3'b100, lf, aa, 400); chk_ref;
      chk(r_pass == 800 && r_result === 1'b1, "CHECK_CLEAR: c_pass = 2 x 400, test_result 1");
      chk_region_val(aa, 400, 8'h00);
    end
    tend("T33 WRITE_ONLY (ADDR, LFSR) -> power-cycle -> CHECK_CLEAR: pass, bolge 0x00");

    // ---------------- T34
    tbeg("T34 kalicilik + arada bozulan byte; yanlis seed");
    ref_sync; ref_run(2'b01, 3'b011, 0, 15'h3400, 300, -1, 0, 0);
    run_test(2'b01, 3'b011, 0, 15'h3400, 300); chk(r_result === 1'b1, "WRITE_ONLY");
    m_power_cycle; dut_reset(1);
    m_corrupt(15'h3400 + 77, 8'h10);
    ref_sync; ref_run(2'b10, 3'b011, 0, 15'h3400, 300, -1, 0, 0);
    run_test(2'b10, 3'b011, 0, 15'h3400, 300); chk_ref;
    chk(r_fail == 1 && r_ffa == 15'h3400 + 77 && r_result === 1'b0, "c_fail = 1, ilk hata adresi 0x344D");
    chk_region_val(15'h3400, 300, 8'h00);
    ref_sync; ref_run(2'b01, 3'b100, 16'h0001, 15'h3600, 200, -1, 0, 0);
    run_test(2'b01, 3'b100, 16'h0001, 15'h3600, 200);
    ref_sync; ref_run(2'b10, 3'b100, 16'h0002, 15'h3600, 200, -1, 0, 0);
    run_test(2'b10, 3'b100, 16'h0002, 15'h3600, 200); chk_ref;
    chk(r_fail > 0 && r_result === 1'b0, "yanlis seed: c_fail > 0 (referansla ayni)");
    tend("T34 bozulan byte -> c_fail 1 ve ilk hata adresi; yanlis seed yakalanir; temizleme yapilir");

    // ---------------- T35
    tbeg("T35 stuck-at-0 / stuck-at-1, bit 0..7 (16 alt kosu), FULL ALL 64 B: karsilastiricinin her biti");
    for (j = 0; j < 16; j = j + 1) begin
      h_stuck_en = 1; h_stuck_bit = j % 8; h_stuck_val = j / 8;
      h_stuck_addr = 15'h4000 + 3 + j * 3;            // her alt koşuda farklı hücre
      hooks_apply;
      ref_sync; ref_run(2'b00, 3'b000, 16'h0055 + j, 15'h4000, 64, -1, 0, 0);
      run_test(2'b00, 3'b000, 16'h0055 + j, 15'h4000, 64);
      $display("    alt kosu %0d: stuck-at-%0d bit %0d hucre %04h", j, h_stuck_val, h_stuck_bit, h_stuck_addr);
      chk_ref;
      chk(r_fail > 0 && r_ffa == h_stuck_addr && r_result === 1'b0, "c_fail > 0 (referans), ilk hata stuck hucre");
      chk(((r_ffe ^ r_ffx) == (8'h01 << h_stuck_bit)) && r_ffx[h_stuck_bit] == h_stuck_val, "ilk hatada yalniz stuck bit farkli");
    end
    hooks_clear;
    tend("T35 stuck-at-0/1 x bit 0..7: c_fail ve first_fail_* her alt kosuda referansla birebir");

    // ---------------- T36
    tbeg("T36 adres aliasing (0x5040 -> 0x5000 hucresi): 0x55/0xAA gecer, ADDR/LFSR yakalar");
    h_alias_en = 1; h_alias_a = 15'h5000; h_alias_b = 15'h5040; hooks_apply;
    for (j = 1; j <= 4; j = j + 1) begin
      ref_sync; ref_run(2'b00, j[2:0], 0, 15'h5000, 128, -1, 0, 0);
      run_test(2'b00, j[2:0], 0, 15'h5000, 128); chk_ref;
      if (j <= 2) chk(r_fail == 0 && r_result === 1'b1, "0x55 / 0xAA aliasing'i goremez (beklenen)");
      else chk(r_fail > 0 && r_result === 1'b0, "ADDR / LFSR aliasing'i yakalar");
    end
    hooks_clear;
    tend("T36 aliasing: 0x55 / 0xAA gecer, ADDR ve LFSR yakalar (adrese ozgu pattern gerekcesi)");

    // ---------------- T37
    tbeg("T37 yazma ile okuma gecisi arasinda byte bozma (0xAA, 0x09F4 ^ 0x01)");
    ref_sync; ref_run(2'b00, 3'b010, 0, 15'h0800, 512, 0, 15'h09F4, 8'h01);
    fork
      run_test(2'b00, 3'b010, 0, 15'h0800, 512);
      begin wait_phase(3'd3); m_corrupt(15'h09F4, 8'h01); end
    join
    chk_ref;
    chk(r_fail == 1 && r_ffa == 15'h09F4 && r_ffe == 8'hAA && r_ffx == 8'hAB, "c_fail 1, ilk hata 09F4 AA/AB");
    tend("T37 komutlar arasi bozma -> c_fail 1, first_fail dogru");

    // ---------------- T38
    tbeg("T38 status 0x00 degil");
    m_set_sr(8'h04); f0 = m_frames(0); w0 = m_wbytes(0);
    run_test(2'b00, 3'b001, 0, 15'h6000, 200); show;
    chk(r_terr == 4'h1 && r_result === 1'b0 && r_phase == 3'd7, "STATUS_FIX = false: test_err 1");
    chk(m_wbytes(0) == w0 && cnt_ops(f0, 8'h02) == 0 && cnt_ops(f0, 8'h01) == 0 && m_sr(0) == 8'h04,
        "hic WRITE / WRSR yok, status degismedi");
    m_set_sr(8'h00);
    use_dut(2);
    for (j = 0; j < 2; j = j + 1) begin
      m_set_sr(j == 0 ? 8'h04 : 8'h8C); f0 = m_frames(0);
      ref_sync; ref_run(2'b00, 3'b001, 0, 15'h6000, 250, -1, 0, 0);
      run_test(2'b00, 3'b001, 0, 15'h6000, 250); chk_ref;
      chk(r_result === 1'b1 && m_sr(0) == 8'h00 && cnt_ops(f0, 8'h01) == 1, "STATUS_FIX = true: WRSR 00, test gecer");
      $display("    baslangic status %02h -> son status %02h, WRSR frame %0d (WP = 1 surekli: SRWD = 1 iken de yazilabilir, Tbl 5)",
               (j == 0) ? 8'h04 : 8'h8C, m_sr(0), cnt_ops(f0, 8'h01));
    end
    tend("T38 STATUS_FIX false -> test_err 1, yazma yok; true -> status 00, test gecer (BP=01 ve SRWD=1+BP=11)");

    // ---------------- T39
    tbeg("T39 STATUS_FIX_FAIL (model WRSR'yi yok sayar)");
    m_set_sr(8'h04); u_mc.wrsr_ignore = 1;
    run_test(2'b00, 3'b001, 0, 15'h6000, 100); show;
    chk(r_terr == 4'h2 && r_result === 1'b0, "test_err 2");
    u_mc.wrsr_ignore = 0; m_set_sr(8'h00);
    tend("T39 status duzeltilemezse test_err 2");

    // ---------------- C ile BURST = 100 ve kısmi burst
    tbeg("T31b BURST = 100 (u_c): 256'nin kati olmayan burst + kismi son burst");
    clean_run(2'b00, 3'b000, 16'h4321, 15'h1111, 333);
    chk(r_pass == 5 * 333, "c_pass = 5 x 333");
    tend("T31b BURST = 100: generator burst sinirlarinda kesilmez (LFSR dahil)");

    use_dut(1);

    // ---------------- T40
    tbeg("T40 test ortasinda driver hatasi: core takilmasi; cip yok");
    fork
      run_test(2'b00, 3'b000, 0, 15'h0000, 2048);
      begin wait_phase(3'd2); clks(3000); f_cmd_ready0; end
    join
    r_cmd_ready; show;
    chk(r_terr == 4'h3 && r_derr == 4'h8 && r_result === 1'b0, "test_err 3, drv_err_code 8 (PROGRESS_TIMEOUT)");
    u_mb.nodev = 3; dut_reset(1);
    run_test(2'b00, 3'b001, 0, 15'h0000, 64); show;
    chk(r_terr == 4'h3 && r_derr == 4'h2 && r_result === 1'b0, "cip yok: test_err 3, drv_err_code 2");
    u_mb.nodev = 0;
    tend("T40 driver hatasi -> test_err 3, drv_err_code driver'in kodu, test_result 0");

    // ---------------- T41
    tbeg("T41 stop: yazma burst'unde, okuma burst'unde, INIT sirasinda");
    for (j = 0; j < 3; j = j + 1) begin
      if (j == 2) dut_reset(1);
      f0 = m_frames(0);
      fork
        run_test(2'b00, 3'b000, 0, 15'h1000, 1024);
        begin
          if (j == 0) begin wait_phase(3'd2); clks(4000); end
          if (j == 1) begin wait_phase(3'd3); clks(4000); end
          if (j == 2) clks(20);
          @(negedge clk); stop_c = 1; @(negedge clk); stop_c = 0;
        end
      join
      show;
      np0 = m_frames(0); clks(5000);
      k = m_frames(0) - 1;
      $display("    durum %0d: son frame op %02h bit %0d, done sonrasi yeni frame %0d", j, m_frop(k), m_frbits(k), m_frames(0) - np0);
      chk(r_terr == 4'h4 && r_result === 1'b0, "test_err 4");
      chk(m_frames(0) == np0, "done sonrasi SPI yok");
      chk(cs_m === 1'b1, "CS high");
      if (j == 0) chk(m_frop(k) == 8'h04 && m_frop(k - 1) == 8'h02 && m_frbits(k - 1) == 24 + 8 * 256, "yazma islemi tamamlandi (WRITE 256 + WRDI)");
      if (j == 1) chk(m_frop(k) == 8'h03 && m_frbits(k) == 24 + 8 * 256, "okuma islemi tamamlandi (READ 256)");
      if (j == 2) chk(cnt_ops(f0, 8'h02) == 0 && m_frop(k) == 8'h05, "INIT + RDSR bitti, yazma yok");
    end
    tend("T41 stop -> test_err 4, o anki driver islemi tamamlanir, sonra SPI yok");

    // ---------------- T42
    tbeg("T42 gecersiz mode / pattern / bolge -> test_err 5, SPI yok");
    cs0 = m_csfall(0);
    for (j = 0; j < 6; j = j + 1) begin
      case (j)
        0: run_test(2'b11, 3'b001, 0, 15'h0000, 16);
        1: run_test(2'b00, 3'b101, 0, 15'h0000, 16);
        2: run_test(2'b00, 3'b110, 0, 15'h0000, 16);
        3: run_test(2'b00, 3'b111, 0, 15'h0000, 16);
        4: run_test(2'b00, 3'b001, 0, 15'h0000, 0);
        5: run_test(2'b00, 3'b001, 0, 15'h7F00, 16'h0101);
      endcase
      chk(r_terr == 4'h5 && r_result === 1'b0 && r_phase == 3'd7 && t_dur < 100.0, "test_err 5, hemen done");
    end
    chk(m_csfall(0) == cs0, "model hic CS gormedi");
    tend("T42 gecersiz giris -> test_err 5, CS hic dusmez");

    // ---------------- T43
    tbeg("T43 busy iken start yok sayilir; yeni start sayaclari sifirlar");
    ref_sync; ref_run(2'b00, 3'b001, 0, 15'h2200, 300, -1, 0, 0);
    n_done = 0;
    fork
      run_test(2'b00, 3'b001, 0, 15'h2200, 300);
      begin
        clks(50);
        for (j = 0; j < 3; j = j + 1) begin
          @(negedge clk); start_c = 1; mode_c = 2'b01; psel_c = 3'b011; saddr_c = 15'h0000; slen_c = 16'h8000;
          @(negedge clk); start_c = 0; mode_c = 2'b00; psel_c = 3'b001; saddr_c = 15'h2200; slen_c = 300;
          clks(2000);
        end
      end
    join
    chk_ref; chk(n_done == 1, "tek done");
    h_stuck_en = 1; h_stuck_addr = 15'h2210; h_stuck_bit = 0; h_stuck_val = 1; hooks_apply;
    ref_sync; ref_run(2'b00, 3'b010, 0, 15'h2200, 64, -1, 0, 0);
    run_test(2'b00, 3'b010, 0, 15'h2200, 64); chk_ref; chk(r_fail > 0, "hatali kosu");
    hooks_clear;
    clean_run(2'b00, 3'b001, 0, 15'h2300, 32);
    chk(r_pass == 64 && r_fail == 0 && r_ffa == 0 && r_result === 1'b1, "sonraki start: c_fail / first_fail / test_result sifirlandi");
    tend("T43 busy iken start yok sayilir, yeni start sayac / sonuc / first_fail temizler");

    // ---------------- T44
    tbeg("T44 bypass: IDLE'da ext_* ile READ/WRITE/RDSR/WRSR; test sirasinda bypass ve ext_start yok sayilir");
    bypass_c = 1; clks(3);
    for (k = 0; k < 16; k = k + 1) xw[k] = $random;
    ext_op(2'b01, 15'h7000, 16, 0); chk(x_err === 0, "ext WRITE");
    bad = 0; for (k = 0; k < 16; k = k + 1) if (mm(15'h7000 + k) !== xw[k]) bad = bad + 1;
    chk(bad == 0, "ext WRITE verisi modelde");
    ext_op(2'b00, 15'h7000, 16, 0);
    bad = 0; for (k = 0; k < 16; k = k + 1) if (xr[k] !== xw[k]) bad = bad + 1;
    chk(x_err === 0 && xri == 16 && bad == 0, "ext READ verisi");
    ext_op(2'b11, 0, 0, 8'h70); ext_op(2'b10, 0, 0, 0); chk(xsrr_m === 8'h70 && u_mb.sr === 8'h70, "ext WRSR / RDSR 70");
    ext_op(2'b11, 0, 0, 8'h00); ext_op(2'b10, 0, 0, 0); chk(xsrr_m === 8'h00, "ext WRSR / RDSR 00");
    // test bypass = 1 iken başlar; çalışırken bypass / ext_start yok sayılır
    ref_sync; ref_run(2'b00, 3'b011, 0, 15'h7100, 300, -1, 0, 0);
    d0 = 0;
    fork
      run_test(2'b00, 3'b011, 0, 15'h7100, 300);
      begin
        clks(200);
        for (j = 0; j < 4; j = j + 1) begin
          @(negedge clk); bypass_c = ~bypass_c; xop_c = 2'b01; xaddr_c = 15'h0000; xlen_c = 100; xstart_c = 1;
          if (xbusy_m === 1'b1 || xwready_m === 1'b1) d0 = d0 + 1;
          @(negedge clk); xstart_c = 0; clks(1500);
        end
        bypass_c = 1;
      end
    join
    chk_ref; chk(d0 == 0, "test sirasinda ext_* cikislari 0");
    // ext işlemi sürerken test start yok sayılır
    n_done = 0;
    fork
      ext_op(2'b00, 15'h0000, 2000, 0);
      begin clks(300); @(negedge clk); mode_c = 2'b00; psel_c = 3'b001; saddr_c = 0; slen_c = 16; start_c = 1; @(negedge clk); start_c = 0; end
    join
    clks(10);
    chk(n_done == 0 && busy_b === 1'b0 && x_err === 0 && xri == 2000, "ext islemi surerken test start yok sayildi");
    bypass_c = 0;
    // HAS_BYPASS = false (u_c)
    use_dut(2); bypass_c = 1; clks(3); cs0 = m_csfall(0);
    @(negedge clk); xop_c = 2'b00; xaddr_c = 0; xlen_c = 8; xstart_c = 1; @(negedge clk); xstart_c = 0; clks(2000);
    chk(m_csfall(0) == cs0 && xbusy_m === 1'b0 && xready_m === 1'b0 && xdone_m === 1'b0, "HAS_BYPASS = false: ext_start etkisiz, ext_* 0");
    bypass_c = 0; use_dut(1);
    tend("T44 bypass: IDLE'da ext_* gecis; test sirasinda bypass/ext_start yok sayilir; HAS_BYPASS = false");

    // ---------------- T45
    tbeg("T45 reset test ortasinda");
    np0 = u_mb.n_partial;
    fork
      start_test(2'b00, 3'b000, 0, 15'h0000, 2048);
      begin
        wait_phase(3'd3); clks(1000); if (phase_m == 3'd3) @(negedge sck_b); #15; np_exp = (u_mb.bitcnt % 8 != 0) ? 1 : 0; rstn_b = 1'b0; #1;
        chk(busy_b === 0 && done_b === 0 && test_result_b === 0 && c_pass_b === 0 && c_fail_b === 0 &&
            phase_b === 0 && test_err_b === 0 && cs_b === 1 && wp_b === 1 && hold_b === 1, "reset aninda cikislar");
        #100; @(negedge clk); rstn_b = 1'b1;
      end
    join
    $display("    yarim byte'li CS +%0d (reset READ ortasinda; beklenen %0d)", u_mb.n_partial - np0, np_exp);
    chk(u_mb.n_partial - np0 == np_exp, "yarim byte'li CS yalniz reset bir byte'in ortasina denk geldiyse");
    clean_run(2'b00, 3'b001, 0, 15'h0400, 64);
    tend("T45 reset: butun cikislar reset degerinde, sonra normal kosu");

    // ---------------- T46
    tbeg("T46 model ihlalleri ve MISO kosesi");
    u_mb.report; u_mc.report;
    chk(u_ma.viol_t == 0 && u_mb.viol_t == 0 && u_mc.viol_t == 0, "zamanlama ihlali 0");
    chk(u_ma.proto_v == 0 && u_mb.proto_v == 0 && u_mc.proto_v == 0, "protokol hatasi 0");
    chk(u_mb.n_partial == np_exp && u_ma.n_partial == 0 && u_mc.n_partial == 0, "yarim byte'li CS yalniz T45 reset");
    $display("    T_V = %0.1f ns, SDI_DELAY = %0d; snapshot %0d (hatali %0d)", T_V, SDI_D, n_snap, n_snap_bad);
    tend("T46 butun modellerde zamanlama / protokol ihlali 0 (T45 reset'teki yarim byte haric)");

    $display("\nTOPLAM: %0d test gecti, %0d kaldi | zamanlama ihlali=%0d  ->  SONUC: %0s",
             n_pass, n_fail, u_ma.viol_t + u_mb.viol_t + u_mc.viol_t, (n_fail == 0) ? "BASARILI" : "BASARISIZ");
    $finish;
  end

  initial begin #1_000_000_000; $display("HATA: global timeout -> SONUC: BASARISIZ"); $finish; end
endmodule
