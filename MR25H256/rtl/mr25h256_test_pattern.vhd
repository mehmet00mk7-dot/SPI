-- ============================================================================
-- mr25h256_test_pattern.vhd  -  MR25H256A kart testi: test pattern IP (driver'ın önüne takılır)
--
-- Hedef: Microchip PolarFire / Libero SoC, 100 MHz tek clock, asenkron aktif-düşük reset (rst_n).
-- Datasheet: Everspin MR25H256/MR25H256A Rev. 1.5 (3/2018). Onaylı tanım: MR25H256/docs/ANALIZ.md
-- bölüm C "TEST PATTERN IP" + C.1 Ö-10..Ö-18. "s.N" = datasheet sayfası.
--
-- AMAÇ
--   MRAM'de kalıcı bir şey saklanmaz; kart testi yapılır ve bölge sonunda CLEAR_VALUE ile
--   temizlenir (datasheet'te erase / fabrika ayarı komutu yok, s.6 Tbl 2; dizinin fabrika
--   içeriği tanımsız, yalnız status fabrikada 0x00, s.6). IP, mr25h256_drv'nin sistem tarafı
--   arayüzünü sürer (mem_* portları); driver'a dokunmaz.
--
--     start/stop/mode/pattern/seed/bölge --> Test FSM --mem_start/op/addr/len--> mr25h256_drv
--                                              |  generator (adres sayacı + LFSR) --mem_wr_data-->
--     c_pass/c_fail/test_result/first_fail <-- karşılaştırıcı <-- mem_rd_data/rd_valid
--     ext_* (bypass) <====== bypass mux (yalnız test IDLE'da) ======> mem_*
--
-- ARAYÜZ
--   start        : test IDLE ve driver busy = 0 iken -> koşu başlar (power-up'ta otomatik değil).
--                  mode / pattern_sel / seed / (USE_CFG_PORTS ise) start_addr / len latch'lenir.
--                  busy iken yok sayılır.
--   stop         : o anki driver işlemi biter, test durur: test_err 4 (STOPPED), test_result 0.
--   mode[1:0]    : 00 FULL, 01 WRITE_ONLY, 10 CHECK_CLEAR, 11 geçersiz (test_err 5).
--   pattern_sel  : 000 ALL (FULL: 0x55, 0xAA, ADDR, LFSR; WRITE_ONLY / CHECK_CLEAR: ADDR),
--                  001 0x55, 010 0xAA, 011 ADDR, 100 LFSR, diğer geçersiz (test_err 5).
--   seed[15:0]   : LFSR seed (0 -> 0xACE1).
--   start_addr/len : bölge (USE_CFG_PORTS = true); false ise DEF_START_ADDR / DEF_LEN.
--   c_pass/c_fail: karşılaştırılan byte sayıları (CNT_W bit, doyumlu, start'ta 0). Bir koşudaki bütün
--                  okumalar (pattern okumaları + temizleme doğrulaması).
--   test_result  : 1 ancak done geldi, c_fail = 0, test_err = 0. Reset ve start'ta 0.
--   busy, done (1 clk), phase[2:0] (Ö-11: 0 IDLE, 1 P0, 2 PATTERN_WRITE, 3 PATTERN_CHECK,
--                  4 CLEAR_WRITE, 5 CLEAR_CHECK, 6 DONE_OK, 7 FAIL/ERR/STOPPED; sonuç bir sonraki
--                  start'a kadar tutulur), pat_cur[2:0] (o anki pattern, pattern_sel kodlaması;
--                  101 = CLEAR_VALUE), test_err[3:0], mem_err_code[3:0],
--                  first_fail_addr/exp/act (koşunun ilk uyuşmazlığı; yoksa 0).
--   bypass, ext_*: HAS_BYPASS ise, test IDLE iken bypass_sel = 1 olduğunda driver'ın sistem tarafı
--                  portları doğrudan ext_* portlarına bağlanır (Ö-14). bypass_sel yalnız test IDLE
--                  ve driver busy = 0 iken bypass girişinden güncellenir. Test çalışırken bypass ve
--                  ext_start yok sayılır, ext_* çıkışları 0'dır.
--   mem_*        : mr25h256_drv sistem tarafı (mr25h256_top portları).
--
-- AKIŞ (ANALIZ.md E.2)
--   P0: driver'a RDSR (driver hazır değilse INIT yapar). Status 0x00 değilse (BP / SRWD
--       değiştirilmiş; test yazmaları sessizce yok sayılırdı, s.7 Tbl 4-5): STATUS_FIX = false ->
--       test_err 1; true -> WRSR 0x00 + RDSR doğrula, tutmazsa test_err 2. WP sabit '1' olduğundan
--       SRWD = 1 olsa da WRSR çalışır (s.7 Tbl 5 son satır).
--   Geçiş listesi (pass): her geçiş bölgenin TAMAMINI yazar veya okur (byte byte yaz-oku değil),
--   BURST byte'lık driver işlemlerine bölünür.
--     FULL ALL      : (55,Y)(55,O)(AA,Y)(AA,O)(ADDR,Y)(ADDR,O)(LFSR,Y)(LFSR,O)(CLR,Y)(CLR,O)
--     FULL tek p    : (p,Y)(p,O)(CLR,Y)(CLR,O)
--     WRITE_ONLY    : (p',Y)           CHECK_CLEAR : (p',O)(CLR,Y)(CLR,O)     (p' = ALL ise ADDR)
--   Pattern'ler: 0x55 / 0xAA (komşu bit kısa devresi), ADDR = addr(7:0) xor ('0' & addr(14:8))
--   (adrese özgü: adres hatası / sarma / aliasing), LFSR (Ö-10): 16 bit Fibonacci,
--   x^16+x^14+x^13+x^11+1 (bit = s0 ^ s2 ^ s3 ^ s5, s <- bit & s(15:1)), byte başına 8 adım
--   (tek clock, açılmış), i. byte = s_{i+1}(7:0), s_0 = seed; bölge başından sayılır, BURST'te
--   kesilmez, her geçişte seed'den yeniden başlar. CLR = CLEAR_VALUE.
--
-- ZAMANLAMA (varsayılan generic'ler, ANALIZ.md D.3)
--   FULL / ALL / 32 KB / BURST 256: ~161,6 ms (INIT dahil). Yazma verisi generator'dan aynı clock'ta
--   hazırdır (wr_valid = 1), driver hiç beklemez.
--
-- RESET STRATEJİSİ
--   * rst_n kaynağı: projedeki reset synchronizer. Async assert, sync deassert, PLL lock'a bağlı.
--   * Bütün clocked process'ler kalıbı:
--       process(clk, rst_n) begin
--         if rst_n = '0' then <bütün register'lar>
--         elsif rising_edge(clk) then ...
--     Process içinde atanan her register reset listesindedir; initial value yoktur.
--   * Async reset olarak YALNIZCA rst_n kullanılır. Koşu başındaki sayaç / sonuç temizliği senkron.
--   * rst_n düşer düşmez busy, done, test_result, c_pass, c_fail, phase, test_err, mem_start '0'.
--
-- HATA KODLARI (test_err; ANALIZ.md F.2)
--   0 yok, 1 STATUS_NOT_DEFAULT, 2 STATUS_FIX_FAIL, 3 DRV_ERR (mem_err_code = driver kodu),
--   4 STOPPED, 5 CFG_INVALID (mode 11, pattern >= 101, len = 0, start + len > 32768; SPI yok).
--   Karşılaştırma uyuşmazlığı hata kodu değildir: c_fail artar, test sürer, test_result = 0.
--
-- Kodlama: VHDL-2008, muhafazakâr yazım (numeric_std, process(all) yok).
-- ============================================================================
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity mr25h256_test_pattern is
  generic (
    CNT_W          : integer := 32;          -- c_pass / c_fail genişliği
    USE_CFG_PORTS  : boolean := false;       -- true: start_addr / len portları
    DEF_START_ADDR : integer := 0;           -- USE_CFG_PORTS = false iken bölge
    DEF_LEN        : integer := 32768;
    BURST          : integer := 256;         -- driver işlemi başına byte (1..32768)
    CLEAR_VALUE    : std_logic_vector(7 downto 0) := x"00";  -- temizleme değeri
    STATUS_FIX     : boolean := false;       -- true: status != 0 ise WRSR 0x00
    HAS_BYPASS     : boolean := true         -- ext_* pass-through
  );
  port (
    clk             : in  std_logic;
    rst_n           : in  std_logic;
    -- test kontrol
    start           : in  std_logic;
    stop            : in  std_logic;
    mode            : in  std_logic_vector(1 downto 0);
    pattern_sel     : in  std_logic_vector(2 downto 0);
    seed            : in  std_logic_vector(15 downto 0);
    start_addr      : in  std_logic_vector(14 downto 0);
    len             : in  std_logic_vector(15 downto 0);
    -- test sonuç
    c_pass          : out std_logic_vector(CNT_W - 1 downto 0);
    c_fail          : out std_logic_vector(CNT_W - 1 downto 0);
    test_result     : out std_logic;
    busy            : out std_logic;
    done            : out std_logic;
    phase           : out std_logic_vector(2 downto 0);
    pat_cur         : out std_logic_vector(2 downto 0);
    test_err        : out std_logic_vector(3 downto 0);
    drv_err_code    : out std_logic_vector(3 downto 0);
    first_fail_addr : out std_logic_vector(14 downto 0);
    first_fail_exp  : out std_logic_vector(7 downto 0);
    first_fail_act  : out std_logic_vector(7 downto 0);
    -- bypass (dış kullanıcı: ileride sequencer)
    bypass          : in  std_logic;
    ext_start       : in  std_logic;
    ext_op          : in  std_logic_vector(1 downto 0);
    ext_addr        : in  std_logic_vector(14 downto 0);
    ext_len         : in  std_logic_vector(15 downto 0);
    ext_wr_data     : in  std_logic_vector(7 downto 0);
    ext_wr_valid    : in  std_logic;
    ext_wr_ready    : out std_logic;
    ext_rd_data     : out std_logic_vector(7 downto 0);
    ext_rd_valid    : out std_logic;
    ext_rd_last     : out std_logic;
    ext_sr_wdata    : in  std_logic_vector(7 downto 0);
    ext_sr_rdata    : out std_logic_vector(7 downto 0);
    ext_ready       : out std_logic;
    ext_busy        : out std_logic;
    ext_done        : out std_logic;
    ext_err         : out std_logic;
    ext_err_code    : out std_logic_vector(3 downto 0);
    -- mr25h256_drv sistem tarafı
    mem_start       : out std_logic;
    mem_op          : out std_logic_vector(1 downto 0);
    mem_addr        : out std_logic_vector(14 downto 0);
    mem_len         : out std_logic_vector(15 downto 0);
    mem_wr_data     : out std_logic_vector(7 downto 0);
    mem_wr_valid    : out std_logic;
    mem_wr_ready    : in  std_logic;
    mem_rd_data     : in  std_logic_vector(7 downto 0);
    mem_rd_valid    : in  std_logic;
    mem_rd_last     : in  std_logic;
    mem_sr_wdata    : out std_logic_vector(7 downto 0);
    mem_sr_rdata    : in  std_logic_vector(7 downto 0);
    mem_ready       : in  std_logic;
    mem_busy        : in  std_logic;
    mem_done        : in  std_logic;
    mem_err         : in  std_logic;
    mem_err_code    : in  std_logic_vector(3 downto 0)
  );
end entity mr25h256_test_pattern;

architecture rtl of mr25h256_test_pattern is

  -- ---------------------------------------------------------------- sabitler
  constant OP_READ  : std_logic_vector(1 downto 0) := "00";
  constant OP_WRITE : std_logic_vector(1 downto 0) := "01";
  constant OP_RDSR  : std_logic_vector(1 downto 0) := "10";
  constant OP_WRSR  : std_logic_vector(1 downto 0) := "11";

  -- pattern kodları (iç): 0 = geçiş yok (liste bitti)
  constant P_NONE : integer := 0;
  constant P_55   : integer := 1;
  constant P_AA   : integer := 2;
  constant P_ADDR : integer := 3;
  constant P_LFSR : integer := 4;
  constant P_CLR  : integer := 5;

  constant E_STATUS_NOT_DEF : std_logic_vector(3 downto 0) := x"1";
  constant E_STATUS_FIX     : std_logic_vector(3 downto 0) := x"2";
  constant E_DRV_ERR        : std_logic_vector(3 downto 0) := x"3";
  constant E_STOPPED        : std_logic_vector(3 downto 0) := x"4";
  constant E_CFG_INVALID    : std_logic_vector(3 downto 0) := x"5";

  constant LFSR_DEF : std_logic_vector(15 downto 0) := x"ACE1";

  -- LFSR: tek adım (Fibonacci, x^16+x^14+x^13+x^11+1) ve 8 adım (açılmış, Ö-10)
  function lfsr_step8(s_in : std_logic_vector(15 downto 0)) return std_logic_vector is
    variable s : std_logic_vector(15 downto 0) := s_in;
    variable b : std_logic;
  begin
    for k in 0 to 7 loop
      b := s(0) xor s(2) xor s(3) xor s(5);
      s := b & s(15 downto 1);
    end loop;
    return s;
  end function;

  -- geçiş listesi: (mode, pattern_sel, adım) -> pattern kodu / eylem ('0' yaz, '1' oku)
  function step_pat(m : std_logic_vector(1 downto 0); p : std_logic_vector(2 downto 0);
                    idx : integer) return integer is
    variable p1 : integer;
  begin
    if p = "000" then p1 := P_ADDR; else p1 := to_integer(unsigned(p)); end if;
    case m is
      when "00" =>                                    -- FULL
        if p = "000" then
          if idx <= 9 then return idx / 2 + 1; else return P_NONE; end if;
        else
          case idx is
            when 0 | 1  => return p1;
            when 2 | 3  => return P_CLR;
            when others => return P_NONE;
          end case;
        end if;
      when "01" =>                                    -- WRITE_ONLY
        if idx = 0 then return p1; else return P_NONE; end if;
      when others =>                                  -- CHECK_CLEAR
        case idx is
          when 0      => return p1;
          when 1 | 2  => return P_CLR;
          when others => return P_NONE;
        end case;
    end case;
  end function;

  function step_act(m : std_logic_vector(1 downto 0); idx : integer) return std_logic is
  begin
    case m is
      when "00"   => if idx mod 2 = 1 then return '1'; else return '0'; end if;
      when "01"   => return '0';
      when others => if idx = 1 then return '0'; else return '1'; end if;   -- O, Y, O
    end case;
  end function;

  -- ---------------------------------------------------------------- register'lar
  type st_t is (T_IDLE, T_P0, T_FIX_W, T_FIX_R, T_NEXT, T_WR, T_RD, T_END);
  signal state      : st_t;
  signal mode_r     : std_logic_vector(1 downto 0);
  signal psel_r     : std_logic_vector(2 downto 0);
  signal seed_r     : std_logic_vector(15 downto 0);  -- 0 ise 0xACE1 ile değiştirilmiş
  signal a0_r       : unsigned(14 downto 0);
  signal len_r      : unsigned(15 downto 0);
  signal step       : integer range 0 to 15;
  signal pat_r      : integer range 0 to 5;
  signal act_r      : std_logic;
  signal cur_addr   : unsigned(14 downto 0);          -- sonraki burst'ün adresi
  signal rg_left    : unsigned(15 downto 0);          -- burst'ü verilmemiş byte
  signal gen_addr   : unsigned(14 downto 0);          -- generator: o anki byte'ın adresi
  signal lfsr       : std_logic_vector(15 downto 0);  -- generator: s_i
  signal cnt_pass   : unsigned(CNT_W - 1 downto 0);
  signal cnt_fail   : unsigned(CNT_W - 1 downto 0);
  signal result_r   : std_logic;
  signal done_r     : std_logic;
  signal phase_r    : std_logic_vector(2 downto 0);
  signal terr_r     : std_logic_vector(3 downto 0);
  signal derr_r     : std_logic_vector(3 downto 0);
  signal ff_seen    : std_logic;
  signal ff_addr    : std_logic_vector(14 downto 0);
  signal ff_exp     : std_logic_vector(7 downto 0);
  signal ff_act     : std_logic_vector(7 downto 0);
  signal stop_req   : std_logic;
  signal d_start_r  : std_logic;
  signal d_op_r     : std_logic_vector(1 downto 0);
  signal d_addr_r   : std_logic_vector(14 downto 0);
  signal d_len_r    : std_logic_vector(15 downto 0);
  constant D_SRW    : std_logic_vector(7 downto 0) := x"00";   -- STATUS_FIX: WRSR 0x00
  signal bypass_sel : std_logic;

  -- ---------------------------------------------------------------- kombinasyonel
  signal mux_ext    : std_logic;                      -- driver ext_*'a bağlı
  signal lf_next    : std_logic_vector(15 downto 0);
  signal gen_data   : std_logic_vector(7 downto 0);   -- generator'ın o anki byte'ı
  signal t_wr_valid : std_logic;
  signal wr_hs      : std_logic;
  signal rd_hit     : std_logic;
  signal cfg_a0     : unsigned(14 downto 0);          -- start'taki bölge
  signal cfg_len    : unsigned(15 downto 0);
  signal cfg_bad    : std_logic;
  signal start_ok   : std_logic;

begin

  -- ==========================================================================
  -- Bypass mux (Ö-14): yalnız test IDLE iken ve bypass_sel = 1 ise
  -- ==========================================================================
  mux_ext <= '1' when HAS_BYPASS and bypass_sel = '1' and state = T_IDLE else '0';

  mem_start    <= ext_start    when mux_ext = '1' else d_start_r;
  mem_op       <= ext_op       when mux_ext = '1' else d_op_r;
  mem_addr     <= ext_addr     when mux_ext = '1' else d_addr_r;
  mem_len      <= ext_len      when mux_ext = '1' else d_len_r;
  mem_wr_data  <= ext_wr_data  when mux_ext = '1' else gen_data;
  mem_wr_valid <= ext_wr_valid when mux_ext = '1' else t_wr_valid;
  mem_sr_wdata <= ext_sr_wdata when mux_ext = '1' else D_SRW;

  ext_wr_ready <= mem_wr_ready when mux_ext = '1' else '0';
  ext_rd_data  <= mem_rd_data  when mux_ext = '1' else (others => '0');
  ext_rd_valid <= mem_rd_valid when mux_ext = '1' else '0';
  ext_rd_last  <= mem_rd_last  when mux_ext = '1' else '0';
  ext_sr_rdata <= mem_sr_rdata when mux_ext = '1' else (others => '0');
  ext_ready    <= mem_ready    when mux_ext = '1' else '0';
  ext_busy     <= mem_busy     when mux_ext = '1' else '0';
  ext_done     <= mem_done     when mux_ext = '1' else '0';
  ext_err      <= mem_err      when mux_ext = '1' else '0';
  ext_err_code <= mem_err_code when mux_ext = '1' else (others => '0');

  -- ==========================================================================
  -- Çıkışlar
  -- ==========================================================================
  c_pass          <= std_logic_vector(cnt_pass);
  c_fail          <= std_logic_vector(cnt_fail);
  test_result     <= result_r;
  busy            <= '0' when state = T_IDLE else '1';
  done            <= done_r;
  phase           <= phase_r;
  pat_cur         <= std_logic_vector(to_unsigned(pat_r, 3));
  test_err        <= terr_r;
  drv_err_code    <= derr_r;
  first_fail_addr <= ff_addr;
  first_fail_exp  <= ff_exp;
  first_fail_act  <= ff_act;

  -- ==========================================================================
  -- Generator: o anki byte'ın beklenen / yazılacak değeri (kombinasyonel)
  -- ==========================================================================
  lf_next <= lfsr_step8(lfsr);

  p_gen : process (pat_r, gen_addr, lf_next)
  begin
    case pat_r is
      when P_55   => gen_data <= x"55";
      when P_AA   => gen_data <= x"AA";
      when P_ADDR => gen_data <= std_logic_vector(gen_addr(7 downto 0)) xor
                                 ('0' & std_logic_vector(gen_addr(14 downto 8)));
      when P_LFSR => gen_data <= lf_next(7 downto 0);
      when P_CLR  => gen_data <= CLEAR_VALUE;
      when others => gen_data <= (others => '0');
    end case;
  end process p_gen;

  t_wr_valid <= '1' when state = T_WR else '0';
  wr_hs      <= '1' when state = T_WR and mem_wr_ready = '1' else '0';
  rd_hit     <= '1' when state = T_RD and mem_rd_valid = '1' else '0';

  -- ==========================================================================
  -- start anındaki bölge ve geçerlilik kontrolü (test_err 5)
  -- ==========================================================================
  cfg_a0  <= unsigned(start_addr) when USE_CFG_PORTS else to_unsigned(DEF_START_ADDR, 15);
  cfg_len <= unsigned(len)        when USE_CFG_PORTS else to_unsigned(DEF_LEN, 16);

  p_cfg : process (mode, pattern_sel, cfg_a0, cfg_len)
    variable s : unsigned(16 downto 0);
  begin
    s := resize(cfg_a0, 17) + resize(cfg_len, 17);
    if mode = "11" or unsigned(pattern_sel) > 4 or cfg_len = 0 or s > to_unsigned(32768, 17) then
      cfg_bad <= '1';
    else
      cfg_bad <= '0';
    end if;
  end process p_cfg;

  -- test start: IDLE, driver boşta ve aynı clock'ta bypass üzerinden ext_start yok
  start_ok <= '1' when state = T_IDLE and start = '1' and mem_busy = '0' and
                       not (mux_ext = '1' and ext_start = '1') else '0';

  -- ==========================================================================
  -- Bypass seçimi: yalnız test IDLE ve driver boşta iken güncellenir (Ö-14)
  -- ==========================================================================
  p_bypass : process (clk, rst_n)
  begin
    if rst_n = '0' then
      bypass_sel <= '0';
    elsif rising_edge(clk) then
      if not HAS_BYPASS then
        bypass_sel <= '0';
      elsif state = T_IDLE and mem_busy = '0' and start_ok = '0' then
        bypass_sel <= bypass;
      end if;
    end if;
  end process p_bypass;

  -- ==========================================================================
  -- Test FSM: P0 kontrol, geçiş listesi, burst'ler, karşılaştırma, sonuç
  -- ==========================================================================
  p_test : process (clk, rst_n)
    variable blen : unsigned(15 downto 0);
    variable np   : integer range 0 to 5;
  begin
    if rst_n = '0' then
      state     <= T_IDLE;
      mode_r    <= (others => '0');
      psel_r    <= (others => '0');
      seed_r    <= LFSR_DEF;
      a0_r      <= (others => '0');
      len_r     <= (others => '0');
      step      <= 0;
      pat_r     <= P_NONE;
      act_r     <= '0';
      cur_addr  <= (others => '0');
      rg_left   <= (others => '0');
      gen_addr  <= (others => '0');
      lfsr      <= LFSR_DEF;
      cnt_pass  <= (others => '0');
      cnt_fail  <= (others => '0');
      result_r  <= '0';
      done_r    <= '0';
      phase_r   <= (others => '0');
      terr_r    <= (others => '0');
      derr_r    <= (others => '0');
      ff_seen   <= '0';
      ff_addr   <= (others => '0');
      ff_exp    <= (others => '0');
      ff_act    <= (others => '0');
      stop_req  <= '0';
      d_start_r <= '0';
      d_op_r    <= (others => '0');
      d_addr_r  <= (others => '0');
      d_len_r   <= (others => '0');
    elsif rising_edge(clk) then
      d_start_r <= '0';
      done_r    <= '0';

      -- stop isteği: koşu sürerken tutulur, bir sonraki driver done'ında işlenir
      if state /= T_IDLE and stop = '1' then
        stop_req <= '1';
      end if;

      -- generator ilerlemesi: yazmada her wr handshake'te, okumada her rd_valid'de
      if wr_hs = '1' or rd_hit = '1' then
        gen_addr <= gen_addr + 1;
        lfsr     <= lf_next;
      end if;

      -- karşılaştırma (okuma geçişi)
      if rd_hit = '1' then
        if mem_rd_data = gen_data then
          if cnt_pass /= (cnt_pass'range => '1') then cnt_pass <= cnt_pass + 1; end if;
        else
          if cnt_fail /= (cnt_fail'range => '1') then cnt_fail <= cnt_fail + 1; end if;
          if ff_seen = '0' then
            ff_seen <= '1';
            ff_addr <= std_logic_vector(gen_addr);
            ff_exp  <= gen_data;
            ff_act  <= mem_rd_data;
          end if;
        end if;
      end if;

      case state is
        when T_IDLE =>
          if start_ok = '1' then
            -- koşu başı: sayaçlar, sonuç, hata, ilk fail temizlenir; ayarlar latch'lenir
            mode_r   <= mode;
            psel_r   <= pattern_sel;
            if seed = x"0000" then seed_r <= LFSR_DEF; else seed_r <= seed; end if;
            a0_r     <= cfg_a0;
            len_r    <= cfg_len;
            cnt_pass <= (others => '0');
            cnt_fail <= (others => '0');
            result_r <= '0';
            terr_r   <= (others => '0');
            derr_r   <= (others => '0');
            ff_seen  <= '0';
            ff_addr  <= (others => '0');
            ff_exp   <= (others => '0');
            ff_act   <= (others => '0');
            stop_req <= '0';
            step     <= 0;
            pat_r    <= P_NONE;
            if cfg_bad = '1' then
              terr_r  <= E_CFG_INVALID;          -- SPI işlemi yok
              phase_r <= "111";
              state   <= T_END;
            else
              phase_r   <= "001";
              d_start_r <= '1';                  -- P0: RDSR (driver gerekirse INIT yapar)
              d_op_r    <= OP_RDSR;
              state     <= T_P0;
            end if;
          end if;

        when T_P0 =>
          if mem_done = '1' then
            if mem_err = '1' then
              terr_r <= E_DRV_ERR; derr_r <= mem_err_code; state <= T_END;
            elsif stop_req = '1' then
              terr_r <= E_STOPPED; state <= T_END;
            elsif mem_sr_rdata = x"00" then
              state <= T_NEXT;
            elsif STATUS_FIX then
              d_start_r <= '1'; d_op_r <= OP_WRSR;
              state <= T_FIX_W;
            else
              terr_r <= E_STATUS_NOT_DEF; state <= T_END;
            end if;
          end if;

        when T_FIX_W =>
          if mem_done = '1' then
            if mem_err = '1' then
              terr_r <= E_DRV_ERR; derr_r <= mem_err_code; state <= T_END;
            elsif stop_req = '1' then
              terr_r <= E_STOPPED; state <= T_END;
            else
              d_start_r <= '1'; d_op_r <= OP_RDSR;
              state <= T_FIX_R;
            end if;
          end if;

        when T_FIX_R =>
          if mem_done = '1' then
            if mem_err = '1' then
              terr_r <= E_DRV_ERR; derr_r <= mem_err_code; state <= T_END;
            elsif stop_req = '1' then
              terr_r <= E_STOPPED; state <= T_END;
            elsif mem_sr_rdata = x"00" then
              state <= T_NEXT;
            else
              terr_r <= E_STATUS_FIX; state <= T_END;
            end if;
          end if;

        when T_NEXT =>
          -- sonraki geçiş: generator bölge başına / seed'e döner, ilk burst verilir
          np := step_pat(mode_r, psel_r, step);
          if stop_req = '1' or stop = '1' then
            terr_r <= E_STOPPED; state <= T_END;
          elsif np = P_NONE then
            state <= T_END;                      -- liste bitti
          else
            pat_r    <= np;
            act_r    <= step_act(mode_r, step);
            gen_addr <= a0_r;
            lfsr     <= seed_r;
            if len_r > to_unsigned(BURST, 16) then blen := to_unsigned(BURST, 16); else blen := len_r; end if;
            d_start_r <= '1';
            d_addr_r  <= std_logic_vector(a0_r);
            d_len_r   <= std_logic_vector(blen);
            cur_addr  <= a0_r + resize(blen, 15);
            rg_left   <= len_r - blen;
            if step_act(mode_r, step) = '0' then
              d_op_r <= OP_WRITE; state <= T_WR;
              if np = P_CLR then phase_r <= "100"; else phase_r <= "010"; end if;
            else
              d_op_r <= OP_READ;  state <= T_RD;
              if np = P_CLR then phase_r <= "101"; else phase_r <= "011"; end if;
            end if;
          end if;

        when T_WR | T_RD =>
          if mem_done = '1' then
            if mem_err = '1' then
              terr_r <= E_DRV_ERR; derr_r <= mem_err_code; state <= T_END;
            elsif stop_req = '1' or stop = '1' then
              terr_r <= E_STOPPED; state <= T_END;
            elsif rg_left /= 0 then
              -- sonraki burst (aynı geçiş, generator kaldığı yerden sürer)
              if rg_left > to_unsigned(BURST, 16) then blen := to_unsigned(BURST, 16); else blen := rg_left; end if;
              d_start_r <= '1';
              d_addr_r  <= std_logic_vector(cur_addr);
              d_len_r   <= std_logic_vector(blen);
              cur_addr  <= cur_addr + resize(blen, 15);
              rg_left   <= rg_left - blen;
            else
              step  <= step + 1;
              state <= T_NEXT;
            end if;
          end if;

        when T_END =>
          -- sonuç: test_result = 1 ancak c_fail = 0 ve test_err = 0
          done_r <= '1';
          if cnt_fail = 0 and terr_r = x"0" then
            result_r <= '1';
            phase_r  <= "110";
          else
            result_r <= '0';
            phase_r  <= "111";
          end if;
          state <= T_IDLE;
      end case;
    end if;
  end process p_test;

end architecture rtl;
