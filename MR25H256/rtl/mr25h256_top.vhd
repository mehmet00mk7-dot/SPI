-- ============================================================================
-- mr25h256_top.vhd  -  MR25H256A bellek erişim bloğu: mr25h256_drv + spi_exec (ortak core)
--
-- 1 driver -> 1 spi_exec -> 1 MR25H256A. Arbiter yok, gnt = '1' (SPI hattı yalnız MRAM'e ait,
-- ANALIZ.md C "GENEL"). Paylaşılan hatta driver'ın req/gnt arayüzü arbiter'a bağlanır.
--
--                       +--------------+  cmd/valid/ready   +--------------+
--   start, op, addr --->|              |------------------->|              |---> spi_sclk
--   len, sr_wdata   --->|    u_drv     |  sdo_data/valid    |    u_spi     |---> spi_mosi
--   wr_data/valid   --->| mr25h256_drv |------------------->|   spi_exec   |---> spi_cs_n
--   wr_ready       <----|              |  sdi_data/valid    | (common/rtl/ |<--- spi_miso
--   rd_data/valid/ <----|              |<-------------------|   async)     |
--   last, sr_rdata,     |              |  sync/valid        |              |
--   ready, busy,   <----|              |<-------------------|              |
--   done, err*          +--------------+                    +--------------+
--                                       core_rst  +---------------+   ^ resetn
--                                       --------->| p_core_resetn |---+
--                                                 +---------------+<--- rst_n
--   spi_wp_n = spi_hold_n = '1' (sabit; WP ve HOLD kullanılmaz)
--   rst_n ayrıca u_drv'nin async reset'idir.
--
-- ARAYÜZ
--   Sistem tarafı portların anlamı mr25h256_drv.vhd başındadır (ANALIZ.md Ö-1).
--   MR25H256A pinleri (s.5 Tbl 1): spi_cs_n (CS, kartta pull-up), spi_sclk (SCK),
--   spi_mosi (SI), spi_miso (SO), spi_wp_n (WP), spi_hold_n (HOLD).
--   WP: low iken status register yazması engellenir (s.5, s.7 Tbl 5). HOLD: low iken işlem
--   askıya alınır, geçişleri yalnız CS low iken olmalı (s.5). İkisi de reset anından itibaren
--   sabit '1' (kombinasyonel sabit; flop yok, clock / reset beklemez). Kartta pull-up var.
--
-- Core kullanımı:
--   * DATA_WIDTH generic (8..32), word_length her pakette 8 (driver CONFIG'le yazar).
--   * NUM_OF_CS = 1 (CS_IDX = 0), NUM_OF_SDI = 1, SDO_DEFAULT = '0', DEFAULT_SPI_CFG = 0
--     (Mode 0: CS düşerken SCK = 0, s.6), DEFAULT_CLK_DIV = CLK_DIV, SDI_DELAY generic
--     (varsayılan 0, ANALIZ.md B.1).
--   * sdi_data_ready = sync_ready = '1' (driver her zaman kabul eder), echo_sclk = '0'.
--   * sdo_t / three_wire açık: MOSI her zaman sürülür.
--   * Core config'i her pakette CONFIG komutlarıyla yeniden yazılır; generic'ler reset değeridir.
--
-- ZAMANLAMA (varsayılan generic'ler; ANALIZ.md B, D)
--   SCLK 16,67 MHz. tCSS 120 ns, tCSH 100 ns (son SCK ↑) / 70 ns (son SCK ↓), tCS >= 190 ns,
--   tWH = tWL = 30 ns, SI setup / hold 30 ns (FPGA pininde). MISO örnekleme: SCK ↓ + 40 ns
--   (+10 ns * SDI_DELAY); tV (<= 10 ns, s.17) + kart gidiş-dönüşü için 30 ns bütçe.
--
-- RESET STRATEJİSİ
--   * rst_n kaynağı: projedeki reset synchronizer. Async assert, sync deassert, PLL lock'a
--     bağlı. Bu modülde async reset olarak YALNIZCA rst_n kullanılır.
--   * Driver rst_n'yi doğrudan async reset olarak alır. Core'un resetn'i p_core_resetn
--     flop'undan gelir: rst_n ile async clear (rst_n düşünce clock beklemeden core reset'te,
--     spi_cs_n = '1', spi_sclk = '0'), D = not core_rst (core_rst senkron, bir clock gecikmeli).
--   * spi_wp_n / spi_hold_n sabit '1': reset sırasında ve clock yokken de '1'.
--
-- Datasheet: Everspin MR25H256/MR25H256A Rev. 1.5. Pinler s.5 Tbl 1, protokol s.6-12,
-- power-up s.16, AC timing s.17-19 Tbl 13.
-- ============================================================================
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity mr25h256_top is
  generic (
    CLKS_PER_US   : integer := 100;     -- 100 MHz
    CLK_DIV       : integer := 2;       -- SCLK = 100 MHz / (2*(CLK_DIV+1)) = 16,67 MHz
    CS_T          : integer := 1;       -- CS komutundaki bekleme (SCLK periyodu)
    DATA_WIDTH    : integer := 8;       -- core kelime genişliği (8..32)
    SDI_DELAY     : integer := 0;       -- core MISO örnekleme ek gecikmesi (0..3 clk)
    TPU_US        : integer := 400;     -- s.16 tPU
    DO_WAKE       : boolean := true;    -- INIT'te WAKE + tRDP
    TRDP_US       : integer := 400;     -- s.18 tRDP
    PROG_TO_CLKS  : integer := 1000;    -- ilerleme timeout'u (10 us)
    WR_STALL_CLKS : integer := 100000;  -- wr_valid bekleme sınırı (1 ms)
    CORE_RST_CLKS : integer := 4        -- core_rst pulse
  );
  port (
    clk        : in  std_logic;                       -- 100 MHz sistem clock'u
    rst_n      : in  std_logic;                       -- async aktif-düşük reset (synchronizer)
    -- işlem
    start      : in  std_logic;
    op         : in  std_logic_vector(1 downto 0);
    addr       : in  std_logic_vector(14 downto 0);
    len        : in  std_logic_vector(15 downto 0);
    wr_data    : in  std_logic_vector(7 downto 0);
    wr_valid   : in  std_logic;
    wr_ready   : out std_logic;
    rd_data    : out std_logic_vector(7 downto 0);
    rd_valid   : out std_logic;
    rd_last    : out std_logic;
    sr_wdata   : in  std_logic_vector(7 downto 0);
    sr_rdata   : out std_logic_vector(7 downto 0);
    -- durum
    ready      : out std_logic;
    busy       : out std_logic;
    done       : out std_logic;
    err        : out std_logic;
    err_code   : out std_logic_vector(3 downto 0);
    -- MR25H256A pinleri
    spi_cs_n   : out std_logic;                       -- CS
    spi_sclk   : out std_logic;                       -- SCK
    spi_mosi   : out std_logic;                       -- SI
    spi_miso   : in  std_logic;                       -- SO
    spi_wp_n   : out std_logic;                       -- WP (sabit '1')
    spi_hold_n : out std_logic                        -- HOLD (sabit '1')
  );
end entity mr25h256_top;

architecture rtl of mr25h256_top is

  signal core_resetn : std_logic;                     -- core async reset'i (p_core_resetn flop'u)
  signal core_rst    : std_logic;                     -- driver: core reset isteği (senkron)
  signal req         : std_logic;                     -- driver isteği (arbiter yok, kullanılmaz)
  signal gnt         : std_logic;                     -- arbiter izni (sabit '1')
  signal cmd         : std_logic_vector(15 downto 0);
  signal cmd_valid   : std_logic;
  signal cmd_ready   : std_logic;
  signal sdo_data    : std_logic_vector(DATA_WIDTH - 1 downto 0);
  signal sdo_valid   : std_logic;
  signal sdo_ready   : std_logic;
  signal sdi_data    : std_logic_vector(DATA_WIDTH - 1 downto 0);
  signal sdi_valid   : std_logic;
  signal sync        : std_logic_vector(7 downto 0);
  signal sync_valid  : std_logic;
  signal miso_v      : std_logic_vector(0 downto 0);
  signal cs_v        : std_logic_vector(0 downto 0);

