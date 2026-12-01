-- ============================================================================
-- mr25h256_test_top.vhd  -  MR25H256A kart test top'u: mr25h256_test_pattern + mr25h256_top
--
--   start/stop/mode/pattern/seed/bölge --> +-----------------------+  drv_*  +--------------+
--   c_pass/c_fail/test_result/...     <-- | u_test                |<------->| u_mem        |--> spi_*
--   bypass, ext_* (ileride sequencer) <-> | mr25h256_test_pattern |         | mr25h256_top |<-- spi_miso
--                                         +-----------------------+         +--------------+
--   rst_n her iki bloğun async reset'idir (mr25h256_top içinde core p_core_resetn flop'undan).
--
-- ARAYÜZ
--   Test portlarının anlamı mr25h256_test_pattern.vhd başında, MR25H256A pinleri
--   mr25h256_top.vhd başındadır (spi_cs_n, spi_sclk, spi_mosi, spi_miso, spi_wp_n = spi_hold_n = '1').
--   Generic'ler iki bloğa aynen geçer (ANALIZ.md C, Ö-1).
--
-- ZAMANLAMA
--   FULL / ALL / 32 KB / BURST 256: ~161,6 ms (INIT dahil; ANALIZ.md D.3). SPI zamanlaması
--   mr25h256_top ile aynıdır (SCLK 16,67 MHz, Mode 0).
--
-- RESET STRATEJİSİ
--   * rst_n kaynağı: projedeki reset synchronizer (async assert, sync deassert, PLL lock'a bağlı).
--   * Bu modülde register yoktur; rst_n doğrudan alt bloklara gider. Async reset olarak yalnız
--     rst_n kullanılır (core: mr25h256_top içindeki p_core_resetn flop'u, onaylı istisna).
--
-- Datasheet: Everspin MR25H256/MR25H256A Rev. 1.5.
-- ============================================================================
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity mr25h256_test_top is
  generic (
    -- test pattern IP
    CNT_W          : integer := 32;
    USE_CFG_PORTS  : boolean := false;
    DEF_START_ADDR : integer := 0;
    DEF_LEN        : integer := 32768;
    BURST          : integer := 256;
    CLEAR_VALUE    : std_logic_vector(7 downto 0) := x"00";
    STATUS_FIX     : boolean := false;
    HAS_BYPASS     : boolean := true;
    -- driver / core
    CLKS_PER_US    : integer := 100;
    CLK_DIV        : integer := 2;
    CS_T           : integer := 1;
    DATA_WIDTH     : integer := 8;
    SDI_DELAY      : integer := 0;
    TPU_US         : integer := 400;
    DO_WAKE        : boolean := true;
    TRDP_US        : integer := 400;
    PROG_TO_CLKS   : integer := 1000;
    WR_STALL_CLKS  : integer := 100000;
    CORE_RST_CLKS  : integer := 4
  );
  port (
    clk             : in  std_logic;
    rst_n           : in  std_logic;
    -- test kontrol / sonuç
    start           : in  std_logic;
    stop            : in  std_logic;
    mode            : in  std_logic_vector(1 downto 0);
    pattern_sel     : in  std_logic_vector(2 downto 0);
    seed            : in  std_logic_vector(15 downto 0);
    start_addr      : in  std_logic_vector(14 downto 0);
    len             : in  std_logic_vector(15 downto 0);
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
    -- bypass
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
    -- MR25H256A pinleri
    spi_cs_n        : out std_logic;
    spi_sclk        : out std_logic;
    spi_mosi        : out std_logic;
    spi_miso        : in  std_logic;
    spi_wp_n        : out std_logic;
    spi_hold_n      : out std_logic
  );
end entity mr25h256_test_top;

architecture rtl of mr25h256_test_top is

  -- test IP <-> driver (mr25h256_top sistem tarafı)
  signal d_start, d_wr_valid, d_wr_ready, d_rd_valid, d_rd_last : std_logic;
  signal d_ready, d_busy, d_done, d_err                         : std_logic;
  signal d_op                                                   : std_logic_vector(1 downto 0);
  signal d_addr                                                 : std_logic_vector(14 downto 0);
  signal d_len                                                  : std_logic_vector(15 downto 0);
  signal d_wr_data, d_rd_data, d_sr_wdata, d_sr_rdata           : std_logic_vector(7 downto 0);
  signal d_err_code                                             : std_logic_vector(3 downto 0);

begin

  -- Test pattern IP: driver'ın sistem tarafını (mem_*) sürer, bypass mux'u içerir
  u_test : entity work.mr25h256_test_pattern
    generic map (
      CNT_W => CNT_W, USE_CFG_PORTS => USE_CFG_PORTS, DEF_START_ADDR => DEF_START_ADDR,
      DEF_LEN => DEF_LEN, BURST => BURST, CLEAR_VALUE => CLEAR_VALUE,
      STATUS_FIX => STATUS_FIX, HAS_BYPASS => HAS_BYPASS)
    port map (
      clk => clk, rst_n => rst_n,
      start => start, stop => stop, mode => mode, pattern_sel => pattern_sel, seed => seed,
      start_addr => start_addr, len => len,
      c_pass => c_pass, c_fail => c_fail, test_result => test_result, busy => busy, done => done,
      phase => phase, pat_cur => pat_cur, test_err => test_err, drv_err_code => drv_err_code,
      first_fail_addr => first_fail_addr, first_fail_exp => first_fail_exp,
      first_fail_act => first_fail_act,
      bypass => bypass, ext_start => ext_start, ext_op => ext_op, ext_addr => ext_addr,
      ext_len => ext_len, ext_wr_data => ext_wr_data, ext_wr_valid => ext_wr_valid,
      ext_wr_ready => ext_wr_ready, ext_rd_data => ext_rd_data, ext_rd_valid => ext_rd_valid,
      ext_rd_last => ext_rd_last, ext_sr_wdata => ext_sr_wdata, ext_sr_rdata => ext_sr_rdata,
      ext_ready => ext_ready, ext_busy => ext_busy, ext_done => ext_done, ext_err => ext_err,
      ext_err_code => ext_err_code,
      mem_start => d_start, mem_op => d_op, mem_addr => d_addr, mem_len => d_len,
      mem_wr_data => d_wr_data, mem_wr_valid => d_wr_valid, mem_wr_ready => d_wr_ready,
      mem_rd_data => d_rd_data, mem_rd_valid => d_rd_valid, mem_rd_last => d_rd_last,
      mem_sr_wdata => d_sr_wdata, mem_sr_rdata => d_sr_rdata, mem_ready => d_ready,
      mem_busy => d_busy, mem_done => d_done, mem_err => d_err, mem_err_code => d_err_code);

  -- Bellek erişim bloğu: driver + spi_exec + p_core_resetn
  u_mem : entity work.mr25h256_top
    generic map (
      CLKS_PER_US => CLKS_PER_US, CLK_DIV => CLK_DIV, CS_T => CS_T, DATA_WIDTH => DATA_WIDTH,
      SDI_DELAY => SDI_DELAY, TPU_US => TPU_US, DO_WAKE => DO_WAKE, TRDP_US => TRDP_US,
      PROG_TO_CLKS => PROG_TO_CLKS, WR_STALL_CLKS => WR_STALL_CLKS, CORE_RST_CLKS => CORE_RST_CLKS)
    port map (
      clk => clk, rst_n => rst_n,
      start => d_start, op => d_op, addr => d_addr, len => d_len,
      wr_data => d_wr_data, wr_valid => d_wr_valid, wr_ready => d_wr_ready,
      rd_data => d_rd_data, rd_valid => d_rd_valid, rd_last => d_rd_last,
      sr_wdata => d_sr_wdata, sr_rdata => d_sr_rdata,
      ready => d_ready, busy => d_busy, done => d_done, err => d_err, err_code => d_err_code,
      spi_cs_n => spi_cs_n, spi_sclk => spi_sclk, spi_mosi => spi_mosi, spi_miso => spi_miso,
      spi_wp_n => spi_wp_n, spi_hold_n => spi_hold_n);

end architecture rtl;
