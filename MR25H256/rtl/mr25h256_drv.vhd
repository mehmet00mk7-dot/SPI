-- ============================================================================
-- mr25h256_drv.vhd  -  Everspin MR25H256 / MR25H256A (32K x 8 SPI MRAM) generic driver'ı
--
-- Hedef: Microchip PolarFire / Libero SoC, 100 MHz tek clock, asenkron aktif-düşük reset
-- (rst_n). SPI tarafı ortak core spi_exec'in (common/rtl/async) komut arayüzüdür.
-- Datasheet: Everspin MR25H256/MR25H256A Rev. 1.5 (3/2018). Analiz ve onaylı arayüz:
-- MR25H256/docs/ANALIZ.md (bölüm C onaylı kararlar + C.1 Ö-1..Ö-18). "s.N" = datasheet sayfası.
--
-- AMAÇ
--   Generic bellek erişimi: belleğin nasıl kullanıldığını bilmez. Her start tek işlemdir:
--   op = 00 READ, 01 WRITE, 10 RDSR, 11 WRSR. Driver INIT'i (tPU, WAKE, varlık testi) ve
--   WRITE / WRSR etrafındaki WREN / WRDI çevrimlerini kendisi yapar.
--
--     start/op/addr/len --> Control FSM --pk_go + paket tipi--> Packer --cmd/sdo--> spi_exec
--     wr_data/valid ------------------------------------------> (wbuf) --^     |
--     rd_data/valid/last, sr_rdata <------------- SDI alıcı <--- sdi_data <-----+
--                                                            <--- sync (paket bitti)
--
-- SİSTEM TARAFI ARAYÜZ (ANALIZ.md Ö-1)
--   start      : busy = 0 iken '1' -> işlem kabul edilir; op/addr/len/sr_wdata bu clock'ta latch.
--   op[1:0]    : 00 READ, 01 WRITE, 10 RDSR, 11 WRSR.
--   addr[14:0] : READ/WRITE başlangıç adresi. len[15:0]: 1..32768 byte (RDSR/WRSR'de yok sayılır).
--   wr_data/wr_valid/wr_ready : WRITE verisi; byte wr_valid = wr_ready = 1 clock'unda alınır.
--                driver yalnız WRITE paketi sürerken ve tam len byte için wr_ready verir.
--   rd_data/rd_valid/rd_last  : READ verisi, byte başına 1 clk rd_valid, son byte'ta rd_last.
--                Tüketici her byte'ı kabul eder (ready yok). RDSR sonucu rd_* ile verilmez.
--   sr_wdata   : WRSR verisi. sr_rdata: son başarılı RDSR değeri (INIT dahil), reset 0x00.
--   ready      : INIT başarılı. busy: IDLE dışındaki her state.
--   done       : kabul edilen her start'ın sonunda 1 clk (başarılı veya hatalı, busy düşerken).
--   err/err_code : sticky, yeni start ile temizlenir. err_code 0 = hata yok.
--   Core iç arayüzü (CLAUDE.md): req/gnt, cmd/cmd_valid/cmd_ready, sdo_data/valid/ready,
--   sdi_data/valid (sdi_data_ready = '1' top'ta), sync/sync_valid (sync_ready = '1'), core_rst.
--
-- PAKETLER (her paket = bir CS çevrimi = bir SPI komutu, kendi SYNC id'si; ANALIZ.md D, Ö-5)
--   CONFIG clk_div, CONFIG mode (Mode 0: CPOL = CPHA = 0, s.6), CONFIG word_length (8),
--   CS aktif (CS_T), TRANSFER W başlık (opcode [+ adres AH, AL | + WRSR verisi]),
--   [TRANSFER R/W veri: en fazla 256 kelimelik parçalar, aynı CS aralığında], CS pasif, SYNC id.
--   Opcode'lar (s.6 Tbl 2): WREN 06, WRDI 04, RDSR 05, WRSR 01, READ 03, WRITE 02, WAKE AB.
--   SLEEP (B9) hiç kullanılmaz. Adres: AH = '0' & addr(14:8) (A15 = 0), AL = addr(7:0)
--   (s.10-11: yalnız A14..A0 decode). CS her zaman byte sınırında kalkar (s.6).
--   İşlemler: READ = [READ]; RDSR = [RDSR]; WRITE = [WREN][WRITE][WRDI];
--   WRSR = [WREN][WRSR][WRDI] (WEL açık kalmasın: s.8 WEL yalnız power-up ve WRDI ile 0 olur).
--
-- INIT (reset sonrası ve yapısal hata / NO_DEVICE sonrasındaki ilk start'ta; Ö-2, Ö-3)
--   1) tPU: sayaç rst_n kalkışından serbest sayar (TPU_US, s.16 Tbl 12); INIT kalan süreyi
--      bekler, bu sürede CS düşmez. Yapısal hatadan sonra tekrarlanmaz (güç kesilmedi).
--   2) DO_WAKE: WAKE paketi, sonra CS high iken TRDP_US bekleme (s.12 Şekil 11, s.18 tRDP).
--      tRDP sayacı bağımsızdır: WAKE paketi bitince veya WAKE sırasında yapısal hata olunca ve
--      rst_n'de yeniden başlar; INIT başlangıcı da onu bekler (yapısal hata sonrası hemen gelen
--      start'ta ikinci WAKE tRDP dolmadan gitmez).
--   3) Varlık testi: WREN -> RDSR1 -> WRDI -> RDSR2. Dört paket her zaman gönderilir (WREN
--      gönderildiyse WRDI de gider), sonra değerlendirilir: RDSR1.WEL = 1, RDSR2.WEL = 0 ve
--      RDSR1 xor RDSR2 = 0x02 (Ö-6) değilse NO_DEVICE (kod 2), ready = 0.
--   4) ready = 1, istenen işlem aynı busy aralığında yürür (tek done).
--   READ/WRITE aralık kontrolü INIT'ten önce yapılır (CFG_RANGE ise SPI işlemi yok).
--
-- ZAMANLAMA (varsayılan generic'lerle, 100 MHz; ANALIZ.md B, D)
--   SCLK 16,67 MHz (CLK_DIV = 2; s.17 fSCK <= 40 MHz). Paket (launch -> SYNC, CS_T = 1):
--   tek opcode 0,83 us, RDSR 1,33 us, WRSR 1,31 us, READ/WRITE N byte
--   2,29 + 0,48*(N-1) + 0,02*(ceil(N/256)-1) us. WRITE 32768 (WREN+WRITE+WRDI) ~15,73 ms.
--   INIT ilk: ~805 us (tPU 400 + WAKE + tRDP 400 + 4 paket). CS ↓ -> ilk SCK ↑ 120 ns,
--   son SCK ↑ -> CS ↑ 100 ns, CS high >= 190 ns (s.17 tCSS/tCSH/tCS).
--   MISO, SCK ↓ + 40 ns + 10 ns*SDI_DELAY anında örneklenir (core; ANALIZ.md B.1).
--   Yazma verisi gecikirse SCLK byte sınırında durur (s.5 "clock can be stopped at any time").
--
-- RESET STRATEJİSİ
--   * rst_n kaynağı: projedeki reset synchronizer. Async assert, sync deassert, PLL lock'a bağlı.
--   * Bütün clocked process'ler kalıbı:
--       process(clk, rst_n) begin
--         if rst_n = '0' then <bütün register'lar>
--         elsif rising_edge(clk) then ...
--     Process içinde atanan her register reset listesindedir; initial value yoktur.
--   * Async reset olarak YALNIZCA rst_n port'u kullanılır. İç soft reset'ler (paket iptali,
--     timer / sayaç temizliği, core_rst) senkron mantıktır.
--   * core_rst senkron bir register'dır; core'a mr25h256_top'taki p_core_resetn flop'u
--     üzerinden bir clock gecikmeli ulaşır.
--   * rst_n düşer düşmez (clock beklemeden) busy, done, err, err_code, ready, rd_valid,
--     rd_last, wr_ready, cmd_valid, sdo_valid, req, core_rst '0' olur. Reset kalkınca driver
--     S_IDLE'da start bekler; tPU sayacı sıfırdan başlar.
--
-- HATALAR (err_code; ANALIZ.md F.1)
--   0x1 CFG_RANGE        : READ/WRITE'ta len = 0 veya addr + len > 32768 (len > 32768 dahil).
--                          SPI işlemi yok, ready değişmez (s.10-11 adres sarması engellenir).
--   0x2 NO_DEVICE        : varlık testi tutmadı. ready = 0, core_rst yok.
--   0x5 WR_UNDERRUN      : WRITE'ta WR_STALL_CLKS boyunca wr_valid yok (driver veri bekliyor).
--   0x8 PROGRESS_TIMEOUT : PROG_TO_CLKS boyunca core handshake'i (cmd/sdo/sdi/sync) yok.
--                          Driver'ın wr_data beklediği süre sayılmaz.
--   0x9 SYNC_ID          : beklenmeyen anda veya yanlış id'li SYNC.
--   0xA UNEXPECTED_SDI   : beklenmeyen sdi kelimesi.  0xB MISSING_SDI : SYNC'te sdi eksik.
--   Yapısal hatalar (5, 8, 9, A, B): paket bırakılır, core_rst CORE_RST_CLKS clk, ready = 0,
--   sonraki start INIT ile başlar. Core reset CS'yi hemen kaldırır; WR_UNDERRUN'da SCLK zaten
--   kelime sınırında durmuş olduğundan CS byte sınırında kalkar, o ana kadar yazılan byte'lar
--   bellekte kalır. PROGRESS_TIMEOUT'ta (core takılması) CS byte ortasında kalkabilir (DS-5).
--   busy iken start yok sayılır. stop yoktur (her start tek işlem).
--
-- Kodlama: VHDL-2008, muhafazakâr yazım (numeric_std, process(all) yok, port tipleri
-- std_logic / std_logic_vector, iç aritmetik unsigned / integer).
-- ============================================================================
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity mr25h256_drv is
  generic (
    CLKS_PER_US   : integer := 100;     -- 100 MHz -> 1 us = 100 clk
    CLK_DIV       : integer := 2;       -- SCLK = 100 MHz / (2*(CLK_DIV+1)) = 16,67 MHz (<= 40 MHz, s.17)
    CS_IDX        : integer := 0;       -- kullanılan chip select numarası (0..7)
    CS_T          : integer := 1;       -- CS komutundaki bekleme (SCLK periyodu): tCSS/tCSH marjı
    DATA_WIDTH    : integer := 8;       -- core kelime genişliği (8..32); word_length her zaman 8
    TPU_US        : integer := 400;     -- power-up bekleme (s.16 Tbl 12 tPU >= 400 us)
    DO_WAKE       : boolean := true;    -- INIT'te WAKE + tRDP (s.12)
    TRDP_US       : integer := 400;     -- WAKE sonrası CS high bekleme (s.18 tRDP >= 400 us)
    PROG_TO_CLKS  : integer := 1000;    -- ilerleme timeout'u (10 us)
    WR_STALL_CLKS : integer := 100000;  -- wr_valid bekleme sınırı (1 ms)
    CORE_RST_CLKS : integer := 4        -- yapısal hata sonrası core_rst pulse genişliği
  );
  port (
    clk        : in  std_logic;                       -- 100 MHz sistem clock'u
    rst_n      : in  std_logic;                       -- async aktif-düşük reset (synchronizer)
    -- sistem tarafı: işlem
    start      : in  std_logic;
    op         : in  std_logic_vector(1 downto 0);    -- 00 READ, 01 WRITE, 10 RDSR, 11 WRSR
    addr       : in  std_logic_vector(14 downto 0);
    len        : in  std_logic_vector(15 downto 0);   -- 1..32768
    -- sistem tarafı: yazma verisi (driver çeker)
    wr_data    : in  std_logic_vector(7 downto 0);
    wr_valid   : in  std_logic;
    wr_ready   : out std_logic;
    -- sistem tarafı: okuma verisi (ready yok)
    rd_data    : out std_logic_vector(7 downto 0);
    rd_valid   : out std_logic;
    rd_last    : out std_logic;
    -- status register
    sr_wdata   : in  std_logic_vector(7 downto 0);
    sr_rdata   : out std_logic_vector(7 downto 0);
    -- durum
    ready      : out std_logic;
    busy       : out std_logic;
    done       : out std_logic;
    err        : out std_logic;
    err_code   : out std_logic_vector(3 downto 0);
    -- arbiter
    req        : out std_logic;
    gnt        : in  std_logic;
    -- spi_exec komut / veri arayüzü
    cmd        : out std_logic_vector(15 downto 0);
    cmd_valid  : out std_logic;
    cmd_ready  : in  std_logic;
    sdo_data   : out std_logic_vector(DATA_WIDTH - 1 downto 0);
    sdo_valid  : out std_logic;
    sdo_ready  : in  std_logic;
    sdi_data   : in  std_logic_vector(DATA_WIDTH - 1 downto 0);
    sdi_valid  : in  std_logic;
    sync       : in  std_logic_vector(7 downto 0);
    sync_valid : in  std_logic;
    core_rst   : out std_logic                        -- core reset isteği (senkron)
  );
end entity mr25h256_drv;

architecture rtl of mr25h256_drv is

  -- ---------------------------------------------------------------- sabitler
  function imax(a, b : integer) return integer is
  begin
    if a > b then return a; else return b; end if;
  end function;

  constant TPU_CLKS  : integer := imax(TPU_US * CLKS_PER_US, 1);
  constant TRDP_CLKS : integer := imax(TRDP_US * CLKS_PER_US, 1);
  constant PROG_TO   : integer := imax(PROG_TO_CLKS, 2);
  constant WR_STALL  : integer := imax(WR_STALL_CLKS, 2);
  constant CRST      : integer := imax(CORE_RST_CLKS, 1);

  -- spi_exec komutları (CLAUDE.md "Core kullanım kuralları")
  function cs_pat(sel : boolean) return std_logic_vector is
    variable v : std_logic_vector(7 downto 0) := (others => '1');
  begin
    if sel then v(CS_IDX) := '0'; end if;
    return v;
  end function;
  constant C_CMD_CLK_DIV : std_logic_vector(15 downto 0) := x"20" & std_logic_vector(to_unsigned(CLK_DIV, 8));
  constant C_CMD_MODE    : std_logic_vector(15 downto 0) := x"2100";  -- CPHA 0, CPOL 0, SDO idle 0
  constant C_CMD_WORDLEN : std_logic_vector(15 downto 0) := x"2208";  -- word_length = 8
  constant C_CMD_CS_ON   : std_logic_vector(15 downto 0) :=
    "000100" & std_logic_vector(to_unsigned(CS_T, 2)) & cs_pat(true);
  constant C_CMD_CS_OFF  : std_logic_vector(15 downto 0) :=
    "000100" & std_logic_vector(to_unsigned(CS_T, 2)) & cs_pat(false);

  -- MR25H256 opcode'ları (s.6 Tbl 2)
  constant OPC_WREN  : std_logic_vector(7 downto 0) := x"06";
  constant OPC_WRDI  : std_logic_vector(7 downto 0) := x"04";
  constant OPC_RDSR  : std_logic_vector(7 downto 0) := x"05";
  constant OPC_WRSR  : std_logic_vector(7 downto 0) := x"01";
  constant OPC_READ  : std_logic_vector(7 downto 0) := x"03";
  constant OPC_WRITE : std_logic_vector(7 downto 0) := x"02";
  constant OPC_WAKE  : std_logic_vector(7 downto 0) := x"AB";

  -- paket tipleri
  constant K_OP1   : integer := 0;     -- tek opcode byte'ı (WREN / WRDI / WAKE)
  constant K_RDSR  : integer := 1;
  constant K_WRSR  : integer := 2;
  constant K_READ  : integer := 3;
  constant K_WRITE : integer := 4;

  -- komut sırası (pk_idx)
  constant I_CLK_DIV : integer := 0;
  constant I_MODE    : integer := 1;
  constant I_WORDLEN : integer := 2;
  constant I_CS_ON   : integer := 3;
  constant I_HDR     : integer := 4;
  constant I_DATA    : integer := 5;
  constant I_CS_OFF  : integer := 6;
  constant I_SYNC    : integer := 7;

  -- hata kodları
  constant E_CFG_RANGE : std_logic_vector(3 downto 0) := x"1";
  constant E_NO_DEVICE : std_logic_vector(3 downto 0) := x"2";
  constant E_WR_UNDER  : std_logic_vector(3 downto 0) := x"5";
  constant E_PROG_TO   : std_logic_vector(3 downto 0) := x"8";
  constant E_SYNC_ID   : std_logic_vector(3 downto 0) := x"9";
  constant E_SDI_UNEXP : std_logic_vector(3 downto 0) := x"A";
  constant E_SDI_MISS  : std_logic_vector(3 downto 0) := x"B";

  -- ---------------------------------------------------------------- control FSM
  type st_t is (S_IDLE, S_TPU, S_WAKE, S_TRDP, S_IWREN, S_IRDSR1, S_IWRDI, S_IRDSR2,
                S_OWREN, S_OMAIN, S_OWRDI, S_ERR_RST, S_DONE);
  signal state      : st_t;
  signal op_r       : std_logic_vector(1 downto 0);   -- latch'lenen işlem
  signal addr_r     : std_logic_vector(14 downto 0);
  signal len_r      : unsigned(15 downto 0);
  signal srw_r      : std_logic_vector(7 downto 0);
  signal ready_r    : std_logic;
  signal err_r      : std_logic;
  signal err_code_r : std_logic_vector(3 downto 0);
  signal done_r     : std_logic;
  signal sr_rdata_r : std_logic_vector(7 downto 0);
  signal rd1        : std_logic_vector(7 downto 0);   -- INIT: ilk RDSR değeri
  signal rdp_cnt    : integer range 0 to TRDP_CLKS;   -- son WAKE'ten (veya rst_n'den) beri tRDP sayacı
  signal rdp_done   : std_logic;
  signal rdp_restart : std_logic;                    -- WAKE paketi bitti / WAKE'te hata
  signal rst_cnt    : integer range 0 to CRST;        -- core_rst genişliği
  signal core_rst_r : std_logic;
  signal tpu_cnt    : integer range 0 to TPU_CLKS;    -- rst_n'den itibaren tPU sayacı
  signal tpu_done   : std_logic;
  -- paket isteği (control -> packer)
  signal pk_go      : std_logic;                      -- 1 clk: paket başlat
  signal pk_kind    : integer range 0 to 4;
  signal pk_opc     : std_logic_vector(7 downto 0);
  signal range_bad  : std_logic;                      -- READ/WRITE aralık hatası (start'taki girişler)
  signal active     : std_logic;                      -- yapısal hata kontrolü açık

  -- ---------------------------------------------------------------- packer
  type pk_st_t is (PK_IDLE, PK_CMD, PK_WAIT);
  signal pk_st       : pk_st_t;
  signal pk_idx      : integer range 0 to 7;
  signal pk_launched : std_logic;                     -- ilk komut (CONFIG clk_div) kabul edildi
  signal rem_w         : unsigned(15 downto 0);         -- TRANSFER'i verilmemiş veri kelimesi
  signal sync_id     : unsigned(7 downto 0);
  signal hq0, hq1, hq2 : std_logic_vector(7 downto 0);  -- başlık byte kuyruğu
  signal hq_cnt      : integer range 0 to 3;
  signal wbuf        : std_logic_vector(7 downto 0);  -- yazma verisi tamponu (1 byte)
  signal wbuf_v      : std_logic;
  signal wr_left     : unsigned(15 downto 0);         -- çekilecek yazma byte'ı
  signal exp_cnt     : unsigned(15 downto 0);         -- beklenen sdi kelimesi
  signal sr_cap      : std_logic_vector(7 downto 0);  -- son RDSR paketinde okunan status
  signal rd_data_r   : std_logic_vector(7 downto 0);
  signal rd_valid_r  : std_logic;
  signal rd_last_r   : std_logic;
  signal prog_cnt    : integer range 0 to PROG_TO;
  signal stall_cnt   : integer range 0 to WR_STALL;

  -- kombinasyonel
  signal cmd_i       : std_logic_vector(15 downto 0);
  signal cmd_valid_i : std_logic;
  signal cmd_hs      : std_logic;
  signal sdo_byte    : std_logic_vector(7 downto 0);
  signal sdo_valid_i : std_logic;
  signal sdo_hs      : std_logic;
  signal wr_ready_i  : std_logic;
  signal wr_hs       : std_logic;
  signal data_k      : unsigned(15 downto 0);         -- bu TRANSFER'in kelime sayısı (1..256)
  signal pk_ok       : std_logic;                     -- paket doğru SYNC ile bitti
  signal sync_err    : std_logic;
  signal sdi_unexp   : std_logic;
  signal sdi_miss    : std_logic;
  signal prog_to_hit : std_logic;
  signal stall_hit   : std_logic;
  signal struct_err  : std_logic;
  signal struct_code : std_logic_vector(3 downto 0);
  signal prog_run    : std_logic;                     -- ilerleme sayacı çalışıyor
  signal progress    : std_logic;                     -- bu clock'ta ilerleme var

begin

  -- ==========================================================================
  -- Çıkışlar
  -- ==========================================================================
  ready    <= ready_r;
  busy     <= '0' when state = S_IDLE else '1';
  done     <= done_r;
  err      <= err_r;
  err_code <= err_code_r;
  sr_rdata <= sr_rdata_r;
  rd_data  <= rd_data_r;
  rd_valid <= rd_valid_r;
  rd_last  <= rd_last_r;
  wr_ready <= wr_ready_i;
  core_rst <= core_rst_r;
  req      <= '0' when pk_st = PK_IDLE else '1';   -- paket bekliyor / sürüyor (SYNC'e kadar)

  -- READ/WRITE aralık kontrolü: len = 0 veya addr + len > 32768 (len > 32768'i de kapsar)
  p_range : process (addr, len)
    variable s : unsigned(16 downto 0);
  begin
    s := resize(unsigned(addr), 17) + resize(unsigned(len), 17);
    if unsigned(len) = 0 or s > to_unsigned(32768, 17) then
      range_bad <= '1';
    else
      range_bad <= '0';
    end if;
  end process p_range;

  -- ==========================================================================
  -- tPU sayacı: rst_n kalkışından serbest sayar, doyar (s.16 Tbl 12)
  -- ==========================================================================
  p_tpu : process (clk, rst_n)
  begin
    if rst_n = '0' then
      tpu_cnt  <= 0;
      tpu_done <= '0';
    elsif rising_edge(clk) then
      if tpu_cnt < TPU_CLKS - 1 then
        tpu_cnt <= tpu_cnt + 1;
      else
        tpu_done <= '1';
      end if;
    end if;
  end process p_tpu;

  -- ==========================================================================
  -- tRDP sayacı (s.12 Şekil 11, s.18): WAKE paketi bittiğinde (pk_ok) veya WAKE paketi
  -- sürerken yapısal hata olduğunda (CS core_rst ile kalkar) yeniden başlar; rst_n'de de
  -- başlar (reset bir tRDP'nin ortasına denk gelmiş olabilir). INIT başlangıcı (S_TPU) ve
  -- S_TRDP bu sayacın dolmasını bekler: yapısal hata sonrası hemen gelen start'ta ikinci WAKE
  -- tRDP dolmadan gönderilmez.
  -- ==========================================================================
  rdp_restart <= '1' when state = S_WAKE and (pk_ok = '1' or struct_err = '1') else '0';

  p_rdp : process (clk, rst_n)
  begin
    if rst_n = '0' then
      rdp_cnt  <= 0;
      rdp_done <= '0';
    elsif rising_edge(clk) then
      if rdp_restart = '1' then
        rdp_cnt  <= 0;
        rdp_done <= '0';
      elsif rdp_cnt < TRDP_CLKS - 1 then
        rdp_cnt <= rdp_cnt + 1;
      else
        rdp_done <= '1';
      end if;
    end if;
  end process p_rdp;

  -- ==========================================================================
  -- Yapısal hata algılama (kombinasyonel; yalnız işlem sürerken)
  -- ==========================================================================
  active <= '0' when state = S_IDLE or state = S_ERR_RST or state = S_DONE else '1';

  pk_ok     <= '1' when pk_st = PK_WAIT and sync_valid = '1' and
                        sync = std_logic_vector(sync_id) and exp_cnt = 0 else '0';
  sync_err  <= '1' when sync_valid = '1' and
                        (pk_st /= PK_WAIT or sync /= std_logic_vector(sync_id)) else '0';
  sdi_unexp <= '1' when sdi_valid = '1' and exp_cnt = 0 else '0';
  sdi_miss  <= '1' when pk_st = PK_WAIT and sync_valid = '1' and
                        sync = std_logic_vector(sync_id) and exp_cnt /= 0 else '0';
  prog_to_hit <= '1' when prog_run = '1' and progress = '0' and prog_cnt = PROG_TO - 1 else '0';
  stall_hit   <= '1' when wr_ready_i = '1' and wr_valid = '0' and stall_cnt = WR_STALL - 1 else '0';

  p_struct : process (active, sync_err, sdi_unexp, sdi_miss, prog_to_hit, stall_hit)
  begin
    struct_err  <= '0';
    struct_code <= x"0";
    if active = '1' then
      if sync_err = '1' then
        struct_err <= '1'; struct_code <= E_SYNC_ID;
      elsif sdi_unexp = '1' then
        struct_err <= '1'; struct_code <= E_SDI_UNEXP;
      elsif sdi_miss = '1' then
        struct_err <= '1'; struct_code <= E_SDI_MISS;
      elsif prog_to_hit = '1' then
        struct_err <= '1'; struct_code <= E_PROG_TO;
      elsif stall_hit = '1' then
        struct_err <= '1'; struct_code <= E_WR_UNDER;
      end if;
    end if;
  end process p_struct;

  -- ==========================================================================
  -- Control FSM: start, aralık kontrolü, INIT, işlem paket dizileri, hata, done
  --   Bir paket state'ine girerken pk_go (1 clk) + paket tipi verilir; pk_ok ile sonraki.
  -- ==========================================================================
  p_ctrl : process (clk, rst_n)
  begin
    if rst_n = '0' then
      state      <= S_IDLE;
      op_r       <= (others => '0');
      addr_r     <= (others => '0');
      len_r      <= (others => '0');
      srw_r      <= (others => '0');
      ready_r    <= '0';
      err_r      <= '0';
      err_code_r <= (others => '0');
      done_r     <= '0';
      sr_rdata_r <= (others => '0');
      rd1        <= (others => '0');
      rst_cnt    <= 0;
      core_rst_r <= '0';
      pk_go      <= '0';
      pk_kind    <= K_OP1;
      pk_opc     <= (others => '0');
    elsif rising_edge(clk) then
      pk_go  <= '0';
      done_r <= '0';

      if struct_err = '1' then
        -- yapısal hata: paket bırakılır, core reset'lenir, sonraki start INIT ile başlar
        err_r      <= '1';
        err_code_r <= struct_code;
        ready_r    <= '0';
        core_rst_r <= '1';
        rst_cnt    <= 0;
        state      <= S_ERR_RST;
      else
        case state is
          when S_IDLE =>
            if start = '1' then
              op_r       <= op;
              addr_r     <= addr;
              len_r      <= unsigned(len);
              srw_r      <= sr_wdata;
              err_r      <= '0';
              err_code_r <= (others => '0');
              if op(1) = '0' and range_bad = '1' then
                err_r      <= '1';                 -- CFG_RANGE: SPI işlemi yok
                err_code_r <= E_CFG_RANGE;
                state      <= S_DONE;
              elsif ready_r = '0' then
                state <= S_TPU;
              else
                -- işlem paket dizisi (READ, RDSR doğrudan; WRITE, WRSR önce WREN)
                pk_go <= '1';
                case op is
                  when "00"   => pk_kind <= K_READ;  pk_opc <= OPC_READ;  state <= S_OMAIN;
                  when "10"   => pk_kind <= K_RDSR;  pk_opc <= OPC_RDSR;  state <= S_OMAIN;
                  when others => pk_kind <= K_OP1;   pk_opc <= OPC_WREN;  state <= S_OWREN;
                end case;
              end if;
            end if;

          when S_TPU =>                           -- tPU ve (önceki WAKE'ten) tRDP dolana kadar CS düşmez
            if tpu_done = '1' and rdp_done = '1' then
              pk_go <= '1';
              pk_kind <= K_OP1;
              if DO_WAKE then
                pk_opc <= OPC_WAKE;
                state  <= S_WAKE;
              else
                pk_opc <= OPC_WREN;
                state  <= S_IWREN;
              end if;
            end if;

          when S_WAKE =>
            if pk_ok = '1' then                   -- rdp sayacı bu clock'ta yeniden başlar
              state <= S_TRDP;
            end if;

          when S_TRDP =>                          -- WAKE sonrası CS high, tRDP (s.12)
            if rdp_done = '1' then
              pk_go   <= '1';
              pk_kind <= K_OP1;
              pk_opc  <= OPC_WREN;
              state   <= S_IWREN;
            end if;

          when S_IWREN =>
            if pk_ok = '1' then
              pk_go   <= '1';
              pk_kind <= K_RDSR;
              pk_opc  <= OPC_RDSR;
              state   <= S_IRDSR1;
            end if;

          when S_IRDSR1 =>
            if pk_ok = '1' then
              rd1        <= sr_cap;
              sr_rdata_r <= sr_cap;
              pk_go      <= '1';
              pk_kind    <= K_OP1;
              pk_opc     <= OPC_WRDI;
              state      <= S_IWRDI;
            end if;

          when S_IWRDI =>
            if pk_ok = '1' then
              pk_go   <= '1';
              pk_kind <= K_RDSR;
              pk_opc  <= OPC_RDSR;
              state   <= S_IRDSR2;
            end if;

          when S_IRDSR2 =>                        -- varlık testi değerlendirmesi (Ö-6 dahil)
            if pk_ok = '1' then
              sr_rdata_r <= sr_cap;
              if rd1(1) = '1' and sr_cap(1) = '0' and (rd1 xor sr_cap) = x"02" then
                ready_r <= '1';
                pk_go   <= '1';
                case op_r is
                  when "00"   => pk_kind <= K_READ;  pk_opc <= OPC_READ;  state <= S_OMAIN;
                  when "10"   => pk_kind <= K_RDSR;  pk_opc <= OPC_RDSR;  state <= S_OMAIN;
                  when others => pk_kind <= K_OP1;   pk_opc <= OPC_WREN;  state <= S_OWREN;
                end case;
              else
                ready_r    <= '0';
                err_r      <= '1';
                err_code_r <= E_NO_DEVICE;
                state      <= S_DONE;
              end if;
            end if;

          when S_OWREN =>                         -- WRITE / WRSR öncesi WREN (ayrı CS)
            if pk_ok = '1' then
              pk_go <= '1';
              if op_r = "01" then
                pk_kind <= K_WRITE; pk_opc <= OPC_WRITE;
              else
                pk_kind <= K_WRSR;  pk_opc <= OPC_WRSR;
              end if;
              state <= S_OMAIN;
            end if;

          when S_OMAIN =>                         -- READ / RDSR / WRITE / WRSR paketi
            if pk_ok = '1' then
              if op_r = "10" then
                sr_rdata_r <= sr_cap;
              end if;
              if op_r(0) = '1' then               -- WRITE / WRSR: WRDI ile WEL kapatılır
                pk_go   <= '1';
                pk_kind <= K_OP1;
                pk_opc  <= OPC_WRDI;
                state   <= S_OWRDI;
              else
                state <= S_DONE;
              end if;
            end if;

          when S_OWRDI =>
            if pk_ok = '1' then
              state <= S_DONE;
            end if;

          when S_ERR_RST =>                       -- core_rst CORE_RST_CLKS clk
            if rst_cnt = CRST - 1 then
              core_rst_r <= '0';
              state      <= S_DONE;
            else
              rst_cnt <= rst_cnt + 1;
            end if;

          when S_DONE =>
            done_r <= '1';
            state  <= S_IDLE;
        end case;
      end if;
    end if;
  end process p_ctrl;

  -- ==========================================================================
  -- Command packer
  --   PK_IDLE : pk_go bekler (wr_left, exp_cnt, rem_w burada yüklenir)
  --   PK_CMD  : komutlar sırayla (pk_idx 0..7). İlk komutun kabulü launch'tır: başlık
  --             kuyruğu yüklenir, sdo akışı başlar. I_DATA, rem_w bitene kadar tekrarlanır
  --             (TRANSFER başına en fazla 256 kelime, aynı CS aralığında).
  --   PK_WAIT : SYNC beklenir (pk_ok / yapısal hata).
  --   Yapısal hata (struct_err) veya core_rst sırasında paket bırakılır.
  -- ==========================================================================
  data_k <= to_unsigned(256, 16) when rem_w > 256 else rem_w;

  -- komut mux'u
  p_cmd : process (pk_idx, pk_kind, data_k, sync_id)
  begin
    case pk_idx is
      when I_CLK_DIV => cmd_i <= C_CMD_CLK_DIV;
      when I_MODE    => cmd_i <= C_CMD_MODE;
      when I_WORDLEN => cmd_i <= C_CMD_WORDLEN;
      when I_CS_ON   => cmd_i <= C_CMD_CS_ON;
      when I_HDR =>                             -- başlık: TRANSFER W, kelime sayısı - 1
        if pk_kind = K_READ or pk_kind = K_WRITE then
          cmd_i <= x"0102";                     -- opcode + AH + AL
        elsif pk_kind = K_WRSR then
          cmd_i <= x"0101";                     -- opcode + status
        else
          cmd_i <= x"0100";                     -- yalnız opcode
        end if;
      when I_DATA =>                            -- veri: READ/RDSR -> R, WRITE -> W
        if pk_kind = K_WRITE then
          cmd_i <= x"01" & std_logic_vector(resize(data_k - 1, 8));
        else
          cmd_i <= x"02" & std_logic_vector(resize(data_k - 1, 8));
        end if;
      when I_CS_OFF  => cmd_i <= C_CMD_CS_OFF;
      when others    => cmd_i <= x"30" & std_logic_vector(sync_id);   -- SYNC id
    end case;
  end process p_cmd;

  cmd         <= cmd_i;
  cmd_valid_i <= '1' when pk_st = PK_CMD and (gnt = '1' or pk_launched = '1') and
                          struct_err = '0' else '0';
  cmd_valid   <= cmd_valid_i;
  cmd_hs      <= cmd_valid_i and cmd_ready;

  -- sdo mux'u: önce başlık byte'ları, sonra (WRITE) wbuf. Yalnız launch'tan sonra.
  p_sdo : process (pk_launched, hq_cnt, hq0, pk_kind, wbuf, wbuf_v, struct_err)
  begin
    sdo_byte    <= (others => '0');
    sdo_valid_i <= '0';
    if pk_launched = '1' and struct_err = '0' then
      if hq_cnt /= 0 then
        sdo_byte    <= hq0;
        sdo_valid_i <= '1';
      elsif pk_kind = K_WRITE then
        sdo_byte    <= wbuf;
        sdo_valid_i <= wbuf_v;
      end if;
    end if;
  end process p_sdo;

  sdo_data  <= std_logic_vector(resize(unsigned(sdo_byte), DATA_WIDTH));
  sdo_valid <= sdo_valid_i;
  sdo_hs    <= sdo_valid_i and sdo_ready;

  -- yazma verisi isteği: WRITE paketi sürüyor, çekilecek byte var, tampon boş
  wr_ready_i <= '1' when pk_st /= PK_IDLE and pk_kind = K_WRITE and wr_left /= 0 and
                         wbuf_v = '0' and active = '1' else '0';
  wr_hs      <= wr_ready_i and wr_valid;

  -- ilerleme: launch'tan önce (gnt varken) ve sonra SYNC'e kadar sayılır; her core
  -- handshake'inde ve driver yazma verisi beklerken (wr_ready = 1) sıfırlanır
  prog_run <= '1' when (pk_st = PK_CMD and (gnt = '1' or pk_launched = '1')) or pk_st = PK_WAIT
              else '0';
  progress <= cmd_hs or sdo_hs or sdi_valid or sync_valid or wr_ready_i;

  p_pack : process (clk, rst_n)
  begin
    if rst_n = '0' then
      pk_st       <= PK_IDLE;
      pk_idx      <= I_CLK_DIV;
      pk_launched <= '0';
      rem_w         <= (others => '0');
      sync_id     <= (others => '0');
      hq0         <= (others => '0');
      hq1         <= (others => '0');
      hq2         <= (others => '0');
      hq_cnt      <= 0;
      wbuf        <= (others => '0');
      wbuf_v      <= '0';
      wr_left     <= (others => '0');
      exp_cnt     <= (others => '0');
      sr_cap      <= (others => '0');
      rd_data_r   <= (others => '0');
      rd_valid_r  <= '0';
      rd_last_r   <= '0';
      prog_cnt    <= 0;
      stall_cnt   <= 0;
    elsif rising_edge(clk) then
      rd_valid_r <= '0';
      rd_last_r  <= '0';

      -- ilerleme sayacı (doyumlu)
      if prog_run = '0' or progress = '1' then
        prog_cnt <= 0;
      elsif prog_cnt < PROG_TO - 1 then
        prog_cnt <= prog_cnt + 1;
      end if;

      -- wr_valid bekleme sayacı: yalnız driver veri isterken ve veri yokken
      if wr_ready_i = '1' and wr_valid = '0' then
        if stall_cnt < WR_STALL - 1 then
          stall_cnt <= stall_cnt + 1;
        end if;
      else
        stall_cnt <= 0;
      end if;

      if struct_err = '1' or state = S_ERR_RST then
        -- paket bırakılır
        pk_st       <= PK_IDLE;
        pk_idx      <= I_CLK_DIV;
        pk_launched <= '0';
        hq_cnt      <= 0;
        wbuf_v      <= '0';
        wr_left     <= (others => '0');
        exp_cnt     <= (others => '0');
        rem_w         <= (others => '0');
        if sync_valid = '1' then
          sync_id <= sync_id + 1;
        end if;
      else
        -- başlık kuyruğu / wbuf: core bir kelime aldıkça
        if sdo_hs = '1' then
          if hq_cnt /= 0 then
            hq0    <= hq1;
            hq1    <= hq2;
            hq_cnt <= hq_cnt - 1;
          else
            wbuf_v <= '0';
          end if;
        end if;
        if wr_hs = '1' then
          wbuf    <= wr_data;
          wbuf_v  <= '1';
          wr_left <= wr_left - 1;
        end if;

        -- SDI alıcı: READ -> rd_*, RDSR -> sr_cap
        if sdi_valid = '1' and exp_cnt /= 0 then
          exp_cnt <= exp_cnt - 1;
          if pk_kind = K_READ then
            rd_data_r  <= sdi_data(7 downto 0);
            rd_valid_r <= '1';
            if exp_cnt = 1 then
              rd_last_r <= '1';
            end if;
          else
            sr_cap <= sdi_data(7 downto 0);
          end if;
        end if;

        case pk_st is
          when PK_IDLE =>
            pk_idx      <= I_CLK_DIV;
            pk_launched <= '0';
            if pk_go = '1' then
              pk_st <= PK_CMD;
              -- veri sayısı: READ/WRITE len, RDSR 1 kelime, diğerleri yok
              if pk_kind = K_READ then
                rem_w     <= len_r;
                exp_cnt <= len_r;
                wr_left <= (others => '0');
              elsif pk_kind = K_WRITE then
                rem_w     <= len_r;
                exp_cnt <= (others => '0');
                wr_left <= len_r;
              elsif pk_kind = K_RDSR then
                rem_w     <= to_unsigned(1, 16);
                exp_cnt <= to_unsigned(1, 16);
                wr_left <= (others => '0');
              else
                rem_w     <= (others => '0');
                exp_cnt <= (others => '0');
                wr_left <= (others => '0');
              end if;
            end if;

          when PK_CMD =>
            if cmd_hs = '1' then
              if pk_idx = I_CLK_DIV then
                -- launch: başlık kuyruğu (opcode [, AH, AL | , status])
                pk_launched <= '1';
                hq0 <= pk_opc;
                hq1 <= '0' & addr_r(14 downto 8);   -- A15 = 0 (s.10-11)
                hq2 <= addr_r(7 downto 0);
                if pk_kind = K_READ or pk_kind = K_WRITE then
                  hq_cnt <= 3;
                elsif pk_kind = K_WRSR then
                  hq1    <= srw_r;
                  hq_cnt <= 2;
                else
                  hq_cnt <= 1;
                end if;
              end if;
              case pk_idx is
                when I_HDR =>
                  if rem_w = 0 then
                    pk_idx <= I_CS_OFF;
                  else
                    pk_idx <= I_DATA;
                  end if;
                when I_DATA =>
                  rem_w <= rem_w - data_k;
                  if rem_w <= 256 then
                    pk_idx <= I_CS_OFF;
                  end if;
                when I_SYNC =>
                  pk_st <= PK_WAIT;
                when others =>
                  pk_idx <= pk_idx + 1;
              end case;
            end if;

          when PK_WAIT =>
            if sync_valid = '1' then
              sync_id     <= sync_id + 1;
              pk_st       <= PK_IDLE;
              pk_idx      <= I_CLK_DIV;
              pk_launched <= '0';
            end if;
        end case;
      end if;
    end if;
  end process p_pack;

end architecture rtl;