begin

  gnt <= '1';                               -- tek driver, arbiter yok

  -- WP / HOLD: sabit '1' (s.5 Tbl 1; HOLD geçişi hiç yok)
  spi_wp_n   <= '1';
  spi_hold_n <= '1';

  -- Core reset'i: tek flop. rst_n ile async clear, D = not core_rst (senkron, 1 clk gecikmeli).
  -- Kombinasyonel "rst_n and not core_rst" async reset hattında glitch üretebilir.
  p_core_resetn : process (clk, rst_n)
  begin
    if rst_n = '0' then
      core_resetn <= '0';
    elsif rising_edge(clk) then
      core_resetn <= not core_rst;
    end if;
  end process p_core_resetn;

  miso_v(0) <= spi_miso;
  spi_cs_n  <= cs_v(0);

  -- Driver: MR25H256 protokolü, INIT, işlem paket dizileri, hata yönetimi
  u_drv : entity work.mr25h256_drv
    generic map (
      CLKS_PER_US   => CLKS_PER_US,
      CLK_DIV       => CLK_DIV,
      CS_IDX        => 0,
      CS_T          => CS_T,
      DATA_WIDTH    => DATA_WIDTH,
      TPU_US        => TPU_US,
      DO_WAKE       => DO_WAKE,
      TRDP_US       => TRDP_US,
      PROG_TO_CLKS  => PROG_TO_CLKS,
      WR_STALL_CLKS => WR_STALL_CLKS,
      CORE_RST_CLKS => CORE_RST_CLKS
    )
    port map (
      clk        => clk,
      rst_n      => rst_n,
      start      => start,
      op         => op,
      addr       => addr,
      len        => len,
      wr_data    => wr_data,
      wr_valid   => wr_valid,
      wr_ready   => wr_ready,
      rd_data    => rd_data,
      rd_valid   => rd_valid,
      rd_last    => rd_last,
      sr_wdata   => sr_wdata,
      sr_rdata   => sr_rdata,
      ready      => ready,
      busy       => busy,
      done       => done,
      err        => err,
      err_code   => err_code,
      req        => req,
      gnt        => gnt,
      cmd        => cmd,
      cmd_valid  => cmd_valid,
      cmd_ready  => cmd_ready,
      sdo_data   => sdo_data,
      sdo_valid  => sdo_valid,
      sdo_ready  => sdo_ready,
      sdi_data   => sdi_data,
      sdi_valid  => sdi_valid,
      sync       => sync,
      sync_valid => sync_valid,
      core_rst   => core_rst
    );

  -- SPI master (spi_exec, common/rtl/async): komut stream'ini SPI dalga şekline çevirir.
  u_spi : entity work.spi_exec
    generic map (
      NUM_OF_CS       => 1,
      DEFAULT_SPI_CFG => 0,
      DEFAULT_CLK_DIV => CLK_DIV,
      DATA_WIDTH      => DATA_WIDTH,
      NUM_OF_SDI      => 1,
      SDO_DEFAULT     => "0",
      SDI_DELAY       => std_logic_vector(to_unsigned(SDI_DELAY, 2))
    )
    port map (
      clk            => clk,
      resetn         => core_resetn,
      cmd_ready      => cmd_ready,
      cmd_valid      => cmd_valid,
      cmd            => cmd,
      sdo_data_valid => sdo_valid,
      sdo_data_ready => sdo_ready,
      sdo_data       => sdo_data,
      sdi_data_ready => '1',
      sdi_data_valid => sdi_valid,
      sdi_data       => sdi_data,
      sync_ready     => '1',
      sync_valid     => sync_valid,
      sync           => sync,
      echo_sclk      => '0',
      sclk           => spi_sclk,
      sdo            => spi_mosi,
      sdo_t          => open,
      sdi            => miso_v,
      cs             => cs_v,
      three_wire     => open
    );

end architecture rtl;
